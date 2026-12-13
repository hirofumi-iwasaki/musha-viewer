import 'dart:convert';
import 'dart:typed_data';

import 'image_format.dart';
import 'viewer_controller.dart';

/// Extracts selected tags from the original RAW or AVIF container, never its JPEG.
/// Missing, unsupported, and malformed values are omitted.
List<MetadataEntry> extractRawMetadata((Uint8List, ImageFormat) input) {
  final (bytes, format) = input;
  final result = <MetadataEntry>[];
  if (format == ImageFormat.avif) {
    _avif(bytes, result);
    return result;
  }
  if (format == ImageFormat.raf) {
    if (bytes.length < 48 ||
        ascii.decode(bytes.sublist(0, 15), allowInvalid: true) !=
            'FUJIFILMCCD-RAW') {
      return result;
    }
    final model = bytes.sublist(28, 48).takeWhile((b) => b != 0).toList();
    if (model.isNotEmpty && model.every((b) => b >= 32 && b < 127)) {
      result.add(_textEntry('Image', 0x010f, 'Make', ascii.encode('FUJIFILM')));
      result.add(_textEntry('Image', 0x0110, 'Model', model));
    }
    return result;
  }
  if (format == ImageFormat.cr3) {
    _cr3(bytes, result);
    return result;
  }
  if (![
    ImageFormat.cr2,
    ImageFormat.arw,
    ImageFormat.rw2,
    ImageFormat.orf,
  ].contains(format)) {
    return result;
  }
  if (bytes.length < 16) return result;
  final magic = bytes.sublist(0, 4);
  final valid = switch (format) {
    ImageFormat.cr2 =>
      magic[0] == 0x49 &&
          magic[1] == 0x49 &&
          magic[2] == 42 &&
          magic[3] == 0 &&
          bytes[8] == 0x43 &&
          bytes[9] == 0x52 &&
          bytes[10] == 2,
    ImageFormat.arw =>
      (magic[0] == 0x49 &&
              magic[1] == 0x49 &&
              magic[2] == 42 &&
              magic[3] == 0) ||
          (magic[0] == 0x4d &&
              magic[1] == 0x4d &&
              magic[2] == 0 &&
              magic[3] == 42),
    ImageFormat.rw2 =>
      magic[0] == 0x49 && magic[1] == 0x49 && magic[2] == 0x55 && magic[3] == 0,
    ImageFormat.orf =>
      (magic[0] == 0x49 &&
              magic[1] == 0x49 &&
              ((magic[2] == 0x52 && magic[3] == 0x4f) ||
                  (magic[2] == 0x53 && magic[3] == 0x52))) ||
          (magic[0] == 0x4d &&
              magic[1] == 0x4d &&
              magic[2] == 0x4f &&
              magic[3] == 0x52),
    _ => false,
  };
  if (valid) _Tiff(bytes, 0, bytes.length, result).read();
  return result;
}

MetadataEntry _textEntry(String ifd, int tag, String name, List<int> raw) =>
    MetadataEntry(
      'EXIF',
      '$ifd $name',
      ascii.decode(raw, allowInvalid: true).trim(),
      tag: tag,
      rawValues: raw,
    );

const _imageTags = <int, String>{
  0x010f: 'Make',
  0x0110: 'Model',
  0x0112: 'Orientation',
  0x0132: 'DateTime',
};
const _exifTags = <int, String>{
  0x829a: 'ExposureTime',
  0x829d: 'FNumber',
  0x8827: 'ISOSpeedRatings',
  0x8833: 'PhotographicSensitivity',
  0x9003: 'DateTimeOriginal',
  0x9011: 'OffsetTimeOriginal',
  0x920a: 'FocalLength',
  0xa433: 'LensMake',
  0xa434: 'LensModel',
};

class _Tiff {
  _Tiff(this.bytes, this.base, this.end, this.out);
  final Uint8List bytes;
  final int base, end;
  final List<MetadataEntry> out;
  late Endian order;
  bool fits(int p, int n) => p >= base && n >= 0 && p <= end && n <= end - p;
  int u16(int p) => ByteData.sublistView(bytes, p, p + 2).getUint16(0, order);
  int u32(int p) => ByteData.sublistView(bytes, p, p + 4).getUint32(0, order);
  void read({bool exifOnly = false}) {
    if (!fits(base, 8)) return;
    if (bytes[base] == 0x49 && bytes[base + 1] == 0x49) {
      order = Endian.little;
    } else if (bytes[base] == 0x4d && bytes[base + 1] == 0x4d) {
      order = Endian.big;
    } else {
      return;
    }
    // CMT TIFF must use classic TIFF; RAW variants are validated by caller.
    if (base != 0 && u16(base + 2) != 42) return;
    _ifd(
      base + u32(base + 4),
      exifOnly ? 'EXIF' : 'Image',
      followExif: !exifOnly,
    );
  }

  void _ifd(int p, String group, {bool followExif = false}) {
    if (!fits(p, 2)) return;
    final n = u16(p);
    if (n > 512 || !fits(p + 2, n * 12 + 4)) return;
    int? exif;
    for (var i = 0; i < n; i++) {
      final q = p + 2 + i * 12,
          tag = u16(q),
          type = u16(q + 2),
          count = u32(q + 4);
      if (followExif && tag == 0x8769 && type == 4 && count == 1) {
        exif = base + u32(q + 8);
        continue;
      }
      final name = (group == 'Image' ? _imageTags : _exifTags)[tag];
      if (name == null || count == 0 || count > 4096) continue;
      if (out.any(
        (e) => e.group == 'EXIF' && e.key.startsWith('$group ') && e.tag == tag,
      )) {
        continue;
      }
      final validType = switch (tag) {
        0x010f ||
        0x0110 ||
        0x0132 ||
        0x9003 ||
        0x9011 ||
        0xa433 ||
        0xa434 => type == 2,
        0x0112 => type == 3 && count == 1,
        0x8827 => type == 3 && count == 1,
        0x8833 => type == 4 && count == 1,
        0x829a || 0x829d || 0x920a => type == 5 && count == 1,
        _ => false,
      };
      if (!validType) continue;
      final size = switch (type) {
        1 || 2 || 7 => 1,
        3 => 2,
        4 => 4,
        5 => 8,
        _ => 0,
      };
      if (size == 0 || count * size > 16384) continue;
      final len = count * size, pos = len <= 4 ? q + 8 : base + u32(q + 8);
      if (!fits(pos, len)) continue;
      final raw = <Object>[];
      if (type == 2 || type == 1 || type == 7) {
        raw.addAll(bytes.sublist(pos, pos + len));
      } else if (type == 3) {
        for (var j = 0; j < count; j++) {
          raw.add(u16(pos + j * 2));
        }
      } else if (type == 4) {
        for (var j = 0; j < count; j++) {
          raw.add(u32(pos + j * 4));
        }
      } else if (type == 5) {
        for (var j = 0; j < count; j++) {
          raw.add([u32(pos + j * 8), u32(pos + j * 8 + 4)]);
        }
      }
      final value = type == 2
          ? ascii
                .decode(
                  bytes
                      .sublist(pos, pos + len)
                      .takeWhile((b) => b != 0)
                      .toList(),
                  allowInvalid: true,
                )
                .trim()
          : raw.join(', ');
      if (value.isNotEmpty) {
        out.add(
          MetadataEntry(
            'EXIF',
            '$group $name',
            value,
            tag: tag,
            rawValues: raw,
          ),
        );
      }
    }
    if (exif != null && exif != p) _ifd(exif, 'EXIF');
  }
}

void _cr3(Uint8List b, List<MetadataEntry> out) {
  if (b.length < 16) return;
  final data = ByteData.sublistView(b);
  int u32(int p) => data.getUint32(p, Endian.big);
  String kind(int p) => ascii.decode(b.sublist(p, p + 4), allowInvalid: true);
  if (kind(4) != 'ftyp' ||
      u32(0) < 16 ||
      u32(0) > b.length ||
      kind(8) != 'crx ') {
    return;
  }
  const canon = [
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
  var boxes = 0;
  void walk(int start, int end, int level) {
    if (level > 2) return;
    for (var p = start; p + 8 <= end && boxes++ < 4096;) {
      var size = u32(p), header = 8;
      if (size == 1) {
        if (p + 16 > end) return;
        final high = u32(p + 8), low = u32(p + 12);
        if (high != 0) return;
        size = low;
        header = 16;
      } else if (size == 0) {
        size = end - p;
      }
      if (size < header || size > end - p) return;
      final type = kind(p + 4), payload = p + header, limit = p + size;
      if (level == 0 && type == 'moov') {
        walk(payload, limit, 1);
      }
      if (level == 1 &&
          type == 'uuid' &&
          limit - payload >= 16 &&
          List.generate(
            16,
            (i) => b[payload + i],
          ).asMap().entries.every((e) => e.value == canon[e.key])) {
        walk(payload + 16, limit, 2);
      }
      if (level == 2 && (type == 'CMT1' || type == 'CMT2')) {
        _Tiff(b, payload, limit, out).read(exifOnly: type == 'CMT2');
      }
      p = limit;
    }
  }

  walk(0, b.length, 0);
}

// The AVIF item table is parsed independently of image and thumbnail payloads.
// Only a single, local Exif extent is accepted; external references are ignored.
void _avif(Uint8List b, List<MetadataEntry> out) {
  try {
    final r = _Bmff(b);
    final top = r.boxes(0, b.length);
    final ftyp = top.where((x) => x.type == 'ftyp').toList();
    final meta = top.where((x) => x.type == 'meta').toList();
    if (ftyp.length != 1 ||
        meta.length != 1 ||
        ftyp.first.end - ftyp.first.data < 8) {
      return;
    }
    if (!ImageFormat.avif.matchesHeader(b) ||
        meta.first.data + 4 > meta.first.end) {
      return;
    }
    final children = r.boxes(meta.first.data + 4, meta.first.end);
    final iinfs = children.where((x) => x.type == 'iinf').toList();
    final ilocs = children.where((x) => x.type == 'iloc').toList();
    final pitms = children.where((x) => x.type == 'pitm').toList();
    if (iinfs.length != 1 || ilocs.length != 1 || pitms.length != 1) return;
    final pitm = pitms.first;
    var p = pitm.data;
    r.require(p, 4, pitm.end);
    final pv = b[p];
    p += 4;
    final primary = r.integer(p, pv == 0 ? 2 : 4, pitm.end);
    if (pv > 1) return;
    final iinf = iinfs.first;
    p = iinf.data;
    r.require(p, 4, iinf.end);
    final iv = b[p];
    p += 4;
    if (iv > 1) return;
    final count = r.integer(p, iv == 0 ? 2 : 4, iinf.end);
    p += iv == 0 ? 2 : 4;
    if (count > 1024) return;
    final entries = r.boxes(p, iinf.end);
    if (entries.length != count) return;
    final ids = <int>{};
    for (final entry in entries) {
      if (entry.type != 'infe') continue;
      var q = entry.data;
      r.require(q, 4, entry.end);
      final version = b[q];
      q += 4;
      if (version != 2 && version != 3) continue;
      final width = version == 2 ? 2 : 4;
      final id = r.integer(q, width, entry.end);
      q += width;
      r.require(q, 6, entry.end);
      q += 2;
      if (r.str(q, 4) == 'Exif' && !ids.add(id)) return;
    }
    if (ids.length != 1) return;
    final id = ids.single;
    final refs = children.where((x) => x.type == 'iref').toList();
    if (refs.length > 1) return;
    var matched = false, hasExifRef = false;
    if (refs.isNotEmpty) {
      final ref = refs.single;
      r.require(ref.data, 4, ref.end);
      final v = b[ref.data];
      if (v > 1) return;
      for (final box in r.boxes(ref.data + 4, ref.end)) {
        if (box.type != 'cdsc') continue;
        var q = box.data;
        final w = v == 0 ? 2 : 4;
        final from = r.integer(q, w, box.end);
        q += w;
        final n = r.integer(q, 2, box.end);
        q += 2;
        if (n > 1024) return;
        for (var i = 0; i < n; i++) {
          final to = r.integer(q, w, box.end);
          q += w;
          if (from == id) {
            hasExifRef = true;
            if (to == primary) matched = true;
          }
        }
      }
      if (hasExifRef && !matched) return;
    }
    final loc = ilocs.first;
    p = loc.data;
    r.require(p, 6, loc.end);
    final version = b[p];
    if (version > 2) return;
    p += 4;
    final offsetSize = b[p] >> 4, lengthSize = b[p] & 15;
    final baseSize = b[p + 1] >> 4,
        indexSize = version == 0 ? 0 : b[p + 1] & 15;
    p += 2;
    if ([offsetSize, lengthSize, baseSize, indexSize].any((x) => x > 4)) return;
    final n = r.integer(p, version < 2 ? 2 : 4, loc.end);
    p += version < 2 ? 2 : 4;
    if (n > 1024) return;
    int? start, length;
    for (var i = 0; i < n; i++) {
      final w = version < 2 ? 2 : 4;
      final item = r.integer(p, w, loc.end);
      p += w;
      var method = 0;
      if (version > 0) {
        method = r.integer(p, 2, loc.end) & 15;
        p += 2;
      }
      final ref = r.integer(p, 2, loc.end);
      p += 2;
      final base = r.integer(p, baseSize, loc.end);
      p += baseSize;
      final extents = r.integer(p, 2, loc.end);
      p += 2;
      if (extents > 1024) return;
      for (var j = 0; j < extents; j++) {
        if (indexSize > 0) {
          r.integer(p, indexSize, loc.end);
          p += indexSize;
        }
        final off = r.integer(p, offsetSize, loc.end);
        p += offsetSize;
        final len = r.integer(p, lengthSize, loc.end);
        p += lengthSize;
        if (item == id &&
            extents == 1 &&
            ref == 0 &&
            (method == 0 || method == 1)) {
          if (start != null || len < 12 || len > 16 * 1024 * 1024) return;
          var origin = 0, limit = b.length;
          if (method == 1) {
            final idats = children.where((x) => x.type == 'idat').toList();
            if (idats.length != 1) return;
            origin = idats.single.data;
            limit = idats.single.end;
          }
          start = origin + base + off;
          length = len;
          if (start < origin || start > limit || len > limit - start) return;
        }
      }
    }
    if (start == null || length == null) return;
    final offset = r.integer(start, 4, start + length);
    // ISO BMFF offset is relative to the byte immediately following the field.
    if (offset != 0 && offset != 6) return;
    if (offset == 6 && r.str(start + 4, 6) != 'Exif\u0000\u0000') return;
    final tiff = start + 4 + offset;
    if (tiff + 8 > start + length) return;
    _Tiff(b, tiff, start + length, out).read();
  } on FormatException {
    return;
  } on RangeError {
    return;
  }
}

class _Box {
  _Box(this.type, this.data, this.end);
  final String type;
  final int data, end;
}

class _Bmff {
  _Bmff(this.b);
  final Uint8List b;
  int seen = 0;
  void require(int p, int n, int end) {
    if (p < 0 || n < 0 || end > b.length || p > end || n > end - p) {
      throw const FormatException('Truncated BMFF');
    }
  }

  int integer(int p, int size, int end) {
    require(p, size, end);
    var value = 0;
    for (var i = 0; i < size; i++) {
      value = (value << 8) | b[p + i];
    }
    return value;
  }

  String str(int p, int n) {
    require(p, n, b.length);
    return ascii.decode(b.sublist(p, p + n), allowInvalid: true);
  }

  List<_Box> boxes(int start, int end) {
    final result = <_Box>[];
    var p = start;
    while (p < end) {
      if (++seen > 4096) throw const FormatException('Too many boxes');
      require(p, 8, end);
      var size = integer(p, 4, end), header = 8;
      if (size == 1) {
        require(p, 16, end);
        if (integer(p + 8, 4, end) != 0) {
          throw const FormatException('Box too large');
        }
        size = integer(p + 12, 4, end);
        header = 16;
      } else if (size == 0) {
        size = end - p;
      }
      if (size < header || size > end - p) {
        throw const FormatException('Invalid box');
      }
      result.add(_Box(str(p + 4, 4), p + header, p + size));
      p += size;
    }
    return result;
  }
}
