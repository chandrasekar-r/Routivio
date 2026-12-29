#!/bin/zsh
# Validate every redesigned native screen using actual SwiftUI views with
# DEBUG-only fixtures, simulator screenshots, and Vision text recognition.
set -euo pipefail
device="$1"
bundle="$2"
output="$3"
mkdir -p "$output"
checker="$(mktemp -d)"
trap 'rm -rf "$checker"' EXIT
xcrun swiftc Tests/DesignScreenOCR.swift -o "$checker/ocr"
failed=0
while IFS='|' read -r screen expected secondary; do
  print "Checking $screen"
  xcrun simctl launch --terminate-running-process "$device" "$bundle" -BerlinPreview -DesignSmoke "$screen"
  verified=0
  for attempt in 1 2 3 4; do
    sleep 4
    xcrun simctl io "$device" screenshot "$output/$screen.png"
    if "$checker/ocr" "$output/$screen.png" "$expected" "$secondary"; then
      verified=1
      break
    fi
  done
  if [[ "$verified" != 1 ]]; then
    print -u2 "FAIL: $screen"
    failed=1
  fi
done <<'SCREENS'
map|8 vehicles|Where to
search|Where to|Current location
origin|Starting point|Current location
routes|Choose a route|Show selected route
details|Potsdamer Platz|Show route
nearby|Nearby stops|Alexanderplatz
departures|Departures|Upcoming departures
modes|Transport modes|Done
lines|Active lines|Show all visible lines
follow|Following|Potsdamer Platz
empty|No vehicles in this view|Where to
trip|Trip tracker|Potsdamer Platz
SCREENS
exit "$failed"
