# Musha Viewer v0.3.1

## English

### Browse photos in one folder

- On macOS, choose **Open With → Musha Viewer** in Finder to open one image. Your default viewer stays unchanged.
- When the folder is accessible, use the filmstrip, arrow keys or horizontal swipes to move between photos. The filmstrip reuses thumbnails to reduce the delay when revisiting a photo. Some files show their names until opened.
- Compare camera, lens, aperture, shutter speed, ISO, focal length and capture time in the inspector when the original file provides these details.
- Full screen starts with the controls hidden. Tap or click the photo to show the exit button in a separate area above the image. Tap again to hide it. Swipe down while the image fits the screen or press Esc to exit. Dragging a zoomed image pans it.

Originals stay read-only. DNG and NEF use embedded JPEG previews. Generating thumbnails does not trigger C2PA checks. Verification defaults to offline. Online checks require an explicit request.

### Downloads

Choose a [release asset](https://github.com/hirofumi-iwasaki/musha-viewer/releases/tag/v0.3.1) for your OS and CPU. Check its SHA-256 against the digest on GitHub. The source archives contain no built apps.

| System | Installation |
| --- | --- |
| macOS 27 or later, Apple Silicon | Extract `musha-viewer-macos-arm64.zip`, open `Musha Viewer.app` and keep the Licenses folder. The app is ad hoc signed and has no notarization. Gatekeeper may block it. See the [Mac guide](MACOS_ARTIFACTS.md). |
| Windows 11, x64 | Extract all of `musha-viewer-windows-x64.zip` and run `Musha Viewer/musha_viewer.exe`. Keep the bundled runtime and data in place. SmartScreen may warn about the unsigned app. |
| Ubuntu 26.04, x64 or ARM64 | Run `sudo apt install ./musha-viewer_0.3.1_amd64.deb` or use the `arm64` filename. Alternatively, extract `musha-viewer-linux-x64.tar.gz` or `musha-viewer-linux-arm64.tar.gz` and run `./musha-viewer/musha_viewer` in a desktop session. |
| Android 10 or later, ARM64 | Use the release-signed `musha-viewer-android-arm64.apk`. The debug-signed CI build is for testing only. |
| iOS and iPadOS 27 | Development builds only. There is no public download. |

### Validation and limitations

The Linux development container passed static analysis, 112 Flutter tests and 17 Rust tests. Tests covered 240 JPEG and synthetic DNG/NEF files. A separate Linux release build test switched between two PNGs 600 times with the filmstrip shown or hidden. Every switch displayed the expected image and the original hashes stayed unchanged.

**Physical-device checks are still pending** for Finder and folder permissions on Mac, Nikon Z8 NEF and Leica M11-D DNG including online C2PA verification, full screen transitions, cloud-only files and Android upgrades from v0.3.0. If you decline folder access, you can still view the selected photo.

## 日本語

### 同じフォルダーの写真を見比べる

- macOS の Finder で画像を 1 枚選び、**このアプリケーションで開く → Musha Viewer** から開けます。既定のビューアーは変わりません。
- フォルダーにアクセスできる場合は、サムネイル一覧、左右キー、左右フリックで写真を切り替えられます。サムネイルを再利用して、前に見た写真に戻る際の待ち時間を短縮しました。開くまでファイル名だけを表示する項目もあります。
- 原本に記録されているカメラ、レンズ、絞り、シャッター速度、ISO 感度、焦点距離、撮影日時をインスペクターで見比べられます。
- 全画面に入ると操作ボタンが隠れます。写真をタップまたはクリックすると、画像に重ならないよう上部に終了ボタン用の領域が現れます。再タップで隠れます。画面に合わせた状態で下にフリックするか、Esc キーで終了します。拡大中はドラッグで表示位置を動かせます。

原本は引き続き読み取り専用で扱います。DNG と NEF は埋め込み JPEG を表示します。サムネイル生成時に C2PA 検証は行いません。既定はオフライン検証で、オンライン検証は明示的に選んだ場合に限ります。

### ダウンロード

[リリースページ](https://github.com/hirofumi-iwasaki/musha-viewer/releases/tag/v0.3.1)から OS と CPU に合うファイルを選び、GitHub に表示される SHA-256 と照合してください。ソースコードのアーカイブにはビルド済みアプリは含まれません。

| 環境 | インストール手順 |
| --- | --- |
| macOS 27 以降、Apple Silicon | `musha-viewer-macos-arm64.zip` を展開し、`Musha Viewer.app` を開きます。Licenses フォルダーも保管してください。アドホック署名で未公証のため、Gatekeeper が起動を止める場合があります。[Mac 向け手順](MACOS_ARTIFACTS.md)をご覧ください。 |
| Windows 11、x64 | `musha-viewer-windows-x64.zip` 全体を展開し、`Musha Viewer/musha_viewer.exe` を開きます。同梱のランタイムとデータはそのまま残してください。未署名のため SmartScreen の警告が出る場合があります。 |
| Ubuntu 26.04、x64 または ARM64 | `sudo apt install ./musha-viewer_0.3.1_amd64.deb` を実行します。ARM64 ではファイル名の `amd64` を `arm64` に変更してください。`musha-viewer-linux-x64.tar.gz` または `musha-viewer-linux-arm64.tar.gz` を展開し、デスクトップ環境で `./musha-viewer/musha_viewer` を実行する方法もあります。 |
| Android 10 以降、ARM64 | リリース署名済みの `musha-viewer-android-arm64.apk` を使用してください。CI のデバッグ署名版はテスト専用です。 |
| iOS・iPadOS 27 | 開発用ビルドのみで、一般配布はありません。 |

### 検証結果と制限

Linux の開発用コンテナーで静的解析、Flutter テスト 112 件、Rust テスト 17 件に合格しました。JPEG と合成 DNG・NEF の計 240 件を使って動作を確認しました。別途 Linux の Release ビルドで、一覧の表示時と非表示時に 2 枚の PNG を計 600 回切り替えました。すべてで期待した画像が表示され、原本のハッシュも変化しませんでした。

**実機での確認が残っています。** 対象は Mac の Finder 連携とフォルダー権限、Nikon Z8 の NEF、Leica M11-D の DNG と C2PA オンライン検証、全画面への移行と復帰、クラウド上の未取得ファイル、Android での v0.3.0 からの上書き更新です。フォルダーへのアクセスを許可しなくても、選択した写真は引き続き閲覧できます。
