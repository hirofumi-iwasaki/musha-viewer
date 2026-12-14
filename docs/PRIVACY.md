# Privacy / プライバシー

## English

Musha Viewer reads selected images and their metadata locally. Display settings, including window geometry, theme and panel visibility, are stored locally. Apple platforms can retain security-scoped bookmarks, and Android can retain read access grants. Your operating system or document provider may independently download a selected cloud file.

C2PA verification is offline by default. When you explicitly request online verification, the app may fetch remote manifests, CAWG identity resources and OCSP responses. Original image bytes are not uploaded. Contacted servers may receive your IP address and requested URLs or certificate identifiers. HTTPS is used except for a restricted, canonical OCSP GET to `ocsp.leica.systems` over unencrypted HTTP. Leica receives the IP address and certificate identifiers, and network intermediaries can also observe the certificate identifiers. The bundled trust lists are not fetched at runtime. See [C2PA_BUILD.md](C2PA_BUILD.md) for the technical limits and details.

The app shows the distribution channel supplied when the build is made. Builds without a channel are labeled local / development. Third-party attribution and licenses are available offline in the app and in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

## 日本語

Musha Viewer は選択した画像とメタデータを端末上で読み取ります。ウィンドウの位置やサイズ、テーマ、パネル表示などの設定は端末に保存します。Apple のプラットフォームではセキュリティスコープ付きブックマーク、Android では読み取り許可が保持される場合があります。OS や文書プロバイダーが選択したクラウドファイルを独自にダウンロードする場合があります。

C2PA 検証は既定でオフラインです。オンライン検証を明示的に要求した場合、外部マニフェスト、CAWG 識別情報、OCSP 応答を取得する場合があります。元画像のバイト列はアップロードしません。接続先には IP アドレス、要求 URL や証明書の識別子が伝わる場合があります。HTTPS を使いますが、`ocsp.leica.systems` への限定された正規形式の OCSP GET は暗号化されない HTTP を使います。Leica には IP アドレスと証明書の識別子が伝わり、ネットワークの中継者も証明書の識別子を見ることができます。同梱の信頼リストは実行時に取得しません。技術的な制限と詳細は [C2PA_BUILD.md](C2PA_BUILD.md) を参照してください。

アプリはビルド時に指定された配布経路を表示します。指定のないビルドはローカル / 開発用と表示します。第三者の帰属表示とライセンスはアプリ内でオフラインで確認でき、[THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) にも記載しています。
