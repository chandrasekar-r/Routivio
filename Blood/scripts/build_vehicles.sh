#!/usr/bin/env bash
# Build the native BloodKit vehicle renderer for the Xcode app.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
compiler="${BLOOD_VEHICLE_COMPILER:-$HOME/.blood/toolchains/v0.0.25/blood}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

cd "$root/Blood/RoutivioVehicles"
"$compiler" pkg fetch
"$compiler" test vehicles_tests.blood
for target in ios-arm64 ios-sim-arm64; do
    mkdir -p "$stage/$target/Headers"
    "$compiler" build routivio_vehicles --release --target "$target" \
        --rt-prefix rtv_runtime --emit staticlib \
        --emit-header "$stage/$target/Headers/RoutivioVehicles.h" \
        -o "$stage/$target/libRoutivioVehicles.a"
    cat > "$stage/$target/Headers/module.modulemap" <<'MODULE'
module RoutivioVehicles {
    header "RoutivioVehicles.h"
    link framework "Metal"
    link framework "QuartzCore"
    export *
}
MODULE
done
xcodebuild -create-xcframework \
    -library "$stage/ios-arm64/libRoutivioVehicles.a" -headers "$stage/ios-arm64/Headers" \
    -library "$stage/ios-sim-arm64/libRoutivioVehicles.a" -headers "$stage/ios-sim-arm64/Headers" \
    -output "$stage/RoutivioVehicles.xcframework"
destination="$root/Packages/RoutivioVehicles"
mkdir -p "$destination"
rsync -a --delete "$stage/RoutivioVehicles.xcframework/" "$destination/RoutivioVehicles.xcframework/"
