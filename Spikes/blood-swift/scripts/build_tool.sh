#!/usr/bin/env bash
# Build tools/blood-swift (Blood v0.0.23) from a disposable checkout layout.
# Verified 2026-12-26: load 16s, build 2s, output 3.4 MB.
set -euo pipefail

SPIKE="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$SPIKE/../.." && pwd)"
BLOOD="${BLOOD:-$REPO/.blood-toolchain/bin/blood}"
CHECKOUT="${CHECKOUT:-/tmp/blood-research/blood}"
WORK="$SPIKE/tool-build/work/checkout"
TOOL="$SPIKE/tool-build/tool/blood_swift"
DB="$SPIKE/tool-build/db-apple"

# Required in this sandbox: the cache must live outside the git checkout, and
# the bundled std-store must be hidden because the checkout has its own std/.
export XDG_CACHE_HOME=/tmp/blood-swift-cache
export BLOOD_STD_STORE=0
mkdir -p "$XDG_CACHE_HOME" "$SPIKE/tool-build/tool"

rm -rf "$WORK" "$DB"
mkdir -p "$WORK/tools"
cp -R "$CHECKOUT/std" "$WORK/std"
cp -R "$CHECKOUT/tools/blood-swift" "$WORK/tools/blood-swift"
printf 'Workspace { members: ["std", "tools/blood-swift"] }\n' > "$WORK/workspace.blood"

"$BLOOD" --db "$DB" load "$WORK"
"$BLOOD" --db "$DB" build blood_swift.main --dev -o "$TOOL"
"$TOOL" targets --platforms ios
