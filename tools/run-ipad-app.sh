#!/bin/bash
# Builds the iPad app with its Audio Unit for the simulator, without an Xcode project.
#   tools/run-ipad-app.sh                        builds to app/.build/autau.app
#   tools/run-ipad-app.sh <UDID> [arguments…]    also installs and starts it there, e.g. with -song plain
#   tools/run-ipad-app.sh --host <UDID>          installs the app, and starts a small host with the Audio Unit in it
set -euo pipefail
cd "$(dirname "$0")/../app"

host=
if [ "${1:-}" = --host ]; then
    host=yes
    shift
fi

options=(-c release --triple arm64-apple-ios16.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)")
binaries="$(swift build "${options[@]}" --show-bin-path)"

# <bundle> <product> <Info.plist>
bundle() {
    swift build "${options[@]}" --product "$2"
    rm -rf "$1"
    mkdir -p "$1"
    cp "packaging/$3" "$1/Info.plist"
    cp "$binaries/$2" "$1/"
}

app=.build/autau.app
unit="$app/PlugIns/AutauUnitExtension.appex"
bundle "$app" AutauApp Info.plist
bundle "$unit" AutauUnitExtension Unit-Info.plist
codesign --force --sign - "$unit"
codesign --force --sign - "$app"
echo "Built app/$app"
if [ -n "$host" ]; then
    bundle .build/host.app AutauHost Host-Info.plist
    codesign --force --sign - .build/host.app
fi

if [ $# -gt 0 ]; then
    device="$1"
    shift
    xcrun simctl install "$device" "$app"
    if [ -n "$host" ]; then
        xcrun simctl install "$device" .build/host.app
        xcrun simctl launch --terminate-running-process "$device" space.astj.autau.host "$@"
    else
        xcrun simctl launch --terminate-running-process "$device" space.astj.autau.editor "$@"
    fi
fi
