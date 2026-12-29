# Blood in native Routivio

This directory holds the first production slice written in Blood: the Berlin radar
response decode, validation and viewport clipping. Swift keeps URLSession, the poll
loop, failover and the MapKit/3D rendering; it calls Blood through a generated Swift
package and maps the result back into its existing `Vehicle` model. The same native library
now calculates the vehicle velocity profile and Follow camera yaw. Routivio builds and runs
from `Routivio.xcodeproj` with the checked-in XCFramework.

## BloodKit vehicle layer

`RoutivioVehicles` uses Blood 0.0.25 and a pinned BloodKit dependency. Its transparent Metal pass
draws shaded, beveled vehicles over MapKit. It consumes projected ground axes from the existing
vehicle poses and scales each body uniformly in metres with bounded magnification at wide zooms.
The same camera control offers centered Follow and the lower, forward-looking Street view.

The Xcode project links separate arm64 device and simulator slices. To regenerate them, run
`bash Blood/scripts/build_vehicles.sh` from the repository root. The script verifies the package
lock, runs the Blood tests and rebuilds the XCFramework. An ordinary Xcode build uses the
checked-in slices and needs neither the Blood compiler nor Expo.

Research, options and evidence: [`../Docs/Blood/README.md`](../Docs/Blood/README.md).

## What is here

| Path | Role |
| --- | --- |
| `RoutivioRadar/radar.blood` | `std.json` DTOs + `radar_decode(request) -> response` (pure, no I/O) |
| `RoutivioRadar/motion.blood` | Vehicle acceleration, braking and Follow camera yaw |
| `RoutivioRadar/c_api.blood` | C exports for radar decoding and vehicle motion |
| `RoutivioRadar/RoutivioRadar.binding` | Explicit `blood-swift` schema for the exported functions |
| `RoutivioRadar/radar_tests.blood` | 9 Blood tests covering the live BVG sample, motion and Follow camera yaw |
| `RoutivioRadar/package.blood` | package manifest (`ffi: Ffi { symbols: ["rv_*"] }`) |
| `scripts/test.sh` | build the std workspace and run the Blood tests |
| `bench/` | Swift vs Blood decode benchmark (`bench/README.md`, `bench/main.swift`, `bench/radar-sample.json`) |
| `scripts/build_package.sh` | staticlibs → header → validate → generate → package |
| `scripts/bench.sh` | build the macOS slice and run the benchmark |
| `../Packages/RoutivioRadar/` | **generated, committed**: Swift 6 package + 2-slice XCFramework |
| `../Routivio/RadarBlood.swift` | Swift bridge: request JSON → `radarDecode` → `Vehicle` |
| `../Routivio/TransitService.swift` | `RadarCoreBridge.decode` hook; Swift decoder kept as fallback |
| `../Routivio/RoutivioApp.swift` | installs the bridge in `init` |

`Blood/.work/` (std copy workspace) and `Blood/.build/` (headers/libs) are gitignored.

## Boundary contract

`rv_radar_decode` is the `blood-swift` wire convention for
`fn radar_decode(request string) -> string throws RoutivioRadarError as rv_radar_decode`:

```c
int32_t rv_radar_decode(const uint8_t *p0_ptr, size_t p0_len,
                        uint8_t *out_ptr, size_t out_len, uint64_t *written,
                        uint8_t *err_ptr, size_t err_len);
```

Request JSON (`RadarBloodRequest` in Swift):

```json
{ "body": "<raw radar response text>",
  "prefix": "bvg:" | "",
  "now": 1798280926.0,
  "corners": [ {"latitude": 52.55, "longitude": 13.35}, ... four corners ] }
```

Response JSON (camelCase, null for absent optionals):

```json
{ "status": "ok" | "stale" | "decodeFailed" | "badRequest",
  "updatedAt": 1798280826 | null,
  "movements": 5,
  "vehicles": [ { "id": "bvg:...", "line": {"id","name","product","operatorName","colorHex"},
                 "direction": "...", "latitude": 52.52, "longitude": 13.42,
                 "nextStopovers": [ ... ], "occupancy": "low"|null, "notices": [] } ] }
```

Stopover dates are **epoch seconds** (`arrivalEpoch`, `plannedArrivalEpoch`, `departureEpoch`,
`plannedDepartureEpoch`) parsed in Blood with `std.time.parse_rfc3339`; Swift calls
`Date(timeIntervalSince1970:)` (no `DateParser`).

Status semantics mirror the Swift decoder it replaces:
- `ok` — decoded (including a valid empty `[]` response → 0 vehicles).
- `stale` — `realtimeDataUpdatedAt` outside the original −60 s … +300 s window
  (Swift throws `ServiceError.emptyResponse`).
- `decodeFailed` — bad JSON, missing required fields, or movements present with no location
  (Swift `ServiceError.decodingFailed`).
- `badRequest` — the request JSON itself did not decode (Swift falls back to its decoder).

The Blood decode also owns: the `bvg:` id prefix, direction fallback, line name/product/operator/
colour mapping, stopover ids/dates/delays/platforms, service occupancy + notice reduction, and the
four-corner trapezoid viewport clip (`RadarViewport.contains`).

## Commands

```sh
# prerequisites: Blood 0.0.23 toolchain at ../.blood-toolchain, a Blood checkout at /tmp/blood-research/blood
cd Blood
./scripts/test.sh                 # 7 Blood tests
./scripts/build_package.sh        # rebuild Packages/RoutivioRadar (needs Spikes/blood-swift/tool-build/tool/blood_swift)
```

`build_package.sh` sets `BLOOD_IOS_SDK` / `BLOOD_IOS_SIMULATOR_SDK` via xcrun and builds both
slices; `blood_swift validate` checks the binding schema against the compiler-emitted header.
The generated package must be committed after a rebuild because the app links its XCFramework.

Simulator build (this machine; DSH-sandbox env makes xcodebuild work):

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export CFFIXED_USER_HOME=/tmp/routivio-blood-home
xcodebuild -project Routivio.xcodeproj -scheme Routivio -configuration Debug \
  -destination "platform=iOS Simulator,id=<UDID>" -derivedDataPath Build/blood-phase1-derived \
  CODE_SIGNING_ALLOWED=NO -IDEPackageSupportDisableManifestSandbox=1 \
  -IDEPackageSupportDisablePluginExecutionSandbox=1 ENABLE_USER_SCRIPT_SANDBOXING=NO \
  "OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox" build
```

Install and launch with `xcrun simctl launch <UDID> com.rc.BerlinLive -BerlinPreview`. In Debug the
bridge logs `RoutivioRadar: Blood decoded N vehicles from M movements`. The six standalone Swift
checks (`BUILD_ON_MAC.md`) still pass: they do not link the package, so `RadarCoreBridge.decode` is
nil and the original Swift decoder runs as the fallback.

## Performance

Measured after moving date parsing into Blood: **≈22.4× end-to-end** (Swift full path ~6.3 ms vs
Blood full path ~281 µs on the 22.7 KB sample). Blood returns epoch seconds; Swift no longer runs
`DateParser`, so its map step is ~5 µs. Before that change it was 1.00× (Swift date parsing
dominated). See [`bench/README.md`](bench/README.md); reproduce with `./scripts/bench.sh 1000`.

## Notes and limits of this slice

- The UI-level line/mode/route filter (`AppViewModel.displayedVehicles`) is still Swift and runs on
  the Blood-decoded vehicles.
- The BVG→VBB failover, 90 s cooldown and 5 s poll schedule are still Swift (`TransitService.radar`).
- The radar request uses `polylines=false`; the optional `polyline` geometry is not parsed by Blood
  (the app hydrates movement paths separately, unchanged).
- `@derive(abi.Swift)` derived mode cannot return strings or arrays; this boundary uses the
  explicit schema (`generate` + `package`) with a JSON-string request/response instead.
- iOS deployment floor is now 17.4 for the project and Routivio target (Blood runtime requirement);
  the widget target stays at 17.0.
