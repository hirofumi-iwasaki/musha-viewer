import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/thumbnail_cache.dart';

Future<ui.Image> image() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 2, 2), ui.Paint());
  final picture = recorder.endRecording();
  final result = await picture.toImage(2, 2);
  picture.dispose();
  return result;
}

void main() {
  testWidgets('evicts least recently used decoded images within budget', (
    tester,
  ) async {
    final cache = ThumbnailCache(32);
    cache.put('a', await image());
    cache.put('b', await image());
    expect(cache.bytes, 32);
    expect(cache.get('a'), isNotNull);
    cache.put('c', await image());
    expect(cache.get('b'), isNull);
    expect(cache.get('a'), isNotNull);
    expect(cache.get('c'), isNotNull);
    cache.clear();
    expect(cache.bytes, 0);
    expect(cache.length, 0);
  });
}
