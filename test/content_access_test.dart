import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/content_access.dart';
import 'package:musha_viewer/raw_preview.dart';
import 'package:musha_viewer/source_access.dart';
import 'package:musha_viewer/viewer_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('musha_viewer/content-test');
  final data = Uint8List.fromList(List.generate(10, (i) => i));
  final reads = <(int, int)>[];

  setUp(() {
    reads.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = call.arguments as Map;
          switch (call.method) {
            case 'stat':
              return {
                'name': 'IMG_0001.DNG',
                'size': data.length,
                'modified': 1000,
                'isFile': true,
              };
            case 'read':
              final offset = args['offset'] as int,
                  count = args['count'] as int;
              reads.add((offset, count));
              final end = (offset + count).clamp(0, data.length);
              return Uint8List.sublistView(data, offset.clamp(0, end), end);
            case 'siblings':
              return [
                {'id': 'content://p/tree/t/document/b', 'name': 'b.jpg'},
                {'id': args['uri'], 'name': 'a.jpg'},
              ];
          }
          return null;
        });
  });

  test('stat caches the display name and reports size and time', () async {
    final access = ContentSourceAccess(channel: channel);
    const id = 'content://p/document/image%3A42';
    expect(access.displayName(id), '42');
    final stat = await access.stat(id);
    expect(stat.size, 10);
    expect(stat.modified, DateTime.fromMillisecondsSinceEpoch(1000));
    expect(access.displayName(id), 'IMG_0001.DNG');
  });

  test('unknown SAF locality is not eligible for prefetch', () async {
    final access = ContentSourceAccess(channel: channel);
    expect(await access.isAvailableOffline('content://p/document/x'), isFalse);
    expect(reads, isEmpty);
  });

  test('document names with literal percent signs are decoded once', () {
    final access = ContentSourceAccess(channel: channel);
    expect(access.displayName('content://p/document/100%25.jpg'), '100%.jpg');
  });

  test(
    'unknown length and non-seekable providers fail without retries',
    () async {
      const uri = 'content://provider/document/opaque';
      final access = ContentSourceAccess(channel: channel);
      SourceAccess.register(access);
      var attempts = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'stat') return {'name': 'raw.nef', 'size': -1};
            attempts++;
            throw PlatformException(code: 'content_error');
          });
      await expectLater(
        extractRawPreview(uri),
        throwsA(isA<RawPreviewException>()),
      );
      expect(attempts, 0);
      await expectLater(
        access.openRead(uri).drain<void>(),
        throwsA(isA<PlatformException>()),
      );
      expect(attempts, 1);
    },
  );

  test('only a denied grant can trigger a new folder request', () async {
    final access = ContentSourceAccess(channel: channel);
    SourceAccess.register(access);
    var code = 'folder_denied';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'siblings') throw PlatformException(code: code);
          if (call.method == 'stat') return {'name': 'photo.jpg', 'size': 0};
          throw PlatformException(code: 'content_error');
        });
    final controller = ViewerController(ViewerService());
    addTearDown(controller.dispose);
    await controller.open('content://p/document/photo.jpg');
    await controller.waitForDirectoryDiscovery();
    expect(controller.directoryNeedsPermission, isTrue);
    code = 'content_error';
    await controller.retryDirectory();
    expect(controller.directoryNeedsPermission, isFalse);
    expect(controller.currentPath, 'content://p/document/photo.jpg');
  });

  test('path-like document IDs give a file name before stat', () {
    final access = ContentSourceAccess(channel: channel);
    expect(
      access.displayName(
        'content://com.android.externalstorage.documents/document/primary%3ADCIM%2FIMG_7.jpg',
      ),
      'IMG_7.jpg',
    );
  });

  test('reads whole documents and ranges through the channel', () async {
    final access = ContentSourceAccess(channel: channel);
    const id = 'content://p/document/x';
    final whole = await access.openRead(id).expand((c) => c).toList();
    expect(whole, data);
    final reader = await access.openRange(id);
    expect(reader.length, 10);
    expect(await reader.read(3, 4), [3, 4, 5, 6]);
    expect(reads.last, (3, 4));
  });

  test('siblings, names and RAW parsing go through the platform', () async {
    final access = ContentSourceAccess(channel: channel);
    final siblings = await access.siblings('content://p/document/a');
    expect(siblings.map((e) => e.name), ['b.jpg', 'a.jpg']);
    expect(access.displayName('content://p/tree/t/document/b'), 'b.jpg');
    expect(access.parentOf('content://p/document/a'), 'content://p/document/a');
    SourceAccess.register(access);
    // Bytes 0..9 are not a TIFF header, which proves the RAW parser read
    // the document through the channel rather than dart:io.
    await expectLater(
      extractRawPreview('content://p/document/a'),
      throwsA(isA<RawPreviewException>()),
    );
    expect(reads, isNotEmpty);
  });
}
