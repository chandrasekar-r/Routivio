#!/bin/sh
# Environment for the Blood Native app on this machine (source it).
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$ROOT/.blood-toolchain/bin:$PATH"
export XDG_CACHE_HOME="$ROOT/Spikes/blood-native/.blood-cache"
export BLOOD_CC=/usr/bin/clang
export BLOOD_WASM_LD="$ROOT/Blood/scripts/wasm-ld-zig.sh"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export EXPO_NO_TELEMETRY=1
export __UNSAFE_EXPO_HOME_DIRECTORY="$ROOT/Spikes/blood-native/.expo-home"
