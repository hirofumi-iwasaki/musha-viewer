#!/bin/bash
# Check a previously verified Linux bundle and optionally inspect a built snap.
set -euo pipefail
cd "$(dirname "$0")/.."
case "$(uname -m)" in
  x86_64) machine='Advanced Micro Devices X86-64' ;;
  aarch64|arm64) machine='AArch64' ;;
  *) echo 'Unsupported architecture' >&2; exit 1 ;;
esac
bundle=dist/linux/musha-viewer
for f in musha_viewer lib/libapp.so lib/libmusha_c2pa.so data/flutter_assets/assets/rust-licenses.json.gz Licenses/LICENSE Licenses/THIRD_PARTY_NOTICES.md Licenses/THIRD_PARTY_LICENSES/INDEX.md org.musha.musha_viewer.png; do
  test -f "$bundle/$f" || { echo "Missing $bundle/$f; run scripts/package-linux.sh after the release build" >&2; exit 1; }
done
test -x "$bundle/musha_viewer"
for f in musha_viewer lib/libapp.so lib/libmusha_c2pa.so; do
  actual=$(readelf -h "$bundle/$f" | awk -F: '/Machine/ {gsub(/^ +/, "", $2); print $2}')
  [[ "$actual" == "$machine" ]] || { echo "Wrong architecture: $bundle/$f ($actual)" >&2; exit 1; }
done
for symbol in musha_c2pa_verify musha_c2pa_verify_online musha_c2pa_free musha_preview_decode musha_preview_free; do
  nm -D --defined-only "$bundle/lib/libmusha_c2pa.so" | grep -qw "$symbol"
done
printf '%s\n' 'Staged bundle passes architecture, native symbol, and license checks.'
if (( $# == 0 )); then
  printf '%s\n' 'No .snap supplied: no Snap artifact was inspected.'
  exit 0
fi
if (( $# != 1 )); then echo "Usage: $0 [path/to/trial.snap]" >&2; exit 2; fi
command -v unsquashfs >/dev/null || { echo 'unsquashfs is required to inspect a built snap' >&2; exit 1; }
archive=$(realpath "$1")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/musha-snap-inspect.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
unsquashfs -no-progress -d "$tmp/snap" "$archive" >/dev/null
for f in meta/snap.yaml musha_viewer lib/libapp.so lib/libmusha_c2pa.so Licenses/LICENSE Licenses/THIRD_PARTY_LICENSES/INDEX.md meta/gui/icon.png usr/share/applications/musha-viewer-trial.desktop; do
  test -f "$tmp/snap/$f" || { echo "Missing in snap: $f" >&2; exit 1; }
done
for f in musha_viewer lib/libapp.so lib/libmusha_c2pa.so data/window-icon.png data/flutter_assets/assets/rust-licenses.json.gz; do
  cmp "$bundle/$f" "$tmp/snap/$f"
done
test -x "$tmp/snap/musha_viewer"
cmp "$bundle/org.musha.musha_viewer.png" "$tmp/snap/meta/gui/icon.png"
test -s "$tmp/snap/usr/share/glib-2.0/schemas/gschemas.compiled"
printf '%s\n' 'Snap contains the expected bundle files, desktop entry, icon, and licenses.'
sha256sum "$archive"
