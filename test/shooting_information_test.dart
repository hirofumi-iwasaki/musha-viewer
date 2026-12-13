import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/shooting_information.dart';
import 'package:musha_viewer/viewer_controller.dart';

MetadataEntry tag(String ifd, int id, List<Object> values) =>
    MetadataEntry('EXIF', '$ifd test', '', tag: id, rawValues: values);
List<Object> ascii(String text) => [...text.codeUnits, 0];

void main() {
  test('extracts primary IFD values and validates missing data', () {
    final values = shootingInformationValues([
      tag('Image', 0x10f, ascii('Nikon')),
      tag('Image', 0x110, ascii('Nikon Z8')),
      tag('EXIF', 0xa434, ascii('50mm')),
      tag('EXIF', 0x829d, [
        [28, 10],
      ]),
      tag('EXIF', 0x829a, [
        [1, 250],
      ]),
      tag('EXIF', 0x8827, [65535]),
      tag('EXIF', 0x8833, [400]),
      tag('EXIF', 0x920a, [
        [50, 1],
      ]),
      tag('EXIF', 0x9003, ascii('2026:10:03 16:25:42')),
      tag('EXIF', 0x9011, ascii('+09:00')),
      tag('Thumbnail', 0x10f, ascii('Wrong')),
    ]);
    expect(values, [
      'Nikon Z8',
      '50mm',
      'f/2.8',
      '1/250',
      'ISO 400',
      '50 mm',
      '2026-10-03 16:25:42 +09:00',
    ]);
    expect(
      shootingInformationValues([
        tag('EXIF', 0x829a, [
          [8, 10],
        ]),
      ])[3],
      '0.8',
    );
    expect(
      shootingInformationValues([
        tag('EXIF', 0x829d, [
          [1, 0],
        ]),
        tag('EXIF', 0x9003, ascii('2026:02:30 10:00:00')),
      ]).every((v) => v == null),
      isTrue,
    );
  });

  test('reads the real EXIF fixture through the viewer service', () async {
    final bytes = await File('test/fixtures/exif.jpg').readAsBytes();
    final entries = await ViewerService().exif(bytes);
    expect(shootingInformationValues(entries).first, 'musha test camera');
  });

  test('handles manufacturer names, small exposures, and offset limits', () {
    final values = shootingInformationValues([
      tag('Image', 0x10f, ascii('NIKON CORPORATION')),
      tag('Image', 0x110, ascii('NIKON Z 8')),
      tag('EXIF', 0x829a, [
        [2, 1000001],
      ]),
      tag('EXIF', 0x9003, ascii('2026:10:03 16:25:42')),
      tag('EXIF', 0x9011, ascii('+14:30')),
    ]);
    expect(values[0], 'NIKON Z 8');
    expect(double.parse(values[3]!), greaterThan(0));
    expect(values[6], '2026-10-03 16:25:42');
  });

  testWidgets('long values fit a narrow inspector', (tester) async {
    tester.view.physicalSize = const Size(240, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ShootingInformation(
              entries: [
                tag(
                  'EXIF',
                  0xa434,
                  ascii(
                    'A very long lens name with many descriptive words and numbers 123456789',
                  ),
                ),
                tag('EXIF', 0x9003, ascii('2026:10:03 16:25:42')),
                tag('EXIF', 0x9011, ascii('+09:00')),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('localizes and retains expansion across entry changes', (
    tester,
  ) async {
    final entries = [tag('Image', 0x110, ascii('Camera'))];
    Widget app(List<MetadataEntry> data) => MaterialApp(
      locale: const Locale('ja'),
      supportedLocales: const [Locale('en'), Locale('ja')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: ShootingInformation(entries: data)),
    );
    await tester.pumpWidget(app(entries));
    expect(find.text('撮影情報'), findsOneWidget);
    expect(find.text('カメラ'), findsOneWidget);
    await tester.tap(find.text('撮影情報'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app([tag('Image', 0x110, ascii('Next'))]));
    expect(find.text('カメラ'), findsNothing);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ShootingInformation(entries: [])),
      ),
    );
    expect(find.text('Shooting information'), findsNothing);
  });
}
