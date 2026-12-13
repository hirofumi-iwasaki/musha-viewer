import 'dart:typed_data';

import 'source_access.dart';

/// An embedded JPEG preview, not a developed RAW image.
class RawPreview {
  const RawPreview({
    required this.bytes,
    required this.width,
    required this.height,
    this.orientation,
    this.iccProfile,
    this.hasJpegExifOrientation = false,
  });

  final Uint8List bytes;
  final int width;
  final int height;

  /// TIFF orientation (1–8), when present.
  final int? orientation;

  /// TIFF ICC profile, when present and within the size limit.
  final Uint8List? iccProfile;

  /// Whether the JPEG itself specifies an EXIF orientation.
  final bool hasJpegExifOrientation;
}

class RawPreviewException implements Exception {
  const RawPreviewException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads the container directory and selects the largest usable embedded JPEG.
/// File data is accessed by range; neither the RAW file nor untrusted TIFF
/// counts are loaded wholesale. BigTIFF and non-JPEG previews are unsupported.
Future<RawPreview> extractRawPreview(
  String path, {
  Future<void> Function(Uint8List bytes)? validate,
}) async {
  final source = SourceAccess.forId(path);
  final name = source.displayName(path).toLowerCase();
  final file = await source.openRange(path);
  try {
    return await _Reader(file, file.length, validate).extract(name);
  } finally {
    await file.close();
  }
}

class _Reader {
  _Reader(this.file, this.length, this.validate);
  final Future<void> Function(Uint8List bytes)? validate;
  final RangeReader file;
  final int length;
  static const maxPreviewBytes = 64 * 1024 * 1024;
  static const maxProfileBytes = 4 * 1024 * 1024;
  static const maxJpegTablesBytes = 1024 * 1024;
  static const maxIfds = 128;
  static const maxEntries = 512;
  late Endian endian;

  Future<Uint8List> read(int offset, int count) async {
    if (offset < 0 || count < 0 || offset > length || count > length - offset) {
      throw const RawPreviewException('Invalid RAW TIFF offset or length.');
    }
    final bytes = await file.read(offset, count);
    if (bytes.length != count) {
      throw const RawPreviewException('Truncated RAW file.');
    }
    return bytes;
  }

  int u16(Uint8List b, int o) => ByteData.sublistView(b).getUint16(o, endian);
  int u32(Uint8List b, int o) => ByteData.sublistView(b).getUint32(o, endian);

  Future<RawPreview> extract(String name) async {
    if (name.endsWith('.raf')) return _extractRaf();
    if (name.endsWith('.cr3')) return _extractCr3();
    final h = await read(0, 8);
    if (h[0] == 0x49 && h[1] == 0x49) {
      endian = Endian.little;
    } else if (h[0] == 0x4d && h[1] == 0x4d) {
      endian = Endian.big;
    } else {
      throw const RawPreviewException('Invalid RAW TIFF header.');
    }
    final magic = u16(h, 2);
    final validMagic = name.endsWith('.rw2')
        ? endian == Endian.little && magic == 85
        : name.endsWith('.orf')
        ? (endian == Endian.little && (magic == 0x4f52 || magic == 0x5253)) ||
              (endian == Endian.big && magic == 0x4f52)
        : magic == 42;
    if (!validMagic) {
      throw const RawPreviewException('Unsupported RAW TIFF format.');
    }
    if (name.endsWith('.cr2')) {
      final cr = await read(8, 4);
      if (cr[0] != 0x43 || cr[1] != 0x52 || cr[2] != 2 || cr[3] != 0) {
        throw const RawPreviewException('Invalid CR2 header.');
      }
    }
    final pending = <int>[u32(h, 4)];
    final visited = <int>{};
    final candidates = <_Candidate>[];
    var auxiliaryBytes = 0;
    Future<Uint8List> auxiliary(int offset, int size) {
      auxiliaryBytes += size;
      if (auxiliaryBytes > 16 * 1024 * 1024) {
        throw const RawPreviewException('RAW search limit exceeded.');
      }
      return read(offset, size);
    }

    int? rootOrientation;
    Uint8List? rootIcc;
    while (pending.isNotEmpty) {
      final offset = pending.removeLast();
      if (offset == 0 || !visited.add(offset)) continue;
      if (visited.length > maxIfds) {
        throw const RawPreviewException(
          'RAW contains too many TIFF directories.',
        );
      }
      final count = u16(await read(offset, 2), 0);
      if (count > maxEntries) {
        throw const RawPreviewException('RAW TIFF directory is too large.');
      }
      final entries = await read(offset + 2, count * 12 + 4);
      int? jpegOffset,
          jpegLength,
          orientation,
          compression,
          stripOffset,
          stripLength;
      Uint8List? icc;
      Uint8List? jpegTables;
      var unsupportedJpegTables = false;
      for (var i = 0; i < count; i++) {
        final o = i * 12;
        final tag = u16(entries, o),
            type = u16(entries, o + 2),
            n = u32(entries, o + 4);
        if (tag == 0x927c && name.endsWith('.orf') && type == 7 && n >= 12) {
          final maker = u32(entries, o + 8);
          final candidate = await _olympusPreview(maker, n);
          if (candidate != null) candidates.add(candidate);
        }
        if (tag == 0x002e &&
            name.endsWith('.rw2') &&
            (type == 1 || type == 7) &&
            n > 4) {
          candidates.add(_Candidate(u32(entries, o + 8), n, null, null, null));
        }
        if (tag == 34675 &&
            (type == 1 || type == 7) &&
            n > 0 &&
            n <= maxProfileBytes) {
          icc = n <= 4
              ? Uint8List.fromList(entries.sublist(o + 8, o + 8 + n))
              : await auxiliary(u32(entries, o + 8), n);
        }
        // TIFF Technical Note 2 stores shared JPEG tables as an abbreviated
        // JPEG stream in tag 347. Only a bounded, single-strip image can be
        // returned as one standalone JPEG by this reader.
        if (tag == 347) {
          if (type != 7 || n < 4 || n > maxJpegTablesBytes) {
            unsupportedJpegTables = true;
          } else {
            jpegTables = n <= 4
                ? Uint8List.fromList(entries.sublist(o + 8, o + 8 + n))
                : await auxiliary(u32(entries, o + 8), n);
          }
        }
        if (!const {
              0x0112,
              0x0103,
              0x0201,
              0x0202,
              0x0111,
              0x0117,
              0x014a,
              0x8769,
            }.contains(tag) ||
            (type != 3 &&
                type != 4 &&
                !(type == 13 && (tag == 0x014a || tag == 0x8769)))) {
          continue;
        }
        final size = type == 3 ? 2 : 4;
        if (n == 0 || n > maxEntries) continue;
        final data = n * size <= 4
            ? Uint8List.sublistView(entries, o + 8, o + 8 + n * size)
            : await read(u32(entries, o + 8), n * size);
        int value(int j) =>
            type == 3 ? u16(data, j * size) : u32(data, j * size);
        switch (tag) {
          case 0x0112:
            orientation = value(0);
            break;
          case 0x0103:
            compression = value(0);
            break;
          case 0x0201:
            jpegOffset = value(0);
            break;
          case 0x0202:
            jpegLength = value(0);
            break;
          case 0x0111:
            if (n == 1) stripOffset = value(0);
            break;
          case 0x0117:
            if (n == 1) stripLength = value(0);
            break;
          case 0x014a:
          case 0x8769:
            for (var j = 0; j < n; j++) {
              final next = value(j);
              if (next == 0 ||
                  visited.contains(next) ||
                  pending.contains(next)) {
                continue;
              }
              if (visited.length + pending.length >= maxIfds) {
                throw const RawPreviewException(
                  'RAW contains too many TIFF directories.',
                );
              }
              pending.add(next);
            }
            break;
        }
      }
      if (visited.length == 1) {
        rootOrientation = orientation;
        rootIcc = icc;
      }
      final next = u32(entries, count * 12);
      if (next != 0) pending.add(next);
      if (jpegOffset != null && jpegLength != null) {
        candidates.add(
          _Candidate(jpegOffset, jpegLength, orientation, icc, null),
        );
      }
      if ((compression == 6 || compression == 7) &&
          !(compression == 7 && unsupportedJpegTables) &&
          stripOffset != null &&
          stripLength != null) {
        candidates.add(
          _Candidate(
            stripOffset,
            stripLength,
            orientation,
            icc,
            compression == 7 ? jpegTables : null,
          ),
        );
      }
    }
    return _select(candidates, rootOrientation, rootIcc);
  }

  Future<_Candidate?> _olympusPreview(int base, int size) async {
    if (base > this.length || size > this.length - base || size < 14) {
      return null;
    }
    final header = await read(base, 12);
    if (String.fromCharCodes(header.sublist(0, 8)) != 'OLYMPUS\x00' ||
        header[8] != 0x49 ||
        header[9] != 0x49) {
      return null;
    }
    // Olympus's versioned MakerNote offsets are relative to its own header.
    Future<Map<int, int>?> directory(int relative) async {
      if (relative < 12 || relative > size - 2) return null;
      final countData = ByteData.sublistView(await read(base + relative, 2));
      final count = countData.getUint16(0, Endian.little);
      if (count > maxEntries || count * 12 > size - relative - 2) return null;
      final entries = ByteData.sublistView(
        await read(base + relative + 2, count * 12),
      );
      final values = <int, int>{};
      for (var i = 0; i < count; i++) {
        final o = i * 12;
        final type = entries.getUint16(o + 2, Endian.little);
        if ((type == 4 || type == 13) &&
            entries.getUint32(o + 4, Endian.little) == 1) {
          values[entries.getUint16(o, Endian.little)] = entries.getUint32(
            o + 8,
            Endian.little,
          );
        }
      }
      return values;
    }

    final root = await directory(12);
    final imageProcessing = root?[0x2020];
    if (imageProcessing == null) return null;
    final image = await directory(imageProcessing);
    final offset = image?[0x101], length = image?[0x102];
    if (image?[0x100] != 1 || offset == null || length == null) return null;
    return _Candidate(base + offset, length, null, null, null);
  }

  Future<RawPreview> _extractRaf() async {
    final h = await read(0, 92);
    if (String.fromCharCodes(h.sublist(0, 15)) != 'FUJIFILMCCD-RAW') {
      throw const RawPreviewException('Invalid RAF header.');
    }
    final d = ByteData.sublistView(h);
    final offset = d.getUint32(0x54, Endian.big);
    final size = d.getUint32(0x58, Endian.big);
    if (offset < 92) {
      throw const RawPreviewException('Invalid RAF preview offset.');
    }
    return _select([_Candidate(offset, size, null, null, null)], null, null);
  }

  Future<RawPreview> _extractCr3() async {
    final first = await read(0, 16);
    if (String.fromCharCodes(first.sublist(4, 8)) != 'ftyp' ||
        String.fromCharCodes(first.sublist(8, 12)) != 'crx ') {
      throw const RawPreviewException('Invalid CR3 brand.');
    }
    final candidates = <_Candidate>[];
    final canonUuid = <int>[
      0xea,
      0xf4,
      0x2b,
      0x5e,
      0x1c,
      0x98,
      0x4b,
      0x88,
      0xb9,
      0xfb,
      0xb7,
      0xdc,
      0x40,
      0x6e,
      0x4d,
      0x16,
    ];
    const metadataUuid = [
      0x85,
      0xc0,
      0xb6,
      0x87,
      0x82,
      0x0f,
      0x11,
      0xe0,
      0x81,
      0x11,
      0xf4,
      0xce,
      0x46,
      0x2b,
      0x6a,
      0x48,
    ];
    int? orientation;
    Future<int?> cmtOrientation(int start, int end) async {
      if (end - start < 8) return null;
      final h = await read(start, 8);
      final order = h[0] == 0x49 && h[1] == 0x49
          ? Endian.little
          : h[0] == 0x4d && h[1] == 0x4d
          ? Endian.big
          : null;
      if (order == null) return null;
      final data = ByteData.sublistView(h);
      if (data.getUint16(2, order) != 42) return null;
      final offset = data.getUint32(4, order);
      if (offset < 8 || offset > end - start - 2) return null;
      final n = ByteData.sublistView(await read(start + offset, 2))
          .getUint16(0, order);
      if (n > maxEntries || n * 12 > end - start - offset - 2) return null;
      final entries = ByteData.sublistView(
        await read(start + offset + 2, n * 12),
      );
      for (var i = 0; i < n; i++) {
        final p = i * 12;
        if (entries.getUint16(p, order) == 0x112 &&
            entries.getUint16(p + 2, order) == 3 &&
            entries.getUint32(p + 4, order) == 1) {
          final value = entries.getUint16(p + 8, order);
          if (value >= 1 && value <= 8) return value;
        }
      }
      return null;
    }

    var count = 0;
    final mediaRanges = <(int, int)>[];
    final trackCandidates = <_Candidate>[];
    Future<void> boxes(
      int start,
      int end,
      int depth,
      bool canon,
      bool metadata,
    ) async {
      if (depth > 16) {
        throw const RawPreviewException('RAW search limit exceeded.');
      }
      var p = start;
      final fields = <String, (int, int)>{};
      while (p < end) {
        if (++count > 4096) {
          throw const RawPreviewException('RAW search limit exceeded.');
        }
        if (end - p < 8) throw const RawPreviewException('Truncated CR3 box.');
        final h = await read(p, 8);
        final d = ByteData.sublistView(h);
        var size = d.getUint32(0, Endian.big);
        final type = String.fromCharCodes(h.sublist(4, 8));
        var header = 8;
        if (size == 1) {
          if (end - p < 16) {
            throw const RawPreviewException('Truncated CR3 box.');
          }
          final ext = ByteData.sublistView(await read(p + 8, 8));
          size = ext.getUint64(0, Endian.big);
          header = 16;
        } else if (size == 0) {
          size = end - p;
        }
        if (size < header || size > end - p) {
          throw const RawPreviewException('Invalid CR3 box size.');
        }
        var payload = p + header;
        var isCanon = canon;
        var isMetadata = metadata;
        if (type == 'uuid') {
          if (size < header + 16) {
            throw const RawPreviewException('Invalid CR3 UUID.');
          }
          final uuid = await read(payload, 16);
          isCanon = List.generate(
            16,
            (i) => uuid[i] == canonUuid[i],
          ).every((v) => v);
          isMetadata = List.generate(
            16,
            (i) => uuid[i] == metadataUuid[i],
          ).every((v) => v);
          payload += 16;
          if (isCanon) {
            if (p + size - payload < 8) {
              throw const RawPreviewException('Invalid CR3 UUID header.');
            }
            payload += 8;
          }
        }
        if (type == 'CMT1' && metadata && orientation == null) {
          orientation = await cmtOrientation(payload, p + size);
        }
        if (type == 'PRVW' && canon && p + size - payload >= 16) {
          final data = ByteData.sublistView(await read(payload, 16));
          final jpegSize = data.getUint32(12, Endian.big);
          if (jpegSize <= p + size - payload - 16) {
            candidates.add(
              _Candidate(payload + 16, jpegSize, null, null, null),
            );
          }
        }
        if (type == 'mdat' && depth == 0) mediaRanges.add((payload, p + size));
        if (const {'stsd', 'stsc', 'stsz', 'stco', 'co64'}.contains(type)) {
          if (fields.containsKey(type)) {
            fields[type] = (0, 0);
          } else {
            fields[type] = (payload, p + size - payload);
          }
        }
        if ((type == 'uuid' && (isCanon || isMetadata)) ||
            const {'moov', 'trak', 'mdia', 'minf', 'stbl'}.contains(type)) {
          await boxes(payload, p + size, depth + 1, isCanon, isMetadata);
        }
        p += size;
      }
      if (fields.isNotEmpty) {
        Future<Uint8List?> field(String name, int minSize, int maxSize) async {
          final f = fields[name];
          if (f == null || f.$2 < minSize || f.$2 > maxSize) return null;
          return read(f.$1, f.$2);
        }

        final stsd = await field('stsd', 110, 4096);
        final stsc = await field('stsc', 20, 20);
        final stsz = await field('stsz', 12, 16);
        final offsets = fields.containsKey('co64')
            ? await field('co64', 16, 16)
            : await field('stco', 12, 12);
        if (stsd != null &&
            stsc != null &&
            stsz != null &&
            offsets != null &&
            !(fields.containsKey('co64') && fields.containsKey('stco'))) {
          final sd = ByteData.sublistView(stsd),
              sc = ByteData.sublistView(stsc),
              sz = ByteData.sublistView(stsz),
              off = ByteData.sublistView(offsets);
          // Only the verified Canon CRAW visual description containing a JPEG
          // child and a single sample in a single chunk is accepted.
          final entrySize = sd.getUint32(8, Endian.big);
          final childSize = sd.getUint32(98, Endian.big);
          final sampleSize =
              sz.getUint32(4, Endian.big) == 0 && stsz.length == 16
              ? sz.getUint32(12, Endian.big)
              : sz.getUint32(4, Endian.big);
          if (sd.getUint32(4, Endian.big) == 1 &&
              entrySize >= 102 &&
              entrySize <= stsd.length - 8 &&
              childSize >= 8 &&
              childSize <= entrySize - 90 &&
              String.fromCharCodes(stsd.sublist(12, 16)) == 'CRAW' &&
              String.fromCharCodes(stsd.sublist(102, 106)) == 'JPEG' &&
              sc.getUint32(4, Endian.big) == 1 &&
              sc.getUint32(8, Endian.big) == 1 &&
              sc.getUint32(12, Endian.big) == 1 &&
              sc.getUint32(16, Endian.big) == 1 &&
              sz.getUint32(8, Endian.big) == 1 &&
              off.getUint32(4, Endian.big) == 1) {
            final offset = fields.containsKey('co64')
                ? off.getUint64(8, Endian.big)
                : off.getUint32(8, Endian.big);
            trackCandidates.add(
              _Candidate(offset, sampleSize, null, null, null),
            );
          }
        }
      }
    }

    await boxes(0, length, 0, false, false);
    for (final c in trackCandidates) {
      if (mediaRanges.any(
        (r) =>
            c.offset >= r.$1 && c.offset <= r.$2 && c.size <= r.$2 - c.offset,
      )) {
        candidates.add(c);
      }
    }
    return _select(candidates, orientation, null);
  }

  Future<RawPreview> _select(
    List<_Candidate> candidates,
    int? rootOrientation,
    Uint8List? rootIcc,
  ) async {
    RawPreview? best;
    var total = 0;
    final seen = <(int, int)>{};
    for (final c in candidates) {
      if (!seen.add((c.offset, c.size))) continue;
      if (seen.length > 32) {
        throw const RawPreviewException('RAW search limit exceeded.');
      }
      if (c.size < 4 ||
          c.size > maxPreviewBytes ||
          c.offset > length ||
          c.size > length - c.offset) {
        continue;
      }
      if (total + c.size > 128 * 1024 * 1024) {
        throw const RawPreviewException('RAW search limit exceeded.');
      }
      total += c.size;
      var bytes = await read(c.offset, c.size);
      if (c.tables != null) {
        final tables = c.tables!;
        if (!_validJpegTables(tables) ||
            bytes.length < 4 ||
            bytes[0] != 0xff ||
            bytes[1] != 0xd8 ||
            tables.length + bytes.length - 4 > maxPreviewBytes) {
          continue;
        }
        final combined = Uint8List(tables.length + bytes.length - 4);
        combined.setRange(0, tables.length - 2, tables);
        combined.setRange(tables.length - 2, combined.length, bytes, 2);
        bytes = combined;
      }
      final end = _jpegEnd(bytes);
      if (end == null) continue;
      if (end != bytes.length) bytes = Uint8List.sublistView(bytes, 0, end);
      final dimensions = _jpegDimensions(bytes);
      if (dimensions == null) continue;
      final orientation = c.orientation ?? rootOrientation;
      final preview = RawPreview(
        bytes: bytes,
        width: dimensions.$1,
        height: dimensions.$2,
        orientation: orientation != null && orientation >= 1 && orientation <= 8
            ? orientation
            : null,
        iccProfile: c.icc ?? rootIcc,
        hasJpegExifOrientation: _hasJpegExifOrientation(bytes),
      );
      if (best == null ||
          preview.width * preview.height > best.width * best.height) {
        // A plausible SOF and EOI do not guarantee a decodable JPEG. Keep
        // the previous candidate if the codec rejects a larger one.
        if (validate != null) {
          try {
            await validate!(preview.bytes);
          } on Exception {
            continue;
          }
        }
        best = preview;
      }
    }
    if (best == null) {
      throw const RawPreviewException(
        'No valid embedded JPEG preview found in RAW file.',
      );
    }
    return best;
  }
}

class _Candidate {
  _Candidate(this.offset, this.size, this.orientation, this.icc, this.tables);
  final int offset, size;
  final int? orientation;
  final Uint8List? icc;
  final Uint8List? tables;
}

bool _validJpegTables(Uint8List b) {
  if (b.length < 4 ||
      b[0] != 0xff ||
      b[1] != 0xd8 ||
      b[b.length - 2] != 0xff ||
      b.last != 0xd9) {
    return false;
  }
  var p = 2;
  while (p < b.length - 2) {
    if (b[p++] != 0xff) return false;
    while (p < b.length - 2 && b[p] == 0xff) {
      p++;
    }
    if (p >= b.length - 2) return false;
    final marker = b[p++];
    // DQT, DHT, DAC and DRI are the table and restart markers.
    if (marker != 0xdb && marker != 0xc4 && marker != 0xcc && marker != 0xdd) {
      return false;
    }
    if (p + 2 > b.length - 2) return false;
    final size = (b[p] << 8) | b[p + 1];
    if (size < 2 || size > b.length - 2 - p) return false;
    p += size;
  }
  return p == b.length - 2;
}

// Walk JPEG markers, including entropy-coded scans, to find the actual EOI.
// TIFF StripByteCounts may include extra bytes after the JPEG stream.
int? _jpegEnd(Uint8List b) {
  if (b.length < 4 || b[0] != 0xff || b[1] != 0xd8) return null;
  var p = 2;
  var inScan = false;
  while (p < b.length) {
    if (inScan) {
      while (p < b.length && b[p] != 0xff) {
        p++;
      }
    }
    if (p >= b.length || b[p++] != 0xff) return null;
    while (p < b.length && b[p] == 0xff) {
      p++;
    }
    if (p >= b.length) return null;
    final marker = b[p++];
    if (inScan && (marker == 0 || (marker >= 0xd0 && marker <= 0xd7))) {
      continue;
    }
    inScan = false;
    if (marker == 0xd9) return p;
    if (marker == 0x01) continue;
    if (marker == 0 ||
        marker == 0xd8 ||
        (marker >= 0xd0 && marker <= 0xd7) ||
        p + 2 > b.length) {
      return null;
    }
    final size = (b[p] << 8) | b[p + 1];
    if (size < 2 || size > b.length - p) return null;
    p += size;
    if (marker == 0xda) inScan = true;
  }
  return null;
}

(int, int)? _jpegDimensions(Uint8List b) {
  if (b.length < 4 ||
      b[0] != 0xff ||
      b[1] != 0xd8 ||
      b[b.length - 2] != 0xff ||
      b.last != 0xd9) {
    return null;
  }
  var p = 2;
  while (p + 1 < b.length) {
    if (b[p++] != 0xff) return null;
    while (p < b.length && b[p] == 0xff) {
      p++;
    }
    if (p >= b.length) return null;
    final marker = b[p++];
    if (marker == 0xd9 || marker == 0xda) return null;
    if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
    if (p + 2 > b.length) return null;
    final size = (b[p] << 8) | b[p + 1];
    if (size < 2 || p + size > b.length) return null;
    if (marker == 0xc0 || marker == 0xc1 || marker == 0xc2) {
      if (size < 8 || b[p + 2] != 8) return null;
      final height = (b[p + 3] << 8) | b[p + 4],
          width = (b[p + 5] << 8) | b[p + 6];
      return width > 0 && height > 0 ? (width, height) : null;
    }
    p += size;
  }
  return null;
}

// Inspect only the JPEG APP1 EXIF IFD0. All offsets are relative to the APP1
// TIFF header and must remain within that marker's declared payload.
bool _hasJpegExifOrientation(Uint8List b) {
  var p = 2;
  while (p + 4 <= b.length && b[p] == 0xff) {
    while (p < b.length && b[p] == 0xff) {
      p++;
    }
    if (p >= b.length) return false;
    final marker = b[p++];
    if (marker == 0xda || marker == 0xd9) return false;
    if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
    if (p + 2 > b.length) return false;
    final size = (b[p] << 8) | b[p + 1];
    final end = p + size;
    if (size < 2 || end > b.length) return false;
    final start = p + 2;
    if (marker == 0xe1 &&
        end - start >= 14 &&
        b[start] == 0x45 &&
        b[start + 1] == 0x78 &&
        b[start + 2] == 0x69 &&
        b[start + 3] == 0x66 &&
        b[start + 4] == 0 &&
        b[start + 5] == 0) {
      final tiff = start + 6;
      Endian? order;
      if (b[tiff] == 0x49 && b[tiff + 1] == 0x49) order = Endian.little;
      if (b[tiff] == 0x4d && b[tiff + 1] == 0x4d) order = Endian.big;
      if (order != null) {
        final data = ByteData.sublistView(b);
        if (data.getUint16(tiff + 2, order) == 42) {
          final offset = data.getUint32(tiff + 4, order);
          final ifd = tiff + offset;
          if (offset >= 8 && ifd + 2 <= end) {
            final count = data.getUint16(ifd, order);
            if (count <= (end - ifd - 2) ~/ 12) {
              for (var i = 0; i < count; i++) {
                final entry = ifd + 2 + i * 12;
                if (data.getUint16(entry, order) == 0x0112 &&
                    data.getUint16(entry + 2, order) == 3 &&
                    data.getUint32(entry + 4, order) == 1) {
                  final orientation = data.getUint16(entry + 8, order);
                  if (orientation >= 1 && orientation <= 8) return true;
                }
              }
            }
          }
        }
      }
    }
    p = end;
  }
  return false;
}
