# Musha Viewer v0.3.2 設計案

2026-12-13 初稿。基準は [v0.3.1](https://github.com/hirofumi-iwasaki/musha-viewer/tree/f575afd7471e4b33c1c63d0e2624bbdb6936d7f1)。[ロードマップ](ROADMAP.md)の「画像形式と C2PA の拡充」を扱う。以下は設計上の目標で、実装・実機試験の結果は別途記録する。

**目標**　同じフォルダーの AVIF と各社 RAW を前後に切り替え、閲覧中の原本について「署名が有効か」「画像が署名時から変わったか」「署名者の証明書をどのリストで確認できたか」を見分けられるようにする。

[検証パネルの操作試作](prototype_0_3_2.html)は保存してブラウザーで開ける。日本語と英語、改変、失効、リストの更新時期経過などを架空の例で比較できる。実ファイルの解析や通信は行わない。

## 1. どこまで扱うか

| 順序 | 形式 | 表示の目標 | 撮影情報の取得元候補 | 原本の C2PA |
| --- | --- | --- | --- | --- |
| 回帰 | DNG、NEF | 現行の埋め込み JPEG。向きと大画素の表示を維持 | 原本 TIFF | 現行の検証を維持 |
| 1 | AVIF | 単一静止画。8/10 bit SDR、透過、回転・鏡映を試験 | 原本の Exif アイテム | SDK の BMFF 読み取り対象。実データで検証 |
| 1 | Canon CR2、Sony ARW | TIFF 系の埋め込み JPEG | 原本 IFD と Exif IFD | ARW は SDK 対象。CR2 は対象外 |
| 1 | Fujifilm RAF、Canon CR3 | 形式固有の位置情報から JPEG を取得 | RAF は原本側の対応タグのみ。CR3 は Canon メタデータ内の TIFF | 両方とも対象外 |
| 2 | Panasonic RW2、OM SYSTEM / Olympus ORF | 形式固有の TIFF 拡張と JPEG | 原本側で意味を確認したタグのみ | 両方とも対象外 |

「SDK 対象」は同梱版 c2pa-rs 0.91.10 の登録形式を示す。AVIF は `image/avif`、ARW は `image/x-sony-arw`。署名付き原本の正常例と改変例の両方で確認するまで検証対応を公称しない。CR3 を一般の MP4、CR2 等を TIFF や DNG として検証しない。C2PA 非対応と、検証してマニフェストが見つからなかった結果は内部では区別し、どちらも右上に表示しない。

全形式を v0.3.2 の調査・実装対象にする。形式ごとに公開可能な範囲を判断し、未確認の機種まで保証しない。動画、RAW 現像、連写の全コマ展開、アニメーション AVIF、HDR の忠実な再現、色管理の全面刷新、独自ルートのユーザー登録、ストア配布は今回の範囲外。

## 2. 開く処理とサムネイル

### 形式の判定をそろえる

- Dart に形式ごとの定義を置く。拡張子、プレビュー方式、撮影情報の読み方、C2PA 用 MIME または対象外、サムネイル方式を別の属性にする。`directory_navigation.dart` の一覧、`ViewerController._isRaw` と `thumbnailSource` の正規表現、`c2pa.dart` の MIME 表をこの定義に集約する。既存の JPEG なども移行前後の判定を比較する。
- 選択ダイアログ、ドロップ、Finder、前後移動、フィルムストリップに同じ規則を適用。Android の不透明な文書 ID は `SourceAccess.displayName` で判定する。実データのヘッダーを調べ、拡張子と形式が矛盾する場合は検証を保留して理由を表示する。
- macOS の `AppDelegate.swift` と `Info.plist` は Dart の対応表と突き合わせる。実際の UTType を調べ、対応するものだけを Alternate で宣言する。既定アプリを変更しない。iOS の UTType、Android の MIME が取得できない場合の選択可否も確認する。
- 選択ごとに古い画像、撮影情報、検証結果、オンライン照会用バイト列を破棄。世代番号が変わった結果は採用しない。フォルダー許可拒否時は単体表示を続け、移動時に選択ダイアログを再表示しない。

### 原本とプレビューの境界

1. 選択した原本だけを読み取り専用で開く。RAW は `SourceAccess.openRange` を使う。原本全体の取得と JPEG 抽出を独立させる。ファイル変更を検出した場合は新旧の結果を混ぜない。
2. 表示用の JPEG や変換 PNG は画像表示にだけ使う。埋め込み JPEG の向きは表示に使えるが、撮影情報欄や C2PA の入力には流用しない。原本の撮影情報が得られなければ理由を示し、画像は残す。プレビューだけが失敗した場合も取得できた検証結果を残す。
3. 一覧・先読みはローカルと分かるファイルだけに限定。クラウド上の未取得ファイル、Android の所在不明な文書、変換コストが高いファイルは名前だけで移動可能にする。原本の EXIF 抽出・C2PA・通信は開始しない。メイン画像を優先し、変換は同時に 1 件まで。選択済みの縮小版をサイズ・更新日時・向きを照合して再利用する。
4. 現行の読み取り上限を保つ。通常原本と埋め込み JPEG は各 64 MiB、RAW 原本全体は 256 MiB。超過した RAW も範囲読みで表示を試みる。32 MiB のプレビューキャッシュとデスクトップ 16 MiB・モバイル 8 MiB のサムネイル枠は別管理。RAW の JPEG に 40 メガピクセル制限は設けない。

## 3. デコーダーの設計

### AVIF

[AVIF 仕様](https://aomediacodec.github.io/av1-avif/)の静止画を対象とする。まず `ftyp` のブランド、主画像と派生画像の種類、寸法、ビット深度、変換指定を確認する。シーケンス専用や未対応の HDR は理由を明示する。主画像の特定に失敗した場合にサムネイルを原寸表示しない。

- Flutter の `_validatePreview` と実描画を OS ごとに比較する。Apple では既存の ImageIO 経路を拡張する。主画像、透過、`irot` / `imir`、Exif の向きが正しく扱える経路を優先し、二重回転を防ぐ。メイン画像と一覧を同じ向きにする。
- 共通の代替経路は [libavif](https://github.com/AOMediaCodec/libavif) と dav1d の静的リンクを第一候補にして、まず Windows x64、Ubuntu ARM64、Android ARM64 で小さな試験ビルドを行う。[image 0.25.10](https://github.com/image-rs/image/blob/v0.25.10/Cargo.toml) の `avif` はエンコード側で、`avif-native` も外部の dav1d を必要とする。OS に別途コーデックがある前提を置かない。依存の版・ハッシュ、各 CPU のビルド、ライセンス同梱、アプリ増分、ピークメモリ、回転と透過の結果を比較して採用を決める。
- 代替処理では `NativePreviewKind.avif = 3` と Rust の `Kind` を対応させる案。既存の ABI 番号 1・2 は維持する。幅×高さと作業領域を割り当て前に検査し、出力は既存の変換用予算内の PNG。上限超過時は縮小したことを示す。出力の縮小だけではデコード中のメモリを制限できないため、巨大なグリッド、極端な縦横比、アルファ面、10 bit での実測を採用条件にする。
- 一覧は軽量な縮小デコードを確認できた場合のみ先読みする。変換済み PNG を原本キャッシュに入れない。元ファイルの Exif アイテムを抽出できた場合は、TIFF 開始位置を検査して既存の撮影情報に渡す。

### RAW

`lib/raw_preview.dart` の構造解析と JPEG 検査を分ける。各リーダーは候補の位置、長さ、向き、必要なら JPEG テーブル、由来を返す。共通処理で範囲・SOI・EOI・SOF 寸法・デコード可否を確認する。最大面積の有効候補を優先し、破損時は次候補へ進む。JPEG 自身に向きがなければ原本の向きを一度だけ使う。小さなサムネイルしかない場合は実寸と「埋め込みサムネイル」を表示する。

| 形式 | 最初に読む構造 | 採用しない候補 |
| --- | --- | --- |
| DNG / NEF / CR2 / ARW | classic TIFF の IFD、SubIFD、Exif IFD。既存の 0x0201 / 0x0202 と単一ストリップを再利用。CR2 は追加ヘッダーも確認 | センサー用ロスレス JPEG、タイル断片、未対応の BigTIFF |
| RAF | `FUJIFILMCCD-RAW` ヘッダーの 0x54 と 0x58 のビッグエンディアン 32 bit 値で JPEG の位置と長さを取得 | 範囲外、ヘッダーの中を指すもの、未確認の複数画像構造 |
| CR3 | ISO BMFF のブランドと Canon の UUID 配下の PRVW を検査。別の JPEG トラックはサンプル記述と位置・長さの対応を実証してから追加 | 動画・圧縮 RAW のトラック、境界を越える box、単なる JPEG マーカー一致 |
| RW2 | Panasonic 固有の TIFF ヘッダーと 0x002E の JpgFromRaw。バイト列の型・長さと基準位置を検査 | 標準 TIFF と仮定した誤った参照 |
| ORF | ORF 固有ヘッダーを確認し、標準プレビューまたは確認済みの Olympus MakerNote のプレビュー位置・長さを使用 | オフセットの基準が特定できない MakerNote |

RAW 全体から JPEG マーカーを検索しない。64 bit box、親末尾までの box、循環参照、短い読み取りを扱う。既存の 128 IFD、各 512 エントリー、ICC 4 MiB、JPEG テーブル 1 MiB を維持。追加リーダーは深さ 16、box 4,096 個、重複除外後の JPEG 候補 32 件、候補の累積読み取り 128 MiB を初期案とし、実写で不足を検証する。超過は「探索上限」として「プレビューなし」と区別する。読み取り終了・キャンセル・例外時に必ずハンドルを解放する。

構造の照合先は ExifTool の [RAF](https://github.com/exiftool/exiftool/blob/master/lib/Image/ExifTool/FujiFilm.pm)、[CR3](https://github.com/exiftool/exiftool/blob/master/lib/Image/ExifTool/QuickTime.pm)、[RW2](https://github.com/exiftool/exiftool/blob/master/lib/Image/ExifTool/PanasonicRaw.pm)、[Olympus](https://exiftool.org/TagNames/Olympus.html)。機種別の実測値と照らし合わせ、アプリ実行時に外部ツールを要求しない。

## 4. C2PA 公式 Trust List

### 調査結果と更新方法

[公式の適合性プログラム](https://c2pa.org/conformance/)から案内されている[リストの調査時点の版](https://github.com/c2pa-org/conformance-public/tree/4932607d0fb7355f33ed8521abaeb50d9a3b66e1/trust-list)を 2026-12-13 に照合した。以下は調査値。実装・公開時に再確認する。

| 用途 | LoTE 連番 | 発行 UTC | NextUpdate UTC | JSON の状態と PEM の照合 |
| --- | ---: | --- | --- | --- |
| マニフェスト署名者 | 8 | 2026-11-26 00:12:13 | 2027-02-24 00:12:13 | 36 件中 trusted 34 件が PEM の 34 件と一致。untrusted 2 件は除外 |
| タイムスタンプ局（TSA） | 5 | 2026-11-25 22:51:08 | 2027-02-23 22:51:08 | trusted 24 件が PEM の 24 件と一致 |

- アプリに固定版を同梱し、更新はアプリ配布時に行う。起動・閲覧・オンライン検証でリストを取得しない。公式リストの識別 URI と配布ファイルの取得 URL は別に記録する。
- 更新用ツールで同一コミットの JSON と PEM を用途別に取得し、出所、連番、発行日時、次回更新予定、ファイルの SHA-256、証明書ごとの DER 指紋と差分を記録する。JSON の `ServiceStatus` は完全一致で trusted だけを採用し、状態開始時刻も確認する。重複、不明な状態、連番逆行、期限異常、空集合、JSON と PEM の不一致を検出したら更新を止める。取得先の確認と変更差分のレビューを経て固定する。ハッシュは固定後の再現性の確認に用いる。
- Rust に PEM と版情報を埋め込む。通常のビルドは固定ファイルから再現できるようにする。[配布元のライセンス](https://github.com/c2pa-org/conformance-public/blob/4932607d0fb7355f33ed8521abaeb50d9a3b66e1/LICENSE)と個別の条件を確認し、出典、変更内容、CC BY 4.0 の表示を各 OS の配布物に含める。
- `NextUpdate` はリストの更新予定であり、証明書の失効日とは区別する。公開時に更新時期を過ぎたリストは差し替える。利用中に過ぎた場合はその用途を「リストの更新が必要」とし、現在の信頼は `unknown` にする案。検証時刻が発行より前の場合も `unknown` とする。署名者と TSA の更新時期を独立に扱い、未確認の時刻を署名の有効期間・失効判定に使わない。TSA の根拠が失われたら、過去時点の判定に依存する署名者の結果も再評価する。

<details>
<summary>照合した 4 ファイルの SHA-256</summary>

```text
1fe77bffb429a4168dc474ac827ce78836bd55ad864a125f4c0a64e127986cc9  C2PA-TRUST-LIST.json
62673a9e68e30f953eda65b4171e980ee111e1f12385989b1230fdfe787bfae8  C2PA-TRUST-LIST.pem
ecf7b7e60823869b60db2630c18a64673e1c44d8387058231543ba502786f9b5  C2PA-TSA-TRUST-LIST.json
eca8347ee71e31d226e00c85b15aca356116fefe6c26ed8c0ee1f954115b1990  C2PA-TSA-TRUST-LIST.pem
```

</details>

### 信頼の境界

現在の [Rust アダプター](../native/c2pa/src/lib.rs) は署名とハッシュを検査する一方、両方の信頼検証を無効にして `trust: unknown` を返す。Leica ルートは OCSP 応答者の認可用に manifest 設定へ入っている。この状態で単純に信頼検証を有効化すると公式リスト外のルートが署名者の信頼判定に混入する。

1. **先に OCSP の経路を分離する。** 同梱 SDK の `crypto/cose/ocsp.rs` が参照する発行者探索・応答者認可用ポリシーを分ける。従来の Leica 用ルートは対象の応答者経路だけに使い、公式 manifest、TSA、CAWG、OS の HTTPS ルートとは相互に流用しない。発行者の一致、CertID、用途、署名、鮮度、上位 CA の確認を維持する。失効確認が成功しても公式リストで確認済みとはしない。
2. `Settings.trust.anchors` を公式の `manifest` と `tsa` で明示的に構成し、`verify.verify_trust` と `verify.verify_timestamp_trust` を有効にする。開発用リスト、許可リストや暗黙の既定ルートが混ざらないことを試験する。設定失敗時は信頼判定不能を明示し、可能な署名・ハッシュ検査を残す。通信を伴う再試行は行わない。
3. 既定は `OfflineResolver` と remote / OCSP fetch 無効。オンラインは本人の操作で、選択中の同じ原本スナップショットを 1 回検証する。[既存の通信制限](C2PA_BUILD.md)と失効確認の完了条件を維持。タイムアウト・通信なし・発行者確認不足と失効確認済みを区別する。オンライン結果がオフライン結果を上書きしない。
4. **Leica M11-D の例**　現行の [Leica ルート](../native/c2pa/trust/SOURCE.md) は調査した公式 PEM のいずれにも同じ指紋がなかった。特定の写真の証明書経路は原本を検証して決める。仮に署名が有効、公式経路なし、オンライン失効確認が Good なら、この 3 点を独立して示す。メーカー名だけで結果を決めない。

### 結果と画面の契約

既存の FFI と `status`、`signature`、`integrity`、`claim_integrity`、`validation_state`、`validation_results`、`online_*` を保つ。`trust` は署名者の経路、追加する `timestamp_trust` は TSA の経路。各々に理由コードを付け、`trust_list` に用途別の識別 URI、連番、発行・更新予定、PEM の SHA-256 と適用状態を格納する。旧ライブラリの null や欠落値は「判定できません」とする。

- Rust で `Reader::validation_results().active_manifest()` の success / informational / failure を調べ、対象の署名やタイムスタンプと照合する。ingredient、CAWG、別の署名の結果を混ぜない。`ValidationStatus::trust_list_uri()` は個別の JSON 出力で省略されるので、シリアライズ前に確認する。全体の `trustListUri` や SDK の `Valid` だけでは判定しない。
- 有効なリストと対応 URI があり、対象の `signingCredential.trusted` に矛盾がなければ経路は `trusted`。検査が完了し `signingCredential.untrusted` の場合は `untrusted`。失効・有効期間外など個別の原因は別表示する。未実行、根拠欠落、リスト不備、矛盾は `unknown`。TSA は同一トークンの `timeStamp.validated` と `timeStamp.trusted` および公式 TSA の URI を必要とする。旧仕様の URI なしの成功を公式扱いしない。`timeStamp.untrusted` は informational にも現れる。タイムスタンプがない場合は「なし」。
- 信頼経路の結果は写真全体の真偽を示さない。署名不一致・原本やクレームの不一致・失効のいずれかがあれば該当する警告を先頭に置き、肯定的な総合表示をしない。現在の失効と署名時点の検査結果は時点を分ける。事実関係や撮影者本人を保証する表現を避ける。
- インスペクターとモバイルのシートで同じ順序にする。主要結果を先に、リスト版、判定理由、SDK 詳細は展開して表示。オンラインボタンの前に説明文は追加しない。全画面の画像上にバッジを重ねない。日本語 OS では日本語、それ以外は英語。色だけで状態を示さない。

| 表示項目 | 日本語例 | English example |
| --- | --- | --- |
| 署名 / 原本の整合性 | 有効 / 一致 | Valid / Match |
| 署名者の証明書 | 公式リストへの経路を確認 | Chain verified against the official list |
| 経路を確認できなかった場合 | 公式リストへの経路なし | No chain to the official list |
| 情報不足 | 判定できません | Unable to determine |
| 失効確認 | 未照会 / 失効なし / 失効 / 確認未完了 | Not requested / Not revoked / Revoked / Incomplete |

`lib/main.dart`、`viewer_controller.dart`、`localization.dart`、Rust のオンライン理由文から「信頼リスト未設定」「信頼は常に不明」という固定文を除き、各項目の状態から表示を組み立てる。

## 5. 実装順と合格条件

| 段階 | 作業 | 完了の判断 |
| --- | --- | --- |
| 0 | 実写資料と評価用データを準備。AVIF 依存の試験ビルド、Leica のポリシー分離を先行調査 | OS ごとに採用経路と追加依存を記録。Leica 専用ルートだけを使った署名が公式扱いされない |
| 1 | 形式定義と共通 JPEG 検査を抽出 | 全既存形式の選択とナビゲーションが維持され、Z8 NEF、M11-D DNG の既存の表示と検証が維持される |
| 2 | AVIF、CR2 / ARW、RAF、CR3 の順に追加。独立して公式リストと UI を実装 | 各形式の成功・失敗を区別。信頼と整合性の組み合わせを Rust、FFI、日英 UI で確認 |
| 3 | RW2、ORF と全形式混在試験 | 実写が確認できた構造を対応表に記録し、利用できない形式でも次の写真へ移動できる |
| 4 | 配布と回帰確認 | 全対象の CI、依存ライセンス、署名、同梱リストの版、実機の確認済み・未確認を記録。README と検証ガイドを更新 |

実装開始時に最新の main と今回の設計を統合した `release/0.3.2` を用意する。版番号案は `0.3.2+3`。macOS の CI 対象を更新し、Android ARM64 は本番署名の継続と versionCode が 2002 より大きいことを確認する。リリース作業は実装と検証の後に行う。

### 試験項目

- **形式**　各新規 RAW は構造別の合成データと少なくとも 1 機種の実写で確認。機種、ファームウェア、圧縮設定、プレビュー寸法、向き、撮影情報の取得元、検証可否、OS、試験日を記録する。公開可能な素材だけをテストに同梱し、個人の原本や位置情報をリポジトリに置かない。実写未確認のものは対応表に明記する。
- **境界**　切断、循環、ファイル外参照、重複候補、巨大寸法、壊れた最大候補と正常な次候補、256 MiB 超の RAW、読み取り不能な文書を試す。AVIF は正常な 8/10 bit、透明、回転・鏡映、非対応シーケンス、破損を含める。デコードの向き、縮小寸法、メモリ、クラッシュの有無を記録する。
- **信頼**　テスト専用 CA を本番設定から隔離する。公式経路あり／なし、期間外、署名不一致、画像のみ改変、TSA のみ信頼、URI なし、期限経過、ingredient のみ信頼、失効、通信失敗、リスト破損を独立に再現する。公式経路ありは公開された署名付き検体でも確認する。`signed.jpg` を公式に信頼させるためにテスト CA を追加しない。
- **連続閲覧**　v0.3.1 と同条件で一覧表示・非表示を各 100 回 × 3 セット測り、中央値、P95、最大 RSS、読み取り回数を比較する。別途 JPEG・AVIF・RAW 計 240 件以上の混在フォルダーで高速移動し、原本の SHA-256 変化、古い情報の残留、一覧からの検証、明示操作前の検証通信を各 0 件とする。
- **環境**　専用コンテナーで静的解析、Rust と Flutter の試験、Linux Release ビルドと起動を確認。macOS、Windows、Ubuntu 両 CPU、Android、iOS/iPadOS の CI を実行。Mac 実機で Finder、Z8、M11-D の向き・原本情報・オフライン信頼・明示したオンライン失効確認を個別に記録する。未確認の項目を CI の合格だけで確認済みとしない。
