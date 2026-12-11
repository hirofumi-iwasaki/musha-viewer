#ifndef RUNNER_IMAGE_PREVIEW_H_
#define RUNNER_IMAGE_PREVIEW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

// Implements the "musha_viewer/image_preview" channel with the Windows
// Imaging Component: the first frame of a TIFF is oriented, scaled to at most
// 40 megapixels and returned as PNG, matching the macOS ImageIO channel.
// Decoding runs on a worker thread; results are delivered on the platform
// thread through a window message.
class ImagePreview {
 public:
  static constexpr UINT kDoneMessage = WM_APP + 0x4d56;

  ImagePreview(flutter::BinaryMessenger* messenger, HWND window);
  ~ImagePreview();

  // Called from the window procedure for kDoneMessage.
  void Complete(uint64_t id);

 private:
  struct Outcome {
    std::optional<std::vector<uint8_t>> png;
    std::string error;
  };

  // Shared with worker threads, which may finish after this object is gone.
  struct Shared {
    std::mutex mutex;
    std::map<uint64_t, Outcome> done;
  };

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND window_;
  std::shared_ptr<Shared> shared_ = std::make_shared<Shared>();
  uint64_t next_id_ = 1;
  // Accessed on the platform thread only.
  std::map<uint64_t,
           std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>>
      pending_;
};

// Decodes a TIFF with WIC. Exposed for testing.
std::optional<std::vector<uint8_t>> DecodeTiffPreview(
    const std::vector<uint8_t>& input, std::string* error);

#endif  // RUNNER_IMAGE_PREVIEW_H_
