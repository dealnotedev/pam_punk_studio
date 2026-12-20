/*
 * Pam Punk Studio live video decoder for FFmpeg 9.1.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * One handle belongs to one decoding worker. Decode and pixel conversion
 * are separate so that pre-roll and skipped frames cost no BGRA transfer.
 */

#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <d3d11_1.h>
#include <stdint.h>
#include <string.h>

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/common.h>
#include <libavutil/cpu.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_d3d11va.h>
#include <libavutil/mem.h>
#include <libswscale/swscale.h>

#include "pam_surface.h"

#define PAM_EXPORT __declspec(dllexport)

/* Negative pam_next results are shared with FrameDecoder in Dart. */
enum {
    PAM_EOF = -1,
    PAM_CODEC_ERROR = -2,
    PAM_DAMAGED = -3,
    PAM_INPUT_ERROR = -4,
    PAM_DEVICE_ERROR = -5,
};

typedef struct PamDecoder {
    AVFormatContext *input;
    AVStream *stream;
    AVCodecContext *codec;
    AVPacket *packet;
    AVFrame *frame;
    PamSurface *surface;
    AVFrame *scaled;
    struct SwsContext *scaler;
    int rotation;
    int draining;
    int hardware_rejected;
    int64_t origin;
    int64_t frame_us;
    int64_t next_us;
} PamDecoder;

PAM_EXPORT void pam_close(void *handle)
{
    PamDecoder *s = handle;
    if (!s)
        return;
    pam_surface_free(s->surface);
    sws_free_context(&s->scaler);
    av_frame_free(&s->scaled);
    av_frame_free(&s->frame);
    av_packet_free(&s->packet);
    avcodec_free_context(&s->codec);
    avformat_close_input(&s->input);
    av_free(s);
}

/* Match Flutter's adapter by LUID. A shared texture cannot cross adapters.
 * A zero LUID selects the first hardware adapter for decoder-only tests. */
static int setup_device(PamDecoder *s, int64_t luid, int w, int h, int rotation)
{
    IDXGIFactory *factory = NULL;
    IDXGIAdapter *adapter = NULL;
    if (FAILED(CreateDXGIFactory(&IID_IDXGIFactory, (void **)&factory)))
        return -1;
    for (UINT i = 0; SUCCEEDED(IDXGIFactory_EnumAdapters(factory, i, &adapter)); i++) {
        DXGI_ADAPTER_DESC desc;
        if (SUCCEEDED(IDXGIAdapter_GetDesc(adapter, &desc)) &&
            (!luid || !memcmp(&desc.AdapterLuid, &luid, sizeof(luid))))
            break;
        IDXGIAdapter_Release(adapter);
        adapter = NULL;
    }
    IDXGIFactory_Release(factory);
    if (!adapter)
        return -1;

    AVBufferRef *ref = av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_D3D11VA);
    if (!ref) {
        IDXGIAdapter_Release(adapter);
        return -1;
    }
    s->codec->hw_device_ctx = ref;
    AVD3D11VADeviceContext *d3d = ((AVHWDeviceContext *)ref->data)->hwctx;
    HRESULT hr = D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, NULL,
        D3D11_CREATE_DEVICE_VIDEO_SUPPORT | D3D11_CREATE_DEVICE_BGRA_SUPPORT,
        NULL, 0, D3D11_SDK_VERSION, &d3d->device, NULL, NULL);
    IDXGIAdapter_Release(adapter);
    if (FAILED(hr) || av_hwdevice_ctx_init(ref) < 0)
        return -1;
    s->surface = pam_surface_create(d3d->device, w, h, rotation);
    return s->surface ? 0 : -1;
}

/* Refuse implicit software negotiation here. The worker will retry the
 * requested frame on a fresh CPU decoder if the driver rejects this profile. */
static enum AVPixelFormat choose_d3d11(AVCodecContext *codec,
                                       const enum AVPixelFormat *formats)
{
    for (; *formats != AV_PIX_FMT_NONE; formats++)
        if (*formats == AV_PIX_FMT_D3D11)
            return *formats;
    ((PamDecoder *)codec->opaque)->hardware_rejected = 1;
    return AV_PIX_FMT_NONE;
}

static const AVCodec *hardware_decoder(enum AVCodecID id)
{
    /* In particular, ask for the native AV1 decoder instead of libdav1d. */
    const AVCodec *codec = avcodec_find_decoder_by_name(avcodec_get_name(id));
    if (!codec)
        return NULL;
    for (int i = 0; ; i++) {
        const AVCodecHWConfig *config = avcodec_get_hw_config(codec, i);
        if (!config)
            return NULL;
        if (config->pix_fmt == AV_PIX_FMT_D3D11 &&
            (config->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX))
            return codec;
    }
}

static int valid_size(int width, int height)
{
    return width > 0 && height > 0 &&
           width <= D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION &&
           height <= D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION &&
           (int64_t)width * height <= 64 * 1024 * 1024;
}

/* Replace the scaling target, keeping the codec, timestamp, device and
 * current source frame alive. The runner retains the previous display
 * surface until Flutter has switched to the new texture. */
PAM_EXPORT int pam_resize(PamDecoder *s, int width, int height)
{
    if (!s || !valid_size(width, height))
        return -1;
    if (s->surface) {
        PamSurface *next = pam_surface_create(s->surface->device, width, height, s->rotation);
        if (!next)
            return -1;
        pam_surface_free(s->surface);
        s->surface = next;
    } else {
        AVFrame *next = av_frame_alloc();
        const int transpose = s->rotation == 90 || s->rotation == 270;
        if (!next)
            return -1;
        next->width = transpose ? height : width;
        next->height = transpose ? width : height;
        next->format = AV_PIX_FMT_BGRA;
        next->colorspace = AVCOL_SPC_RGB;
        next->color_range = AVCOL_RANGE_JPEG;
        if (av_frame_get_buffer(next, 32) < 0) {
            av_frame_free(&next);
            return -1;
        }
        av_frame_free(&s->scaled);
        s->scaled = next;
    }
    return 0;
}

/* The caller computes the square-pixel display size including rotation.
 * Accept clockwise quarter turns. Scale before rotating so that even a
 * portrait preview of a UHD recording only rotates preview-sized pixels. */
static PamDecoder *open_decoder(const char *path_utf8, int width, int height,
                                int rotation, const int64_t *adapter)
{
    PamDecoder *s;
    AVCodecParameters *params;
    const AVCodec *decoder;
    AVRational rate;
    if (!path_utf8 || !*path_utf8 || !valid_size(width, height) ||
        rotation < 0 || rotation >= 360 || rotation % 90)
        return NULL;
    s = av_mallocz(sizeof(*s));
    if (!s)
        return NULL;
    s->rotation = rotation;
    if (avformat_open_input(&s->input, path_utf8, NULL, NULL) < 0 ||
        avformat_find_stream_info(s->input, NULL) < 0)
        goto fail;

    /* Match the editor's probe and FFmpeg's 0:V:0 selection. */
    for (unsigned i = 0; i < s->input->nb_streams; i++) {
        AVStream *stream = s->input->streams[i];
        if (!s->stream && stream->codecpar->codec_type == AVMEDIA_TYPE_VIDEO &&
            !(stream->disposition & (AV_DISPOSITION_ATTACHED_PIC |
                                     AV_DISPOSITION_TIMED_THUMBNAILS)))
            s->stream = stream;
        else
            stream->discard = AVDISCARD_ALL;
    }
    if (!s->stream || s->stream->time_base.num <= 0 || s->stream->time_base.den <= 0)
        goto fail;
    params = s->stream->codecpar;
    decoder = adapter ? hardware_decoder(params->codec_id)
                      : avcodec_find_decoder(params->codec_id);
    if (!decoder)
        goto fail;
    s->codec = avcodec_alloc_context3(decoder);
    if (!s->codec || avcodec_parameters_to_context(s->codec, params) < 0)
        goto fail;
    if (adapter) {
        if (setup_device(s, *adapter, width, height, rotation) < 0)
            goto fail;
        /* Keep all immediate-context calls on the same worker. */
        s->codec->thread_count = 1;
        s->codec->opaque = s;
        s->codec->get_format = choose_d3d11;
    } else {
        s->codec->thread_count = av_clip(av_cpu_count(), 1, 6);
    }
    s->codec->pkt_timebase = s->stream->time_base;
    if (avcodec_open2(s->codec, decoder, NULL) < 0)
        goto fail;

    s->packet = av_packet_alloc();
    s->frame = av_frame_alloc();
    if (!s->packet || !s->frame)
        goto fail;
    if (!adapter) {
        s->scaler = sws_alloc_context();
        if (!s->scaler || pam_resize(s, width, height) < 0)
            goto fail;
        s->scaler->scaler = SWS_SCALE_BILINEAR;
        s->scaler->threads = 2;
    }

    if (s->input->start_time != AV_NOPTS_VALUE)
        s->origin = s->input->start_time;
    else if (s->stream->start_time != AV_NOPTS_VALUE)
        s->origin = av_rescale_q(s->stream->start_time, s->stream->time_base, AV_TIME_BASE_Q);
    rate = av_guess_frame_rate(s->input, s->stream, NULL);
    s->frame_us = rate.num > 0 && rate.den > 0
        ? av_rescale_q(1, av_inv_q(rate), AV_TIME_BASE_Q) : 33333;
    return s;
fail:
    pam_close(s);
    return NULL;
}

PAM_EXPORT void *pam_open(const char *path, int w, int h, int rotation)
{
    return open_decoder(path, w, h, rotation, NULL);
}

PAM_EXPORT void *pam_open_gpu(const char *path, int w, int h, int rotation, int64_t luid)
{
    return open_decoder(path, w, h, rotation, &luid);
}

PAM_EXPORT uintptr_t pam_handle(PamDecoder *s)
{
    return s ? pam_surface_handle(s->surface) : 0;
}

PAM_EXPORT int pam_store(PamDecoder *s, int slot)
{
    return s ? pam_surface_scale(s->surface, s->frame, slot) : -1;
}

PAM_EXPORT int pam_present(PamDecoder *s, int slot)
{
    return s ? pam_surface_present(s->surface, slot, 0) : -1;
}

PAM_EXPORT int pam_present_still(PamDecoder *s, int slot)
{
    return s ? pam_surface_present(s->surface, slot, 1) : -1;
}

PAM_EXPORT int pam_read(PamDecoder *s, int slot, uint8_t *out)
{
    return s ? pam_surface_read(s->surface, slot, out) : -1;
}

/* Seek to a keyframe at or before target_us. The worker can walk the
 * resulting frames in presentation order without converting pre-roll. */
PAM_EXPORT int pam_seek(void *handle, int64_t target_us)
{
    PamDecoder *s = handle;
    int64_t pts;
    int ret;
    if (!s || target_us < 0)
        return AVERROR(EINVAL);
    pts = av_rescale_q(av_sat_add64(s->origin, target_us),
                       AV_TIME_BASE_Q, s->stream->time_base);
    if (s->stream->start_time != AV_NOPTS_VALUE && pts < s->stream->start_time)
        pts = s->stream->start_time;
    ret = av_seek_frame(s->input, s->stream->index, pts, AVSEEK_FLAG_BACKWARD);
    if (ret < 0)
        return ret;
    avcodec_flush_buffers(s->codec);
    av_frame_unref(s->frame);
    s->draining = 0;
    s->next_us = target_us;
    return 0;
}

/* A NULL packet at end of input drains delayed frames, including the
 * final B-frames needed at the beginning of a reverse pass. */
static int send_next_packet(PamDecoder *s, int64_t first_us, int *input_error)
{
    int ret;
    for (;;) {
        ret = av_read_frame(s->input, s->packet);
        if (ret == AVERROR_EOF && s->input->pb && s->input->pb->error < 0)
            ret = s->input->pb->error;
        if (ret == AVERROR_EOF) {
            s->draining = 1;
            return avcodec_send_packet(s->codec, NULL);
        }
        if (ret < 0) {
            *input_error = ret != AVERROR_INVALIDDATA;
            return ret;
        }
        if (s->packet->stream_index == s->stream->index)
            break;
        av_packet_unref(s->packet);
    }
    /* Non-reference B pictures in the seek pre-roll have no effect on
     * the requested image. Use presentation time, since a packet can be
     * decoded before an earlier picture. Keep a full frame of margin. */
    if (s->surface) {
        s->codec->skip_frame = AVDISCARD_DEFAULT;
        if (first_us > s->frame_us && s->packet->pts != AV_NOPTS_VALUE &&
            (s->codec->codec_id == AV_CODEC_ID_H264 ||
             s->codec->codec_id == AV_CODEC_ID_HEVC)) {
            const int64_t pts = av_rescale_q(s->packet->pts, s->stream->time_base,
                                             AV_TIME_BASE_Q);
            if (av_sat_sub64(pts, s->origin) < first_us - s->frame_us)
                s->codec->skip_frame = AVDISCARD_NONREF;
        }
    }
    ret = avcodec_send_packet(s->codec, s->packet);
    av_packet_unref(s->packet);
    return ret;
}

/* Return a timestamp relative to the media origin or a negative status. */
PAM_EXPORT int64_t pam_next(void *handle, int64_t first_us)
{
    PamDecoder *s = handle;
    AVFrame *frame;
    int64_t pts, timestamp, duration;
    int ret, invalid = 0;
    if (!s)
        return PAM_CODEC_ERROR;
    frame = s->frame;
    for (;;) {
        ret = avcodec_receive_frame(s->codec, frame);
        if (ret == 0)
            break;
        if (ret == AVERROR_EOF)
            return PAM_EOF;
        if (ret == AVERROR(EAGAIN) && !s->draining) {
            int input_error = 0;
            ret = send_next_packet(s, first_us, &input_error);
            if (input_error)
                return PAM_INPUT_ERROR;
            if (ret == 0)
                continue;
        }
        if (s->surface && (s->hardware_rejected || ret == AVERROR_EXTERNAL ||
            FAILED(ID3D11Device_GetDeviceRemovedReason(s->surface->device))))
            return PAM_DEVICE_ERROR;
        /* A damaged packet may fail during demux, send or threaded
         * receive. Only a decoded picture resets the error budget. */
        if (ret != AVERROR_INVALIDDATA)
            return PAM_CODEC_ERROR;
        if (++invalid > 8)
            return PAM_DAMAGED;
    }
    pts = frame->best_effort_timestamp;
    if (pts == AV_NOPTS_VALUE)
        pts = frame->pts;
    timestamp = pts == AV_NOPTS_VALUE ? s->next_us :
        av_sat_sub64(av_rescale_q(pts, s->stream->time_base, AV_TIME_BASE_Q), s->origin);
    duration = frame->duration > 0
        ? av_rescale_q(frame->duration, s->stream->time_base, AV_TIME_BASE_Q)
        : s->frame_us;
    s->next_us = av_sat_add64(timestamp, FFMAX(duration, 1));
    return FFMAX(timestamp, 0);
}

/* Pack the scaled frame into width * height * 4 caller-owned bytes.
 * Pixel steps encode the orientation without branching in the inner loop.
 * A 32-bit little-endian pixel stores alpha in the most significant byte. */
PAM_EXPORT int pam_pixels(void *handle, uint8_t *out_bgra)
{
    PamDecoder *s = handle;
    AVFrame *frame;
    uint32_t *pixels = (uint32_t *)out_bgra;
    int w, h, base, row_step, step, ret;
    if (!s || !s->scaled || !out_bgra || !s->frame->data[0])
        return AVERROR(EINVAL);
    frame = s->scaled;
    frame->flags = s->frame->flags & AV_FRAME_FLAG_INTERLACED;
    ret = sws_scale_frame(s->scaler, frame, s->frame);
    if (ret < 0)
        return ret;
    w = frame->width;
    h = frame->height;
    switch (s->rotation) {
    case 90:  base = h - 1;     row_step = -1; step = h;  break;
    case 180: base = w * h - 1; row_step = -w; step = -1; break;
    case 270: base = (w-1) * h; row_step = 1;  step = -h; break;
    default:  base = 0;         row_step = w;  step = 1;  break;
    }
    for (int y = 0; y < h; y++) {
        const uint32_t *row = (const uint32_t *)(frame->data[0] + y * frame->linesize[0]);
        uint32_t *target = pixels + base + y * row_step;
        for (int x = 0; x < w; x++)
            target[x * step] = row[x] | UINT32_C(0xff000000);
    }
    return 0;
}
