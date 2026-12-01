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

  @override
  String? get currentPath => path;
  @override
  bool get directoryNeedsPermission => denied;
  @override
  Future<void> waitForDirectoryDiscovery() async {}
  @override
  Future<void> open(String value) async {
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
  testWidgets('there is no manual folder authorization action', (
    tester,
  ) async {
    final controller = FolderController();
    await _pump(
      tester,
      controller,
      filePicker: () async => null,
      directoryPicker: (_) async => null,
    );
    expect(find.text('Authorize folder'), findsNothing);
    expect(find.byIcon(Icons.folder), findsNothing);
  });

  testWidgets('asks for an unreadable folder once, starting at the parent', (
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
    expect(prompts, ['/photos']);
    expect(controller.retries, 1);
  });

  testWidgets('does not ask when the folder is already readable', (
    tester,
  ) async {
    final controller = FolderController();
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
  });

  testWidgets('a granted parent folder covers the image folder', (
    tester,
  ) async {
    final controller = FolderController(deniedFolders: {'/photos/2026'});
    await _pump(
      tester,
      controller,
      filePicker: () async => XFile('/photos/2026/one.jpg'),
      directoryPicker: (_) async => '/photos',
    );
    await tester.tap(find.text('Open image'));
    await tester.pumpAndSettle();
    expect(controller.retries, 1);
  });

  testWidgets('cancelling or choosing an unrelated folder does not retry', (
    tester,
  ) async {
    final controller = FolderController(deniedFolders: {'/photos'});
    final answers = <String?>[null, '/other'];
    await _pump(
      tester,
      controller,
      filePicker: () async => XFile('/photos/one.jpg'),
      directoryPicker: (_) async => answers.removeAt(0),
    );
    await tester.tap(find.text('Open image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open image'));
    await tester.pumpAndSettle();
    expect(answers, isEmpty);
    expect(controller.retries, 0);
    expect(controller.directoryNeedsPermission, isTrue);
  });

  testWidgets('ignores a folder grant after another image is opened', (
    tester,
  ) async {
    final controller = FolderController(deniedFolders: {'/photos'});
    final picker = Completer<String?>();
    await _pump(
      tester,
      controller,
      filePicker: () async => XFile('/photos/one.jpg'),
      directoryPicker: (_) => picker.future,
    );
    await tester.tap(find.text('Open image'));
    await tester.pump();
    await tester.pump();
    final openButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Open image'),
    );
    expect(openButton.onPressed, isNull);
    await controller.open('/other/two.jpg');
    picker.complete('/photos');
    await tester.pumpAndSettle();
    expect(controller.currentPath, '/other/two.jpg');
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
