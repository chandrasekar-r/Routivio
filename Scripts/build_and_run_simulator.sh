#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/Routivio.xcodeproj"
SCHEME="Routivio"
DERIVED_DATA="$ROOT/DerivedData"
BUILD_DIR="$ROOT/Build"
LOG_FILE="$BUILD_DIR/xcodebuild.log"

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "Xcode command-line tools were not found."
  echo "Install Xcode from the App Store, open it once, then run: sudo xcode-select --switch /Applications/Xcode.app"
  exit 1
fi

if [ ! -d "$PROJECT" ]; then
  echo "Could not find $PROJECT"
  exit 1
fi

mkdir -p "$BUILD_DIR"

SIMCTL_JSON="$BUILD_DIR/simulators.json"
xcrun simctl list devices available -j > "$SIMCTL_JSON"

DEVICE_SELECTION="$(python3 - "$SIMCTL_JSON" <<'PY'
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as handle:
    payload = json.load(handle)
devices = []
for runtime, runtime_devices in payload.get('devices', {}).items():
    version = runtime.partition('SimRuntime.iOS-')[2].split('-')[0]
    if not version.isdigit() or int(version) < 17:
        continue
    for device in runtime_devices:
        name = device.get('name', '')
        if device.get('isAvailable') and name.startswith('iPhone'):
            devices.append((name, device.get('udid', ''), runtime))
preferred = [
    'iPhone 17 Pro Max', 'iPhone 17 Pro', 'iPhone 17',
    'iPhone 16 Pro Max', 'iPhone 16 Pro', 'iPhone 16',
]
for wanted in preferred:
    for name, udid, runtime in devices:
        if name == wanted and udid:
            print(f'{udid}\t{name}\t{runtime}')
            raise SystemExit(0)
if devices:
    name, udid, runtime = devices[0]
    print(f'{udid}\t{name}\t{runtime}')
PY
)"

if [ -z "$DEVICE_SELECTION" ]; then
  echo "No available iPhone simulator running iOS 17 or newer was found."
  echo "Open Xcode → Settings → Platforms (or Components) and install an iOS Simulator runtime."
  exit 1
fi

DEVICE_UDID="$(printf '%s' "$DEVICE_SELECTION" | cut -f1)"
DEVICE_NAME="$(printf '%s' "$DEVICE_SELECTION" | cut -f2)"
DEVICE_RUNTIME="$(printf '%s' "$DEVICE_SELECTION" | cut -f3)"

echo "Using iPhone simulator: $DEVICE_NAME ($DEVICE_UDID)"
echo "Runtime: $DEVICE_RUNTIME"
xcrun simctl boot "$DEVICE_UDID" >/dev/null 2>&1 || true
open -a Simulator

echo "Building Routivio…"
if ! xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination "platform=iOS Simulator,id=$DEVICE_UDID" \
  -derivedDataPath "$DERIVED_DATA" \
  ARCHS=arm64 CODE_SIGNING_ALLOWED=NO \
  clean build 2>&1 | tee "$LOG_FILE"; then
  echo ""
  echo "Build failed. Last log entries:"
  tail -n 80 "$LOG_FILE" || true
  exit 1
fi

APP_PATH="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/Routivio.app"
if [ ! -d "$APP_PATH" ]; then
  echo "Build completed, but the app bundle was not found at: $APP_PATH"
  exit 1
fi

echo "Installing Routivio…"
xcrun simctl install "$DEVICE_UDID" "$APP_PATH"

echo "Launching Routivio…"
BUNDLE_ID=$(plutil -extract CFBundleIdentifier raw "$APP_PATH/Info.plist")
xcrun simctl launch "$DEVICE_UDID" "$BUNDLE_ID"

echo ""
echo "Routivio is running in $DEVICE_NAME."
echo "For GPS, use Simulator → Features → Location, or allow location when prompted."
echo "Full build log: $LOG_FILE"
