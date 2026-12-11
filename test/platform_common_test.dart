import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/c2pa.dart';
import 'package:musha_viewer/directory_navigation.dart';
import 'package:musha_viewer/folder_access.dart';
import 'package:musha_viewer/raw_preview.dart';
import 'package:musha_viewer/source_access.dart';
import 'package:musha_viewer/windows_file_status.dart';

class _MemoryAccess extends SourceAccess {
  _MemoryAccess(this.files);
  final Map<String, (String, Uint8List)> files;

  @override
  bool handles(String id) => id.startsWith('mem://');
  @override
  String displayName(String id) => files[id]!.$1;
  @override
  String? parentOf(String id) => 'mem://folder';
  @override
  Future<SourceStat> stat(String id) async => SourceStat(
    isFile: true,
    size: files[id]!.$2.length,
    modified: DateTime(2026),
  );
  @override
  Stream<List<int>> openRead(String id) => Stream.value(files[id]!.$2);
  @override
  Future<RangeReader> openRange(String id) async => _BytesReader(files[id]!.$2);
  @override
  Future<List<SourceEntry>> siblings(String id) async => [
    for (final e in files.entries) SourceEntry(e.key, e.value.$1),
  ];
}

class _BytesReader implements RangeReader {
  _BytesReader(this.bytes);
  final Uint8List bytes;
  @override
  int get length => bytes.length;
  @override
  Future<Uint8List> read(int offset, int count) async =>
      Uint8List.sublistView(bytes, offset, offset + count);
  @override
  Future<void> close() async {}
}

void main() {
  group('folderCovers on Windows', () {
    bool covers(String a, String b) => folderCovers(a, b, windows: true);
    test('ignores case and separator style', () {
      expect(covers(r'C:\Photos', r'c:\photos\2026'), isTrue);
      expect(covers(r'C:\Photos', 'C:/Photos/2026'), isTrue);
      expect(covers(r'C:\Photos', r'C:\Photos2026'), isFalse);
    });
    test('accepts drive roots and long-path prefixes', () {
      expect(covers(r'D:\', r'D:\a\b'), isTrue);
      expect(covers(r'\\?\C:\Photos', r'C:\Photos\x'), isTrue);
      expect(covers(r'\\server\share', r'\\?\UNC\server\share\x'), isTrue);
      expect(covers(r'\\server\share', r'\\server\other'), isFalse);
    });
    test('platform URIs must match exactly', () {
      expect(folderCovers('content://a/tree/1', 'content://a/tree/1'), isTrue);
      expect(folderCovers('content://a/tree/1', 'content://a/tree/2'), isFalse);
    });
  });

  test('native verifier location for each platform', () {
    expect(
      defaultC2paLibraryPath(
        operatingSystem: 'macos',
        executable: '/A/Musha Viewer.app/Contents/MacOS/Musha Viewer',
      ),
      '/A/Musha Viewer.app/Contents/Frameworks/libmusha_c2pa.dylib',
    );
    expect(
      defaultC2paLibraryPath(
        operatingSystem: 'windows',
        executable: r'C:\Program Files\musha\musha_viewer.exe',
      ),
      r'C:\Program Files\musha\musha_c2pa.dll',
    );
    expect(
      defaultC2paLibraryPath(
        operatingSystem: 'linux',
        executable: '/opt/musha/musha_viewer',
      ),
      '/opt/musha/lib/libmusha_c2pa.so',
    );
    expect(
      defaultC2paLibraryPath(operatingSystem: 'android', executable: '/x'),
      'libmusha_c2pa.so',
    );
    expect(
      defaultC2paLibraryPath(operatingSystem: 'ios', executable: '/x'),
      isNull,
    );
  });

  test('navigation orders platform ids by display name', () {
    final nav = DirectoryNavigation(
      ['mem://3', 'mem://1', 'mem://2', 'mem://4'],
      current: 'mem://2',
      names: {
        'mem://1': 'IMG_10.jpg',
        'mem://2': 'IMG_2.jpg',
        'mem://3': 'notes.txt',
        'mem://4': 'IMG_1.DNG',
      },
    );
    expect(nav.paths, ['mem://4', 'mem://2', 'mem://1']);
    expect(nav.previous, 'mem://4');
    expect(nav.next, 'mem://1');
  });

  test('registered platform access serves its ids, files fall back', () async {
    final access = _MemoryAccess({
      'mem://a': ('a.jpg', Uint8List.fromList([1, 2, 3])),
      'mem://b': ('b.png', Uint8List(0)),
    });
    SourceAccess.register(access);
    expect(SourceAccess.forId('mem://a'), same(access));
    expect(SourceAccess.forId('/tmp/x.jpg'), same(LocalSourceAccess.instance));
    expect(SourceAccess.forId(r'C:\x.jpg'), same(LocalSourceAccess.instance));
    expect((await SourceAccess.forId('mem://a').stat('mem://a')).size, 3);
    await expectLater(
      extractRawPreview('mem://a'),
      throwsA(isA<RawPreviewException>()),
    );
  });

  test('local access lists supported siblings with names', () async {
    final dir = await Directory.systemTemp.createTemp('musha-siblings');
    try {
      for (final name in ['b.jpg', 'a.NEF', 'c.txt']) {
        await File('${dir.path}${Platform.pathSeparator}$name')
            .writeAsBytes([0]);
      }
      final current = '${dir.path}${Platform.pathSeparator}b.jpg';
      final entries = await LocalSourceAccess.instance.siblings(current);
      expect(entries.map((e) => e.name).toSet(), {'a.NEF', 'b.jpg'});
      expect(
        LocalSourceAccess.instance.parentOf(current),
        Directory(dir.path).absolute.path,
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('Windows cloud placeholders are detected from attributes', () {
    expect(isCloudPlaceholderAttributes(0x20), isFalse); // archive
    expect(isCloudPlaceholderAttributes(0x400020), isTrue);
    expect(isCloudPlaceholderAttributes(0x40000), isTrue);
    expect(isCloudPlaceholderAttributes(0x1000), isTrue);
    expect(isCloudPlaceholderAttributes(0xFFFFFFFF), isFalse);
  });

  test('samePath ignores separators and case only on Windows', () {
    expect(
      samePath(r'C:\Photos\a.jpg', 'c:/photos/A.JPG', windows: true),
      isTrue,
    );
    expect(
      samePath(r'C:\Photos\a.jpg', r'C:\Photos\b.jpg', windows: true),
      isFalse,
    );
    expect(samePath('/photos/a.jpg', '/Photos/a.jpg', windows: false), isFalse);
    expect(samePath('/photos/a.jpg', '/photos/a.jpg', windows: false), isTrue);
  });
}
