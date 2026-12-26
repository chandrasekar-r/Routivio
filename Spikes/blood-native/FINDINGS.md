# Blood Native spike — Routivio on an iOS simulator

**Date:** 2026-12-26 · **Task:** task-2 · **Workspace:** `/Users/rc/Downloads/BerlinLive/Spikes/blood-native`

## Bottom line

Blood Native 0.2.1 (alpha) runs a Routivio-flavoured native-UI screen on an iPhone simulator in Expo Go,
with a real `react-native-maps` Berlin map, live BVG radar data (`v.fetch` + `std.json.decode`), 20 s
`v.every` polling, a top-lines list, `RNMapsMarker` pins and a map-press handler.

- **Proof screenshot:** `screenshots/11-routivio-mapready-markers.png` — Berlin map, `Live BVG · 120`,
  `120 vehicles in view`, top lines, 4 coloured markers.
- Polling evidence: `screenshots/09-routivio-map.png` (117 at 11:46) → `screenshots/10-routivio-after-poll.png`
  (120 at 11:47); the count and top-lines list changed after the 20 s `v.every` tick.
- `npx blood-native test`: **4 passed** — radar decode/count, `view_event` `onPress`, field typing, poll timer.
- Native iOS staticlib compile (non-wasm path): `ios-sim-arm64` → `libbloodapp.a`, 1,601,544 B in 17.8 s.
- **Verdict:** realistic for a prototype / product slice; not yet a credible full Routivio replacement.
  The blocking gaps are the bespoke 3D vehicle rendering and per-frame camera follow (see the matrix below),
  plus an unvalidated release build (no CocoaPods in this environment).

## What was built

`routivio/` is a Blood Native app scaffolded with `npx blood-native new routivio` (template 0.2.1).
`routivio/src/main.blood` (204 lines) is a single-screen Routivio Berlin proof:

- **Map:** `v.native("map", "RNMapsMapView", MAP, ...)` — Berlin `initialRegion` (52.52, 13.405,
  latDelta 0.09 / lonDelta 0.12), `mapType: "mutedStandard"`, `userInterfaceStyle: "dark"`,
  compass/buildings/POIs, pitch+rotate+zoom enabled. It is the raw Fabric view (React's `MapView`
  wrapper is never loaded).
- **Header overlay:** lime R mark, `Berlin`, live line `● Live BVG · <count> · HH:MM`, LIVE-free (the
  Expo Go gear floats over the top-right — a LIVE chip was removed because the gear covered it).
- **Dock overlay:** `v.field` "Where to?" bound to `s.query`; chip row; large count
  (`vehicles in view`); `updated HH:MM`; up to 4 distinct lines, each a product-coloured badge +
  `→ direction`; a hint / last tapped coordinate line.
- **Live data:** `v.fetch("radar", native.Request { url: RADAR })` against
  `https://v6.bvg.transport.rest/radar?north=52.54&west=13.36&south=52.49&east=13.44&results=120&duration=30&frames=0&polylines=false&language=en&pretty=false`
  (~533 KB, 120 movements), decoded with `std.json.decode<Radar>` into typed structs (`Movement`, `Line`,
  `Loc`, `Stopover`; `location` is `Option<Loc>` because the API can send null). Count = all movements;
  top list = first 4 distinct `line.name` entries with their direction and location.
- **Polling:** `v.every("poll", 20000.0, .Tick)` → sets `loading = true`, which re-declares the fetch;
  `v.every("clock", 1000.0, .Second)` just re-draws the `v.clock()` HH:MM text.
- **Markers:** `RNMapsMarker` children of the map: `coordinate`, `title` (line), `description`
  (direction), with `v.prop_color("pinColor", line_color(product))` (tram red, subway blue, suburban
  green, bus purple, else lime). Only drawn while `s.map_ready` (see gotchas).
- **Map press:** `v.on_event("onPress") { move e => .MapPress(e.body.clone()) }` → decodes
  `{"coordinate":{latitude,longitude}}` → `s.tapped = "Tapped 52.5201, 13.4051"` (4 decimal rounding by
  hand). Verified in the test harness; a real finger tap could not be synthesised (see Blockers).

## Exact setup (copy/paste)

`env.sh` at `Spikes/blood-native/env.sh` + `tools/wasm-ld-zig.sh`. Every command needs these:

```sh
cd /Users/rc/Downloads/BerlinLive/Spikes/blood-native/routivio
source ../env.sh
# = XDG_CACHE_HOME=.../.blood-cache, PATH=.../.blood-toolchain/bin:$PATH,
#   BLOOD_CC=/usr/bin/clang, BLOOD_WASM_LD=.../tools/wasm-ld-zig.sh,
#   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer,
#   __UNSAFE_EXPO_HOME_DIRECTORY=.../.expo-home, EXPO_NO_TELEMETRY=1,
#   SIM=BA4B6673-3209-4674-B73D-27FBDC75C3A0
npx blood-native doctor    # exit 0 after the wasm fix
npx blood-native test      # 4 passed (14.7 s)

# dev server (background; do not pipe it to head/tail — a closed pipe kills Metro):
npx expo start --host localhost > ../expo-start.log 2>&1 &

# tap-free launch of Expo Go on the dedicated simulator:
xcrun simctl launch $SIM host.exp.Exponent --initialUrl 'http://127.0.0.1:8081'
xcrun simctl io $SIM screenshot ../screenshots/11-routivio-mapready-markers.png
```

The dedicated simulator was created because the originally assigned iPhone 17e was also used by
another teammate:

```sh
xcrun simctl create 'BloodNative-Spike' com.apple.CoreSimulator.SimDeviceType.iPhone-17e \
  com.apple.CoreSimulator.SimRuntime.iOS-27-0
# -> BA4B6673-3209-4674-B73D-27FBDC75C3A0 (stored in .sim-udid)
```

### Prerequisite 1 — the wasm-ld blocker, solved inside the workspace

`npx blood-native doctor` originally failed with:

> missing  WebAssembly clang      No clang that can write WebAssembly was found. Install one with
> `brew install llvm lld`, or install the Android NDK from Android Studio.

Root cause: Blood Native needs a **wasm32 clang + `wasm-ld`** to compile Blood to WebAssembly and then
`wasm2js` for Expo Go / hot reload. Apple's `/usr/bin/clang` can compile wasm32 (`--target=wasm32-unknown-unknown`),
but there is no `wasm-ld` on this machine; `/opt/homebrew` is not writable and its llvm/rust symlinks are
dangling. `wasm-ld` is **still required** even for `engine: "native"` dev hot-reload (only a pure release
build avoids it).

Workaround, all inside `Spikes/blood-native/` (no brew, no sudo):

```sh
python3 -m venv .venv
.venv/bin/pip install ziglang        # 0.17.1, 100.4 MB wheel -> .venv 434 MB
# Zig 0.17.1 embeds LLD 22.1.8 and exposes it as `zig wasm-ld`:
Z=$(ls .venv/lib/python*/site-packages/ziglang/zig | head -1)
$Z wasm-ld --version                # LLD 22.1.8
```

`tools/wasm-ld-zig.sh` is the one-line wrapper: it sets `ZIG_GLOBAL_CACHE_DIR` / `ZIG_LOCAL_CACHE_DIR`
inside the workspace (zig otherwise fails on unwritable `~/.cache/zig`) and runs `exec "$Z" wasm-ld "$@"`.

```sh
export BLOOD_CC=/usr/bin/clang                         # Apple clang compiles wasm32 fine
export BLOOD_WASM_LD=$PWD/../tools/wasm-ld-zig.sh      # replaces the missing wasm-ld
```

Setting both env vars makes blood-native's `findWasmTools()` accept the pair without probing for
`wasm-ld` on PATH (doctor then prints `ok WebAssembly clang /usr/bin/clang`; it does not re-check the
target when overridden). Inside a build, blood-native wraps clang with its own `wasm-cc.sh` (it does a
small `.ll` GEP text fix) and sets `BLOOD_NATIVE_CLANG` to our `/usr/bin/clang`.

Things that did **not** work: `zig cc --target=wasm32-unknown-unknown` (Zig 0.17 rejects the triple; only
`wasm32-freestanding` parses) and `zig cc` as the linker (rejects wasm-ld flags `--stack-first`,
`--export-if-defined`); `zig ld.lld` is ELF-only (no `-flavor wasm`). Use the real `zig wasm-ld` subcommand.

Also set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` or `xcodebuild -version` says
`xcode-select: error: tool 'xcodebuild' requires Xcode` (xcode-select points at CommandLineTools). After
that, doctor reports `ok Xcode Xcode 27.3`. JDK and Android NDK are missing — only needed for Android.

### Prerequisite 2 — Expo Go on the simulator, tap-free

`npx expo start --ios` could not be used as-is: (a) it picked the first booted simulator (lead's iPhone
18 Pro), and (b) `~/.expo` and `~/Library/Caches` are not writable, so its Expo Go download failed with
`EPERM ... /Users/rc/.expo/versions-cache/...`. What worked:

1. Redirect Expo's home: `export __UNSAFE_EXPO_HOME_DIRECTORY=.../.expo-home` (also `EXPO_NO_TELEMETRY=1`).
2. Download Expo Go 58.0.9 from the URL in `https://api.expo.dev/v2/versions/latest`
   (`sdkVersions["58.0.0"].iosClientUrl`):
   `https://github.com/expo/expo-go-releases/releases/download/Expo-Go-58.0.9/Expo-Go-58.0.9.tar.gz`
   (156,799,100 B). The tarball is the `.app` **contents at its root** (Info.plist, executable `Expo Go`,
   bundles), so wrap it in a directory named `ExpoGo.app`, then `xcrun simctl install $SIM ExpoGo.app`.
3. **Do not** use `xcrun simctl openurl $SIM exp://...`: iOS shows an un-tappable "Open in Expo Go?"
   alert that survives terminate and blocks the app. It has to be cleared by rebooting the simulator
   (`simctl shutdown` + `boot`). Instead launch Expo Go directly with a plain `http` URL:
   `xcrun simctl launch $SIM host.exp.Exponent --initialUrl 'http://127.0.0.1:8081'`.
4. Disable the Expo Go developer-menu onboarding sheet (it otherwise covers the app with a Continue
   button) via simulator defaults before launching:
   `xcrun simctl spawn $SIM defaults write host.exp.Exponent EXDevMenuIsOnboardingFinished -bool YES` and
   `... ExpoGoOnboardingFinished -bool YES`.
5. The blue **gear** button (Expo Go Dev tools, top right) still floats over the app. We removed our own
   top-right LIVE badge so it does not hide content. (`expo start --ios`'s URL has a
   `__expo_disable_fab=1` query parameter; it was not tried with `--initialUrl`.)

## Gotchas found while writing Blood

- Struct/enum fields need commas or newlines: `struct Line { name: str = "", product: str = "" }`.
- Blood 0.0.23: `let mut` was removed — write `let`; locals stay mutable until borrowed.
- `.len()` already returns `u64` (no `.to_u64()`); `to_u64()` is for other numeric types.
- Convention checking: passing an owned argument like `radar.movements` to a `view` parameter
  (`top_lines(movements: Vec<Movement>)`) must not say `move`.
- `v.accessibility_label(...)` exists in the GitHub repo's native library and docs, but **not** in the
  npm 0.2.1 `.blood-native/native` library installed by `new` (small docs/version drift). Only
  `v.label(...)` exists there (it labels the parent node, so it is not the field-after helper). Removed.
- Hot reload works: editing `src/main.blood` makes Metro's blood-native watcher rebuild and the app
  refresh. Rebuilds took **19.6–37.5 s** (cold 29.5 s) and the JS grew to **5.29 MB**. Reliable loop:
  terminate + `simctl launch ... --initialUrl` (a fresh launch, not a stale HMR state).
- **Markers only appear after the map is ready.** Mounting `RNMapsMarker` children in the same frame as
  the raw `RNMapsMapView` meant they did not show after a cold start (they happened to show after a hot
  reload because the map already existed). react-native-maps' own JS `MapView` delays children until
  `onMapReady`; the raw view does not. Fix: `v.on_event("onMapReady") { move _ => .MapReady }` →
  `s.map_ready = true` → draw markers only `if s.map_ready`. After that, the 4 pins appeared on a cold
  launch (screenshot 11). This is a real, non-obvious gotcha for any `v.native` map work.
- The map's `onMapReady` event did fire from the device (proved by markers rendering on cold launch).
  `onPress` could only be verified through the test harness (see Blockers).
- `std.json.decode` catches bad shapes (`catch { _ => ... }`); an unknown JSON field is skipped, a
  missing field takes its default, and `null` only decodes into an `Option`. We made `location` an
  `Option<Loc>` to be safe (the sampled 120-movement response had no nulls).

## Tests (blood-native test, 4 passed, 14.7 s)

`routivio/src/main_tests.blood`:

- `the radar response fills the live count and the top lines` — replies to `http.fetch` with a 3-movement
  sample; asserts count 3, top 2 distinct lines (M8, FEX), `page/header/titles/live/meta` contains 3,
  `page/dock/lines/line0/badge/name == "M8"`, `page/dock/stats/count == "3"`.
- `a map press reports its coordinate` — `t.view_event("page/map", "onPress", {"coordinate":...})` →
  `state.tapped == "Tapped 52.5201, 13.4051"` and the dock text equals it.
- `typing a destination updates the search field` — `t.type_text("page/dock/where", "Alexanderplatz")` →
  `state.query == "Alexanderplatz"`.
- `the poll timer asks the radar again` — reply → `t.wait(20000.0)` → loading true and another
  `http.fetch` call → reply again → loading false, count 3.

Template baseline before rewriting: 2 passed / 16.1 s.

## Timings and sizes (measured on this machine)

| Step | Command | Time | Result |
| --- | --- | --- | --- |
| Scaffold + npm install | `npx blood-native new routivio` | 22 s (489 packages) | app at `routivio/` |
| wasm toolchain install | `pip install ziglang` (in .venv) | ~5 s download + unpack | .venv 434 MB, zig 0.17.1 |
| wasm compile (template) | `blood build bn_host --emit cdylib --target wasm32-unknown-unknown -o ...` | 2.5 s | 359,486 B `.wasm` |
| wasm→JS (template) | `node node_modules/binaryen/bin/wasm2js … -O1` | 8.1 s | 3.4 MB JS |
| `blood check` | | <1 s | ok |
| `blood-native test` | | 14.7 s | 4 passed |
| first `expo start` blood build | | 29.5 s | `app.js` 3,242 KB (template) |
| first iOS JS bundle | Metro | 16.5 s | 748 modules |
| `expo install react-native-maps` | | 5.8 s | 1.29.11 |
| Routivio blood rebuilds | watcher | 19.6 / 23.2 / 37.5 s | `.blood-native/app.js` **5,286,916 B** |
| Routivio wasm compile | | 3.1 s | 563,583 B `.wasm` |
| native staticlib (`ios-sim-arm64`) | `node node_modules/blood-native/tools/build-native.mjs --project . --target ios-sim-arm64 --out /tmp/blood-native-ioslib` | 17.8 s | `libbloodapp.a` 1,601,544 B |


**Sizes:** `app.js` 5,286,916 B (.blood-native); template baseline 3,242 KB. `libbloodapp.a` 1.60 MB.
Expo Go 58.0.9: 150 MB tar, 445 MB installed (Expo Go is the dev container, not our app).
node_modules 461 MB; `.blood-native` 5.7 MB; whole `.blood-native` cache `.blood-cache` 528 MB,
`.cache` (Expo Go) 594 MB, `.venv` 434 MB, `.npm-cache` 530 MB. The app's own source is 204 + 41 lines.
A release build size was not measured (see Blockers).

## Can this carry Routivio's MapKit features?

Routivio's map (`Routivio/TransitMapView.swift`) is a `UIViewRepresentable` `MKMapView`: initial camera
pitch 48°, follow camera pitch 59° with heading; per-frame `map.convert` projection and CALayer-based
3D-looking bus/tram cars (multi-car consists, perspective); custom `MKPolylineRenderer` route ribbons;
`MKMarkerAnnotationView` pins; manual annotation management. react-native-maps on iOS is also MKMapView
(Apple Maps), so the base is promising — but its API is a small part of what Routivio uses.

| Routivio MapKit need | react-native-maps 1.29.11 on iOS | Blood Native access (tested?) |
| --- | --- | --- |
| Berlin map / initial region | `initialRegion`, `initialCamera` (center, heading, pitch, altitude) | `v.native` props JSON — **initialRegion tested**; initialCamera not |
| Dark map, muted look | `userInterfaceStyle: "dark"`, `mapType: "mutedStandard"` | **tested** (screenshot) |
| 3D pitch 48–59° | `pitchEnabled` + `initialCamera.pitch`; `setCamera` / `animateCamera` commands | props exist; camera commands via `cmds.view_call("page/map", "animateCamera", "[{…},300]")` is wired in host (`fabric.dispatchCommand`) but **not tested** |
| Heading follow camera (smoothed per-frame) | commands `setCamera`/`animateCamera`; `onRegionChange` gives only `region` + `isGesture` (no heading/pitch); `getCamera` is a promise via NativeAirMapsModule | Possible, but needs a JS-side loop; no built-in follow mode. **Not tested.** |
| Custom 3D vehicle models, per-frame projection/consists | **No** 3D models. `RNMapsMarker` has custom-view children (RN views), `getPointForCoordinate` is an async promise. No per-frame CALayer/projection API exposed. | **Major gap** — the bespoke 3D vehicles are not realistically portable without a custom native view/module. |
| Annotations, callouts | `RNMapsMarker`: coordinate, title, description, pinColor, tracksViewChanges; onPress; no built-in clustering | **tested** coordinate/title/pinColor; needed onMapReady gate; onPress via view_event test |
| Route polylines / polygons / circles | `RNMapsPolyline`, polygon, circle, heatmap, url tile (native names via codegen; `MapPolyline` etc. are JS wrappers) | raw `v.native` with the codegen view name is plausible; **not tested** |
| Map press → coordinate | `onPress` event `{coordinate:{latitude,longitude},position:{x,y},action?}` | handler decoded & verified by `view_event` test; real finger tap **not tested** |
| User location | `showsUserLocation`, `onUserLocationChange` | not tested |
| Custom MapKit (MKOverlayRenderer, CALayer cars, `map.convert`) | not exposed | needs an Expo native module / custom view; Blood has no Swift interop (`v.call` only Expo modules) |

Also note: react-native-maps on Android is Google Maps and needs an API key; an Expo Go-only prototype has
no custom native code, while any MapKit customisation would need a dev build + Expo module.

## Blockers / unknowns

- **No release build attempted.** `pod` is not installed (`which pod` → nothing), so `npx expo run:ios`
  / an Xcode build could not run. We did prove the Blood native staticlib compiles for the simulator:
  `node node_modules/blood-native/tools/build-native.mjs --project . --target ios-sim-arm64 --out /tmp/blood-native-ioslib`
  → `libbloodapp.a` 1,601,544 B in 17.8 s (Blood's `ios-sim-arm64` target; `ios-arm64` exists for devices).
  The podspec runs this in a script phase and links it. So the pieces exist, but the full Expo prebuild →
  pod install → xcodebuild → release (`engine: "native"`) path is **unvalidated here**.
  `engine: "native"` still needs wasm for dev (hot reload); only a release build avoids wasm.
  Our `.blood-native/app.release.js` is a 20-byte stub (only built on release bundling).
- **No real map tap.** Xcode 27 no longer ships `Simulator.app`; the simulator UI is `DeviceHub.app`
  (`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`, cua id `com.apple.dt.Devices`).
  `cua.getApp` for it returns `APP_APPROVAL_UNAVAILABLE` in delegated tasks, and lead could not approve.
  `xcrun simctl` has no tap command. `onPress` is verified through blood-native's `native.Test.view_event`
  (the intended no-phone test path), not a physical gesture. The same applies to camera/pitch gestures.
- **Android** not attempted (no JDK / NDK).
- **Expo Go gear** still overlays the top-right corner of screenshots (dev-only).
- Alpha risk: Blood Native is 0.2.1 (24 Dec 2026), Blood 0.0.23 is pre-alpha; docs drift from the npm
  library (`accessibility_label`); only simulator-tested upstream. Build loop is slow (20–38 s per save,
  5.1 MB dev JS).
- We did not test route polylines, camera commands, `cmds.view_call`, `onRegionChange`, callouts/clusters,
  or Android.

## Recommendation

1. **Use Blood Native for a prototype slice** (this spike) — the core loop (typed state → native views,
   fetch/decode/timers, react-native-maps via `v.native`, tests without a phone) works and the screen
   looks native. Fixes were mechanical once the wasm linker and Expo Go launch issues were solved.
2. **Do not commit to a faithful full Routivio rewrite in Blood Native** on this evidence. Its map ceiling
   is react-native-maps' public surface, not MapKit: pitched camera and annotations are fine, but the
   per-frame 3D cars, consists, perspective and camera-follow are custom MapKit work that would need a
   custom native module (possible in a dev build) and lose the point of the rewrite. Also the release
   path is unproven (CocoaPods missing) and the toolchain is brittle (wasm-ld workaround, alpha APIs).
3. If the team still wants Blood, the plausible architecture is: Blood Native for the app shell/logic,
   and a small Expo module exposing the existing MapKit map view (`UIViewRepresentable`-equivalent) or a
   GL map such as MapLibre for the vehicle layer. Treat the 3D map as a separate spike.
4. Before any decision, the next required checks are: install CocoaPods and run `npx expo run:ios
   --configuration Release` with `engine: "native"`; measure release size and startup; try one
   `cmds.view_call` camera command; try a route polyline overlay; and confirm an on-device `onPress`.

## Files in this spike (all under `Spikes/blood-native/`)

- `FINDINGS.md` — this file.
- `routivio/src/main.blood` — Routivio Berlin screen (204 lines).
- `routivio/src/main_tests.blood` — 4 tests (41 lines).
- `routivio/package.json`, `package-lock.json`, `app.json`, `metro.config.js` — from template;
  `react-native-maps: 1.29.11` added to dependencies. `routivio/AGENTS.md` from template.
- `routivio/workspace.blood`, `routivio/.blood-native/` — generated (native lib, host, `app.js`).
- `env.sh` — all env exports; `.sim-udid` — dedicated simulator UDID.
- `tools/wasm-ld-zig.sh` — the wasm-ld wrapper (solution); `tools/log-cc.sh`, `tools/log-ld.sh`,
  `tools/cc-args.log`, `tools/ld-args.log`, `tools/last.rsp` — the argument-capture evidence used to
  design the wrapper (blood-native's own `wasm-cc.sh` is untouched in node_modules).
- `screenshots/` — 01–11 evidence PNGs:
  - `05-template-after-onboarding-flag.png` — template app running (big 0, Tap).
  - `09-routivio-map.png` — Routivio screen, 117 vehicles (before poll).
  - `10-routivio-after-poll.png` — after the 20 s poll: 120 vehicles, list changed (RE1).
  - `11-routivio-mapready-markers.png` — **final proof**: 120 vehicles + 4 markers after onMapReady gate.
  - `06-routivio-first-try.png` is another teammate's SwiftUI demo that briefly occupied the shared
    simulator (not ours; kept for the record of the collision).
- `expo-start.log` — Metro/blood-native log from the session (contains build timings and early errors).
- `.venv/` (ziglang 0.17.1), `.cache/` (Expo Go 58.0.9 app + tar), `.blood-cache/`, `.npm-cache/`,
  `.zig-global-cache/`, `.expo-home/` — caches created to keep everything inside the workspace.
- `routivio/node_modules/` — 461 MB (installed by the scaffold).

## Exact commands used (high level)

```sh
# once, at repo root
mkdir -p Spikes/blood-native && cd Spikes/blood-native
export XDG_CACHE_HOME=$PWD/.blood-cache npm_config_cache=$PWD/.npm-cache
export PATH=/Users/rc/Downloads/BerlinLive/.blood-toolchain/bin:$PATH
npx -y blood-native@0.2.1 new routivio        # npm install included
python3 -m venv .venv && .venv/bin/pip install ziglang
# write tools/wasm-ld-zig.sh, env.sh (see above); chmod +x

cd routivio && source ../env.sh
npx blood-native doctor
npx expo install react-native-maps             # 1.29.11
npx blood-native test                          # 4 passed
npx expo start --host localhost > ../expo-start.log 2>&1 &
xcrun simctl launch $SIM host.exp.Exponent --initialUrl 'http://127.0.0.1:8081'
sleep 22 && xcrun simctl io $SIM screenshot ../screenshots/11-routivio-mapready-markers.png
```

## Environment quirks worth passing on

- `npm` itself failed with EPERM on `~/.npm` → set `npm_config_cache` and `npm_config_logs_dir` inside
  the workspace (only the first scaffold needs it; export with env.sh-ish prefix).
- `~/.expo` unwritable → `__UNSAFE_EXPO_HOME_DIRECTORY`; `~/Library/Caches/dotslash` unwritable →
  non-fatal RN DevTools warning (falls back).
- Xcode 27 has **no `Simulator.app`** (moved to Device Hub); `xcrun simctl` alone is enough for boot,
  install, launch, screenshot.
- The original iPhone 17e was occasionally hijacked by another teammate's install; the dedicated sim
  (BA4B6673…) avoids that. Screenshot 06 is that collision, not our app.
