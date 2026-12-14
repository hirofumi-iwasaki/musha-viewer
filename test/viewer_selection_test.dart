import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/filmstrip.dart';
import 'package:musha_viewer/finder_open.dart';
import 'package:musha_viewer/main.dart';
import 'package:musha_viewer/settings.dart';
import 'package:musha_viewer/source_access.dart';

class _Finder extends FinderOpenBridge {
  late Future<void> Function(String) open;
  late void Function() reject;

  @override
  Future<void> start(
    Future<void> Function(String) onOpen,
    void Function() onInvalid,
  ) async {
    open = onOpen;
    reject = onInvalid;
  }
}

class _SelectionController extends ViewerController {
  _SelectionController() : super(ViewerService());
  final opened = <String>[];
  @override
  String? get currentPath => opened.lastOrNull;
  @override
  Future<void> open(String path) async {
    opened.add(path);
    name = path;
    notifyListeners();
  }

  @override
  List<SourceEntry> get directoryEntries => const [
    SourceEntry('first.jpg', 'first.jpg'),
    SourceEntry('second.jpg', 'second.jpg'),
  ];
  @override
  int get currentIndex => currentPath == 'second.jpg' ? 1 : 0;
  @override
  bool get directoryNeedsPermission => true;
}

void main() {
  testWidgets(
    'Finder waits for the picker and only the latest selection opens',
    (tester) async {
      final finder = _Finder();
      final controller = _SelectionController();
      final picker = Completer<XFile?>();
      final prompts = <String?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ViewerScreen(
            controller: controller,
            finder: finder,
            filePicker: () => picker.future,
            directoryPicker: (dir) async {
              prompts.add(dir);
              return null;
            },
          ),
        ),
      );
      await tester.tap(find.text('Open image'));
      await tester.pump();
      final first = finder.open('/one/1.jpg');
      final last = finder.open('/two/写真 2.nef');
      await tester.pump();
      expect(controller.opened, isEmpty);
      expect(prompts, isEmpty);
      picker.complete(XFile('/stale/old.jpg'));
      await tester.pumpAndSettle();
      await Future.wait([first, last]);
      expect(controller.opened, ['/two/写真 2.nef']);
      expect(prompts, isEmpty);
      finder.reject();
      await tester.pump();
      expect(
        find.text('Open one supported image file at a time.'),
        findsOneWidget,
      );
      expect(controller.currentPath, '/two/写真 2.nef');
    },
  );

  testWidgets(
    'strip selects from the current folder only and never asks for a grant',
    (tester) async {
      final controller = _SelectionController();
      final settings = SettingsStore(File('unused'))..writable = false;
      addTearDown(settings.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ViewerScreen(
            controller: controller,
            settings: settings,
            directoryPicker: (dir) => throw StateError('Unexpected request'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final strip = tester.widget<Filmstrip>(find.byType(Filmstrip));
      strip.onSelect('second.jpg', controller.directoryGeneration + 1);
      strip.onSelect('missing.jpg', controller.directoryGeneration);
      expect(controller.opened, isEmpty);
      await tester.tap(find.text('second.jpg'));
      await tester.pumpAndSettle();
      expect(controller.opened, ['second.jpg']);
      expect(find.byType(SnackBar), findsNothing);
      await tester.tap(find.byTooltip('View'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(
          of: find.text('Filmstrip'),
          matching: find.byWidgetPredicate(
            (widget) => widget is CheckedPopupMenuItem,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Filmstrip), findsNothing);
      expect(settings.value.filmstripVisible, isFalse);
    },
  );
}
