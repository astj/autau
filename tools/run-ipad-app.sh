#!/bin/bash
# Builds the iPad app with its Audio Unit for the simulator, without an Xcode project.
#   tools/run-ipad-app.sh                        builds to app/.build/autau.app
#   tools/run-ipad-app.sh <UDID> [arguments…]    also installs and starts it there, e.g. with -song plain
#   tools/run-ipad-app.sh --host <UDID>          installs the app, and starts a small host with the Audio Unit in it
#   tools/run-ipad-app.sh --device <UDID> [arguments…]
#                                                the app on a real iPad, signed with a provisioning profile that is on this
#                                                Mac. Without the Audio Unit, whose App Group a wildcard profile lacks.
# WORLDLINE-R1.1 is in it when tools/fetch-hnsep.sh was run before, and Hifisampler with tools/fetch-hifisampler.sh. What
# has Hifisampler is not for commercial use, because of its vocoder; AUTAU_HIFI=no leaves it out.
set -euo pipefail
cd "$(dirname "$0")/../app"

host=
real=
case "${1:-}" in
--host) host=yes; shift ;;
--device) real="${2:?the UDID of the iPad}"; shift 2 ;;
esac
id=space.astj.autau.editor

# Gives the first profile that is still good for the app on the iPad.
find_profile() {
    local file plist name
    plist="$(mktemp)"
    for file in ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*.mobileprovision ~/Library/MobileDevice/Provisioning\ Profiles/*.mobileprovision; do
        [ -f "$file" ] && security cms -D -i "$file" > "$plist" 2>/dev/null || continue
        plutil -extract ProvisionedDevices json -o - "$plist" 2>/dev/null | grep -q "\"$real\"" || continue
        [[ "$(plutil -extract ExpirationDate raw -o - "$plist")" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]] || continue
        name="$(plutil -extract Entitlements.application-identifier raw -o - "$plist")"
        case "${name#*.}" in "$id" | "*") echo "$file"; rm "$plist"; return ;; esac
    done
    rm "$plist"
    return 1
}
if [ -n "$real" ]; then
    profile="$(find_profile)" || { echo "No provisioning profile for $id on $real" >&2; exit 1; }
fi

unset AUTAU_ONNX
if [ -d Frameworks/onnxruntime.xcframework ] && [ -f Frameworks/model.onnx ]; then export AUTAU_ONNX=1; fi
if [ "${AUTAU_HIFI:-}" != no ] && [ -n "${AUTAU_ONNX:-}" ] && [ -f Frameworks/vocoder.onnx ]; then export AUTAU_HIFI=1; else unset AUTAU_HIFI; fi

if [ -n "$real" ]; then
    options=(-c release --triple arm64-apple-ios16.0 --sdk "$(xcrun --sdk iphoneos --show-sdk-path)")
else
    options=(-c release --triple arm64-apple-ios16.0-simulator --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)")
fi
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
if [ -n "$real" ]; then app=.build/device/autau.app; fi
unit="$app/PlugIns/AutauUnitExtension.appex"
bundle "$app" AutauApp Info.plist
cp ../LICENSE ../THIRD_PARTY_NOTICES.md "$app/"
cp .build/checkouts/ou-render-kit/THIRD_PARTY_NOTICES.md "$app/THIRD_PARTY_NOTICES-ou-render-kit.md"
cp .build/checkouts/ou-render-kit/LICENSE "$app/LICENSE-ou-render-kit"
if [ -n "${AUTAU_ONNX:-}" ]; then
    cp Frameworks/model.onnx Frameworks/LICENSE-* Frameworks/ThirdPartyNotices-onnxruntime.txt "$app/"
fi
if [ -n "${AUTAU_HIFI:-}" ]; then
    cp Frameworks/vocoder.onnx Frameworks/NOTICE-vocoder.txt "$app/"
    cp .build/checkouts/ou-render-kit/Hifisampler/LICENSE "$app/LICENSE-hifisampler"
    echo "With Hifisampler: not for commercial use (CC BY-NC-SA 4.0)"
fi
if [ -n "$real" ]; then
    cp "$profile" "$app/embedded.mobileprovision"
    plutil -insert CFBundleSupportedPlatforms -json '["iPhoneOS"]' "$app/Info.plist"
    scratch="$(mktemp -d)"
    trap 'rm -rf "$scratch"' EXIT
    security cms -D -i "$profile" > "$scratch/profile.plist"
    team="$(plutil -extract TeamIdentifier.0 raw -o - "$scratch/profile.plist")"
    plutil -create xml1 "$scratch/entitlements.plist"
    plutil -insert application-identifier -string "$team.$id" "$scratch/entitlements.plist"
    plutil -insert 'com\.apple\.developer\.team-identifier' -string "$team" "$scratch/entitlements.plist"
    plutil -insert get-task-allow -bool true "$scratch/entitlements.plist"
    # The certificate is one of those in the profile.
    plutil -extract DeveloperCertificates.0 raw -o - "$scratch/profile.plist" | base64 -D > "$scratch/certificate"
    codesign --force --sign "${CODESIGN_IDENTITY:-$(shasum "$scratch/certificate" | cut -d' ' -f1 | tr a-f A-F)}" \
        --entitlements "$scratch/entitlements.plist" "$app"
    echo "Built app/$app"
    xcrun devicectl device install app --device "$real" "$app"
    xcrun devicectl device process launch --terminate-existing --device "$real" "$id" "$@"
    exit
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
