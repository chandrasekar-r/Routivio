# Blood → Swift iOS spike — RoutivioCore

Date: 2026-12-26 (Europe/Berlin) · shared task: task-3 · write scope: Spikes/blood-swift/

**Verdict: viable for a first milestone, but only for scalar / flat-record logic.** The full path
works end to end on the simulator: Blood source → @derive(abi.Swift) → generated Swift 6 package +
2-slice XCFramework → local SwiftPM dependency in a SwiftUI + MapKit app → xcodebuild → install →
screen showing values computed by Blood. One product change is unavoidable: Routivio's
IPHONEOS_DEPLOYMENT_TARGET must move from 17.0 to 17.4 (fixed floor of blood-swift's Apple matrix).

## TL;DR evidence

- blood_swift 0.1.0 built from /tmp/blood-research/blood (Blood 0.0.23): load 16 s, build 2 s, 3.4 MB binary.
- routivio_core: 4 flat records + 7 functions, 9 Blood tests pass; includes a BVG radar summary decoded
  with std.json from a 22.7 KB live radar payload (string input) and a Drive.pose motion profile port.
- blood_swift derive --platforms ios: 27–35 s → SwiftPM 6 package + CRoutivioCore.xcframework (ios-arm64
  and ios-arm64-simulator slices, arm64 only, LC_BUILD_VERSION minos 17.4), total 1.6 MB.
- SwiftUI + MapKit demo app (xcodegen, local package dependency): clean xcodebuild 21 s,
  incremental 3–8 s, BUILD SUCCEEDED on Xcode 27.3, installed and launched on a fresh iPhone 17e
  simulator (iOS 27.0). All 7 generated functions are called from the app.
- Screenshot: screenshots/demo.png. It shows Haversine 2481.4 m, bearing 255.48°, Drive.pose 56 % ·
  11.38 m/s, FollowPose yaw 0.0906 rad, BVG radar 5 vehicles · 10 delayed / 20 stopovers / max 120 s.
- Linkage proof: 7 _bloodswift_routivio_core_* T symbols are present in RoutivioCoreDemo.debug.dylib
  (the static archive is absorbed into the app dylib); the app links only that dylib + libSystem.

## Environment

- Blood: .blood-toolchain/bin/blood → blood 0.0.23 (#d1b78d0b, store vintage #ce5d0f30)
- Blood checkout: /tmp/blood-research/blood (same v0.0.23; source of std/, pkg/abi/, tools/blood-swift/)
- Xcode 27.3 (27C47), Apple Swift 6.4.4, iPhoneSimulator27.3 SDK, iOS 27.0 simulator runtime
- Host: macOS 27.3 arm64; xcodegen 2.46.0 at /opt/homebrew/bin/xcodegen
- Simulator used: BloodSwift-Spike (iPhone 17e, iOS 27.0), UDID 3896AE27-62B3-4713-813F-890D08062650
  (created with: xcrun simctl create BloodSwift-Spike com.apple.CoreSimulator.SimDeviceType.iPhone-17e
  com.apple.CoreSimulator.SimRuntime.iOS-27-0; UDID also in screenshots/simulator-udid.txt)

## What is in this directory

    Spikes/blood-swift/
    ├── FINDINGS.md                    this file
    ├── routivio_core/                  the Blood package (source of truth)
    │   ├── package.blood
    │   ├── routivio_core.blood         types + 7 @derive(abi.Swift) functions
    │   └── routivio_core_tests.blood   9 Blood tests (incl. 22.7 KB radar sample raw string)
    ├── generated/RoutivioCore/         derived output: Package.swift, Sources/, Artifacts/
    ├── app/                            xcodegen project.yml + SwiftUI/MapKit demo + generated xcodeproj
    ├── scripts/                        build_tool.sh, test_core.sh, derive_ios.sh, build_app.sh, run_app.sh
    ├── screenshots/demo.png            proof screenshot (iPhone 17e, iOS 27.0)
    ├── screenshots/simulator-udid.txt
    ├── tool-build/tool/blood_swift     the built generator (3.3 MB); its db + checkout copy were trimmed
    ├── dev-workspace/                  std + pkg/abi + routivio_core copy for blood test (26 MB; kept)
    └── build/                          xcodebuild logs only (DerivedData was trimmed to keep the tree small)

The intermediate directories are regenerable. A clean checkout only needs routivio_core/, generated/,
app/, scripts/, screenshots/ plus the toolchain/checkout above. After the spike I removed
build/*DerivedData and tool-build/{work,db-apple} (336 MB db + 26 MB checkout copy); rerun
build_tool.sh to recreate them (16 s + 2 s). dev-workspace is kept so test_core.sh runs immediately.
The app was built and screenshotted before the trim (screenshot + logs remain).

## 1. Build blood_swift from the checkout (one-time)

The tool is an opt-in workspace member (not in the root workspace). The README's disposable layout works:
copy std/ and tools/blood-swift/ beside a fresh workspace.blood.

    cd /Users/rc/Downloads/BerlinLive
    export XDG_CACHE_HOME=/tmp/blood-swift-cache   # MUST be outside the git checkout
    export BLOOD_STD_STORE=0                       # hide the bundled std-store (the checkout has std/)
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    BLOOD=$PWD/.blood-toolchain/bin/blood
    W=Spikes/blood-swift/tool-build/work/checkout
    mkdir -p $W/tools Spikes/blood-swift/tool-build/tool
    cp -R /tmp/blood-research/blood/std $W/std
    cp -R /tmp/blood-research/blood/tools/blood-swift $W/tools/blood-swift
    printf 'Workspace { members: ["std", "tools/blood-swift"] }\n' > $W/workspace.blood
    $BLOOD --db Spikes/blood-swift/tool-build/db-apple load $W                      # 16 s
    $BLOOD --db Spikes/blood-swift/tool-build/db-apple build blood_swift.main --dev \
      -o Spikes/blood-swift/tool-build/tool/blood_swift                             # 2 s

or simply ./scripts/build_tool.sh (repeats all of the above).

blood_swift targets --platforms ios prints the two rows used by this spike:

    ios-arm64           arm64-apple-ios17.4            ios-arm64   2  17.4  iphoneos         ios-arm64
    ios-arm64-simulator arm64-apple-ios17.4-simulator  ios-sim-arm64 7  17.4  iphonesimulator ios-arm64-simulator

(columns: label, triple, short_name, lc_platform, min_os, sdk, xcframework_member).
With no --platforms the default matrix has 10 rows (macos, ios, maccatalyst, tvos, watchos, visionos);
the default selection is macos,ios = 3 slices. We only rebuilt the ios family in this spike.

## 2. routivio_core — Blood package and tests

package.blood:

    Package {
        name: "routivio_core"
        version: "0.1.0"
        caps: []
        deps: [Dep { name: "abi" }]
    }

deps abi is needed for @derive(abi.Swift); derive's staged workspace puts std/, pkg/abi/ and the
package at app/ and resolves the abi member by name. Namespace: routivio_core (one namespace per module).

Exported surface (every type and every function carries @derive(abi.Swift) — see gotcha 3):

    pub struct GeoPoint     { latitude: f64, longitude: f64 }
    pub struct DriveRamps   { entry: f64, exit: f64 }
    pub struct DriveProfile { progress: f64, velocity: f64, speed_mps: f64, arc: f64 }
    pub struct RadarSummary { parsed: bool, movements: u32, stopovers: u32, delayed_stopovers: u32,
                              max_delay_s: i32, first_lat: f64, first_lon: f64, updated_at: i64 }

    haversine_m(a: GeoPoint, b: GeoPoint) -> f64
    bearing_deg(a: GeoPoint, b: GeoPoint) -> f64
    angle_delta(a: f64, b: f64) -> f64
    follow_turn(heading: f64, bearing: f64, elapsed: f64, reduced: bool) -> f64
    drive_ramps(duration: f64, braking_duration: f64) -> DriveRamps
    drive_profile(now: f64, began: f64, duration: f64, a: f64, b: f64, speed_ratio: f64,
                  entry: f64, exit: f64, timed: bool) -> DriveProfile
    radar_summary(text: str) -> RadarSummary

The math is a literal port of Routivio/Drive.swift: Drive.pose's entry/cruise/exit velocity profile
(the progress integral is normalized so the area is 1), FollowPose's atan2(sin, cos) yaw step,
angle wrap, plus WGS-84 haversine + initial bearing (mean radius 6371008.8 m). radar_summary parses
the BVG /radar JSON with std.json.Value.parse, counts movements / nextStopovers / positive
departureDelay, and returns the first location + realtimeDataUpdatedAt; malformed JSON returns
parsed=false instead of failing (derived mode cannot express errors).

Tests (dev workspace = a copy of std/ + pkg/abi/ + routivio_core/, workspace.blood lists all three;
this is exactly what derive stages):

    cd Spikes/blood-swift
    rsync -a --delete routivio_core/ dev-workspace/routivio_core/
    cd dev-workspace
    XDG_CACHE_HOME=/tmp/blood-swift-cache BLOOD_STD_STORE=0 PATH=$REPO/.blood-toolchain/bin:$PATH \
      blood test routivio_core/routivio_core.blood
    # ok listed=0 picked=9 executed=9 passed=9 failed=0 skipped=0 refused=0

or ./scripts/test_core.sh. Timing: scoped run ~7–10 s. A bare blood test in that workspace also runs
std + abi: 116 tests, 4 m 29 s, so keep the file argument for iteration. Add BLOOD_NO_VERDICT_CACHE=1
to force execution (a second run reports cached=9 executed=0).

## 3. Derive the Swift package + XCFramework

    cd /Users/rc/Downloads/BerlinLive
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    export XDG_CACHE_HOME=/tmp/blood-swift-cache BLOOD_STD_STORE=0
    Spikes/blood-swift/tool-build/tool/blood_swift derive \
      --checkout /tmp/blood-research/blood \
      --package Spikes/blood-swift/routivio_core \
      --module RoutivioCore \
      --out Spikes/blood-swift/generated/RoutivioCore \
      --blood /Users/rc/Downloads/BerlinLive/.blood-toolchain/bin/blood \
      --platforms ios

Result (28 s; 27 s before radar, 35 s with radar — the range is wall clock on this machine):

    ok: 7 symbols, 4 types -> .../generated/RoutivioCore/.bloodswift-.../pkg
    ok: 2 validated slices (ios) -> .../Artifacts/CRoutivioCore.xcframework
    ok: RoutivioCore derived from 11 symbols -> .../generated/RoutivioCore/Package.swift (2 slices: ios)

or ./scripts/derive_ios.sh (same flags). --package, --out absolute paths are checked; the scratch
directory is removed on success (only a failed install leaves it).

### Generated tree

    generated/RoutivioCore/
    ├── Package.swift
    ├── Sources/
    │   ├── CRoutivioCore/RoutivioCore.h        compiler-emitted C header (46 lines)
    │   ├── CRoutivioCore/module.modulemap      module CRoutivioCore { header "RoutivioCore.h"; export * }
    │   └── RoutivioCore/RoutivioCore.swift    generated Swift 6 wrapper (236 lines)
    └── Artifacts/CRoutivioCore.xcframework/
        ├── Info.plist
        ├── ios-arm64/{Headers/CRoutivioCore/{RoutivioCore.h,module.modulemap}, libRoutivioCore-ios-arm64.a}
        └── ios-arm64-simulator/{Headers/..., libRoutivioCore-ios-arm64-simulator.a}

Package.swift (generated, verbatim):

    // swift-tools-version: 6.0
    import PackageDescription
    let package = Package(
        name: "RoutivioCore",
        platforms: [.iOS("17.4")],
        products: [.library(name: "RoutivioCore", targets: ["RoutivioCore"])],
        targets: [
            .binaryTarget(name: "CRoutivioCore", path: "Artifacts/CRoutivioCore.xcframework"),
            .target(name: "RoutivioCore", dependencies: ["CRoutivioCore"], path: "Sources/RoutivioCore"),
        ]
    )

Notes:
- Swift module RoutivioCore (Swift wrapper) + C module CRoutivioCore (header, modulemap).
- Once linked, everything is one static archive; no extra -framework / linker flags were needed.
- The header carries the exported symbols plus the five embedding runtime declarations
  (blood_thread_enter, blood_thread_leave, blood_last_trap_code, blood_last_trap_msg,
  blood_cdylib_last_trap). The Swift wrapper does NOT call blood_thread_enter; it only polls
  blood_cdylib_last_trap() after each call.
- Sizes after radar: XCFramework 1.6 MB (device .a 822,312 B, simulator .a 811,680 B), wrapper 236 lines.
  Before radar: 1.1 MB (573,224 B / 562,800 B).
- Verify slices: file → arm64; lipo -info → Non-fat arm64; otool -l → LC_BUILD_VERSION platform 2 (device)
  / 7 (simulator), minos 17.4. Info.plist lists exactly ios-arm64 and ios-arm64-simulator.
- Package.swift, header, wrapper and modulemap are chmod 600 (cosmetic).

## 4. SwiftUI + MapKit app

app/ is generated by xcodegen 2.46.0 from app/project.yml:
- one application target RoutivioCoreDemo (iOS 17.4, Swift 6.0, TARGETED_DEVICE_FAMILY=1)
- local package dependency: packages.RoutivioCore.path = ../generated/RoutivioCore, product RoutivioCore
- generated RoutivioCoreDemo.xcodeproj contains XCLocalSwiftPackageReference "../generated/RoutivioCore".

app/RoutivioCoreDemo/ContentView.swift: a full-screen MapKit Map with a route polyline between
Alexanderplatz and Brandenburger Tor, two annotations, and a material header card listing values
returned by RoutivioCore. app/RoutivioCoreDemo/radar-sample.json is bundled as a resource and passed
to radarSummary. All 7 generated functions are called on screen.

Build (the extra env/flags below are DSH-sandbox workarounds — see gotcha 5; a normal Mac needs none):

    cd Spikes/blood-swift/app
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    export CLANG_MODULE_CACHE_PATH=/tmp/blood-swift-cache/clang-module-cache
    export SWIFTPM_MODULECACHE_OVERRIDE=/tmp/blood-swift-cache/swiftpm-module-cache
    export CFFIXED_USER_HOME=/tmp/blood-swift-home
    export TMPDIR=/tmp/blood-swift-tmp
    export SWIFTPM_DISABLE_SANDBOX=1 SWIFT_BUILD_USE_SANDBOX=0
    xcodebuild -project RoutivioCoreDemo.xcodeproj -scheme RoutivioCoreDemo -configuration Debug \
      -destination 'platform=iOS Simulator,id=3896AE27-62B3-4713-813F-890D08062650' \
      -derivedDataPath ../build/DerivedData CODE_SIGNING_ALLOWED=NO \
      -IDEPackageSupportDisableManifestSandbox=1 \
      -IDEPackageSupportDisablePluginExecutionSandbox=1 \
      ENABLE_USER_SCRIPT_SANDBOXING=NO 'OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox' build

or ./scripts/build_app.sh (reads the UDID from screenshots/simulator-udid.txt).

Timings: clean build (after rm -rf build/DerivedData) 21 s; incremental 3–8 s; 14 s when forcing
SWIFT_VERSION=5.0 SWIFT_STRICT_CONCURRENCY=minimal (to mimic Routivio's target — still BUILD SUCCEEDED).

Install / launch / screenshot:

    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    UDID=3896AE27-62B3-4713-813F-890D08062650
    xcrun simctl install $UDID build/DerivedData/Build/Products/Debug-iphonesimulator/RoutivioCoreDemo.app
    xcrun simctl launch $UDID dev.routivio.spike.routiviocoredemo
    sleep 20     # first boot: MapKit tiles take a few seconds to appear; wait before screenshotting
    xcrun simctl io $UDID screenshot screenshots/demo.png

or ./scripts/run_app.sh. Screenshot: screenshots/demo.png (1170×2532). It shows: Haversine 2481.4 m,
bearing 255.48°, Drive.pose 56 % · 11.38 m/s (velocity ×1.137 · arc 55.6 · ramps 0.18 / 0.22),
FollowPose yaw 0.0906 rad, angleDelta(3.1, −3.1) = −0.0832, BVG radar 5 vehicles · 10 delayed,
20 stopovers, max delay 120 s, updated 1798280826, and 7 Blood functions.
Note: the µs line only times the haversineM call (Date around that one call), not all 7 calls.

Linkage check:

    nm -gU .../RoutivioCoreDemo.app/RoutivioCoreDemo.debug.dylib | grep -c bloodswift   # 7
    otool -L .../RoutivioCoreDemo.app/RoutivioCoreDemo   # debug dylib + libSystem only

## 5. Generated Swift API and type mapping (what actually crossed)

    public struct GeoPoint: Equatable, Sendable { public var latitude: Double; public var longitude: Double; public init(...) }
    public struct DriveRamps / DriveProfile / RadarSummary  — same shape: public vars + memberwise init, Equatable, Sendable
    public func haversineM(a: GeoPoint, b: GeoPoint) -> Double
    public func bearingDeg(a: GeoPoint, b: GeoPoint) -> Double
    public func angleDelta(a: Double, b: Double) -> Double
    public func followTurn(heading: Double, bearing: Double, elapsed: Double, reduced: Bool) -> Double
    public func driveRamps(duration: Double, brakingDuration: Double) -> DriveRamps
    public func driveProfile(now: Double, began: Double, duration: Double, a: Double, b: Double,
                             speedRatio: Double, entry: Double, exit: Double, timed: Bool) -> DriveProfile
    public func radarSummary(_ text: String) -> RadarSummary      # str input is the only unlabelled param
    public enum RoutivioCoreError: Error, Equatable, Sendable { trapped, unknownStatus, protocolViolation, closed }

Swapping snake_case → lowerCamelCase: haversine_m → haversineM, speed_mps → speedMps,
delayed_stopovers → delayedStopovers, max_delay_s → maxDelayS, updated_at → updatedAt.
Flat records cross as flattened scalars in the C header (out-parameters for returns); Swift never sees a C union.

| Blood | Swift | C wire |
|---|---|---|
| f64 / f32 | Double / Float | double / float |
| u8..u64, i8..i64 | UInt8..UInt64, Int8..Int64 | uint*_t, int*_t |
| bool | Bool | bool |
| str input | String | const uint8_t *, size_t |
| [u8] input | Data | const uint8_t *, size_t |
| flat struct in/out | value struct (Equatable, Sendable) | flattened scalars; out params for returns |
| fieldless enum | raw-value enum (per README) | u32 wire |

Exercised in this spike: f64, bool, flat record inputs (GeoPoint), flat record returns (DriveRamps,
DriveProfile, RadarSummary), str input (radarSummary), i64/u32/i32 record fields. Not exercised: f32,
i* integers, enum, nested records, [u8] input. Per the README these are supported by derived mode.

## 6. Derived-mode limits (important for Routivio)

Read from tools/blood-swift/README.md (`Derived mode`) and observed:
- supported: fixed-width ints, f32/f64, bool, void, zero/multi-arg functions, flat and nested flat
  records as inputs and outputs, fieldless enums, read-only str / [u8] inputs.
- refused with a diagnostic: Option, generics, handles, linear types, payload enums, str/[u8] returns,
  functions with fails or needs, refined fields/params, move/inout params.
- flat records return only from infallible, non-optional functions.
- No arrays/Vec fields at all (a record field must be scalar/bool/enum/nested flat record). Pass data
  in as [u8] or as multiple scalar arguments; no str return means no formatted strings.
- Derived mode needs at least one @derive(abi.Swift) function; types-only packages are refused.
- Every exported type and function must carry @derive(abi.Swift) (missing on a function ⇒ derive says
  "types but no ... functions").
- One namespace per binding module. Root namespace is supported.
- The explicit schema mode (schema.binding + c_api.blood + @export shims) remains for Option, errors,
  handles, payload enums etc.; it is much more manual (README `The binding schema`).

Concretely for Routivio: Street (nodes [MKMapPoint], chain [Double]) cannot cross as-is; MapKit types
are not available in Blood. Only self-contained scalar math and JSON summarising fits today. That is
still enough for a first milestone slice (distance/bearing/yaw/velocity profile + radar summary).

## 7. Gotchas / failure log (exact messages)

1) std-store collision (first load attempt):
   error: std/algebra/map_algebra.blood is claimed by both the 'std' package from the backing store and this checkout
   → export BLOOD_STD_STORE=0 so the bundled std-store is not mounted.
2) Cache must be outside the git checkout:
   error: cache directory ".../Spikes/blood-swift/.cache/blood/objs" is inside checkout ".../BerlinLive"; choose a directory outside the checkout
   → export XDG_CACHE_HOME=/tmp/blood-swift-cache (and make the dir).
3) Forgot @derive(abi.Swift) on the functions (only on structs):
   blood_swift: line 0: package has `@derive(abi.Swift)` types but no `@derive(abi.Swift)` functions; derive needs at least one function to build --staticlib
   → put @derive(abi.Swift) above every exported fn. (Also use @derive(Copy, Eq, abi.Swift) on records.)
4) Blood v0.0.23 syntax: no `let mut` (locals are mutable until borrowed):
   refused request: [load] rejected old_syntax: `let mut` was removed; write `let` instead ... routivio_core.blood:159:9
   → use `let x = ...` (then assign freely).
5) DSH-sandbox-only xcodebuild failures (would not happen on a normal dev Mac):
   - "could not build Objective-C module 'SwiftShims'", "unable to open output file /var/folders/.../C/clang/ModuleCache/...: Operation not permitted",
     "cannot open file '/Users/rc/Library/Caches/org.swift.swiftpm/manifests/ManifestLoading/routiviocore.dia'"
     → CLANG_MODULE_CACHE_PATH=/tmp/..., SWIFTPM_MODULECACHE_OVERRIDE=/tmp/..., TMPDIR=/tmp/blood-swift-tmp,
       CFFIXED_USER_HOME=/tmp/blood-swift-home (HOME alone did not move ~/Library/Caches; CFFIXED_USER_HOME did).
   - "sandbox-exec: sandbox_apply: Operation not permitted" during package resolution
     → pass xcodebuild args with the = form: -IDEPackageSupportDisableManifestSandbox=1 (space-separated form is rejected as an unknown flag).
   - same sandbox error during SwiftUI macro expansion: "external macro implementation type 'SwiftUIMacros.StateMacro' could not be found for macro 'State()'; '.../swift-plugin-server' produced malformed response"
     → add -IDEPackageSupportDisablePluginExecutionSandbox=1 ENABLE_USER_SCRIPT_SANDBOXING=NO
       'OTHER_SWIFT_FLAGS=$(inherited) -disable-sandbox' (plus SWIFTPM_DISABLE_SANDBOX=1 SWIFT_BUILD_USE_SANDBOX=0).
   These flags/env are in scripts/build_app.sh. On a normal Mac (outside an outer seatbelt) omit them;
   Xcode's own sandboxes work. Also note Routivio.xcodeproj sets ENABLE_USER_SCRIPT_SANDBOXING = YES.
6) xcodebuild -destination must be an exact booted UDID: with an invalid id it falls back to a generic
   destination and reported watchOS platform mismatches (irrelevant noise).
7) Swift name shadowing: inside CoreReadout (fields bearingDeg / angleDelta), calling bearingDeg(a:b:)
   resolved to the property: "use of 'bearingDeg' refers to instance method rather than global function
   'bearingDeg(a:b:)' in module 'RoutivioCore'". → rename fields or qualify RoutivioCore.bearingDeg(...).
   Also Double(clock.now - started) has no init — time with Date instead.
8) Minor: the README's derive example says --blood /path/to/blood-dev. In this toolchain blood-dev is a
   different 0.4.0 CLI (no map subcommand); use .blood-toolchain/bin/blood (0.0.23) for --blood.
9) Minor: when embedding the 22.7 KB radar sample into the test file via tools.read, its single long line
   was truncated to 2000 chars and the JSON became invalid; re-embedded via python from /tmp/radar-sample.json.
   (Test now passes: radar_summary decodes the live BVG radar sample.)
10) The generated derive output (before radar) failed derive once on missing function derives; after the fix
   all subsequent derives passed. A failed derive leaves the previous product intact (README contract).

## 8. Integrating it into Routivio.xcodeproj (must be done by someone with the write scope; NOT done here)

0. Decide the deployment target: Routivio is IPHONEOS_DEPLOYMENT_TARGET = 17.0; the package is
   .iOS("17.4") and both slices have minos 17.4. An app target at 17.0 will refuse the package.
   Bump the four IPHONEOS_DEPLOYMENT_TARGET = 17.0 entries that apply: project Debug/Release and
   Routivio target Debug/Release (project.pbxproj around lines 280, 303, 336, 375 in the current file).
   (DepartureWidget also has 17.0 at ~391-392; only bump if it links the package. WatchDepartures is
   watchOS 10.0 and should not link it: the watchOS family floor is 26.0.)
1. Copy/stage generated/RoutivioCore to a stable in-repo path, e.g. Packages/RoutivioCore/ (keep
   Package.swift, Sources/, Artifacts/ — the xcframework .a files are binary and may need git add -f if
   .gitignore excludes *.a). 1.6 MB total.
2. Xcode: select the Routivio project → Package Dependencies tab → + → Add Local… → Packages/RoutivioCore →
   add product RoutivioCore to the Routivio target. Equivalent pbxproj additions:
   - XCLocalSwiftPackageReference  relativePath = Packages/RoutivioCore
   - XCSwiftPackageProductDependency  productName = RoutivioCore
   - PBXBuildFile referencing that productRef in the Routivio target's Frameworks build phase,
     and the product in the target's packageProductDependencies.
   Our xcodegen-generated app project is a tiny concrete example: grep XCLocalSwiftPackageReference,
   XCSwiftPackageProductDependency in app/RoutivioCoreDemo.xcodeproj/project.pbxproj.
   (XcodeGen itself is an alternative if the pbxproj were generated; Routivio.xcodeproj is committed.)
3. import RoutivioCore and call it, e.g. in Drive.swift / Components.swift:
       let a = GeoPoint(latitude: c1.latitude, longitude: c1.longitude)
       let b = GeoPoint(latitude: c2.latitude, longitude: c2.longitude)
       let metres = haversineM(a: a, b: b)
       let ramps = driveRamps(duration: 10, brakingDuration: -1)
       let p = driveProfile(now: 5, began: 0, duration: 10, a: 0, b: 100,
                            speedRatio: 1, entry: ramps.entry, exit: ramps.exit, timed: false)
   Avoid free-function name clashes by using module qualification (RoutivioCore.haversineM) where needed.
4. Build the usual way: xcodebuild -project Routivio.xcodeproj -scheme Routivio -configuration Debug
   -destination 'platform=iOS Simulator,id=<UDID>' build
   Inside this DSH sandbox add the env and flags from scripts/build_app.sh (the xcconfig base of the app
   target is Routivio.xcconfig; the flags go on the xcodebuild command line).
5. Verified compatible: the generated module is Swift 6, but a Swift 5.0 / SWIFT_STRICT_CONCURRENCY=minimal
   app target built and imported it successfully (we rebuilt the demo with SWIFT_VERSION=5.0).
6. When the Blood source changes: ./scripts/test_core.sh → ./scripts/derive_ios.sh → re-build the app;
   commit the regenerated package (deterministic per README; not independently re-hashed here).

## 9. Viability assessment — first milestone?

Yes, as a scoped first milestone:
- toolchain works: one source of truth (Blood), no hand-written schema/shim for the supported shapes;
- generated API is idiomatic Swift 6 (Equatable/Sendable structs, typed signatures, snake→camel) and
  behaves like normal SwiftPM; no linker flags, no framework dependencies, XCFramework is a standard
  binaryTarget; build/test cost is small (derive ~30 s, clean app build 21 s, incremental seconds);
- 7 functions including str→std.json decoding and record I/O worked at runtime on iOS Simulator;
- static archive keeps the app self-contained; app links only libSystem.

Risks / costs:
- 17.0 → 17.4 deployment-target bump is a product decision (and the floor is hard-coded in
  tools/blood-swift/src/apple.blood; lowering it would mean editing the generator's matrix, not a flag);
- derived-mode coverage is the limiting factor: no arrays, no string returns, no errors/Option/needs.
  Routivio's Street/match logic and anything formatting text cannot be ported unchanged; only
  scalar/record math and byte/str→record summarisation fit. Budget for reshaping the Swift side.
- the tool is young: blood_swift 0.1.0 lives in tools/ (opt-in workspace), the README has a stale
  --blood blood-dev hint, and nothing here tested device hardware, enum/nested-record/[u8] paths, the
  explicit schema mode, or Swift test targets (--tests). Build output is chmod 600; generated Swift
  code is not yet linted/audited.
- simulator-only runtime verification (iPhone 17e, iOS 27.0); the ios-arm64 device slice was only
  validated structurally (arm64, platform 2, minos 17.4).

Recommended first milestone (thin slice):
1. Port only the self-contained math: haversine, bearing, angle delta, follow turn, Drive ramps
   (driveProfile) — ours are directly reusable (see routivio_core). Keep the Swift originals as a
   reference and add golden parity tests; wire one call site (e.g. a distance readout) behind a flag.
2. Add radarSummary as the first non-trivial data path if the radar feature is in scope (it bundles a
   22.7 KB sample test).
3. Do NOT promise moving "all pure logic": Street/route arrays need a design (bytes encoding or explicit
   schema mode) not supported by derived mode today.
4. Optional follow-ups before committing: confirm enum/nested record/[u8] generation with a tiny extra
   module; run --tests SwiftPM tests; try a Mac Catalyst/macOS slice only if needed.

## 10. Not verified / open questions

- derive --platforms default (macos,ios) or all: only ios family was built. targets showed 10 rows.
- device (physical iPhone) install/run; only simulator execution.
- Swift test target via --tests; README says supported, not tried here.
- enum / nested-record / [u8] input crossings (README-supported, not exercised).
- byte-identical regeneration across runs (README claim; we re-ran derive 3× successfully but did not
  compare hashes from the first run).
- whether 17.4 floor can be lowered without editing blood-swift (no flag surfaced in README/targets).

## Files / commands index

- scripts/build_tool.sh       rebuild blood_swift (16 s + 2 s)
- scripts/test_core.sh        rsync package to dev-workspace, scoped blood test (9 tests)
- scripts/derive_ios.sh       blood_swift derive --platforms ios -> generated/RoutivioCore
- scripts/build_app.sh        xcodebuild the xcodegen demo app (sandbox flags included)
- scripts/run_app.sh          simctl install + launch + screenshot (20 s tile wait)
- routivio_core/routivio_core.blood, routivio_core/routivio_core_tests.blood
- app/project.yml, app/RoutivioCoreDemo/ContentView.swift
- generated/RoutivioCore/Package.swift, Sources/RoutivioCore/RoutivioCore.swift
- screenshots/demo.png (proof), screenshots/simulator-udid.txt
