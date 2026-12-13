import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/native_preview.dart';
import 'package:musha_viewer/viewer_controller.dart';

/// A 3×2 RGB PSD with raw (uncompressed) image data.
Uint8List _psd() {
  final b = BytesBuilder();
  void u16(int v) => b.add([v >> 8 & 255, v & 255]);
  void u32(int v) =>
      b.add([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255]);
  b.add('8BPS'.codeUnits);
  u16(1);
  b.add(List.filled(6, 0));
  u16(3);
  u32(2);
  u32(3);
  u16(8);
  u16(3);
  u32(0);
  u32(0);
  u32(0);
  u16(0);
  b.add(List.filled(6, 200));
  b.add(List.filled(6, 100));
  b.add(List.filled(6, 50));
  return b.toBytes();
}

int _be32(Uint8List b, int o) =>
    b[o] << 24 | b[o + 1] << 16 | b[o + 2] << 8 | b[o + 3];

class _RoutingService extends ViewerService {
  final calls = <NativePreviewKind>[];
  @override
  Future<Uint8List> nativePreview(
    Uint8List bytes,
    NativePreviewKind kind,
  ) async {
    calls.add(kind);
    return Uint8List(1);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = File(
    Platform.isWindows
        ? 'build/windows/x64/runner/Release/musha_c2pa.dll'
        : Platform.isMacOS
        ? 'native/c2pa/target/macos/libmusha_c2pa.dylib'
        : 'native/c2pa/target/release/libmusha_c2pa.so',
  ).absolute;

  for (final filename in ['colors.avif', 'colors-10bit.avif']) {
    test('decodes $filename through the bundled AVIF ABI', () async {
      final bytes = await File('native/c2pa/tests/fixtures/avif/$filename')
          .readAsBytes();
      final png = await decodeNativePreview(
        bytes,
        NativePreviewKind.avif,
        libraryPath: library.path,
      );
      expect(png.sublist(1, 4), 'PNG'.codeUnits);
      expect((_be32(png, 16), _be32(png, 20)), (4, 2));
    }, skip: !library.existsSync() ? 'Build the native library first' : false);
  }

  test(
    'Rust decoder returns a PNG of the PSD composite',
    () async {
      final png = await decodeNativePreview(
        _psd(),
        NativePreviewKind.psd,
        libraryPath: library.path,
      );
      expect(png.sublist(1, 4), 'PNG'.codeUnits);
      expect(_be32(png, 16), 3);
      expect(_be32(png, 20), 2);
    },
    skip:
        !Platform.isWindows &&
            (!(Platform.isLinux || Platform.isMacOS) || !library.existsSync())
        ? 'Build the native library first'
        : false,
  );

  test(
    'Rust decoder rejects malformed input',
    () async {
      await expectLater(
        decodeNativePreview(
          Uint8List.fromList('8BPS'.codeUnits),
          NativePreviewKind.psd,
          libraryPath: library.path,
        ),
        throwsFormatException,
      );
    },
    skip:
        !Platform.isWindows &&
            (!(Platform.isLinux || Platform.isMacOS) || !library.existsSync())
        ? 'Build the native library first'
        : false,
  );

  test(
    'without a platform decoder, PSD and TIFF go to the Rust decoder',
    () async {
      final service = _RoutingService();
      expect(await service.platformPreview(_psd(), '/a/x.PSD'), isNotNull);
      expect(
        await service.platformPreview(Uint8List(4), '/a/x.tif'),
        isNotNull,
      );
      expect(await service.platformPreview(Uint8List(4), '/a/x.jpg'), isNull);
      expect(service.calls, [NativePreviewKind.psd, NativePreviewKind.tiff]);
    },
    skip: Platform.isMacOS || Platform.isIOS ? 'ImageIO is used' : false,
  );
}
