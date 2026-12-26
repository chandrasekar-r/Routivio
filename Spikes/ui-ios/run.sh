#!/bin/bash
# Install + launch the UiIosSpike.app on the booted iPhone 17 simulator.
# Usage: ./run.sh [--blood-fresh] [--blood-autotap|--blood-fieldtest]
set -euo pipefail
ROOT=/Users/rc/Downloads/BerlinLive
SPIKE=$ROOT/Spikes/ui-ios
UDID=${UDID:-A427D9AD-988E-4493-AC9C-B1D4C31F1A55}
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun simctl boot $UDID 2>/dev/null || true
xcrun simctl bootstatus $UDID -b >/dev/null 2>&1 || true
xcrun simctl terminate $UDID dev.routivio.ui-ios-spike 2>/dev/null || true
xcrun simctl install $UDID $SPIKE/host/UiIosSpike.app
xcrun simctl launch $UDID dev.routivio.ui-ios-spike "$@"

