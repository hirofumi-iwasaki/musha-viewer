#!/usr/bin/env bash
# Render the same vector mark for desktop and mobile. Requires Inkscape and ImageMagick 7.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
XDG_CONFIG_HOME="$tmp" XDG_CACHE_HOME="$tmp" inkscape assets/musha-viewer.svg --export-filename="$tmp/mark.png" --export-width=1024
# iOS applies its own mask and needs a fully opaque marketing icon.
for file in ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-*.png; do
  pixels=$(awk -F'[-x@]' '{print $3*$5}' <<< "${file##*/}")
  [[ "$pixels" =~ ^[1-9][0-9]*$ ]]
  magick "$tmp/mark.png" -resize "${pixels}x${pixels}" -alpha off -strip "PNG24:$file"
done
# Apply an inset rounded tile for the legacy launchers and desktop icons.
magick -size 1024x1024 xc:black -fill white -draw 'roundrectangle 58,58 965,965 198,198' "$tmp/mask.png"
magick "$tmp/mark.png" -resize 908x908 -gravity center -background none -extent 1024x1024 \
  "$tmp/mask.png" -compose CopyOpacity -composite "$tmp/tile.png"
for file in macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_*.png; do
  pixels=${file##*_}
  magick "$tmp/tile.png" -resize "${pixels%.png}" -strip "PNG32:$file"
done
for spec in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  magick "$tmp/tile.png" -resize "${spec#*:}" -strip "PNG32:android/app/src/main/res/mipmap-${spec%:*}/ic_launcher.png"
done
# Android adaptive icons use a 108 dp layer with a 66 dp diameter safe zone.
# At 58 dp the four viewfinder corners fit inside that circle. Render at 4x.
XDG_CONFIG_HOME="$tmp" XDG_CACHE_HOME="$tmp" inkscape assets/musha-viewer.svg \
  --export-id=artwork --export-id-only --export-area-page --export-width=232 --export-filename="$tmp/artwork.png"
magick "$tmp/artwork.png" -gravity center -background none -extent 432x432 -strip \
  PNG32:android/app/src/main/res/drawable-xxxhdpi/ic_launcher_foreground.png
magick "$tmp/tile.png" -strip -define icon:auto-resize=256,128,64,48,32,24,16 windows/runner/resources/app_icon.ico
