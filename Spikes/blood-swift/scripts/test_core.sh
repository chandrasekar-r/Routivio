#!/usr/bin/env bash
# Run the routivio_core Blood tests in a workspace copy of std + pkg/abi + package.
set -euo pipefail

SPIKE="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$SPIKE/../.." && pwd)"
export XDG_CACHE_HOME=/tmp/blood-swift-cache
export BLOOD_STD_STORE=0
export PATH="$REPO/.blood-toolchain/bin:$PATH"

rsync -a --delete "$SPIKE/routivio_core/" "$SPIKE/dev-workspace/routivio_core/"
cd "$SPIKE/dev-workspace"
# Scoped on purpose: bare `blood test` also runs std + abi (116 tests, 4m29s).
blood test routivio_core/routivio_core.blood "$@"
