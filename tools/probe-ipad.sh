#!/bin/bash
# Throwaway: builds the iPad app with ONNX Runtime and the model of WORLDLINE-R1.1, and runs the model in a simulator.
set -euo pipefail
cd "$(dirname "$0")/../app"
work=.build/probe
mkdir -p "$work" Frameworks

fetch() { curl -sSfL --retry 3 -o "$2" "$1"; }
fetch https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.23.2/microsoft.ml.onnxruntime.1.23.2.nupkg "$work/ort.zip"
fetch https://github.com/stakira/vocal-remover/releases/download/hnsep_240512-oudep/hnsep_240512.oudep "$work/model.zip"
echo "8f8c1046d0cacd40363e6f71d48bc1663e06a01d4625af0569055648d771ff92  $work/model.zip" | shasum -a 256 -c
unzip -qo "$work/ort.zip" runtimes/ios/native/onnxruntime.xcframework.zip -d "$work"
unzip -qo "$work/runtimes/ios/native/onnxruntime.xcframework.zip" -d Frameworks
unzip -qo "$work/model.zip" model.onnx -d "$work"

# Sets `binary` and `built`. Arguments: kind of probe or "", platform, slice of the framework, scratch folder.
build() {
    local triple=arm64-apple-ios16.0 slice="$PWD/Frameworks/onnxruntime.xcframework/$3" extra=()
    if [ "$2" = iphonesimulator ]; then triple+=-simulator; fi
    if [ "$1" = flags ]; then extra=(-Xcc "-F$slice" -Xswiftc "-F$slice" -Xlinker "-F$slice" -Xlinker -framework -Xlinker onnxruntime); fi
    local options=(-c release --product AutauApp --triple "$triple" --sdk "$(xcrun --sdk "$2" --show-sdk-path)" --scratch-path "$4" --manifest-cache none)
    if [ -n "$1" ]; then export AUTAU_PROBE="$1"; else unset AUTAU_PROBE; fi
    swift build "${options[@]}" ${extra[@]+"${extra[@]}"} > "$work/build.log" 2>&1 || { grep -E "error|referenced from" "$work/build.log" | head -n 60; tail -n 5 "$work/build.log"; exit 1; }
    binary="$(swift build "${options[@]}" ${extra[@]+"${extra[@]}"} --show-bin-path)/AutauApp"
    strip -x -o "$work/stripped" "$binary"
    echo "PROBE built: '$1' for $2: $(stat -f %z "$binary") bytes, $(stat -f %z "$work/stripped") stripped"
}

case "$1" in
simulator)
    build "" iphonesimulator ios-arm64_x86_64-simulator .build/sim
    build flags iphonesimulator ios-arm64_x86_64-simulator .build/sim
    app="$work/autau.app"
    rm -rf "$app" && mkdir -p "$app"
    cp packaging/Info.plist "$app/" && cp "$binary" "$app/" && cp "$work/model.onnx" "$app/"
    codesign --force --sign - "$app"
    du -sh "$app"
    device="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
print(next(d["udid"] for r, l in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in l if "iPad" in d["name"]))')"
    xcrun simctl bootstatus "$device" -b | tail -n 2
    xcrun simctl install "$device" "$app"
    sysctl -n machdep.cpu.brand_string hw.ncpu
    # Shows the window while the model runs.
    (sleep 14; xcrun simctl io "$device" screenshot .build/probe.png) &
    xcrun simctl launch --console-pty "$device" space.astj.autau.editor -song plain -probe | tee "$work/log" & launch=$!
    (sleep 240; kill "$launch" 2>/dev/null) & 
    wait "$launch" || true
    grep -q "PROBE OK" "$work/log"
    ;;
device) build flags iphoneos ios-arm64 .build/device && vtool -show-build "$binary" ;;
target) build target iphonesimulator ios-arm64_x86_64-simulator .build/target ;;
esac
