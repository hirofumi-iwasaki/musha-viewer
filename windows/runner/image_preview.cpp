#include "image_preview.h"

#include <flutter/standard_method_codec.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <thread>

using Microsoft::WRL::ComPtr;

namespace {

constexpr size_t kMaxBytes = 64 * 1024 * 1024;
constexpr double kMaxPixels = 40000000.0;
constexpr double kMaxSourcePixels = 100000000.0;

bool Failed(HRESULT hr, const char* step, std::string* error) {
  if (SUCCEEDED(hr)) return false;
  char buffer[96];
  snprintf(buffer, sizeof(buffer), "%s failed (0x%08lX)", step,
           static_cast<unsigned long>(hr));
  *error = buffer;
  return true;
}

// TIFF orientation (1-8) as a WIC transform; rotations are clockwise.
WICBitmapTransformOptions TransformFor(USHORT orientation) {
  switch (orientation) {
    case 2:
      return WICBitmapTransformFlipHorizontal;
    case 3:
      return WICBitmapTransformRotate180;
    case 4:
      return WICBitmapTransformFlipVertical;
    case 5:
      return static_cast<WICBitmapTransformOptions>(
          WICBitmapTransformRotate90 | WICBitmapTransformFlipHorizontal);
    case 6:
      return WICBitmapTransformRotate90;
    case 7:
      return static_cast<WICBitmapTransformOptions>(
          WICBitmapTransformRotate270 | WICBitmapTransformFlipHorizontal);
    case 8:
      return WICBitmapTransformRotate270;
    default:
      return WICBitmapTransformRotate0;
  }
}

USHORT ReadOrientation(IWICBitmapFrameDecode* frame) {
  ComPtr<IWICMetadataQueryReader> query;
  if (FAILED(frame->GetMetadataQueryReader(&query))) return 1;
  PROPVARIANT value;
  PropVariantInit(&value);
  USHORT orientation = 1;
  if (SUCCEEDED(query->GetMetadataByName(L"/ifd/{ushort=274}", &value)) &&
      value.vt == VT_UI2) {
    orientation = value.uiVal;
  }
  PropVariantClear(&value);
  return orientation;
}

}  // namespace

std::optional<std::vector<uint8_t>> DecodeTiffPreview(
    const std::vector<uint8_t>& input, std::string* error) {
  if (input.empty() || input.size() > kMaxBytes) {
    *error = "Input exceeds limits";
    return std::nullopt;
  }
  ComPtr<IWICImagingFactory> factory;
  if (Failed(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)),
             "WIC factory", error)) {
    return std::nullopt;
  }
  ComPtr<IWICStream> stream;
  if (Failed(factory->CreateStream(&stream), "CreateStream", error) ||
      Failed(stream->InitializeFromMemory(const_cast<BYTE*>(input.data()),
                                          static_cast<DWORD>(input.size())),
             "InitializeFromMemory", error)) {
    return std::nullopt;
  }
  ComPtr<IWICBitmapDecoder> decoder;
  if (Failed(factory->CreateDecoderFromStream(
                 stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand,
                 &decoder),
             "TIFF decoder", error)) {
    return std::nullopt;
  }
  GUID container = {};
  if (Failed(decoder->GetContainerFormat(&container), "GetContainerFormat",
             error)) {
    return std::nullopt;
  }
  if (container != GUID_ContainerFormatTiff) {
    *error = "Not a TIFF image";
    return std::nullopt;
  }
  ComPtr<IWICBitmapFrameDecode> frame;
  if (Failed(decoder->GetFrame(0, &frame), "GetFrame", error)) {
    return std::nullopt;
  }
  UINT width = 0, height = 0;
  if (Failed(frame->GetSize(&width, &height), "GetSize", error)) {
    return std::nullopt;
  }
  double pixels = static_cast<double>(width) * height;
  if (width == 0 || height == 0 || pixels > kMaxSourcePixels) {
    *error = "Image dimensions exceed limits";
    return std::nullopt;
  }

  ComPtr<IWICBitmapSource> source = frame;
  if (pixels > kMaxPixels) {
    double factor = std::sqrt(kMaxPixels / pixels);
    UINT scaled_width = std::max<UINT>(1, static_cast<UINT>(width * factor));
    UINT scaled_height = std::max<UINT>(1, static_cast<UINT>(height * factor));
    ComPtr<IWICBitmapScaler> scaler;
    if (Failed(factory->CreateBitmapScaler(&scaler), "CreateBitmapScaler",
               error) ||
        Failed(scaler->Initialize(source.Get(), scaled_width, scaled_height,
                                  WICBitmapInterpolationModeFant),
               "Scale", error)) {
      return std::nullopt;
    }
    source = scaler;
  }
  ComPtr<IWICFormatConverter> converter;
  if (Failed(factory->CreateFormatConverter(&converter),
             "CreateFormatConverter", error) ||
      Failed(converter->Initialize(source.Get(), GUID_WICPixelFormat32bppBGRA,
                                   WICBitmapDitherTypeNone, nullptr, 0.0,
                                   WICBitmapPaletteTypeCustom),
             "Convert", error)) {
    return std::nullopt;
  }
  source = converter;
  WICBitmapTransformOptions transform = TransformFor(ReadOrientation(frame.Get()));
  if (transform != WICBitmapTransformRotate0) {
    ComPtr<IWICBitmapFlipRotator> rotator;
    if (Failed(factory->CreateBitmapFlipRotator(&rotator), "FlipRotator",
               error) ||
        Failed(rotator->Initialize(source.Get(), transform), "Rotate", error)) {
      return std::nullopt;
    }
    source = rotator;
  }

  ComPtr<IStream> output;
  if (Failed(CreateStreamOnHGlobal(nullptr, TRUE, &output), "Output stream",
             error)) {
    return std::nullopt;
  }
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> encoded;
  UINT out_width = 0, out_height = 0;
  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
  if (Failed(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr,
                                    &encoder),
             "PNG encoder", error) ||
      Failed(encoder->Initialize(output.Get(), WICBitmapEncoderNoCache),
             "Encoder init", error) ||
      Failed(encoder->CreateNewFrame(&encoded, nullptr), "New frame", error) ||
      Failed(encoded->Initialize(nullptr), "Frame init", error) ||
      Failed(source->GetSize(&out_width, &out_height), "Output size", error) ||
      Failed(encoded->SetSize(out_width, out_height), "SetSize", error) ||
      Failed(encoded->SetPixelFormat(&format), "SetPixelFormat", error) ||
      Failed(encoded->WriteSource(source.Get(), nullptr), "WriteSource",
             error) ||
      Failed(encoded->Commit(), "Frame commit", error) ||
      Failed(encoder->Commit(), "Encoder commit", error)) {
    return std::nullopt;
  }
  HGLOBAL memory = nullptr;
  if (Failed(GetHGlobalFromStream(output.Get(), &memory), "Output memory",
             error)) {
    return std::nullopt;
  }
  STATSTG stat = {};
  if (Failed(output->Stat(&stat, STATFLAG_NONAME), "Output stat", error)) {
    return std::nullopt;
  }
  size_t size = static_cast<size_t>(stat.cbSize.QuadPart);
  if (size > kMaxBytes) {
    *error = "Preview exceeds limits";
    return std::nullopt;
  }
  const uint8_t* bytes = static_cast<const uint8_t*>(GlobalLock(memory));
  if (bytes == nullptr) {
    *error = "Output lock failed";
    return std::nullopt;
  }
  std::vector<uint8_t> png(bytes, bytes + size);
  GlobalUnlock(memory);
  return png;
}

ImagePreview::ImagePreview(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "musha_viewer/image_preview",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto* input =
            std::get_if<std::vector<uint8_t>>(call.arguments());
        if (call.method_name() != "decode" || input == nullptr) {
          result->NotImplemented();
          return;
        }
        uint64_t id = next_id_++;
        pending_[id] = std::move(result);
        std::thread([shared = shared_, window = window_, id,
                     data = *input]() {
          HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
          Outcome outcome;
          outcome.png = DecodeTiffPreview(data, &outcome.error);
          if (SUCCEEDED(com)) CoUninitialize();
          {
            std::lock_guard<std::mutex> lock(shared->mutex);
            shared->done[id] = std::move(outcome);
          }
          PostMessage(window, kDoneMessage, static_cast<WPARAM>(id), 0);
        }).detach();
      });
}

ImagePreview::~ImagePreview() {
  channel_->SetMethodCallHandler(nullptr);
}

void ImagePreview::Complete(uint64_t id) {
  auto pending = pending_.find(id);
  if (pending == pending_.end()) return;
  Outcome outcome;
  {
    std::lock_guard<std::mutex> lock(shared_->mutex);
    auto done = shared_->done.find(id);
    if (done == shared_->done.end()) return;
    outcome = std::move(done->second);
    shared_->done.erase(done);
  }
  auto result = std::move(pending->second);
  pending_.erase(pending);
  if (outcome.png) {
    result->Success(flutter::EncodableValue(std::move(*outcome.png)));
  } else {
    result->Error("preview_unavailable", outcome.error);
  }
}
