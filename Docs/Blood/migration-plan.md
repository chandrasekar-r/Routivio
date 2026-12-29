# All-Blood migration plan — UI included

> The Expo plan below records the prototype. The current iOS migration uses the standalone
> Xcode target and keeps MapKit and the system extensions working while app logic moves to Blood.
> BloodKit now draws the 3D vehicle layer in the Xcode app. Blood defines the meshes, zoom
> scaling and Street camera transition. MapKit supplies the ground projection, and the app
> uses its existing route matching and Follow camera updates.

Status: started 2026-12-26 after Phase 1 (radar core) landed. This is the plan for the
next stage: move the remaining data/state logic and the whole app UI into Blood.

## Goal and definition of done

**Goal.** Ship the Routivio iOS app as a **Blood Native** app: every screen, interaction, state
transition and data transformation is written in Blood. Swift/Objective-C survives only as thin
platform capability shims (MapKit view, CoreLocation, notifications …).

**Definition of done (v1 all-Blood app):**

- Every screen reachable in the current SwiftUI app has a Blood Native counterpart: Map, search →
  results → route comparison, Lines, Nearby, departures, trip details, route details, saved,
  About/alerts settings.
- All API decoding and state logic runs in Blood (shared `Blood/RoutivioCore` module + app state).
- The main map is a native `MKMapView` hosted through `react-native-maps`, with vehicle rendering
  and follow camera handled by a native view module driven from Blood.
- `npx blood-native test` covers each screen/state transition; device release build passes; the
  SwiftUI app is retired (widget/watch/push remain Swift extensions).

**What "everything" does not mean.** iOS system surfaces (WidgetKit, WatchKit, APNs registration,
Live Activities) are not re-authorable in Blood today and stay Swift. Those are extensions, not
app screens. The web/Android apps are out of scope for this plan.

## Where we are

| | Done | Evidence |
| --- | --- | --- |
| Research + route decision | Route A core first, Route B (Blood Native) UI endgame | `Docs/Blood/README.md` |
| Phase 1 — Berlin radar decode in Blood | `Blood/RoutivioRadar` + generated XCFramework in Swift app | `Blood/README.md` |
| Performance | radar decode path 22.4× faster (6.3 ms → 0.28 ms) | `Blood/bench/README.md` |
| UI proof | Blood Native screen: map + live BVG radar + 120 vehicles + markers + tests | `Spikes/blood-native/` |
| Device install | Debug build installed on RC’s iPhone 17 Pro | device screenshot |

Snapshot: Blood owns ~445 production lines (the radar decode); the Swift app is ~6,100 lines in 22
files. So ~7% of the app is Blood; **the UI is 0% Blood today** (the spike is a prototype, not the app).

## Target architecture

```
Blood/RoutivioApp        Blood Native app: screens, state, on/draw, tests (Expo SDK 58 / RN 0.88)
Blood/RoutivioCore       pure Blood logic shared by app + tests (decoders, geometry, motion, search)
        │  v.fetch / v.call / v.native (host bridge)
        ▼
Expo host (JS runtime only)  ← dev path runs Blood compiled to JS (Expo Go)
        │  Fabric / native modules
        ▼
iOS platform shims (thin):  RNMapsMapView, ExpoLocation, custom RoutivioVehicles view,
                            optional MapKit search/directions module, haptics, filesystem
        │
Swift extensions (out of scope for UI): WidgetKit, WatchKit, APNs, Live Activity
```

Rules:
- New app code goes in Blood only. No new Swift screens.
- A native module is allowed only for a capability Blood cannot express (map rendering, location).
- The old SwiftUI app stays buildable as reference until parity, then it is deleted from the app target.
- `Blood/RoutivioCore` never imports UI; it is unit-tested with `blood test`; app state is tested with
  `npx blood-native test`.

## Workstreams / screen inventory

| Screen / feature | Source today | Blood destination | Notes |
| --- | --- | --- | --- |
| Map + vehicle layer + follow camera | TransitMapView, Components, Drive | `RoutivioApp` map tab + native vehicle view | hardest; needs `RoutivioVehicles` module |
| Header / feed state / city | ContentView, AppViewModel | Blood state + view | radar display is Phase 1 |
| Where to? search | PlaceSearch, RoutingViewModel | Blood search screen + geocoder | use Transitous/OSM geocoder in Blood; MapKit search later optional |
| Route comparison + route details | RoutingModels/Views | Blood screens + `RoutivioCore` routing | VBB/Transitous decoders move to Blood |
| Lines & departures | LinesAndStops, TransitService | Blood Lines/Nearby screens | BVG departures decoder in Blood |
| Nearby stops | LinesAndStops, TransitService | Blood Nearby tab | `/locations/nearby` decoder |
| Trip details | TripAndAbout, TransitService | Blood screen | `/trips/{id}` decoder |
| Saved transit | SavedTransit | Blood state + storage (`v` save via file system) | App Group defaults stay Swift only for widget share |
| Alerts settings / APNs | SavedLineAlerts | Blood settings UI; Swift owns registration | APNs stays native |
| Ride activity | RideActivity, AppViewModel | Swift native module (ActivityKit) | system surface |
| Widget, watch | DepartureWidget, WatchDepartures | stay Swift | out of scope for UI rewrite |
| Weather | WeatherService | Blood tiny decoder | open-meteo |
| Lifts / notices / occupancy | SavedTransit, APIModels | Blood decoders | move with data layer |

## Phases

### Phase 2 — remaining data layer in Blood (in progress)
Port, in order: nearby stops; departures; trip; VBB journeys; Transitous (EuropeWindow, shape);
weather; lift RSS; place text matching; route line matching; viewport/geometry helpers.
Acceptance: recorded fixtures decode identically to Swift; tests in `Blood/RoutivioCore`; old Swift
decoders deleted once no longer used by the fallback path.

### Phase 3 — motion + geometry in Blood
Port `Street`, `Drive.pose`, `FollowPose`, `RollingStock`, `Consist` from `Drive.swift` /
`Components.swift`; Web-Mercator map points replace `MKMapPoint`. Golden traces must match the
current Swift output. The Swift map still consumes this during the transition.

### Phase 4 — Blood Native app shell + non-map screens
- Create `Blood/RoutivioApp` from the proven spike: tabs (Map, Nearby, Lines, More), state machine,
  tests. This change starts it.
- Build screens: Nearby (+ stop departures), Lines (+ line detail), Search/results → route options,
  Trip details, About/alerts. Replace MapKit search with a Blood HTTP geocoder.

### Phase 5 — map parity
- Basemap: `RNMapsMapView` via `v.native` (proven: Berlin map, region, markers, onPress).
- Polylines: `RNMapsPolyline`; stops: `RNMapsMarker`; state-driven camera via `cmds.view_call`.
- Vehicle layer: a custom Expo view module `RoutivioVehicles` that draws the 3D consists / label
  collision / follow-camera the current `Director` does, with poses computed in Blood.
- Location: `expo-location` (call `getCurrentPositionAsync`, listen to updates).
- Fallback if the native vehicle module slips: ship markers first (2D), then add the module.

### Phase 6 — parity, device release, cutover
- `npx expo run:ios --configuration Release` with `engine: native`; device install; measure size,
  cold start, frame time; TestFlight.
- Retire the SwiftUI app target; keep the widget/watch/push extensions.
- Rollback: the SwiftUI app stays in git history/tag until parity sign-off.

## Native modules required (and their owners)

| Module | Why | Status |
| --- | --- | --- |
| `react-native-maps` | MKMapView basemap, markers, polylines, camera | in spike (Expo Go) |
| `expo-location` | GPS + permission | to add |
| `RoutivioVehicles` | per-frame 3D consists, follow camera, label collision | to write (Swift/ObjC view + Expo module) |
| optional MapKit search/directions | parity for Where to? and walking/driving | optional (HTTP geocoder first) |
| expo-haptics / expo-file-system | feedback, saved state | already in template |

## Risks / guardrails

- Blood Native is alpha (0.2.1): pin versions, vendor host, avoid relying on docs over npm types.
- Release path (CocoaPods) is unvalidated on this machine; Phase 6 needs CocoaPods/Xcode build.
- Map parity is the gate: do not delete the SwiftUI map until the vehicle module is at parity.
- The Blood dependency matrix is churny: keep generated packages committed; pin 0.0.23.
- Don’t migrate widget/watch/APNs; they are genuinely native.

## This change (start of Phase 4)

`Blood/RoutivioApp` is the first all-Blood UI app: the proven Blood Native map screen plus a tab
shell and first non-map screens (Nearby stops + departures, Lines, About) with tests. See
[`../../Blood/RoutivioApp/README.md`](../../Blood/RoutivioApp/README.md).
