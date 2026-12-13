import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/finder_open.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/finder_open');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<Object?> pending;
  late List<int> released;

  setUp(() {
    pending = [];
    released = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'takePending') {
        final result = pending;
        pending = [];
        return result;
      }
      if (call.method == 'release') released.add(call.arguments as int);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'opens concurrently, deduplicates IDs, and releases after completion',
    () async {
      pending = [
        {'id': 1, 'path': '/a.jpg'},
        {'id': 1, 'path': '/a.jpg'},
        {'id': 2, 'path': '/a.jpg'},
        {'id': 3},
      ];
      final completions = <Completer<void>>[];
      var invalid = 0;
      final bridge = FinderOpenBridge(channel: channel);
      await bridge.start((path) {
        final completion = Completer<void>();
        completions.add(completion);
        return completion.future;
      }, () => invalid++);
      expect(completions.length, 2);
      expect(invalid, 1);
      expect(released, [3]);
      bridge.dispose();
      completions[1].complete();
      completions[0].complete();
      await Future<void>.delayed(Duration.zero);
      expect(released, [3, 2, 1]);
    },
  );

  test('drains a notification received during initial drain', () async {
    final first = Completer<Object?>();
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'takePending') {
        calls++;
        if (calls == 1) return first.future;
        return [
          {'id': 4, 'path': '/b.png'},
        ];
      }
      return null;
    });
    final paths = <String>[];
    final bridge = FinderOpenBridge(channel: channel);
    final started = bridge.start((path) async => paths.add(path), () {});
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('available'),
      ),
      (_) {},
    );
    first.complete([]);
    await started;
    expect(paths, ['/b.png']);
    bridge.dispose();
  });
}
