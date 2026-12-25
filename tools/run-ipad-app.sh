#!/bin/bash
# Builds the iPad app for the simulator, without an Xcode project.
#   tools/run-ipad-app.sh                        builds to app/.build/autau.app
#   tools/run-ipad-app.sh <UDID> [arguments…]    also installs and starts it there, e.g. with -song plain
set -euo pipefail
cd "$(dirname "$0")/../app"

options=(-c release --product AutauApp --triple arm64-apple-ios16.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)")
swift build "${options[@]}"
app=.build/autau.app
rm -rf "$app"
mkdir -p "$app"
cp Info.plist "$app/"
cp "$(swift build "${options[@]}" --show-bin-path)/AutauApp" "$app/"
codesign --force --sign - "$app"
echo "Built app/$app"

if [ $# -gt 0 ]; then
    device="$1"
    shift
    xcrun simctl install "$device" "$app"
    xcrun simctl launch --terminate-running-process "$device" space.astj.autau.editor "$@"
fi
