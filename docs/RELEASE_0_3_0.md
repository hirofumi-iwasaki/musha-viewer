# Musha Viewer v0.3.0

## English

This release extends the read-only viewer to Windows and Ubuntu and adds mobile layouts and document access. The desktop and mobile viewers share the Rust C2PA verifier. Verification stays offline unless you request an online check. The app can open DNG and NEF embedded JPEGs. The Rust fallback for PSD and TIFF displays a flattened image. The PSD decoder now processes one row at a time.

### Choose a download

Use the [GitHub release](https://github.com/hirofumi-iwasaki/musha-viewer/releases/tag/v0.3.0) assets for your OS and CPU. Check the download against the SHA-256 shown on GitHub. The automatically generated source archives do not contain built apps.

| System | Asset and installation |
| --- | --- |
| macOS 27, Apple Silicon | Extract `musha-viewer-macos-arm64.zip` and open `Musha Viewer.app`. Keep the accompanying Licenses folder. The app is ad hoc signed and has no notarization. Gatekeeper may prevent launch. See the [Mac guide](MACOS_ARTIFACTS.md). |
| Windows 11, x64 | Extract all of `musha-viewer-windows-x64.zip` and open `Musha Viewer/musha_viewer.exe`. Keep the bundled runtime and data beside it. SmartScreen may warn about the unsigned app. |
| Ubuntu 26.04, amd64 or arm64 | Install the matching package with `sudo apt install ./musha-viewer_0.3.0_amd64.deb` or use the `arm64` filename. Alternatively, extract `musha-viewer-linux-x64.tar.gz` or `musha-viewer-linux-arm64.tar.gz` and run `./musha-viewer/musha_viewer` in a graphical session. |
| Android 10+, arm64 | Only install `musha-viewer-android-arm64.apk` if present on the release. The release workflow requires a dedicated signing key. Debug-signed CI packages are for testing only. |
| iOS/iPadOS 27 | Device and simulator builds are for development. There is no public download. |

### Checks and limitations

- An explicit open can request a folder grant on Apple platforms or Android. Declining keeps the selected image open. Some document providers cannot expose a parent folder, file length or random access. Copy such a file to local storage before opening it.
- Adjacent images with unknown Android storage locality are excluded from prefetch. Selecting a cloud file explicitly can still trigger a download by the OS. C2PA network checks are separate and optional.
- Test the packaged app on the target device. Check selection and drop where available, folder grants, rapid navigation, settings after restart, Japanese and English, and offline and optional online verification. Compare the original file hashes before and after. In particular, retest Nikon Z8 NEF and Leica M11-D DNG on a Mac. Automated checks do not cover all device behavior.
- After publication, the release workflows build from the tag and upload each platform independently. For a failed upload, rerun only that workflow with the same published tag. Compare package contents, signatures and hashes after retrying.

## 日本語

今回のリリースで閲覧専用ビューアーの対応先を Windows と Ubuntu に広げ、モバイル向け画面と文書アクセスを追加しました。各 OS で共通の Rust 製 C2PA 検証機能を使用します。オンライン検証を選んだ場合に限り検証のために通信します。DNG と NEF は埋め込み JPEG、PSD と TIFF は Rust による代替処理で統合画像を表示できます。PSD のデコードは 1 行ずつ処理する方式に変更しました。

### ダウンロードと起動

[GitHub Release](https://github.com/hirofumi-iwasaki/musha-viewer/releases/tag/v0.3.0) から OS と CPU に合うファイルを選び、GitHub に表示される SHA-256 と照合してください。自動生成されるソースコードのアーカイブにはアプリ本体は含まれません。

| 環境 | ファイルと手順 |
| --- | --- |
| macOS 27、Apple Silicon | `musha-viewer-macos-arm64.zip` を展開して `Musha Viewer.app` を開き、同梱の Licenses フォルダーも保管してください。アドホック署名で未公証のため、Gatekeeper が起動を止める場合があります。[Mac 向け手順](MACOS_ARTIFACTS.md)を参照してください。 |
| Windows 11、x64 | `musha-viewer-windows-x64.zip` 全体を展開し、`Musha Viewer/musha_viewer.exe` を開きます。同梱のランタイムとデータを同じ場所に残してください。未署名のため SmartScreen の警告が出る場合があります。 |
| Ubuntu 26.04、amd64 または arm64 | `sudo apt install ./musha-viewer_0.3.0_amd64.deb` でインストールします。arm64 では対応するファイル名に変更してください。`musha-viewer-linux-x64.tar.gz` または `musha-viewer-linux-arm64.tar.gz` を展開し、デスクトップ環境で `./musha-viewer/musha_viewer` を実行する方法もあります。 |
| Android 10 以降、arm64 | Release に `musha-viewer-android-arm64.apk` がある場合のみインストールしてください。配布には専用の署名鍵が必要です。CI のデバッグ署名版はテスト専用です。 |
| iOS/iPadOS 27 | 端末用とシミュレーター用のビルドは開発用です。一般配布はありません。 |

### 確認項目と制限

- Apple 端末と Android でファイルを開く際、フォルダーへのアクセス許可を求める場合があります。取り消しても選択した画像の閲覧は継続できます。文書の提供元が親フォルダー、ファイルサイズ、ランダムアクセスを提供しない場合は端末内にコピーして開いてください。
- Android では端末内にあるか不明な隣接画像を先読みしません。クラウドのファイルを明示的に選んだ場合は OS がダウンロードする場合があります。C2PA のオンライン検証は独立した任意の操作です。
- 実機では配布物から起動し、画像選択、対応環境でのドロップ、フォルダー許可、高速移動、再起動後の設定、日本語と英語、オフライン検証と任意のオンライン検証を確認します。原本のハッシュを操作前後で比較します。特に Mac で Nikon Z8 の NEF と Leica M11-D の DNG を再確認します。自動試験では実機固有の挙動までは確認できません。
- Release 公開後、OS ごとのワークフローがタグからビルドして個別に添付します。添付に失敗した場合は対象のワークフローだけを同じ公開済みタグで再実行し、内容、署名、ハッシュを再確認します。
