#!/bin/bash
# Checks a release APK: the native library is present for arm64 and its
# segments and ZIP entries are aligned for 16 KB pages (Google Play).
set -euo pipefail
apk="$1"
build_tools="$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)"
ndk="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-}}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
unzip -q "$apk" 'lib/*' -d "$work"
lib="$work/lib/arm64-v8a/libmusha_c2pa.so"
test -f "$lib"
test -f "$work/lib/arm64-v8a/libapp.so"
readelf="$(ls "$ndk"/toolchains/llvm/prebuilt/*/bin/llvm-readelf | head -1)"
# Outputs are captured first: llvm-readelf exits 74 when grep -q closes the
# pipe early, which pipefail reports as a failure.
header="$("$readelf" -h "$lib")"
grep -q AArch64 <<< "$header"
# Every LOAD segment must be aligned to at least 16 KB.
"$readelf" -lW "$lib" | awk '$1 == "LOAD" { if (strtonum($NF) < 16384) { print "LOAD alignment " $NF; bad = 1 } } END { exit bad }'
symbols="$("$readelf" -sW --dyn-syms "$lib")"
for symbol in musha_c2pa_verify musha_c2pa_verify_online musha_c2pa_free musha_preview_decode musha_preview_free; do
  grep -qw "$symbol" <<< "$symbols" || { echo "missing $symbol" >&2; exit 1; }
done
"$build_tools/zipalign" -c -P 16 -v 4 "$apk" > /dev/null
certs="$("$build_tools/apksigner" verify --print-certs "$apk")"
head -3 <<< "$certs"
sha256sum "$apk"
