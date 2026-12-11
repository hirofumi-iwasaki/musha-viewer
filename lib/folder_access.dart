import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

/// Folder read access for adjacent-image navigation.
///
/// On macOS and iOS the system grants only the opened file. The native side
/// asks for its folder with the system picker and remembers the grant as a
/// read-only bookmark, so a folder (and every folder inside it) is asked for
/// at most once across launches. Android does the same with persisted Storage
/// Access Framework tree permissions. Windows and Linux have no such
/// restriction; there a folder picker is shown only when listing fails.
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

  /// Asks the user to grant [initialDirectory] (or a folder containing it).
  /// Returns the granted folder, or null when cancelled.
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
/// Platform URIs (Android `content://`) are matched by the native side, which
/// returns the covered folder itself. On Windows paths are compared without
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
