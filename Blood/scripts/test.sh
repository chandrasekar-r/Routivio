#!/usr/bin/env bash
# Run the RoutivioRadar Blood tests in a workspace copy of std + the package.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BLOOD="$ROOT/.blood-toolchain/bin/blood"
WORK="$ROOT/Blood/.work"
BLOOD_SRC="${BLOOD_SRC:-/tmp/blood-research/blood}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$ROOT/.blood-cache}"
export BLOOD_STD_STORE=0

if [ ! -d "$WORK/std" ]; then
  mkdir -p "$WORK"
  if [ ! -d "$BLOOD_SRC/std" ]; then
    echo "Blood checkout not found at $BLOOD_SRC; set BLOOD_SRC or clone anomalyco/blood there." >&2
    exit 1
  fi
  cp -R "$BLOOD_SRC/std" "$WORK/std"
  printf 'Workspace { members: ["std", "routivio_radar"] }\n' > "$WORK/workspace.blood"
fi

rsync -a --delete "$ROOT/Blood/RoutivioRadar/" "$WORK/routivio_radar/"
cd "$WORK"
exec "$BLOOD" test routivio_radar/radar_tests.blood "$@"
