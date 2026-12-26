#!/bin/bash
# Builds the iPad app with its Audio Unit for the simulator, without an Xcode project.
#   tools/run-ipad-app.sh                        builds to app/.build/autau.app
#   tools/run-ipad-app.sh <UDID> [arguments…]    also installs and starts it there, e.g. with -song plain
#   tools/run-ipad-app.sh --host <UDID>          installs the app, and starts a small host with the Audio Unit in it
# WORLDLINE-R1.1 is in it when tools/fetch-hnsep.sh was run before, and Hifisampler with tools/fetch-hifisampler.sh. What
# has Hifisampler is not for commercial use, because of its vocoder; AUTAU_HIFI=no leaves it out.
set -euo pipefail
cd "$(dirname "$0")/../app"

host=
if [ "${1:-}" = --host ]; then
    host=yes
    shift
fi

unset AUTAU_ONNX
if [ -d Frameworks/onnxruntime.xcframework ] && [ -f Frameworks/model.onnx ]; then export AUTAU_ONNX=1; fi
if [ "${AUTAU_HIFI:-}" != no ] && [ -n "${AUTAU_ONNX:-}" ] && [ -f Frameworks/vocoder.onnx ]; then export AUTAU_HIFI=1; else unset AUTAU_HIFI; fi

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
cp ../LICENSE ../THIRD_PARTY_NOTICES.md "$app/"
for kit in worldline-kit ou-classic-kit; do
    cp ".build/checkouts/$kit/THIRD_PARTY_NOTICES.md" "$app/THIRD_PARTY_NOTICES-$kit.md"
done
if [ -n "${AUTAU_ONNX:-}" ]; then
    cp Frameworks/model.onnx Frameworks/LICENSE-* Frameworks/ThirdPartyNotices-onnxruntime.txt "$app/"
fi
if [ -n "${AUTAU_HIFI:-}" ]; then
    cp Frameworks/vocoder.onnx Frameworks/NOTICE-vocoder.txt "$app/"
    cp .build/checkouts/ou-classic-kit/Sources/COuHifisampler/LICENSE "$app/LICENSE-hifisampler"
    echo "With Hifisampler: not for commercial use (CC BY-NC-SA 4.0)"
fi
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
