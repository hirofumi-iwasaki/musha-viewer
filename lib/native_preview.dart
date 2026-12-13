import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import 'c2pa.dart';

/// Formats decoded by the bundled Rust decoder where the platform cannot.
enum NativePreviewKind {
  tiff(1),
  psd(2),
  avif(3);

  const NativePreviewKind(this.code);
  final int code;
}

/// Pixel limit of a converted preview. Mobile devices have less memory.
int get nativePreviewMaxPixels =>
    Platform.isAndroid || Platform.isIOS ? 24000000 : 40000000;

typedef _DecodeNative = Pointer<Uint8> Function(
  Pointer<Uint8>,
  IntPtr,
  Uint32,
  Uint64,
  Pointer<IntPtr>,
);
typedef _DecodeDart = Pointer<Uint8> Function(
  Pointer<Uint8>,
  int,
  int,
  int,
  Pointer<IntPtr>,
);
typedef _FreeNative = Void Function(Pointer<Uint8>, IntPtr);
typedef _FreeDart = void Function(Pointer<Uint8>, int);

/// Decodes [bytes] in a background isolate and returns PNG bytes.
Future<Uint8List> decodeNativePreview(
  Uint8List bytes,
  NativePreviewKind kind, {
  String? libraryPath,
}) => compute(_decode, (bytes, kind.code, nativePreviewMaxPixels, libraryPath));

Uint8List _decode((Uint8List, int, int, String?) input) {
  final library = input.$4 != null
      ? DynamicLibrary.open(input.$4!)
      : openC2paLibrary();
  final decode = library.lookupFunction<_DecodeNative, _DecodeDart>(
    'musha_preview_decode',
  );
  final free = library.lookupFunction<_FreeNative, _FreeDart>(
    'musha_preview_free',
  );
  final data = calloc<Uint8>(input.$1.length);
  final outLength = calloc<IntPtr>();
  try {
    data.asTypedList(input.$1.length).setAll(0, input.$1);
    final result = decode(data, input.$1.length, input.$2, input.$3, outLength);
    if (result == nullptr) {
      if (input.$2 == NativePreviewKind.avif.code) {
        throw const FormatException(
          'Cannot decode AVIF. Only 8 or 10 bit SDR still images within the size limit are supported.',
        );
      }
      throw const FormatException('The image could not be decoded');
    }
    try {
      return Uint8List.fromList(result.asTypedList(outLength.value));
    } finally {
      free(result, outLength.value);
    }
  } finally {
    calloc.free(data);
    calloc.free(outLength);
  }
}
