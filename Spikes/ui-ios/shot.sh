#!/bin/bash
# Screenshot the booted iPhone 17 simulator. Usage: ./shot.sh NAME  -> shots/NAME.png
set -euo pipefail
UDID=${UDID:-A427D9AD-988E-4493-AC9C-B1D4C31F1A55}
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun simctl io $UDID screenshot "/Users/rc/Downloads/BerlinLive/Spikes/ui-ios/shots/$1.png"

