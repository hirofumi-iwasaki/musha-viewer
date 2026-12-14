import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/app_information.dart';

Future<void> waitUntilVisible(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 200 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  expect(finder, findsOneWidget);
}

void main() {
  test('application version matches the build', () {
    expect(
      File('pubspec.yaml').readAsLinesSync(),
      contains('version: $appVersion'),
    );
  });
  test('build channel labels are explicit', () {
    expect(distributionChannelLabel('', false), 'Local / development');
    expect(distributionChannelLabel('github', false), 'GitHub');
    expect(distributionChannelLabel('play', true), 'Google Play');
    expect(distributionChannelLabel('other', false), 'Unknown');
  });
  testWidgets('bundled Rust inventory contains referenced files', (
    tester,
  ) async {
    final data = await rootBundle.load('assets/rust-licenses.json.gz');
    final payload = jsonDecode(
      utf8.decode(
        gzip.decode(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        ),
      ),
    ) as Map<String, dynamic>;
    final entries = payload['entries'] as Map<String, dynamic>;
    final texts = payload['texts'] as Map<String, dynamic>;
    expect(entries.length, greaterThan(400));
    expect(
      entries.keys.any((path) => path.startsWith('c2pa-0.91.10/')),
      isTrue,
    );
    expect(
      entries.values.every(
        (key) => texts[key] is String && (texts[key] as String).isNotEmpty,
      ),
      isTrue,
    );
  });
  for (final locale in [const Locale('en'), const Locale('ja')]) {
    testWidgets('information is available in ${locale.languageCode}', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('en'), Locale('ja')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppInformation(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Musha Viewer $appVersion'), findsOneWidget);
      expect(find.textContaining('ocsp.leica.systems'), findsOneWidget);
      expect(
        find.textContaining(
          locale.languageCode == 'ja' ? 'ローカル / 開発用' : 'Local / development',
        ),
        findsOneWidget,
      );
      final rust = locale.languageCode == 'ja'
          ? 'Rust 依存のライセンス'
          : 'Rust dependency licenses';
      await tester.scrollUntilVisible(find.text(rust), 300);
      await tester.tap(find.text(rust));
      await tester.pump();
      await waitUntilVisible(tester, find.text('INDEX.md'));
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      final notices = locale.languageCode == 'ja'
          ? '第三者の通知'
          : 'Third-party notices';
      await tester.scrollUntilVisible(find.text(notices), 300);
      await tester.runAsync(
        () => rootBundle.loadString('THIRD_PARTY_NOTICES.md'),
      );
      await tester.tap(find.text(notices));
      await tester.pump();
      await waitUntilVisible(
        tester,
        find.textContaining('C2PA official trust lists'),
      );
    });
  }
}
