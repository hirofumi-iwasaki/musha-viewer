#include "image_preview.h"

#include <gdk-pixbuf/gdk-pixbuf.h>

#include <cmath>

namespace {

constexpr gsize kMaxBytes = 64 * 1024 * 1024;
constexpr double kMaxPixels = 40000000.0;
// Larger sources are rejected before GdkPixbuf allocates them.
constexpr double kMaxSourcePixels = 100000000.0;

FlMethodChannel* channel = nullptr;

void on_size_prepared(GdkPixbufLoader* loader, gint width, gint height,
                      gpointer user_data) {
  auto* too_large = static_cast<gboolean*>(user_data);
  double pixels = static_cast<double>(width) * height;
  if (width <= 0 || height <= 0 || pixels > kMaxSourcePixels) {
    *too_large = TRUE;
    // A zero size makes the loader stop before allocating the image.
    gdk_pixbuf_loader_set_size(loader, 0, 0);
  }
}

GBytes* decode(GBytes* input, GError** error) {
  gsize length = 0;
  const guint8* data =
      static_cast<const guint8*>(g_bytes_get_data(input, &length));
  if (length == 0 || length > kMaxBytes) {
    g_set_error(error, G_IO_ERROR, G_IO_ERROR_INVALID_DATA,
                "Input exceeds limits");
    return nullptr;
  }
  g_autoptr(GdkPixbufLoader) loader =
      gdk_pixbuf_loader_new_with_type("tiff", error);
  if (loader == nullptr) return nullptr;
  gboolean too_large = FALSE;
  g_signal_connect(loader, "size-prepared", G_CALLBACK(on_size_prepared),
                   &too_large);
  gboolean written = gdk_pixbuf_loader_write(loader, data, length, error);
  gboolean closed = gdk_pixbuf_loader_close(loader, nullptr);
  if (too_large) {
    g_clear_error(error);
    g_set_error(error, G_IO_ERROR, G_IO_ERROR_INVALID_DATA,
                "Image dimensions exceed limits");
    return nullptr;
  }
  if (!written) return nullptr;
  if (!closed) {
    g_set_error(error, G_IO_ERROR, G_IO_ERROR_INVALID_DATA,
                "TIFF could not be decoded");
    return nullptr;
  }
  GdkPixbuf* decoded = gdk_pixbuf_loader_get_pixbuf(loader);
  if (decoded == nullptr) {
    g_set_error(error, G_IO_ERROR, G_IO_ERROR_INVALID_DATA, "No image");
    return nullptr;
  }
  g_autoptr(GdkPixbuf) oriented =
      gdk_pixbuf_apply_embedded_orientation(decoded);
  int width = gdk_pixbuf_get_width(oriented);
  int height = gdk_pixbuf_get_height(oriented);
  double pixels = static_cast<double>(width) * height;
  g_autoptr(GdkPixbuf) scaled = nullptr;
  if (pixels > kMaxPixels) {
    double factor = std::sqrt(kMaxPixels / pixels);
    scaled = gdk_pixbuf_scale_simple(
        oriented, MAX(1, static_cast<int>(std::floor(width * factor))),
        MAX(1, static_cast<int>(std::floor(height * factor))),
        GDK_INTERP_BILINEAR);
    if (scaled == nullptr) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_FAILED, "Scaling failed");
      return nullptr;
    }
  }
  gchar* buffer = nullptr;
  gsize size = 0;
  if (!gdk_pixbuf_save_to_buffer(scaled != nullptr ? scaled : oriented,
                                 &buffer, &size, "png", error, nullptr)) {
    return nullptr;
  }
  if (size > kMaxBytes) {
    g_free(buffer);
    g_set_error(error, G_IO_ERROR, G_IO_ERROR_INVALID_DATA,
                "Preview exceeds limits");
    return nullptr;
  }
  return g_bytes_new_take(buffer, size);
}

void decode_thread(GTask* task, gpointer, gpointer task_data, GCancellable*) {
  GError* error = nullptr;
  GBytes* output = decode(static_cast<GBytes*>(task_data), &error);
  if (output == nullptr) {
    g_task_return_error(task, error);
  } else {
    g_task_return_pointer(task, output,
                          reinterpret_cast<GDestroyNotify>(g_bytes_unref));
  }
}

void decode_done(GObject*, GAsyncResult* result, gpointer user_data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user_data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GBytes) output = static_cast<GBytes*>(
      g_task_propagate_pointer(G_TASK(result), &error));
  g_autoptr(FlMethodResponse) response = nullptr;
  if (output == nullptr) {
    response = FL_METHOD_RESPONSE(fl_method_error_response_new(
        "preview_unavailable",
        error != nullptr ? error->message : "GdkPixbuf preview unavailable",
        nullptr));
  } else {
    gsize size = 0;
    const guint8* data =
        static_cast<const guint8*>(g_bytes_get_data(output, &size));
    g_autoptr(FlValue) value = fl_value_new_uint8_list(data, size);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  }
  fl_method_call_respond(call, response, nullptr);
}

void method_call_cb(FlMethodChannel*, FlMethodCall* call, gpointer) {
  FlValue* args = fl_method_call_get_args(call);
  if (g_strcmp0(fl_method_call_get_name(call), "decode") != 0 ||
      args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_UINT8_LIST) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  GBytes* input = g_bytes_new(fl_value_get_uint8_list(args),
                              fl_value_get_length(args));
  GTask* task = g_task_new(nullptr, nullptr, decode_done, g_object_ref(call));
  g_task_set_task_data(task, input,
                       reinterpret_cast<GDestroyNotify>(g_bytes_unref));
  g_task_run_in_thread(task, decode_thread);
  g_object_unref(task);
}

}  // namespace

void image_preview_register(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_clear_object(&channel);
  channel = fl_method_channel_new(messenger, "musha_viewer/image_preview",
                                  FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr,
                                            nullptr);
}
