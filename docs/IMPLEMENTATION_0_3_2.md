# Musha Viewer v0.3.2 実装・検証記録

2026-12-13、[設計案](DESIGN_0_3_2.md)に基づく開発版。公開前の実機確認項目を末尾に記載する。

## 専用コンテナーでの確認

Debian trixie x86-64 の `musha-viewer-dev` で Flutter 3.47.4、Dart 3.13.3、Rust 1.100.1 を使用。CI の Rust は 1.99.1。リポジトリ直下で以下を実行した。

```sh
scripts/cloud-run flutter analyze --no-pub
scripts/cloud-run env CARGO_NET_OFFLINE=true flutter build linux --release --no-pub
scripts/cloud-run cargo test --locked --offline --manifest-path native/c2pa/Cargo.toml
scripts/cloud-run flutter test --no-pub -r expanded
scripts/cloud-run python3 scripts/trust-list.py validate
scripts/cloud-run python3 scripts/test-trust-list.py
scripts/cloud-run env CARGO_NET_OFFLINE=true scripts/package-linux.sh
scripts/cloud-run scripts/smoke-linux.sh
```

静的解析の指摘 0 件。Flutter 133 件、Rust 25 件、リスト更新ツールの試験 3 件に合格した。Linux の tar.gz と deb の両方を展開し、Xvfb でウィンドウの表示と起動後の生存を確認。デスクトップセッションのない環境で ATK と GNOME 設定の警告が出た。依存 401 件のライセンス収集で欠落報告 0 件。Debian の試験生成物は Ubuntu 配布版と区別する。

## 閲覧と原本の扱い

- 拡張子、プレビュー方法、先読み、C2PA の対象を [形式定義](../lib/image_format.dart) で共有する。AVIF の変換は選択時に行い、未選択時の一覧はファイル名で移動できる。表示用 PNG や埋め込み JPEG は検証に渡さない。
- AVIF は全 OS で同じ libavif 1.4.2 と libaom 3.15.3 を静的リンクする。OS のコーデックの有無に左右されず、透過と変換指定の扱いを統一できる。8/10 bit SDR 静止画を 8 bit RGBA に変換。12,288 ピクセルを超える辺、デスクトップ 4,000 万画素超、モバイル 2,400 万画素超、シーケンス、PQ・HLG、clean aperture は対象外。Exif は単一のローカル項目から対応タグを抽出する。合成データで TIFF 開始オフセット 0 と 6 を試験した。
- RAW の JPEG に画素数制限はない。候補 32 件、JPEG 読み取り計 128 MiB、1 件 64 MiB、ICC・共有テーブルの別領域読み取り計 16 MiB に制限する。大きな候補をデコードできない場合は次の有効な候補を使う。長辺 512 ピクセル以下には「埋め込みサムネイル」と寸法を表示する。
- RAW の原本全体は 256 MiB まで。超過時にも範囲読み取りによる表示を試みる。原本情報とプレビューの読み取り前後でサイズ・更新日時を取得できた場合は変更を検出し、結果を破棄する。属性を返さない文書プロバイダーや、同じサイズ・更新日時での置換は検出できない。

### Linux x64 で確認した RAW 実写

[raw.pixls.us](https://raw.pixls.us/) の CC0 表示のある公開検体を各 1 枚使用した。カタログとファイルの SHA-256 を照合し、Flutter の ViewerController.open で表示用データ、撮影情報、検証結果を取得した。読み込み後の原本ハッシュはすべて一致。リポジトリには実写を含めない。

| 形式・資料番号 | 機種・確認できた設定 | JPEG 取得元と寸法 | 向き・原本情報 | C2PA |
| --- | --- | --- | --- | --- |
| CR2 #1230 | EOS Digital Rebel XT、FW 1.0.3 | IFD0 の単一ストリップ 1536×1024 | 8、機種・絞り・露光時間・ISO・焦点距離・日時 | 対象外 |
| CR3 #4659 | EOS R6、3:2 | 単一 JPEG トラック 3408×2272。PRVW は 1620×1080 | CMT1 の向き 1、CMT2 からレンズ名と時差を含む撮影情報 | 対象外 |
| ARW #1582 | ILCE-7S、14 bit 圧縮 | IFD0 1616×1080 | 1、機種・露光時間・ISO・日時 | 未検出 |
| RAF #2726 | FinePix S5000、4:3 | RAF ヘッダー 1280×960 | JPEG の向き 1、原本ヘッダーからメーカーと機種のみ | 対象外 |
| RW2 #7008 | DMC-LX7、1:1 | JpgFromRaw 1920×1920 | 1、機種・絞り・露光時間・焦点距離・日時 | 対象外 |
| ORF #1803 | Olympus E-3、16 bit、4:3 | Olympus MakerNote 1600×1200 | 1、機種・絞り・露光時間・ISO・焦点距離・日時 | 対象外 |

記載のない圧縮設定・ファームウェアは未確認。別機種・別設定で同じプレビュー構造を保証しない。RAW 現像、連写全コマの抽出には対応しない。

## C2PA

[同梱リスト](../native/c2pa/trust/README.md)は署名者用の連番 8（34 件、次回更新予定 2027-02-24 UTC）と TSA 用の連番 5（24 件、同 2027-02-23 UTC）。アプリはリストを自動取得しない。旧仕様の署名にもタイムスタンプの信頼検証を適用する。Leica の固有ルートは OCSP 応答者の認可用に限定する。信頼経路は署名、原本・クレームの整合性、失効とは別に表示する。

- 公開 JPEG 1 件、PNG 4 件をネイティブライブラリでオフライン検証し、署名と原本の整合性が有効、署名者と TSA の両方が公式リストで確認済みとなった。代表例は [GoogleCloudPlatform/generative-ai の JPEG](https://github.com/GoogleCloudPlatform/generative-ai/blob/0784fcd146cd5a0c97877190d84f18b3a31681c2/gemini/agents/always-on-memory-agent/docs/gemini_flash_lite_agent_banner.jpeg) で SHA-256 は `8fc46ac85898882b61b5387508c3fac03ef1b69e4ce3fdbe405c38824a57c2c1`。撮影内容の真偽や現在の失効状態は、この結果からは判断できない。
- [旧形式の Adobe 検体](https://github.com/contentauth/c2pa-rs/blob/main/sdk/tests/fixtures/adobe-20220124-E-clm-CAICAI.jpg) では未信頼の TSA を公式扱いしないことを確認した。テスト用 CA を製品に追加していない。
- AVIF 色見本を一時的な自己署名証明書で署名した。署名と整合性は有効、署名者は公式リストへの経路なし。mdat を 1 バイト変更すると署名は有効のまま原本の整合性が不一致になった。
- 同梱 SDK は ARW への直接書き込みに非対応。公開 ARW のコピーに試験用 TIFF writer で署名を埋め込み、ARW MIME で読み出した参考試験では改変を検出できた。実際のカメラ署名付き ARW 原本の確認は残る。製品に書き込み機能はない。

## 連続閲覧

[以前の測定手順](IMPLEMENTATION_0_3_0.md)と同じく、Xvfb のソフトウェア描画で赤と青の 1600×1000 PNG を左右キーで交互に切り替えた。v0.3.1 は配布済み Linux x64、v0.3.2 は専用 Debian コンテナーの Release ビルドを使用。各欄は 100 回の測定を 3 セット繰り返した順の値。各セットで PNG の open と close はそれぞれ 100 回。両版とも 600 回すべてで期待色を確認し、原本ハッシュは一致した。

| 版・一覧 | 中央値 ms | P95 ms | 各終了時 RSS MiB | 最大 RSS MiB |
| --- | --- | --- | --- | --- |
| 0.3.1 非表示 | 140.7 / 145.2 / 139.6 | 231.5 / 215.3 / 176.0 | 574 / 553 / 584 | 593 |
| 0.3.2 非表示 | 136.7 / 139.0 / 148.3 | 238.5 / 223.5 / 254.1 | 548 / 558 / 562 | 598 |
| 0.3.1 表示 | 141.9 / 134.0 / 137.9 | 195.9 / 177.6 / 226.6 | 546 / 538 / 552 | 573 |
| 0.3.2 表示 | 152.6 / 138.2 / 140.7 | 272.4 / 211.5 / 197.9 | 555 / 545 / 554 | 570 |

0.3.2 の P95 が長いセットがあった。ビルド環境と同時負荷が異なるため、実機での速度差は未確定。Linux 用ネイティブライブラリは約 20.5 MiB から 28.6 MiB になった。

別途、[混在テスト](../test/mixed_navigation_test.dart)で JPEG、合成 DNG・NEF・ARW、AVIF の計 240 件を往復した。変換を模擬し、別途 AVIF の実デコードを FFI で試験した。原本をバイト単位で比較し、一覧由来の検証や EXIF 読み取り、明示操作前のオンライン検証、遅延した旧結果の混入がないことを確認した。

## 実機での確認が残る項目

- Mac での Finder からの起動、Sandbox とフォルダー権限、ドラッグ＆ドロップ、全画面の復帰、未取得のクラウドファイル。
- Nikon Z8 NEF と Leica M11-D DNG の向き、画像、撮影情報。M11-D ではオフライン検証後に明示操作でオンライン失効確認も行う。
- 各 OS の実機での大きな AVIF、グリッド、回転・鏡映、ピークメモリ、長時間閲覧。Android の本番署名版で v0.3.1 からの上書き更新。テスト用 APK はデバッグ署名のため更新には使用しない。
