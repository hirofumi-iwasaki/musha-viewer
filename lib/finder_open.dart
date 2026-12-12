import 'dart:async';

import 'package:flutter/services.dart';

/// Receives Finder requests after the application has finished initializing.
class FinderOpenBridge {
  FinderOpenBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('musha_viewer/finder_open');

  final MethodChannel _channel;
  // The native queue assigns increasing IDs and drains in arrival order.
  int _lastId = 0;
  Future<void> Function(String)? _onOpen;
  void Function()? _onInvalid;
  bool _disposed = false;
  bool _draining = false;
  bool _drainAgain = false;

  Future<void> start(
    Future<void> Function(String path) onOpen,
    void Function() onInvalid,
  ) async {
    if (_disposed) return;
    _onOpen = onOpen;
    _onInvalid = onInvalid;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'available') await _drain();
    });
    await _drain();
  }

  Future<void> _drain() async {
    if (_disposed) return;
    if (_draining) {
      _drainAgain = true;
      return;
    }
    _draining = true;
    try {
      do {
        _drainAgain = false;
        final events = await _channel.invokeListMethod<Object?>('takePending');
        for (final event in events ?? const []) {
          if (event is! Map) {
            if (!_disposed) _onInvalid?.call();
            continue;
          }
          final id = event['id'];
          if (id is! int) {
            if (!_disposed) _onInvalid?.call();
            continue;
          }
          if (id <= _lastId) continue;
          _lastId = id;
          final path = event['path'];
          if (_disposed || path is! String || path.isEmpty) {
            if (!_disposed) _onInvalid?.call();
            unawaited(_release(id));
          } else {
            unawaited(_open(id, path));
          }
        }
      } while (_drainAgain && !_disposed);
    } finally {
      _draining = false;
    }
  }

  Future<void> _open(int id, String path) async {
    try {
      await _onOpen?.call(path);
    } finally {
      await _release(id);
    }
  }

  Future<void> _release(int id) async {
    await _channel.invokeMethod<void>('release', id);
  }

  void dispose() {
    _disposed = true;
    _channel.setMethodCallHandler(null);
    _onOpen = null;
    _onInvalid = null;
  }
}
