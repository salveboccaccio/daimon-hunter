#!/bin/bash
# Builds release binaries and wraps the menu bar app in a .app bundle (ad-hoc signed,
# so no developer account is needed). Output: .build/Daimon Hunter.app
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)"
APP=".build/Daimon Hunter.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/DaimonHunterApp" "$APP/Contents/MacOS/DaimonHunterApp"
cp Support/Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp Support/AppIcon.icns Support/daimon-idle.svg Support/daimon-blocking.svg "$APP/Contents/Resources/"
codesign --force --sign - "$APP" >/dev/null 2>&1
codesign --force --sign - "$BIN/daimond" >/dev/null 2>&1
echo "Built $APP"
