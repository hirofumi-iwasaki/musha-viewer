import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'directory_navigation.dart';

/// Size and modification time of a source, used to detect changes.
class SourceStat {
  const SourceStat({
    required this.isFile,
    required this.size,
    required this.modified,
  });
  final bool isFile;
  final int size;
  final DateTime modified;
}

/// A supported image next to the current one.
class SourceEntry {
  const SourceEntry(this.id, this.name);

  /// A file path, or a platform URI such as Android `content://`.
  final String id;

  /// The file name shown to the user and used for ordering.
  final String name;
}

/// Random access to a read-only source.
abstract class RangeReader {
  int get length;
  Future<Uint8List> read(int offset, int count);
  Future<void> close();
}

/// Read-only access to images, independent of how the platform names them.
///
/// Desktop platforms and iOS use file paths. Android's Storage Access
/// Framework hands out `content://` URIs that `dart:io` cannot open, so those
/// are served by a platform implementation registered with [register].
/// Sources are never opened for writing.
abstract class SourceAccess {
  static final List<SourceAccess> _registered = [];

  /// Adds a platform implementation that takes precedence for the ids it
  /// [handles].
  static void register(SourceAccess access) => _registered.insert(0, access);

  static SourceAccess forId(String id) {
    for (final access in _registered) {
      if (access.handles(id)) return access;
    }
    return LocalSourceAccess.instance;
  }

  bool handles(String id);
  String displayName(String id);

  /// The folder to ask permission for, or null when there is none.
  String? parentOf(String id);
  Future<SourceStat> stat(String id);
  Stream<List<int>> openRead(String id);
  Future<RangeReader> openRange(String id);

  /// Supported images in the same folder as [id], including [id] itself.
  /// Throws when the folder cannot be read.
  Future<List<SourceEntry>> siblings(String id);

  /// Whether reading [id] avoids downloading it from a cloud provider.
  /// Prefetching skips sources that are not available offline.
  Future<bool> isAvailableOffline(String id) async => true;
}

String basename(String path) => path.split(RegExp(r'[/\\]')).last;

/// File paths through `dart:io`.
class LocalSourceAccess extends SourceAccess {
  LocalSourceAccess._();
  static final instance = LocalSourceAccess._();

  /// Platform hook that reports cloud placeholders (OneDrive, iCloud Drive).
  static Future<bool> Function(String path)? offlineCheck;

  @override
  bool handles(String id) => true;

  @override
  String displayName(String id) => basename(id);

  @override
  String? parentOf(String id) => File(id).parent.absolute.path;

  @override
  Future<SourceStat> stat(String id) async {
    final stat = await File(id).stat();
    return SourceStat(
      isFile: stat.type == FileSystemEntityType.file,
      size: stat.size,
      modified: stat.modified,
    );
  }

  @override
  Stream<List<int>> openRead(String id) => File(id).openRead();

  @override
  Future<RangeReader> openRange(String id) async {
    final file = await File(id).open();
    try {
      return _FileRangeReader(file, await file.length());
    } catch (_) {
      await file.close();
      rethrow;
    }
  }

  @override
  Future<List<SourceEntry>> siblings(String id) async {
    final entries = <SourceEntry>[];
    await for (final entity in Directory(
      File(id).parent.path,
    ).list(followLinks: false)) {
      if (entity is File && isSupportedImagePath(entity.path)) {
        entries.add(SourceEntry(entity.path, basename(entity.path)));
      }
    }
    return entries;
  }

  @override
  Future<bool> isAvailableOffline(String id) async {
    final check = offlineCheck;
    if (check == null) return true;
    try {
      return await check(id);
    } catch (_) {
      return true;
    }
  }
}

class _FileRangeReader implements RangeReader {
  _FileRangeReader(this.file, this.length);
  final RandomAccessFile file;
  @override
  final int length;

  @override
  Future<Uint8List> read(int offset, int count) async {
    await file.setPosition(offset);
    return file.read(count);
  }

  @override
  Future<void> close() => file.close();
}
