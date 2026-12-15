/*
 * Pam Punk Studio effects filter for FFmpeg 9.1.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * The build recipe adds this file to libavfilter. The matching timeline
 * writer is lib/src/media/video_effects.dart in Pam Punk Studio.
 */

#include <math.h>
#include <stdint.h>
#include <string.h>

#include "libavutil/common.h"
#include "libavutil/file.h"
#include "libavutil/intfloat.h"
#include "libavutil/intreadwrite.h"
#include "avfilter.h"
#include "filters.h"
#include "video.h"

enum { HEADER = 16, UNIFORMS = 24, ROW = 4 + 4 * UNIFORMS };

typedef struct PamFXContext {
    uint8_t *data;
    size_t size;
    double fps;
    uint32_t count;
} PamFXContext;

typedef struct SliceData {
    const AVFrame *in;
    AVFrame *out;
    float p[UNIFORMS];
} SliceData;

typedef struct RGB {
    float v[3];
} RGB;

static const uint8_t *record_at(const PamFXContext *s, size_t n)
{
    return s->data + HEADER + n * ROW;
}

static av_cold void uninit(AVFilterContext *ctx)
{
    PamFXContext *s = ctx->priv;
    if (s->data)
        av_file_unmap(s->data, s->size);
}

static av_cold int init(AVFilterContext *ctx)
{
    PamFXContext *s = ctx->priv;
    uint32_t prev = 0;
    int ret = av_file_map("effects.bin", &s->data, &s->size, 0, ctx);

    if (ret < 0) {
        av_log(ctx, AV_LOG_ERROR, "Cannot read effects.bin in the export directory.\n");
        return ret;
    }
    if (s->size < HEADER || memcmp(s->data, "PFX1", 4))
        goto bad;
    s->count = AV_RL32(s->data + 4);
    s->fps = av_int2double(AV_RL64(s->data + 8));
    if (s->size != HEADER + (uint64_t)s->count * ROW ||
        !(s->fps > 0 && s->fps <= 1000))
        goto bad;

    for (uint32_t i = 0; i < s->count; i++) {
        const uint8_t *row = record_at(s, i);
        uint32_t index = AV_RL32(row);
        if (i && index <= prev)
            goto bad;
        prev = index;
        for (int j = 0; j < UNIFORMS; j++) {
            float v = av_int2float(AV_RL32(row + 4 + 4 * j));
            // Keep normalized coordinates finite even for malformed data.
            if (!(fabsf(v) <= 1e9f) || (j == 9 && v > 0 && v < 1e-8f))
                goto bad;
        }
    }
    return 0;

bad:
    av_log(ctx, AV_LOG_ERROR, "Malformed effects.bin (expected sorted PFX1 records).\n");
    return AVERROR_INVALIDDATA;
}

static inline float mix(float a, float b, float amount)
{
    return a + (b - a) * amount;
}

// Reflect outside the picture and clamp to the first and last pixel centers.
static inline float pixel(float uv, int length)
{
    if (uv < 0 || uv > 1)
        uv = 1.f - fabsf(uv - 2.f * floorf(uv * .5f) - 1.f);
    return av_clipf(uv * length - .5f, 0.f, length - 1.f);
}

static inline RGB direct(const uint8_t *src)
{
    const float k = 1.f / 255.f;
    return (RGB) { { src[0] * k, src[1] * k, src[2] * k } };
}

static inline RGB sample(const AVFrame *f, float x, float y)
{
    float px = pixel(x, f->width);
    float py = pixel(y, f->height);
    int ix = (int)px, iy = (int)py;
    int right = ix + 1 < f->width ? 4 : 0;
    const uint8_t *top = f->data[0] + (ptrdiff_t)iy * f->linesize[0] + 4 * ix;
    const uint8_t *bottom = iy + 1 < f->height ? top + f->linesize[0] : top;
    RGB c;

    for (int k = 0; k < 3; k++) {
        float a = mix(top[k], top[k + right], px - ix);
        float b = mix(bottom[k], bottom[k + right], px - ix);
        c.v[k] = mix(a, b, py - iy) * (1.f / 255.f);
    }
    return c;
}

static inline RGB edges(const AVFrame *in, const float *p, RGB c,
                        float x, float y, float aspect)
{
    const float tint[] = { .18f, .7f, .95f };
    float dx = .0035f / aspect, dy = .0035f;
    RGB left = sample(in, x - dx, y), right = sample(in, x + dx, y);
    RGB up = sample(in, x, y - dy), down = sample(in, x, y + dy);
    RGB blur;
    float edge = 0;

    for (int k = 0; k < 3; k++) {
        float d;
        blur.v[k] = (left.v[k] + right.v[k] + down.v[k] + up.v[k]) * .25f;
        d = blur.v[k] - c.v[k];
        edge += d * d;
    }
    edge = FFMIN(1.f, sqrtf(edge) * 3.5f);
    for (int k = 0; k < 3; k++) {
        float glow = blur.v[k] * blur.v[k] * .65f + edge * tint[k];
        float v = av_clipf(c.v[k] + p[14] * glow, 0.f, 1.f);
        float comic = floorf(v * 5.f + .5f) * .2f * (1.f - edge * .9f);
        c.v[k] = mix(v, comic, p[18]);
    }
    return c;
}

static inline void write_pixel(uint8_t *dst, RGB c, const float *p, float scan)
{
    float luma = c.v[0] * .299f + c.v[1] * .587f + c.v[2] * .114f;
    float red[] = { FFMIN(1.f, luma * 1.65f), luma * .18f, luma * .22f };

    for (int k = 0; k < 3; k++) {
        float v = mix(c.v[k], luma, p[15]);
        v = mix(v, 1.f - v, p[16]);
        v = mix(v, red[k], p[17]) * scan;
        v = mix(v, 1.f, p[19]) * (1.f - p[20]);
        dst[k] = (uint8_t)(av_clipf(v, 0.f, 1.f) * 255.f + .5f);
    }
    dst[3] = 255;
}

static int do_slice(AVFilterContext *ctx, void *arg, int job, int jobs)
{
    const SliceData *data = arg;
    const AVFrame *in = data->in;
    AVFrame *out = data->out;
    const float *p = data->p;
    const int w = in->width, h = in->height;
    const float aspect = (float)w / h, cell = p[9] / aspect;
    const int aligned = p[0] == 1 && !p[1] && !p[2] && p[3] == 1 &&
                        !p[4] && !p[5] && !p[8] && !p[9] && !p[10] && !p[11];
    const int last = h * (job + 1) / jobs;

    for (int y = h * job / jobs; y < last; y++) {
        const uint8_t *src = in->data[0] + (ptrdiff_t)y * in->linesize[0];
        uint8_t *dst = out->data[0] + (ptrdiff_t)y * out->linesize[0];
        float v = (y + .5f) / h;
        float shift = 0, scan = 1;

        if (p[9] > 0)
            v = (floorf(v / p[9]) + .5f) * p[9];
        if (p[10] > 0) {
            float band = floorf(v * 42.f);
            float pulse = sinf(band * 12.31f + p[13] * 2.3f) - .38f;
            shift = p[10] * .075f * FFMAX(0.f, pulse) *
                    sinf(band * 4.7f + p[13] * 3.f);
        }
        if (p[11] > 0) {
            shift += p[11] * .009f * sinf(v * 43.f + p[13]);
            scan -= p[11] * (.09f + .08f * sinf(v * 950.f));
        }
        for (int x = 0; x < w; x++, dst += 4) {
            float u = (x + .5f) / w;
            float qx, qy;
            RGB c;

            if (p[9] > 0)
                u = (floorf(u / cell) + .5f) * cell;
            u += shift;
            qx = p[0] * u + p[1] * v + p[4];
            qy = p[2] * u + p[3] * v + p[5];
            if (p[8] > 0) {
                float dx = qx - p[6], dy = qy - p[7];
                float ax = dx * aspect;
                float warp = p[8] * FFMIN(2.f, ax * ax + dy * dy);
                qx += dx * warp;
                qy += dy * warp;
            }
            if (p[21] >= 1)
                qx = 1.f - qx;
            c = aligned ? direct(src + 4 * (p[21] >= 1 ? w - x - 1 : x))
                        : sample(in, qx, qy);
            if (p[12] > 0) {
                c.v[0] = sample(in, qx + p[12], qy).v[0];
                c.v[2] = sample(in, qx - p[12], qy).v[2];
            }
            if (p[21] > 0 && p[21] < 1) {
                RGB other = aligned ? direct(src + 4 * (w - x - 1))
                                    : sample(in, 1.f - qx, qy);
                for (int k = 0; k < 3; k++)
                    c.v[k] = mix(c.v[k], other.v[k], p[21]);
            }
            if (p[14] > 0 || p[18] > 0)
                c = edges(in, p, c, qx, qy, aspect);
            write_pixel(dst, c, p, scan);
        }
    }
    return 0;
}

static int filter_frame(AVFilterLink *inlink, AVFrame *in)
{
    AVFilterContext *ctx = inlink->dst;
    AVFilterLink *outlink = ctx->outputs[0];
    const PamFXContext *s = ctx->priv;
    SliceData data = { .in = in };
    uint32_t lo = 0, hi = s->count;
    const uint8_t *row;
    double index;
    int ret;

    if (in->pts == AV_NOPTS_VALUE) {
        av_log(ctx, AV_LOG_ERROR, "pamfx requires frame timestamps.\n");
        av_frame_free(&in);
        return AVERROR_INVALIDDATA;
    }
    index = round(in->pts * av_q2d(inlink->time_base) * s->fps);
    // Use the actual output clock, including after trims and rate conversion.
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (AV_RL32(record_at(s, mid)) < index)
            lo = mid + 1;
        else
            hi = mid;
    }
    if (lo == s->count || AV_RL32(record_at(s, lo)) != index)
        return ff_filter_frame(outlink, in);

    row = record_at(s, lo);
    for (int j = 0; j < UNIFORMS; j++)
        data.p[j] = av_int2float(AV_RL32(row + 4 + 4 * j));
    data.out = ff_get_video_buffer(outlink, in->width, in->height);
    if (!data.out) {
        av_frame_free(&in);
        return AVERROR(ENOMEM);
    }
    ret = av_frame_copy_props(data.out, in);
    if (ret >= 0)
        ret = ff_filter_execute(ctx, do_slice, &data, NULL,
                                FFMIN(in->height, ff_filter_get_nb_threads(ctx)));
    av_frame_free(&in);
    if (ret < 0) {
        av_frame_free(&data.out);
        return ret;
    }
    return ff_filter_frame(outlink, data.out);
}

static const AVFilterPad pamfx_inputs[] = {
    {
        .name = "default",
        .type = AVMEDIA_TYPE_VIDEO,
        .filter_frame = filter_frame,
    },
};

const FFFilter ff_vf_pamfx = {
    .p.name        = "pamfx",
    .p.description = NULL_IF_CONFIG_SMALL("Apply Pam Punk Studio video effects."),
    .p.flags       = AVFILTER_FLAG_SLICE_THREADS,
    .priv_size     = sizeof(PamFXContext),
    .init          = init,
    .uninit        = uninit,
    FILTER_INPUTS(pamfx_inputs),
    FILTER_OUTPUTS(ff_video_default_filterpad),
    FILTER_SINGLE_PIXFMT(AV_PIX_FMT_RGB0),
};
