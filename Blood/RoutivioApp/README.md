# Routivio Blood app — Phase 4 UI migration (first slice)

This is the first all-Blood UI for Routivio: a Blood Native app with a native tab bar and four
screens, driven by Blood state. It grew out of the proven spike in `Spikes/blood-native/`.

| Tab | What it does |
| --- | --- |
| **Map** | `RNMapsMapView` Berlin map, live BVG radar (120 vehicles), top-line markers, count, header, search field, dock links to the other tabs |
| **Nearby** | Real `/locations/nearby` stops around Alexanderplatz (20 stops, distance, mode badge). Tap a stop → departures screen (`/stops/{id}/departures`, next 60 min: line, direction, HH:MM, delay, platform) |
| **Lines** | Every line currently seen in the radar with vehicle count and direction |
| **More** | About, data sources, credits — static cards |

All app code is Blood: `src/main.blood` (571 lines) + `src/main_tests.blood` (8 tests).
State, messages, decoders, mapping and screens live in one Blood state machine; the map is a
native `react-native-maps` view through `v.native`.

![Map tab](../../Docs/Blood/assets/blood-ui-map.png)
![Nearby tab](../../Docs/Blood/assets/blood-ui-nearby.png)

## Run

```sh
cd Blood/RoutivioApp
. ../scripts/blood-native-env.sh     # PATH, BLOOD_CC, BLOOD_WASM_LD, Expo home, Xcode
npm test                             # 8 Blood Native tests
npx expo start --host localhost      # then open in Expo Go (see below)
```

On this machine Expo Go is installed on the iPhone 18 Pro Max simulator:

```sh
xcrun simctl launch 5FA5E116-CC50-4948-97DB-B2FD68604DE7 host.exp.Exponent \
  --initialUrl http://127.0.0.1:8081
```

(Never `simctl openurl exp://…`: iOS shows an un-tappable “Open in Expo Go?” alert. The spike’s
FINDINGS.md documents the wasm-ld workaround and the Expo Go onboarding defaults.)

## Tests (8 passed)

- radar response → count, top lines, full line summaries
- map press → coordinate
- destination field updates state
- 20 s poll asks the radar again
- Nearby: open tab → nearby fetch → 3 stop rows → tap → `/stops/s1/departures` → 3 departures → back
- Lines: list shows both lines with correct live counts
- More: about cards render
- Map dock chips switch tabs

## What moved to Blood in this slice

- Tab shell and screen navigation (native `v.tabs` / `v.stack` / `v.screen`)
- New Blood decoders: `NearbyDto` → `NearbyRow` (BVG nearby), `DepartureDto` → `DepartureRow`
  (BVG departures, HH:MM from ISO string, delay, platform), plus `LineSummary` from radar movements.
- New state and messages: tab, nearby loading/failure/retry, open stop, departures loading.
- All three new screens (Nearby, stop departures, Lines) and the More screen are in Blood.

## Not done yet (see `../../Docs/Blood/migration-plan.md`)

- Real search (`Where to?` is a field only — no results/route flow yet).
- Line → map filter, stop → map, route planning screens, trip details.
- GPS: Nearby is fixed to Alexanderplatz (52.5219, 13.4132); `expo-location` not wired yet.
- Map parity: no 3D consists, camera follow, polylines, or label collision yet — markers only.
- Device release build / app size / TestFlight; widget, watch, alerts stay native for now.
- Android/browser tab icons: `native.Tab` currently sets `symbol` only (iOS SF Symbols).
