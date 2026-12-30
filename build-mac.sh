#!/bin/bash
# build-mac.sh PODS RN: two programs that run on the Mac itself (Mac Catalyst), without a simulator:
#   out-mac/race   against the ready-made React.framework
#   out-mac/tsan   with RCTTiming.mm of RN (node_modules/react-native) compiled from source under ThreadSanitizer
set -eu
cd "$(dirname "$0")"
PODS=${1:?ios/Pods of an app on React Native 0.88.2}
RN=${2:?node_modules/react-native}
mkdir -p out-mac/Frameworks
for name in React ReactNativeDependencies hermesvm; do
  from=$(find "$PODS" -type d -path "*maccatalyst/$name.framework" | head -1)
  [ -n "$from" ] || { echo "no $name.framework for Mac Catalyst under $PODS"; exit 2; }
  [ -e "out-mac/Frameworks/$name.framework" ] || cp -cR "$from" out-mac/Frameworks/
done
SDK=$(xcrun --sdk macosx --show-sdk-path)
COMMON=(-target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks"
  -L"$SDK/System/iOSSupport/usr/lib" -fobjc-arc -g -O1 -Wno-undeclared-selector -Wno-everything
  -Fout-mac/Frameworks -Wl,-rpath,@executable_path/Frameworks
  -framework React -framework UIKit -framework QuartzCore -framework Foundation)
xcrun clang "${COMMON[@]}" race.m -o out-mac/race
codesign -s - -f out-mac/race
cp "$RN/React/CoreModules/RCTTiming.mm" out-mac/RCTTiming.mm
NAMES=(-DRCTTiming=SampleTiming -D_RCTTimer=SampleTimer -D_RCTTimingProxy=SampleTimingProxy -DRCTTimingCls=SampleTimingCls -DFROM_SOURCE=1)
HEADERS=(-I"$RN/React/CoreModules" -I"$PODS/React-Core-prebuilt/Headers" -I"$PODS/Headers/Public/React-Core-prebuilt" -I"$PODS/Headers/Public/ReactNativeDependencies")
xcrun clang++ -std=c++20 -fsanitize=thread "${COMMON[@]}" "${NAMES[@]}" "${HEADERS[@]}" -c out-mac/RCTTiming.mm -o out-mac/RCTTiming.o
xcrun clang -fsanitize=thread "${COMMON[@]}" "${NAMES[@]}" "${HEADERS[@]}" -c race.m -o out-mac/race-tsan.o
xcrun clang++ -fsanitize=thread "${COMMON[@]}" out-mac/race-tsan.o out-mac/RCTTiming.o -o out-mac/tsan
codesign -s - -f out-mac/tsan
echo built
