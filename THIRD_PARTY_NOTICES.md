# Third-party notices

## AVIF decoding

The AVIF decoder includes libavif 1.4.2 (Copyright 2019 Joe Drago) and
libaom 3.15.3 (Copyright 2016 Alliance for Open Media), both under BSD
2-Clause terms, through libavif-sys 0.18.0 and libaom-sys 0.18.1. The
libavif sources include modified libyuv code. The complete license texts,
libaom patent notice, and additional bundled third-party notices are in
`native/c2pa/licenses/libavif-sys-0.18.0+libavif.1.4.2/` and
`native/c2pa/licenses/libaom-sys-0.18.1+libaom.3.15.3/` in the Flutter assets,
and in the native license inventory in desktop packages. Sources and exact
provenance are recorded in each directory's SOURCE.md. The cmake 0.1.58 Rust
build dependency is included in the native license inventory.

## C2PA official trust lists

The bundled C2PA Trust List and C2PA TSA Trust List are published by the
Coalition for Content Provenance and Authenticity (C2PA) in
[c2pa-org/conformance-public](https://github.com/c2pa-org/conformance-public/tree/4932607d0fb7355f33ed8521abaeb50d9a3b66e1/trust-list),
licensed under [Creative Commons Attribution 4.0 International (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/).
The upstream [license](https://github.com/c2pa-org/conformance-public/blob/4932607d0fb7355f33ed8521abaeb50d9a3b66e1/LICENSE) applies.
The original JSON and PEM files are reproduced unchanged; Musha Viewer adds
snapshot metadata and validates the trusted certificate selection. No endorsement
by C2PA is implied. Source commit and file hashes are in
`native/c2pa/trust/snapshot.json`.


The application uses Flutter 3.47.4 (BSD 3-Clause), file_selector 1.1.0 and its platform packages (BSD 3-Clause, Flutter Authors), and exif 3.3.0 (MIT, copyright 2021 bigflood). Transitive packages and exact versions are listed in pubspec.lock. Each package's LICENSE file contains its full terms and copyright notices. Flutter collects registered package licenses into the application's license registry; distributors must retain the applicable notices and review the licenses for the exact resolved build. The Flutter SDK license is available at https://github.com/flutter/flutter/blob/master/LICENSE.

EXIF MIT license:

```
MIT License

Copyright (c) 2021 bigflood

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

```

file_selector BSD 3-Clause license:

```
Copyright 2013 The Flutter Authors

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above
      copyright notice, this list of conditions and the following
      disclaimer in the documentation and/or other materials provided
      with the distribution.
    * Neither the name of Google Inc. nor the names of its
      contributors may be used to endorse or promote products derived
      from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

```

Additional direct Dart dependencies: `desktop_drop` 0.7.1 (Apache-2.0), `ffi` 2.2.0 (BSD 3-Clause), `path_provider` 2.1.6 (BSD 3-Clause), `window_manager` 0.5.2 (MIT), and `screen_retriever` 0.2.2 (MIT).

Direct native dependencies, all MIT OR Apache-2.0, include locally patched and vendored `c2pa` / c2pa-rs 0.91.10, `reqwest` 0.12.28, `base64` 0.22.1, `image` 0.25.10 (TIFF and PNG only, for previews), `rasn` 0.28.15, `rasn-ocsp` 0.28.15, and `serde_json` 1.0.154. Exact Dart and Rust transitive versions are recorded in `pubspec.lock` and `native/c2pa/Cargo.lock`; each retains its own license. Distributors must review and include applicable notices for the resolved native dependencies and any system libraries before redistribution; the Flutter license registry does not cover Rust dependencies.

The Windows zip includes the Microsoft Visual C++ runtime DLLs (`msvcp140*.dll`, `vcruntime140*.dll`, `concrt140.dll` where present) copied app-local from the Visual Studio redistributable folder. They are Microsoft "Distributable Code" under the Visual Studio license terms and remain © Microsoft Corporation.
