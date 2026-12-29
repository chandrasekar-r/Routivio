#!/bin/zsh
# Offline route regression suite followed by a native simulator build.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if ! command -v xcodebuild >/dev/null || ! command -v xcrun >/dev/null; then
  print -u2 "Full macOS Xcode is required for these checks."
  exit 1
fi

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
sources=(Routivio/{Models,APIModels,RoutingModels,TransitService,EuropeTransit,Drive,PlaceSearch,SavedTransit}.swift)

for test in RadarFailover BusMotion PlaceSearchChecks Compartments DepartureInformation SavedTransitChecks; do
  xcrun swiftc "${sources[@]}" "Tests/$test.swift" -o "$out/$test"
  "$out/$test"
done
xcrun swiftc "${sources[@]}" Routivio/RoutingViewModel.swift Tests/JourneyOriginChecks.swift \
  -o "$out/JourneyOriginChecks"
xcrun swiftc "${sources[@]}" Routivio/MapPolish.swift Tests/MapPolishChecks.swift -o "$out/MapPolishChecks"
"$out/MapPolishChecks"
"$out/JourneyOriginChecks"

xcodebuild -project Routivio.xcodeproj -scheme Routivio \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$out/DerivedData" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build

# Optional CI runtime smoke check; reuse the build instead of compiling twice.
if [[ "${ROUTIVIO_SIMULATOR_SMOKE:-0}" == 1 ]]; then
  device="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; d=json.load(sys.stdin)["devices"]; print(next(x["udid"] for k,items in reversed(list(d.items())) if "SimRuntime.iOS-" in k for x in items if x["name"].startswith("iPhone") and x["isAvailable"]))')"
  xcrun simctl boot "$device" || true
  xcrun simctl bootstatus "$device" -b
  app="$out/DerivedData/Build/Products/Debug-iphonesimulator/Routivio.app"
  bundle="$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")"
  xcrun simctl install "$device" "$app"
  xcrun simctl launch "$device" "$bundle" -BerlinPreview
  sleep 12
  xcrun simctl spawn "$device" launchctl list | awk -v bundle="$bundle" '$1 ~ /^[0-9]+$/ && index($0,bundle) { found=1 } END { exit !found }'
  screenshot="${ROUTIVIO_SMOKE_SCREENSHOT:-$ROOT/Build/native-design-smoke.png}"
  mkdir -p "$(dirname "$screenshot")"
  xcrun simctl io "$device" screenshot "$screenshot"
  print "PASS: Simulator app installed, launched and remained running."
  if [[ "${ROUTIVIO_DESIGN_SCREENS:-0}" == 1 ]]; then
    zsh Scripts/check_design_screens.zsh "$device" "$bundle" "${ROUTIVIO_DESIGN_SCREEN_DIR:-$ROOT/Build/design-screens}"
  fi
fi
