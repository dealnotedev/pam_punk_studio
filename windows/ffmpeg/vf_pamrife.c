/* Pam Punk Studio frame interpolation for FFmpeg 9.1.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

#include <windows.h>
#include <math.h>
#include <wchar.h>

#include "libavutil/common.h"
#include "libavutil/eval.h"
#include "libavutil/mem.h"
#include "libavutil/opt.h"
#include "libswscale/swscale.h"
#include "avfilter.h"
#include "filters.h"
#include "pam_rife.h"
#include "video.h"

typedef struct PamRifeContext {
    const AVClass *class;
    int input_frames, output_frames, preset;
    AVRational fps;
    char *position;
    AVExpr *curve;

    int index, next, eof, target;
    float timestep;
    AVFrame *left, *right;
    int interpolate, left_converted, new_pair;

    HMODULE library;
    PamRifeProcess *process;
    PamRifeClose *close;
    void *model;
    SwsContext *to_rgb, *to_yuv;
    AVFrame *rgb[3];
} PamRifeContext;

#define OFFSET(x) offsetof(PamRifeContext, x)
#define FLAGS (AV_OPT_FLAG_VIDEO_PARAM | AV_OPT_FLAG_FILTERING_PARAM)
static const AVOption pamrife_options[] = {
    { "input_frames", "source pictures in this pass", OFFSET(input_frames), AV_OPT_TYPE_INT, {.i64=1}, 1, INT_MAX, FLAGS },
    { "output_frames", "pictures on the output grid", OFFSET(output_frames), AV_OPT_TYPE_INT, {.i64=1}, 1, INT_MAX, FLAGS },
    { "fps", "output frame rate", OFFSET(fps), AV_OPT_TYPE_VIDEO_RATE, {.str="60"}, 0, INT_MAX, FLAGS },
    { "position", "normalized input position at output fraction t", OFFSET(position), AV_OPT_TYPE_STRING, {.str=NULL}, 0, 0, FLAGS },
    { "preset", "RIFE inference preset", OFFSET(preset), AV_OPT_TYPE_INT, {.i64=PAM_RIFE_BALANCED},
      PAM_RIFE_BALANCED, PAM_RIFE_MAX_QUALITY, FLAGS, .unit = "preset" },
    { "balanced", "predict each missing picture once", 0, AV_OPT_TYPE_CONST,
      {.i64=PAM_RIFE_BALANCED}, 0, 0, FLAGS, .unit = "preset" },
    { "max_quality", "average predictions in both directions", 0, AV_OPT_TYPE_CONST,
      {.i64=PAM_RIFE_MAX_QUALITY}, 0, 0, FLAGS, .unit = "preset" },
    { NULL }
};
AVFILTER_DEFINE_CLASS(pamrife);

/* Evaluate once per output picture, even when several input requests are
 * needed to reach it. A curve can skip frames on the way into slow motion. */
static int sample_position(PamRifeContext *s)
{
    if (s->curve) {
        const double t = (double)s->next / s->output_frames;
        double at = av_expr_eval(s->curve, &t, NULL) * s->input_frames;
        if (!isfinite(at))
            return AVERROR(EINVAL);
        at = av_clipd(at, 0, s->input_frames - 1);
        /* Match the preview's tolerance at integral source positions. */
        s->target = (int)(at + 0.000001);
        s->timestep = at - s->target <= 0.000001 ? 0 : (float)(at - s->target);
    } else {
        const int64_t numerator = (int64_t)s->next * s->input_frames;
        s->target = numerator / s->output_frames;
        s->timestep = (float)(numerator % s->output_frames) / s->output_frames;
    }
    return s->target < s->index ? AVERROR(EINVAL) : 0;
}

static int config_output(AVFilterLink *outlink)
{
    PamRifeContext *s = outlink->src->priv;
    if (s->position) {
        static const char *const names[] = { "t", NULL };
        int ret = av_expr_parse(&s->curve, s->position, names, NULL, NULL,
                                NULL, NULL, 0, outlink->src);
        if (ret < 0)
            return ret;
    } else if (s->output_frames < s->input_frames) {
        av_log(outlink->src, AV_LOG_ERROR, "pamrife expects a slow motion pass.\n");
        return AVERROR(EINVAL);
    }
    ff_filter_link(outlink)->frame_rate = s->fps;
    outlink->time_base = av_inv_q(s->fps);
    return sample_position(s);
}

/* Do not search the export directory or PATH for the inference library. */
static HMODULE load_library(void)
{
    static const wchar_t name[] = L"pam_rife.dll";
    wchar_t *path = av_malloc_array(32768, sizeof(*path));
    HMODULE library = NULL;
    DWORD len;
    wchar_t *slash;
    if (!path)
        return NULL;
    len = GetModuleFileNameW(NULL, path, 32768);
    if (len && len < 32768 && (slash = wcsrchr(path, L'\\')) &&
        slash + 1 - path + FF_ARRAY_ELEMS(name) <= 32768) {
        memcpy(slash + 1, name, sizeof(name));
        library = LoadLibraryExW(path, NULL, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
                                            LOAD_LIBRARY_SEARCH_SYSTEM32);
    }
    av_free(path);
    return library;
}

static void uninit(AVFilterContext *ctx)
{
    PamRifeContext *s = ctx->priv;
    av_expr_free(s->curve);
    s->curve = NULL;
    if (s->model) {
        s->close(s->model);
        s->model = NULL;
    }
    if (s->library) {
        FreeLibrary(s->library);
        s->library = NULL;
    }
    av_frame_free(&s->left);
    av_frame_free(&s->right);
    for (int i = 0; i < 3; i++)
        av_frame_free(&s->rgb[i]);
    sws_free_context(&s->to_rgb);
    sws_free_context(&s->to_yuv);
}

/* Open only on the first moving pair. A graph can contain several passes
 * and should not reserve GPU memory for each during graph configuration. */
static int open_model(PamRifeContext *s)
{
    PamRifeOpen *open_model_fn;
    int ret;
    s->library = load_library();
    if (!s->library)
        return AVERROR(ENOENT);
    open_model_fn = (PamRifeOpen *)(void *)GetProcAddress(s->library, "pam_rife_open_preset");
    s->process = (PamRifeProcess *)(void *)GetProcAddress(s->library, "pam_rife_process");
    s->close = (PamRifeClose *)(void *)GetProcAddress(s->library, "pam_rife_close");
    if (!open_model_fn || !s->process || !s->close)
        return AVERROR(ENOSYS);

    s->to_rgb = sws_alloc_context();
    s->to_yuv = sws_alloc_context();
    if (!s->to_rgb || !s->to_yuv)
        return AVERROR(ENOMEM);
    /* The fast 4:2:0 to RGB path truncates luma. That produces a periodic
     * brightness change when original and generated pictures alternate. */
    s->to_rgb->flags |= SWS_FULL_CHR_H_INT | SWS_ACCURATE_RND;
    for (int i = 0; i < 3; i++) {
        AVFrame *rgb = s->rgb[i] = av_frame_alloc();
        if (!rgb)
            return AVERROR(ENOMEM);
        rgb->width = s->left->width;
        rgb->height = s->left->height;
        rgb->format = AV_PIX_FMT_RGB24;
        rgb->color_range = AVCOL_RANGE_JPEG;
        rgb->colorspace = AVCOL_SPC_RGB;
        rgb->color_primaries = s->left->color_primaries;
        rgb->color_trc = s->left->color_trc;
        ret = av_frame_get_buffer(rgb, 1);
        if (ret < 0)
            return ret;
    }
    s->model = open_model_fn(s->left->width, s->left->height, s->preset);
    return s->model ? 0 : AVERROR_EXTERNAL;
}

/* Hold the outgoing picture across abrupt changes and exact duplicates.
 * Check chroma as well as luma so even equal-brightness color cuts count.
 * Ignore padding bytes in the decoded planes. */
static int moving_pair(const AVFrame *a, const AVFrame *b)
{
    int different = 0;
    for (int p = 0; p < 3; p++) {
        const int w = p ? (a->width + 1) / 2 : a->width;
        const int h = p ? (a->height + 1) / 2 : a->height;
        int64_t delta = 0;
        for (int y = 0; y < h; y++) {
            const uint8_t *first = a->data[p] + (ptrdiff_t)y * a->linesize[p];
            const uint8_t *second = b->data[p] + (ptrdiff_t)y * b->linesize[p];
            for (int x = 0; x < w; x++)
                delta += abs(first[x] - second[x]);
        }
        if (delta > 48LL * w * h)
            return 0;
        different |= delta != 0;
    }
    return different;
}

static int prepare_pair(PamRifeContext *s)
{
    int ret;
    s->interpolate = moving_pair(s->left, s->right);
    if (!s->interpolate)
        return 0;
    s->new_pair = 1;
    if (!s->model && (ret = open_model(s)) < 0)
        return ret;
    if (!s->left_converted && (ret = sws_scale_frame(s->to_rgb, s->rgb[0], s->left)) < 0)
        return ret;
    return sws_scale_frame(s->to_rgb, s->rgb[1], s->right);
}

static int render(PamRifeContext *s, AVFrame *out, float timestep)
{
    int ret = av_frame_copy_props(out, s->left);
    if (ret < 0)
        return ret;
    out->pict_type = AV_PICTURE_TYPE_NONE;
    out->flags &= ~AV_FRAME_FLAG_KEY;
    if (s->process(s->model, s->new_pair ? s->rgb[0]->data[0] : NULL,
                   s->new_pair ? s->rgb[1]->data[0] : NULL,
                   timestep, s->rgb[2]->data[0]))
        return AVERROR_EXTERNAL;
    s->new_pair = 0;
    return sws_scale_frame(s->to_yuv, out, s->rgb[2]);
}

static int activate(AVFilterContext *ctx)
{
    PamRifeContext *s = ctx->priv;
    AVFilterLink *inlink = ctx->inputs[0], *outlink = ctx->outputs[0];
    AVFrame *out;
    int ret, status;
    int64_t pts;

    FF_FILTER_FORWARD_STATUS_BACK(outlink, inlink);
    if (!ff_outlink_frame_wanted(outlink))
        return FFERROR_NOT_READY;

    while (!s->eof && (!s->left || s->index < s->target ||
           (s->timestep && !s->right && s->index + 1 < s->input_frames))) {
        AVFrame *frame;
        if (s->right) {
            av_frame_free(&s->left);
            s->left = s->right;
            s->right = NULL;
            s->index++;
            FFSWAP(AVFrame *, s->rgb[0], s->rgb[1]);
            s->left_converted = s->interpolate;
            s->interpolate = 0;
            continue;
        }
        ret = ff_inlink_consume_frame(inlink, &frame);
        if (ret < 0)
            return ret;
        if (!ret) {
            if (!ff_inlink_acknowledge_status(inlink, &status, &pts)) {
                ff_inlink_request_frame(inlink);
                return 0;
            }
            if (status != AVERROR_EOF || !s->left) {
                ff_outlink_set_status(outlink, status, s->next);
                return 0;
            }
            /* A recording can end slightly before its nominal duration. */
            s->eof = 1;
        } else if (!s->left) {
            s->left = frame;
        } else {
            s->right = frame;
            if (s->index < s->target)
                continue;
            ret = prepare_pair(s);
            if (ret < 0) {
                av_log(ctx, AV_LOG_ERROR, "PAM_RIFE_ERROR: cannot prepare interpolation: %s\n",
                       av_err2str(ret));
                return ret;
            }
        }
    }

    /* Exact source pictures never make a round trip through RGB. */
    if (s->timestep && s->interpolate) {
        out = ff_get_video_buffer(outlink, outlink->w, outlink->h);
        if (!out)
            return AVERROR(ENOMEM);
        ret = render(s, out, s->timestep);
        if (ret < 0) {
            av_frame_free(&out);
            av_log(ctx, AV_LOG_ERROR, "PAM_RIFE_ERROR: cannot render frame %d: %s\n",
                   s->next, av_err2str(ret));
            return ret;
        }
    } else {
        out = av_frame_clone(s->left);
        if (!out)
            return AVERROR(ENOMEM);
    }
    out->pts = s->next++;
    out->time_base = outlink->time_base;
    out->duration = 1;

    if (s->next < s->output_frames && (ret = sample_position(s)) < 0) {
        av_frame_free(&out);
        return ret;
    }
    ret = ff_filter_frame(outlink, out);
    if (ret >= 0 && s->next == s->output_frames) {
        uninit(ctx);
        ff_inlink_set_status(inlink, AVERROR_EOF);
        ff_outlink_set_status(outlink, AVERROR_EOF, s->next);
    }
    return ret;
}

static const AVFilterPad outputs[] = {
    { .name = "default", .type = AVMEDIA_TYPE_VIDEO, .config_props = config_output },
};

const FFFilter ff_vf_pamrife = {
    .p.name = "pamrife",
    .p.description = NULL_IF_CONFIG_SMALL("Interpolate a forward slow motion pass with RIFE."),
    .p.priv_class = &pamrife_class,
    .priv_size = sizeof(PamRifeContext),
    .uninit = uninit,
    .activate = activate,
    FILTER_INPUTS(ff_video_default_filterpad),
    FILTER_OUTPUTS(outputs),
    FILTER_SINGLE_PIXFMT(AV_PIX_FMT_YUV420P),
};
