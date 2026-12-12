import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/full_screen.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('local mode changes state without invoking the plugin', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final controller = FullScreenController(nativeWindow: false);
    expect(await controller.setActive(true), isTrue);
    expect(controller.active, isTrue);
    expect(await controller.setActive(false), isTrue);
    expect(controller.active, isFalse);
    expect(calls, isEmpty);
    controller.dispose();
  });

  test('native transitions suppress duplicates and report failures', () async {
    final pending = Completer<void>();
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isFullScreen') return false;
      if (call.method == 'setFullScreen') {
        calls++;
        await pending.future;
      }
      return null;
    });
    final controller = FullScreenController(nativeWindow: true);
    await Future<void>.delayed(Duration.zero);
    final first = controller.setActive(true);
    expect(controller.transitioning, isTrue);
    expect(await controller.setActive(true), isFalse);
    expect(calls, 1);
    pending.completeError(PlatformException(code: 'failed'));
    expect(await first, isFalse);
    expect(controller.active, isFalse);
    expect(controller.transitioning, isFalse);
    controller.dispose();
  });

  test(
    'native events take precedence over an older initial read and call',
    () async {
      final initial = Completer<bool>();
      final pending = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isFullScreen') return initial.future;
        if (call.method == 'setFullScreen') await pending.future;
        return null;
      });
      final controller = FullScreenController(nativeWindow: true);
      expect(windowManager.listeners, contains(controller));
      final operation = controller.setActive(true);
      controller.onWindowEnterFullScreen();
      controller.onWindowLeaveFullScreen();
      initial.complete(true);
      pending.complete();
      expect(await operation, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(controller.active, isFalse);
      controller.onWindowEnterFullScreen();
      expect(controller.active, isTrue);
      controller.dispose();
      expect(windowManager.listeners, isNot(contains(controller)));
    },
  );
}
