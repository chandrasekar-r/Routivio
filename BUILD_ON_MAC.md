# Building and testing Routivio on macOS

The iOS target supports iOS 17 and later. The project was built with Xcode 27.2. Use the full Xcode toolchain and a compatible iPhone simulator. Run the commands below from the repository root in zsh.

## Simulator

The bundled Radar and Vehicle XCFrameworks provide arm64 simulator slices only. Use an Apple Silicon Mac (or Apple Silicon CI runner); do not request an x86_64 simulator build.

Open `Routivio.xcodeproj`, select **Routivio**, choose a simulator and press **⌘R**. To build without launching, run

```zsh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Routivio.xcodeproj -scheme Routivio \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ./DerivedData ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
```

Alternatively, `zsh Scripts/build_and_run_simulator.sh` selects an available iPhone simulator, boots it, builds and launches the app. It requires Python 3 and writes diagnostic files under `Build/`.

## Physical device

Sign in with your Apple development account in Xcode. Create `Local.xcconfig` beside `Routivio.xcconfig` with your own team and a unique bundle identifier.

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
PRODUCT_BUNDLE_IDENTIFIER = com.example.yourname.Routivio
ROUTIVIO_COMPANION_BUNDLE_ID = com.example.yourname.Routivio
```

The project includes this file when present. The departure widget uses the same signing team, the app ID with a `.Departures` suffix, and the App Group in [the entitlements file](DepartureWidget/Entitlements.plist). For a fork, register an App Group under your development team and use its ID in both the entitlements and `SavedTransit.group`. Git ignores it. Keep automatic signing enabled, select your paired iPhone or iPad, and run. Allow location access while using the app to test GPS. Remove any preview arguments first.

## Offline checks

These are standalone Swift programs. The Xcode scheme has no XCTest target. The following commands build temporary executables with the macOS SDK.

Run `zsh Scripts/check_journey_origin.zsh` for the offline regression suite followed by a native simulator build.

```zsh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out=$(mktemp -d)
sources=(Routivio/{Models,APIModels,RoutingModels,TransitService,EuropeTransit,Drive,PlaceSearch,SavedTransit}.swift)
for test in RadarFailover BusMotion PlaceSearchChecks Compartments DepartureInformation SavedTransitChecks; do
  xcrun swiftc "${sources[@]}" "Tests/$test.swift" -o "$out/$test" && "$out/$test" || break
done
xcrun swiftc "${sources[@]}" Routivio/MapPolish.swift Tests/MapPolishChecks.swift \
  -o "$out/MapPolishChecks" && "$out/MapPolishChecks"
xcrun swiftc "${sources[@]}" Routivio/RoutingViewModel.swift Tests/JourneyOriginChecks.swift \
  -o "$out/JourneyOriginChecks" && "$out/JourneyOriginChecks"
```

- **RadarFailover** substitutes local HTTP responses to exercise errors, cancellation, stale data, cooldown, recovery and valid empty results.
- **BusMotion** samples the motion curve at 60 Hz with different reporting intervals and initial speeds. It checks continued movement through a delayed report and a stop at the confirmed endpoint.
- **PlaceSearchChecks** covers case- and accent-insensitive matching, bundled city ranking and deduplication, cache TTL and LRU eviction, viewport-biased cache keys, result merging and stable place IDs.
- **JourneyOriginChecks** injects an offline route provider to verify GPS defaults, explicit origin and map-center choices, separate search drafts, all three travel modes, missing GPS, equal endpoints, clearing a journey, and late responses after origin changes.
- **Compartments** checks car counts per mode, that trailing cars stay on a curved route at even spacing, clamp at the route start, and fall back to a straight line behind the heading without a route.

- **MapPolishChecks** checks that line isolation frames only the selected line's vehicles and loaded geometry (with a minimum frame and no move when nothing is live), that train diagrams match RollingStock (S-Bahn 8, U1–U4 8, U5–U9 6, MetroTram 7 sections, other trams 5, regional 5, none for bus or ferry, “Estimated” outside Berlin), and that station tags list distinct non-cancelled lines by mode, capped at 8.

- **DepartureInformation** checks cancellations, platform changes, notices and both Berlin occupancy formats. Optional JSON file arguments replay saved departure responses.

- **SavedTransitChecks** checks persistence, cached departures, the lift RSS parser, the step-free station filter, ride stop counts and share URLs. Pass a saved BrokenLifts RSS file to exercise the parser on real data.

## Optional network check

Use the same shell after defining `sources` and `out` above. This contacts Transitous for eight European cities. It also checks Vienna trip details, stops, departures and route planning. Results depend on service availability and time of day. Avoid running it in a loop.

```zsh
xcrun swiftc "${sources[@]}" Tests/EuropeSmoke.swift -o "$out/EuropeSmoke" && "$out/EuropeSmoke"
```

## Manual checks

1. Run with `-BerlinPreview` in Debug. Pan and rotate the map, then verify the city header, feed label and visible line list update.
2. Run with `-ViennaPreview` to check estimated movement. Use the console to compare the display callback intervals with actual vehicle movement. A parked vehicle may remain still while callbacks continue.
3. Remove preview arguments. Test both granted and denied location permission. Try a trip, a nearby departure and a route to a search result.
4. In **Where to?**, type a place name: suggestions should appear first, cached or bundled matches immediately, and the full result list shortly after. Choose a suggestion, then confirm routes load (Berlin uses Transitous with a VBB fallback).
   - Verify **From** initially shows **Current location**. Pan away from GPS, select a destination, and confirm the route still starts at GPS.
   - Tap **From**, search a different address or station and select it. Verify the destination is retained and the route starts at that selected place in Transit, Walk and Drive.
   - Change the start from the alternatives or itinerary screen, then check that the old route is cleared and the new alternatives use the selected origin.
   - Deny location access and verify that GPS routing shows a useful error rather than silently using the map center. Explicitly choose a place or **Use map center** and check routing still works.
   - Clear the route and confirm **From** returns to **Current location**. Run the above checks also in the Vienna preview.
5. To measure a visible bus near your real location in Debug, use `-GPSBusTest`. This widens the initial map and keeps the foreground test awake for up to 100 seconds. Remove the argument after testing.

## Apple Watch

The iPhone build includes the Routivio watch app for watchOS 10 and later. From
the watch, choose **Find nearby stops** to use the watch location or select the
Berlin Alexanderplatz board. The watch requests its own departure data.

## Push-enabled builds

For a paid Apple Developer team with Push Notifications enabled on the app ID,
set `ROUTIVIO_APP_ENTITLEMENTS = Routivio/Routivio.entitlements` in
`Local.xcconfig` and use the matching provisioning profile. Debug builds
request the APNs development environment. The default configuration also
builds on Personal Teams and includes the widget App Group. Configure the
[alerts Worker](web/README.md#saved-line-push-alerts-beta) to enable delivery.

### Map polish (frosted glass, line isolation, cinematic camera)

Run Debug with `-BerlinPreview` on an iOS 17 or 18 simulator and again on an iOS 26 simulator.

1. **Frosted chrome.** The header, weather, map menu button, zoom buttons and dock should show the map blurred through a dark tint. Sheets (Nearby, Lines, a stop, a trip) should show the blurred map behind them. On iOS 26 the chrome uses Liquid Glass. Turn on Settings → Accessibility → Display & Text Size → Reduce Transparency and confirm every panel and sheet becomes the opaque night colour.
2. **Line isolation.** Open **Lines** and pick a U-Bahn line. The camera should glide to frame every live vehicle of that line together with its loaded route, the base map should dim, other lines' vehicles and paths should disappear, and the selected line's paths should glow in its colour (U-Bahn tunnel sections keep the cyan dotted style). Tap the line chip to clear it: the dimming and glow should go away and plain paths return. Pick a line with no live vehicle in view and confirm the camera does not move.
3. **Station fly-to and tags.** Tap a stop marker. The camera should glide and tilt to the stop (heading kept) and, once departures load, a frosted tag with that stop's line codes in line colours should float above the marker. Close the sheet and confirm the tag disappears. Open a different stop and confirm the old stop's lines never appear on the new stop. With Reduce Motion on, the camera should jump instead of gliding.
4. **Train sheet.** Tap a moving S-Bahn: the sheet should show 8 small car blocks and "Typical 8-car formation · S-Bahn BR 481/483/484", the next stop with its time and a countdown, and **Follow vehicle**. Check U2 (8 cars), U8 (6), M4 (7 sections, joined), tram 12 (5 sections) and a bus (no diagram). Start Follow, reopen the vehicle sheet and confirm the button reads **Following · tap to stop** and stops Follow. With `-ViennaPreview`, a metro should show "Estimated 6-car train · Generic metro (default)".
5. Repeat 2–3 in **Satellite** and **Flat** map styles; in Flat the fly-to must stay at pitch 0.
