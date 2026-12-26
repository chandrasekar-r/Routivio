# Radar decode benchmark — Swift vs Blood (2026-12-26)

Apple Silicon Mac, macOS 27.3, Xcode 27.3 / Swift 6.4.4. `swiftc -O`; Blood 0.0.23 `--release`
macOS-arm64 staticlib. One process: 20 warm-up iterations, then 500–1000 timed iterations; medians.

## What is measured

Both paths decode the same live 22,707-byte BVG radar response (`radar-sample.json`: 5 movements,
20 stopovers) for the same viewport and `bvg:` prefix:

- **Swift path**: `JSONDecoder(RadarResponseDTO)` → `vehicle(prefix:)` mapping → `RadarViewport.contains` filter.
- **Blood path**: `rv_radar_decode` (Blood `std.json` decode + mapping + viewport filter + date parsing)
  → `JSONDecoder` of the response JSON → the small Swift model mapping.

Both return the same 5 vehicle ids (parity check in `main.swift`).

## Result — after moving date parsing into Blood

| Stage | Median |
| --- | ---: |
| Swift JSONDecoder decode | 255 µs |
| Swift map + filter | 6040 µs |
| **Swift full path** | **6300 µs** |
| Blood C decode (decode + map + filter + dates) | 154 µs |
| Swift decode of Blood response JSON | 121 µs |
| Swift map Blood response | 5.4 µs |
| **Blood full path** | **281 µs** |
| **End-to-end speedup** | **≈22.4×** |

Repeated runs (1000 iterations): Swift full 6.08–6.85 ms; Blood full 258–299 µs; speedup 22.4–23.5×.

Before this change (ISO date strings, Swift `DateParser` for every stopover) the same harness
measured 5599 µs vs 5577 µs — **1.00×** — because ~5.3–6.0 ms was Swift mapping dominated by
`ISO8601DateFormatter`.

### What changed

- Blood's `OutStopover` now returns `arrivalEpoch` / `plannedArrivalEpoch` / `departureEpoch` /
  `plannedDepartureEpoch` as f64 Unix seconds, parsed with `std.time.parse_rfc3339` in Blood
  (it was ISO strings). Swift builds `Date(timeIntervalSince1970:)` directly — no `DateParser`.
- That cut the Swift map from ~6.0 ms to **5.4 µs**; Swift's own JSON decode of the (small) Blood
  response stays ~120 µs.

## Reading

- End-to-end the radar decode is now **≈22–23× faster** (≈6.2 ms → ≈0.28 ms per response on this
  sample). The remaining cost is split between the Blood C decode (~154 µs) and Swift decoding the
  response JSON (~121 µs); the model mapping is negligible now.
- A further win would be dropping the response JSON re-decode (~121 µs), e.g. a flatter wire shape
  or a binary payload — optional; at a 5 s poll this is already 0.005% of the interval.
- Caveats: this is a microbenchmark of decode only (no network); run on one Apple Silicon Mac;
  medians drift with machine load (use repeated runs); both paths are release builds.

## Reproduce

```sh
cd Blood
./scripts/bench.sh 1000
```

This builds the macOS slice, compiles `Blood/bench/main.swift` with `Routivio/Models.swift` +
`Routivio/APIModels.swift` and runs it on `Blood/bench/radar-sample.json`. The fixture is from the
2026-12-26 live BVG radar capture (also embedded in `Blood/RoutivioRadar/radar_tests.blood`).
