import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/main.dart';

import 'navigation_ui_test.dart' show NavigationController;

void main() {
  Future<NavigationController> showViewer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = NavigationController()
      ..bytes = File('test/fixtures/exif.jpg').readAsBytesSync();
    await tester.pumpWidget(
      MaterialApp(home: ViewerScreen(controller: controller)),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> enterFullScreen(WidgetTester tester) async {
    await tester.tap(find.byTooltip('View'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full screen'));
    await tester.pumpAndSettle();
  }

  Future<void> tapPhoto(WidgetTester tester) async {
    await tester.tap(find.byType(InteractiveViewer));
    // A single tap must wait for the double-tap gesture to resolve.
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
  }

  testWidgets('controls reserve space and toggle on photo taps', (
    tester,
  ) async {
    await showViewer(tester);
    await enterFullScreen(tester);
    expect(find.text('Exit full screen'), findsNothing);
    expect(find.byTooltip('View'), findsNothing);
    expect(find.text('Fit'), findsNothing);

    await tapPhoto(tester);
    final exit = find.text('Exit full screen');
    expect(exit, findsOneWidget);
    expect(
      tester.getBottomLeft(exit).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(InteractiveViewer)).dy),
    );
    await tapPhoto(tester);
    expect(exit, findsNothing);
    await tapPhoto(tester);
    await tester.tap(exit);
    await tester.pumpAndSettle();
    expect(find.byTooltip('View'), findsOneWidget);
    expect(exit, findsNothing);
  });

  testWidgets('swipes navigate and downward flick exits', (tester) async {
    final controller = await showViewer(tester);
    await enterFullScreen(tester);
    await tapPhoto(tester);
    await tester.drag(find.byType(InteractiveViewer), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(controller.index, 2);
    expect(find.text('Exit full screen'), findsNothing);
    await tester.drag(find.byType(InteractiveViewer), const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(controller.index, 1);
    await tester.drag(find.byType(InteractiveViewer), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(find.byTooltip('View'), findsOneWidget);
    expect(controller.index, 1);
  });

  testWidgets('downward pan while zoomed stays full screen', (tester) async {
    await showViewer(tester);
    await enterFullScreen(tester);
    final photo = find.byType(InteractiveViewer);
    await tester.tap(photo);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(photo);
    await tester.pumpAndSettle();
    await tester.drag(photo, const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(find.byTooltip('View'), findsNothing);
  });

  testWidgets('Tab exposes exit control and Escape exits', (tester) async {
    await showViewer(tester);
    await enterFullScreen(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(find.text('Exit full screen'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('View'), findsOneWidget);
  });
}
