#include "image_clipboard.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <cstdint>
#include <cstring>
#include <limits>
#include <memory>
#include <variant>
#include <vector>

namespace {

using Microsoft::WRL::ComPtr;

struct GlobalMemoryDeleter {
  void operator()(HGLOBAL memory) const { ::GlobalFree(memory); }
};

using GlobalMemory = std::unique_ptr<void, GlobalMemoryDeleter>;

GlobalMemory CopyPng(const std::vector<uint8_t>& bytes) {
  GlobalMemory png(::GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, bytes.size()));
  void* data = png ? ::GlobalLock(png.get()) : nullptr;
  if (!data) {
    return {};
  }
  std::memcpy(data, bytes.data(), bytes.size());
  ::GlobalUnlock(png.get());
  return png;
}

GlobalMemory CreateDib(HGLOBAL png) {
  ComPtr<IStream> stream;
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICFormatConverter> converter;
  if (FAILED(::CreateStreamOnHGlobal(png, FALSE, stream.GetAddressOf())) ||
      FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(factory.GetAddressOf()))) ||
      FAILED(factory->CreateDecoder(GUID_ContainerFormatPng, nullptr,
                                    decoder.GetAddressOf())) ||
      FAILED(
          decoder->Initialize(stream.Get(), WICDecodeMetadataCacheOnDemand)) ||
      FAILED(decoder->GetFrame(0, frame.GetAddressOf())) ||
      FAILED(factory->CreateFormatConverter(converter.GetAddressOf())) ||
      FAILED(converter->Initialize(frame.Get(), GUID_WICPixelFormat24bppBGR,
                                   WICBitmapDitherTypeNone, nullptr, 0,
                                   WICBitmapPaletteTypeCustom))) {
    return {};
  }

  UINT width = 0;
  UINT height = 0;
  constexpr UINT max_dimension = std::numeric_limits<LONG>::max();
  if (FAILED(converter->GetSize(&width, &height)) || width == 0 ||
      height == 0 || width > max_dimension || height > max_dimension) {
    return {};
  }
  // Each scanline in a 24-bit DIB begins on a four-byte boundary.
  const uint64_t stride = (static_cast<uint64_t>(width) * 3 + 3) & ~uint64_t{3};
  const uint64_t image_size = stride * height;
  if (image_size >
      std::numeric_limits<UINT>::max() - sizeof(BITMAPINFOHEADER)) {
    return {};
  }

  BITMAPINFOHEADER header{};
  header.biSize = sizeof(header);
  header.biWidth = static_cast<LONG>(width);
  header.biHeight = -static_cast<LONG>(height);
  header.biPlanes = 1;
  header.biBitCount = 24;
  header.biCompression = BI_RGB;
  header.biSizeImage = static_cast<DWORD>(image_size);

  GlobalMemory dib(::GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT,
                                 sizeof(header) + header.biSizeImage));
  auto* data = dib ? static_cast<BYTE*>(::GlobalLock(dib.get())) : nullptr;
  if (!data) {
    return {};
  }
  std::memcpy(data, &header, sizeof(header));
  const HRESULT copied =
      converter->CopyPixels(nullptr, static_cast<UINT>(stride),
                            header.biSizeImage, data + sizeof(header));
  ::GlobalUnlock(dib.get());
  if (FAILED(copied)) {
    return {};
  }
  return dib;
}

bool PublishFormat(UINT format, GlobalMemory& memory) {
  if (!::SetClipboardData(format, memory.get())) {
    return false;
  }
  memory.release();  // Windows now owns the memory.
  return true;
}

bool WritePng(HWND window, const std::vector<uint8_t>& bytes) {
  auto png = CopyPng(bytes);
  if (!png) {
    return false;
  }
  auto dib = CreateDib(png.get());
  if (!dib || !::OpenClipboard(window)) {
    return false;
  }

  bool written = false;
  if (::EmptyClipboard()) {
    const UINT png_format = ::RegisterClipboardFormatW(L"PNG");
    const bool png_written = png_format != 0 && PublishFormat(png_format, png);
    written = PublishFormat(CF_DIB, dib) || png_written;
  }
  ::CloseClipboard();
  return written;
}

}  // namespace

void RegisterImageClipboard(flutter::BinaryMessenger* messenger, HWND window) {
  flutter::MethodChannel<flutter::EncodableValue> channel(
      messenger, "pam_punk_studio/image_clipboard",
      &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([window](const auto& call, auto result) {
    if (call.method_name() != "writePng") {
      result->NotImplemented();
      return;
    }
    const auto* bytes = std::get_if<std::vector<uint8_t>>(call.arguments());
    if (!bytes || bytes->empty()) {
      result->Error("INVALID_IMAGE", "Expected PNG image data.");
      return;
    }
    if (!WritePng(window, *bytes)) {
      result->Error("CLIPBOARD_WRITE_FAILED", "Cannot copy the image.");
      return;
    }
    result->Success();
  });
}
