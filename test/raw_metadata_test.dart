import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/image_format.dart';
import 'package:musha_viewer/raw_metadata.dart';
import 'package:musha_viewer/shooting_information.dart';

Uint8List tiff({bool exif = false}) {
  final b = Uint8List(64);
  final d = ByteData.sublistView(b);
  void h(int p, int v) => d.setUint16(p, v, Endian.little);
  void w(int p, int v) => d.setUint32(p, v, Endian.little);
  b.setRange(0, 4, [73, 73, 42, 0]);
  w(4, 8);
  h(8, 1);
  h(10, exif ? 0x8827 : 0x0110);
  h(12, exif ? 3 : 2);
  w(14, exif ? 1 : 6);
  w(18, exif ? 400 : 32);
  if (!exif) b.setRange(32, 38, ascii.encode('Canon\u0000'));
  return b;
}

Uint8List box(String name, List<int> payload) {
  final b = Uint8List(payload.length + 8);
  ByteData.sublistView(b).setUint32(0, b.length, Endian.big);
  b.setRange(4, 8, ascii.encode(name));
  b.setRange(8, b.length, payload);
  return b;
}

void main() {
  test('ARW reads primary IFD and rejects out-of-bounds value', () {
    final b = tiff();
    expect(
      shootingInformationValues(extractRawMetadata((b, ImageFormat.arw))).first,
      'Canon',
    );
    ByteData.sublistView(b).setUint32(18, 2000, Endian.little);
    expect(extractRawMetadata((b, ImageFormat.arw)), isEmpty);
  });
  test('CR3 reads CMT1 and CMT2 inside Canon UUID only', () {
    const uuid = [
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
    final ftyp = box('ftyp', [...ascii.encode('crx '), 0, 0, 0, 1]);
    final cr3 = Uint8List.fromList([
      ...ftyp,
      ...box(
        'moov',
        box('uuid', [
          ...uuid,
          ...box('CMT1', tiff()),
          ...box('CMT2', tiff(exif: true)),
        ]),
      ),
    ]);
    final values = shootingInformationValues(
      extractRawMetadata((cr3, ImageFormat.cr3)),
    );
    expect(values[0], 'Canon');
    expect(values[4], 'ISO 400');
    cr3[28] ^= 1;
    expect(extractRawMetadata((cr3, ImageFormat.cr3)), isEmpty);
  });
  test('RAF uses header model and ignores embedded JPEG text', () {
    final b = Uint8List(80);
    b.setRange(0, 15, ascii.encode('FUJIFILMCCD-RAW'));
    b.setRange(28, 34, ascii.encode('X-Test'));
    expect(
      shootingInformationValues(extractRawMetadata((b, ImageFormat.raf))).first,
      'FUJIFILM X-Test',
    );
    expect(extractRawMetadata((b.sublist(0, 30), ImageFormat.raf)), isEmpty);
  });
  test('AVIF reads bounded Exif item with offsets 0 and 6', () {
    Uint8List avif(int offset, {bool linked = true}) {
      final payload = [
        0,
        0,
        0,
        offset,
        if (offset == 6) ...[69, 120, 105, 102, 0, 0],
        ...tiff(),
      ];
      final infe = box('infe', [
        2,
        0,
        0,
        0,
        0,
        2,
        0,
        0,
        ...ascii.encode('Exif'),
        0,
      ]);
      final iinf = box('iinf', [0, 0, 0, 0, 0, 1, ...infe]);
      final pitm = box('pitm', [0, 0, 0, 0, 0, 1]);
      final cdsc = box('cdsc', [0, 2, 0, 1, 0, linked ? 1 : 3]);
      final iref = box('iref', [0, 0, 0, 0, ...cdsc]);
      final iloc = box('iloc', [
        1,
        0,
        0,
        0,
        0x44,
        0,
        0,
        1,
        0,
        2,
        0,
        1,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        payload.length,
      ]);
      return Uint8List.fromList([
        ...box('ftyp', [...ascii.encode('avif'), 0, 0, 0, 0]),
        ...box('meta', [
          0,
          0,
          0,
          0,
          ...pitm,
          ...iinf,
          ...iloc,
          ...iref,
          ...box('idat', payload),
        ]),
      ]);
    }

    for (final offset in [0, 6]) {
      expect(
        shootingInformationValues(
          extractRawMetadata((avif(offset), ImageFormat.avif)),
        ).first,
        'Canon',
      );
    }
    expect(
      extractRawMetadata((avif(0, linked: false), ImageFormat.avif)),
      isEmpty,
    );
    final truncated = avif(0);
    expect(
      extractRawMetadata((
        truncated.sublist(0, truncated.length - 1),
        ImageFormat.avif,
      )),
      isEmpty,
    );
  });
  test('rejects incompatible TIFF tag types and repeated tags', () {
    final bad = tiff();
    ByteData.sublistView(bad).setUint16(12, 3, Endian.little);
    expect(extractRawMetadata((bad, ImageFormat.arw)), isEmpty);
    final repeated = Uint8List(80);
    repeated.setRange(0, 8, [73, 73, 42, 0, 8, 0, 0, 0]);
    final d = ByteData.sublistView(repeated);
    d.setUint16(8, 2, Endian.little);
    for (final q in [10, 22]) {
      d.setUint16(q, 0x0110, Endian.little);
      d.setUint16(q + 2, 2, Endian.little);
      d.setUint32(q + 4, 6, Endian.little);
      d.setUint32(q + 8, 48, Endian.little);
    }
    repeated.setRange(48, 54, ascii.encode('Canon\u0000'));
    expect(extractRawMetadata((repeated, ImageFormat.arw)).length, 1);
  });
}
