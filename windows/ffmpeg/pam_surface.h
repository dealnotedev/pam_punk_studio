/*
 * Pam Punk Studio live preview surfaces.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * The decoder worker owns the D3D11 immediate context. Slots hold scaled
 * images, never decoder surfaces. A single shared texture keeps its handle
 * across seeks, cache eviction and changes of playback direction.
 */
#ifndef PAM_SURFACE_H
#define PAM_SURFACE_H

#include <d3d11_3.h>
#include <string.h>

#define PAM_SURFACE_SLOTS 180

typedef struct PamSlot {
    ID3D11Texture2D *texture;
    ID3D11VideoProcessorOutputView *view;
} PamSlot;

typedef struct PamSurface {
    ID3D11Device *device;
    ID3D11DeviceContext *context;
    ID3D11DeviceContext3 *submit;
    HANDLE ready;
    ID3D11VideoDevice *video;
    ID3D11VideoContext *commands;
    ID3D11VideoProcessorEnumerator *formats;
    ID3D11VideoProcessor *processor;
    ID3D11Texture2D *shared;
    ID3D11Texture2D *staging;
    HANDLE handle;
    UINT width, height, input_width, input_height;
    int rotation;
    PamSlot slots[PAM_SURFACE_SLOTS];
} PamSurface;

#define PAM_RELEASE(ptr) do {                  \
    if (ptr) {                                 \
        (ptr)->lpVtbl->Release(ptr);           \
        (ptr) = NULL;                          \
    }                                          \
} while (0)

static void pam_surface_reset_processor(PamSurface *s)
{
    for (int i = 0; i < PAM_SURFACE_SLOTS; i++)
        PAM_RELEASE(s->slots[i].view);
    PAM_RELEASE(s->processor);
    PAM_RELEASE(s->formats);
}

static void pam_surface_free(PamSurface *s)
{
    if (!s)
        return;
    pam_surface_reset_processor(s);
    for (int i = 0; i < PAM_SURFACE_SLOTS; i++)
        PAM_RELEASE(s->slots[i].texture);
    /* GetSharedHandle returns a legacy DXGI handle owned by the resource. */
    PAM_RELEASE(s->shared);
    PAM_RELEASE(s->staging);
    PAM_RELEASE(s->commands);
    PAM_RELEASE(s->submit);
    if (s->ready)
        CloseHandle(s->ready);
    PAM_RELEASE(s->video);
    PAM_RELEASE(s->context);
    PAM_RELEASE(s->device);
    av_free(s);
}

static HRESULT pam_surface_texture(PamSurface *s, ID3D11Texture2D **texture,
                                   UINT bind, UINT misc)
{
    D3D11_TEXTURE2D_DESC desc = {
        .Width = s->width, .Height = s->height,
        .MipLevels = 1, .ArraySize = 1,
        .Format = DXGI_FORMAT_B8G8R8A8_UNORM,
        .SampleDesc = { 1, 0 },
        .Usage = bind ? D3D11_USAGE_DEFAULT : D3D11_USAGE_STAGING,
        .BindFlags = bind,
        .CPUAccessFlags = bind ? 0 : D3D11_CPU_ACCESS_READ,
        .MiscFlags = misc,
    };
    return ID3D11Device_CreateTexture2D(s->device, &desc, NULL, texture);
}

static PamSurface *pam_surface_create(ID3D11Device *device, int width,
                                      int height, int clockwise_rotation)
{
    IDXGIResource *resource = NULL;
    PamSurface *s;
    if (!device || width <= 0 || height <= 0 || clockwise_rotation < 0 ||
        clockwise_rotation >= 360 || clockwise_rotation % 90)
        return NULL;
    s = av_mallocz(sizeof(*s));
    if (!s)
        return NULL;
    s->width = width;
    s->height = height;
    s->rotation = clockwise_rotation;
    s->device = device;
    ID3D11Device_AddRef(device);
    ID3D11Device_GetImmediateContext(device, &s->context);
    s->ready = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (!s->context || !s->ready ||
        FAILED(ID3D11DeviceContext_QueryInterface(s->context, &IID_ID3D11DeviceContext3,
                                                   (void **)&s->submit)) ||
        FAILED(ID3D11Device_QueryInterface(device, &IID_ID3D11VideoDevice,
                                            (void **)&s->video)) ||
        FAILED(ID3D11DeviceContext_QueryInterface(s->context, &IID_ID3D11VideoContext,
                                                   (void **)&s->commands)) ||
        FAILED(pam_surface_texture(s, &s->shared,
                                   D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE,
                                   D3D11_RESOURCE_MISC_SHARED)) ||
        FAILED(ID3D11Texture2D_QueryInterface(s->shared, &IID_IDXGIResource,
                                               (void **)&resource)))
        goto fail;
    HRESULT hr = IDXGIResource_GetSharedHandle(resource, &s->handle);
    IDXGIResource_Release(resource);
    if (FAILED(hr) || !s->handle)
        goto fail;
    return s;
fail:
    pam_surface_free(s);
    return NULL;
}

static uintptr_t pam_surface_handle(PamSurface *s)
{
    return s ? (uintptr_t)s->handle : 0;
}

static int pam_surface_processor(PamSurface *s, const D3D11_TEXTURE2D_DESC *input)
{
    if (s->processor && s->input_width == input->Width && s->input_height == input->Height)
        return 0;
    pam_surface_reset_processor(s);
    D3D11_VIDEO_PROCESSOR_CONTENT_DESC desc = {
        .InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE,
        .InputFrameRate = { 60, 1 },
        .InputWidth = input->Width, .InputHeight = input->Height,
        .OutputFrameRate = { 60, 1 },
        .OutputWidth = s->width, .OutputHeight = s->height,
        .Usage = D3D11_VIDEO_USAGE_OPTIMAL_SPEED,
    };
    D3D11_VIDEO_PROCESSOR_CAPS caps;
    if (FAILED(ID3D11VideoDevice_CreateVideoProcessorEnumerator(s->video, &desc,
                                                                &s->formats)) ||
        FAILED(ID3D11VideoProcessorEnumerator_GetVideoProcessorCaps(s->formats, &caps)) ||
        (s->rotation && !(caps.FeatureCaps & D3D11_VIDEO_PROCESSOR_FEATURE_CAPS_ROTATION)) ||
        FAILED(ID3D11VideoDevice_CreateVideoProcessor(s->video, s->formats, 0,
                                                      &s->processor)))
        return -1;
    s->input_width = input->Width;
    s->input_height = input->Height;
    ID3D11VideoContext *ctx = s->commands;
    ID3D11VideoProcessor *vp = s->processor;
    RECT dest = { 0, 0, (LONG)s->width, (LONG)s->height };
    D3D11_VIDEO_PROCESSOR_COLOR_SPACE rgb = {
        .Nominal_Range = D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255,
    };
    ID3D11VideoContext_VideoProcessorSetStreamAutoProcessingMode(ctx, vp, 0, FALSE);
    ID3D11VideoContext_VideoProcessorSetStreamFrameFormat(ctx, vp, 0,
                                                        D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
    ID3D11VideoContext_VideoProcessorSetStreamDestRect(ctx, vp, 0, TRUE, &dest);
    ID3D11VideoContext_VideoProcessorSetOutputTargetRect(ctx, vp, TRUE, &dest);
    ID3D11VideoContext_VideoProcessorSetOutputAlphaFillMode(ctx, vp,
                                                     D3D11_VIDEO_PROCESSOR_ALPHA_FILL_MODE_OPAQUE, 0);
    ID3D11VideoContext_VideoProcessorSetOutputColorSpace(ctx, vp, &rgb);
    if (s->rotation)
        ID3D11VideoContext_VideoProcessorSetStreamRotation(ctx, vp, 0, TRUE,
                                    (D3D11_VIDEO_PROCESSOR_ROTATION)(s->rotation / 90));
    return 0;
}

static int pam_surface_scale(PamSurface *s, AVFrame *frame, int slot)
{
    if (!s || !frame || frame->format != AV_PIX_FMT_D3D11 || !frame->data[0] ||
        slot < 0 || slot >= PAM_SURFACE_SLOTS || frame->width <= 0 || frame->height <= 0)
        return -1;
    /* The D3D11 processor's color-space flags describe BT.601 and BT.709.
     * Let the software path handle other matrices and HDR transfer curves.
     * Unspecified YUV uses the same BT.601 default as the software scaler. */
    if ((frame->colorspace != AVCOL_SPC_UNSPECIFIED &&
         frame->colorspace != AVCOL_SPC_BT470BG &&
         frame->colorspace != AVCOL_SPC_SMPTE170M &&
         frame->colorspace != AVCOL_SPC_BT709) ||
        frame->color_trc == AVCOL_TRC_SMPTE2084 ||
        frame->color_trc == AVCOL_TRC_ARIB_STD_B67)
        return -1;
    ID3D11Texture2D *texture = (ID3D11Texture2D *)frame->data[0];
    uintptr_t slice = (uintptr_t)frame->data[1];
    D3D11_TEXTURE2D_DESC input;
    ID3D11Texture2D_GetDesc(texture, &input);
    if ((input.Format != DXGI_FORMAT_NV12 && input.Format != DXGI_FORMAT_P010) ||
        slice >= input.ArraySize || (UINT)frame->width > input.Width ||
        (UINT)frame->height > input.Height || pam_surface_processor(s, &input) < 0)
        return -1;

    /* Coded surfaces can include macroblock padding beyond the visible area.
     * Hardware frames may also retain unapplied leading crop offsets. */
    const UINT w = frame->width, h = frame->height;
    if (frame->crop_left >= w || frame->crop_right >= w - frame->crop_left ||
        frame->crop_top >= h || frame->crop_bottom >= h - frame->crop_top)
        return -1;
    RECT src = { (LONG)frame->crop_left, (LONG)frame->crop_top,
                 (LONG)(w - frame->crop_right), (LONG)(h - frame->crop_bottom) };
    D3D11_VIDEO_PROCESSOR_COLOR_SPACE yuv = {
        .YCbCr_Matrix = frame->colorspace == AVCOL_SPC_BT709,
        .Nominal_Range = frame->color_range == AVCOL_RANGE_JPEG
            ? D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255
            : D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235,
    };
    ID3D11VideoContext_VideoProcessorSetStreamSourceRect(s->commands, s->processor,
                                                        0, TRUE, &src);
    ID3D11VideoContext_VideoProcessorSetStreamColorSpace(s->commands, s->processor,
                                                        0, &yuv);
    PamSlot *out = &s->slots[slot];
    D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC target = {
        .ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D,
    };
    if (!out->texture &&
        FAILED(pam_surface_texture(s, &out->texture, D3D11_BIND_RENDER_TARGET, 0)))
        return -1;
    if (!out->view &&
        FAILED(ID3D11VideoDevice_CreateVideoProcessorOutputView(s->video,
                 (ID3D11Resource *)out->texture, s->formats, &target, &out->view)))
        return -1;
    D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC view = {
        .ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D,
        .Texture2D.ArraySlice = (UINT)slice,
    };
    D3D11_VIDEO_PROCESSOR_STREAM stream = { .Enable = TRUE };
    if (FAILED(ID3D11VideoDevice_CreateVideoProcessorInputView(s->video,
              (ID3D11Resource *)texture, s->formats, &view, &stream.pInputSurface)))
        return -1;
    HRESULT hr = ID3D11VideoContext_VideoProcessorBlt(s->commands, s->processor,
                                                      out->view, 0, 1, &stream);
    ID3D11VideoProcessorInputView_Release(stream.pInputSurface);
    return FAILED(hr) ? -1 : 0;
}

static int pam_surface_present(PamSurface *s, int slot, int still)
{
    if (!s || slot < 0 || slot >= PAM_SURFACE_SLOTS || !s->slots[slot].texture)
        return -1;
    ID3D11DeviceContext_CopyResource(s->context, (ID3D11Resource *)s->shared,
                                    (ID3D11Resource *)s->slots[slot].texture);
    if (still) {
        /* Flutter samples this texture on another device. A paused seek may
         * get just one paint. Wait on the decoder worker before notifying
         * Flutter and let the worker retry in software if the GPU stalls. */
        ID3D11DeviceContext3_Flush1(s->submit, D3D11_CONTEXT_TYPE_ALL, s->ready);
        if (WaitForSingleObject(s->ready, 1000) != WAIT_OBJECT_0)
            return -1;
    } else {
        ID3D11DeviceContext_Flush(s->context);
    }
    return FAILED(ID3D11Device_GetDeviceRemovedReason(s->device)) ? -1 : 0;
}

/* Read back only on explicit request. Slot -1 snapshots the shared texture
 * independently of any prefetch activity in the cache. */
static int pam_surface_read(PamSurface *s, int slot, uint8_t *bgra)
{
    if (!s || !bgra || slot < -1 || slot >= PAM_SURFACE_SLOTS)
        return -1;
    ID3D11Texture2D *source = slot == -1 ? s->shared : s->slots[slot].texture;
    if (!source || (!s->staging && FAILED(pam_surface_texture(s, &s->staging, 0, 0))))
        return -1;
    ID3D11Resource *staging = (ID3D11Resource *)s->staging;
    D3D11_MAPPED_SUBRESOURCE mapped;
    ID3D11DeviceContext_CopyResource(s->context, staging, (ID3D11Resource *)source);
    if (FAILED(ID3D11DeviceContext_Map(s->context, staging, 0, D3D11_MAP_READ, 0, &mapped)))
        return -1;
    const size_t row = s->width * 4;
    for (UINT y = 0; y < s->height; y++)
        memcpy(bgra + y * row, (const uint8_t *)mapped.pData + y * mapped.RowPitch, row);
    ID3D11DeviceContext_Unmap(s->context, staging, 0);
    return 0;
}

#undef PAM_RELEASE
#endif
