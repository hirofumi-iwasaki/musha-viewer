# Musha Viewer

## English

Musha Viewer is a read-only Flutter image viewer for desktop and mobile. Version 0.4.0 is in development. It improves browsing on phones and tablets and adds trial store packages. The latest published version is [0.3.2](https://github.com/hirofumi-iwasaki/musha-viewer/releases/tag/v0.3.2). Video and file history remain outside this version.

- Open an image with the file picker or drop one on the desktop window. If the folder is accessible, choose a thumbnail or use the arrow keys or horizontal swipes to browse in natural filename order. Some files show a name until opened. RAW formats use embedded JPEG previews.
- The inspector shows available shooting information, file information, decoded dimensions, EXIF tags and C2PA results. Move the divider to resize it. Use Fit or 100% to adjust the preview.
- On desktop, use **View** to toggle the filmstrip, switch themes or enter full screen. Tap or click the photo to reveal the exit button above it. Swipe down while fitted or press Esc to exit. The inspector, filmstrip and theme preferences are saved locally, along with the normal desktop window bounds and maximized state.

Starting with version 1.0, versions distributed through app stores may be paid. The source code will remain publicly available.

C2PA verification uses c2pa-rs. Presence, parsing, asset and claim integrity, signature, trust and SDK validation are shown separately. A valid signature does not establish that depicted events are true. Unsupported files, remote credentials, errors and absent credentials are distinct states. Verification failures do not block preview or metadata extraction. AVIF previews require the bundled native library.

The app embeds fixed official C2PA manifest and TSA lists and updates them only with an app release. Signer and timestamp chains are reported separately from signature, integrity and revocation. A stale or not-yet-issued list yields an unknown trust result; its NextUpdate is not a certificate expiration date. See [snapshot provenance](native/c2pa/trust/README.md).

Offline verification is the default; online verification requires an explicit request. The SDK may fetch remote manifests, CAWG identity resources and OCSP responses using bounded HTTPS GET requests. Plain HTTP is allowed only for a strict canonical OCSP GET to the exact host `ocsp.leica.systems`; other HTTP resources and OCSP endpoints are rejected. Private addresses and redirects are blocked, and proxies are unsupported. The budget is 20 seconds including DNS and at most 16 requests, with at most 16 MiB per response and 1 MiB for an HTTP OCSP response. Original image bytes are never uploaded. Requests disclose the client IP address and requested URLs or certificate identifiers to the contacted servers; a Leica OCSP request discloses the client IP and certificate identifiers to Leica. Because the request uses unencrypted HTTP, network intermediaries can also observe its certificate identifiers.

A locally patched, vendored c2pa-rs 0.91.10 validates the live response signature, CertID and EKU, requires the responder to be directly authorized by the actual signer certificate issuer, chains the responder to the bundled official Leica C2PA root, and requires a currently fresh response. It emits `org.musha.liveOcsp.good` or `org.musha.liveOcsp.revoked` as an informational marker for a definitive live Leica revocation result. Online completion requires a definitive live leaf OCSP result and a Good result for every required non-root issuer check. Missing AIA, a failed or unknown issuer response, or a truncated chain leaves the check incomplete even if the leaf is Good. A result without a marker does not confirm live Leica revocation status. Successful requests cover only resources attempted. The bundled Leica root is used only for Leica OCSP responder authorization, separately from the pinned official manifest and TSA trust lists. A Good revocation response does not establish a chain to the official list.

The EXIF parser returns a map, so duplicate keys can be lost; XMP, IPTC, ICC, MakerNotes, and unknown tags are not comprehensively covered. An empty EXIF result does not prove that a file contains no metadata. Image decoding depends on Flutter and the OS. Ordinary files over 64 MiB are rejected. Large previews can require substantial memory when decoded. RAW previews are extracted separately; original-file metadata and verification require a RAW snapshot of at most 256 MiB and may use substantially more memory due to copying. The source file is opened read-only. Settings are stored as versioned JSON in macOS and mobile application support directories, Linux `$XDG_CONFIG_HOME/musha-viewer` (or `~/.config/musha-viewer`), and Windows LocalAppData. Corrupt or unknown-version settings are preserved instead of overwritten.

Image preview format support:

| Format | Preview behavior |
| --- | --- |
| JPEG, PNG, GIF, WebP, BMP | Flutter decoder; animated GIF and WebP can play when supported by Flutter. |
| HEIC, HEIF | Platform-dependent decoder; availability is not guaranteed. |
| TIFF, PSD | When Flutter cannot decode a file, a native fallback converts a flattened image to PNG. Compatibility varies by file; layers are not displayed. The fallback targets at most 40 million pixels on desktop and 24 million on mobile, with input and output limited to 64 MiB each. |
| AVIF | Native libavif/libaom still-image decoder, 8/10-bit SDR. Sequences, HDR and clean aperture are unsupported; dimensions are limited to 40 million pixels on desktop and 24 million on mobile. |
| DNG, NEF, CR2, ARW, RAF, CR3, RW2, ORF | Embedded JPEG preview only, subject to the RAW limits below. |
| EPS | Binary DOS EPS with an embedded TIFF can show that TIFF preview through the native decoder. Other EPS files have no supported preview; no PostScript is executed. |

File selection and navigation recognize PSD and EPS, but recognition does not guarantee that an individual file can be decoded. Metadata and verification use the original file bytes, not the converted preview.

RAW previews are not full RAW development. BigTIFF and non-JPEG embedded previews are unsupported; camera-specific compatibility is limited. RAW TIFF orientation is applied unless the embedded JPEG has EXIF orientation; an extracted TIFF ICC profile is reported but not applied separately. We tested one camera per added RAW format. CR3 supports Canon PRVW and a single JPEG sample in a supported CRAW track. C2PA verification uses original AVIF and ARW data. An AVIF test signature and a change to the image were detected. Camera-signed ARW files still need testing. CR2, CR3, RAF, RW2 and ORF are not C2PA verification targets. Individual file and platform compatibility requires testing.

### Release targets and builds

The 0.4.0 development build targets macOS 27 on Apple Silicon (ad hoc signed), Windows 11 x64 (unsigned ZIP), and Ubuntu 26.04 x64 and ARM64 (`.deb` and `.tar.gz`). Android 10 or later on ARM64 may be released only when a release signing key is available; debug-signed builds are not release artifacts. iOS and iPadOS 27 are build targets only. Platform builds and release checks do not imply physical-device testing. See the [0.3.1 release guide](docs/RELEASE_0_3_1.md) for packaging, signing, installation, and validation.

In 0.4.0, a photo opens even if the folder cannot be listed. Where supported, choose **Allow folder access** to enable browsing. Canceling keeps the photo open. The folder picker only opens on request. Apple platforms can remember a read-only bookmark and Android can retain a system folder grant. Availability depends on the file provider.

On mobile, use the bottom controls for previous, next, information and full screen. Drag the information sheet or use the side panel on larger screens. On short screens, folder access moves to **More**. Open **Privacy and attribution** from **View** or **More** for the build version, distribution channel, [network behavior](docs/PRIVACY.md) and offline licenses.

Use Flutter 3.47.4 / Dart 3.13.3 and Rust. Prepare the native engine as described in the [C2PA build instructions](docs/C2PA_BUILD.md); target-specific SDKs and toolchains are required. For isolated Linux development in the managed workspace, see [viewer development runtime](docs/CLOUD_ENVIRONMENT.md).

```sh
flutter pub get --enforce-lockfile
flutter analyze
# Build the desktop app first, e.g. on Windows / デスクトップ版を先にビルド（Windows の例）
flutter build windows --release
flutter test
```

## 日本語

Musha Viewer はデスクトップとモバイル向けの閲覧専用 Flutter 画像ビューアーです。開発中の 0.4.0 ではスマートフォンとタブレットの操作を改善し、ストア向けの試験パッケージを追加しています。最新の公開版は [0.3.2](https://github.com/hirofumi-iwasaki/musha-viewer/releases/tag/v0.3.2) です。動画とファイル履歴は今回の対象外です。

- ファイル選択またはデスクトップのウィンドウへのドロップで画像を開きます。フォルダーにアクセスできる場合は、サムネイル、左右キー、左右フリックでファイル名の自然順に画像を選べます。開くまで名前だけを表示するファイルもあります。RAW は埋め込み JPEG を表示します。
- インスペクターで取得できた撮影情報、ファイル情報、デコード後の寸法、EXIF、C2PA 検証結果を確認できます。仕切りを動かすと幅を調整できます。画像は画面に合わせる表示と 100% 表示に切り替えられます。
- デスクトップでは**表示**メニューでサムネイル一覧、テーマ、全画面表示を切り替えます。全画面で写真をタップまたはクリックすると、その上に終了ボタン用の領域が現れます。画面に合わせた状態で下にフリックするか、Esc キーで戻れます。インスペクター、一覧、テーマの設定と、デスクトップの通常時のウィンドウ位置・大きさ、最大化状態はローカルに保存します。

1.0以降は各ストア配布版については有料にする可能性があります。ソースコードは引き続き公開します。

C2PA は c2pa-rs で検証します。存在・解析、アセットとクレームの整合性、署名、信頼、SDK 検証状態を別々に表示します。有効な署名は撮影内容の真実性を保証しません。未対応、外部参照、エラー、未検出は区別します。検証に失敗してもプレビューやメタデータの取得は続けます。AVIF 表示には同梱のネイティブライブラリが必要です。

公式 C2PA の署名者・TSA リストを固定版で同梱し、アプリ配布時に更新します。署名者とタイムスタンプの経路、署名、整合性、失効確認は別々に表示します。更新予定を過ぎたリストや発行前のリストでは信頼を不明とし、NextUpdate を証明書の有効期限とは扱いません。[スナップショットの出典](native/c2pa/trust/README.md)を参照してください。

既定はオフライン検証で、オンライン検証は明示的に要求した場合のみ行います。SDK は外部マニフェスト、CAWG 識別情報、OCSP 応答を上限付き HTTPS GET で取得する場合があります。平文 HTTP は正確なホスト `ocsp.leica.systems` への厳密な正規形式の OCSP GET に限り許可し、その他の HTTP リソースや OCSP エンドポイントは拒否します。プライベートアドレスとリダイレクトは遮断し、プロキシには対応しません。上限は DNS を含め合計20秒、最大16要求、応答ごとに16 MiB、HTTP OCSP 応答は1 MiBです。元画像のバイト列はアップロードしません。要求により接続先にクライアント IP アドレス、要求 URL や証明書の識別子が伝わります。Leica への OCSP 要求では、IP アドレスと証明書の識別子が Leica に伝わります。要求は暗号化されていない HTTP のため、ネットワークの中継者も証明書の識別子を見ることができます。

ローカルで修正し同梱した c2pa-rs 0.91.10 は、ライブ応答の署名、CertID、EKU を検証し、応答者が実際の署名者証明書の発行者に直接認可され、同梱の Leica 公式 C2PA ルートへ連鎖し、応答が現在有効な期間内であることを要求します。確定した Leica のライブ失効結果には、情報マーカー `org.musha.liveOcsp.good` または `org.musha.liveOcsp.revoked` が出力されます。オンライン確認の完了には、リーフ証明書の確定したライブ OCSP 結果と、必要なすべての非ルート発行者の確認結果が Good であることが必要です。AIA がない場合、発行者の応答が失敗または不明な場合、チェーンが途中で切れている場合は、リーフが Good でも確認は不完全です。マーカーがない場合、Leica のライブ失効状態は確認できません。要求の成功は試行したリソースに限られます。同梱 Leica ルートは Leica OCSP 応答者の認可にのみ使い、固定版の公式署名者・TSA 信頼リストとは分離します。失効確認が Good でも、公式リストへの経路が確認されたことにはなりません。

EXIF解析器はマップを返すため同一キーが失われる場合があり、XMP、IPTC、ICC、MakerNote、未知タグを網羅しません。EXIFが空でも他のメタデータが存在しないとは限りません。画像の形式対応はFlutterとOSに依存します。通常の64 MiBを超える入力は拒否します。大きなプレビューのデコードには多くのメモリーが必要になる場合があります。RAWプレビューは別途抽出します。元ファイルのメタデータと検証には256 MiB以下のRAWスナップショットが必要で、データのコピーにより大幅に多いメモリーを使う場合があります。元ファイルは読み取り専用で開きます。設定JSONはmacOSとモバイルのアプリケーションサポートディレクトリー、Linuxの`$XDG_CONFIG_HOME/musha-viewer`（未設定時`~/.config/musha-viewer`）、WindowsのLocalAppDataに保存します。破損または未知バージョンの設定は上書きせず保持します。

画像プレビューの形式対応：

| 形式 | プレビューの動作 |
| --- | --- |
| JPEG、PNG、GIF、WebP、BMP | Flutter のデコーダーを使用し、対応するアニメーション GIF・WebP を再生できます。 |
| HEIC, HEIF | プラットフォームのデコーダーに依存し、表示を保証しません。 |
| TIFF、PSD | Flutter でデコードできない場合、ネイティブのフォールバックで統合画像を PNG に変換します。対応はファイルにより異なり、レイヤーは表示しません。変換はデスクトップで最大 4000 万画素、モバイルで最大 2400 万画素を目標とし、入出力はそれぞれ 64 MiB 以下です。 |
| AVIF | libavif/libaom による 8/10 bit SDR 静止画。シーケンス、HDR、clean aperture は未対応。寸法はデスクトップ 4000 万画素、モバイル 2400 万画素以下です。 |
| DNG、NEF、CR2、ARW、RAF、CR3、RW2、ORF | 以下の RAW 制限に従い、埋め込み JPEG のみ表示します。 |
| EPS | TIFF が埋め込まれた DOS EPS の TIFF プレビューをネイティブデコーダーで表示できます。その他の EPS はプレビュー未対応で、PostScript は実行しません。 |

PSD と EPS はファイル選択とフォルダー移動の対象ですが、個々のファイルのデコードは保証しません。メタデータと検証には変換プレビューではなく元ファイルのバイト列を使います。

RAWプレビューはフルRAW現像ではありません。BigTIFFとJPEG以外の埋め込みプレビューは未対応で、機種別の互換性は限定的です。埋め込みJPEGにEXIFの向きがない場合はRAWのTIFFの向きを適用し、抽出したTIFF ICCプロファイルは表示しますが個別には適用しません。追加した RAW 6 形式は各 1 機種の実写で確認しました。CR3 は Canon PRVW と、対応する CRAW トラック内の単一 JPEG を読み取ります。AVIF と ARW は原本で C2PA を検証します。AVIF の試験署名と画像の改変を検出しました。カメラで署名した ARW は未確認です。CR2、CR3、RAF、RW2、ORF は C2PA 検証対象外です。ファイルや OS ごとの確認が必要です。

### リリース対象とビルド

0.4.0の開発版のビルド対象は、Apple SiliconのmacOS 27（アドホック署名）、Windows 11 x64（署名なしZIP）、Ubuntu 26.04 x64・ARM64（`.deb`と`.tar.gz`）です。Android 10以降のARM64版はリリース署名鍵が利用できる場合のみ配布し、デバッグ署名ビルドはリリース成果物にしません。iOS・iPadOS 27はビルド対象のみです。プラットフォームのビルドやリリース確認は実機試験を意味しません。パッケージ化、署名、インストール、検証は[0.3.1リリースガイド](docs/RELEASE_0_3_1.md)を参照してください。

0.4.0 ではフォルダーを一覧できない場合も写真を開けます。対応環境では「フォルダーを許可」を押したときだけ選択画面が開き、許可すると前後に移動できます。キャンセルしても写真はそのままです。Apple では読み取り用ブックマーク、Android ではシステムのフォルダー許可を保持できます。利用できる操作はファイルプロバイダーによって異なります。

モバイルでは画面下から前後の写真、情報、全画面表示を操作できます。情報はドラッグで伸縮するシート、広い画面では右側のパネルに表示します。高さが足りない場合は「その他」からフォルダーを許可できます。「表示」または「その他」の「プライバシーと帰属表示」で、版、配布経路、[通信内容](docs/PRIVACY.md)、ライセンスをオフラインで確認できます。

Flutter 3.47.4 / Dart 3.13.3とRustを使用します。[C2PAビルド手順](docs/C2PA_BUILD.md)に従ってネイティブエンジンを準備してください。対象ごとにSDKとツールチェーンが必要です。管理ワークスペースでの分離したLinux開発環境は[ビューアー開発環境](docs/CLOUD_ENVIRONMENT.md)を参照してください。共通の確認コマンドは英語版のとおりです。

## Design / 設計文書

The Japanese design documents describe the broader planned product. 設計文書には今後の目標を含みます。

- [Project policy / プロジェクト方針](docs/PROJECT_PLAN.md)
- [Architecture / アーキテクチャー](docs/ARCHITECTURE.md)
- [Metadata and C2PA / メタデータとC2PA](docs/METADATA_AND_C2PA.md)
- [Settings and platforms / 設定とプラットフォーム](docs/SETTINGS_AND_PLATFORMS.md)
- [Roadmap / ロードマップ](docs/ROADMAP.md)
- [v0.4.0 design / v0.4.0 設計](docs/DESIGN_0_4_0.md)
- [v0.4.0 development checks / v0.4.0 開発版の検証](docs/IMPLEMENTATION_0_4_0.md)
- [v0.3.2 design / v0.3.2 設計](docs/DESIGN_0_3_2.md)
- [v0.3.2 validation results / v0.3.2 検証記録](docs/IMPLEMENTATION_0_3_2.md)
- [v0.3.1 design / v0.3.1 設計](docs/DESIGN_0_3_1.md)
- [v0.3.0 delivery plan / v0.3.0 実行計画](docs/PLAN_0_3_0.md)
- [v0.3.0 validation results / v0.3.0 検証記録](docs/IMPLEMENTATION_0_3_0.md)

## License / ライセンス

Project code is licensed under [Apache License 2.0](LICENSE). Third-party components retain their own licenses; see [third-party notices](THIRD_PARTY_NOTICES.md) and the locked dependency versions. 第三者依存関係にはそれぞれのライセンスが適用されます。
