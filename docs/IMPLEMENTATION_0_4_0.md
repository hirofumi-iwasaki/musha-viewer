# Musha Viewer v0.4.0 開発版の実装・検証記録

2026-12-14。対象は [設計](DESIGN_0_4_0.md) に基づく `release/0.4.0` の開発版 `0.4.0+4`。公開版は [v0.3.2](https://github.com/hirofumi-iwasaki/musha-viewer/releases/tag/v0.3.2)。ストアの登録、鍵の変更、申請、一般公開は未実施。

## 閲覧とフォルダー許可

- 読めるフォルダーは開いた写真を基準に列挙する。権限がない場合も写真と検証結果を保ち、「フォルダーを許可」を押した場合に限り選択画面を開く。通常の Windows と Linux では許可ボタンを出さない。切断や削除に伴う一覧取得エラーでは再取得だけを行う。
- Apple のブックマークと Android の文書ツリーは、一時許可を確認し、選択時と同じ写真のままなら保存する。Android の文書 ID は分解せず、プロバイダーと子の ID を照合する。Snap の単一ファイル公開では、同名の別画像への取り違えを防ぐため、選択したフォルダー内から画像を選び直せるようにした。
- モバイルの操作は上に「開く」と「その他」、下に前・次・情報・全画面を配置。安全領域内の幅が 650 未満、または高さが 480 未満なら、情報を 55% の高さで開き、最大 95% まで伸ばせる。広い画面は幅 280〜360 の右ペインを使う。画面が短いときはフォルダー操作を「その他」に移し、写真の高さが 180 を下回る場合は一覧を一時的に隠す。
- 100% 表示では寸法の取得に画像記述子を使い、フルサイズの追加デコードを省く。メモリー警告時はサムネイルと先読みを破棄する。画面の回転で写真の読み直しやオンライン検証は行わない。履歴や検証結果は保存しない。

## 専用コンテナーでの検証

Debian trixie x86-64 の `musha-viewer-dev` で Flutter 3.47.4、Dart 3.13.3、Rust 1.100.1 を使用。CI は Rust 1.99.1。開発版の再確認にはリポジトリのルートで以下を実行する。

```sh
scripts/cloud-run flutter pub get --offline --enforce-lockfile
scripts/cloud-run python3 scripts/check-icons.py
scripts/cloud-run flutter analyze --no-pub
scripts/cloud-run python3 scripts/trust-list.py validate
scripts/cloud-run python3 scripts/test-trust-list.py
scripts/cloud-run python3 scripts/build-mobile-licenses.py --check
scripts/cloud-run cargo test --locked --offline --manifest-path native/c2pa/Cargo.toml
scripts/cloud-run env CARGO_NET_OFFLINE=true flutter build linux --release --no-pub
scripts/cloud-run flutter test --no-pub -r expanded
scripts/cloud-run env CARGO_NET_OFFLINE=true scripts/package-linux.sh
scripts/cloud-run scripts/smoke-linux.sh
scripts/cloud-run scripts/package-snap-trial.sh
```

静的解析の指摘は 0 件。Flutter 148 件、Rust 25 件、信頼リスト関連 3 件が合格。ライセンス収集は 401 件、ファイル欠落報告 0 件。Linux の両パッケージを展開して Xvfb でウィンドウの表示とプロセスの生存を確認した。デスクトップセッションがないため ATK と GNOME 設定の警告が出た。

[混在フォルダー試験](../test/mixed_navigation_test.dart)では 4 フォルダーに各 60 件の JPEG、合成 DNG・NEF・ARW、AVIF を置き、各 150 回、計 600 回切り替える。原本は試験前後で全バイトを照合する。AVIF 変換と検証サービスは試験用の実装で呼び出しを数え、別途ネイティブ FFI も試験する。遅れて完了する古い検証結果、明示操作前のオンライン検証呼び出し、原本の変更は各 0 件。

[モバイル試験](../test/mobile_integration_test.dart)と[配置試験](../test/mobile_viewer_test.dart)では 320×568、390×844、844×390、境界幅 649/650、タブレット幅を扱う。日本語・英語の文字 200%、シートの伸縮、戻る操作、拡大率、権限の再試行を確認する。ウィジェット試験の OS 権限は模擬している。

## 試験パッケージとストア申告

| 対象 | 開発版での確認方法 | 次に必要な確認 |
| --- | --- | --- |
| macOS | Apple Silicon のアドホック署名 ZIP。展開後の署名、Sandbox、読み取り専用権限、プライバシーマニフェストを検査 | Finder、ドロップ、ブックマーク復元、ストア用の署名とアーカイブ |
| iOS・iPadOS | 署名なしの実機用 Release、Rust 関数の公開、マニフェスト、シミュレーターのビルド | Apple の共通レコード、TestFlight、分割表示、クラウド、実機のメモリー警告 |
| Android | 通常 APK の ID は維持し、ARM64 版の versionCode は 2004。試験用 AAB は仮 ID `org.musha.musha_viewer.play` とデバッグ署名を使用。bundletool で分割 APK を生成し、ABI・権限・16 KB アラインメントを検査 | 正式 ID、アップロード鍵と配布鍵、Play 内部テスト、GitHub 版の上書き、別 ID 間の設定と許可の独立性 |
| Windows | ZIP と別に仮 ID `MushaViewer.Trial` で署名なし MSIX を生成。SDK で展開し、マニフェスト・DLL・データ・ライセンスを照合 | Partner Center の ID と版番号、署名、クリーン環境での導入・更新・削除 |
| Linux | Ubuntu 26.04 x64・ARM64 で deb と tar.gz を展開し Xvfb で起動。別途 [Snap 試験](../snap/README.md) を用意 | Snapcraft、strict confinement 下のポータル、同名別画像、外部媒体、両 CPU の実機起動 |

Snap の amd64 試作は core24 と Ubuntu 24.04 のライブラリを使用した。専用コンテナーに展開した `snap pack` で作成し、メタデータ、実行ファイル、ライブラリ、ライセンス、アイコンを照合した。展開先から Xvfb で起動した際の SHA-256 は `cd591307ba28a8e02a4d281a03277969c1e09f5cb54af517575f92ed10e6c6fc`。Snapcraft でのレシピ実行と snapd による隔離環境の確認は残っている。

試験用 AAB をローカルで作る場合は Android のビルド環境で次を実行する。bundletool 1.18.2 のハッシュは [CI](../.github/workflows/android-build.yml) に固定した。初回試験では Flutter が設定した ABI 一覧に ARM64 を追加した結果、一部の依存ライブラリだけが x86_64 と ARMv7 にも入っていた。試験用の ABI 一覧を ARM64 のみに置き換えた。

```sh
ORG_GRADLE_PROJECT_mushaPlayTrial=true MUSHA_ANDROID_ABIS=arm64-v8a \
  flutter build appbundle --release --target-platform android-arm64
scripts/check-android-bundle.sh build/app/outputs/bundle/release/app-release.aab /path/to/bundletool.jar
```

v0.4.0 の[アプリアイコン](../assets/musha-viewer.svg)には、[Mushagaeshi.com](https://www.mushagaeshi.com/) の熊本城とロゴの配色をもとに、黒い天守と赤い日をファインダーで囲んだ図案を採用した。ロゴの「返」に合わせて左下の枠を赤にした。

Inkscape と ImageMagick 7 のある環境で `scripts/build-icons.sh` を実行すると、SVG から各 OS 用の画像を生成できる。iOS は不透明な正方形、Android は円形マスクでも四隅が残る前景と単色の背景を使用する。デスクトップと従来の Android ランチャー向けには余白と丸みを付ける。Linux の配布物にはランチャー用に 512 px 版、ウィンドウ用に 128 px 版を同梱する。x64 の tar.gz と deb では Xvfb 上で実際のウィンドウから取得したアイコンが 128 px 版と全画素一致した。各 OS の実機での見え方とストア掲載用の画像は提出前に確認する。

「プライバシーと帰属表示」に版、配布経路、[通信内容](PRIVACY.md)、Flutter・Rust・AVIF・C2PA の帰属表示を同梱。GitHub Release は `MUSHA_CHANNEL=github`、ビルド指定のない試験版は「ローカル / 開発用」と表示する。Rust の依存更新時は `scripts/cloud-run python3 scripts/build-mobile-licenses.py` で同梱版を再生成する。

Apple の [API 利用理由](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons) はファイルの更新日時表示に DDA9.1、選択された項目に 3B52.1、アプリ領域に C617.1、UserDefaults に CA92.1 を記載した。申告案は追跡なし、収集項目なし。提出前に各 SDK を含む Xcode のプライバシーレポートと実際の通信を照合し、Google Play のデータセーフティにも反映する。C2PA の外部照会は明示操作時だけで、Leica OCSP の限定された HTTP 例外を含む。

## 実機での確認

- Mac で Nikon Z8 NEF と Leica M11-D DNG の原本、表示、撮影情報、オフライン検証と明示的なオンライン失効確認を試す。カメラ署名付き ARW も継続確認する。
- スマートフォンとタブレットで VoiceOver・TalkBack、外付けキーボード、回転、分割表示、バックグラウンド復帰、巨大なプレビュー、未取得のクラウド文書を試す。
- 配布前に登録名、連絡先、提供地域、ライセンス、信頼リストの鮮度を確認する。ストアへの提出と GitHub Release 公開は独立して管理する。
