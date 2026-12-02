#ifndef RUNNER_IMAGE_PREVIEW_H_
#define RUNNER_IMAGE_PREVIEW_H_

#include <flutter_linux/flutter_linux.h>

// Registers the "musha_viewer/image_preview" channel, which decodes the first
// image of a TIFF with GdkPixbuf and returns a bounded PNG, matching the
// macOS ImageIO channel. Other formats are left to the Dart side.
void image_preview_register(FlBinaryMessenger* messenger);

#endif  // RUNNER_IMAGE_PREVIEW_H_
