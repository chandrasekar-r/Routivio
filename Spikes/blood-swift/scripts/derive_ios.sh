#!/usr/bin/env bash
# Derive the Swift package + 2-slice XCFramework for RoutivioCore (ios family).
set -euo pipefail

SPIKE="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$SPIKE/../.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export XDG_CACHE_HOME=/tmp/blood-swift-cache
export BLOOD_STD_STORE=0

"$SPIKE/tool-build/tool/blood_swift" derive \
  --checkout /tmp/blood-research/blood \
  --package "$SPIKE/routivio_core" \
  --module RoutivioCore \
  --out "$SPIKE/generated/RoutivioCore" \
  --blood "$REPO/.blood-toolchain/bin/blood" \
  --platforms ios \
  "$@"
