#!/bin/bash
# build.sh PODS: builds `race` against the ready-made React.framework of an app's ios/Pods; writes ./out/race. No app code goes in.
set -eu
cd "$(dirname "$0")"
PODS=${1:?the folder ios/Pods of an app on React Native 0.88.2}
slice() { find "$PODS" -type d -path "*ios-arm64_x86_64-simulator/$1.framework" | head -1; }
mkdir -p out/Frameworks
for name in React ReactNativeDependencies hermesvm; do
  from=$(slice "$name"); [ -n "$from" ] || { echo "no $name.framework for the simulator under $PODS"; exit 2; }
  cp -cR "$from" out/Frameworks/
done
xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=17.0 -fobjc-arc -g -O1 \
  -Wno-undeclared-selector race.m -Fout/Frameworks -framework React -framework UIKit -framework Foundation \
  -Wl,-rpath,@executable_path/Frameworks -o out/race
codesign -s - -f out/race
echo built
