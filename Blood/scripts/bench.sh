#!/usr/bin/env bash
# Radar decode microbenchmark: Swift JSONDecoder path vs the Blood RoutivioRadar path.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BLOOD="$ROOT/.blood-toolchain/bin/blood"
WORK="$ROOT/Blood/.work"
OUT="$ROOT/Blood/.build"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$ROOT/.blood-cache}"
export BLOOD_STD_STORE=0
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/routivio-blood-build/clang-module-cache}"
export TMPDIR="${TMPDIR:-/tmp/routivio-blood-tmp}"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$TMPDIR" "$OUT"

if [ ! -d "$WORK/std" ]; then
  echo "Missing $WORK/std; run Blood/scripts/test.sh once." >&2; exit 1
fi
rsync -a --delete "$ROOT/Blood/RoutivioRadar/" "$WORK/routivio_radar/"
cd "$WORK"
"$BLOOD" build routivio_radar.c_api.shim_root --target macos-arm64 --emit staticlib --release \
  --emit-header "$OUT/RoutivioRadar-macos.h" -o "$OUT/libRoutivioRadar-macos-arm64.a"
cd "$ROOT"
swiftc -O -module-cache-path "$CLANG_MODULE_CACHE_PATH" Blood/bench/main.swift \
  Routivio/Models.swift Routivio/APIModels.swift "$OUT/libRoutivioRadar-macos-arm64.a" \
  -o "$OUT/radar_bench"
exec "$OUT/radar_bench" "$ROOT/Blood/bench/radar-sample.json" "${1:-500}"
