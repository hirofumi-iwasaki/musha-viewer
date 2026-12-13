import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musha_viewer/trust_ui.dart';

void main() {
  testWidgets('mobile Japanese results warn and retain expandable details', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ja'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('en'), Locale('ja')],
        home: Scaffold(
          body: SingleChildScrollView(
            child: TrustResults(
              result: {
                'signature': 'valid',
                'integrity': 'invalid',
                'trust': 'untrusted',
                'trust_reason': 'no_chain',
                'timestamp_trust': 'absent',
                'timestamp_trust_reason': 'no_timestamp',
                'trust_list': {
                  'manifest': {'sequence': 8, 'status': 'current'},
                },
              },
            ),
          ),
        ),
      ),
    );
    expect(find.text('原本が一致しません'), findsOneWidget);
    expect(find.text('原本の整合性: 不一致'), findsOneWidget);
    expect(find.text('署名者の証明書: 公式リストへの経路なし'), findsOneWidget);
    expect(find.text('タイムスタンプ局: なし'), findsOneWidget);
    await tester.tap(find.text('検証の詳細'));
    await tester.pumpAndSettle();
    expect(find.text('sequence: 8'), findsOneWidget);
  });

  testWidgets('official chains do not hide tampering or revocation', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TrustResults(
              online: true,
              result: {
                'status': 'present',
                'signature': 'valid',
                'integrity': 'invalid',
                'online_ocsp_status': 'revoked',
                'trust': 'trusted',
                'trust_reason': 'official_list',
                'timestamp_trust': 'trusted',
                'timestamp_trust_reason': 'official_list',
                'trust_list': {
                  'manifest': {'status': 'current'},
                  'tsa': {'status': 'current'},
                },
              },
            ),
          ),
        ),
      ),
    );
    final chains = find.textContaining(
      'Chain verified against the official list',
    );
    expect(chains, findsNWidgets(2));
    expect(find.text('Original integrity mismatch'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Certificate revoked')).dy,
      lessThan(tester.getTopLeft(chains.first).dy),
    );
  });

  testWidgets('missing trust values are unknown', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: TrustResults(result: {})),
      ),
    );
    expect(
      find.text('Signer certificate: Unable to determine'),
      findsOneWidget,
    );
    expect(
      find.text('Timestamp authority: Unable to determine'),
      findsOneWidget,
    );
  });
  testWidgets('stale and contradictory data cannot claim trust', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TrustResults(
              result: {
                'status': 'remote',
                'validation_state': 'Invalid',
                'trust': 'trusted',
                'trust_reason': 'official_list',
                'timestamp_trust': 'trusted',
                'timestamp_trust_reason': 'contradictory_evidence',
                'trust_list': {
                  'manifest': {'status': 'stale'},
                  'tsa': {'status': 'current'},
                },
                'signature': 'invalid',
                'integrity': 'invalid',
              },
            ),
          ),
        ),
      ),
    );
    expect(find.text('Credentials: Remote reference'), findsOneWidget);
    expect(find.text('SDK validation: Invalid'), findsOneWidget);
    expect(find.text('Signature invalid'), findsOneWidget);
    expect(find.text('Original integrity mismatch'), findsOneWidget);
    expect(
      find.text('Signer certificate: Unable to determine'),
      findsOneWidget,
    );
    expect(find.text('Signer list status: List update needed'), findsOneWidget);
    expect(
      find.text('Timestamp authority: Unable to determine'),
      findsOneWidget,
    );
    expect(
      find.text('Timestamp list status: Conflicting evidence'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Chain verified against the official list'),
      findsNothing,
    );
  });
}
