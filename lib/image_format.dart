import 'dart:typed_data';

/// Capabilities of the original file. A displayable preview does not imply
/// support for verifying the container or reading its metadata.
enum ImageFormat {
  jpeg(['jpg', 'jpeg'], 'image/jpeg'),
  png(['png'], 'image/png'),
  gif(['gif'], null),
  webp(['webp'], 'image/webp'),
  bmp(['bmp'], null),
  heic(['heic'], 'image/heic', prefetchThumbnail: false),
  heif(['heif'], null, prefetchThumbnail: false),
  tiff(['tif', 'tiff'], 'image/tiff', prefetchThumbnail: false),
  psd(['psd'], null, prefetchThumbnail: false),
  eps(['eps'], null, prefetchThumbnail: false),
  avif(['avif'], 'image/avif', prefetchThumbnail: false),
  dng(['dng'], 'image/x-adobe-dng', raw: true),
  nef(['nef'], 'image/x-nikon-nef', raw: true),
  arw(['arw'], 'image/x-sony-arw', raw: true),
  cr2(['cr2'], null, raw: true),
  cr3(['cr3'], null, raw: true),
  raf(['raf'], null, raw: true),
  orf(['orf'], null, raw: true),
  rw2(['rw2'], null, raw: true);

  const ImageFormat(
    this.extensions,
    this.c2paMime, {
    this.raw = false,
    this.prefetchThumbnail = true,
  });

  final List<String> extensions;
  final String? c2paMime;
  final bool raw;
  final bool prefetchThumbnail;

  // A brand or TIFF signature is a prerequisite, not proof of authorship.
  // The native parser remains responsible for validating the complete file.
  bool matchesHeader(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    if (this == arw || this == dng || this == nef || this == tiff) {
      if (bytes.length < 8) return false;
      final signature = data.getUint32(0);
      if (signature != 0x49492a00 && signature != 0x4d4d002a) return false;
      return bytes.length < 12 || data.getUint32(8) != 0x43520200;
    }
    if (this != avif) return true;
    if (bytes.length < 16 || data.getUint32(4) != 0x66747970) return false;
    final size = data.getUint32(0);
    if (size < 16 || size > bytes.length || size > 4096 || size % 4 != 0) {
      return false;
    }
    for (var offset = 8; offset < size; offset += 4) {
      if (offset != 12 && data.getUint32(offset) == 0x61766966) return true;
    }
    return false;
  }

  static final _byExtension = {
    for (final format in values)
      for (final extension in format.extensions) extension: format,
  };

  static ImageFormat? fromName(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? null : _byExtension[name.substring(dot + 1).toLowerCase()];
  }
}

final supportedImageExtensions = Set<String>.unmodifiable(
  ImageFormat._byExtension.keys,
);
bool isSupportedImagePath(String path) => ImageFormat.fromName(path) != null;
