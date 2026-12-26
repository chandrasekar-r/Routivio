#!/bin/bash
# Build the ui-ios spike: Blood staticlib -> UIKit app bundle (no .xcodeproj needed).
set -euo pipefail
ROOT=/Users/rc/Downloads/BerlinLive
SPIKE=$ROOT/Spikes/ui-ios
BLOOD=$ROOT/.blood-toolchain/bin/blood
BLOOD_SRC=/tmp/blood-research/blood
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export XDG_CACHE_HOME=$ROOT/.blood-cache-ui-ios
export BLOOD_IOS_SIMULATOR_SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)

echo '== Blood staticlib (ios-sim-arm64) =='
cd $SPIKE/app
$BLOOD build ui_ios_spike --target ios-sim-arm64 --emit staticlib --emit-header $SPIKE/host/BloodApp.h -o $SPIKE/host/libui_ios_spike.a

echo '== UIKit host app bundle =='
cd $SPIKE/host
rm -rf UiIosSpike.app
mkdir -p UiIosSpike.app
xcrun --sdk iphonesimulator clang -std=c23 -fobjc-arc -Wall -Wextra \
  -target arm64-apple-ios17.4-simulator \
  -I . -I $BLOOD_SRC/pkg/ui -I $BLOOD_SRC/pkg/ui/ios -I $BLOOD_SRC/pkg/ui/mac \
  main.m AppDelegate.m SceneDelegate.m SelfTest.m \
  $BLOOD_SRC/pkg/ui/ios/BloodViewController.m \
  $BLOOD_SRC/pkg/ui/mac/metal_mac.m \
  libui_ios_spike.a \
  -framework UIKit -framework Metal -framework QuartzCore -framework CoreText -framework CoreGraphics \
  -framework ImageIO -framework UniformTypeIdentifiers -framework CoreVideo -framework IOSurface \
  -o UiIosSpike.app/UiIosSpike
cp Info.plist UiIosSpike.app/Info.plist
echo 'built:' $SPIKE/host/UiIosSpike.app
