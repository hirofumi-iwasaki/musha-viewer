import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

/// Folder read access for adjacent-image navigation.
///
/// Native platforms use a temporary candidate and only persist it after the
/// caller confirms the original selection is still current. Snap may use a
/// portal folder picker. All picker requests require an explicit user action.
class FolderAccess {
  static const _channel = MethodChannel('musha_viewer/folder_access');

  /// Whether this platform remembers folder grants natively.
  static bool get usesNativeGrants =>
      Platform.isMacOS || Platform.isIOS || Platform.isAndroid;

  /// Re-activates folders granted in earlier launches.
  static Future<void> restore() async {
    if (!usesNativeGrants) return;
    try {
      await _channel.invokeListMethod<String>('restore');
    } catch (_) {}
  }

  /// Returns a temporary candidate token on native platforms, or a path.
  static Future<String?> request(
    String? initialDirectory, {
    String? message,
    String? prompt,
  }) {
    if (!usesNativeGrants) {
      return getDirectoryPath(
        initialDirectory: initialDirectory,
        confirmButtonText: prompt,
      );
    }
    return _channel.invokeMethod<String>('request', {
      'initialDirectory': initialDirectory,
      'message': message,
      'prompt': prompt,
    });
  }

  /// A first acceptance prepares only temporary access. Confirm the same
  /// selection again before saving a bookmark or permanent tree grant.
  static Future<bool> confirm(String token, bool Function() current) async {
    if (!await _finish(token, accept: current())) return false;
    return _finish(token, accept: current());
  }

  static Future<bool> discard(String token) => _finish(token, accept: false);

  static Future<bool> _finish(String token, {required bool accept}) async =>
      await _channel.invokeMethod<bool>('finishFolderAccess', {
        'token': token,
        'accept': accept,
      }) ??
      false;

  static bool get canRequest =>
      usesNativeGrants ||
      (Platform.isLinux && Platform.environment.containsKey('SNAP'));
}

/// Opening files and reporting cloud availability on mobile platforms, where
/// the system document picker must hand out the original (not a copy) so its
/// folder can be used for previous/next navigation.
class DocumentPicker {
  static const _channel = MethodChannel('musha_viewer/folder_access');

  /// Whether files are opened through the native picker.
  static bool get isNative => Platform.isIOS || Platform.isAndroid;

  /// Returns the picked file's path (iOS) or URI (Android), or null when
  /// cancelled.
  static Future<String?> openFile(Iterable<String> extensions) => _channel
      .invokeMethod<String>('openFile', {'extensions': extensions.toList()});

  /// Whether reading [path] avoids a cloud download (iCloud Drive).
  static Future<bool> isAvailableOffline(String path) async =>
      await _channel.invokeMethod<bool>('isAvailableOffline', {'path': path}) ??
      false;
}

/// Whether granting [granted] gives access to [directory].
///
/// The native provider checks Android content URIs. This fallback only
/// accepts identical URIs. On Windows paths are compared without
/// regard to case and with either separator.
bool folderCovers(String granted, String directory, {bool? windows}) {
  if (granted.contains('://') || directory.contains('://')) {
    return granted == directory;
  }
  final isWindows = windows ?? Platform.isWindows;
  String normalize(String path) {
    var value = windows == null ? Directory(path).absolute.path : path;
    if (isWindows) {
      value = value.replaceAll('/', r'\').toLowerCase();
      if (value.startsWith(r'\\?\unc\')) {
        value = r'\\' + value.substring(8);
      } else if (value.startsWith(r'\\?\')) {
        value = value.substring(4);
      }
    }
    return value;
  }

  final separator = isWindows ? r'\' : '/';
  final root = normalize(granted);
  final target = normalize(directory);
  if (root == target) return true;
  final prefix = root.endsWith(separator) ? root : '$root$separator';
  return target.startsWith(prefix);
}

/// A single-file portal export has a synthetic parent, not the source folder.
bool isDocumentPortalPath(String path) =>
    Platform.isLinux &&
    RegExp(r'^/run/user/\d+/doc/[^/]+/[^/]+$').hasMatch(path);
