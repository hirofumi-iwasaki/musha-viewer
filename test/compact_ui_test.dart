import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/main.dart';

void main() {
  testWidgets('narrow screens use a compact toolbar without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ViewerScreen(controller: ViewerController(ViewerService())),
      ),
    );
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == 'Open image',
      ),
      findsOneWidget,
    );
    expect(find.text('Open image'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide screens keep the labelled open button', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ViewerScreen(controller: ViewerController(ViewerService())),
      ),
    );
    await tester.pump();
    expect(find.text('Open image'), findsOneWidget);
  });
}
