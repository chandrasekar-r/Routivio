# Radar decode benchmark — Swift vs Blood (2026-12-26)

Apple Silicon Mac, macOS 27.3, Xcode 27.3 / Swift 6.4.4. `swiftc -O`; Blood 0.0.23 `--release`
macOS-arm64 staticlib. One process: 20 warm-up iterations, then 500–1000 timed iterations; medians.

## What is measured

Both paths decode the same live 22,707-byte BVG radar response (`radar-sample.json`: 5 movements,
20 stopovers) for the same viewport and `bvg:` prefix:

- **Swift path** (pre-Phase-1): `JSONDecoder(RadarResponseDTO)` → `vehicle(prefix:)` mapping →
  `RadarViewport.contains` filter.
- **Blood path** (Phase 1): `rv_radar_decode` (Blood `std.json` decode + mapping + viewport filter)
  → `JSONDecoder` of the response JSON → the same Swift model mapping the app uses.

Both return the same 5 vehicle ids (parity check in `main.swift`).

## Result (median, representative 1000-iteration run)

| Stage | Time |
| --- | ---: |
| Swift JSONDecoder decode | 227 µs |
| Swift map + filter | 5385 µs |
| **Swift full path** | **5599 µs** |
| Blood C decode (decode + map + filter) | 121 µs |
| Swift decode of Blood response JSON | 90 µs |
| Swift map Blood response | 5369 µs |
| **Blood full path** | **5577 µs** |
| **End-to-end speedup** | **1.00×** |

Repeated runs: Swift JSONDecoder 225–264 µs; Blood C decode 120–142 µs (≈1.8× faster); full path
1.00–1.01×.

## Reading

- The Blood decode stage is ≈**1.8× faster** than Swift JSONDecoder (121 µs vs 227 µs), but that
  stage is only ~4% of the workload.
- ~5.3–6 ms of the ~5.6–6.5 ms is Swift model mapping, dominated by `DateParser`
  (`ISO8601DateFormatter`, 4 dates per stopover). The Phase 1 JSON boundary also adds ~90 µs to
  decode the Blood response.
- **No measurable end-to-end speedup from Phase 1.** It is performance-neutral by design; its value
  is correctness, testability and ownership.

Where the 5 ms lives, if speed is the next goal: move the mapping/date parsing into Blood and
return epoch numbers (avoid Swift `DateParser`), or parse dates once. Even a full win is milliseconds
on a 5 s poll, so the network RTT dominates user-visible latency.

## Reproduce

```sh
cd Blood
./scripts/bench.sh 1000
```

This builds the macOS slice, compiles `Blood/bench/main.swift` with `Routivio/Models.swift` +
`Routivio/APIModels.swift` and runs it on `Blood/bench/radar-sample.json`. The fixture is from the
2026-12-26 live BVG radar capture (also embedded in `Blood/RoutivioRadar/radar_tests.blood`).
