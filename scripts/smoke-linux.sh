#!/bin/bash
# The GTK window becomes visible after Flutter's first frame.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
case "$(uname -m)" in
  x86_64) arch=x64; deb_arch=amd64 ;;
  aarch64 | arm64) arch=arm64; deb_arch=arm64 ;;
  *) echo "Unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac
version="$(sed -n 's/^version: *\([0-9][0-9.]*\).*/\1/p' pubspec.yaml)"
tar -C "$tmp" -xzf "dist/musha-viewer-linux-$arch.tar.gz"
dpkg-deb -x "dist/musha-viewer_${version}_$deb_arch.deb" "$tmp/deb"
for root in "$tmp/musha-viewer" "$tmp/deb/opt/musha-viewer"; do
  echo "Testing $root"
  XDG_CONFIG_HOME="$tmp/config" LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a bash -eu -c '
    "$1/musha_viewer" &
    pid=$!
    trap "kill $pid 2>/dev/null || true" EXIT
    timeout 45 xdotool search --sync --onlyvisible --name "^Musha Viewer$"
    sleep 2
    kill -0 "$pid"
  ' _ "$root"
done
