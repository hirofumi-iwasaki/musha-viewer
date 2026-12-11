import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'source_access.dart';

/// Android Storage Access Framework documents (`content://` URIs), read
/// through the platform because `dart:io` cannot open them. Reads are
/// bounded chunks; the document is never opened for writing.
class ContentSourceAccess extends SourceAccess {
  ContentSourceAccess({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('musha_viewer/content');
  final MethodChannel _channel;
  final _names = <String, String>{};
  static const chunkSize = 4 * 1024 * 1024;

  @override
  bool handles(String id) => id.startsWith('content://');

  // SAF providers do not generally report whether a document is local.
  // Opening a selected document is explicit, but prefetch must stay offline.
  @override
  Future<bool> isAvailableOffline(String id) async => false;

  /// Fetches and caches the display name before [id] is shown.
  Future<void> prepare(String id) async {
    await stat(id);
  }

  @override
  String displayName(String id) {
    final cached = _names[id];
    if (cached != null) return cached;
    // Document IDs of local storage are path-like ("primary:DCIM/a.jpg").
    final segment = Uri.parse(id).pathSegments.lastOrNull ?? id;
    return basename(segment.split(':').last);
  }

  /// The document itself stands for its folder: the platform reports it
  /// back when a granted folder covers it.
  @override
  String? parentOf(String id) => id;

  @override
  Future<SourceStat> stat(String id) async {
    final result = await _channel.invokeMapMethod<String, Object?>('stat', {
      'uri': id,
    });
    if (result == null) throw StateError('No document information');
    final name = result['name'];
    if (name is String && name.isNotEmpty) _names[id] = name;
    final size = result['size'];
    if (size is! int) throw StateError('Document size unavailable');
    final modified = result['modified'];
    return SourceStat(
      isFile: result['isFile'] != false,
      size: size,
      modified: modified is int
          ? DateTime.fromMillisecondsSinceEpoch(modified)
          : DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Future<Uint8List> _read(String id, int offset, int count) async =>
      await _channel.invokeMethod<Uint8List>('read', {
        'uri': id,
        'offset': offset,
        'count': count,
      }) ??
      Uint8List(0);

  @override
  Stream<List<int>> openRead(String id) async* {
    var offset = 0;
    while (true) {
      final chunk = await _read(id, offset, chunkSize);
      if (chunk.isEmpty) return;
      yield chunk;
      offset += chunk.length;
      if (chunk.length < chunkSize) return;
    }
  }

  @override
  Future<RangeReader> openRange(String id) async =>
      _ContentRangeReader(this, id, (await stat(id)).size);

  @override
  Future<List<SourceEntry>> siblings(String id) async {
    final result = await _channel.invokeListMethod<Object?>('siblings', {
      'uri': id,
    });
    final entries = <SourceEntry>[];
    for (final item in result ?? const []) {
      if (item is! Map) continue;
      final childId = item['id'], name = item['name'];
      if (childId is! String || name is! String) continue;
      _names[childId] = name;
      entries.add(SourceEntry(childId, name));
    }
    return entries;
  }
}

class _ContentRangeReader implements RangeReader {
  _ContentRangeReader(this.access, this.id, this.length);
  final ContentSourceAccess access;
  final String id;
  @override
  final int length;

  @override
  Future<Uint8List> read(int offset, int count) async {
    final builder = BytesBuilder(copy: false);
    while (count > 0) {
      final size = count < ContentSourceAccess.chunkSize
          ? count
          : ContentSourceAccess.chunkSize;
      final chunk = await access._read(id, offset, size);
      if (chunk.isEmpty) break;
      builder.add(chunk);
      offset += chunk.length;
      count -= chunk.length;
    }
    return builder.takeBytes();
  }

  @override
  Future<void> close() async {}
}
