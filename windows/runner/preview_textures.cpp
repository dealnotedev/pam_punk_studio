#include "preview_textures.h"

#include <dxgi1_4.h>
#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <cstring>
#include <variant>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

int64_t ReadInt(const EncodableMap& args, const char* key) {
  const auto it = args.find(EncodableValue(key));
  return it == args.end() ? 0 : it->second.TryGetLongValue().value_or(0);
}

// Read the process budget only when requested, without creating a D3D device
// or synchronizing the command queue. On a unified-memory adapter the local
// segment includes shared RAM even when DedicatedVideoMemory is zero.
EncodableValue MemoryInfo(IDXGIAdapter* adapter, const DXGI_ADAPTER_DESC& desc) {
  Microsoft::WRL::ComPtr<IDXGIAdapter3> metrics;
  DXGI_QUERY_VIDEO_MEMORY_INFO info{};
  if (FAILED(adapter->QueryInterface(IID_PPV_ARGS(metrics.GetAddressOf()))) ||
      FAILED(metrics->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL,
                                           &info)) ||
      !info.Budget) {
    return {};
  }
  return EncodableValue(EncodableMap{
      {EncodableValue("dedicated"),
       EncodableValue(static_cast<int64_t>(desc.DedicatedVideoMemory))},
      {EncodableValue("budget"),
       EncodableValue(static_cast<int64_t>(info.Budget))},
      {EncodableValue("usage"),
       EncodableValue(static_cast<int64_t>(info.CurrentUsage))},
  });
}

}  // namespace

struct PreviewTextures::Surface {
  Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
  FlutterDesktopGpuSurfaceDescriptor descriptor{};
};

PreviewTextures::PreviewTextures(flutter::FlutterEngine* engine)
    : channel_(engine->messenger(), "pam_punk_studio/preview",
               &flutter::StandardMethodCodec::GetInstance()),
      registrar_(FlutterDesktopRegistrarGetTextureRegistrar(
          engine->GetRegistrarForPlugin("PamPreviewTextures"))) {
  channel_.SetMethodCallHandler([this, engine](const auto& call, auto result) {
    const auto& method = call.method_name();
    if (method == "adapter" || method == "memory") {
      DXGI_ADAPTER_DESC desc{};
      if (!registrar_ ||
          (!adapter_ && !engine->GetGraphicsAdapter(adapter_.GetAddressOf())) ||
          !adapter_ || FAILED(adapter_->GetDesc(&desc))) {
        result->Success();
        return;
      }
      if (method == "memory") {
        result->Success(MemoryInfo(adapter_.Get(), desc));
        return;
      }
      int64_t luid;
      static_assert(sizeof(luid) == sizeof(desc.AdapterLuid));
      std::memcpy(&luid, &desc.AdapterLuid, sizeof(luid));
      result->Success(EncodableValue(luid));
      return;
    }
    if (method == "register") {
      result->Success(Register(call.arguments()));
      return;
    }
    const auto id = call.arguments()
                        ? call.arguments()->TryGetLongValue().value_or(-1)
                        : -1;
    if (method == "present") {
      const bool ready =
          surfaces_.count(id) && device_ &&
          SUCCEEDED(device_->GetDeviceRemovedReason()) &&
          FlutterDesktopTextureRegistrarMarkExternalTextureFrameAvailable(
              registrar_, id);
      result->Success(EncodableValue(ready));
    } else if (method == "unregister") {
      Unregister(id);
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

PreviewTextures::~PreviewTextures() {
  channel_.SetMethodCallHandler(nullptr);
  while (!surfaces_.empty()) {
    Unregister(surfaces_.begin()->first);
  }
}

EncodableValue PreviewTextures::Register(const EncodableValue* arguments) {
  const auto* args = arguments ? std::get_if<EncodableMap>(arguments) : nullptr;
  if (!args || !adapter_ || !registrar_) {
    return {};
  }
  const auto handle = reinterpret_cast<HANDLE>(ReadInt(*args, "handle"));
  const auto width = ReadInt(*args, "width");
  const auto height = ReadInt(*args, "height");
  if (!handle || width <= 0 || height <= 0) {
    return {};
  }

  // A legacy DXGI shared handle is valid only while the resource lives.
  // Open it once and retain our own reference so the worker can close or
  // replace its decoder independently of Flutter's raster thread.
  if (!device_ || FAILED(device_->GetDeviceRemovedReason())) {
    if (FAILED(D3D11CreateDevice(
            adapter_.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION,
            device_.ReleaseAndGetAddressOf(), nullptr, nullptr))) {
      return {};
    }
  }
  auto surface = std::make_unique<Surface>();
  if (FAILED(device_->OpenSharedResource(
          handle, IID_PPV_ARGS(surface->texture.GetAddressOf())))) {
    return {};
  }
  D3D11_TEXTURE2D_DESC desc{};
  surface->texture->GetDesc(&desc);
  if (width != desc.Width || height != desc.Height ||
      desc.Format != DXGI_FORMAT_B8G8R8A8_UNORM) {
    return {};
  }
  auto& descriptor = surface->descriptor;
  descriptor.struct_size = sizeof(descriptor);
  descriptor.handle = handle;
  descriptor.width = descriptor.visible_width = desc.Width;
  descriptor.height = descriptor.visible_height = desc.Height;
  descriptor.format = kFlutterDesktopPixelFormatBGRA8888;

  FlutterDesktopTextureInfo info{};
  info.type = kFlutterDesktopGpuSurfaceTexture;
  auto& config = info.gpu_surface_config;
  config.struct_size = sizeof(config);
  config.type = kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle;
  config.user_data = surface.get();
  config.callback = [](size_t, size_t, void* data)
      -> const FlutterDesktopGpuSurfaceDescriptor* {
    return &static_cast<Surface*>(data)->descriptor;
  };
  const auto id =
      FlutterDesktopTextureRegistrarRegisterExternalTexture(registrar_, &info);
  if (id < 0) {
    return {};
  }
  surfaces_.emplace(id, std::move(surface));
  return EncodableValue(id);
}

void PreviewTextures::Unregister(int64_t id) {
  auto node = surfaces_.extract(id);
  if (node.empty()) {
    return;
  }
  // Completion may run after the window has closed. Only the surface
  // itself is needed on the raster thread.
  FlutterDesktopTextureRegistrarUnregisterExternalTexture(
      registrar_, id, [](void* data) { delete static_cast<Surface*>(data); },
      node.mapped().release());
}
