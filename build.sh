#!/bin/zsh
# Builds build/GestureZones.app
set -euo pipefail
cd "$(dirname "$0")"
APP=build/GestureZones.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macos13.0" \
  -framework AppKit -framework AVFoundation -framework CoreAudio -framework AudioToolbox -framework IOKit \
  Sources/*.swift -o "$APP/Contents/MacOS/GestureZones"
codesign --force --sign - --identifier com.gesturezones.app "$APP"
echo "Built $APP"
