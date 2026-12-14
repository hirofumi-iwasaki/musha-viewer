import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:exif/exif.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'c2pa.dart';
import 'directory_navigation.dart';
import 'folder_access.dart';
import 'image_format.dart';
import 'native_preview.dart';
import 'raw_metadata.dart';
import 'raw_preview.dart';
import 'source_access.dart';

class MetadataEntry {
  const MetadataEntry(
    this.group,
    this.key,
    this.value, {
    this.tag,
    this.rawValues,
  });
  final int? tag;
  final List<Object>? rawValues;
  final String group;
  final String key;
  final String value;
}

/// Reads a bounded snapshot. The source file is never opened for writing.
class ViewerService {
  static const maxBytes = 64 * 1024 * 1024;
  static const maxRawBytes = 256 * 1024 * 1024;

  Future<List<MetadataEntry>> fileInfo(String path) async {
    final access = SourceAccess.forId(path);
    final stat = await access.stat(path);
    if (!stat.isFile) {
      throw const FileSystemException('Not a regular file');
    }
    return [
      MetadataEntry('File', 'Name', access.displayName(path)),
      MetadataEntry('File', 'Size', '${stat.size} bytes'),
      MetadataEntry('File', 'Modified', stat.modified.toLocal().toString()),
    ];
  }

  Future<Uint8List> read(String path) => _readBounded(path, maxBytes);
  Future<Uint8List> readRawOriginal(String path) =>
      _readBounded(path, maxRawBytes);

  Future<Uint8List> _readBounded(String path, int limit) async {
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in SourceAccess.forId(path).openRead(path)) {
      total += chunk.length;
      if (total > limit) {
        throw FormatException(
          'File exceeds the ${limit ~/ (1024 * 1024)} MiB reading limit',
        );
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<RawPreview> rawPreview(String path) =>
      extractRawPreview(path, validate: _validatePreview);

  /// Decode the first flattened image of TIFF, PSD and EPS (embedded TIFF).
  /// Apple platforms use ImageIO. Elsewhere TIFF goes to the platform decoder
  /// when one is registered (WIC, GdkPixbuf), and PSD, or TIFF without a
  /// platform decoder, goes to the bundled Rust decoder. Returns null when
  /// the format is not routed here. Original bytes remain the input to
  /// metadata and verification.
  Future<Uint8List?> platformPreview(Uint8List bytes, String path) async {
    final name = previewName(path);
    // Use the same bounded decoder on every OS, including devices with a
    // system codec that would silently render a frame of an AVIF sequence.
    if (ImageFormat.fromName(name) == ImageFormat.avif) {
      return nativePreview(bytes, NativePreviewKind.avif);
    }
    if (!RegExp(r'\.(tiff?|psd|eps)$', caseSensitive: false).hasMatch(name)) {
      return null;
    }
    final isPsd = RegExp(r'\.psd$', caseSensitive: false).hasMatch(name);
    final input = RegExp(r'\.eps$', caseSensitive: false).hasMatch(name)
        ? extractEpsTiffPreview(bytes)
        : bytes;
    final apple = Platform.isMacOS || Platform.isIOS;
    if (apple || !isPsd) {
      try {
        final output = await const MethodChannel('musha_viewer/image_preview')
            .invokeMethod<Uint8List>('decode', input);
        if (output != null) return output;
        if (apple) throw const FormatException('No platform preview returned');
      } on MissingPluginException {
        if (apple) return null;
      } catch (_) {
        if (apple) rethrow;
      }
    }
    return nativePreview(
      input,
      isPsd ? NativePreviewKind.psd : NativePreviewKind.tiff,
    );
  }

  /// The bundled Rust decoder; overridable in tests.
  Future<Uint8List> nativePreview(Uint8List bytes, NativePreviewKind kind) =>
      decodeNativePreview(bytes, kind);

  /// The file name used to choose a decoder.
  String previewName(String path) => SourceAccess.forId(path).displayName(path);

  Future<Map<String, dynamic>> c2pa(Uint8List bytes, String name) =>
      verifyC2pa(bytes, name);

  Future<Map<String, dynamic>> c2paOnline(Uint8List bytes, String name) =>
      verifyC2paOnline(bytes, name);

  Future<List<MetadataEntry>> originalMetadata(
    Uint8List bytes,
    ImageFormat? format,
  ) {
    if (format != null &&
        (format.raw || format == ImageFormat.avif) &&
        format != ImageFormat.dng &&
        format != ImageFormat.nef) {
      return compute(extractRawMetadata, (bytes, format));
    }
    return exif(bytes);
  }

  Future<List<MetadataEntry>> exif(Uint8List bytes) =>
      compute(_extractExif, bytes);
}

/// Returns the embedded TIFF from a binary DOS EPS. PostScript is never run.
Uint8List extractEpsTiffPreview(Uint8List bytes) {
  if (bytes.length < 30 ||
      bytes[0] != 0xc5 ||
      bytes[1] != 0xd0 ||
      bytes[2] != 0xd3 ||
      bytes[3] != 0xc6) {
    throw const FormatException('EPS has no embedded TIFF preview');
  }
  final header = ByteData.sublistView(bytes);
  final offset = header.getUint32(20, Endian.little);
  final length = header.getUint32(24, Endian.little);
  if (offset < 30 ||
      length < 8 ||
      offset > bytes.length ||
      length > bytes.length - offset) {
    throw const FormatException('EPS has no valid embedded TIFF preview');
  }
  final tiff = Uint8List.sublistView(bytes, offset, offset + length);
  final little = tiff[0] == 0x49 && tiff[1] == 0x49;
  final big = tiff[0] == 0x4d && tiff[1] == 0x4d;
  if (!little && !big) {
    throw const FormatException('EPS has no valid embedded TIFF preview');
  }
  final magic = ByteData.sublistView(tiff)
      .getUint16(2, little ? Endian.little : Endian.big);
  if (magic != 42 && magic != 43) {
    throw const FormatException('EPS has no valid embedded TIFF preview');
  }
  return tiff;
}

Future<List<MetadataEntry>> _extractExif(Uint8List bytes) async {
  final tags = await readExifFromBytes(bytes);
  List<Object>? summaryValues(String key, IfdTag tag) {
    const imageTags = {0x010f, 0x0110};
    const exifTags = {
      0xa433,
      0xa434,
      0x829d,
      0x829a,
      0x8827,
      0x8833,
      0x920a,
      0x9003,
      0x9011,
    };
    final isImage = key.startsWith('Image ') && imageTags.contains(tag.tag);
    final isExif = key.startsWith('EXIF ') && exifTags.contains(tag.tag);
    if (!isImage && !isExif) return null;
    final values = tag.values;
    if (values is IfdBytes) {
      // Metadata strings are bounded independently of embedded binary data.
      if (values.length > 4096) return null;
      return values.bytes.toList();
    }
    if (values is IfdInts && values.ints.isNotEmpty) return [values.ints.first];
    if (values is IfdRatios && values.ratios.isNotEmpty) {
      final ratio = values.ratios.first;
      return [
        [ratio.numerator, ratio.denominator],
      ];
    }
    return null;
  }

  return [
    for (final tag in tags.entries)
      MetadataEntry(
        'EXIF',
        tag.key,
        tag.value.printable,
        tag: tag.value.tag,
        rawValues: summaryValues(tag.key, tag.value),
      ),
  ];
}

// Validate that the first frame can be decoded without holding a second
// full-resolution copy alongside the image used by the viewer.
Future<({int width, int height})> _validatePreview(Uint8List data) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(data);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final dimensions = (width: descriptor.width, height: descriptor.height);
      final codec = await descriptor.instantiateCodec(
        targetWidth: 1,
        targetHeight: 1,
      );
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      return dimensions;
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

enum DirectoryStatus { checking, available, needsPermission, failed }

class ViewerController extends ChangeNotifier {
  ViewerController(this.service);
  final ViewerService service;
  static Future<void> _rawWork = Future.value();
  int _session = 0;
  int _directorySession = 0;
  DirectoryNavigation? _directory;
  List<SourceEntry> _directoryEntries = const [];
  Map<String, SourceEntry> _directoryById = const {};
  int _directoryGeneration = 0;
  List<SourceEntry> get directoryEntries => _directoryEntries;
  int get directoryGeneration => _directoryGeneration;
  final Map<String, Future<_CachedPreview>> _previewLoads = {};

  void discardPrefetch() {
    _previewLoads.clear();
    _previewCache.invalidate();
  }

  void _clearDirectory() {
    _directory = null;
    _directoryEntries = const [];
    _directoryById = const {};
    discardPrefetch();
    _directoryGeneration++;
    _directorySession++;
  }

  Future<({Uint8List bytes, int? orientation, int size, DateTime modified})?>
  thumbnailSource(String path, int generation) async {
    final entry = _directoryById[path];
    if (_disposed || generation != _directoryGeneration || entry == null) {
      return null;
    }
    if (ImageFormat.fromName(entry.name)?.prefetchThumbnail != true) {
      return null;
    }
    try {
      final access = SourceAccess.forId(path);
      if (!await access.isAvailableOffline(path)) return null;
      if (_disposed || generation != _directoryGeneration) return null;
      var preview = _previewCache.get(path);
      if (preview != null) {
        final stat = await access.stat(path);
        if (!stat.isFile ||
            stat.size != preview.size ||
            stat.modified != preview.modified) {
          preview = null;
        }
      }
      preview ??= await _sharedPreview(path);
      if (_disposed || generation != _directoryGeneration) {
        return null;
      }
      return (
        bytes: preview.bytes,
        orientation: preview.raw == null || preview.raw!.hasJpegExifOrientation
            ? null
            : preview.raw!.orientation,
        size: preview.size,
        modified: preview.modified,
      );
    } catch (_) {
      return null;
    }
  }

  Future<_CachedPreview> _sharedPreview(String path) {
    final existing = _previewLoads[path];
    if (existing != null) return existing;
    final future = _loadPreview(path);
    _previewLoads[path] = future;
    future.then(
      (_) {
        if (identical(_previewLoads[path], future)) _previewLoads.remove(path);
      },
      onError: (Object _, StackTrace _) {
        if (identical(_previewLoads[path], future)) _previewLoads.remove(path);
      },
    );
    return future;
  }

  final _previewCache = AdjacentPreviewCache<_CachedPreview>(
    sizeOf: (p) => p.bytes.length + (p.raw?.iccProfile?.length ?? 0),
  );
  int? previewOrientation;
  Future<void>? _directoryDiscovery;
  Future<void> waitForDirectoryDiscovery() async {
    await _directoryDiscovery;
  }

  DirectoryStatus _directoryStatus = DirectoryStatus.checking;
  DirectoryStatus get directoryState => _directoryStatus;
  int get selectionGeneration => _session;
  String? get currentPath => _currentPath;
  bool get directoryNeedsPermission =>
      _directoryStatus == DirectoryStatus.needsPermission;
  String? get directoryStatus => switch (_directoryStatus) {
    DirectoryStatus.needsPermission => 'This photo only.',
    DirectoryStatus.failed => 'Could not list images in this folder.',
    _ => null,
  };
  bool get c2paVisibility =>
      c2paResult != null &&
          c2paResult!['status'] != 'absent' &&
          c2paResult!['status'] != 'unsupported' ||
      c2paResult == null && c2paStatus.startsWith('Verification unavailable') ||
      c2paResult == null &&
          c2paStatus.startsWith('Original file verification unavailable');
  int get currentIndex => _directory?.index ?? -1;
  int get imageCount => _directory?.paths.length ?? 0;
  bool get canPrevious => _directory?.previous != null;
  bool get canNext => _directory?.next != null;

  /// Lists the current image's folder again, after access was granted.
  Future<void> retryDirectory() async {
    final path = _currentPath;
    if (path == null) return;
    _clearDirectory();
    _directoryStatus = DirectoryStatus.checking;
    notifyListeners();
    final request = ++_directorySession;
    final discovery = _discoverDirectory(path, _session, request);
    _directoryDiscovery = discovery;
    await discovery;
  }

  Future<void> _discoverDirectory(String path, int session, int request) async {
    try {
      final entries = await SourceAccess.forId(path).siblings(path);
      final directory = DirectoryNavigation(
        entries.map((e) => e.id),
        current: path,
        names: {for (final e in entries) e.id: e.name},
      );
      if (!_current(session) || request != _directorySession) return;
      if (directory.index < 0) {
        throw const FileSystemException(
          'Image not present in accessible folder',
        );
      }
      // A document portal can expose a single file in a synthetic directory.
      // That directory is not evidence that its original parent is accessible.
      if (isDocumentPortalPath(path) && entries.length == 1) {
        _directoryStatus = DirectoryStatus.needsPermission;
        notifyListeners();
        return;
      }
      _directory = directory;
      _directoryById = {for (final entry in entries) entry.id: entry};
      _directoryEntries = List.unmodifiable(
        directory.paths.map((id) => _directoryById[id]!),
      );
      _directoryGeneration++;
      _directoryStatus = DirectoryStatus.available;
      notifyListeners();
      _prefetch();
    } catch (error) {
      if (!_current(session) || request != _directorySession) return;
      // Only a native folder grant can resolve these permission failures.
      // Missing files and I/O errors must never trigger the folder picker.
      final denied =
          error is PlatformException && error.code == 'folder_denied' ||
          error is FileSystemException &&
              const {1, 13}.contains(error.osError?.errorCode);
      _directoryStatus = denied
          ? DirectoryStatus.needsPermission
          : DirectoryStatus.failed;
      notifyListeners();
    }
  }

  Future<void> previous() async {
    final path = _directory?.movePrevious();
    if (path != null) await open(path);
  }

  Future<void> next() async {
    final path = _directory?.moveNext();
    if (path != null) await open(path);
  }

  String? _currentPath;
  ImageFormat? _format(String path) =>
      ImageFormat.fromName(SourceAccess.forId(path).displayName(path));

  Future<_CachedPreview> _loadPreview(String path) async {
    final access = SourceAccess.forId(path);
    if (!await access.isAvailableOffline(path)) {
      throw const FileSystemException('Not downloaded; skipped prefetch');
    }
    final before = await access.stat(path);
    if (!before.isFile) {
      throw const FileSystemException('Not a regular file');
    }
    final format = _format(path);
    final isRaw = format?.raw == true;
    // Direct previews contain the whole file, so an oversized (or unknown
    // size) file cannot fit in the cache and must not be read speculatively.
    if (!isRaw && (before.size < 0 || before.size > _previewCache.maxBytes)) {
      throw const FileSystemException('Too large for prefetch cache');
    }
    final raw = isRaw ? await service.rawPreview(path) : null;
    final data = raw?.bytes ?? await service.read(path);
    final after = await access.stat(path);
    if (before.size != after.size || before.modified != after.modified) {
      throw const FileSystemException('File changed during prefetch');
    }
    return _CachedPreview(data, raw, after.size, after.modified);
  }

  // Don't retain a converted image as an original snapshot, or run costly
  // AVIF conversions on behalf of an adjacent thumbnail.
  Future<void> _avifWork = Future.value();

  Future<Uint8List?> _convertAvif(Uint8List data, String path, int id) {
    final conversion = _avifWork.then((_) async {
      if (!_current(id)) return null;
      return service.platformPreview(data, path);
    });
    _avifWork = conversion.then<void>((_) {}, onError: (Object _) {});
    return conversion;
  }

  void _prefetch() {
    final directory = _directory;
    if (directory == null || loading) return;
    unawaited(
      _previewCache.prefetch([
        if (directory.previous != null &&
            _format(directory.previous!)?.prefetchThumbnail == true)
          directory.previous!,
        if (directory.next != null &&
            _format(directory.next!)?.prefetchThumbnail == true)
          directory.next!,
      ], _sharedPreview),
    );
  }

  bool _disposed = false;
  String? name;
  Uint8List? bytes;
  List<MetadataEntry> fileEntries = [], exifEntries = [], imageEntries = [];
  String? fileError, previewError, exifStatus;
  bool loading = false;
  Map<String, dynamic>? c2paResult;
  Map<String, dynamic>? onlineResult;
  String? onlineStatus;
  bool onlineVerifying = false;
  Uint8List? _onlineBytes;
  bool get canVerifyOnline =>
      !loading && _onlineBytes != null && !onlineVerifying;

  Future<void> verifyOnline() async {
    final snapshot = _onlineBytes;
    final currentName = name;
    if (!canVerifyOnline || snapshot == null || currentName == null) return;
    final id = _session;
    onlineVerifying = true;
    onlineStatus = 'Online verification in progress…';
    onlineResult = null;
    notifyListeners();
    final previous = _rawWork;
    final operation = previous.catchError((Object _) {}).then((_) async {
      if (!_current(id)) return;
      try {
        final value = await service.c2paOnline(snapshot, currentName);
        _update(id, () {
          onlineResult = value;
          onlineStatus =
              value['online_complete'] != true ||
                  value['status'] == 'error' ||
                  value['status'] == 'remote'
              ? 'Online check incomplete: ${value['online_error'] ?? 'Some information was unavailable.'}'
              : value['online_ocsp_status'] == 'revoked'
              ? 'Revocation check: revoked'
              : value['online_ocsp_status'] == 'good'
              ? 'Revocation check: not revoked'
              : 'Revocation check: incomplete';
          onlineVerifying = false;
        });
      } catch (error) {
        _update(id, () {
          onlineStatus = 'Online check unavailable: $error';
          onlineVerifying = false;
        });
      }
    });
    _rawWork = operation;
    await operation;
  }

  void _retainOnlineSnapshot(Uint8List data, Map<String, dynamic> result) {
    final status = result['status'];
    _onlineBytes = status == 'present' || status == 'remote' ? data : null;
  }

  String c2paStatus = 'Select an image to verify.';

  bool _current(int id) => !_disposed && id == _session;
  void _update(int id, void Function() change) {
    if (_current(id)) {
      change();
      notifyListeners();
    }
  }

  Future<void> open(String path) async {
    final id = ++_session;
    _currentPath = path;
    if (_directory != null && !_directory!.select(path)) {
      _clearDirectory();
    }
    previewOrientation = null;
    name = SourceAccess.forId(path).displayName(path);
    bytes = null;
    fileEntries = [];
    exifEntries = [];
    imageEntries = [];
    fileError = null;
    previewError = null;
    exifStatus = 'Reading EXIF…';
    loading = true;
    c2paResult = null;
    onlineResult = null;
    onlineStatus = null;
    onlineVerifying = false;
    _onlineBytes = null;
    c2paStatus = 'Verifying…';
    _directoryStatus = _directory == null
        ? DirectoryStatus.checking
        : DirectoryStatus.available;
    notifyListeners();
    var cached = _previewCache.get(path);
    final pending = _previewLoads[path];
    if (cached == null && pending != null) {
      try {
        cached = await pending;
      } catch (_) {
        // Speculative reads have stricter limits than an explicit open.
      }
      if (!_current(id)) return;
    }
    if (cached != null) {
      try {
        final stat = await SourceAccess.forId(path).stat(path);
        if (!_current(id)) return;
        if (!stat.isFile ||
            stat.size != cached.size ||
            stat.modified != cached.modified) {
          cached = null;
        }
      } catch (_) {
        if (!_current(id)) return;
        cached = null;
      }
    }
    _directoryDiscovery = null;
    if (_directory == null) {
      final request = ++_directorySession;
      _directoryDiscovery = _discoverDirectory(path, id, request);
    }
    final info = service
        .fileInfo(path)
        .then(
          (value) {
            _update(id, () => fileEntries = value);
          },
          onError: (Object error) {
            _update(
              id,
              () => fileError = 'File information unavailable: $error',
            );
          },
        );
    final format = ImageFormat.fromName(name!);
    if (format?.raw == true) {
      await _openRaw(path, id, cached);
      await info;
      if (_current(id)) _prefetch();
      return;
    }
    try {
      final data = cached?.bytes ?? await service.read(path);
      if (!_current(id)) return;
      final verification = _verifyOriginal(data, name!).then(
        (value) {
          _update(id, () {
            c2paResult = value;
            _retainOnlineSnapshot(data, value);
            c2paStatus = 'Offline verification';
          });
        },
        onError: (Object error) {
          _update(id, () => c2paStatus = 'Verification unavailable: $error');
        },
      );
      final metadata = service
          .originalMetadata(data, format)
          .then(
            (value) {
              _update(id, () {
                exifEntries = value;
                exifStatus = value.isEmpty
                    ? 'No EXIF tags returned by the parser.'
                    : null;
              });
            },
            onError: (Object error) {
              _update(id, () => exifStatus = 'EXIF could not be read: $error');
            },
          );
      try {
        var preview = data;
        var converted = false;
        late ({int width, int height}) dimensions;
        if (format == ImageFormat.avif) {
          if (!format!.matchesHeader(data)) {
            throw const FormatException(
              'File header does not match the extension.',
            );
          }
          final png = await _convertAvif(data, path, id);
          if (!_current(id)) return;
          if (png == null) {
            throw const FormatException('AVIF preview unavailable.');
          }
          preview = png;
          converted = true;
          dimensions = await _validatePreview(preview);
        } else {
          try {
            dimensions = await _validatePreview(preview);
          } catch (error, stack) {
            final platformPreview = await service.platformPreview(data, path);
            if (platformPreview == null) {
              Error.throwWithStackTrace(error, stack);
            }
            preview = platformPreview;
            dimensions = await _validatePreview(preview);
            converted = true;
          }
        }
        _update(id, () {
          bytes = preview;
          imageEntries = [
            if (format == ImageFormat.avif)
              const MetadataEntry('Image', 'Preview', 'AVIF still image')
            else if (converted)
              const MetadataEntry(
                'Image',
                'Preview',
                'Platform preview (may be downsampled)',
              ),
            MetadataEntry(
              'Image',
              'Decoded dimensions',
              '${dimensions.width} × ${dimensions.height} pixels',
            ),
          ];
          loading = false;
        });
      } catch (error) {
        _update(id, () {
          previewError = 'Image preview unavailable: $error';
          loading = false;
        });
      }
      await Future.wait([metadata, verification]);
    } catch (error) {
      _update(id, () {
        previewError = 'Could not read image: $error';
        exifStatus = 'EXIF unavailable because the file could not be read.';
        c2paStatus =
            'Verification unavailable because the file could not be read.';
        loading = false;
      });
    }
    await info;
    if (_current(id)) _prefetch();
  }

  Future<Map<String, dynamic>> _verifyOriginal(Uint8List data, String name) {
    final format = ImageFormat.fromName(name);
    if (format != null && format.c2paMime == null) {
      return Future.value(const {'status': 'unsupported'});
    }
    return service.c2pa(data, name);
  }

  Future<void> _openRaw(String path, int id, _CachedPreview? cached) async {
    // The preview is independent of whole-file verification: large RAW files
    // can still be displayed when the bounded original snapshot is unavailable.
    final format = _format(path);
    if (format?.c2paMime == null) {
      c2paResult = const {'status': 'unsupported'};
    }
    // Range reads and the verification snapshot use independent handles.
    // Reject the pair if the source changed during either read.
    final access = SourceAccess.forId(path);
    SourceStat? before;
    try {
      before = cached == null
          ? await access.stat(path)
          : SourceStat(
              isFile: true,
              size: cached.size,
              modified: cached.modified,
            );
    } catch (_) {
      // Some document providers can supply bytes but no file attributes.
    }
    if (!_current(id)) return;
    var changed = false;
    Future<bool> unchanged() async {
      if (!_current(id) || changed) return false;
      final initial = before;
      if (initial == null || !initial.isFile) return true;
      try {
        final after = await access.stat(path);
        if (after.isFile &&
            after.size == initial.size &&
            after.modified == initial.modified) {
          return _current(id) && !changed;
        }
      } catch (_) {
        // A previously readable file may have been moved or removed.
      }
      changed = true;
      _update(id, () {
        _previewCache.invalidate();
        bytes = null;
        previewOrientation = null;
        imageEntries = [];
        exifEntries = [];
        fileEntries = [];
        previewError = 'The file changed while opening. Please reopen it.';
        exifStatus = previewError;
        _onlineBytes = null;
        c2paResult = null;
        c2paStatus = previewError!;
        loading = false;
      });
      return false;
    }

    void updateIfUnchanged(void Function() action) {
      if (!changed) _update(id, action);
    }

    final previousRawWork = _rawWork;
    final original = previousRawWork.catchError((Object _) {}).then((_) async {
      if (!_current(id) || changed) return;
      await service
          .readRawOriginal(path)
          .then(
            (data) async {
              if (!await unchanged()) return;
              await Future.wait([
                service
                    .originalMetadata(data, format)
                    .then(
                      (entries) {
                        updateIfUnchanged(() {
                          exifEntries = entries;
                          exifStatus = entries.isEmpty
                              ? 'No EXIF tags returned by the parser.'
                              : null;
                        });
                      },
                      onError: (Object error) {
                        updateIfUnchanged(
                          () => exifStatus = 'EXIF could not be read: $error',
                        );
                      },
                    ),
                _verifyOriginal(data, name!).then(
                  (value) {
                    updateIfUnchanged(() {
                      c2paResult = value;
                      _retainOnlineSnapshot(data, value);
                      c2paStatus = 'Offline verification of original file';
                    });
                  },
                  onError: (Object error) {
                    updateIfUnchanged(
                      () => c2paStatus = 'Verification unavailable: $error',
                    );
                  },
                ),
              ]);
            },
            onError: (Object error) {
              updateIfUnchanged(() {
                exifStatus = 'EXIF unavailable: $error';
                c2paStatus = 'Original file verification unavailable: $error';
              });
            },
          );
    });
    _rawWork = original;
    try {
      final preview = cached?.raw ?? await service.rawPreview(path);
      if (!await unchanged()) {
        await original;
        return;
      }
      // rawPreview already checked the selected JPEG with the Flutter codec.
      updateIfUnchanged(() {
        bytes = preview.bytes;
        previewOrientation = preview.hasJpegExifOrientation
            ? null
            : preview.orientation;
        imageEntries = [
          MetadataEntry(
            'Image',
            'Preview source',
            preview.width <= 512 && preview.height <= 512
                ? 'Embedded thumbnail'
                : 'Embedded RAW JPEG (not developed RAW)',
          ),
          MetadataEntry(
            'Image',
            'Decoded preview dimensions',
            '${preview.width} × ${preview.height} pixels',
          ),
          if (preview.orientation != null)
            MetadataEntry(
              'Image',
              'TIFF orientation',
              '${preview.orientation}',
            ),
          MetadataEntry(
            'Image',
            'TIFF ICC profile',
            preview.iccProfile == null
                ? 'Not present or unsupported'
                : 'Present; not applied separately',
          ),
        ];
        loading = false;
      });
    } catch (error) {
      updateIfUnchanged(() {
        previewError = 'Embedded RAW preview unavailable: $error';
        loading = false;
      });
    }
    await original;
  }

  @override
  void dispose() {
    _disposed = true;
    _onlineBytes = null;
    _session++;
    _clearDirectory();
    super.dispose();
  }
}

class _CachedPreview {
  const _CachedPreview(this.bytes, this.raw, this.size, this.modified);
  final Uint8List bytes;
  final RawPreview? raw;
  final int size;
  final DateTime modified;
}
