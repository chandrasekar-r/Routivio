# Rewriting Routivio in Blood — research, options and starting plan

> Status: Phase 0 research complete; **Phase 1 Berlin radar slice implemented** (2026-12-26). This is the lead's synthesis; spike details live in
> [`porting-matrix.md`](porting-matrix.md), `Spikes/blood-native/FINDINGS.md`, `Spikes/blood-swift/FINDINGS.md`
> and `Spikes/ui-ios/FINDINGS.md`. Numbers marked “planned” are estimates, not commitments.

## TL;DR

- **Blood can run on iOS today, but not as a standalone app executable.** Its iOS targets
  (`ios-arm64`, `ios-sim-arm64`) emit only a **static library** (plus IR). An Xcode app still has to
  host it — either a normal SwiftUI/MapKit app calling Blood through a Swift package, or a
  React Native/Expo host driven by the community **Blood Native** runtime.
- **The realistic first step is a hybrid, not a big-bang rewrite.** The app's moat (MapKit camera,
  Core Animation 3D consists, Apple surfaces such as widgets/watch) is Swift/Apple-bound; the
  data, geometry, motion and state layer is portable Blood.
- **Recommended primary path:** put the pure logic in a Blood package, generate a Swift package +
  XCFramework with the official `tools/blood-swift`, and call it from the existing SwiftUI app.
  This can ship incrementally and each piece is testable with `blood test`.
- **If the goal is “the UI is written in Blood”:** the only usable route is the third-party
  **Blood Native** (Expo SDK 58 / React Native Fabric) framework, with `react-native-maps` for the
  map. It is alpha (no real-device proof yet) and cannot reproduce the current 3D vehicle art
  without extra native modules. Official `pkg/ui` + `ui.ios` is real but undocumented and missing
  image uploads on iOS, so it cannot draw the map today.

---

## 1. What Blood is (v0.0.23, 2026-12-24)

Blood is Anomaly's MIT-licensed systems language: compile-time ownership, typed effects
(`needs`/`fails`), structured concurrency, `@derive` code generation, a self-hosted compiler and
batteries included libraries (UI, HTTP, SQL, JSON, audio, …). It is **early pre-alpha**: no
backward-compatibility promise before 1.0; the ownership checker has known gaps; its crypto/TLS
are unaudited. Treat it as an experiment, not production infrastructure.

Facts that matter for an iOS rewrite (from the v0.0.23 tree in `/tmp/blood-research/blood`):

| Fact | Evidence |
| --- | --- |
| iOS device and simulator are real codegen targets: `ios-arm64` → `arm64-apple-ios17.4`, `ios-sim-arm64` → `arm64-apple-ios17.4-simulator` | `docs/targets.md` |
| iOS targets emit only `staticlib` + `ir` (no exe/dylib/cdylib). An Xcode app links the archive | `docs/targets.md` Notes |
| iOS deployment floor is **17.4** (raised from 17.0 in 0.0.23) | `releases/v0.0.23.md` |
| Cross-compiling needs a macOS host + Xcode SDK (`DEVELOPER_DIR`-compatible) | `docs/targets.md` |
| Native UI is `pkg/ui`: desktop windows, web (wasm), Android and **iOS via `ui.ios.Surface` + a UIKit host** | `docs/guide/ui.md`, `pkg/ui/ios/surface.blood` |
| The iOS host (`pkg/ui/ios/BloodViewController.m` + `pkg/ui/mac/metal_mac.m`) renders through Metal; text input is mirrored to a hidden `UITextField`; accessibility and touch drag are wired | source |
| iOS host **does not implement image uploads** (`Blood iOS: image uploads unavailable`), so map tiles/images cannot be drawn with `pkg/ui` today | `BloodViewController.m` |
| No MapKit binding exists anywhere in the Blood repository | grep |
| Apple FFI is possible: `extern service` for C symbols, ObjC classes/selectors, `c_sources`, `frameworks`, callbacks; `pkg/objc` has CG/ObjC helpers | `docs/guide/ffi.md`, `pkg/objc/` |
| Blood ships an official Swift-binding generator (`tools/blood-swift`) that produces a Swift 6 package, C header/modulemap, `@derive(abi.Swift)` wrappers and an XCFramework for iOS device + simulator | `tools/blood-swift/README.md` |
| There is no official iOS app template or sample in the repo; wiring `pkg/ui` to iOS is on the app author | repository grep + spike |
| A third-party project, **Blood Native**, offers a full Blood-written UI path through Expo/Fabric, incl. a tested `react-native-maps` example | github.com/erkamyaman/blood-native |

## 2. Four ways to get Routivio running on iOS with Blood

| # | Route | What is written in Blood | iOS host | Rewrite cost | Risk |
| --- | --- | --- | --- | --- | --- |
| **A** | **Blood core + Swift shell** | Pure models, decoding, geometry, motion, state | Existing SwiftUI + MapKit app, via generated XCFramework | Low → medium, incremental | Low–medium (new tooling, but Swift UI untouched) |
| **B** | **Blood Native app** | The whole UI + state + logic | Expo + React Native Fabric (`react-native-maps` for map) | High | High (alpha, 3D art gap, 30 MB runtime) |
| **C** | **Official `pkg/ui` iOS** | Whole UI drawn by Blood's GPU renderer | UIKit `BloodViewController` + Metal | Very high | High (undocumented host glue; no image upload for map) |
| **D** | **Blood web app in WKWebView** | UI + logic via `pkg/ui/web` (wasm) | WKWebView | Medium | Not native; MapKit unavailable; App Store review risk |

### A. Blood core + Swift/MapKit shell (`blood-swift`) — recommended first step

`tools/blood-swift` is in the Blood repo. Derived mode (`@derive(abi.Swift)`) reads a Blood package's
typed facts and emits: the C header from the compiler, a module map, a Swift 6 wrapper, a SwiftPM
package, and an XCFramework with `ios-arm64` + `ios-arm64-simulator` slices. Swift gets normal
value types, enums, errors and async twins. It is the lowest-risk way to put real Blood code into
the shipping app without giving up MapKit.

Constraints you must design around (from `tools/blood-swift/README.md`): derived mode supports
fixed-width ints, `f32`/`f64`, `bool`, flat records, fieldless enums and read-only `str` inputs; it
refuses `Option`, generics, payload enums, `str` returns, throws/`needs` functions and `mut`
parameters (those need the explicit schema mode, which is also supported).

### B. Blood Native — the only practical “all UI in Blood” route

`erkamyaman/blood-native` (independent, MIT, 315 stars, made 24–25 Dec 2026) compiles Blood into
three engines: JavaScript for Expo Go/hot reload, a native static library for release iOS builds,
and wasm for browser preview. It drives React Native's Fabric renderer directly — React never
runs — with native views, screens, tabs, lists, fields, switches and animation. `v.native` embeds
other native views by name; the guide's example is `react-native-maps`'s `RNMapsMapView`.

Why it is attractive: screens, state, logic, motion and tests are all Blood; iOS release is real
machine code, not JS. Why it is not a drop-in. The map experience is the risk: the current map
uses custom Core Animation 3D trains, custom MKMapView camera do, display-link motion and
MapKit projection math — react-native-maps cannot do that without a custom native module.

### C. Official `pkg/ui` + `ui.ios.Surface` — real, but not useful for this app’s map

`pkg/ui` has a GPU-drawn UI toolkit with layout, text, controls, accessibility, input and
animation; iOS is a listed target through `ui.ios.Surface`. But there is no app template, the
host glue must be supplied by the app (it expects exported `blood_ios_open/event/snapshot`), the
iOS host lacks image uploads (so map tiles), and there is no MapKit bridge. It is a candidate for
small settings/list chrome later, not a way to rebuild the map now.

### D. WebAssembly in a WebView — included for completeness

`pkg/ui/web` can compile the same UI to wasm and run it in a browser. Wrapping that in a WKWebView
gets “Blood on iOS” cheaply but loses native MapKit, performance, gestures, accessibility, widget
and watch integration. Not recommended for Routivio.

## 3. What the spikes proved (evidence)

Three independent spikes ran in parallel on 2026-12-26 against a clean checkout (`main` @ `de29e40`) on an Apple Silicon Mac — Xcode 27.3 / iOS 27 simulator runtime / Blood 0.0.23. **All three routes produced a working simulator proof.** Details, commands and error logs are in each spike's `FINDINGS.md`.

| Route | Verdict | What was proven on an iPhone simulator | Evidence |
| --- | --- | --- | --- |
| **A. blood-swift core + SwiftUI/MapKit shell** | ✅ **proven, recommended first step** | Swift 6 app with MapKit reads real values chosen by Blood through the generated XCFramework | [demo.png](../../Spikes/blood-swift/screenshots/demo.png) · [FINDINGS](../../Spikes/blood-swift/FINDINGS.md) |
| **B. Blood Native (Expo/Fabric) all-Blood UI** | ✅ **proven (Expo Go, dev engine)** | A Blood screen with a native `react-native-maps` Berlin map, live BVG radar decode, 120 vehicles, polling and markers | [11-routivio-mapready-markers.png](../../Spikes/blood-native/screenshots/11-routivio-mapready-markers.png) · [FINDINGS](../../Spikes/blood-native/FINDINGS.md) |
| **C. official `ui.ios.Surface`** | ✅ **proven (UI only)** | A Blood-drawn Metal screen; taps, switch, text field + keyboard, snapshot restore, a11y, vector canvas | [04-after-taps.png](../../Spikes/ui-ios/shots/04-after-taps.png) · [FINDINGS](../../Spikes/ui-ios/FINDINGS.md) |

### A. Blood core → SwiftUI/MapKit via `blood-swift` — proven

- Built the `blood_swift` tool from `tools/blood-swift` (the README's opt-in-workspace recipe) and generated a Swift 6 package **`RoutivioCore`** plus **`CRoutivioCore.xcframework`** from a Blood package with 4 flat records + 7 `@derive(abi.Swift)` functions: haversine distance, bearing, angle delta, follow-turn yaw, drive ramps, drive profile (from `Drive.swift`) and a BVG radar summary decoded with `std.json` from the 22.7 KB live sample. **9 Blood tests pass**.
- `blood_swift derive --platforms ios` took 27–35 s and produced both iOS slices (`ios-arm64` + `ios-arm64-simulator`, minos 17.4, 1.6 MB total).
- A small SwiftUI + MapKit app (`Spikes/blood-swift/app`) links the local Swift package and calls the Blood-generated Swift API. On an iPhone 17e simulator it displayed **2481.4 m**, **255.48°**, **56 % · 11.38 m/s**, **0.0906 rad** and **5 vehicles · 10 delayed / 20 stopovers / max 120 s** — the values asserted by the Blood tests — in **562 µs for all 7 Blood calls** (Debug simulator; clean app build 21 s, incremental 3–8 s). 7 `_bloodswift_routivio_core_*` symbols were found in the app dylib.
- Gotchas: SwiftPM's nested sandbox needed `CFFIXED_USER_HOME` + `IDEPackageSupportDisableManifestSandbox=1` / `PluginExecutionSandbox=1` (or `OTHER_SWIFT_FLAGS=-disable-sandbox`); linking Blood raises the deployment floor to iOS 17.4 (4 entries in `project.pbxproj`); the derived ABI is deliberately small (no arrays/`Vec`, no `str` returns, no `Option`/`fails`/`needs`/`mut` — use the explicit schema or a JSON-string boundary for those; `Street`'s `[MKMapPoint]` cannot cross as-is).
- Integration is a documented, unapplied recipe: copy `generated/RoutivioCore` → `Packages/RoutivioCore`, add a local package reference to the Routivio target, bump the deployment target, `import RoutivioCore` (see [FINDINGS §8](../../Spikes/blood-swift/FINDINGS.md)).
- This is the only route that leaves the existing MapKit/3D-vehicle experience untouched while putting real Blood code into the app.

### B. Blood Native — proven on the simulator via Expo Go, with a real native map

- Scaffolded `Spikes/blood-native/routivio` with `blood-native@0.2.1` (Blood 0.0.23, Expo SDK 58, RN 0.88.2) and got it running in **Expo Go** on an iPhone 17e simulator. The missing `wasm-ld` was solved inside the workspace with **Zig 0.17.1's lld** (`pip install ziglang`, a `zig wasm-ld` wrapper via `BLOOD_WASM_LD`); the Expo Go URL prompt and dev-menu onboarding were bypassed with `--initialUrl` and a defaults write.
- The Routivio-flavoured screen (`src/main.blood`, ~204 lines) draws a native **`RNMapsMapView`** (`react-native-maps` 1.29.11) over Berlin, fetches the real BVG radar, decodes it with `std.json`, shows **“Live BVG · 120”**, the top lines and four coloured `RNMapsMarker` pins, and polls every 20 s (proven by 117 → 120). `npx blood-native test` → **4 passed** (decode/count, `view_event` onPress, field typing, poll timer); the native non-wasm iOS staticlib also compiles (`libbloodapp.a`, 1.6 MB, 17.8 s).
- This is the only proven “the UI is written in Blood” route. It is also an alpha third-party framework: the screen above runs through Expo Go's JS engine (dev path); the release build uses the native static library; the map is the native MapKit basemap but **not** the current 3D consists/camera-follow experience. See the gap table in [`porting-matrix.md`](porting-matrix.md#33-gap-table--if-react-native-maps-fabric-is-embedded-via-blood-native).
- Limits found: no release build was attempted (CocoaPods is missing here; `engine: native` is unvalidated); a real finger map tap could not be synthesised (Xcode 27 has no Simulator.app; `onPress` verified via the test harness); markers need an `onMapReady` gate on cold start; the dev rebuild is 20–38 s for a 5.1 MB JS bundle; Blood Native 0.2.1 docs already drift from the npm package.

### C. Official `ui.ios.Surface` — proven, but it is a UI-only path

- Built a Blood staticlib for `ios-sim-arm64` (3.0 MB), linked it with the repo's `BloodViewController.m` + `metal_mac.m` via one `xcrun --sdk iphonesimulator clang` command (no Xcode project), installed on an iPhone 17 simulator. **No host stubs were needed**: the reachable Surface path references only four `blood_ui_*` symbols, all implemented by `BloodViewController.m`.
- On device: Metal-rendered text/buttons/switch/field; **two real touch-path taps → counter 0 → 1 → 2**; snapshot save/restore across kill+relaunch; keyboard + committed field text (“Alexanderplatz”); accessibility elements; vector canvas; SF Symbol icon.
- The glue is small but undocumented: four `blood_ios_open/event/snapshot/close` exports, state in `std.hot.box`, `ui.ios.route_with` per event, `frame_with` on `EV_TICK`, an editor byte budget in `requests`, `BLOOD_IOS_SIMULATOR_SDK`, and a UIKit `UIApplicationSceneManifest` (iOS 27 traps without it). **A latent bug in v0.0.23: `ui.ios.route_with` drops `EV_COMMIT`/`EV_PREEDIT` text** — the app must decode it and call `HostEvent.ime_input` + `window.input_with` itself.
- Limits: **no image uploads** (`Blood iOS: image uploads unavailable`), no MapKit/native-view slot (one CAMetalLayer), host implements 7/59 `WindowHost` functions, single window, main thread. A vector canvas map renders, but there is no map-tile/pinch-zoom/MapKit path: **not viable for Routivio's map screen today**.

### What is still *not* proven

- **A physical iPhone or signed archive.** All evidence is simulator-only; no Apple Developer signing/team was used. Blood Native's README itself says real-device was not tried.
- **A Blood Native release build with the native engine** (machine code) or its app-size/main-thread behaviour; the spike used the Expo Go JS dev path. CocoaPods is not installed here, so `npx expo run:ios` / EAS could not be tried.
- **MapKit parity through Blood Native** (60 fps motion, 3D consists, projection, label collision, MapKit search/directions) — see the gap table; it needs a native module.
- **`pkg/http`/TLS on iOS**; all networking in the proofs ran through Swift URLSession (A) or the host's `v.fetch` (B).
- **Android / web ports** (out of scope today; Blood itself also targets Android arm64 and wasm).

## 3.1 Phase 1 implemented — Berlin radar decode now runs in Blood (2026-12-26)

The first production slice was integrated after the research:

- **Blood package `Blood/RoutivioRadar`** — one explicit-schema function
  `radar_decode(request string) -> string throws RoutivioRadarError` (C symbol `rv_radar_decode`).
  `radar.blood` owns: root shape (object or `[]`), movement → stopover → vehicle mapping via
  `std.json`, timestamp freshness, the `bvg:` prefix, line/operator/colour mapping, stopover ids,
  dates, delays and platforms, occupancy + notices (remark codes), 4-corner trapezoid viewport
  clipping, and statuses `ok | stale | decodeFailed | badRequest`. Seven `blood test` cases cover
  the live 22.7 KB sample and edge cases (empty, stale both sides, bad JSON, locationless, occupancy).
- **Generated Swift package `Packages/RoutivioRadar`** — `blood_swift generate` + `package` from
  the binding schema: a Swift 6 `radarDecode(_:) throws -> String` wrapper and a 2-slice (device +
  simulator) XCFramework, linked into the Routivio target via a local Swift package reference in
  `Routivio.xcodeproj`.
- **Swift bridge `Routivio/RadarBlood.swift`** — encodes request JSON (body, prefix, `now`, viewport
  corners), calls `RoutivioRadar.radarDecode`, maps response JSON to `Vehicle` / `Stopover` /
  `ServiceInformation`. `TransitService` calls it through a small `RadarCoreBridge` hook; the
  original Swift decoder remains the fallback and is what standalone checks use (they do not link
  the package). `RoutivioApp.init` installs the bridge.
- **Deployment target** raised 17.0 → 17.4 for the project + Routivio target (Blood's fixed iOS
  floor); the widget stays 17.0. `Routivio/RadarBlood.swift` is the only new app source file.
- **Verified:** `Blood/scripts/test.sh` → 6 pass · `Blood/scripts/build_package.sh` regenerates the
  package · xcodebuild simulator build succeeds · app launches with `-BerlinPreview` and the log
  reads `RoutivioRadar: Blood decoded 5 vehicles from 5 movements` · header reads `Live BVG · 5`
  (an earlier poll: 8) · all six standalone Swift checks still pass. Screenshot:
  [`assets/phase1-live-bvg.png`](assets/phase1-live-bvg.png).
- **Still Swift for now:** UI-level line/mode/route filters (`AppViewModel.displayedVehicles`), the
  BVG→VBB failover/cooldown and 5 s poll schedule, URLSession, and trip polyline hydration (radar
  requests use `polylines=false`). That is the planned Phase 1 boundary; the next slice is Phase 2.

## 3.2 Performance — measured: decode ≈22× faster after moving mapping/date parsing to Blood

Microbenchmark on the live 22.7 KB sample (500–1000 iterations after warm-up, `swiftc -O`, Blood
`--release`; details in [`../../Blood/bench/README.md`](../../Blood/bench/README.md)):

| Stage | Before | After |
| --- | ---: | ---: |
| Swift JSONDecoder decode | 227 µs | 255 µs |
| Swift map + filter | 5385 µs | 6040 µs |
| **Swift full path** | **5599 µs** | **6300 µs** |
| Blood C decode | 121 µs | 154 µs |
| Swift decode of Blood response JSON | 90 µs | 121 µs |
| Swift map Blood response | 5369 µs | 5.4 µs |
| **Blood full path** | **5577 µs** | **281 µs** |
| **End-to-end speedup** | **1.00×** | **≈22.4×** |

Before: Phase 1 returned ISO date strings and Swift ran `DateParser` (`ISO8601DateFormatter`) for
every stopover — ~5.3–6.0 ms dominated, so Blood was performance-neutral. After: Blood parses the
dates with `std.time.parse_rfc3339` and returns epoch seconds (`arrivalEpoch` …); Swift builds
`Date(timeIntervalSince1970:)` directly and its map step drops to ~5 µs. Repeated runs measured
Swift 6.08–6.85 ms vs Blood 258–299 µs (22.4–23.5×). Remaining cost: Blood C decode ~154 µs +
Swift decode of the response JSON ~121 µs.

## 3.3 All-Blood UI migration plan (Phase 4 started)

See [`migration-plan.md`](migration-plan.md) for the plan to move the rest of the data/state and the
whole UI into Blood. The first Phase 4 slice is the new all-Blood app in
[`../../Blood/RoutivioApp/`](../../Blood/RoutivioApp/README.md): a native tab shell with Map, Nearby
(+ stop departures), Lines and More screens — see screenshots
[`assets/blood-ui-map.png`](assets/blood-ui-map.png) and [`assets/blood-ui-nearby.png`](assets/blood-ui-nearby.png).

## 4. Recommendation and plan

### Decision after the spikes

- **Do route A first (blood-swift core + existing SwiftUI/MapKit shell).** It is the only route
  that leaves the map, 3D vehicles and Apple integrations untouched while putting real, tested
  Blood code in the shipping app. The spike proved the full loop: Blood functions → generated
  Swift package + XCFramework → MapKit app on the simulator.
- **Keep route B (Blood Native) as the explicit UI endgame track.** Its spike is the first
  all-Blood Routivio screen on iOS (Berlin map + live BVG data). Treat it as a prototype: before
  any parity promise, design the missing native module for vehicle motion/3D and prove a release
  build on a device. It is the only realistic way to eventually say “the UI is written in Blood”.
- **Do not use route C (official `ui.ios.Surface`) for the map.** It works on the simulator for
  UI-only screens (a good option if you ever want a non-map Blood screen without Expo), but it has
  no image uploads and no MapKit/native-view slot in v0.0.23.

### Phase 0 — done this turn: evidence + decision record
- Blood 0.0.23 installed in-workspace; iOS simulator staticlib build verified.
- Spikes A/B/C ran on the simulator (proofs above; commands + error logs in `Spikes/*/FINDINGS.md`).
- Module-by-module porting matrix: [`porting-matrix.md`](porting-matrix.md).
- Local setup quirks for this machine: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`;
  `BLOOD_IOS_SIMULATOR_SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)`; use a workspace
  `XDG_CACHE_HOME` because `~/.cache` is not writable in this sandbox; Homebrew is read-only.
  Toolchain is at `.blood-toolchain/bin/blood`.

### Phase 1 — Berlin radar slice (✅ implemented 2026-12-26; see §3.1)
**Goal: the Berlin radar live map with a line filter, on route A.**

1. Extend `Spikes/blood-swift/routivio_core` into a real `RoutivioCore` package: `Coordinate`,
   `TransitProduct`/`TransitLine`/`Stopover`/`Vehicle`/`ServiceInformation`, `RadarViewport`
   (`intersectsServiceArea`, `tooWide`, `contains`), the BVG/VBB radar DTO decode with its sharp
   edges (bare `[]` empty response, `realtimeDataUpdatedAt` within −300…+60 s, `bvg:` prefix,
   all-movements-without-location decode failure, viewport clipping) and the line/product filter.
2. Boundary for the first slice: Swift keeps URLSession, the 5 s poll and the BVG→VBB failover; it
   sends the viewport + filter JSON in and receives vehicles JSON out (explicit `.binding` schema
   with a JSON string boundary; derived mode refuses `str` returns/`Option`/payload enums).
3. Add Blood tests mirrored from `Tests/RadarFailover.swift` and golden parity against
   `/tmp/radar-sample.json` (live 5-movement BVG reply).
4. Wire it to one production consumer (the radar refresh path) behind a feature flag; keep the
   Swift decoder alongside until the simulator parity screenshot is clean.

**Exit criteria (met):** Blood decode == Swift decode for the sample (ids incl. `bvg:`, line names/products,
coords ≤1e-6, next stops); live Berlin feed → Blood → unchanged `Director` → animated vehicles;
header reads `Live BVG · N`; line/mode filters agree with the count; `blood test` + `xcodebuild`
green; the six existing standalone checks still pass.

*What landed differs in two small ways:* the package is `Blood/RoutivioRadar` (a new explicit-schema
package rather than an extension of the derived spike package), and the UI-level line/mode filter
remained Swift on the Blood-decoded vehicles.

### Phase 2 — rest of the data layer (est. 2–4 days)
Departures/trip/stop DTOs; Transitous decoders (`shape`, `EuropeWindow`, `map/stops`, `stoptimes`,
`trip`, `plan`); weather; lift RSS parser; place text matching/directory/cache; VBB journey DTOs +
`RouteLineMatcher` + `aroundRoute`. Mirror `DepartureInformation`, `PlaceSearchChecks`,
`SavedTransitChecks`; add an optional shadow mode that decodes the same bytes in Swift and Blood
and logs divergence. Exit: recorded fixtures decode identically; old Swift decoders deleted for
migrated calls.

### Phase 3 — motion and geometry (est. 2–4 days)
Port `Street`, `Drive.pose`, `FollowPose`, `RollingStock`, `Consist.poses/forward/tangent`; replace
`MKMapPoint`/`MKMapPointsPerMeterAtLatitude` with an own Web-Mercator `MapPoint` and
`points_per_metre(latitude)` matched to MapKit's constants; port the `BusMotion` and `Compartments`
checks. Integrate at one consumer (the Swift `Motor` asks Blood for pose/consists) behind an A/B
switch. Exit: golden pose trace matches within epsilon; simulator visual unchanged while following.

### Phase 4 — state, then the UI decision gate (size unknown)
Move view-model state (selection, mode/line filters, viewport→radar scheduling, feed state) into a
Blood record + message loop; SwiftUI stays the renderer. The 31 `@Published` fields of
`AppViewModel` become one state record with explicit messages (no Combine in Blood).

**Blood Native parallel track (start only after Phase 1):** our prototype already shows the route is
real. Before promising the map: write a native module plan for the 3D vehicle layer / 60 fps motion
and test a release build on a device. Otherwise keep the map in SwiftUI and consider Blood Native
only for non-map sheets (Lines / Nearby / Trip / About). `ui.ios` is an option for small non-map
Blood-drawn screens without Expo (see `Spikes/ui-ios` for the working glue).

### Phase 5 — parity, then flip the default
Widgets/watch/alerts/activity remain Swift (WidgetKit/WatchKit). Only flip the app entry when the
Blood path covers the core map workflow.

## 5. Risks and guardrails

| Risk | Mitigation |
| --- | --- |
| Blood is pre-alpha; syntax/API churn | Pin `blood` 0.0.23 per project; commit generated XCFramework inputs/outputs deliberately; keep Blood behind a narrow Swift facade |
| Ownership checker gaps / unaudited crypto | Do not move secrets/auth/TLS into Blood yet; use it for pure math/parsing/state |
| `blood-swift` derived-mode limits | Design flat records and primitive returns; use explicit binding schema or JSON-string boundary for `Option`/throws/str returns |
| iOS 17.4 floor from Blood runtime | Raise the app target from 17.0 to 17.4 when linking Blood (all six configs); record the requirement |
| Blood Native is third-party alpha | Treat as prototype; pin `blood-native` 0.2.1 + Expo 58 / RN 0.88.2; audit the host; verify a device release build |
| Map parity (3D vehicles, camera, pitch) | Do not promise Blood Native parity until a native module plan exists; keep MapKit shell |
| Blood on iOS needs undocumented host glue | The three spikes document exact recipes; route C adds a scene manifest (iOS 27), editor-budget and IME-text glue |
| Toolchain mismatch (validated Xcode 27.2 vs this 27.3) | Spikes ran green on 27.3; keep the toolchain pinned and re-run Phase 0 checks on upgrades |
| Licensing | Blood and blood-native are MIT; keep notices. MapKit/data providers unchanged |

## 6. Repository map for this research

| Path | What |
| --- | --- |
| `Docs/Blood/README.md` | This report: options, evidence, decision, plan |
| `Docs/Blood/porting-matrix.md` | 21-file module inventory, API flow, MapKit gap table, detailed phase plan |
| `Spikes/blood-swift/` | Route A proof: Blood `routivio_core`, generated XCFramework, SwiftUI demo app, FINDINGS.md |
| `Spikes/blood-native/` | Route B proof: blood-native Routivio Berlin screen, FINDINGS.md, screenshots |
| `Spikes/ui-ios/` | Route C proof: official `ui.ios.Surface` + UIKit host app, FINDINGS.md, screenshots |
| `Blood/RoutivioRadar/` | **Phase 1** Blood source: decode, C shim, binding schema, 7 tests |
| `Blood/scripts/` | `test.sh`, `build_package.sh` |
| `Packages/RoutivioRadar/` | generated Swift 6 package + iOS XCFramework linked by `Routivio.xcodeproj` |
| `Routivio/RadarBlood.swift` | Swift bridge to the generated RoutivioRadar module |
| `Docs/Blood/assets/phase1-live-bvg.png` | live simulator screenshot (`Live BVG · 8`) |

## 7. References

- Blood: https://github.com/anomalyco/blood — README, `docs/targets.md`, `docs/guide/ui.md`, `docs/guide/ffi.md`
- `tools/blood-swift/README.md` (Swift bindings/XCFramework) and `pkg/ui/ios/surface.blood`
- Blood v0.0.23 release notes
- Blood Native: https://github.com/erkamyaman/blood-native (README, docs/GUIDE.md, docs/ARCHITECTURE.md)
- Routivio: README.md, BUILD_ON_MAC.md, `Routivio/*.swift`, `Tests/*.swift`

