# Musha Viewer v0.3.0 実装・検証記録

[実行計画](PLAN_0_3_0.md)に沿い、2026-12-11 に #5〜#13 を順に `release/0.3.0` へ統合した。#11 の競合は Windows と iOS のクラウドファイル判定を両方残して解消し、Android の文書アクセスも登録した。アプリと配布処理の確認対象は `7b7fb3e`。配布方法と制限は[リリースガイド](RELEASE_0_3_0.md)を参照。

## 専用コンテナーでの試験

Debian trixie x86-64、Flutter 3.47.4（9584c6713b）、Dart 3.13.3、Rust 1.100.1。CI は Rust 1.99.1 を使用する。以下のコマンドをリポジトリ直下から実行した。

```sh
scripts/cloud-run flutter pub get --enforce-lockfile
scripts/cloud-run flutter analyze --no-pub
scripts/cloud-run cargo test --locked --manifest-path native/c2pa/Cargo.toml
scripts/cloud-run flutter build linux --release
scripts/cloud-run flutter test --no-pub --reporter expanded
scripts/cloud-run scripts/package-linux.sh
scripts/cloud-run scripts/smoke-linux.sh
```

- 解析指摘 0 件、Rust 17 件、Flutter 90 件が成功。Release ビルド後はネイティブ連携 6 件も含めてスキップ 0 件。署名付きと改変済みのテスト画像で判定の違いを確認した。
- 依存パッケージ 398 件のライセンス収集で欠落報告 0 件。Linux の両形式を展開し、Xvfb で最初のフレーム表示とプロセスの生存を確認した。デスクトップセッションのない環境で ATK と GNOME 設定の警告が出た。
- [Ubuntu CI](https://github.com/hirofumi-iwasaki/musha-viewer/actions/runs/48872954290) では Ubuntu 26.04 の amd64 と arm64 の両方でパッケージ化と起動試験に成功した。Debian のローカル生成物は配布に使わない。

## 閲覧時の測定

Linux x64 の Release アプリを Xvfb、ソフトウェア描画で起動した。別フォルダーに赤と青の 1600 × 1000 PNG を 1 枚ずつ用意し、1 枚目をファイル選択で開いた。xdotool で右・左キーを交互に送り、各キー送信開始から表示領域の画素が期待色に変わるまでを計測した。各セット後に 1 秒待ってプロセスの常駐メモリを記録した。

| 100 回ごとのセット | 中央値 | 95 パーセンタイル | 終了時 RSS |
| --- | ---: | ---: | ---: |
| 1 | 133.0 ms | 221.2 ms | 579 MiB |
| 2 | 138.6 ms | 205.0 ms | 560 MiB |
| 3 | 124.7 ms | 176.5 ms | 551 MiB |

300 回すべてで期待色に切り替わり、両ファイルとも SHA-256 が操作前と一致した。ピークは約 599 MiB。キー送信や画素取得の時間を含む。実機の GPU、RAW、異なる写真を多数含むフォルダーでの性能は別途確認が必要。

## PSD デコーダーの比較

6144 × 4096、8 bit、RGB とアルファの 4 チャンネル、各行を PackBits で圧縮した合成 PSD を使用。統合直後の `a7e4b03` と修正後の `7b7fb3e` から Rust の `decode_psd` を取り出し、同じ image 0.25.10 と最適化設定でビルドした。各版を別プロセスで交互に 3 回ずつ実行し、Linux の VmHWM の中央値を比較した。

| 一時データ | 最大常駐メモリの中央値 | デコード時間の中央値 |
| --- | ---: | ---: |
| 全チャンネルの展開済みデータ | 195.9 MiB | 361 ms |
| 再利用する 1 行分のバッファ | 99.9 MiB | 358 ms |

出力バイトの総和は全試行で 6995939328。測定範囲は合成画像のデコードまでで、PNG 変換と画面表示は含まない。実行時間にはばらつきがあるため、ここではメモリ削減のみを評価する。

## 公開と実機確認

公開条件は対象 CI の成功と実機未確認事項の明記。Mac の Sandbox、ドロップと権限復元、Z8 NEF と M11-D DNG の表示・オンライン確認、Windows の OneDrive と未導入環境、Ubuntu の Wayland・高 DPI、モバイル実機のファイルプロバイダーと署名付き更新は未確認。実機確認は継続する。Android の配布鍵がない場合は APK を添付せず、iOS/iPadOS は開発用ビルドに限る。
