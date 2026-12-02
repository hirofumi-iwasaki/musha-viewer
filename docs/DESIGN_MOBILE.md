# iOS/iPadOS（ユニバーサル）・Android 対応 設計

## 0. この文書について

- 対象ブランチ: `release/0.3.0`（HEAD `f2d63e5` 時点のコードを調査）。2026-12-02 作成。
- 位置づけ: 実装前の設計。実機で確かめていない OS の挙動は「要検証」と書いています。
- 方針: 既存の Dart/Flutter と Rust（C2PA）の構成をそのまま iOS/iPadOS・Android に広げます。機能は macOS 版と同じにし、モバイルで成り立たない部分（ウィンドウ、マウス前提の操作）だけを置き換えます。新しい機能は足しません。
- リリースの時期（v0.3.0 はストア配布なし、v0.4.0 で各ストア対応）は [PLATFORM_RELEASE_PLAN.md](PLATFORM_RELEASE_PLAN.md) にまとめています。
- 関連文書: [Windows 11・Ubuntu 26.04 対応 設計](DESIGN_WINDOWS_LINUX.md)（Windows/Linux と共通の部品はそちらを参照）、[プラットフォーム拡張の検討](PLATFORM_EXPANSION.md)。

### 対象

| 対象 | CPU | 最低バージョン（案） | 備考 |
| --- | --- | --- | --- |
| iOS / iPadOS（1 本のユニバーサルアプリ） | arm64 | 27 | macOS 27 と同じ世代にそろえる案。下げる場合は API の利用可否を再確認 |
| Android（スマートフォン・タブレット） | arm64-v8a（実機）、x86_64（エミュレーター） | API 29（Android 10）以上 | スコープ付きストレージ以降に限定して権限設計を単純にする。armeabi-v7a は対象外 |

## 1. デスクトップ版との大きな違い

| 項目 | デスクトップ（現状） | モバイル |
| --- | --- | --- |
| ファイルの単位 | ファイルパス（`dart:io` の `File`） | iOS はセキュリティスコープ付き URL（パスとしても読めるが期限つき）、Android は `content://` URI（パスとして読めない） |
| 前後画像 | 親フォルダーを一覧 | iOS はフォルダー許可を bookmark で記憶（macOS と同じ考え方）。Android は SAF のフォルダー（ツリー）許可を永続化 |
| ウィンドウ | `window_manager` で大きさ・位置を記憶 | なし。画面の向き・分割表示・Stage Manager で幅が変わる |
| 入力 | マウス・トラックパッド・←/→ キー | タッチ（スワイプ、ピンチ、ダブルタップ）。iPad・Android タブレットはキーボードとポインターも |
| 開き方 | ダイアログ、ドラッグ＆ドロップ | ファイル選択（ファイル App / ドキュメントピッカー）、iPad とタブレットではドラッグ＆ドロップ |
| 終了 | 終了要求のときに設定を保存 | 終了の通知は来ない。バックグラウンドに移るときに保存する |
| メモリー | 余裕がある前提 | 上限が低く、超えると OS に強制終了される |
| ネイティブライブラリ | 実行ファイルの隣・バンドル内 | iOS は framework に入れる必要がある。Android は ABI ごとの `.so` と 16 KB ページ対応 |

## 2. 機能ごとの対応表

| macOS 版の機能 | iOS / iPadOS | Android |
| --- | --- | --- |
| ファイルを開く | `UIDocumentPickerViewController`（コピーせず元ファイルを開く設定）を独自チャネルで呼ぶ（§3.2） | `ACTION_OPEN_DOCUMENT`（SAF）を独自チャネルで呼ぶ（§3.3） |
| ドラッグ＆ドロップで開く | iPad（と iPhone のアプリ間ドロップ）で対応。`desktop_drop` はモバイル非対応のため、ドロップ部分を別パッケージ（`super_drag_and_drop` 等）かネイティブで実装 | タブレットの分割表示などからのドロップに対応。受け取るのは `content://` URI |
| 前後の画像へ移動 | 未許可フォルダーでは自動でフォルダーピッカーを出し、bookmark で記憶（macOS と同じ流れ） | 未許可フォルダーでは自動で `ACTION_OPEN_DOCUMENT_TREE` を出し、永続権限で記憶 |
| ←/→ キー | iPad のハードウェアキーボードで同じ | 物理キーボードで同じ |
| 前後移動のタッチ操作 | 拡大していないときの左右スワイプ | 同左 |
| 拡大・移動 | `InteractiveViewer`（既存）のピンチ。ダブルタップで拡大／元に戻す | 同左 |
| JPEG/PNG/GIF/WebP/BMP | Flutter 標準 | Flutter 標準 |
| HEIC/HEIF | Flutter 標準（表示保証なし、macOS と同じ扱い） | Flutter 標準（Android の ImageDecoder 経由で表示できる見込み。保証はしない） |
| TIFF / EPS（埋め込み TIFF） | ImageIO（macOS の Swift 実装を共有） | Rust のデコーダー（§4） |
| PSD（統合画像） | ImageIO（macOS と同じ） | Rust（Windows/Linux 用に決定済みの PSD デコーダーを共有） |
| DNG/NEF（埋め込み JPEG） | Dart（共通） | Dart（共通。読み取りは §3.4 の抽象化経由） |
| EXIF | Dart（共通） | Dart（共通） |
| C2PA オフライン検証 | Rust を framework として同梱（§5） | Rust の `.so` を ABI ごとに同梱（§5） |
| C2PA オンライン検証（明示操作時のみ） | 同上。証明書検証は OS の仕組みを使う（§5.3） | 同上（§5.3） |
| インスペクター | 幅が広いとき（iPad 横向きなど）は右側、狭いときは下側（既存の 650 px 切り替えを使う）。iPhone はボトムシートに変える | 同左 |
| テーマ（システム／ライト／ダーク） | 同じ | 同じ |
| 日本語・英語 | 同じ | 同じ |
| ウィンドウの大きさ・位置の記憶 | 対象外（OS が管理） | 対象外 |
| 元ファイルは読み取り専用 | 読み取りのみのアクセスで開く | 読み取り（`"r"`）のみで開く |

## 3. ファイルアクセスと前後画像

モバイル対応で最も大きな変更です。

### 3.1 共通の方針

現在の Dart コードは「ファイル＝パス」を前提に、`File(path).stat()`、`File(path).openRead()`、`RandomAccessFile`（RAW の範囲読み取り）、`Directory(...).list()` を直接使っています。Android の `content://` URI はこれらで読めないため、読み取りと一覧を抽象化します（§3.4）。

フォルダー許可の流れ（未許可のフォルダーで自動的に許可画面を出し、許可を記憶し、上位フォルダーの許可で配下も有効にする）は macOS の設計をそのまま使います。[DESIGN_WINDOWS_LINUX.md](DESIGN_WINDOWS_LINUX.md) §3.1 の `FolderAccessBackend` に iOS 用・Android 用の実装を追加します。

### 3.2 iOS / iPadOS

- **開く**: `file_selector` の iOS 実装はファイルをアプリ内にコピーして渡すため、元のフォルダーとの関係が失われ、前後移動ができません。`UIDocumentPickerViewController(forOpeningContentTypes:asCopy: false)` を独自チャネルで呼び、元ファイルのセキュリティスコープ付き URL を受け取ります。
- **フォルダー許可**: フォルダー用ピッカー（`UTType.folder`）で許可を得て、bookmark を `UserDefaults` に保存します。iOS には `withSecurityScope` オプションがないため、通常の bookmark を保存し、復元時に `startAccessingSecurityScopedResource()` を呼びます。macOS の `FolderAccess`（Swift）とほぼ同じ処理なので、`#if os(iOS)` で分けた共通ファイルにします。
- **アクセスの期間**: 表示中のファイルとそのフォルダーは、非同期のプレビュー・EXIF・C2PA の処理が終わるまでスコープを開いたままにします。別のファイルに移ったときと、そのフォルダーを使わなくなったときに閉じます。
- **パスでの読み取り**: スコープを開いている間は、ローカルと iCloud Drive のファイルは `dart:io` のパスで読める見込みです（要検証）。サードパーティーのファイルプロバイダー（Google Drive 等）では `NSFileCoordinator` を通さないと読めない場合があるため、そのときは §3.4 のネイティブ読み取りに切り替えます。
- **iCloud のダウンロードされていないファイル**: 前後のプリフェッチで勝手にダウンロードが始まらないよう、`ubiquitousItemDownloadingStatus` を見て、ダウンロード済みでないファイルはプリフェッチしません（Windows の OneDrive 対策と同じ考え方）。
- **写真ライブラリ**: macOS 版は写真ライブラリを扱わないため、今回は対象外とします。将来入れる場合、PHPicker は互換形式に変換したデータを返すことがあり、C2PA 検証が誤って「改変あり」になるため、元データ（`.current` の表現）を要求する必要があります。

### 3.3 Android

- **開く**: `ACTION_OPEN_DOCUMENT`（MIME `image/*` と各拡張子に対応する型）で `content://` URI を受け取ります。
- **フォルダー許可**: `ACTION_OPEN_DOCUMENT_TREE` でツリー URI を受け取り、`takePersistableUriPermission`（読み取りのみ）で再起動後も使えるようにします。初期位置は `EXTRA_INITIAL_URI` で開いたファイルの場所を指定します。永続権限の数には上限があるため、古い許可から手放す処理を入れます。
- **ファイルがフォルダーに含まれるかの判定**（デスクトップの `folderCovers` に当たるもの）: `DocumentsContract.isChildDocument` を使います。対応していないプロバイダーではドキュメント ID の前方一致で判定し、それもできなければ許可画面を出します。
- **一覧**: `DocumentsContract.buildChildDocumentsUriUsingTree` で表示名・MIME・サイズ・更新日時を取得し、表示名で既存の自然順ソートを使います。
- **使わない権限**: `MANAGE_EXTERNAL_STORAGE`（すべてのファイルへのアクセス）は Google Play の審査で認められないため使いません。`READ_MEDIA_IMAGES` と MediaStore も使いません。MediaStore 経由では位置情報が削除されたデータが返ることがあり、そのままでは C2PA 検証で誤って「改変あり」になるためです。将来使う場合は `ACCESS_MEDIA_LOCATION` と `MediaStore.setRequireOriginal` が必須です。

### 3.4 読み取りの抽象化

```dart
/// パスでも content:// URI でも同じに扱う、読み取り専用のファイル。
abstract class ImageSource {
  String get id;            // パスまたは URI。キャッシュのキーと同一性の判定に使う
  String get displayName;   // ソートと表示用のファイル名
  Future<SourceStat> stat();                         // サイズ、更新日時
  Stream<List<int>> openRead();                      // 全体の読み取り（上限つき）
  Future<Uint8List> readRange(int offset, int count); // RAW の範囲読み取り
}

abstract class FolderListing {
  Future<List<ImageSource>> list(); // 対応する拡張子だけ
}
```

- デスクトップと iOS（パスで読める場合）は `FileImageSource`（今の `File` を包むだけ）。
- Android と iOS の例外的なケースは `NativeImageSource`。Pigeon で型つきのチャネルを作り、ネイティブ側で `ParcelFileDescriptor`（Android）／`NSFileCoordinator`（iOS）を使って範囲読み取りします。一度に渡すのは最大数 MiB の塊にし、大きなファイルを丸ごとチャネルに載せないようにします。
- `DirectoryNavigation` はパスの文字列ではなく `ImageSource` を並べるように変え、ソートは `displayName` で行います。
- プリフェッチ中にファイルが変わったかどうかの判定（今は `stat` の前後比較）は `SourceStat` の比較に置き換えます。
- この変更はデスクトップの動作を変えない形で入れ、既存の Flutter テストで確認します。

## 4. 画像デコード

- **iOS/iPadOS**: macOS の `musha_viewer/image_preview`（ImageIO で TIFF/PSD/EPS を最大 4000 万画素に縮小して PNG にする）を、そのまま iOS にも組み込みます。Swift のコードは macOS と共有します。
- **Android**: OS の標準デコーダーは TIFF と PSD を読めません。Windows/Linux 用に決まった Rust の PSD デコーダーに TIFF（`tiff` クレート等）を加えた Rust のデコーダーを使います。入出力の形（バイト列を入れて PNG を返す、64 MiB 上限）は他の OS と同じにします。
- **画素数の上限**: 4000 万画素を RGBA で展開すると約 160 MB になります。古い iPhone や RAM の少ない Android では強制終了される恐れがあるため、モバイルでは上限を OS の空きメモリーに合わせて下げられるようにします（初期値は実機で測って決める。要検証）。前後プリフェッチのキャッシュ（2 枚、32 MiB）はそのままにし、メモリー不足の通知（iOS の memory warning、Android の `onTrimMemory`）を受けたら空にします。
- **RAW**: 埋め込み JPEG の抽出は Dart なので共通です。元ファイルの読み取り（上限 256 MiB）は、モバイルでは実機のメモリーで問題ないかを確認します。

## 5. C2PA ネイティブライブラリ

### 5.1 iOS / iPadOS

- Rust のターゲット: `aarch64-apple-ios`（実機）、`aarch64-apple-ios-sim`（Apple シリコン Mac のシミュレーター）。
- App Store では単体の `.dylib` を同梱できないため、`staticlib` を Runner にリンクして `DynamicLibrary.process()` で探すか、動的 framework を XCFramework にまとめて同梱します。ビルドの単純さから **staticlib を推奨**します。リンク時に未使用として削られないよう、公開関数を明示的に残す設定（`-force_load` または参照用のスタブ）を入れます。
- `lib/c2pa.dart` のライブラリの場所を決める関数（DESIGN_WINDOWS_LINUX.md §5.2）に iOS（`DynamicLibrary.process()`）と Android（`libmusha_c2pa.so`）を加えます。

### 5.2 Android

- Rust のターゲット: `aarch64-linux-android`、`x86_64-linux-android`。`cargo-ndk` でビルドし、`android/app/src/main/jniLibs/<ABI>/libmusha_c2pa.so` に置きます。Gradle のタスクから呼び、`--locked` を付けます。
- Google Play は 16 KB のメモリーページへの対応を求めているため、リンカーに `-Wl,-z,max-page-size=16384` を指定し、CI で `.so` の配置を確認します。
- `ring` は Android NDK でビルドできる想定です（要検証）。

### 5.3 オンライン検証の証明書

今の `reqwest` の `rustls-tls-native-roots` は、iOS と Android の OS の証明書ストアを読む仕組みとしては使えない見込みです（要検証）。モバイルでは次のどちらかにします。

- **推奨**: `rustls-platform-verifier` に切り替え、OS の証明書検証を使う。Android では起動時に JNI で `Context` を渡す初期化が必要です。
- **代替**: `webpki-roots`（Mozilla のルート証明書を同梱）を使う。社内の独自証明書には対応しません。

既定はオフラインで、オンラインはユーザーの明示操作のときだけ通信する点は変えません。Android は `INTERNET` 権限を宣言します（iOS は宣言不要）。

### 5.4 将来の統一案

Flutter の native assets（`hook/build.dart` から cargo を呼ぶ仕組み）を使うと、5 つの OS の Rust ビルドと同梱を 1 か所にまとめられます。macOS の既存の手順を v0.3.0 の途中で変えるのは避け、v0.4.0 の準備の中で試してから採否を決めます。

## 6. 画面と操作

- **配置**: 既存のレイアウトは幅 650 px 未満でインスペクターを下に回すので、これを基本にします。iPhone と小さい Android 端末では、インスペクターをボトムシート（引き上げて全体を見る）に変えます。iPad 横向きと大きいタブレットは今のデスクトップと同じ右側配置です。
- **インスペクターの幅**: ドラッグで幅を変える操作はポインター前提なので、タッチでは掴める幅の取っ手を付けます。
- **前後移動**: 拡大していないときの左右スワイプ。拡大中は `InteractiveViewer` の移動を優先します。前後ボタンも画面に残します。
- **ダブルタップ**: 拡大と元に戻すの切り替え。
- **画面の向き**: 縦横どちらにも対応します。iPad の分割表示と Stage Manager に対応するには全方向への対応が必要なので、固定しません。
- **安全領域**: ノッチやホームインジケーターを避けるため `SafeArea` を使います。Android 15 以降の端から端までの表示にも合わせます。
- **iPad のキーボードとポインター**: ←/→ キーの処理は既存のまま動きます。ポインターのホバー表示は既存の `MouseRegion` がそのまま使えます。
- **アクセシビリティ**: VoiceOver・TalkBack 用に、ボタンと前後移動に読み上げラベルを付けます。

## 7. 起動・終了・設定

- `main()` は `window_manager` と `screen_retriever` を無条件に初期化しています。モバイルではプラグインがないので、デスクトップのときだけ呼ぶように分けます（今は例外を捕まえて警告を出すため、モバイルでは毎回警告が出てしまう）。
- 設定の保存先は `path_provider` の `getApplicationSupportDirectory()`（既存のフォールバック）を使います。ウィンドウの大きさ・位置の項目はモバイルでは読み書きしません。インスペクターとテーマの設定は共通です。
- モバイルには終了要求の通知がないため、`AppLifecycleState.paused` / `hidden` になったときに設定を書き出します。
- バックグラウンドで OS に終了されても、次回起動時は空の画面から始めます（macOS 版も最後のファイルを復元しないため同じ動作）。

## 8. ビルドと CI

| | iOS / iPadOS | Android |
| --- | --- | --- |
| ランナー | 既存の macOS 用と同じ `xcode-27` | `ubuntu-24.04` |
| ツール | Flutter 3.47.4、Rust 1.99.1（iOS ターゲット追加）、Xcode 27 | Flutter 3.47.4、Rust 1.99.1（Android ターゲット追加）、Android SDK・NDK（バージョンを固定）、`cargo-ndk`、JDK 17 |
| ビルド | `flutter build ios --release --no-codesign`（v0.3.0 は署名なしでビルドの確認だけ） | `flutter build apk --release --split-per-abi`。v0.4.0 からは `flutter build appbundle` |
| テスト | `flutter test`（共通）、シミュレーターでの起動確認、`cargo test` を iOS ターゲット向けにビルド | `flutter test`、エミュレーター（x86_64）での起動確認、`.so` の 16 KB 配置の確認 |

- `flutter create --platforms=ios,android .` で `ios/` と `android/` を作り、生成物の差分を確認してからコミットします。
- アプリ ID は、Apple のユニバーサル購入（macOS 版と iOS 版を同じ購入として扱う）を使う場合、macOS と iOS で同じ Bundle ID にする必要があります。[DESIGN_WINDOWS_LINUX.md](DESIGN_WINDOWS_LINUX.md) の未決事項「アプリ ID の統一」と合わせて決めます。

## 9. テスト・受け入れ

### 9.1 自動テスト

- `ImageSource` の抽象化（§3.4）で、デスクトップの既存テストが同じ結果になること。
- Android のツリー判定（`isChildDocument` が使えないプロバイダーを含む）、iOS の bookmark 復元は、ネイティブ側の単体テスト（XCTest、JUnit）で確認します。
- C2PA 統合テスト（署名済み・改変済み）を iOS シミュレーターと Android エミュレーターで実行します。

### 9.2 実機確認

- iPhone と iPad（それぞれ 1 台以上、RAM の少ない機種を含む）、Android のスマートフォンとタブレット（それぞれ 1 台以上）。
- 開く: ファイル App／SAF のピッカー、キャンセル、iCloud Drive・Google Drive 等のプロバイダー、日本語のファイル名。
- 前後移動: 許可画面の自動表示、再起動後の許可の保持、上位フォルダーの許可で配下も有効になること、許可の取り消し。
- 表示: 各形式、40 MP 超の画像、大きな RAW を連続で切り替えたときのメモリー。
- C2PA: 機内モードでオフライン検証、オンライン検証、改変ファイル。
- 元ファイルのハッシュが操作の前後で変わらないこと。
- 画面: 縦横の回転、iPad の分割表示・Stage Manager、Android の分割表示、ダークモード、VoiceOver／TalkBack。

## 10. 実装の段階

| 段階 | 内容 | 依存 |
| --- | --- | --- |
| M1. 共通部の整理 | `ImageSource` の抽象化、デスクトップ専用処理（ウィンドウ）の分離、ライフサイクルでの設定保存 | DESIGN_WINDOWS_LINUX の段階 A と一緒に進められる |
| M2. iOS/iPadOS | `ios/` の作成、ドキュメントピッカーとフォルダー許可（Swift を macOS と共有）、ImageIO デコード、C2PA の staticlib | M1 |
| M3. Android | `android/` の作成、SAF のチャネル（Pigeon）、Rust の TIFF/PSD デコーダー、C2PA の `.so` | M1、Rust の PSD デコーダー（Windows/Linux の段階 D） |
| M4. 画面 | ボトムシート、スワイプ、ダブルタップ、安全領域、アクセシビリティ | M1 |
| M5. ドラッグ＆ドロップ | iPad・Android タブレットのドロップ | M2、M3 |
| M6. CI | iOS・Android のビルドとテストのワークフロー | M2、M3 |
| M7. ストア準備（v0.4.0） | [PLATFORM_RELEASE_PLAN.md](PLATFORM_RELEASE_PLAN.md) のストア要件 | M6 |

## 11. 未決事項

1. **最低バージョン**: iOS/iPadOS 27、Android API 29 でよいか。
2. **v0.3.0 での iOS の扱い**: App Store・TestFlight を使わないと一般向けに配れないため、v0.3.0 では CI でのビルド確認と開発者の端末へのインストールまでとする案（[PLATFORM_RELEASE_PLAN.md](PLATFORM_RELEASE_PLAN.md)）。
3. **オンライン検証の証明書**（§5.3）: `rustls-platform-verifier` に切り替えるか。デスクトップもそろえて切り替えるか。
4. **アプリ ID**: macOS と iOS で同じ Bundle ID にしてユニバーサル購入にするか。
