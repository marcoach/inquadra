#!/bin/bash
# Builds Inquadra.app (release) into ./dist and signs it with a stable identity
# so the Screen Recording permission survives rebuilds.
set -euo pipefail
cd "$(dirname "$0")/.."
IDENTITY="${INQUADRA_SIGN_IDENTITY:-Apple Development}"
swift build -c release --scratch-path .build-main
BIN="$(swift build -c release --scratch-path .build-main --show-bin-path)/Inquadra"
APP=dist/Inquadra.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Inquadra"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --options runtime --sign "$IDENTITY" "$APP"
codesign --verify --verbose=1 "$APP"
echo "OK: $APP"

# Install into /Applications (stable path for the login item). Skip with INQUADRA_NO_INSTALL=1.
if [ "${INQUADRA_NO_INSTALL:-0}" != "1" ]; then
  pkill -x Inquadra 2>/dev/null || true
  rm -rf /Applications/Inquadra.app
  cp -R "$APP" /Applications/Inquadra.app
  echo "Installata: /Applications/Inquadra.app"
fi
