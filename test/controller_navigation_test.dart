import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/viewer_controller.dart';

class _Service extends ViewerService {
  @override
  Future<Uint8List> read(String path) async => Uint8List(0);
  @override
  Future<List<MetadataEntry>> fileInfo(String path) async => [];
  @override
  Future<List<MetadataEntry>> exif(Uint8List bytes) async => [];
  @override
  Future<Map<String, dynamic>> c2pa(Uint8List bytes, String name) async => {};
}

class _RecordingService extends _Service {
  final reads = <String>[];
  @override
  Future<Uint8List> read(String path) async {
    reads.add(path);
    return Uint8List(0);
  }
}

Future<void> _waitFor(
  ViewerController controller,
  bool Function() predicate,
) async {
  if (predicate()) return;
  final done = Completer<void>();
  void listener() {
    if (predicate() && !done.isCompleted) done.complete();
  }

  controller.addListener(listener);
  try {
    if (predicate()) return;
    await done.future.timeout(const Duration(seconds: 5));
  } finally {
    controller.removeListener(listener);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('oversized adjacent direct image is not read until opened', () async {
    final dir = await Directory.systemTemp.createTemp('prefetch_size');
    final service = _RecordingService();
    final controller = ViewerController(service);
    try {
      final first = File('${dir.path}/1.jpg');
      final large = File('${dir.path}/2.jpg');
      await first.writeAsBytes([]);
      final file = await large.open(mode: FileMode.write);
      await file.truncate(32 * 1024 * 1024 + 1);
      await file.close();
      await controller.open(first.path);
      await controller.waitForDirectoryDiscovery();
      // Let the asynchronous prefetch finish its stat calls.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(service.reads, isNot(contains(large.path)));
      await controller.next();
      expect(service.reads, contains(large.path));
    } finally {
      controller.dispose();
      await dir.delete(recursive: true);
    }
  });

  test('opening an image discovers siblings in natural order and stops at boundaries', () async {
    final dir = await Directory.systemTemp.createTemp('controller_navigation');
    final controller = ViewerController(_Service());
    try {
      for (final name in [
        'image1.jpg',
        'image2.jpg',
        'image10.jpg',
        'ignore.txt',
      ]) {
        await File('${dir.path}/$name').writeAsBytes([]);
      }
      await controller.open('${dir.path}/image2.jpg');
      await _waitFor(controller, () => controller.imageCount == 3);
      expect(controller.currentIndex, 1);
      expect(controller.canPrevious, isTrue);
      expect(controller.canNext, isTrue);
      await controller.previous();
      expect(controller.name, 'image1.jpg');
      expect(controller.canPrevious, isFalse);
      await controller.previous();
      expect(controller.name, 'image1.jpg');
      await controller.next();
      await controller.next();
      expect(controller.name, 'image10.jpg');
      expect(controller.canNext, isFalse);
      await controller.next();
      expect(controller.name, 'image10.jpg');
    } finally {
      controller.dispose();
      await dir.delete(recursive: true);
    }
  });

  test(
    'a missing folder does not request permission and can be retried',
    () async {
      final root = await Directory.systemTemp.createTemp('controller_retry');
      final controller = ViewerController(_Service());
      try {
        final folder = '${root.path}/granted';
        await controller.open('$folder/2.jpg');
        await controller.waitForDirectoryDiscovery().timeout(
          const Duration(seconds: 5),
        );
        expect(controller.directoryNeedsPermission, isFalse);
        expect(controller.directoryStatus, isNotNull);
        expect(controller.canNext, isFalse);
        await Directory(folder).create();
        await File('$folder/2.jpg').writeAsBytes([]);
        await File('$folder/10.jpg').writeAsBytes([]);
        await controller.retryDirectory();
        expect(controller.directoryNeedsPermission, isFalse);
        expect(controller.imageCount, 2);
        expect(controller.currentIndex, 0);
        await controller.next();
        expect(controller.name, '10.jpg');
      } finally {
        controller.dispose();
        await root.delete(recursive: true);
      }
    },
  );
  test(
    'folder discovery waiter completes after failure and a later open',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'controller_discovery',
      );
      final controller = ViewerController(_Service());
      try {
        await controller.open('${root.path}/missing/file.jpg');
        await controller.waitForDirectoryDiscovery().timeout(
          const Duration(seconds: 5),
        );
        expect(controller.directoryNeedsPermission, isFalse);
        expect(controller.directoryStatus, isNotNull);
        final folder = await Directory('${root.path}/available').create();
        await File('${folder.path}/a.jpg').writeAsBytes([]);
        await controller.open('${folder.path}/a.jpg');
        await controller.waitForDirectoryDiscovery().timeout(
          const Duration(seconds: 5),
        );
        expect(controller.directoryNeedsPermission, isFalse);
        expect(controller.currentIndex, 0);
      } finally {
        controller.dispose();
        await root.delete(recursive: true);
      }
    },
  );
}
