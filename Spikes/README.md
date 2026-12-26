# Blood rewrite spikes — index

Research date: 2026-12-26. **Phase 1 (Berlin radar decode) has since landed in [`../Blood/`](../Blood/README.md)**. Start with [`../Docs/Blood/README.md`](../Docs/Blood/README.md) for the
options, evidence and plan, and [`../Docs/Blood/porting-matrix.md`](../Docs/Blood/porting-matrix.md)
for the file-by-file porting map.

| Folder | Route | What is here |
| --- | --- | --- |
| [`blood-swift/`](blood-swift/FINDINGS.md) | **A — Blood core + SwiftUI/MapKit shell (recommended first step)** | `routivio_core/` Blood package (4 records, 7 functions, 9 tests), `generated/RoutivioCore/` derived Swift 6 package + XCFramework, `app/` SwiftUI demo, scripts, `screenshots/demo.png` |
| [`blood-native/`](blood-native/FINDINGS.md) | **B — all-Blood UI via Blood Native (Expo/Fabric)** | `routivio/` Blood screen (native Berlin map + live BVG radar), tests, `screenshots/11-routivio-mapready-markers.png` |
| [`ui-ios/`](ui-ios/FINDINGS.md) | **C — official `ui.ios.Surface`** | `app/app.blood`, UIKit host (`host/`), `build.sh`/`run.sh`/`shot.sh`, `shots/` (tap, text field, snapshot, canvas) |

Each `FINDINGS.md` has the exact commands, timings, error log and limitations. Only sources, findings
and screenshots are committed: `node_modules/`, `.venv/` (Zig wasm-ld), caches, `DerivedData/`, build
outputs and the local Blood toolchain are gitignored. The derived `generated/RoutivioCore` package is
committed for inspection; `scripts/derive_ios.sh` regenerates it. `blood-swift/dev-workspace` (std +
pkg/abi copies used by `scripts/test_core.sh`) and the built `blood_swift` tool are local; see
`blood-swift/FINDINGS.md` §1 for the rebuild recipe.

Environment notes for this machine: Blood 0.0.23 is in `../.blood-toolchain/bin/blood` (gitignored);
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`; export
`BLOOD_IOS_SIMULATOR_SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)` for `blood build --target
ios-sim-arm64`; use a workspace `XDG_CACHE_HOME` because `~/.cache` is not writable in this sandbox.
