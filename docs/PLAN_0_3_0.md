# Musha Viewer v0.3.0 実行計画

2026-12-11 策定。対象ブランチは `release/0.3.0`。基準は v0.2.0（`f2d63e5`）。[確定ロードマップ](ROADMAP.md)のうち、既存機能の移植、安定化、GitHub Releases での配布を扱う。Finder 連携などの新機能は v0.3.1 以降に分ける。

進捗と実測値は[実装・検証記録](IMPLEMENTATION_0_3_0.md)を参照。以下の PR 状態とマージ先は計画策定時点の記録。

## 1. 最初に行う統合

9 件とも計画策定時点ではドラフト。下表の SHA を使った一時コピーでマージ順を確認した。その後、9 件すべてをマージした。

| 順序 | PR と確認時の先頭 SHA | 現在のマージ先 | 取り込み時の確認事項 |
| --- | --- | --- | --- |
| 1 | [#5](https://github.com/hirofumi-iwasaki/musha-viewer/pull/5) `b6e5461` | `release/0.3.0` | バージョン `0.3.0+1`、macOS のファイル名、CI 対象ブランチ |
| 2 | [#6](https://github.com/hirofumi-iwasaki/musha-viewer/pull/6) `b065406` | `release/0.3.0` | OS 別設計と実装の照合、Ubuntu arm64 の配布判断 |
| 3 | [#7](https://github.com/hirofumi-iwasaki/musha-viewer/pull/7) `e29051a` | `release/0.3.0` | ファイルアクセスの共通化、パス、権限、隣接ファイルの列挙 |
| 4 | [#8](https://github.com/hirofumi-iwasaki/musha-viewer/pull/8) `60ff0c7` | #7 | Rust による PSD・TIFF のプレビュー、破損入力、メモリ解放 |
| 5 | [#9](https://github.com/hirofumi-iwasaki/musha-viewer/pull/9) `21ed29b` | #8 | Ubuntu の 2 アーキテクチャ、依存ライブラリ、日本語フォント |
| 6 | [#10](https://github.com/hirofumi-iwasaki/musha-viewer/pull/10) `d754512` | #8 | Windows の DLL、VC++ ランタイム、OneDrive |
| 7 | [#11](https://github.com/hirofumi-iwasaki/musha-viewer/pull/11) `b103ef1` | #8 | iOS/iPadOS のファイル選択、iCloud、下記の競合解消 |
| 8 | [#12](https://github.com/hirofumi-iwasaki/musha-viewer/pull/12) `b18b643` | #11 | Android の文書 URI、フォルダー許可、配布署名 |
| 9 | [#13](https://github.com/hirofumi-iwasaki/musha-viewer/pull/13) `6216bdb` | #12 | 小画面のツールバー、下部パネル、ダブルタップ、デスクトップの回帰 |

### 試験統合の結果と手順

- [x] 基準コミットから上表の順に履歴を保持して試験統合。#5〜#10 は競合なし。#11 で次の 2 ファイルが競合した。両方の変更を残すと #12・#13 は追加競合なし。
  - `analysis_options.yaml` の除外対象に Windows と iOS を両方残す。#12 の後に Android も含むことを確認する。
  - `lib/main.dart` でフォルダー権限の復元前に Windows の `windowsAvailableOffline`、iOS の `DocumentPicker.isAvailableOffline` を OS 別に設定する。#12 の後に Android の `SourceAccess.register(contentAccess)` が共存することを確認する。
- [ ] **最初の作業**として #5 の差分と macOS ビルドを確認する。並行して #6 の配布表と #9 の arm64 対応の差を整理する。先頭 SHA が変わった PR は試験統合をやり直す。
- [x] 親 PR を先にレビューし、コミット履歴を保持して統合する。子 PR は親の統合後にマージ先を `release/0.3.0` へ変更し、親の差分が再適用されないことを確認する。依存先のブランチは切り替え完了まで残す。
- [ ] #7・#8 の時点で共通テストと macOS の回帰試験を行う。#9〜#13 は対象 OS の CI と競合箇所を確認してから順に統合する。最終的に同じコミットで全 OS のビルドをそろえる。

## 2. OS ごとの検証と配布

| 対象 | GitHub Releases の予定ファイル | 動作確認の重点 |
| --- | --- | --- |
| macOS 27 Apple Silicon | `musha-viewer-macos-arm64.zip` | アドホック署名、Sandbox、ドラッグ＆ドロップ、フォルダー許可の記憶と取消、再起動 |
| Windows 11 x64 | `musha-viewer-windows-x64.zip` | 開発環境のない PC での起動、VC++ ランタイム、DLL 読み込み、OneDrive の未取得画像 |
| Ubuntu 26.04 amd64 | `musha-viewer_0.3.0_amd64.deb`、`musha-viewer-linux-x64.tar.gz` | パッケージのインストールと展開起動の両方、Wayland、高 DPI、日本語表示 |
| Ubuntu 26.04 arm64（追加候補） | `musha-viewer_0.3.0_arm64.deb`、`musha-viewer-linux-arm64.tar.gz` | #9 は両形式を自動添付する設計。amd64 と同じ検証が通れば配布し、未達なら公開前にアップロード対象から外す |
| Android 10 以降 arm64 | `musha-viewer-android-arm64.apk` | 配布鍵の署名、実機へのインストールと更新、16 KB ページ対応、文書・フォルダー選択 |
| iOS/iPadOS 27 | 一般配布なし | 署名なしの端末向けビルド、シミュレーター、開発者署名による iPhone・iPad での操作、iCloud |

### 自動試験で補う箇所

- [x] Linux 開発は [専用コンテナー](CLOUD_ENVIRONMENT.md)で行う。`scripts/cloud-run` 経由で依存解決、Flutter 解析、Rust テスト、ネイティブライブラリの Release ビルド、Flutter テスト、Linux Release ビルドと起動の順に確認する。
- [ ] Windows では `test/c2pa_integration_test.dart` の 4 件と `test/native_preview_test.dart` の 2 件が対象 OS の条件でスキップされる。実際に配布する DLL を読み込み、署名付き画像・改変画像、PSD・不正入力などの試験が実行されたことを確認する。
- [ ] Android では `content://` の ID をパスと仮定しない。長さ不明、シーク不可、許可失効を試す。端末内に存在するか判断できない隣接画像は自動で先読みしない。OneDrive・iCloud でも同様に未取得の画像を確認する。
- [ ] フォルダーの読み取り拒否、選択の取消、ファイル消失を区別する。無関係なフォルダーの許可を保存せず、拒否後に選択画面を繰り返し出さない。開いた画像は単体で閲覧できるようにする。

## 3. 共通の受け入れ試験

- [ ] ファイル選択、対応 OS でのドラッグ＆ドロップ、矢印キー・フリックによる前後移動、拡大縮小、設定復元を確認する。日本語 OS は日本語、その他は英語で主要操作を確認する。
- [ ] JPEG、PNG、GIF、WebP、TIFF、PSD、HEIC/HEIF、DNG、NEF の表示結果を OS 別に記録する。デコーダーに依存する形式やプレビューのみの対応は配布文書に明記する。
- [ ] Mac 実機では所有者が Nikon Z8 の高画素 NEF と Leica M11-D の DNG を再確認する。DNG は表示、メタデータ、オフライン検証、明示操作後のオンライン検証を分けて記録する。私有原本はリポジトリや CI に載せない。
- [ ] 署名あり、改変、信頼不明、署名なし、検証非対応、通信失敗を区別する。署名なし・非対応の画像には不要な検証表示を出さない。既定では検証のための通信が発生しないことを確認する。
- [ ] 破損ファイルを含むフォルダーでも次の画像へ移動でき、前の画像のメタデータや検証結果が混入しない。閲覧・検証の前後で原本の SHA-256 が一致する。

### 性能と安定性の測定

1. macOS は v0.2.0、他 OS は統合直後の Release ビルドを基準にする。同じ端末と画像セットで初回表示と再表示を分け、連続 100 回の画像切り替えを 3 回ずつ測る。
2. 操作からプレビュー表示までの中央値と 95 パーセンタイル、最大常駐メモリ、操作終了後のメモリ、先読み量を記録する。低速な切り替えと高速な連打を分けて確認する。
3. PSD・TIFF の縮小前に展開される画素バッファと、キャッシュに入らない大容量画像の先読みを優先して調べる。実測した負荷に応じて読み取り・展開を減らし、高画素 RAW の表示を維持する。
4. 同条件で再測定し、改善前後の数値を残す。クラッシュ、操作不能、結果の混入は 0 件とする。繰り返すほどメモリが増え続ける場合や表示時間が悪化した場合は原因を特定して再試験する。

## 4. 公開手順と完了条件

現行の v0.2.0 は macOS のみ自動添付する。#9・#10・#12 に Linux・Windows・Android の公開用ワークフローが含まれる。各 OS のビルド用 CI と公開用ワークフローは別々に検証する。

- [ ] 公開前に同じリリース候補から全配布物を作成し、展開・起動、CPU、必要なライブラリ、ライセンスを確認する。macOS の ZIP は直下に `.app` と `Licenses` を置き、二重 ZIP を避ける。
- [ ] Android は既存の鍵未設定時の停止処理を確認し、配布 APK の証明書指紋を予定の配布鍵と照合する。デバッグ署名の検証用 APK は公開しない。
- [ ] OS、CPU、端末、SDK、コミット、CI の URL、実測値、未検証事項を記録する。実機確認が済まない OS は延期を判断し、対象外の配布処理を止める。Windows の未署名など、配布上の制約を明記する。
- [ ] README、配布手順、リリースノートを更新し、英語・日本語で同じ内容の `main` 向け PR を作成する。マージ後のコミット、タグ `v0.3.0`、アプリのバージョンの一致を確認する。
- [ ] GitHub Release 公開後、各 OS の `release.published` による自動添付を確認する。失敗した OS は同じタグを指定して手動再実行し、他 OS の添付ファイルが変わらないことを確認する。
- [ ] 公開した配布物を再取得して名前・内容・署名・SHA-256 を照合する。配布対象すべての添付と検証結果の記録をもって v0.3.0 完了とする。
