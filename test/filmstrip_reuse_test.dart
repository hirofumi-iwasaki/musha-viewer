import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/filmstrip.dart';
import 'package:musha_viewer/source_access.dart';
import 'package:musha_viewer/viewer_controller.dart';

class _Viewer extends ViewerController {
  _Viewer(this.files) : super(ViewerService());
  final List<File> files;
  int index = 0;
  @override
  List<SourceEntry> get directoryEntries => [
    for (var i = 0; i < files.length; i++)
      SourceEntry(files[i].path, 'photo$i.jpg'),
  ];
  @override
  int get directoryGeneration => 1;
  @override
  int get currentIndex => index;
  @override
  String get currentPath => files[index].path;
  @override
  Future<({Uint8List bytes, int? orientation, int size, DateTime modified})?>
  thumbnailSource(String path, int generation) async {
    final file = File(path);
    final stat = await file.stat();
    return (
      bytes: await file.readAsBytes(),
      orientation: null,
      size: stat.size,
      modified: stat.modified,
    );
  }

  Future<void> select(int next) async {
    index = next;
    bytes = await files[next].readAsBytes();
    previewOrientation = null;
    notifyListeners();
  }
}

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 100 && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue, reason: 'thumbnail did not appear');
}

ui.Image? _image(WidgetTester tester, int index) {
  final tile = find.byWidgetPredicate(
    (widget) =>
        widget is Semantics &&
        widget.properties.label == 'photo$index.jpg, ${index + 1} of 2',
  );
  final image = find.descendant(of: tile, matching: find.byType(RawImage));
  return image.evaluate().isEmpty
      ? null
      : tester.widget<RawImage>(image.first).image;
}

void main() {
  testWidgets('reuses selected thumbnail until file metadata changes', (
    tester,
  ) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('filmstrip_reuse_'),
    );
    final fixture = await tester.runAsync(
      () => File('test/fixtures/exif.jpg').readAsBytes(),
    );
    final files = [File('${dir!.path}/a.jpg'), File('${dir.path}/b.jpg')];
    addTearDown(() => dir.delete(recursive: true));
    for (final file in files) {
      await tester.runAsync(() => file.writeAsBytes(fixture!));
    }
    final viewer = _Viewer(files);
    await tester.runAsync(() => viewer.select(0));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Filmstrip(viewer: viewer, onSelect: (_, _) {}),
        ),
      ),
    );
    await _waitFor(
      tester,
      () => _image(tester, 0) != null && _image(tester, 1) != null,
    );
    final original = _image(tester, 0)!;
    await tester.runAsync(() => viewer.select(1));
    await tester.pump();
    await tester.runAsync(() => viewer.select(0));
    await tester.pump();
    await _waitFor(tester, () => _image(tester, 0) != null);
    expect(_image(tester, 0), same(original));

    await tester.runAsync(() => viewer.select(1));
    await tester.pump();
    // Keep the image decodable while changing both size and modification time.
    await tester.runAsync(() => files[0].writeAsBytes([...fixture!, 0]));
    await tester.runAsync(
      () => files[0].setLastModified(
        DateTime.now().add(const Duration(seconds: 10)),
      ),
    );
    await tester.runAsync(() => viewer.select(0));
    await tester.pump();
    await _waitFor(
      tester,
      () =>
          _image(tester, 0) != null && !identical(_image(tester, 0), original),
    );
    expect(_image(tester, 0), isNot(same(original)));
    await tester.pumpWidget(const SizedBox());
    viewer.dispose();
  });
}
