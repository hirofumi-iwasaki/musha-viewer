# 対応 OS とリリース方針（v0.3.0・v0.4.0）

2026-12-02 決定。各 OS の設計は [DESIGN_WINDOWS_LINUX.md](DESIGN_WINDOWS_LINUX.md) と [DESIGN_MOBILE.md](DESIGN_MOBILE.md) を参照してください。

## 方針

- **v0.3.0**: ストアでは配布しない。GitHub Release に各 OS のファイルを添付する。
- **v0.4.0**: Apple App Store（macOS・iOS/iPadOS）、Microsoft Store、Snap Store（Ubuntu App Center）、Google Play に対応する。

macOS の App Store 版も v0.4.0 に移します（以前は v0.3.0 が目標）。macOS の App Sandbox を守る方針と、フォルダー許可を bookmark で記憶する方式は変えません。

## v0.3.0 の配布物

| OS | 配布物（GitHub Release のアセット） | 署名 | 備考 |
| --- | --- | --- | --- |
| macOS 27（Apple シリコン） | `musha-viewer-macos-arm64.zip` | 現状どおり | PR #5 のアセット名 |
| Windows 11（x64） | `musha-viewer-windows-x64.zip` | なし（SmartScreen の警告が出る） | |
| Ubuntu 26.04（amd64） | `musha-viewer_<version>_amd64.deb`、`musha-viewer-linux-x64.tar.gz` | なし | |
| Ubuntu 26.04（arm64） | `musha-viewer_<version>_arm64.deb`、`musha-viewer-linux-arm64.tar.gz` | なし | amd64 と同じ起動試験を実施 |
| Android（arm64） | `musha-viewer-android-arm64.apk` | 自前のリリース鍵で署名（Play とは別の鍵） | 鍵が未設定なら添付しない。提供元不明アプリの許可が必要 |
| iOS / iPadOS | 一般向けの配布なし | — | App Store・TestFlight を使わずに一般向けに配る方法がないため、CI のビルド確認と開発者の端末での確認まで |

- 機能はどの OS も macOS 版と同じです。モバイルで変わる操作は [DESIGN_MOBILE.md](DESIGN_MOBILE.md) §6 にあります。
- 実装量が多いため、v0.3.0 の期日に間に合わない OS は次の版に回し、リリースノートに明記します。後ろに回す候補は Android（SAF の読み取り抽象化が必要）です。

## v0.4.0 のストア対応

| ストア | 形式 | 主な作業 | 権限設計への影響 |
| --- | --- | --- | --- |
| Apple App Store（macOS） | Mac App Store 用の署名済みパッケージ | 配布用の証明書とプロビジョニング、プライバシーマニフェスト（`PrivacyInfo.xcprivacy`：ファイルの更新日時の取得や `UserDefaults` など理由の申告が必要な API）、審査用の説明 | なし（Sandbox は v0.2.0 から有効） |
| Apple App Store（iOS/iPadOS） | ユニバーサルアプリ | 上記に加え、iPhone・iPad のスクリーンショット、TestFlight での事前確認。macOS と Bundle ID を同じにすればユニバーサル購入にできる | なし（v0.3.0 で実装済みのドキュメントピッカーと bookmark） |
| Microsoft Store | MSIX（full trust） | Partner Center への登録、パッケージ ID の取得、Windows SDK での MSIX 作成。署名はストアが行う | なし（full trust は通常のファイルアクセス） |
| Snap Store | snap（strict confinement） | [試験用レシピ](../snap/snapcraft.yaml) はデスクトップと通信に必要な接続を指定。ホーム全体と外部媒体の接続は含めずに試験 | **あり**。ドキュメントポータル経由のフォルダー許可（[DESIGN_WINDOWS_LINUX.md](DESIGN_WINDOWS_LINUX.md) §3.3）が必要 |
| Google Play | AAB | Play Console への登録、Play アプリ署名、データセーフティの申告、コンテンツのレーティング、その時点で必須の targetSdk、16 KB ページ対応の確認 | なし（v0.3.0 で SAF を実装済み） |

共通の作業:

- アプリ ID と表示名をストアごとに確定する（未決。macOS と iOS をそろえるかを含む）。
- プライバシーの申告: アプリは利用者のデータを集めない。オンライン検証を明示的に実行したときだけ、C2PA の証明書確認のために外部のサーバーへ通信する。この内容を各ストアの申告に書く。
- 第三者ライセンスの告知を各配布物に含める。
