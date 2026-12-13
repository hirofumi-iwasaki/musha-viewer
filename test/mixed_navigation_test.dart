import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/native_preview.dart';
import 'package:musha_viewer/viewer_controller.dart';

// All generated inputs live in a temporary directory and are compared byte for
// byte before cleanup; the checked-in JPEG fixture is only ever read.
Uint8List rawWithJpeg(Uint8List jpeg) {
  final result = Uint8List(80 + jpeg.length);
  final data = ByteData.sublistView(result);
  result[0] = result[1] = 0x49;
  data.setUint16(2, 42, Endian.little);
  data.setUint32(4, 8, Endian.little);
  data.setUint16(8, 3, Endian.little);
  void entry(int index, int tag, int type, int value) {
    final offset = 10 + index * 12;
    data.setUint16(offset, tag, Endian.little);
    data.setUint16(offset + 2, type, Endian.little);
    data.setUint32(offset + 4, 1, Endian.little);
    if (type == 3) {
      data.setUint16(offset + 8, value, Endian.little);
    } else {
      data.setUint32(offset + 8, value, Endian.little);
    }
  }

  entry(0, 0x201, 4, 80);
  entry(1, 0x202, 4, jpeg.length);
  entry(2, 0x112, 3, 6);
  result.setRange(80, result.length, jpeg);
  return result;
}

class RecordingService extends ViewerService {
  int conversions = 0;
  final verified = <String, Uint8List>{};

  @override
  Future<Uint8List> nativePreview(
    Uint8List bytes,
    NativePreviewKind kind,
  ) async {
    expect(kind, NativePreviewKind.avif);
    conversions++;
    // isolate conversion routing from the FFI tests
    return File('test/fixtures/format.png').readAsBytes();
  }

  int exifCalls = 0;
  int offlineCalls = 0;
  int onlineCalls = 0;
  String? delayedName;
  final verificationStarted = Completer<void>();
  final delayedVerification = Completer<Map<String, dynamic>>();

  @override
  Future<List<MetadataEntry>> exif(Uint8List bytes) async {
    exifCalls++;
    return [];
  }

  @override
  Future<Map<String, dynamic>> c2pa(Uint8List bytes, String name) {
    offlineCalls++;
    verified[name] = bytes;
    if (name == delayedName) {
      if (!verificationStarted.isCompleted) verificationStarted.complete();
      return delayedVerification.future;
    }
    return Future.value({'status': name});
  }

  @override
  Future<Map<String, dynamic>> c2paOnline(Uint8List bytes, String name) async {
    onlineCalls++;
    return {'status': name};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('mixed folders: navigation, delayed verification, thumbnails and originals', () async {
    final root = await Directory.systemTemp.createTemp('mixed031_');
    final fixture = File('test/fixtures/exif.jpg');
    final jpeg = await fixture.readAsBytes();
    final previews = <String, Uint8List>{};
    final avif = await File('native/c2pa/tests/fixtures/avif/colors.avif')
        .readAsBytes();
    final png = await File('test/fixtures/format.png').readAsBytes();
    final originals = <String, Uint8List>{};
    final folders = <Directory>[];
    final service = RecordingService();
    final controller = ViewerController(service);
    try {
      for (var folder = 0; folder < 4; folder++) {
        final dir = await Directory(
          '${root.path}${Platform.pathSeparator}folder$folder',
        ).create();
        folders.add(dir);
        for (var i = 0; i < 60; i++) {
          final extension = ['jpg', 'dng', 'nef', 'avif', 'arw', 'jpg'][i % 6];
          final path =
              '${dir.path}${Platform.pathSeparator}image${i.toString().padLeft(3, '0')}.$extension';
          // A JPEG comment makes stale bytes distinguishable across folders,
          // even for files with the same basename.
          final preview = Uint8List.fromList([
            0xff,
            0xd8,
            0xff,
            0xfe,
            0,
            4,
            folder,
            i,
            ...jpeg.skip(2),
          ]);
          previews[path] = extension == 'avif' ? png : preview;
          final content = switch (extension) {
            'jpg' => preview,
            'avif' => avif,
            _ => rawWithJpeg(preview),
          };
          await File(path).writeAsBytes(content);
          originals[path] = Uint8List.fromList(content);
        }
      }
      for (final dir in folders) {
        final first = '${dir.path}${Platform.pathSeparator}image000.jpg';
        await controller.open(first);
        await controller.waitForDirectoryDiscovery();
        expect(controller.imageCount, 60);
        final generation = controller.directoryGeneration;
        final conversionsBefore = service.conversions;
        final before = (
          service.exifCalls,
          service.offlineCalls,
          service.onlineCalls,
        );
        for (final entry in controller.directoryEntries) {
          final source = await controller.thumbnailSource(entry.id, generation);
          if (entry.name.endsWith('.avif')) {
            expect(source, isNull);
            continue;
          }
          expect(source, isNotNull, reason: entry.name);
          expect(
            source!.bytes,
            orderedEquals(previews[entry.id]!),
            reason: entry.name,
          );
        }
        expect(service.conversions, conversionsBefore);
        expect(
          (service.exifCalls, service.offlineCalls, service.onlineCalls),
          before,
          reason: 'thumbnailSource must not extract original EXIF or verify',
        );
        for (var i = 1; i < 60; i++) {
          await controller.next();
          expect(controller.currentIndex, i);
          expect(
            controller.bytes,
            orderedEquals(previews[controller.currentPath]!),
          );
          expect(controller.c2paResult?['status'], controller.name);
          expect(
            service.verified[controller.name],
            orderedEquals(originals[controller.currentPath]!),
          );
        }
        for (var i = 58; i >= 0; i--) {
          await controller.previous();
          expect(controller.currentIndex, i);
          expect(
            controller.bytes,
            orderedEquals(previews[controller.currentPath]!),
          );
          expect(controller.c2paResult?['status'], controller.name);
          expect(
            service.verified[controller.name],
            orderedEquals(originals[controller.currentPath]!),
          );
        }
      }
      // Delay a completed older selection's verification, then move repeatedly.
      await controller.open(controller.directoryEntries[11].id);
      service.delayedName = 'image012.jpg';
      final old = controller.next();
      await service.verificationStarted.future.timeout(
        const Duration(seconds: 10),
      );
      final moves = <Future<void>>[];
      for (var i = 0; i < 12; i++) {
        moves.add(controller.next());
      }
      await Future.wait(moves).timeout(const Duration(seconds: 30));
      expect(controller.name, 'image024.jpg');
      expect(
        controller.bytes,
        orderedEquals(previews[controller.currentPath]!),
      );
      expect(controller.c2paResult?['status'], 'image024.jpg');
      service.delayedVerification.complete({'status': 'stale'});
      await old;
      expect(controller.name, 'image024.jpg');
      expect(
        controller.bytes,
        orderedEquals(previews[controller.currentPath]!),
      );
      expect(controller.c2paResult?['status'], 'image024.jpg');
      expect(service.onlineCalls, 0);
      for (final entry in originals.entries) {
        expect(
          await File(entry.key).readAsBytes(),
          orderedEquals(entry.value),
          reason: 'original changed: ${entry.key}',
        );
      }
      expect(await fixture.readAsBytes(), orderedEquals(jpeg));
    } finally {
      if (!service.delayedVerification.isCompleted) {
        service.delayedVerification.complete({'status': 'cleanup'});
      }
      controller.dispose();
      await root.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
