import 'dart:ui' as ui;

/// Decoded thumbnails only; compressed source bytes are never retained.
class ThumbnailCache {
  ThumbnailCache(this.maxBytes, {this.onEvict});
  final void Function(Object key)? onEvict;
  final int maxBytes;
  final _items = <Object, ui.Image>{};
  int bytes = 0;
  int get length => _items.length;

  ui.Image? get(Object key) {
    final image = _items.remove(key);
    if (image != null) _items[key] = image;
    return image;
  }

  void put(Object key, ui.Image image) {
    final previous = _items.remove(key);
    if (previous != null) {
      bytes -= previous.width * previous.height * 4;
      previous.dispose();
    }
    final size = image.width * image.height * 4;
    if (size > maxBytes) {
      image.dispose();
      return;
    }
    while (_items.isNotEmpty && bytes + size > maxBytes) {
      final oldest = _items.keys.first;
      final old = _items.remove(oldest)!;
      onEvict?.call(oldest);
      bytes -= old.width * old.height * 4;
      old.dispose();
    }
    _items[key] = image;
    bytes += size;
  }

  void remove(Object key) {
    final image = _items.remove(key);
    if (image != null) {
      bytes -= image.width * image.height * 4;
      image.dispose();
    }
  }

  void clear() {
    for (final image in _items.values) {
      image.dispose();
    }
    _items.clear();
    bytes = 0;
  }
}
