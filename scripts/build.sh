#!/bin/bash
# Builds "Mole GUI.app" with the Command Line Tools, signs it ad hoc and,
# with --install, copies it to /Applications.
# --universal: one app for Apple Silicon and Intel Macs (for releases).
set -euo pipefail
cd "$(dirname "$0")/.."
INSTALL=0; UNIVERSAL=0
for a in "$@"; do
    case "$a" in
        --install) INSTALL=1 ;;
        --universal) UNIVERSAL=1 ;;
    esac
done
if [ "$UNIVERSAL" = 1 ]; then
    swift build -c release --arch arm64 --arch x86_64
else
    swift build -c release
fi
BIN=.build/release/MoleGUI
APP="build/Mole GUI.app"
mkdir -p build
# Redrawn when the drawing script changes.
if [ ! -f build/AppIcon.icns ] || [ scripts/make_icon.swift -nt build/AppIcon.icns ]; then
    swiftc -O scripts/make_icon.swift -o build/make_icon
    build/make_icon build/icon_1024.png
    ICONSET=build/AppIcon.iconset
    rm -rf "$ICONSET"; mkdir -p "$ICONSET"
    for s in 16 32 128 256 512; do
        sips -z $s $s build/icon_1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        sips -z $((s*2)) $((s*2)) build/icon_1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o build/AppIcon.icns
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MoleGUI"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
# The menu-bar agent: its own small app inside, so the indicators keep running when the window is closed.
AGENT="$APP/Contents/Library/LoginItems/Mole GUI Monitor.app"
mkdir -p "$AGENT/Contents/MacOS" "$AGENT/Contents/Resources"
cp .build/release/MoleMonitor "$AGENT/Contents/MacOS/MoleMonitor"
cp Resources/MonitorInfo.plist "$AGENT/Contents/Info.plist"
cp build/AppIcon.icns "$AGENT/Contents/Resources/AppIcon.icns"
cp -R Resources/*.lproj "$AGENT/Contents/Resources/"
codesign --force --sign - --timestamp=none "$AGENT"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --deep "$APP"
echo "Built: $APP"
if [ "$INSTALL" = 1 ]; then
    rm -rf "/Applications/Mole GUI.app"
    cp -R "$APP" "/Applications/Mole GUI.app"
    echo "Installed: /Applications/Mole GUI.app"
fi
