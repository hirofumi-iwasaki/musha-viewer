#!/bin/bash
# Verify the Linux release bundle and produce the tar.gz and .deb release
# assets. Run after `flutter build linux --release` on x86-64 or ARM64; the
# host architecture selects the bundle and package names.
set -euo pipefail
cd "$(dirname "$0")/.."
case "$(uname -m)" in
  x86_64) arch=x64; deb_arch=amd64; elf_machine="Advanced Micro Devices X86-64" ;;
  aarch64 | arm64) arch=arm64; deb_arch=arm64; elf_machine="AArch64" ;;
  *) echo "Unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac
bundle="build/linux/$arch/release/bundle"
exe="$bundle/musha_viewer"
lib="$bundle/lib/libmusha_c2pa.so"
test -x "$exe"
test -f "$lib"
test -f "$bundle/lib/libapp.so"
cmp macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_128.png "$bundle/data/window-icon.png"
for binary in "$exe" "$lib"; do
  machine="$(readelf -h "$binary" | awk -F: '/Machine/ {gsub(/^ +/, "", $2); print $2}')"
  echo "$binary: $machine"
  [[ "$machine" == "$elf_machine" ]]
done
# The native library must export the verifier and preview decoder.
for symbol in musha_c2pa_verify musha_c2pa_verify_online musha_c2pa_free musha_preview_decode musha_preview_free; do
  nm -D --defined-only "$lib" | grep -qw "$symbol"
done

version="$(sed -n 's/^version: *\([0-9][0-9.]*\).*/\1/p' pubspec.yaml)"
[[ -n "$version" ]]
mkdir -p dist
rm -rf dist/linux
staging="dist/linux/musha-viewer"
mkdir -p "$staging/Licenses"
cp -a "$bundle/." "$staging/"
cp LICENSE THIRD_PARTY_NOTICES.md "$staging/Licenses/"
python3 scripts/collect-native-licenses.py --output "$staging/Licenses/THIRD_PARTY_LICENSES"
icon=macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_512.png
install -m 0644 linux/packaging/org.musha.musha_viewer.desktop "$staging/"
install -m 0644 "$icon" "$staging/org.musha.musha_viewer.png"

tarball="dist/musha-viewer-linux-$arch.tar.gz"
tar -C dist/linux --owner=0 --group=0 -czf "$tarball" musha-viewer

# Debian package: the bundle in /opt, a launcher in /usr/bin, desktop
# integration under /usr/share.
deb_root="dist/linux/deb"
mkdir -p "$deb_root/DEBIAN" "$deb_root/opt" "$deb_root/usr/bin" \
  "$deb_root/usr/share/applications" "$deb_root/usr/share/icons/hicolor/512x512/apps" \
  "$deb_root/usr/share/doc/musha-viewer"
cp -a "$staging" "$deb_root/opt/musha-viewer"
rm "$deb_root/opt/musha-viewer/org.musha.musha_viewer.desktop" "$deb_root/opt/musha-viewer/org.musha.musha_viewer.png"
ln -s /opt/musha-viewer/musha_viewer "$deb_root/usr/bin/musha-viewer"
install -m 0644 linux/packaging/org.musha.musha_viewer.desktop "$deb_root/usr/share/applications/"
install -m 0644 "$icon" \
  "$deb_root/usr/share/icons/hicolor/512x512/apps/org.musha.musha_viewer.png"
cp LICENSE "$deb_root/usr/share/doc/musha-viewer/copyright"
installed_size="$(du -sk "$deb_root" | cut -f1)"
cat > "$deb_root/DEBIAN/control" <<CONTROL
Package: musha-viewer
Version: $version
Architecture: $deb_arch
Maintainer: musha-viewer developers <noreply@users.noreply.github.com>
Installed-Size: $installed_size
Depends: libc6, libegl1, libgles2, libgtk-3-0t64 | libgtk-3-0, libglib2.0-0t64 | libglib2.0-0, libgdk-pixbuf-2.0-0
Recommends: libegl-mesa0, fonts-noto-cjk
Section: graphics
Priority: optional
Homepage: https://github.com/hirofumi-iwasaki/musha-viewer
Description: Read-only image and metadata viewer
 Displays images, EXIF metadata and offline C2PA verification results
 without modifying the source files.
CONTROL
find "$deb_root" -type d -exec chmod 0755 {} +
deb="dist/musha-viewer_${version}_${deb_arch}.deb"
dpkg-deb --root-owner-group --build "$deb_root" "$deb"

# Check the produced packages.
inspection="$(mktemp -d "${TMPDIR:-/tmp}/musha-linux.XXXXXX")"
trap 'rm -rf "$inspection"' EXIT
tar -C "$inspection" -xzf "$tarball"
cmp "$icon" "$inspection/musha-viewer/org.musha.musha_viewer.png"
dpkg-deb --fsys-tarfile "$deb" | tar -xOf - ./usr/share/icons/hicolor/512x512/apps/org.musha.musha_viewer.png | cmp "$icon" -
test -x "$inspection/musha-viewer/musha_viewer"
test -f "$inspection/musha-viewer/lib/libmusha_c2pa.so"
test -f "$inspection/musha-viewer/Licenses/THIRD_PARTY_LICENSES/INDEX.md"
dpkg-deb --info "$deb"
contents="$(dpkg-deb --contents "$deb")"
for path in ./opt/musha-viewer/musha_viewer ./opt/musha-viewer/lib/libmusha_c2pa.so ./usr/bin/musha-viewer ./usr/share/applications/org.musha.musha_viewer.desktop; do
  grep -q " $path" <<< "$contents"
done
sha256sum "$tarball" "$deb"
