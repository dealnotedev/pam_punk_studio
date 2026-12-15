/*
 * Pam Punk Studio live video decoder for FFmpeg 9.1.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * One handle belongs to one decoding worker. Decode and pixel conversion
 * are separate so that pre-roll and skipped frames cost no BGRA transfer.
 */

#include <stdint.h>

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/common.h>
#include <libavutil/cpu.h>
#include <libavutil/mem.h>
#include <libswscale/swscale.h>

#define PAM_EXPORT __declspec(dllexport)

typedef struct PamDecoder {
    AVFormatContext *input;
    AVStream *stream;
    AVCodecContext *codec;
    AVPacket *packet;
    AVFrame *frame;
    AVFrame *scaled;
    struct SwsContext *scaler;
    int rotation;
    int draining;
    int64_t origin;
    int64_t frame_us;
    int64_t next_us;
} PamDecoder;

PAM_EXPORT void pam_close(void *handle)
{
    PamDecoder *s = handle;
    if (!s)
        return;
    sws_free_context(&s->scaler);
    av_frame_free(&s->scaled);
    av_frame_free(&s->frame);
    av_packet_free(&s->packet);
    avcodec_free_context(&s->codec);
    avformat_close_input(&s->input);
    av_free(s);
}

/* The caller computes the square-pixel display size including rotation.
 * Accept clockwise quarter turns. Scale before rotating so that even a
 * portrait preview of a UHD recording only rotates preview-sized pixels. */
PAM_EXPORT void *pam_open(const char *path_utf8, int width, int height, int rotation)
{
    PamDecoder *s;
    AVCodecParameters *params;
    const AVCodec *decoder;
    AVRational rate;
    const int transpose = rotation == 90 || rotation == 270;

    if (!path_utf8 || !*path_utf8 || width <= 0 || height <= 0 ||
        width > 960 || height > 960 ||
        (rotation != 0 && rotation != 180 && !transpose))
        return NULL;
    s = av_mallocz(sizeof(*s));
    if (!s)
        return NULL;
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
    decoder = avcodec_find_decoder(params->codec_id);
    if (!decoder)
        goto fail;
    s->codec = avcodec_alloc_context3(decoder);
    if (!s->codec || avcodec_parameters_to_context(s->codec, params) < 0)
        goto fail;
    /* Cap decoder latency and retained source frames on high-core machines. */
    s->codec->thread_count = av_clip(av_cpu_count(), 1, 6);
    s->codec->pkt_timebase = s->stream->time_base;
    if (avcodec_open2(s->codec, decoder, NULL) < 0)
        goto fail;

    s->packet = av_packet_alloc();
    s->frame = av_frame_alloc();
    s->scaled = av_frame_alloc();
    s->scaler = sws_alloc_context();
    if (!s->packet || !s->frame || !s->scaled || !s->scaler)
        goto fail;
    s->scaler->scaler = SWS_SCALE_BILINEAR;
    s->scaler->threads = 2;
    s->rotation = rotation;
    s->scaled->width = transpose ? height : width;
    s->scaled->height = transpose ? width : height;
    s->scaled->format = AV_PIX_FMT_BGRA;
    s->scaled->colorspace = AVCOL_SPC_RGB;
    s->scaled->color_range = AVCOL_RANGE_JPEG;
    if (av_frame_get_buffer(s->scaled, 32) < 0)
        goto fail;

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
static int send_next_packet(PamDecoder *s)
{
    int ret;
    for (;;) {
        ret = av_read_frame(s->input, s->packet);
        if (ret == AVERROR_EOF) {
            s->draining = 1;
            return avcodec_send_packet(s->codec, NULL);
        }
        if (ret < 0)
            return ret;
        if (s->packet->stream_index == s->stream->index)
            break;
        av_packet_unref(s->packet);
    }
    ret = avcodec_send_packet(s->codec, s->packet);
    av_packet_unref(s->packet);
    return ret;
}

/* Return a timestamp relative to the media origin, -1 at EOF, -2 on error. */
PAM_EXPORT int64_t pam_next(void *handle)
{
    PamDecoder *s = handle;
    AVFrame *frame;
    int64_t pts, timestamp, duration;
    int ret;
    if (!s)
        return -2;
    frame = s->frame;
    for (;;) {
        ret = avcodec_receive_frame(s->codec, frame);
        if (ret == 0)
            break;
        if (ret == AVERROR_EOF)
            return -1;
        if (ret != AVERROR(EAGAIN) || s->draining || send_next_packet(s) < 0)
            return -2;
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
    if (!s || !out_bgra || !s->frame->data[0])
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
