#!/bin/sh
# BLOOD_WASM_LD wrapper: Zig 0.17.1 ships a real wasm-ld (LLD 22.1.8) as `zig wasm-ld`.
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ZIG=$(ls "$ROOT"/Spikes/blood-native/.venv/lib/python*/site-packages/ziglang/zig 2>/dev/null | head -1)
if [ -z "$ZIG" ]; then echo "wasm-ld-zig: zig not found (see Spikes/blood-native/FINDINGS.md)" >&2; exit 127; fi
export ZIG_GLOBAL_CACHE_DIR="$ROOT/Spikes/blood-native/.zig-global-cache"
export ZIG_LOCAL_CACHE_DIR="$ROOT/Spikes/blood-native/.zig-cache"
exec "$ZIG" wasm-ld "$@"
