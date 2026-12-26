# Routivio → Blood porting matrix

> Read-only engineering map of the Routivio iOS app for a Blood rewrite (2026-12-26).
> Baseline: `main` @ `de29e40` (2026-12-25); 21 files / 5,906 LOC in `Routivio/*.swift`; iOS deployment target 17.0; Xcode 27.3 / SDK 27.3.
> Analysis only: no builds were run and no app source was changed. Route names are spelled out because the task brief and the lead README letter them differently:
> **blood-swift/shell** = Blood core as an XCFramework inside the existing SwiftUI + MapKit app; **Blood Native** = the third-party Expo/Fabric all-Blood UI route; **ui.ios.Surface** = the official `pkg/ui` Metal-drawn UI.
> Spike evidence lives in `Spikes/*/FINDINGS.md`; this file is the code map those results should be read against.
> Blood reference: v0.0.23 (`/tmp/blood-research/blood`), `tools/blood-swift`, `pkg/ui`, `blood-native@0.2.1`.
>
> **As-built (2026-12-26):** Phase 1 landed as `Blood/RoutivioRadar` — see [README §3.1](README.md) and [`Blood/README.md`](../../Blood/README.md). Blood now owns radar decode, timestamp freshness, viewport clipping and service-info reduction; line/mode filtering stayed Swift; deployment target is now 17.4.

## 0. TL;DR

- **Size/shape.** 21 files, 5,906 LOC in `Routivio/*.swift` (+ 484 LOC `Tests/`, a 188-LOC widget and a 126-LOC watch app). 10 files import MapKit (3,652 LOC, 62%). The layer that cannot be substituted is 1,323 LOC (22%): `TransitMapView` 471 + `Components` 553 + `Drive` 299.
- **Best Blood seam.** ≈1.8–2.0k LOC is pure value logic — DTO decode, viewport geometry, MOTIS polyline decode and time interpolation, `Drive`/`Consist` math, search text/directory/cache. It already has a harness (`Tests/*.swift`, six standalone executables).
- **MapKit is the gate.** The app needs (a) 4-screen-corner viewport projection on a pitched/rotated map, (b) per-frame screen-space placement and Core Animation 3D consists for ≤160 vehicles, (c) MapKit-only search / directions / reverse geocoding. Blood has no MapKit binding; none of the three routes supplies (a)–(c) today.
- **Data is well specified.** 3 transit hosts (BVG, VBB, Transitous) + Open-Meteo + BrokenLifts + optional user alerts worker; all GET except alerts. The sharp edges — `[]` empty radar, `realtimeDataUpdatedAt` freshness, `bvg:` prefix, trapezoid filtering, nextStopovers, MOTIS time-interpolation — are enumerated in §2 and already pinned by tests.
- **Blood Native can host react-native-maps** (`v.native(..., "RNMapsMapView", ...)`; its guide lists that name), which covers camera pitch/heading, markers, polylines and region events. It does not cover screen-space projection, 60 fps animation, 3D consists or label collision — a Blood Native map is a simpler 2D product, not parity.
- **blood-swift is the safest first route**, but its derived ABI is deliberately small: no Option, generics, handles, payload enums, `str` returns, `fails`/`needs` or `mut` in `@derive(abi.Swift)`. Use a JSON-string boundary or explicit schema for the first slice. Linking Blood raises the iOS floor to 17.4 (app is 17.0).
- **Recommendation: blood-swift/shell first** with the Berlin radar live-map slice (decode → filter → existing map). Make Blood Native the UI endgame only once a native-module plan for the vehicle layer exists; `ui.ios.Surface` cannot host MapKit and its iOS host rejects image uploads (no map tiles).

## 1. File inventory
