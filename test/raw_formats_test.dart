import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/raw_preview.dart';

const jpeg = <int>[
  0xff,
  0xd8,
  0xff,
  0xc0,
  0,
  11,
  8,
  0,
  3,
  0,
  5,
  1,
  1,
  0x11,
  0,
  0xff,
  0xd9,
];

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('raw-formats'));
  tearDown(() async => dir.delete(recursive: true));
  Future<RawPreview> extract(String extension, List<int> bytes) async {
    final file = File('${dir.path}/image.$extension');
    await file.writeAsBytes(bytes);
    return extractRawPreview(file.path);
  }

  test('RAF uses header offsets and checks bounds', () async {
    final b = Uint8List(92 + jpeg.length);
    b.setRange(0, 15, 'FUJIFILMCCD-RAW'.codeUnits);
    final d = ByteData.sublistView(b);
    d.setUint32(0x54, 92, Endian.big);
    d.setUint32(0x58, jpeg.length, Endian.big);
    b.setRange(92, b.length, jpeg);
    expect((await extract('raf', b)).width, 5);
    d.setUint32(0x54, 4, Endian.big);
    await expectLater(extract('raf', b), throwsA(isA<RawPreviewException>()));
  });

  test('RW2 reads JpgFromRaw and preserves root orientation', () async {
    final b = Uint8List(80 + jpeg.length);
    final d = ByteData.sublistView(b);
    b[0] = b[1] = 0x49;
    d.setUint16(2, 85, Endian.little);
    d.setUint32(4, 8, Endian.little);
    d.setUint16(8, 2, Endian.little);
    d.setUint16(10, 0x2e, Endian.little);
    d.setUint16(12, 7, Endian.little);
    d.setUint32(14, jpeg.length, Endian.little);
    d.setUint32(18, 80, Endian.little);
    d.setUint16(22, 0x112, Endian.little);
    d.setUint16(24, 3, Endian.little);
    d.setUint32(26, 1, Endian.little);
    d.setUint16(30, 6, Endian.little);
    b.setRange(80, b.length, jpeg);
    final p = await extract('rw2', b);
    expect((p.width, p.orientation), (5, 6));
    d.setUint16(2, 42, Endian.little);
    await expectLater(extract('rw2', b), throwsA(isA<RawPreviewException>()));
    await expectLater(extract('orf', b), throwsA(isA<RawPreviewException>()));
  });

  test('CR3 accepts PRVW only in Canon UUID and bounds its JPEG', () async {
    final b = Uint8List(16 + 32 + 8 + 16 + jpeg.length);
    final d = ByteData.sublistView(b);
    d.setUint32(0, 16, Endian.big);
    b.setRange(4, 8, 'ftyp'.codeUnits);
    b.setRange(8, 12, 'crx '.codeUnits);
    d.setUint32(16, b.length - 16, Endian.big);
    b.setRange(20, 24, 'uuid'.codeUnits);
    b.setRange(24, 40, [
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
    ]);
    d.setUint32(48, b.length - 48, Endian.big);
    b.setRange(52, 56, 'PRVW'.codeUnits);
    d.setUint32(68, jpeg.length, Endian.big);
    b.setRange(72, b.length, jpeg);
    expect((await extract('cr3', b)).height, 3);
    d.setUint32(68, jpeg.length + 1, Endian.big);
    await expectLater(extract('cr3', b), throwsA(isA<RawPreviewException>()));
  });
  test('CR3 CMT1 orientation is bounded to its TIFF box', () async {
    Uint8List box(String type, List<int> payload) {
      final b = Uint8List(8 + payload.length);
      ByteData.sublistView(b).setUint32(0, b.length, Endian.big);
      b.setRange(4, 8, type.codeUnits);
      b.setRange(8, b.length, payload);
      return b;
    }

    final tiff = Uint8List(26);
    final d = ByteData.sublistView(tiff);
    tiff[0] = tiff[1] = 0x49;
    d.setUint16(2, 42, Endian.little);
    d.setUint32(4, 8, Endian.little);
    d.setUint16(8, 1, Endian.little);
    d.setUint16(10, 0x112, Endian.little);
    d.setUint16(12, 3, Endian.little);
    d.setUint32(14, 1, Endian.little);
    d.setUint16(18, 6, Endian.little);
    final metadataUuid = [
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
    final previewUuid = [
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
    final info = Uint8List(16);
    ByteData.sublistView(info).setUint32(12, jpeg.length, Endian.big);
    Uint8List make() => Uint8List.fromList([
      ...box('ftyp', [...'crx '.codeUnits, 0, 0, 0, 0]),
      ...box('moov', [
        ...box('uuid', [...metadataUuid, ...box('CMT1', tiff)]),
      ]),
      ...box('uuid', [
        ...previewUuid,
        ...Uint8List(8),
        ...box('PRVW', [...info, ...jpeg]),
      ]),
    ]);
    final result = await extract('cr3', make());
    expect(result.orientation, 6);
    expect(result.hasJpegExifOrientation, false);
    d.setUint32(4, 24, Endian.little);
    expect((await extract('cr3', make())).orientation, isNull);
  });

  test('ORF MakerNote offsets are relative to Olympus header', () async {
    final b = Uint8List(240 + jpeg.length);
    final d = ByteData.sublistView(b);
    b[0] = b[1] = 0x49;
    d.setUint16(2, 0x4f52, Endian.little);
    d.setUint32(4, 8, Endian.little);
    d.setUint16(8, 1, Endian.little);
    d.setUint16(10, 0x927c, Endian.little);
    d.setUint16(12, 7, Endian.little);
    d.setUint32(14, 120, Endian.little);
    d.setUint32(18, 64, Endian.little);
    b.setRange(64, 72, 'OLYMPUS\x00'.codeUnits);
    b[72] = b[73] = 0x49;
    d.setUint16(76, 1, Endian.little);
    d.setUint16(78, 0x2020, Endian.little);
    d.setUint16(80, 13, Endian.little);
    d.setUint32(82, 1, Endian.little);
    d.setUint32(86, 32, Endian.little);
    d.setUint16(96, 3, Endian.little);
    for (var i = 0; i < 3; i++) {
      final p = 98 + 12 * i;
      d.setUint16(p, 0x100 + i, Endian.little);
      d.setUint16(p + 2, 4, Endian.little);
      d.setUint32(p + 4, 1, Endian.little);
      d.setUint32(p + 8, [1, 176, jpeg.length][i], Endian.little);
    }
    b.setRange(240, b.length, jpeg);
    expect((await extract('orf', b)).width, 5);
    d.setUint32(86, 118, Endian.little);
    await expectLater(extract('orf', b), throwsA(isA<RawPreviewException>()));
  });

  test('CR3 validates single JPEG track and its mdat range', () async {
    Uint8List box(String type, List<int> data) {
      final b = Uint8List(8 + data.length);
      ByteData.sublistView(b).setUint32(0, b.length, Endian.big);
      b.setRange(4, 8, type.codeUnits);
      b.setRange(8, b.length, data);
      return b;
    }

    Uint8List words(List<int> values) {
      final b = Uint8List(values.length * 4);
      final d = ByteData.sublistView(b);
      for (var i = 0; i < values.length; i++) {
        d.setUint32(i * 4, values[i], Endian.big);
      }
      return b;
    }

    final desc = Uint8List(120);
    final dd = ByteData.sublistView(desc);
    dd.setUint32(4, 1, Endian.big);
    dd.setUint32(8, 112, Endian.big);
    desc.setRange(12, 16, 'CRAW'.codeUnits);
    dd.setUint32(98, 12, Endian.big);
    desc.setRange(102, 106, 'JPEG'.codeUnits);
    final ftyp = box('ftyp', [...'crx '.codeUnits, 0, 0, 0, 0]);
    Uint8List make(int offset, int sampleCount) {
      final stbl = box('stbl', [
        ...box('stsd', desc),
        ...box('stsc', words([0, 1, 1, 1, 1])),
        ...box('stsz', words([0, 0, sampleCount, jpeg.length])),
        ...box('stco', words([0, 1, offset])),
      ]);
      return Uint8List.fromList([
        ...ftyp,
        ...box('moov', [
          ...box('trak', [
            ...box('mdia', [...box('minf', stbl)]),
          ]),
        ]),
        ...box('mdat', jpeg),
      ]);
    }

    final placeholder = make(0, 1);
    final valid = make(placeholder.length - jpeg.length, 1);
    expect((await extract('cr3', valid)).width, 5);
    await expectLater(
      extract('cr3', make(4, 1)),
      throwsA(isA<RawPreviewException>()),
    );
    await expectLater(
      extract('cr3', make(placeholder.length - jpeg.length, 2)),
      throwsA(isA<RawPreviewException>()),
    );
    desc.setRange(102, 106, 'CMP1'.codeUnits);
    await expectLater(
      extract('cr3', make(placeholder.length - jpeg.length, 1)),
      throwsA(isA<RawPreviewException>()),
    );
  });
}
