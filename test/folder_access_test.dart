import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/folder_access.dart';
import 'package:musha_viewer/main.dart';

class FolderController extends ViewerController {
  FolderController({this.deniedFolders = const {}}) : super(ViewerService());
  final Set<String> deniedFolders;
  String? path;
  bool denied = false;
  int retries = 0;
  int generation = 0;
  @override
  int get selectionGeneration => generation;

  @override
  String? get currentPath => path;
  @override
  bool get directoryNeedsPermission => denied;
  @override
  Future<void> waitForDirectoryDiscovery() async {}
  @override
  Future<void> open(String value) async {
    generation++;
    path = value;
    denied = deniedFolders.contains(value.substring(0, value.lastIndexOf('/')));
    notifyListeners();
  }

  @override
  Future<void> retryDirectory() async {
    retries++;
    denied = false;
    notifyListeners();
  }
}

Future<void> _pump(
  WidgetTester tester,
  FolderController controller, {
  required Future<XFile?> Function() filePicker,
  required Future<String?> Function(String?) directoryPicker,
}) => tester.pumpWidget(
  MaterialApp(
    home: ViewerScreen(
      controller: controller,
      filePicker: filePicker,
      directoryPicker: directoryPicker,
    ),
  ),
);

void main() {
  testWidgets('opening an unreadable folder never opens its picker', (
    tester,
  ) async {
    final controller = FolderController(deniedFolders: {'/photos'});
    final prompts = <String?>[];
    await _pump(
      tester,
      controller,
      filePicker: () async => XFile('/photos/one.jpg'),
      directoryPicker: (initial) async {
        prompts.add(initial);
        return initial;
      },
    );
    await tester.tap(find.text('Open image'));
    await tester.pumpAndSettle();
    expect(prompts, isEmpty);
    expect(controller.retries, 0);
    expect(find.text('Allow folder access'), findsOneWidget);
    await tester.tap(find.text('Allow folder access'));
    await tester.pumpAndSettle();
    expect(prompts, ['/photos']);
    expect(controller.retries, 1);
  });

  testWidgets('readable folders do not offer permission', (tester) async {
    final controller = FolderController();
    await _pump(
      tester,
      controller,
      filePicker: () async => XFile('/photos/one.jpg'),
      directoryPicker: (_) => throw StateError('unexpected picker'),
    );
    await tester.tap(find.text('Open image'));
    await tester.pumpAndSettle();
    expect(find.text('Allow folder access'), findsNothing);
  });

  testWidgets(
    'cancellation and unrelated folders leave manual retry available',
    (tester) async {
      final controller = FolderController(deniedFolders: {'/photos'});
      final answers = <String?>[null, '/other', '/'];
      await _pump(
        tester,
        controller,
        filePicker: () async => XFile('/photos/one.jpg'),
        directoryPicker: (_) async => answers.removeAt(0),
      );
      await tester.tap(find.text('Open image'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('Allow folder access'));
        await tester.pumpAndSettle();
        expect(controller.retries, 0);
      }
      await tester.tap(find.text('Open image'));
      await tester.pumpAndSettle();
      expect(answers, hasLength(1));
      await tester.tap(find.text('Allow folder access'));
      await tester.pumpAndSettle();
      expect(controller.retries, 1);
    },
  );

  testWidgets('ignores an old grant even after A to B to A', (tester) async {
    final controller = FolderController(deniedFolders: {'/photos'});
    final picker = Completer<String?>();
    var prompts = 0;
    await _pump(
      tester,
      controller,
      filePicker: () async => XFile('/photos/one.jpg'),
      directoryPicker: (_) {
        prompts++;
        return picker.future;
      },
    );
    await tester.tap(find.text('Open image'));
    await tester.pumpAndSettle();
    final dynamic screen = tester.state(find.byType(ViewerScreen));
    await tester.tap(find.text('Allow folder access'));
    await tester.pump();
    expect(prompts, 1);
    await screen.requestFolder();
    expect(prompts, 1);
    await controller.open('/other/two.jpg');
    await controller.open('/photos/one.jpg');
    picker.complete('/photos');
    await tester.pumpAndSettle();
    expect(controller.retries, 0);
  });

  test('folderCovers accepts the folder itself and its ancestors only', () {
    expect(folderCovers('/photos', '/photos'), isTrue);
    expect(folderCovers('/photos', '/photos/2026'), isTrue);
    expect(folderCovers('/photos/', '/photos/2026'), isTrue);
    expect(folderCovers('/', '/photos'), isTrue);
    expect(folderCovers('/photo', '/photos'), isFalse);
    expect(folderCovers('/photos/2026', '/photos'), isFalse);
  });
}
