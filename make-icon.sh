#!/bin/sh
# Собирает Assets/AppIcon.icns из PNG 1024×1024.
set -eu
cd "$(dirname "$0")"

SRC="${1:-Assets/icon.png}"
[ -f "$SRC" ] || { echo "нет файла: $SRC"; exit 1; }

SET="Assets/AppIcon.iconset"
rm -rf "$SET"
mkdir -p "$SET"

gen() { sips -z "$2" "$2" "$SRC" --out "$SET/$1" >/dev/null; }

gen icon_16x16.png 16
gen icon_16x16@2x.png 32
gen icon_32x32.png 32
gen icon_32x32@2x.png 64
gen icon_128x128.png 128
gen icon_128x128@2x.png 256
gen icon_256x256.png 256
gen icon_256x256@2x.png 512
gen icon_512x512.png 512
gen icon_512x512@2x.png 1024

iconutil -c icns "$SET" -o Assets/AppIcon.icns
rm -rf "$SET"
echo "→ Assets/AppIcon.icns из $SRC"
