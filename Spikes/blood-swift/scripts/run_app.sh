#!/usr/bin/env bash
# Install the built app, launch it, wait for map tiles, take the proof screenshot.
set -euo pipefail

SPIKE="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
UDID="${UDID:-$(cat "$SPIKE/screenshots/simulator-udid.txt")}"
APP="$SPIKE/build/DerivedData/Build/Products/Debug-iphonesimulator/RoutivioCoreDemo.app"

xcrun simctl install "$UDID" "$APP"
xcrun simctl terminate "$UDID" dev.routivio.spike.routiviocoredemo 2>/dev/null || true
xcrun simctl launch "$UDID" dev.routivio.spike.routiviocoredemo
sleep "${WAIT:-20}"
xcrun simctl io "$UDID" screenshot "$SPIKE/screenshots/demo.png"
