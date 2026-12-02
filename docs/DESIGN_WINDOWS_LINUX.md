# Windows 11・Ubuntu 26.04 対応 設計

## 0. この文書について

- 対象ブランチ: `release/0.3.0`（作成時点の HEAD は `main` と同じ `f2d63e5`）。2026-12-02 作成。
- 位置づけ: 実装前の設計。対応を約束する文書でも、試験結果の報告でもありません。数値や OS の挙動のうち実機で確かめていないものは「要検証」と書いています。
- 方針: 既存の Dart/Flutter と Rust（C2PA）の構成をそのまま Windows・Linux に広げます。機能は現在の macOS 版と同じにし、新しい機能は足しません。
- 関連文書: [プラットフォーム拡張の検討](PLATFORM_EXPANSION.md)（対象 OS の優先度と受け入れ条件の一般論）、[C2PA ビルド](C2PA_BUILD.md)、[設定と対応 OS](SETTINGS_AND_PLATFORMS.md)、[アーキテクチャー](ARCHITECTURE.md)。

### 対象

| 対象 | CPU | 最低バージョン（案） | 備考 |
| --- | --- | --- | --- |
| Windows 11 | x64 | 23H2 以降 | ARM64 は対象外（Flutter・プラグイン・Rust の ARM64 確認が別途必要。PLATFORM_EXPANSION の優先度 5 のまま） |
| Ubuntu 26.04 LTS | x86-64 (amd64) | 26.04 | GNOME の Wayland セッションを前提にする。ARM64 は対象外 |

## 1. 現状の構成（調査結果）

| 層 | 実装 | OS 依存 |
| --- | --- | --- |
| UI・状態 | `lib/main.dart`, `lib/viewer_controller.dart` | なし（Flutter 共通）。`Platform.isMacOS` 分岐が数か所 |
| 前後画像の一覧 | `lib/directory_navigation.dart`（`Directory.list`、自然順ソート、隣接プリフェッチ） | なし |
| フォルダー許可 | `lib/folder_access.dart` + `macos/Runner/MainFlutterWindow.swift`（NSOpenPanel と security-scoped bookmark） | **macOS 専用**。他 OS は `file_selector` の `getDirectoryPath` に分岐済み |
| RAW（DNG/NEF） | `lib/raw_preview.dart`（埋め込み JPEG を Dart で抽出） | なし |
| EXIF | `exif` パッケージ（Dart） | なし |
| TIFF/PSD/EPS の表示 | `musha_viewer/image_preview` MethodChannel → macOS ImageIO（Swift） | **macOS 専用**。他 OS では `platformPreview` が null を返し、Flutter 標準デコーダーに落ちる |
| C2PA 検証 | `native/c2pa`（Rust cdylib, c2pa 0.91.10, ring, rustls + native roots）を `dart:ffi` で読み込み | ライブラリの場所が OS ごと。`lib/c2pa.dart` は macOS 以外を Linux の `.so` とみなしている |
| ウィンドウ | `window_manager`, `screen_retriever` | プラグインは Windows/Linux 対応。Wayland では位置の取得・指定が効かない |
| ドラッグ＆ドロップ | `desktop_drop` | Windows/Linux 対応。macOS のみ bookmark でスコープを開始 |
| 設定 | `lib/settings.dart`（JSON、一時ファイル＋rename） | 保存先は Linux（XDG）と Windows（LOCALAPPDATA）の分岐が実装済み |
| ランナー | `macos/`、`linux/`（開発用。C2PA の `.so` を CMake でビルド・同梱済み） | `windows/` は**未作成** |
| CI・配布 | `.github/workflows/macos-build.yml`, `macos-release.yml` | macOS のみ |

コードの大半は OS に依存しないため、作業の中心は「ランナー」「ネイティブ部品（画像デコード・C2PA の読み込み）」「権限モデル」「ビルド・配布」の 4 点です。

## 2. 機能ごとの対応表

| macOS 版の機能 | macOS（現状） | Windows 11 | Ubuntu 26.04 |
| --- | --- | --- | --- |
| ファイルを開く（ダイアログ） | `file_selector`（NSOpenPanel） | `file_selector`（IFileOpenDialog）そのまま | `file_selector`（GtkFileChooserNative。サンドボックス配布時は XDG ポータル経由）そのまま |
| ドラッグ＆ドロップで開く | `desktop_drop` + bookmark | `desktop_drop` そのまま（bookmark 処理は不要） | 同左 |
| 前後の画像へ移動（←/→） | フォルダー許可を bookmark で記憶 | 許可不要で直接一覧（§3） | deb/tar 配布は許可不要。Snap/Flatpak ではポータルでフォルダー許可（§3） |
| JPEG/PNG/GIF/WebP/BMP | Flutter 標準 | 同左 | 同左 |
| HEIC/HEIF | Flutter 標準（表示保証なし） | 同左（表示保証なし） | 同左（表示保証なし） |
| TIFF | ImageIO | WIC（§4） | GdkPixbuf（§4） |
| PSD（統合画像） | ImageIO | Rust の PSD デコーダー（§4） | 同左 |
| EPS（埋め込み TIFF プレビュー） | Dart で TIFF を抽出 → ImageIO | Dart で抽出 → WIC | Dart で抽出 → GdkPixbuf |
| DNG/NEF（埋め込み JPEG） | Dart | 同左 | 同左 |
| EXIF 表示 | Dart | 同左 | 同左 |
| C2PA オフライン検証 | `libmusha_c2pa.dylib` | `musha_c2pa.dll`（§5） | `libmusha_c2pa.so`（既存） |
| C2PA オンライン検証（明示操作時のみ） | 同上 + ネットワーク | 同上。証明書は Windows 証明書ストア | 同上。証明書は `/etc/ssl/certs` |
| ウィンドウの大きさ・位置・最大化の記憶 | `window_manager` | 同左 | 大きさ・最大化のみ。Wayland では位置を復元しない（§6） |
| インスペクターの幅・表示、テーマ | 設定 JSON | 同左（保存先 `%LOCALAPPDATA%\musha-viewer`） | 同左（保存先 `$XDG_CONFIG_HOME/musha-viewer`） |
| 日本語・英語表示 | OS のロケール | 同左 | 同左 |
| 元ファイルは読み取り専用で開く | Sandbox の read-only 権限 | アプリ側で読み取り専用で開く（OS による強制なし） | 同左（Snap/Flatpak では `:ro` 指定で強制） |

## 3. ファイルアクセスと前後画像

### 3.1 共通化の方針

前後画像の一覧（`DirectoryNavigation.fromDirectory`）と、一覧できないときの「許可が必要」状態（`directoryNeedsPermission`）はそのまま使います。OS ごとに変わるのは「一覧できないときに何をするか」だけなので、`FolderAccess` を次の形に整理します。

```dart
abstract class FolderAccessBackend {
  Future<void> restore();                       // 起動時の再有効化
  Future<String?> request(String? initialDirectory, {String? message, String? prompt});
  bool get persistsGrants;                      // 許可を記憶するか
}
// MacFolderAccess（既存の MethodChannel）、DesktopFolderAccess（getDirectoryPath）、
// PortalFolderAccess（Linux サンドボックス配布用・後段）を Platform と実行環境で選ぶ。
```

UI 側（`_requestFolderIfNeeded`）は変更しません。

### 3.2 Windows 11

- 通常のデスクトップアプリ（zip 配布、MSIX の full trust 配布とも）にはサンドボックスがなく、開いたファイルの親フォルダーをそのまま一覧できます。フォルダー許可の画面は原則出ません。
- 一覧に失敗するのは ACL で拒否された場合などに限られます。そのときは現状の他 OS 向け分岐と同じく `getDirectoryPath` で別フォルダーを選ばせるだけにし、許可の記憶はしません（記憶する仕組みが OS にないため。必要もない）。
- パスの扱いで直す点:
  - `folderCovers` は大文字小文字を区別して前方一致している。Windows では `C:\Photos` と `c:\photos` を同じとみなす必要があるため、比較前に小文字化（Windows のみ）する。
  - `\\?\` 付きの長いパス、UNC パス（`\\server\share\...`）、ドライブ直下（`D:\`）を単体テストに追加する。
  - `viewer_controller.dart` のファイル名取得は `Platform.pathSeparator` で分割しており、`/` 区切りで渡されたパス（ドロップ時など）で崩れる可能性がある。`directory_navigation.dart` の `_basename`（`/` と `\` の両方で分割）に寄せる。
- OneDrive のオンデマンドファイル（クラウドのみのプレースホルダー）: 隣接画像のプリフェッチで読み込むと、ユーザーが開いていないファイルのダウンロードが始まる。Win32 の `GetFileAttributesW` で `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS` / `FILE_ATTRIBUTE_OFFLINE` を見て、該当ファイルはプリフェッチしない（開いたときだけ読む）。判定は §4 と同じネイティブチャネルに `isCloudPlaceholder` として追加する。
- ネットワークドライブは一覧に時間がかかる。現状の一覧は非同期なので UI は止まらないが、要検証項目に入れる。

### 3.3 Ubuntu 26.04

- deb・tar.gz 配布（最初の段階）: 通常のプロセスなので Windows と同じく直接一覧でき、許可画面は出ません。
- Snap（strict confinement）・Flatpak 配布（後段）: macOS の Sandbox と同じ問題が起きます。ファイル選択やドロップで渡されるのはドキュメントポータルのパス（`/run/user/<uid>/doc/<id>/<ファイル名>`）で、その親フォルダーには開いたファイルしかありません。
  - 対策: 開いたパスがドキュメントポータル配下なら `PortalFolderAccess` を使い、XDG FileChooser ポータルのフォルダー選択で元のフォルダーを選ばせる。返ってくるフォルダーもポータル配下のパスになるため、ファイル名で現在の画像と対応づける。
  - 許可の記憶: ポータルの許可はアプリ ID ごとにドキュメントストアに残る想定だが、再起動後も同じパスで使えるかは**要検証**。使えない場合は、許可したフォルダーの一覧を設定に保存し再取得する方式にする。
  - Snap の `home` プラグ、Flatpak の `--filesystem=home:ro` を付ければホーム配下は直接一覧できる。ストア審査で認められる範囲かは配布方法の決定（§8）と合わせて決める。
- 外付けドライブ（`/media/<user>/...`）: deb では問題なし。Snap では `removable-media` プラグ（手動接続）が必要。

## 4. 画像デコード（TIFF・PSD・EPS）

macOS では `musha_viewer/image_preview` チャネルの `decode` が ImageIO で先頭画像を最大 4000 万画素に縮小し PNG で返しています（入出力とも 64 MiB 上限）。Windows・Linux でも**同じチャネル名・同じ入出力・同じ上限**で実装し、Dart 側は `platformPreview` の `Platform.isMacOS` 条件を外すだけにします。

| 形式 | Windows | Linux | 理由 |
| --- | --- | --- | --- |
| TIFF（EPS の埋め込み TIFF を含む） | WIC（`windows/runner` に C++ で実装） | GdkPixbuf（`linux/runner` に C で実装。Ubuntu では libtiff ローダーが標準で入っている） | OS の TIFF 対応範囲（圧縮方式、CMYK、16bit）が macOS に最も近い |
| PSD（統合画像） | Rust（`native/` に PSD デコーダーを追加） | 同左 | WIC・GdkPixbuf とも標準で PSD を読めない |

- WIC: `IWICImagingFactory` → `CreateDecoderFromStream`（メモリーストリーム）→ 先頭フレーム → `IWICBitmapScaler` で縮小 → EXIF の向きは `System.Photo.Orientation` を読んで回転 → PNG エンコーダーで出力。処理は専用スレッドで行い、結果は UI スレッドで返す（macOS の `DispatchQueue` と同じ構造）。
- GdkPixbuf: `GdkPixbufLoader` にバイト列を書き込み、`gdk_pixbuf_apply_embedded_orientation` → `gdk_pixbuf_scale_simple` → `gdk_pixbuf_save_to_buffer("png")`。`GTask` でワーカースレッドに出す。
- PSD（**決定 2026-12-02: Rust で対応**）: Rust の `psd` クレート等で「統合画像（Image Data セクション）」のみを読む。レイヤー合成はしない（ImageIO も統合画像を使う）。クレートの選定・ライセンス・不正ファイルへの耐性を実装前に確認し、`collect-native-licenses.py` の対象に加える。C2PA と同じ `cdylib` に関数を足すか別ライブラリにするかは、ビルドを 1 本にできる前者を推奨。
- HEIC/HEIF は macOS でも Flutter 標準デコーダー任せで表示を保証していないため、Windows・Linux でも同じ扱い（保証なし）にします。WIC（Microsoft の HEIF 拡張）や libheif での対応は将来の拡張候補とし、この設計の範囲外とします。

## 5. C2PA ネイティブライブラリ

### 5.1 ビルド

| | Windows | Linux |
| --- | --- | --- |
| Rust ターゲット | `x86_64-pc-windows-msvc` | `x86_64-unknown-linux-gnu`（既存） |
| 成果物 | `musha_c2pa.dll` | `libmusha_c2pa.so`（既存） |
| 必要な道具 | Rust 1.96 以上（CI は macOS と同じ 1.99.1）、Visual Studio 2022 Build Tools（MSVC, Windows SDK）。`ring` は MSVC 環境ではアセンブラーの追加導入不要の想定（要検証） | 既存どおり（build-essential, clang, cmake, pkg-config, libgtk-3-dev） |
| 呼び出し元 | `windows/CMakeLists.txt` に `add_custom_target(c2pa_native ...)` を足し、`cargo build --locked --release --target x86_64-pc-windows-msvc` を直接実行 | `linux/CMakeLists.txt` の既存の仕組み |
| 配置 | 実行ファイルと同じフォルダー（`musha_viewer.exe` の隣） | バンドルの `lib/` |

`scripts/build-c2pa.sh` は POSIX シェル前提なので Windows では使いません。CMake から cargo を直接呼ぶ形にし、`--locked` と出力先（`native/c2pa/target/x86_64-pc-windows-msvc/release/`）を固定します。

### 5.2 Dart 側の読み込み

`lib/c2pa.dart` のライブラリパス決定を関数に切り出し、OS ごとに分けます。

```dart
String defaultC2paLibraryPath() {
  final exe = File(Platform.resolvedExecutable);
  if (Platform.isMacOS) return '${exe.parent.parent.path}/Frameworks/libmusha_c2pa.dylib';
  if (Platform.isWindows) return '${exe.parent.path}\\musha_c2pa.dll';
  return '${exe.parent.path}/lib/libmusha_c2pa.so';
}
```

`dart:ffi` の型（`IntPtr` など）と関数シグネチャはそのまま使えます。MSVC の DLL 公開で `#[no_mangle] pub extern "C"` の名前が変わらないことを確認するテストを CI に入れます。

### 5.3 オンライン検証

- 既存どおり明示操作時のみ通信し、既定はオフライン。
- `reqwest` の `rustls-tls-native-roots` は Windows では証明書ストア（`schannel` 経由で読み取り）、Linux では `/etc/ssl/certs` を使う。社内プロキシ環境での動作は要検証。
- Snap・Flatpak 配布時はネットワーク権限（`network` プラグ、`--share=network`）が必要。macOS の `network.client` と同じ扱い。

## 6. ウィンドウ・設定・入力

- **ウィンドウ位置**: Wayland ではアプリがウィンドウ位置を取得・指定できない。Linux で `WAYLAND_DISPLAY` がある場合は位置（`x`, `y`）を保存も復元もせず、大きさと最大化だけを使う。既存の画面外補正（`screen_retriever`）は X11・Windows でのみ有効にする。Ubuntu 26.04 で X11 セッションを選べるかは要検証で、選べる場合は X11 でも位置復元を確認する。
- **終了処理**: `window_manager.setPreventClose(true)` と `onWindowClose` で設定を書き出してから閉じる流れは Windows・Linux でも同じ。Windows のシャットダウン時（`WM_QUERYENDSESSION`）に保存されるかは要検証。
- **設定ファイル**: 保存先の分岐は実装済み。一時ファイルからの `rename` は Windows では既存ファイルの置き換えになる。ウイルス対策ソフトがファイルを開いている間に失敗することがあるため、失敗時は 1 回だけ再試行し、それでも失敗したら既存の「書き込み不可」警告を出す。MSIX 配布時は `%LOCALAPPDATA%` がパッケージ専用の場所にリダイレクトされ、アンインストールで消える（仕様として README に記載）。
- **テーマ**: `ThemeMode.system` は Windows のアプリモード、Linux では GTK/ポータルの `color-scheme` に従う。Ubuntu のダーク設定で切り替わるかは要検証。
- **キー操作**: ←/→ の移動のみで、Command キーのショートカットはないため変更不要。
- **タイトルバー**: Windows は標準、Linux は既存ランナーのヘッダーバー（GNOME）。
- **HiDPI**: Windows の 125%・150%・200%、Ubuntu の分数スケーリング（125% など）でぼやけや画像の実寸表示を確認する。
- **アプリ ID・名前**: Linux は `org.musha.musha_viewer`（既存）、Windows は実行ファイル `musha_viewer.exe`、表示名「musha-viewer」。macOS の `org.musha.mushaViewer` と揃えるかは配布前に決める（§9）。

## 7. ビルドと CI

### 7.1 ランナーの追加

- `flutter create --platforms=windows .` で `windows/` を生成し、`windows/runner/` に画像デコード（§4）と、必要なら OneDrive 判定のチャネルを追加する。生成物は差分を確認してからコミットする。
- `.metadata` に windows を追加。`pubspec.lock` はプラグインの Windows 実装が増えるため更新する（`--enforce-lockfile` を使うので、更新はこのブランチでまとめて行う）。

### 7.2 ワークフロー

macOS と同じ Flutter 3.47.4・Rust 1.99.1 に固定します。

| ワークフロー | ランナー | 内容 |
| --- | --- | --- |
| `windows-build.yml` | `windows-2025`（x64） | `flutter pub get --enforce-lockfile` → `flutter analyze` → `cargo test --locked` → `flutter build windows --release` → `flutter test` → DLL と exe の存在・アーキテクチャー確認 → zip を Artifact に保存 |
| `linux-build.yml` | `ubuntu-24.04` ホスト上の `ubuntu:26.04` コンテナー | GitHub の Ubuntu 26.04 ホストランナーが使えるかは要確認。使えるまではコンテナーで 26.04 の glibc・GTK に合わせてビルドする。Xvfb で `flutter test` と起動確認 |
| `*-release.yml` | 同上 | macOS と同じく Release 公開時にタグとバージョンを検証し、アセットを添付 |

- 既存の `macos-build.yml` は `push: branches: [release/0.2.0]` のままなので、3 OS とも `release/**` に揃える。
- アセット名は PR #5 の `musha-viewer-macos-arm64.zip` に合わせ、`musha-viewer-windows-x64.zip`、`musha-viewer-linux-x64.tar.gz`、`musha-viewer_<version>_amd64.deb` とする。
- 開発用コンテナー（`.devcontainer/Dockerfile`、Debian trixie）は今のまま使い、リリースビルドだけを Ubuntu 26.04 で行う。

## 8. 配布形式

**決定（2026-12-02）**: v0.3.0 は段階 1（Windows は zip、Ubuntu は deb と tar.gz を GitHub Release に添付）で、ストア配布はしない。v0.4.0 で段階 2（Microsoft Store・Snap Store）に対応する。全 OS のリリース方針は [PLATFORM_RELEASE_PLAN.md](PLATFORM_RELEASE_PLAN.md) を参照。

macOS が App Store 前提であることを踏まえ、段階を分けます。

| 段階 | Windows | Ubuntu |
| --- | --- | --- |
| 1（v0.3.0） | GitHub Release に zip（展開して実行）。未署名だと SmartScreen の警告が出る | GitHub Release に tar.gz と deb |
| 2（v0.4.0） | Microsoft Store（MSIX、full trust）。ストア側で署名されるため SmartScreen 警告なし。`msix` パッケージで生成 | Snap Store（strict confinement）。§3.3 のポータル対応が前提 |
| 任意 | Azure Trusted Signing 等でのコード署名（zip/MSIX のサイドロード用） | Flathub |

- 段階 1 はファイルアクセスの制約がなく、§3 の追加実装がほぼ不要なので最初に向いています。
- Microsoft Store の MSIX（full trust）はファイルアクセスが通常のアプリと同じなので、Windows は段階 2 でも権限設計を変えずに済みます。
- Snap/Flatpak は macOS の Sandbox と同種の制約があるため、Linux でストア配布を目指す場合は §3.3 の実装と実機確認が必要です。

## 9. ライセンス・告知

- Windows 用 DLL は依存クレートが変わる（`windows-sys`、`schannel` など）。`scripts/collect-native-licenses.py` を Windows ターゲットでも実行し、`THIRD_PARTY_NOTICES.md` を OS 別に分けるか和集合にする。
- PSD デコーダーを追加する場合はそのクレートも対象にする。
- Flutter Windows/Linux エンジンと各プラグインの告知を配布物に含める（Flutter の `LicenseRegistry` 表示で足りるか確認）。

## 10. テスト・受け入れ

### 10.1 自動テスト

- 既存の `flutter test` を Windows と Linux で実行する。`test/widget_test.dart` と `lib/main.dart`（`ViewerScreen` の設定未指定時の既定値）に `/tmp` 固定のパスがあるため、`Directory.systemTemp` に置き換える。
- 追加する単体テスト: `folderCovers` の Windows パス（大文字小文字、UNC、`\\?\`、ドライブ直下）、ファイル名抽出の区切り文字、C2PA ライブラリパスの OS 分岐、Wayland 時に位置を保存しないこと。
- C2PA 統合テスト（署名済み・改変済みフィクスチャ）を Windows でも実行し、DLL 経由で同じ結果になることを確認する。

### 10.2 実機確認（各 OS）

[PLATFORM_EXPANSION](PLATFORM_EXPANSION.md) の受け入れ条件に加え、以下を確認します。

- 開く: ダイアログ、ドロップ、キャンセル、日本語・絵文字を含むパス、長いパス（Windows）。
- 前後移動: 同じフォルダーの自然順、ネットワークドライブ、OneDrive のプレースホルダー（Windows）、外付けドライブ（Linux）。
- 表示: JPEG/PNG/GIF/WebP/BMP、TIFF（LZW・ZIP・JPEG 圧縮、CMYK、16bit）、PSD、EPS、DNG/NEF の向きと色を macOS 版と並べて比較。
- C2PA: オフライン既定、オンライン検証、ネットワーク切断時、改変ファイル。
- 元ファイルのハッシュが操作の前後で変わらないこと。
- 設定: 再起動後の大きさ・最大化・インスペクター・テーマ、破損 JSON の保持。
- 画面: HiDPI、複数ディスプレイ、Wayland（Ubuntu）。
- 配布物: クリーンな環境（開発ツールなし）での起動、アンインストール。

## 11. 実装の段階

| 段階 | 内容 | 主な変更ファイル |
| --- | --- | --- |
| A. 共通部の整理 | `FolderAccessBackend` の分離、C2PA パス関数、パス処理の修正、テストの `/tmp` 除去 | `lib/folder_access.dart`, `lib/c2pa.dart`, `lib/viewer_controller.dart`, `test/` |
| B. Windows ランナー | `windows/` 生成、C2PA DLL のビルド組み込み、WIC デコード、OneDrive 判定 | `windows/`, `pubspec.lock`, `.metadata` |
| C. Linux の仕上げ | GdkPixbuf デコード、Wayland 時の位置処理、deb/tar の作成スクリプト | `linux/runner/`, `lib/main.dart`, `scripts/` |
| D. PSD | Rust の PSD デコーダー追加 | `native/` |
| E. CI・配布 | ワークフロー追加、アセット名、告知の更新、README の対応 OS 表 | `.github/workflows/`, `THIRD_PARTY_NOTICES.md`, `README.md` |
| F. ストア配布（v0.4.0） | MSIX、Snap とポータル対応 | `pubspec.yaml`（msix 設定）, `snap/`, `lib/folder_access.dart` |

A〜C は互いに独立して進められます。macOS 版の動作は段階 A のリファクタリングで変えないことを、既存テストと macOS CI で確認します。

## 12. 決定事項と未決事項

### 決定事項（2026-12-02）

- **配布形式**（§8）: v0.3.0 は Windows が zip、Ubuntu が deb と tar.gz。v0.4.0 で Microsoft Store・Snap Store に対応する。
- **PSD の扱い**（§4）: Windows・Linux とも Rust で統合画像を読んで表示する（macOS と同機能）。

### 未決事項

1. **アプリ ID・表示名の統一**: Linux の `org.musha.musha_viewer` と macOS の `org.musha.mushaViewer` を揃えるか。v0.4.0 のストア配布前に決める必要がある（iOS/Android も含めた検討は [DESIGN_MOBILE.md](DESIGN_MOBILE.md) §8）。
2. **コード署名**: Windows の zip 配布で署名するか（費用が発生する）。
3. **GitHub の Ubuntu 26.04 ランナー**の提供状況（なければコンテナーでビルド）。
