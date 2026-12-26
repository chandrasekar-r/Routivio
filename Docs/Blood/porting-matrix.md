# Routivio → Blood porting matrix

> Read-only engineering map of the Routivio iOS app for a Blood rewrite (2026-12-26).
> Baseline: `main` @ `de29e40` (2026-12-25); 21 files / 5,906 LOC in `Routivio/*.swift`; iOS deployment target 17.0; Xcode 27.3 / SDK 27.3.
> Analysis only: no builds were run and no app source was changed. Route names are spelled out because the task brief and the lead README letter them differently:
> **blood-swift/shell** = Blood core as an XCFramework inside the existing SwiftUI + MapKit app; **Blood Native** = the third-party Expo/Fabric all-Blood UI route; **ui.ios.Surface** = the official `pkg/ui` Metal-drawn UI.
> Spike evidence lives in `Spikes/*/FINDINGS.md`; this file is the code map those results should be read against.
> Blood reference: v0.0.23 (`/tmp/blood-research/blood`), `tools/blood-swift`, `pkg/ui`, `blood-native@0.2.1`.

## 0. TL;DR

- **Size/shape.** 21 files, 5,906 LOC in `Routivio/*.swift` (+ 484 LOC `Tests/`, a 188-LOC widget and a 126-LOC watch app). 10 files import MapKit (3,652 LOC, 62%). The layer that cannot be substituted is 1,323 LOC (22%): `TransitMapView` 471 + `Components` 553 + `Drive` 299.
- **Best Blood seam.** ≈1.8–2.0k LOC is pure value logic — DTO decode, viewport geometry, MOTIS polyline decode and time interpolation, `Drive`/`Consist` math, search text/directory/cache. It already has a harness (`Tests/*.swift`, six standalone executables).
- **MapKit is the gate.** The app needs (a) 4-screen-corner viewport projection on a pitched/rotated map, (b) per-frame screen-space placement and Core Animation 3D consists for ≤160 vehicles, (c) MapKit-only search / directions / reverse geocoding. Blood has no MapKit binding; none of the three routes supplies (a)–(c) today.
- **Data is well specified.** 3 transit hosts (BVG, VBB, Transitous) + Open-Meteo + BrokenLifts + optional user alerts worker; all GET except alerts. The sharp edges — `[]` empty radar, `realtimeDataUpdatedAt` freshness, `bvg:` prefix, trapezoid filtering, nextStopovers, MOTIS time-interpolation — are enumerated in §2 and already pinned by tests.
- **Blood Native can host react-native-maps** (`v.native(..., "RNMapsMapView", ...)`; its guide lists that name), which covers camera pitch/heading, markers, polylines and region events. It does not cover screen-space projection, 60 fps animation, 3D consists or label collision — a Blood Native map is a simpler 2D product, not parity.
- **blood-swift is the safest first route**, but its derived ABI is deliberately small: no Option, generics, handles, payload enums, `str` returns, `fails`/`needs` or `mut` in `@derive(abi.Swift)`. Use a JSON-string boundary or explicit schema for the first slice. Linking Blood raises the iOS floor to 17.4 (app is 17.0).
- **Recommendation: blood-swift/shell first** with the Berlin radar live-map slice (decode → filter → existing map). Make Blood Native the UI endgame only once a native-module plan for the vehicle layer exists; `ui.ios.Surface` cannot host MapKit and its iOS host rejects image uploads (no map tiles).

## 1. File inventory

**Class legend.** **PURE** = value logic (decode, geometry, motion); direct Blood candidate, CoreLocation/MKMapPoint helpers need local replacements. **GLUE** = stateful I/O/orchestration (`URLSession`, tasks, `UserDefaults`, caches); port only with a bridge, or keep Swift behind a Blood API. **APPLE** = Apple-framework-bound (MapKit, Core Animation, CoreLocation, ActivityKit, UserNotifications, WidgetKit); stays native unless rebuilt. **UI** = SwiftUI view code; re-authored in the chosen Blood UI route, or kept in the Swift shell. Rows marked *split* name the line boundary.

| File (LOC) | Responsibility / key symbols | Apple deps | State | Class |
|---|---|---|---|---|
| `APIModels.swift` (340) | transport.rest/MOTIS DTOs → domain: `RadarResponseDTO`, `MovementDTO.vehicle()`, `LineDTO`, `StopDTO`, `StopoverDTO`, `DepartureDTO`, `TripDTO`, `FeatureCollectionDTO`/`GeoJSONCoordinates`, `WeatherResponseDTO` | Foundation (+`CLLocation.distance` via `Coordinate.location`, 3 m boarding-point dedupe :135) | stateless | **PURE** |
| `AppViewModel.swift` (734) | Central app state: viewport→radar polling + failover/backoff (:342-498), vehicle/line/route filters (:184-231), selections/sheets, route-path hydration (:502-553), weather (:305-323, 555-576), GPS stops (:54-95), departures cache (:686-715), follow + Live Activity (:104-145) | ActivityKit, Combine, CoreLocation, MapKit (`MKCoordinateRegion`, reverse geocode :295-303), SwiftUI, WidgetKit | `@MainActor ObservableObject`, 31 `@Published`, ~66 Task refs + several caches | **GLUE** |
| `Components.swift` (553) | `Motor: UIControl` vehicle marker; `Livery`; 3D `CATransformLayer` car/consist builders (:135-309); schedule/receive/advance motion (:313-448); camera-aware placement (:468-540); extend hit test (:543-552); label badge | MapKit (`MKMapPoint`), UIKit, QuartzCore | per-vehicle view state, many CALayers | **APPLE** |
| `ContentView.swift` (331) | `Lens` camera controller (:4-25); `Atlas` root screen: header/menu/weather/controls/dock/sheets; scene-phase lifecycle; GPS-follow; focus/route camera hooks; debug harness | SwiftUI, MapKit (`MKMapCamera`, `MKMapRect`, coordinate) | view `@State`, `@AppStorage`, `@StateObject` | **UI** |
| `Drive.swift` (299) | `Street` (map-point polyline + arc length), `Drive.pose` (entry/cruise/brake velocity profile, timed mode), `FollowPose`, `RollingStock` (real Berlin stock specs :130-199), `Consist` poses/forward/tangent (:226-299) | MapKit (`MKMapPoint`, `MKMapPointsPerMeterAtLatitude`) | value types only | **PURE** (needs projection swap) |
| `EuropeTransit.swift` (299) | MOTIS `shape` polyline decode (:24-48); `EuropeWindow` timetable interpolation (:87-161); `TransitService` MOTIS calls: `map/trips`, `map/stops`, `stoptimes`, `trip`, `plan` (:206-299) | CoreLocation (`CLLocation.distance`), Foundation | `EuropeWindow` cached in the TransitService actor | **PURE** 1-204 / **GLUE** 206-299 |
| `LinesAndStops.swift` (304) | `Station` sheet: active/saved lines, nearby stops, departures, lift status, share, saved-line alerts entry | SwiftUI, MapKit (coordinate type), UserNotifications (indirect) | view `@State` (query, liftResult), `@EnvironmentObject` alerts | **UI** |
| `LocationManager.swift` (108) | CoreLocation wrapper: when-in-use, `desiredAccuracy`, `distanceFilter=10`, heading filter 5; debug preview coordinates/flags | CoreLocation, Combine, UIKit | `@MainActor ObservableObject`, delegate | **APPLE** |
| `Models.swift` (387) | Domain values: `Coordinate`, `TransitProduct`, `TransitLine`, `Stopover`, `Vehicle`, `VehiclePath`, `NearbyStop`, `Departure`, `TripDetails`, `Weather`, `FeedState`, `MapAppearance`, `AppSheet`; `DateParser` (:268-293); `RadarViewport` (:297-329); `MappedStops` TSV reader (:332-378); `ServiceInformation` (:380-387) | CoreLocation (type alias, distance, validity) | value types + static formatters | **PURE** |
| `PlaceSearch.swift` (320) | Text normalisation/token matching (:7-28); bundled `PlaceDirectory` (:60-138); `PlaceSearchCache` LRU (:153-214); `PlaceSuggestion` wraps `MKLocalSearchCompletion` (:35-54); `MKLocalSearch` search/resolve (:218-312) | MapKit (`MKLocalSearch*`, `MKMapItem`, `MKCoordinateRegion`), CoreLocation | caches + completer | **PURE** 1-214 / **APPLE** 216-320 |
| `RideActivity.swift` (15) | `RideActivity: ActivityAttributes` (line, direction; state: nextStop/delay/exitStop/stopsUntilExit) | ActivityKit | value type | **APPLE** |
| `RoutingModels.swift` (323) | `RouteSuggestion`/`RouteLeg`/`TravelMode`; VBB `JourneysResponseDTO` decode + lift filter (:118-159); `RouteGeometry.join` (:226-236); `RouteLineMatcher` (:244-256); `RadarViewport.aroundRoute` (:260-275); `AppleDirectionsService` (:279-323) | MapKit (`MKDirections`, `MKMapItem`), CoreLocation | value types; service stateless | **PURE** 1-277 / **APPLE** 279-323 |
| `RoutingViewModel.swift` (234) | Search state; `MKLocalSearchCompleter` delegate + debounced search (:50-120, 214-233); recent places; route loading (transit vs walk/drive, step-free) (:164-200) | Combine, MapKit (`MKLocalSearchCompleter`), CoreLocation | `@MainActor ObservableObject`, 14 `@Published`, tasks | **GLUE** |
| `RoutingViews.swift` (299) | `Station` search home/suggestions/results; route list; itinerary; `MapDestination` TSV loader (:277-298) | SwiftUI | view state via view models | **UI** |
| `RoutivioApp.swift` (10) | `@main` App; `UIApplicationDelegateAdaptor(SavedLineAlerts.self)`; `WindowGroup { Atlas() }` | SwiftUI | app entry | **UI** |
| `SavedLineAlerts.swift` (237) | APNs registration; `UNUserNotificationCenterDelegate`; `PUT/DELETE /v1/subscription`; Keychain device ID (:147-172); alerts settings form (:180-237) | UserNotifications, Security, UIKit, SwiftUI | `@MainActor ObservableObject` + `UIApplicationDelegate`; `UserDefaults` | **APPLE** (180-237 **UI**) |
| `SavedTransit.swift` (125) | App Group `UserDefaults` save for stops/lines (:3-23); `DepartureSnapshot` (:25-34); `LiftFeedParser` XMLParser (:41-77); `LiftStatus` actor (brokenlifts.org RSS, 900 s, :79-102); VBB station-ID check; share URL (:110-114); `RideProgress` (:116-124) | Foundation (`UserDefaults`, XMLParser, URLSession) | persisted; actor cache | **PURE** / **GLUE** |
| `Theme.swift` (83) | Palette (night/deck/lime); `TransitLine.paint`; `Ticket`, `Keycap`, `panel`, `primaryAction`, `Timing`, `RoutivioMark`; Berlin view centre (:4-6) | SwiftUI, MapKit | stateless | **UI** |
| `TransitMapView.swift` (471) | `CitySurface: UIViewRepresentable` (:4-33); `Director: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate`; map config/camera (:108-123); `CADisplayLink` loop (:337-470); annotations/polylines (:203-249); corner viewport (:261-279); follow camera (:153-167, 388-402); projection + consist placement + label collision (:403-461) | MapKit, SwiftUI, UIKit, QuartzCore | `Director` mutable state; display link; motors | **APPLE** |
| `TransitService.swift` (330) | `actor TransitService`; radar failover/cooldown (:41-107); URL builders for radar/nearby/departures/trip/journeys (:79-274); `fetch` (:276-291); `WeatherService` (:296-329) | CoreLocation, Foundation (`URLSession`) | actor: `europeCache`, `retryPrimaryAt`, `boardingCache` (≤64) | **GLUE** |
| `TripAndAbout.swift` (104) | Trip sheet: next stop, follow, exit menu, stopover timeline (:3-85); About/privacy/source credits (:87-103) | SwiftUI | view only | **UI** |

**Companion targets** (not in the 5,906): `DepartureWidget/DepartureWidget.swift` 188 LOC — WidgetKit `AppIntentTimelineProvider` reading `DepartureSnapshot` from the App Group and calling `TransitService.departures` (:38-90, 139-188); `WatchDepartures/WatchDepartures.swift` 126 LOC — watchOS SwiftUI board with its own CoreLocation + URLSession. Both **APPLE** and out of any first Blood milestone.
**Bundled data**: `Routivio/Directory/places.tsv` (119 rows) and `Directory/Stops/index.tsv` (212 rows over 214 `.tsv` files, ~1.7 MB) feed `PlaceDirectory`/`MappedStops`; `Assets.xcassets` (1.6 MB) holds the mark and five `Transport*3D` images.
**Tests**: six standalone macOS executables built from `BUILD_ON_MAC.md:34-50` — RadarFailover, BusMotion, PlaceSearchChecks, Compartments, DepartureInformation, SavedTransitChecks — plus the opt-in `EuropeSmoke` network check. There is no XCTest target and no CI. This is the ready-made parity harness for a port.

## 2. Data and API flow

Everything is `URLSession` inside `actor TransitService` + `WeatherService`; `LiftStatus` and `SavedLineAlerts` have their own sessions. No third-party networking or JSON library. All hosts and paths are built with `URLComponents`; Transitous' encoded query replaces `+` with `%2B` (`EuropeTransit.swift:210`). Headers: `User-Agent: Routivio-iOS/1.0` + `Accept: application/json` on transit.rest/weather (`TransitService.swift:279-280`); Transitous uses `Routivio/1.0 (https://github.com/chandrasekar-r/Routivio)` (`EuropeTransit.swift:213`). `fetch()` throws `.httpStatus` on non-2xx and collapses all decode errors to `.decodingFailed` (`TransitService.swift:276-291`).

### 2.1 Endpoint catalogue (query order is the order the app builds)

| Purpose | URL (all GET unless noted) | Query / body | Decode → domain | Timeout / cache |
|---|---|---|---|---|
| Berlin radar primary | `https://v6.bvg.transport.rest/radar` | `north, west, south, east, results=160, duration=30, frames=0, polylines=false, language=en, pretty=false` (`TransitService.swift:82-93`) | `RadarResponseDTO` → `RadarUpdate` | 8 s; `.reloadIgnoringLocalCacheData` |
| Berlin radar backup | `https://v6.vbb.transport.rest/radar` | identical | same | 6 s; no cache |
| Stops near (Berlin) | `vbb /locations/nearby` | `latitude, longitude (%.6f), results=20, distance=2000, stops=true, poi=false, language=en, pretty=false` (:128-138) | bare `[StopDTO]` → `[NearbyStop]` | default 35 s |
| Bus boarding points | `vbb /stops/{stopID}` | `subStops=true&entrances=false` (:149-151) | `StopDTO.busBoardingPoints` | 5 s; 900 s in-memory cache (≤64) |
| Departures | `vbb /stops/{stopID}/departures` | `duration=60, results=40, remarks=true, language=en, pretty=false` (:164-174) | `DeparturesResponseDTO` → `[Departure]` | default 35 s; 1 h `UserDefaults` snapshot fallback |
| Trip details | `vbb` or `bvg` `/trips/{percentEncodedID}` | `stopovers=true`, `remarks=true/false`, `polyline=true, language=en, pretty=false` (:184-194) | `TripResponseDTO` → `TripDetails` | default 35 s |
| VBB journeys | `vbb /journeys` | `from.latitude, from.longitude, from.address=Start, to.latitude, to.longitude, to.address={name}, results=4, stopovers=true, polylines=true, remarks=false, language=en, pretty=false` (+ `accessibility=complete` when step-free) (:257-272) | `JourneysResponseDTO` → `[RouteSuggestion]` | default 35 s |
| Transitous radar window | `https://api.transitous.org/api/v6/map/trips` | `min=south,west&max=north,east`, `zoom=13` or `16`, `precision=5`, `startTime=ISO8601&endTime=ISO8601` (`EuropeTransit.swift:234-238`) | `[Segment]` → `EuropeWindow` | 15 s; 75 s window cache |
| Transitous stops | `/api/v6/map/stops` | `min=lat−0.018,lon−dx`, `max=lat+0.018,lon+dx` (`dx=0.018/cos(lat)`), `grouped=true` (:248-250) | `[Place]` → `[NearbyStop]` (`eu:` ids) | 15 s |
| Transitous departures | `/api/v6/stoptimes` | `stopId={id}&n=25` (:262) | `Board.stopTimes` → `[Departure]` | 15 s |
| Transitous trip | `/api/v6/trip` | `tripId={id}` (:276) | `Itinerary` → `TripDetails` | 15 s |
| Transitous plan | `/api/v6/plan` | `fromPlace=lat,lon&toPlace=lat,lon` (:288) | `Plan.itineraries` → `[RouteSuggestion]` | 15 s |
| Weather | `https://api.open-meteo.com/v1/forecast` | `latitude, longitude (%.5f), current=temperature_2m,apparent_temperature,weather_code,wind_speed_10m,is_day, temperature_unit=celsius, timeformat=unixtime` (:304-311) | `WeatherResponseDTO` → `Weather` | 25 s; refresh ≥600 s |
| Lift RSS | `https://brokenlifts.org/rss` | — (`SavedTransit.swift:90-101`) | `XMLParser` → `[LiftOutage]` from `<item><hafas-nr>/<title>` | 8 s; 900 s actor cache |
| Alerts worker | **PUT / DELETE** `https://<user host>/v1/subscription` | PUT `{id, token, stop, lines, code?}`, DELETE `{id}`; 204/403/429/503 map to messages (:116-145) | status only | 12 s |

`RadarSource`: `.europe = "Transitous"`, `.vbb = "VBB"`, `.bvg = "BVG"` (`TransitService.swift:20-33`). Berlin detection is a fixed rectangle: lat 52.330…52.687, lon 13.080…13.780 (`EuropeTransit.swift:5`).

### 2.2 Berlin radar: failover and the special shapes

- **Source order / failover** (`TransitService.swift:53-77`): outside Berlin → `europeanRadar`. Inside: `[.bvg, .vbb]` by default; a BVG failure sets `retryPrimaryAt = now + 90 s` (cooldown init 90 s, :48-51), after which `[.vbb, .bvg]` is tried first. BVG success clears the cooldown. `followingBackup: true` (passed when a vehicle is being followed while `radarSource == .vbb`, `AppViewModel.swift:451-452`) also puts VBB first. Cancellation is re-thrown, never treated as a feed failure. If all sources fail, the last error is thrown. Tested sequence: [bvg, vbb, vbb, vbb, bvg] (`Tests/RadarFailover.swift:50-61`).
- **Timestamp freshness** (`TransitService.swift:96-99`): `realtimeDataUpdatedAt` is Unix **seconds** (Int). Reject as `.emptyResponse` unless `-300 ≤ ts − now ≤ 60`. A **missing** timestamp is allowed (skip check). Rejection behaves like an outage → failover.
- **Empty area is a bare JSON array** (`APIModels.swift:44-54`): the radar endpoint answers HTTP 200 with `[]` for an empty area. `RadarResponseDTO.init(from:)` detects an unkeyed empty container and yields `movements=[]`, `realtimeDataUpdatedAt=nil`. Treat as a **successful empty read** (it clears stale state), not a decode error. `Tests/RadarFailover.swift:63-65` pins this.
- **Partial decode** (`TransitService.swift:101-106`, `APIModels.swift:67-78`): a movement with no `location` is dropped. If `movements` is non-empty but every movement drops → `.decodingFailed` → failover. Otherwise results are clipped to the viewport polygon. `direction` nil → "Direction unavailable"; line name falls back `name ?? productName ?? "Route"`; `product` is `TransitProduct(apiValue:)` (raw values `suburban, subway, tram, bus, ferry, regional, express`).
- **ID namespaces** (`TransitService.swift:100, 180-196`): BVG radar ids are prefixed `bvg:`; VBB ids are left as-is; Transitous ids use `eu:`. `trip(id:)` strips `bvg:` and uses the BVG host, strips none for VBB. Getting this wrong breaks trip details, not radar.
- **Viewport is a trapezoid from the screen, not a region** (`TransitMapView.swift:262-278`, `Models.swift:297-329`): the four corners of `map.bounds` inset for header/footer are passed through `map.convert(point, toCoordinateFrom:)` → `RadarViewport(corners:)` (bbox for the request + point-in-convex-polygon for filtering, `Models.swift:315-328`). `intersectsServiceArea` gates the request: north>south, east>west, not `tooWide` (lat span ≤0.12 **and** lon span ≤0.20), valid centre, longitude in range. Failure text: "Zoom in for transit" / "Move the map to a valid area" (`AppViewModel.swift:327-334`). With a route selected, `RadarViewport.aroundRoute` (bbox + 0.005°, `RoutingModels.swift:260-275`) replaces the screen footprint as the radar viewport.
- **After receipt** (`AppViewModel.swift:445-498`): vehicles are re-filtered against the *current* viewport (which may have moved during the request); missing `movementPath`s are inherited from the previous list and from `routePathCache`. Only sources other than `.europe` hydrate real road geometry: `scheduleRoutePathUpdates` (502-553) calls `trip(id:includeRemarks:false)` for up to 5 vehicles per pass, priority selected → selected line → route lines → rest; retries after 60 s. `lastUpdated` = receive time; `realtimeUpdatedAt` = feed timestamp.
- **Failure presentation** (`AppViewModel.swift:481-498`): `feedState = .stale(message)`; special messages for non-Berlin, HTTP 503 ("Both vehicle feeds are unavailable.") and timeout; polling backoff 5→10→20→30 s. On success `.live`; `.loading` only when there are no vehicles and no error. `radarLabel` (:327-334): "Live BVG" / "Live VBB" / "Estimated" / "No trips here" / state title.
- **nextStopovers** (`APIModels.swift:156-190`): decode the whole `StopoverDTO` array (arrival/departure/planned, delays, platform/plannedPlatform, cancelled, occupancy/remarks). A stopover whose `stop` is nil is dropped. Synthetic id = `stop.id-<arrival|departure|planned…>`. `platform` prefers departure over arrival; `plannedPlatform` likewise. UI uses `nextStopovers.first` as "next stop" and the last stop with a coordinate as the destination (`Components.swift:451-454`).
- **Remarks → occupancy/notices** (`APIModels.swift:3-34`): occupancy codes `text.occup.loc.max.11/12/13` → low/medium/high, plus a direct `occupancy` field. Notices are deduped and filter out codes starting `OPERATOR`/`text.occup.` and types `local-fare-zone, foreign-id, stop-dhid, stop-website, transit-authority`; `summary` falls back to `text`.
- **Do not change radar query flags casually**: `frames=0` and `polylines=false` are why movements have no per-frame geometry; route geometry arrives later from `/trips` (and for Europe from `map/trips` polylines). `results=160`, `duration=30` (minutes) are the app's caps.

### 2.3 Transitous (outside Berlin): scheduled windows + local interpolation

- `europeanRadar` fetches `map/trips` for a 75 s window: `endTime = ceil((now + 75 + 15)/60)*60`, `zoom = 13` when lat span >0.06 else 16, `precision=5` (polyline scale 1e5) (`EuropeTransit.swift:223-243`). Cache reuse: same area, or <12 s old and still contains the centre (:226-229).
- `EuropeWindow.Track` (inside `EuropeWindow`, :87-161) admits `product != .unknown && arrival > departure`, decodes the polyline (`shape`, :24-48: 5-bit varint + zigzag, per-coordinate scale), falls back to `[from, to]`, builds a cumulative length table in degree space (×cos(lat)) and linearly interpolates by time. `update(at:in:)` emits at most one vehicle per trip for active segments, a one-element `nextStopovers`, `movementPath`, `segmentTime`, and an optional `continuation` to the following leg if it starts within 8 s and endpoints are ≤10 m apart (`:126-160`).
- No delay data is applied to positions; the label is "Estimated". The radar loop wakes early when the earliest `segmentTime.end` is due, so the next timetable leg starts on time (`AppViewModel.swift:405-409`). Initial Europe delay is 650 ms versus 240 ms for Berlin (:391).
- Other Transitous calls: nearby stops `map/stops` → ids `eu:<stopId>`; departures `stoptimes?stopId&n=25`; trip `/trip?tripId`; plan `/plan?fromPlace=lat,lon&toPlace=lat,lon` (`EuropeTransit.swift:245-298`). All dates use `JSONDecoder.dateDecodingStrategy = .iso8601` (:218-220); transit.rest fields use `DateParser` with fractional-second fallback (`Models.swift:268-293`) — two parsers to port (Blood has `std.time.parse_rfc3339`).
- **Journey planning race** (`TransitService.swift:199-235`): in Berlin, a task group races Transitous and VBB and keeps the first non-empty success, cancelling the other; all-empty → `[]`; errors → last error. Step-free (`:237-246`) uses VBB only with `accessibility=complete` and filters journeys against BrokenLifts station outages (`JourneyDTO.avoidsLiftOutages`, `RoutingModels.swift:125-132`).
- **Polyline decoding** (`EuropeTransit.swift:24-48`): `shape(encoded, scale:)` with scale 1e5 for MOTIS map shapes and 1e6 for itinerary leg geometry; returns `[]` on the first invalid byte or invalid coordinate. Wrong scale shrinks geometry 10×. GeoJSON for transit.rest is decoded separately by `FeatureCollectionDTO`/`GeometryDTO`/`GeoJSONCoordinates` (`APIModels.swift:255-301`), taking point/line/multi and converting `[lon, lat]` → `Coordinate(latitude: lat, longitude: lon)`.

### 2.4 Polling, timeouts, caches (the numbers a port must preserve)

| What | Value | Where |
|---|---|---|
| Radar success loop | wake at `now+5 s` (or earliest `segmentTime.end`) | `AppViewModel.swift:393-411` |
| Stale backoff | 5 → 10 → 20 → 30 s | :394-410 |
| Viewport-change debounce | 240 ms Berlin / 650 ms Europe; immediate on first load | :384-391 |
| BVG-failure cooldown | 90 s | `TransitService.swift:48-51,72` |
| Europe window | 75 s; reuse in 12 s if it contains centre | `EuropeTransit.swift:225-229` |
| Weather | first 450 ms; then 60 s if nil else 600 s; stale after 30 min | `AppViewModel.swift:305-323,555-576` |
| GPS stops | re-request after 120 s or 300 m; top 12; up to 4 bus boarding-point lookups | :54-95 |
| City name | 650 ms debounce, retries at 5 s & 30 s; cache 40; 150 m anchor hysteresis; reset >4 km | :259-303 |
| Boarding points | 900 s, ≤64 entries | `TransitService.swift:144-159` |
| Lift RSS | 900 s actor cache, in-flight dedupe | `SavedTransit.swift:79-102` |
| Departure snapshot | used if <3600 s old; skipped for `osm:`/`local:` ids | `AppViewModel.swift:686-715` |
| Route-path retry | 60 s | `AppViewModel.swift:502-553` |
| Place-search cache | 48 entries, 600 s, viewport bucket = round(lat×20), round(lon×20) | `PlaceSearch.swift:153-214` |
| Viewport publish throttle | 0.18 s browsing, 1 s in follow | `TransitMapView.swift:465-467` |

### 2.5 Pure parsing/geometry/motion vs `URLSession` glue

| Layer | Representative code | ≈LOC | Port note |
|---|---|---|---|
| DTO decode → domain | `APIModels` 1-340; `EuropeTransit` 50-204; `RoutingModels` 116-275 | 620 | `@derive(std.Json)` records + mapping fns; edge cases pinned by `Tests/DepartureInformation.swift` etc. |
| Geometry / viewport | `Models` 297-329; `EuropeTransit` 24-48; `RoutingModels` 226-275 | 150 | pure; replace `CLLocation.distance` with haversine |
| Motion / consist | `Drive` 1-299; algorithm half of `Components` 313-448 | 430 | pure after replacing `MKMapPoint` with a local Web-Mercator `MapPoint` + `points_per_metre(lat)` |
| Search text/directory/cache | `PlaceSearch` 7-214 | 210 | pure; `folding(.caseInsensitive,.diacriticInsensitive)` needs a manual equivalent |
| State machines / scheduling | `AppViewModel` 342-616; `TransitService` 43-107 | 340 | move as a Blood record + events; tasks/HTTP stay in the host |
| Network / persistence | `TransitService` 276-291; `WeatherService`; `EuropeTransit` 206-221; `LiftStatus`; `SavedTransit`; `SavedLineAlerts` | 350 | URLSession / UserDefaults; pass bytes/JSON across, not sockets |
| Apple-only | `TransitMapView`, `Components` layers, map-facing `AppViewModel`/`ContentView` code, `LocationManager`, MapKit search/directions, ActivityKit, widget/watch | ≈2,000 | stays Swift/ObjC |

**Swift-only constructs a Blood port must replace:** `URLSession` async, `JSONDecoder`, `ISO8601DateFormatter`, `CLLocation.distance`, `MKMapPoint`/`MKMapPointsPerMeterAtLatitude`, `Combine`/`@Published`, `UserDefaults` + App Group, `NSLocalized` collation (`localizedStandardCompare` in `AppViewModel.swift:209`), SF Symbols. Blood has `std.json`, `std.time.parse_rfc3339`, `std.url`, `std.tasks`, and `pkg/http` (TLS is explicitly pre-alpha/unaudited — see `pkg/http/README.md`).

## 3. MapKit capability gap analysis

The map is not a leaf component: it is the product. Almost every interesting behaviour in Routivio is expressed as a `MKMapView` delegate/camera/projection side effect, not as ordinary SwiftUI state.

### 3.1 What `TransitMapView` + `Director` use today (all in `TransitMapView.swift` unless noted)

- **SwiftUI host**: `CitySurface: UIViewRepresentable` creates `MKMapView` (`makeUIView` :14-25), calls `context.coordinator.mount(map)`, syncs on `updateUIView`, invalidates the clock in `dismantleUIView` (:26-32). Initial size comes from `GeometryReader` (`ContentView.swift:44-50`).
- **Map styling**: `MKStandardMapConfiguration(elevationStyle: .realistic|.flat, emphasisStyle: .muted)` with `pointOfInterestFilter = .excludingAll`; `MKHybridMapConfiguration(elevationStyle: .realistic)`; `isPitchEnabled`; `isRotateEnabled`; `showsUserLocation`; `showsScale` (:15-22, 108-123).
- **Camera**: initial `MKMapCamera(lookingAtCenter:fromDistance: 4200, pitch: 48, heading: 0)` (:21); follow `…fromDistance: 560, pitch: 59, heading: motor.heading*180/π` (:153-162); per frame writes `camera.centerCoordinate` / `camera.heading` and `setCamera(animated:false)` (:388-402); `Lens` exposes `go(range)`, `zoom(factor)` via `centerCoordinateDistance` clamped 120…150000, and `fit(route)` via `setVisibleMapRect(edgePadding:)` (`ContentView.swift:4-25`); flat mode = pitch 0, `isPitchEnabled=false`.
- **Camera layout margins as follow anchor**: `layoutMargins` = 80/14/212/14 browsing and 100/14/100/14 in follow; `insetsLayoutMarginsFromSafeArea = !following`; `MKCompassButton` pinned at top-right (:42-49, 86-91).
- **Screen → world viewport**: `map.bounds.inset(by: safeArea + header 62 + footer 132/80)` → 4 corner points → `map.convert(point, toCoordinateFrom: map)` → `RadarViewport(corners:)`; centre via `map.convert(rect.midX/midY)` drives city lookup; throttled at 0.18 s (1 s in follow) and gated by `redraw`; also publishes `MKCoordinateRegion` for headers/search bias (:261-279, 465-467).
- **Annotations**: private `Pin: MKPointAnnotation` with a `NearbyStop` payload; `MKMarkerAnnotationView` with `glyphImage` (SF Symbol), `markerTintColor`, `displayPriority`, `titleVisibility`, `canShowCallout=false`, `accessibilityLabel`; `didSelect` deselects and opens the stop (:35-38, 203-231). Pins are recreated for nearby/boarding stops, destination and route origin (:168-182).
- **Overlays**: `MKPolyline` + `MKPolylineRenderer` (per-line colour/width, round caps/joins, `lineDashPattern` for walking); movement paths 2 pt α.45 (border colour of the vehicle badge), selected trip 5 pt, active route white casing 8 pt then legs 5 pt (:183-199, 232-249).
- **Per-frame placement/projection**: `CADisplayLink` at preferred 30–120 fps → `render`: dt clamp; advance every `Motor`; `map.convert(vehicle.coordinate, toPointTo:)`; hide outside bounds with a 160 pt margin for consists; sample `map.convert` near each car to derive metres-per-screen-point, `MKMapPointsPerMeterAtLatitude`, per-car projected axes, `unitScale`; place each `Motor` view; collision-test badges against already placed label rects; republish bounds; pause when idle (:337-470).
- **3D vehicles**: `Motor: UIControl` contains a `CATransformLayer` body plus per-car `CATransformLayer`s, `CALayer` faces and a `CAShapeLayer` roof, built per livery and per rolling-stock spec (tapered cab, windows, doors, bands, double deck); `UILabel` badge with line colour border; 3D yaw/pitch from `camera.heading`/`camera.pitch`; zPosition from projected y; tap = `touchUpInside`; `point(inside:)` extends hit testing over trailing cars (`Components.swift:36-128, 135-309, 468-552`).
- **Motion, not key-frames**: `Street` (map-point polyline + arc-length table), `Drive.pose` (entry ramp → cruise → braking ramp; `timed` schedule mode vs fix-to-fix), `FollowPose` yaw servo, `nextDrive` continuation, `recover(after:)` after a display gap, heading `orienting`; reduced-motion paths; `reduceVehicles` skip (`Drive.swift:4-123`; `Components.swift:313-448`).
- **Gesture interplay**: a `UIPanGestureRecognizer` (simultaneous with MapKit's own) clears follow / follow-user on `.began`; map rotation is on; `UIControl` taps open a vehicle (`TransitMapView.swift:74-102, 144-148`); pinch/zoom/tilt by the user change the same camera the render loop reads.
- **User location**: `MKMapView.showsUserLocation` plus `LocationManager` for `coordinate`; `ContentView` recentres when the first GPS fix arrives and on every subsequent fix while following (`ContentView.swift:149-159`; `LocationManager.swift:28-108`).

### 3.2 MapKit / CoreLocation used elsewhere

- `MKLocalSearchCompleter` streams autocomplete (`RoutingViewModel.swift:28, 214-233`); `MKLocalSearch` + `MKLocalSearch.Request(completion:)` + `MKMapItem.placemark` search/resolve (`PlaceSearch.swift:238-312`); `MKDirections` walking/automobile routes with polyline and `steps[].instructions` (`RoutingModels.swift:279-323`); reverse-geocoded city name via iOS-26 `MKReverseGeocodingRequest` (fallback `CLGeocoder`) (`AppViewModel.swift:295-303`); `MKCoordinateRegion` + `MKCoordinateSpan` flow into view state and cache keys (`AppViewModel.swift:155-158`, `PlaceSearch.swift:153-165`).
- `CLLocationManager` (`LocationManager.swift`) and `CLLocation.distance` (Models, EuropeTransit, AppViewModel, PlaceSearch) are used as a general distance/geodesic helper; replace with haversine in Blood.
- `MKMapPoint`, `MKMapPointsPerMeterAtLatitude`, `MKMapPoint.distance` are the metric basis of `Drive`, `Street`, `Consist` (**not** of an actual map view): `Drive.swift:9,19,423`; `Components.swift:322,371,428-446`; `TransitMapView.swift:419-446`. `Drive` is therefore mathematically PURE but currently typed in MapKit.

### 3.3 Gap table — if react-native-maps (Fabric) is embedded via Blood Native `v.native`

`blood-native`'s guide documents `v.native("map", "RNMapsMapView", props, style)` and says children drawn inside go to the view if it accepts them; `v.on_event("onPress")` and `cmds.view_call(path, name, json)` are the event/command channels. Coverage below is against react-native-maps' own MapView/Marker/Polyline docs (master, 2026-12-26; Fabric support ≥1.26.1 / RN ≥0.81.1; RN 0.88.2 in the spike fits). Legend: ✅ covered, ◐ partial, ❌ gap.

| Need in Routivio | Today | react-native-maps via Blood Native | Verdict |
|---|---|---|---|
| 3D-ish camera: centre, pitch, heading, altitude | `MKMapCamera` set per frame | `camera` prop `{center, pitch, heading, altitude}`; commands `setCamera`/`animateCamera` | ✅ data model exists; per-frame update must be a JSON prop/command (no sync readback; `getCamera` is a Promise) |
| Map style (realistic/standard/hybrid, muted POI) | `MKStandardMapConfiguration` / `MKHybridMapConfiguration`, `.excludingAll` | `mapType` standard/satellite/hybrid/mutedStandard/satelliteFlyover/hybridFlyover; `showsPointsOfInterests`, `pointsOfInterestFilter`, `showsBuildings`, `userInterfaceStyle` | ◐ close; no `elevationStyle`/`emphasisStyle` knob |
| Region events for radar | `mapViewDidChangeVisibleRegion`, `regionDidChangeAnimated` (+ throttle) | `onRegionChange` / `onRegionChangeComplete` / `onRegionChangeStart` returning `Region` | ◐ events exist but only centre + span |
| 4-corner pitched trapezoid viewport | `map.convert(4 points)` → convex polygon `RadarViewport`, `tooWide` gating | `pointForCoordinate`/`coordinateForPoint` are async Promises; no sync projection; region is an axis-aligned lat/lon box | ❌ the exact footprint (and its "zoom in" rule) is lost; bbox over/under-fetches |
| 160 vehicle markers at 60 fps | `UIView` subviews positioned by `map.convert`, CADisplayLink | `<Marker>` is an annotation; `tracksViewChanges` costs; docs warn about many custom markers | ❌ no display link, no screen-space interpolation; update via JSON props is per-poll teleportation |
| Multi-car 3D consists (5–8 cars, curved track, camera perspective) | `CATransformLayer` per car, per-car `map.convert` axes, zPosition | Markers with `rotation` (2D) only; no per-car projected axis | ❌ must be dropped or a native module built |
| Per-frame follow camera with anchor offset and yaw servo | `layoutMargins` + `FollowPose` heading servo | `mapPadding` prop, `camera` prop / `setCamera` commands | ◐ possible shape, no frame loop; janky via JSON round-trips |
| Label collision / z-priority | screen-rect intersection in draw order | `zIndex` only | ❌ |
| Trailing-car hit testing | `UIControl.point(inside:)` override | marker `onPress` per marker | ◐ one marker per car could work |
| Polylines (movement, trip, route casing, dashed walk) | `MKPolylineRenderer` | `Polyline`: coordinates, strokeColor/Width, lineDashPattern, lineCap/Join, zIndex | ✅ |
| Stop pins w/ glyph, tint, priority | `MKMarkerAnnotationView` | `Marker` custom children, `rotation`, `anchor`, `zIndex`, `tracksViewChanges` | ◐ approximate look; accessibility needs checking |
| Compass + scale bar | `MKCompassButton` + `showsScale` | `showsCompass`; no scale bar | ◐ |
| Gesture releases follow | `UIPanGestureRecognizer` | `onPanDrag` / `onRegionChange` with `isGesture` (Google only note) | ◐ |
| User location + permission | `MKMapView.showsUserLocation` + `CLLocationManager` | `showsUserLocation`, `onUserLocationChange` — requires runtime location permission; Blood Native has no built-in location service (would need expo-location) | ◐ needs an extra module |
| Autocomplete, place search, directions, reverse geocode | MapKit (see §3.2) | none | ❌ stays Swift/MapKit or a new native module |

### 3.4 What a Blood Native map path cannot do today

1. **Smooth vehicle motion.** `Drive.pose` + `CADisplayLink` interpolate between 5 s fixes and over timetable legs at 60 Hz (with entry/brake ramps, gap recovery, continuation between legs). react-native-maps markers are discrete annotations; moving 160 of them by props every poll would teleport. There is no exposed frame hook.
2. **The 3D consist art.** Per-car geometry on the route polyline, camera-pitch-aware axis scaling, zPosition ordering and tappable trailing cars (`Components.swift:135-309, 468-552`; `TransitMapView.swift:413-448`). Simplifying to one visual marker per vehicle is a product decision, not a port.
3. **Screen-space projection & viewport math.** `map.convert` in both directions is used for vehicle placement, consist axes, label rects, the 4-corner radar footprint and the geographic centre. RN Maps' projection methods are async and per-point; the footprint is only available as a lat/lon `Region`.
4. **Follow camera parity.** Anchor offset via layout margins, camera heading servoed to the vehicle heading across north, pitch 59 at 560 m, and layout-margin change when follow starts/ends. `mapPadding` + camera props approximate it but must round-trip through JSON every frame.
5. **Label collision / draw order**: labels are hidden by rectangle intersection and the selected vehicle is drawn first (higher z). No equivalent.
6. **MapKit-only services**: streaming `MKLocalSearchCompleter` suggestions, `MKDirections` turn instructions, reverse-geocoded city names, compass/scale parity. These are in the app's visible flows (Where to? / route planning).
7. **Fine camera/style control** (`MKStandardMapConfiguration` `.muted` emphasis, `.realistic` elevation, `pointOfInterestFilter.excludingAll`, `isPitchEnabled` flat mode) — close, not exact.

### 3.5 What must stay native Swift/MapKit (any route that keeps MapKit)

- The whole map surface and its animation: `TransitMapView.swift` (471), `Components.swift` (553), `Drive.swift` (299), `ContentView.Lens`; the map-facing parts of `AppViewModel` (camera-adjacent `visibleRegion`, city reverse geocode) and `ContentView` (viewpoint hooks).
- MapKit search/directions/geocoding: `PlaceSearchService`, `RoutingViewModel`'s completer, `AppleDirectionsService`, `AppViewModel.cityName`.
- `LocationManager` (CoreLocation) and `CLLocation.distance` usages.
- `ActivityKit` ride activity (`RideActivity.swift` + `AppViewModel.swift:123-145`), the widget and watch targets, `SavedLineAlerts` (APNs / UNUserNotificationCenter / Security), App Group `UserDefaults` + departure snapshots.
- These are not blockers for a Blood core: they are the trusted native shell that can call Blood for data/geometry/motion.

## 4. Proposed porting sequence

**Recommended first vertical slice: the Berlin radar live map with vehicle count and a line filter, on the blood-swift/shell route.** It is the app's signature screen, its boundary is small (viewport + filters in; vehicle list + source out), it exercises the two kinds of logic worth moving first (DTO decode/failover and filtering), it is already covered by `Tests/RadarFailover` and `Tests/DepartureInformation`, and it does not touch MapKit, SwiftUI, search, routing or Apple services.

### Phase 0 — seam and build (0.5–1 day)

- Create a Blood package (`RoutivioCore`) with one export. Prove the plumbing with a scalar (`ping() -> u32`) via `@derive(abi.Swift)`; then use an **explicit `.binding` schema with a JSON string in / JSON string out** for the real slice, because derived mode refuses `str` returns, `Vec`, `Option` and payload enums (`tools/blood-swift/README.md:175-183`).
- Generate the Swift package + XCFramework (`blood_swift derive`/`package`), add it to the Xcode project, raise the app target's deployment target from 17.0 to 17.4 (Blood's iOS floor) and note that simulator slices are arm64-only.
- Boundary contract for phase 1: Swift owns URLSession and the 5 s loop; it calls Blood with `{viewport corners, enabledProducts, selectedLineID, followingBackup, cooldownUntil, now}` and receives `{source, realtimeUpdatedAt, vehicles[]}`. (Alternatively Blood returns the ordered source list + URLs; not needed for M1.)
- **Exit**: `xcodebuild` simulator build links the XCFramework and launches; a "core: blood" string is visible; the six existing standalone checks still pass; one Blood test runs in `blood test`.

### Phase 1 — Berlin radar slice (2–3 days) — the recommended first milestone

Port to Blood, in this order: `Coordinate`; `TransitProduct`/`TransitLine`/`Stopover`/`Vehicle`/`ServiceInformation`; `RadarViewport` (`intersectsServiceArea`, `tooWide`, `contains`); `RadarResponseDTO` + `MovementDTO.vehicle()`; timestamp freshness; `bvg:` prefix; viewport clipping; the `displayedVehicles` filter (selected line, product set, route-line matching). The failover order + 90 s cooldown can stay in Swift for M1 and move at the end if time allows.

Checks (mirror `Tests/RadarFailover` semantics): timeout → VBB; HTTP 503; bad JSON; stale timestamp; `[]` valid empty; cancellation; missing timestamp accepted; all-movements-without-location → failed decode; BVG/VBB id prefixes; viewport trapezoid include/exclude and `tooWide`; filter by line and product; the exact call sequence `[bvg, vbb, vbb, vbb, bvg]` after a BVG failure and cooldown recovery.

**Exit criteria for the milestone**
1. Blood decode of the 5-movement `/tmp/radar-sample.json` equals the Swift decode: same ids (including `bvg:` when BVG is the source), line names/products, coordinates (≤1e-6), next-stop names.
2. A live Berlin request flows Swift URLSession → Blood decode/filter → the unchanged `Director` → animated vehicles on the 3D map; header reads `Live BVG · N`.
3. Selecting one line leaves only that line's vehicles; disabling a mode hides its vehicles; the count in the header agrees.
4. Failover replay reaches `Live VBB` with the same visible vehicle set the current app would show; a stale/empty reply does not clear good vehicles incorrectly.
5. `xcodebuild` simulator build is green and the six original checks still pass.

### Phase 2 — rest of the data layer (2–4 days)

- Port: departures/trip/stop DTOs; Transitous decoders (polyline `shape`, `EuropeWindow`, `map/stops`, `stoptimes`, `trip`, `plan`); weather; lift RSS parser; place text matching / bundled directory / search cache; VBB journey DTOs + `RouteLineMatcher` + `aroundRoute`.
- Mirror `DepartureInformation`, `PlaceSearchChecks`, `SavedTransitChecks` expectations as Blood tests; record fixtures (VBB departures/trip, Transitous `map/trips`, weather JSON). Add an optional shadow mode that decodes the same bytes with Swift and Blood and logs divergence.
- **Exit**: all recorded fixtures decode identically; no network-path change; Swift DTO decoders can be deleted for the migrated calls.

### Phase 3 — motion and geometry (2–4 days)

- Port `Street`, `Drive.pose`, `FollowPose`, `RollingStock`, `Consist.poses/forward/tangent`; replace `MKMapPoint`/`MKMapPointsPerMeterAtLatitude` with an own Web-Mercator `MapPoint` and `points_per_metre(latitude)` (must match MapKit's constants or re-golden). Port the `BusMotion` and `Compartments` checks: monotonic 60 Hz pose, no overshoot, delayed-fix movement, spacing, curve following, end clamping, heading fallback.
- Integrate at one production consumer: the Swift `Motor` asks Blood for the pose/consists; keep the old Swift implementation behind a switch for A/B until the simulator comparison is clean.
- **Exit**: golden pose trace matches the pre-port trace within epsilon for a fixed feed sequence; simulator visual is unchanged at Berlin zoom and while following.

### Phase 4 — state, UI decision gate, platform parity (size unknown)

- Move pure view-model state (selection, mode filter, route filter, viewport→radar scheduling, feed state) into a Blood `State` + message loop; SwiftUI stays as the renderer. There is no Combine in Blood: the 31 `@Published` fields of `AppViewModel` become one state record with explicit messages.
- Only after Phases 1–3: pilot Blood Native on **non-map** sheets (Lines / Nearby / Trip / About), not the map. Before promising a Blood Native map, require a native-module plan for the vehicle layer (§3.4) — react-native-maps covers the basemap, not the 3D consists or 60 fps motion.
- `ui.ios.Surface` is not usable for the map: it is a Metal-owned UIView with no MapKit embedding, and the iOS host logs `Blood iOS: image uploads unavailable` (`pkg/ui/ios/BloodViewController.m:104`) so map tiles/images cannot be drawn. It is a candidate for small Blood-drawn chrome later, not an endgame for Routivio yet.
- Platform parity (separate track, mostly Swift): `LocationManager`, MapKit search/completer, `MKDirections`, city reverse geocode, ActivityKit ride activity, widget/watch targets, `SavedLineAlerts`.

### Verification harness (ready now)

- `Tests/*.swift` are standalone `@main` programs built against the macOS SDK with the sources list in `BUILD_ON_MAC.md:34-50` (no XCTest target, no CI). Their semantics port 1:1 to `blood test` cases: `RadarFailover` → canned response sequences; `BusMotion`/`Compartments` → numeric trajectories; `DepartureInformation` → JSON decode fixtures; `PlaceSearchChecks` → tables/cache; `SavedTransitChecks` → snapshot/RSS/URL; `EuropeSmoke` stays an opt-in live-network check.
- Add a thin Swift `XCTest`/standalone test that calls the generated XCFramework and checks the JSON contract, so ABI drift is caught outside the app.
- Suggested fixture set: `/tmp/radar-sample.json` (live BVG, 5 movements), a VBB radar reply, `[]`, stale-timestamp, locationless movements, a VBB journey reply, a VBB departures reply, a Transitous `map/trips` window, an Open-Meteo reply.

## 5. Risks and unknowns

| # | Risk / unknown | Evidence | Mitigation / decision |
|---|---|---|---|
| 1 | **Blood is pre-alpha.** No compatibility promise; ownership checker has gaps; crypto/TLS unaudited. API churn can break the port. | Blood README/AGENTS; `pkg/http/README.md` warning. | Pin v0.0.23; keep all Blood code behind a narrow Swift facade; no secrets/TLS in Blood for now. |
| 2 | **No MapKit (or SwiftUI/UIKit) bindings in Blood.** `pkg/objc`/`@objc_block` FFI exists, but no MapKit wrapper in the v0.0.23 tree. | grep of the checkout; `docs/guide/ffi.md`. | Keep the map shell Swift/MapKit; do not plan a map rewrite for M1. |
| 3 | **`blood-swift` derived mode is small.** It accepts fixed ints, `f32`/`f64`, `bool`, `void`, flat records, fieldless enums and read-only `str`/`[u8]` inputs; it refuses `Option`, generics, handles, linear types, payload enums, `str`/`[u8]` returns, `fails`/`needs`, refined fields and `mut`/`move` parameters. Explicit schema mode adds those (strings, optional, errors, tagged unions, shared handles), but expects a hand-written `c_api.blood` shim and a `.binding` schema. | `tools/blood-swift/README.md:175-183, 202-257, 301-307`. | Design M1 as a stateless JSON-string function on the explicit schema; only move to handles/state after that is proven. |
| 4 | **iOS floor 17.4, staticlib only, arm64-only simulator.** The project sets `IPHONEOS_DEPLOYMENT_TARGET=17.0` in all six build configs; Blood's Apple floor is 17.4 and iOS emits only `staticlib`+`ir`. | `docs/targets.md:21-22, 44`; `tools/blood-swift/README.md:85-96`; `project.pbxproj` IPHONEOS_DEPLOYMENT_TARGET=17.0. | Raise the app target to 17.4 when it links Blood; test on Apple-silicon simulator; no x86_64 slice. |
| 5 | **Blood networking on iOS is unproven.** `pkg/http` exists but its TLS is labelled early pre-alpha and unaudited; `std.sys.Host` on iOS has not been exercised here. | `pkg/http/README.md`; no iOS-specific test evidence in the tree. | M1 keeps URLSession in Swift and passes JSON; only consider Blood HTTP after a spike proves it builds/links on iOS. |
| 6 | **Swift ↔ Blood boundary shape.** Async twins exist only for throwing wrapper methods and run on a private DispatchQueue; schema calls are synchronous, serialized per handle; callbacks and record inputs are refused in v1 schema (flat records excepted); there is no combine-like observation. | `tools/blood-swift/README.md:259-279, 301-307`. | Start stateless: `call(String) -> String`; batch a viewport's vehicles in one call; never call per vehicle per frame (60 Hz) — use Swift for per-frame work until Phase 3 proves a cheaper path. |
| 7 | **Blood Native is third-party alpha.** `blood-native@0.2.1` (independent, MIT; not Anomaly), Expo 58.1 / RN 0.88.2, only simulator/emulator evidence, no real-device proof; an app runs as JS in Expo Go and native code only in its own release build. | `blood-native` README “Limits”; `package.json`. | Treat as a prototype; pin/vendor the version; do not make it the only shipping path before a device build. |
| 8 | **react-native-maps parity is partial.** It documents camera pitch/heading/altitude, markers, polylines and region events, but not sync projection, per-frame animation, 3D consists, label collision, or any MapKit search/directions. 160 custom markers with `tracksViewChanges` is a documented perf cost. | `docs/mapview.md`, `docs/marker.md`, `docs/polyline.md` (react-native-maps master); §3.3–3.4. | If Blood Native is pursued: accept a simpler 2D map, or write a custom native module for vehicles/camera; do not promise parity. |
| 9 | **`ui.ios.Surface` is not a map host.** No app template; exported `blood_ios_open/event/snapshot` glue must be supplied; the host is one Metal UIView (no MapKit view embedding); image uploads are logged as unavailable (no map tiles); the API is largely undocumented. | `pkg/ui/ios/surface.blood`, `BloodViewController.m:104`, lead README §C. | Not a candidate for the first milestone; possibly for small non-map chrome later. |
| 10 | **State redesign.** `AppViewModel` is a 734-LOC `@MainActor ObservableObject` with 31 `@Published` properties and many independent `Task`s; `RoutingViewModel` adds 14 more. Moving this to a Blood state record changes cancellation/ordering semantics, which is where the robustness tests live. | `AppViewModel.swift:9-10`, :38-49, :384-415; `RoutingViewModel.swift:7-44`. | Port pure logic first; move state only after Phase 1–3; keep Swift cancellation until then. |
| 11 | **Behavioural nuisances to match.** Locale/diacritic folding (`PlaceSearchText.normalized`), `localizedStandardCompare` sorting, fractional ISO-8601, `CLLocation.distance` geodesic vs haversine, `MKMapPointsPerMeterAtLatitude` constants, SF Symbol names, occupancy code strings. | `PlaceSearch.swift:7-28`; `AppViewModel.swift:209`; `Models.swift:268-293`. | Parity tests with tolerances; port the exact tables/codes; accept small numeric differences only where tests allow. |
| 12 | **Toolchain mismatch.** Blood 0.0.23 was validated on Xcode 27.2 / Swift 6.4.2; this machine has Xcode 27.3 / SDK 27.3. `blood-swift` `package` validates Mach-O platform floors exactly. | `tools/blood-swift/README.md:321-326`; environment. | Run the Phase 0 link spike first; treat version mismatch as a stop-and-check. |

**Open questions the spikes should close** (they change only the UI endgame, not the M1 recommendation):
- Does a `blood-swift`-generated XCFramework actually link into the existing SwiftUI app and run on the iOS simulator? (spike `Spikes/blood-swift`)
- Can Blood Native run Expo Go + react-native-maps on the simulator, with nested `RNMapsMarker`/`RNMapsPolyline` children and region events through `v.on_event`? What does 160 markers cost? (spike `Spikes/blood-native`)
- Does `ui.ios.Surface` render a frame at all on iOS (text + touch), and what host glue is really required? (spike `Spikes/ui-ios`)
- Does `pkg/http` (or any TCP/DNS path) build and link for iOS, and how large is the resulting app-size delta?

## 6. Recommendation for the first milestone

**Do the blood-swift/shell route first (lead README route A): a Blood `RoutivioCore` XCFramework used by the existing SwiftUI + MapKit app, with the Berlin radar live map as the first vertical slice.**

| Route | What is Blood after M1 | Map | First-milestone risk | Verdict |
|---|---|---|---|---|
| **blood-swift/shell** | DTO decode, viewport geometry, filters/failover; SwiftUI/MapKit untouched | full current MapKit, 3D consists and follow camera | low–medium; new ABI + XCFramework tooling | **do first** |
| **Blood Native** | all UI + state; react-native-maps basemap; vehicles as simple markers | partial: no screen projection, 60 fps motion, 3D consists, label collision; no MapKit search/directions | high; alpha runtime + map module work | pilot after M1, UI endgame if simpler map accepted |
| **ui.ios.Surface** | all UI drawn by Blood's Metal renderer | none; would need a map from scratch; no image uploads | very high | not for M1 |

Rationale: the 1,323-LOC map layer is the app's moat and the one thing Blood cannot reproduce today; the ≈1.8–2.0k-LOC pure core is exactly what Blood makes safer to change and easier to test. A Blood-decoded, Blood-filtered Berlin radar is a real, visible milestone, ships without a UI rewrite, and produces the fixtures/tests that any later UI route would reuse. Revisit the UI endgame only after Phases 1–3 and the spike answers above; a Blood Native pilot can start on non-map sheets in parallel without blocking M1.

## References

- Source: `Routivio/*.swift`, `Tests/*.swift`, `BUILD_ON_MAC.md`, `README.md` (line references inline).
- Blood v0.0.23: `docs/targets.md`, `docs/guide/ffi.md`, `docs/guide/ui.md`, `tools/blood-swift/README.md`, `pkg/ui/ios/surface.blood`, `pkg/ui/ios/BloodViewController.m`, `pkg/http/README.md` (in `/tmp/blood-research/blood`).
- blood-native 0.2.1: README, AGENTS.md, `docs/GUIDE.md` (“Native views” → `RNMapsMapView`), `src/phone.ts`, `blood/native/foreign.blood` (in `Spikes/blood-native/routivio/node_modules/blood-native`).
- react-native-maps docs (master, fetched 2026-12-26): https://github.com/react-native-maps/react-native-maps/blob/master/docs/mapview.md , `marker.md`, `polyline.md`; Fabric requirement table in its README.
- Lead synthesis: `Docs/Blood/README.md`; spikes: `Spikes/*/FINDINGS.md`.
