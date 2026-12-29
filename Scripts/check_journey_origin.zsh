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
  -derivedDataPath "$out/DerivedData" CODE_SIGNING_ALLOWED=NO build
