#!/bin/bash
# Builds PanelSense in Release and assembles build/PanelSense.app
set -euo pipefail
cd "$(dirname "$0")/.."
ARCHS=()
if [ "${UNIVERSAL:-0}" = "1" ]; then ARCHS=(--arch arm64 --arch x86_64); fi
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} 2>&1 | grep -v -E "^\[|Compiling|Build complete|Write|Emitting" || true
BIN=$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/PanelSense
APP=build/PanelSense.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PanelSense"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -d Resources/Assets ] && cp -R Resources/Assets/. "$APP/Contents/Resources/" || true
codesign --force --sign - --identifier com.panelsense.app "$APP" >/dev/null 2>&1
echo "Built $APP"
