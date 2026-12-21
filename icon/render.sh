#!/bin/bash
set -eu
cd "$(dirname "$0")"
if ! xcrun --find actool >/dev/null 2>&1; then
    for app in /Applications/Xcode{,-beta}.app; do
        if [[ -d "$app" ]]; then
            export DEVELOPER_DIR="$app/Contents/Developer"
            break
        fi
    done
fi
mkdir -p build
xcrun actool DonoWall.icon --compile build --app-icon DonoWall --platform macosx --target-device mac --minimum-deployment-target 14.0 --output-partial-info-plist build/Info.plist
cp build/DonoWall.icns build/Assets.car .
sips -s format png DonoWall.icns --out DonoWall.png
