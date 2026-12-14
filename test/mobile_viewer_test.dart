import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/mobile_viewer.dart';

void main() {
  Future<void> render(
    WidgetTester tester,
    Size size, {
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: MobileViewer(
            preview: const ColoredBox(key: Key('preview'), color: Colors.black),
            filmstrip: const SizedBox(key: Key('filmstrip'), height: 88),
            inspector: const ColoredBox(
              key: Key('inspector'),
              color: Colors.blue,
            ),
            name: 'A very long file name that should be truncated without losing its semantic label.jpg',
            position: '1 / 3',
            menu: IconButton(
              onPressed: () {},
              icon: const Icon(Icons.more_vert),
            ),
            onOpen: () {},
            onPrevious: null,
            onNext: () {},
            onInfo: () {},
            onFullScreen: () {},
            onGrant: () {},
            directoryStatus: 'This photo only',
            inspectorWidth: 340,
            onInspectorWidthChanged: (_) {},
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  }

  testWidgets('phone keeps controls and full name accessible at large text', (
    tester,
  ) async {
    await render(tester, const Size(320, 568), scale: 2);
    expect(find.byTooltip('Open image'), findsOneWidget);
    expect(find.byTooltip('Allow folder access'), findsOneWidget);
    expect(find.byTooltip('Previous image'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find
                .ancestor(
                  of: find.byTooltip('Previous image'),
                  matching: find.byType(IconButton),
                )
                .first,
          )
          .onPressed,
      isNull,
    );
    expect(
      find.bySemanticsLabel(RegExp('A very long file name.*1 / 3')),
      findsOneWidget,
    );
    for (final label in [
      'Open image',
      'Previous image',
      'Next image',
      'Toggle inspector',
      'Full screen',
      'Allow folder access',
    ]) {
      final size = tester.getSize(
        find
            .ancestor(
              of: find.byTooltip(label),
              matching: find.byType(IconButton),
            )
            .first,
      );
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    expect(find.byKey(const Key('inspector')), findsNothing);
  });

  testWidgets('landscape hides filmstrip when image would be too short', (
    tester,
  ) async {
    await render(tester, const Size(844, 350));
    expect(find.byKey(const Key('filmstrip')), findsNothing);
    expect(find.byKey(const Key('inspector')), findsNothing);
    expect(find.byTooltip('Allow folder access'), findsNothing);
    expect(
      tester.getSize(find.byKey(const Key('preview'))).height,
      greaterThanOrEqualTo(180),
    );
  });

  testWidgets('wide layout reserves at least 360 for image', (tester) async {
    await render(tester, const Size(650, 600));
    expect(tester.getSize(find.byKey(const Key('preview'))).width, 360);
    expect(tester.getSize(find.byKey(const Key('inspector'))).width, 280);
    expect(find.byKey(const Key('filmstrip')), findsOneWidget);
  });
}
