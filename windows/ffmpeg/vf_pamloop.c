/* Pam Punk Studio disk-backed reverse and repeat filter for FFmpeg 9.1.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

#include <stdio.h>
#include <fcntl.h>
#include <io.h>
#include "libavutil/file_open.h"
#include "libavutil/imgutils.h"
#include "libavutil/mem.h"
#include "libavutil/opt.h"
#include "avfilter.h"
#include "filters.h"
#include "video.h"

/* Only the selected source interval reaches this filter. The upstream
 * fps filter guarantees a constant geometry and one tick per frame.
 * Store a single packed YUV copy for every pass, even for eight replays.
 * The working directory belongs to one encode attempt. */
typedef struct PamLoopContext {
    const AVClass *class;
    int slot, plays, backwards;
    int size;
    int64_t count, next;
    char name[48];
    FILE *file;
    uint8_t *packed;
    AVFrame *props;
} PamLoopContext;

#define OFFSET(x) offsetof(PamLoopContext, x)
#define FLAGS (AV_OPT_FLAG_VIDEO_PARAM | AV_OPT_FLAG_FILTERING_PARAM)
static const AVOption pamloop_options[] = {
    { "slot", "scratch file number", OFFSET(slot), AV_OPT_TYPE_INT, {.i64=0}, 0, INT_MAX, FLAGS },
    { "plays", "number of passes", OFFSET(plays), AV_OPT_TYPE_INT, {.i64=1}, 1, 8, FLAGS },
    { "backwards", "bit mask of reverse passes", OFFSET(backwards), AV_OPT_TYPE_INT, {.i64=1}, 0, 255, FLAGS },
    { NULL }
};
AVFILTER_DEFINE_CLASS(pamloop);

static void close_file(PamLoopContext *s)
{
    if (s->file) {
        fclose(s->file);
        s->file = NULL;
    }
}

static av_cold void uninit(AVFilterContext *ctx)
{
    PamLoopContext *s = ctx->priv;
    close_file(s);
    av_frame_free(&s->props);
    av_freep(&s->packed);
}

static int store_frame(PamLoopContext *s, AVFrame *in)
{
    int fd, ret;
    if (!s->file) {
        s->size = av_image_get_buffer_size(in->format, in->width, in->height, 1);
        if (s->size <= 0)
            return AVERROR(EINVAL);
        s->packed = av_malloc(s->size);
        s->props = av_frame_alloc();
        if (!s->packed || !s->props)
            return AVERROR(ENOMEM);
        ret = av_frame_copy_props(s->props, in);
        if (ret < 0)
            return ret;
        snprintf(s->name, sizeof(s->name), "pamloop-%d.yuv", s->slot);
        /* Windows removes the file even when a cancelled job is killed. */
        fd = avpriv_open(s->name, O_CREAT | O_EXCL | O_RDWR | O_BINARY | _O_TEMPORARY, 0600);
        if (fd < 0)
            return AVERROR(errno);
        s->file = fdopen(fd, "w+b");
        if (!s->file) {
            _close(fd);
            return AVERROR(EIO);
        }
    }
    ret = av_image_copy_to_buffer(s->packed, s->size,
                                  (const uint8_t *const *)in->data, in->linesize,
                                  in->format, in->width, in->height, 1);
    if (ret != s->size)
        return AVERROR(EINVAL);
    if (fwrite(s->packed, 1, s->size, s->file) != s->size)
        return AVERROR(EIO);
    s->count++;
    return 0;
}

static int filter_frame(AVFilterLink *inlink, AVFrame *in)
{
    int ret = store_frame(inlink->dst->priv, in);
    av_frame_free(&in);
    return ret;
}

static int request_frame(AVFilterLink *outlink)
{
    AVFilterContext *ctx = outlink->src;
    PamLoopContext *s = ctx->priv;
    AVFrame *out;
    int64_t index;
    int ret = ff_request_frame(ctx->inputs[0]);
    if (ret != AVERROR_EOF)
        return ret;
    if (s->next >= s->count * s->plays) {
        close_file(s);
        return AVERROR_EOF;
    }
    index = s->next % s->count;
    if (s->backwards & (1 << (s->next / s->count)))
        index = s->count - 1 - index;
    if (_fseeki64(s->file, index * s->size, SEEK_SET) ||
        fread(s->packed, 1, s->size, s->file) != s->size)
        return AVERROR(EIO);
    out = ff_get_video_buffer(outlink, outlink->w, outlink->h);
    if (!out)
        return AVERROR(ENOMEM);
    ret = av_frame_copy_props(out, s->props);
    if (ret < 0) {
        av_frame_free(&out);
        return ret;
    }
    for (int plane = 0, offset = 0; plane < 3; plane++) {
        int w = plane ? (out->width + 1) / 2 : out->width;
        int h = plane ? (out->height + 1) / 2 : out->height;
        av_image_copy_plane(out->data[plane], out->linesize[plane],
                            s->packed + offset, w, w, h);
        offset += w * h;
    }
    out->pts = s->next++;
    out->duration = 1;
    return ff_filter_frame(outlink, out);
}

static const AVFilterPad inputs[] = {
    { .name = "default", .type = AVMEDIA_TYPE_VIDEO, .filter_frame = filter_frame },
};
static const AVFilterPad outputs[] = {
    { .name = "default", .type = AVMEDIA_TYPE_VIDEO, .request_frame = request_frame },
};

const FFFilter ff_vf_pamloop = {
    .p.name = "pamloop",
    .p.description = NULL_IF_CONFIG_SMALL("Replay a large source interval with bounded memory."),
    .p.priv_class = &pamloop_class,
    .priv_size = sizeof(PamLoopContext),
    .uninit = uninit,
    FILTER_INPUTS(inputs),
    FILTER_OUTPUTS(outputs),
    FILTER_SINGLE_PIXFMT(AV_PIX_FMT_YUV420P),
};
