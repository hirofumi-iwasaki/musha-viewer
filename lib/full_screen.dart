import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

/// Tracks app full screen mode and, on desktop, native window events.
class FullScreenController extends ChangeNotifier with WindowListener {
  FullScreenController({required this.nativeWindow}) {
    if (nativeWindow) {
      windowManager.addListener(this);
      unawaited(_readInitialState());
    }
  }

  final bool nativeWindow;
  bool _active = false;
  bool _transitioning = false;
  bool _disposed = false;
  int _revision = 0;

  bool get active => _active;
  bool get transitioning => _transitioning;

  Future<void> _readInitialState() async {
    final revision = _revision;
    try {
      final value = await windowManager.isFullScreen();
      if (!_disposed && revision == _revision) _setState(value);
    } catch (_) {
      // The native window may not be available yet.
    }
  }

  void _setState(bool value) {
    if (_disposed || _active == value) return;
    _active = value;
    notifyListeners();
  }

  /// Returns false if an operation is already in progress or the OS rejects it.
  Future<bool> setActive(bool value) async {
    if (_disposed || _transitioning) return false;
    if (_active == value) return true;
    final revision = ++_revision;
    _transitioning = true;
    notifyListeners();
    try {
      if (nativeWindow) await windowManager.setFullScreen(value);
      // A native event received while awaiting the call is more recent.
      if (!_disposed && revision == _revision) _setState(value);
      return true;
    } catch (_) {
      return false;
    } finally {
      if (!_disposed) {
        _transitioning = false;
        notifyListeners();
      }
    }
  }

  @override
  void onWindowEnterFullScreen() {
    _revision++;
    _setState(true);
  }

  @override
  void onWindowLeaveFullScreen() {
    _revision++;
    _setState(false);
  }

  @override
  void dispose() {
    _disposed = true;
    if (nativeWindow) windowManager.removeListener(this);
    super.dispose();
  }
}
