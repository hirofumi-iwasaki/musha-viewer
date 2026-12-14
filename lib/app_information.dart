import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

final _assetContents = <String, Future<String>>{};
final _assetManifest = AssetManifest.loadFromAssetBundle(rootBundle);

const appVersion = '0.4.0+4';
const _channel = String.fromEnvironment('MUSHA_CHANNEL');

@visibleForTesting
String distributionChannelLabel(String channel, bool ja) => switch (channel) {
  '' => ja ? 'ローカル / 開発用' : 'Local / development',
  'github' => 'GitHub',
  'play' => 'Google Play',
  'app-store' => 'App Store',
  'mac-app-store' => 'Mac App Store',
  'microsoft-store' => 'Microsoft Store',
  'snap' => 'Snap Store',
  _ => ja ? '不明' : 'Unknown',
};

/// Opens information and bundled attribution without accessing the network.
Future<void> showAppInformation(BuildContext context) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const _AppInformation()),
  );
}

class _AppInformation extends StatelessWidget {
  const _AppInformation();

  @override
  Widget build(BuildContext context) {
    final ja = Localizations.localeOf(context).languageCode == 'ja';
    String t(String en, String jp) => ja ? jp : en;
    return Scaffold(
      appBar: AppBar(title: Text(t('Privacy and attribution', 'プライバシーと帰属表示'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Musha Viewer $appVersion',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Text(
            t(
              'Build channel: ${distributionChannelLabel(_channel, false)}',
              'ビルドの配布経路：${distributionChannelLabel(_channel, true)}',
            ),
          ),
          const SizedBox(height: 20),
          Text(
            t('Your files and settings', 'ファイルと設定'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            t(
              'Images and metadata are read locally. Display settings are stored locally. The operating system may retain file or folder access grants. A document provider may download a selected cloud file independently of the app.',
              '画像とメタデータは端末上で読み取ります。表示設定は端末に保存します。OS はファイルやフォルダーへのアクセス許可を保持する場合があります。文書プロバイダーが選択したクラウドファイルをアプリとは別にダウンロードする場合があります。',
            ),
          ),
          const SizedBox(height: 20),
          Text(
            t('Verification and network access', '検証と通信'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            t(
              'C2PA verification is offline by default. Only when you request online verification, the app may fetch remote manifests, CAWG identity resources, and OCSP responses. Original image bytes are not uploaded. Servers can receive your IP address and requested URLs or certificate identifiers.',
              'C2PA 検証は既定でオフラインです。オンライン検証を明示的に要求した場合に限り、外部マニフェスト、CAWG 識別情報、OCSP 応答を取得する場合があります。元画像のバイト列はアップロードしません。接続先には IP アドレス、要求 URL や証明書の識別子が伝わる場合があります。',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            t(
              'Requests use HTTPS except for a restricted OCSP request to ocsp.leica.systems over unencrypted HTTP. Leica receives the IP address and certificate identifiers. Network intermediaries can also see the certificate identifiers. Trust lists are bundled and are not fetched at runtime.',
              '通信は HTTPS を使いますが、ocsp.leica.systems への限定された OCSP 要求は暗号化されない HTTP を使います。Leica には IP アドレスと証明書の識別子が伝わり、ネットワークの中継者も証明書の識別子を見ることができます。信頼リストは同梱され、実行時には取得しません。',
            ),
          ),
          const SizedBox(height: 20),
          Text(
            t('Licenses and notices', 'ライセンスと帰属表示'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            t(
              'The bundled C2PA Trust List and TSA Trust List are published by the Coalition for Content Provenance and Authenticity under CC BY 4.0. See the notices for source and attribution. No endorsement is implied.',
              '同梱の C2PA Trust List と TSA Trust List は Coalition for Content Provenance and Authenticity が CC BY 4.0 で公開しています。出典と帰属表示は第三者の通知をご覧ください。C2PA による推奨を意味するものではありません。',
            ),
          ),
          ListTile(
            title: Text(t('Third-party notices', '第三者の通知')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openAsset(
              context,
              'THIRD_PARTY_NOTICES.md',
              t('Third-party notices', '第三者の通知'),
            ),
          ),
          ListTile(
            title: Text(
              t('AVIF decoder licenses and notices', 'AVIF デコーダーのライセンスと通知'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => _AssetList(ja: ja)),
            ),
          ),
          ListTile(
            title: Text(t('Rust dependency licenses', 'Rust 依存のライセンス')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => _RustLicenses(ja: ja)),
            ),
          ),
          ListTile(
            title: Text(
              t('Flutter and package licenses', 'Flutter とパッケージのライセンス'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Musha Viewer',
              applicationVersion: appVersion,
            ),
          ),
        ],
      ),
    );
  }
}

Widget _loadError(BuildContext context) => Center(
  child: Text(
    Localizations.localeOf(context).languageCode == 'ja'
        ? '読み込めません'
        : 'Unable to load',
  ),
);

void _openAsset(BuildContext context, String path, String title) {
  Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: FutureBuilder<String>(
          future: _assetContents.putIfAbsent(
            path,
            () => rootBundle.loadString(path),
          ),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _loadError(context);
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: SelectableText(snapshot.data!),
            );
          },
        ),
      ),
    ),
  );
}

class _AssetList extends StatelessWidget {
  const _AssetList({required this.ja});
  final bool ja;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(ja ? 'AVIF のライセンスと通知' : 'AVIF licenses and notices'),
    ),
    body: FutureBuilder<AssetManifest>(
      future: _assetManifest,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _loadError(context);
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final paths =
            snapshot.data!
                .listAssets()
                .where(
                  (p) =>
                      p.startsWith('native/c2pa/licenses/libavif-sys-') ||
                      p.startsWith('native/c2pa/licenses/libaom-sys-'),
                )
                .toList()
              ..sort();
        return ListView.builder(
          itemCount: paths.length,
          itemBuilder: (context, i) => ListTile(
            title: Text(paths[i].split('/').last),
            subtitle: Text(paths[i].split('/')[3]),
            onTap: () =>
                _openAsset(context, paths[i], paths[i].split('/').last),
          ),
        );
      },
    ),
  );
}

Map<String, dynamic> _decodeRustLicenses(Uint8List bytes) =>
    jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, dynamic>;

Future<Map<String, dynamic>> _loadRustLicenses() async {
  final data = await rootBundle.load('assets/rust-licenses.json.gz');
  return compute(
    _decodeRustLicenses,
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

class _RustLicenses extends StatefulWidget {
  const _RustLicenses({required this.ja});
  final bool ja;

  @override
  State<_RustLicenses> createState() => _RustLicensesState();
}

class _RustLicensesState extends State<_RustLicenses> {
  late final _future = _loadRustLicenses();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.ja ? 'Rust 依存のライセンス' : 'Rust dependency licenses'),
    ),
    body: FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _loadError(context);
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final entries = snapshot.data!['entries'] as Map<String, dynamic>;
        final texts = snapshot.data!['texts'] as Map<String, dynamic>;
        final paths = entries.keys.toList()..sort();
        return ListView.builder(
          itemCount: paths.length,
          itemBuilder: (context, i) => ListTile(
            title: Text(paths[i]),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: Text(paths[i])),
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: SelectableText(texts[entries[paths[i]]] as String),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
