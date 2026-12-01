import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

/// Folder read access for adjacent-image navigation.
///
/// On macOS the App Sandbox grants only the opened file. The native side asks
/// for its folder with the system open panel and remembers the grant as a
/// read-only security-scoped bookmark, so a folder (and every folder inside
/// it) is asked for at most once across launches.
class FolderAccess {
  static const _channel = MethodChannel('musha_viewer/folder_access');

  /// Re-activates folders granted in earlier launches.
  static Future<void> restore() async {
    if (!Platform.isMacOS) return;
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
    if (!Platform.isMacOS) {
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

/// Whether granting [granted] gives access to [directory].
bool folderCovers(String granted, String directory) {
  final root = Directory(granted).absolute.path;
  final target = Directory(directory).absolute.path;
  if (root == target) return true;
  final prefix = root.endsWith(Platform.pathSeparator)
      ? root
      : '$root${Platform.pathSeparator}';
  return target.startsWith(prefix);
}
