import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/folder_access.dart';
import 'package:musha_viewer/main.dart';
import 'package:musha_viewer/settings.dart';

import 'navigation_ui_test.dart' show NavigationController;

class _Viewer extends NavigationController {
  _Viewer() {
    bytes = File('test/fixtures/exif.jpg').readAsBytesSync();
    fileEntries = List.generate(
      40,
      (i) => MetadataEntry('File', 'Name', 'value $i'),
    );
  }
  bool denied = false;
  bool listingFailed = false;
  @override
  DirectoryStatus get directoryState =>
      listingFailed ? DirectoryStatus.failed : super.directoryState;
  int retries = 0;
  int requests = 0;
  int opens = 0;
  int pressure = 0;
  @override
  bool get directoryNeedsPermission => denied;
  @override
  String? get directoryStatus => listingFailed
      ? 'Could not list images in this folder.'
      : denied
      ? 'This photo only.'
      : null;
  @override
  String get currentPath => '/photos/image2.jpg';
  @override
  Future<void> open(String path) async => opens++;
  @override
  Future<void> verifyOnline() async => requests++;
  @override
  void discardPrefetch() {
    pressure++;
    super.discardPrefetch();
  }

  @override
  Future<void> retryDirectory() async {
    retries++;
    listingFailed = false;
    denied = false;
    notifyListeners();
  }
}

void main() {
  Future<_Viewer> pumpMobile(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
    String language = 'en',
    SettingsStore? settings,
    Future<String?> Function(String?)? directoryPicker,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final c = _Viewer()..denied = directoryPicker != null;
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        supportedLocales: const [Locale('en'), Locale('ja')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: ViewerScreen(
          controller: c,
          mobileLayout: true,
          settings: settings,
          directoryPicker: directoryPicker,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets(
    'sheet and side panel preserve selection, scale, settings and verification',
    (tester) async {
      final settings = SettingsStore(File('unused'))..writable = false;
      addTearDown(settings.dispose);
      final c = await pumpMobile(tester, settings: settings);
      final photo = find.byType(InteractiveViewer);
      double zoom() => tester
          .widget<InteractiveViewer>(photo)
          .transformationController!
          .value
          .entry(0, 0);
      await tester.tap(photo);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(photo);
      await tester.pumpAndSettle();
      expect(zoom(), greaterThan(1));
      final before = zoom();
      await tester.tap(find.byTooltip('Toggle inspector'));
      await tester.pumpAndSettle();
      final sheet = find.byType(DraggableScrollableSheet);
      expect(sheet, findsOneWidget);
      final start = tester.getTopLeft(find.byType(CloseButton)).dy;
      await tester.drag(find.byType(ListView), const Offset(0, -220));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(CloseButton)).dy, lessThan(start));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(c.index, 1);
      for (final width in [650.0, 649.0, 1024.0, 390.0]) {
        tester.view.physicalSize = Size(width, 768);
        await tester.pumpAndSettle();
        expect(sheet, width < 650 ? findsOneWidget : findsNothing);
        expect(find.byType(ListView), findsOneWidget);
        expect(zoom(), closeTo(before, .001));
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(settings.value.inspectorVisible, isTrue);
      tester.binding.handleMemoryPressure();
      await tester.pump();
      expect(c.pressure, 1);
      expect(c.opens, 0);
      expect(c.requests, 0);
      expect(c.index, 1);
      expect(zoom(), closeTo(before, .001));
    },
  );

  testWidgets(
    'landscape offers manual permission only in menu and restores controls on Back',
    (tester) async {
      var attempts = 0;
      final c = await pumpMobile(
        tester,
        size: const Size(844, 390),
        directoryPicker: (folder) async {
          attempts++;
          return folder;
        },
      );
      expect(attempts, 0);
      expect(find.text('Allow folder access'), findsNothing);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Allow folder access'));
      await tester.pumpAndSettle();
      expect(attempts, 1);
      expect(c.retries, 1);
      await tester.tap(find.byTooltip('Full screen'));
      await tester.pumpAndSettle();
      expect(find.text('Exit full screen'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('More'), findsOneWidget);
      expect(c.requests, 0);
    },
  );

  testWidgets(
    'retry lists images without opening a picker or reloading the photo',
    (tester) async {
      final c = await pumpMobile(
        tester,
        directoryPicker: (_) => fail('unexpected picker'),
      );
      c.denied = false;
      c.listingFailed = true;
      c.notifyListeners();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Retry listing images'));
      await tester.pumpAndSettle();
      expect(c.retries, 1);
      expect(c.opens, 0);
      expect(c.requests, 0);
      expect(find.byTooltip('Retry listing images'), findsNothing);
    },
  );

  testWidgets('sheet handle expands and dismisses the information sheet', (
    tester,
  ) async {
    final c = await pumpMobile(tester);
    await tester.tap(find.byTooltip('Toggle inspector'));
    await tester.pumpAndSettle();
    final grip = find.byKey(const Key('infoSheetHandle'));
    final before = tester.getCenter(grip).dy;
    await tester.drag(grip, const Offset(0, -130));
    await tester.pumpAndSettle();
    expect(tester.getCenter(grip).dy, lessThan(before));
    await tester.drag(grip, const Offset(0, 550));
    await tester.pumpAndSettle();
    expect(grip, findsNothing);
    expect(c.index, 1);
  });

  testWidgets(
    '100% keeps the physical width of rotated previews after resizing',
    (tester) async {
      final c = await pumpMobile(tester);
      c.previewOrientation = 6;
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('100%'));
      await tester.pumpAndSettle();
      final photo = find.byType(InteractiveViewer);
      double scale() => tester
          .widget<InteractiveViewer>(photo)
          .transformationController!
          .value
          .entry(0, 0);
      for (var i = 0; i < 100 && scale() == 1; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      for (final size in [
        const Size(390, 844),
        const Size(844, 390),
        const Size(1024, 768),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final viewport = tester.getSize(photo);
        final fit = applyBoxFit(BoxFit.contain, const Size(2, 3), viewport);
        expect(fit.destination.width * scale(), closeTo(2, .001));
        expect(fit.destination.height * scale(), closeTo(3, .001));
      }
      expect(c.opens, 0);
      expect(c.requests, 0);
    },
  );

  for (final language in ['ja', 'en']) {
    testWidgets(
      '$language large type, small phone, safe photo and scrollable info',
      (tester) async {
        final c = await pumpMobile(
          tester,
          size: const Size(320, 568),
          scale: 2,
          language: language,
          directoryPicker: (_) async => null,
        );
        final ja = language == 'ja';
        expect(
          find.byTooltip(ja ? 'フォルダーを許可' : 'Allow folder access'),
          findsOneWidget,
        );
        await tester.tap(
          find.byTooltip(ja ? 'インスペクターの表示切替' : 'Toggle inspector'),
        );
        await tester.pumpAndSettle();
        expect(find.byType(DraggableScrollableSheet), findsOneWidget);
        await tester.drag(find.byType(ListView), const Offset(0, 350));
        await tester.pumpAndSettle();
        expect(find.byType(DraggableScrollableSheet), findsNothing);
        expect(c.index, 1);
        await tester.tap(find.byTooltip(ja ? '全画面表示' : 'Full screen'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(find.text(ja ? '全画面を終了' : 'Exit full screen'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  test('only a current folder request can commit its prepared grant', () async {
    const channel = MethodChannel('musha_viewer/folder_access');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final decisions = <bool>[];
    var current = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'finishFolderAccess');
      expect(call.arguments['token'], 'opaque token');
      final accept = call.arguments['accept'] as bool;
      decisions.add(accept);
      current = false;
      return accept;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await FolderAccess.confirm('opaque token', () => current), isFalse);
    expect(decisions, [true, false]);
    decisions.clear();
    expect(await FolderAccess.confirm('opaque token', () => current), isFalse);
    expect(decisions, [false]);
    decisions.clear();
    expect(await FolderAccess.confirm('opaque token', () => true), isTrue);
    expect(decisions, [true, true]);
  });
}
