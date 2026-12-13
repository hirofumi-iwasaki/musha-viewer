import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/viewer_controller.dart';

class _Service extends ViewerService {
  @override
  Future<Uint8List> read(String path) async => File(path).readAsBytes();
  @override
  Future<List<MetadataEntry>> fileInfo(String path) async => [];
  @override
  Future<List<MetadataEntry>> exif(Uint8List bytes) async => [];
  @override
  Future<Map<String, dynamic>> c2pa(Uint8List bytes, String name) async => {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'directory snapshots are ordered and old generations are rejected',
    () async {
      final root = await Directory.systemTemp.createTemp('directory_selection');
      final controller = ViewerController(_Service());
      try {
        final a = await Directory('${root.path}/a').create();
        final b = await Directory('${root.path}/b').create();
        for (final name in ['2.jpg', '10.jpg', '1.psd']) {
          await File('${a.path}/$name').writeAsBytes([1, 2, 3]);
        }
        await File('${b.path}/other.jpg').writeAsBytes([4]);
        await controller.open('${a.path}/2.jpg');
        await controller.waitForDirectoryDiscovery();
        final entries = controller.directoryEntries;
        expect(entries.map((e) => e.name), ['1.psd', '2.jpg', '10.jpg']);
        expect(() => entries.clear(), throwsUnsupportedError);
        final generation = controller.directoryGeneration;
        expect(
          await controller.thumbnailSource(entries.first.id, generation),
          isNull,
        );
        expect(
          await controller.thumbnailSource(entries.last.id, generation),
          isNotNull,
        );
        final opening = controller.open('${b.path}/other.jpg');
        expect(controller.directoryEntries, isEmpty);
        expect(controller.bytes, isNull);
        expect(
          await controller.thumbnailSource(entries.last.id, generation),
          isNull,
        );
        await opening;
        await controller.waitForDirectoryDiscovery();
        expect(controller.directoryGeneration, greaterThan(generation));
        expect(entries.length, 3);
      } finally {
        controller.dispose();
        await root.delete(recursive: true);
      }
    },
  );
}
