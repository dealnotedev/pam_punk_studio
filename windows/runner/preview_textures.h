#ifndef RUNNER_PREVIEW_TEXTURES_H_
#define RUNNER_PREVIEW_TEXTURES_H_

#include <d3d11.h>
#include <flutter/flutter_engine.h>
#include <flutter/method_channel.h>
#include <wrl/client.h>

#include <map>
#include <memory>

// Imports the decoder's shared surfaces on Flutter's own DXGI adapter.
// The platform thread owns the registry. The raster thread only reads
// immutable surface descriptors until Flutter retires each texture.
class PreviewTextures {
 public:
  explicit PreviewTextures(flutter::FlutterEngine* engine);
  ~PreviewTextures();

 private:
  struct Surface;
  flutter::EncodableValue Register(const flutter::EncodableValue* arguments);
  void Unregister(int64_t id);

  flutter::MethodChannel<flutter::EncodableValue> channel_;
  FlutterDesktopTextureRegistrarRef registrar_;
  Microsoft::WRL::ComPtr<IDXGIAdapter> adapter_;
  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  std::map<int64_t, std::unique_ptr<Surface>> surfaces_;
};

#endif  // RUNNER_PREVIEW_TEXTURES_H_
