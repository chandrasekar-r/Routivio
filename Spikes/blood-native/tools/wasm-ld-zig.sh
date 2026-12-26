#!/bin/sh
# BLOOD_WASM_LD wrapper: Zig 0.17.1 ships a real `wasm-ld` (LLD 22.1.8) reachable as `zig wasm-ld`.
ROOT=/Users/rc/Downloads/BerlinLive/Spikes/blood-native
ZIG=$(ls "$ROOT"/.venv/lib/python*/site-packages/ziglang/zig 2>/dev/null | head -1)
if [ -z "$ZIG" ]; then echo 'wasm-ld-zig: zig not found under .venv' >&2; exit 127; fi
export ZIG_GLOBAL_CACHE_DIR="$ROOT/.zig-global-cache"
export ZIG_LOCAL_CACHE_DIR="$ROOT/.zig-cache"
exec "$ZIG" wasm-ld "$@"
