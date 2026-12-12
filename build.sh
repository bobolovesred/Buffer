#!/bin/sh
# Собирает Buffer.app без Xcode: swiftc + ручной бандл + ad-hoc подпись.
set -eu
cd "$(dirname "$0")"

APP="Buffer.app"
BIN="$APP/Contents/MacOS/Buffer"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ Компиляция…"
swiftc \
  -swift-version 5 \
  -O \
  -target arm64-apple-macos13.0 \
  -framework Cocoa \
  -framework Carbon \
  -framework ApplicationServices \
  -o "$BIN" \
  Sources/*.swift

# Иконку можно не коммитить: соберём из исходника, если её ещё нет.
if [ ! -f Assets/AppIcon.icns ] && [ -f Assets/icon.png ]; then
  ./make-icon.sh Assets/icon.png
fi

cp Info.plist "$APP/Contents/Info.plist"
if [ -f Assets/AppIcon.icns ]; then
  cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -f Assets/MenuBarIcon.pdf ]; then
  cp Assets/MenuBarIcon.pdf "$APP/Contents/Resources/MenuBarIcon.pdf"
fi

echo "→ Подпись…"
SIGN_ID="Ruspher Dev"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "$SIGN_ID"; then
  # Стабильная подпись: разрешение Accessibility не слетает после пересборки.
  codesign --force --sign "$SIGN_ID" "$APP" >/dev/null 2>&1
  echo "   подписано: $SIGN_ID"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1
  echo "   подписано: ad-hoc (после пересборки разрешение может слететь)"
fi

echo "→ Готово: $(pwd)/$APP"
