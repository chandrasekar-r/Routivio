#!/usr/bin/env bash
# Build the xcodegen demo app against the generated local Swift package.
# The cache/CFFIXED_USER_HOME/sandbox flags are DSH-sandbox workarounds only.
set -euo pipefail

SPIKE="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

export CLANG_MODULE_CACHE_PATH=/tmp/blood-swift-cache/clang-module-cache
export SWIFTPM_MODULECACHE_OVERRIDE=/tmp/blood-swift-cache/swiftpm-module-cache
export CFFIXED_USER_HOME=/tmp/blood-swift-home
export SWIFTPM_DISABLE_SANDBOX=1
export SWIFT_BUILD_USE_SANDBOX=0
export TMPDIR=/tmp/blood-swift-tmp
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE" \
         "$CFFIXED_USER_HOME/Library/Caches" "$TMPDIR"

UDID="${UDID:-$(cat "$SPIKE/screenshots/simulator-udid.txt")}"
cd "$SPIKE/app"
xcodebuild -project RoutivioCoreDemo.xcodeproj -scheme RoutivioCoreDemo \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath ../build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  -IDEPackageSupportDisableManifestSandbox=1 \
  -IDEPackageSupportDisablePluginExecutionSandbox=1 \
  ENABLE_USER_SCRIPT_SANDBOXING=NO \
  'OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox' \
  build "$@"
