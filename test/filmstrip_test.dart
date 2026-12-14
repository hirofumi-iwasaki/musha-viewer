import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/filmstrip.dart';
import 'package:musha_viewer/source_access.dart';
import 'package:musha_viewer/viewer_controller.dart';

class FakeViewer extends ViewerController {
  FakeViewer() : super(ViewerService());
  final entries = List.generate(
    1000,
    (i) => SourceEntry('id$i', 'photo$i.jpg'),
  );
  final requests = <String>[];
  final pending =
      <
        Completer<
          ({Uint8List bytes, int? orientation, int size, DateTime modified})?
        >
      >[];
  int selectedIndex = 500;
  @override
  List<SourceEntry> get directoryEntries => entries;
  @override
  int get directoryGeneration => 42;
  @override
  int get currentIndex => selectedIndex;
  @override
  String? get currentPath => entries[selectedIndex].id;
  @override
  Future<({Uint8List bytes, int? orientation, int size, DateTime modified})?>
  thumbnailSource(String path, int generation) {
    requests.add(path);
    final result =
        Completer<
          ({Uint8List bytes, int? orientation, int size, DateTime modified})?
        >();
    pending.add(result);
    return result.future;
  }

  void refresh() => notifyListeners();
}

void main() {
  testWidgets(
    'reveals initial selection, bounds requests and scrolls without selecting',
    (tester) async {
      final viewer = FakeViewer();
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Filmstrip(
              viewer: viewer,
              onSelect: (id, generation) {
                selected = id;
                expect(generation, 42);
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('photo500.jpg'), findsOneWidget);
      expect(viewer.requests.length, lessThanOrEqualTo(1));
      expect(viewer.requests.first, isNot('id0'));
      await tester.drag(find.byType(ListView), const Offset(-300, 0));
      await tester.pump();
      expect(selected, isNull);
      viewer.pending.first.complete(null); // unavailable offline
      await tester.pump();
      expect(viewer.requests.length, lessThanOrEqualTo(2));
      expect(viewer.requests.last, isNot(viewer.requests.first));
      await tester.pumpWidget(const SizedBox());
      for (final pending in viewer.pending) {
        if (!pending.isCompleted) pending.complete(null);
      }
      viewer.dispose();
    },
  );

  testWidgets('memory pressure drops queued work until the selection changes', (
    tester,
  ) async {
    final viewer = FakeViewer();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Filmstrip(viewer: viewer, onSelect: (_, _) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(viewer.requests, hasLength(1));
    tester.binding.handleMemoryPressure();
    viewer.pending.first.complete(null);
    await tester.pumpAndSettle();
    expect(viewer.requests, hasLength(1));
    viewer.selectedIndex++;
    viewer.refresh();
    await tester.pumpAndSettle();
    expect(viewer.requests, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    viewer.pending.last.complete(null);
    viewer.dispose();
  });

  testWidgets('waits for main image loading before requesting thumbnails', (
    tester,
  ) async {
    final viewer = FakeViewer()..loading = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Filmstrip(viewer: viewer, onSelect: (_, _) {}),
        ),
      ),
    );
    await tester.pump();
    expect(viewer.requests, isEmpty);
    viewer.loading = false;
    viewer.refresh();
    await tester.pump();
    expect(viewer.requests.length, 1);
    await tester.pumpWidget(const SizedBox());
    viewer.pending.first.complete(null);
    viewer.dispose();
  });
}
