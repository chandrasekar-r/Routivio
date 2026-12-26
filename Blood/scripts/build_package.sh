#!/usr/bin/env bash
# Rebuild Packages/RoutivioRadar from Blood/RoutivioRadar (iOS device + simulator slices).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BLOOD="$ROOT/.blood-toolchain/bin/blood"
BLOOD_SWIFT="${BLOOD_SWIFT:-$ROOT/Spikes/blood-swift/tool-build/tool/blood_swift}"
WORK="$ROOT/Blood/.work"
OUT="$ROOT/Blood/.build"
PKG="$ROOT/Packages/RoutivioRadar"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$ROOT/.blood-cache}"
export BLOOD_STD_STORE=0
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

if [ ! -x "$BLOOD_SWIFT" ]; then
  echo "blood_swift not found at $BLOOD_SWIFT; run Spikes/blood-swift/scripts/build_tool.sh once." >&2
  exit 1
fi
export BLOOD_IOS_SDK="${BLOOD_IOS_SDK:-$(xcrun --sdk iphoneos --show-sdk-path)}"
export BLOOD_IOS_SIMULATOR_SDK="${BLOOD_IOS_SIMULATOR_SDK:-$(xcrun --sdk iphonesimulator --show-sdk-path)}"

if [ ! -d "$WORK/std" ]; then
  echo "Missing $WORK/std; run Blood/scripts/test.sh once to create the std workspace." >&2
  exit 1
fi
rsync -a --delete "$ROOT/Blood/RoutivioRadar/" "$WORK/routivio_radar/"
mkdir -p "$OUT"
cd "$WORK"

"$BLOOD" build routivio_radar.c_api.shim_root --target ios-sim-arm64 --emit staticlib \
  --emit-header "$OUT/RoutivioRadar.h" -o "$OUT/libRoutivioRadar-ios-arm64-simulator.a"
"$BLOOD" build routivio_radar.c_api.shim_root --target ios-arm64 --emit staticlib \
  --emit-header "$OUT/RoutivioRadar.h" -o "$OUT/libRoutivioRadar-ios-arm64.a"

cd "$ROOT"
"$BLOOD_SWIFT" validate --schema Blood/RoutivioRadar/RoutivioRadar.binding --header "$OUT/RoutivioRadar.h"
"$BLOOD_SWIFT" generate --schema Blood/RoutivioRadar/RoutivioRadar.binding --header "$OUT/RoutivioRadar.h" \
  --out "$PKG" --release --platforms ios
"$BLOOD_SWIFT" package --module RoutivioRadar --out "$PKG" \
  --headers "$PKG/Sources/CRoutivioRadar" \
  --slice "ios-arm64=$OUT/libRoutivioRadar-ios-arm64.a" \
  --slice "ios-arm64-simulator=$OUT/libRoutivioRadar-ios-arm64-simulator.a" \
  --platforms ios
echo "ok: packages rebuilt -> Packages/RoutivioRadar"
