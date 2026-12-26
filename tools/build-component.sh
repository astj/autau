#!/bin/bash
# Builds autau.component on a Mac; the command line tools of Xcode are enough.
#   tools/build-component.sh            builds to .build/autau.component
#   tools/build-component.sh --install  also puts it where Logic finds it, for the current user
# WORLDLINE-R1.1 is in it when tools/fetch-hnsep.sh was run before.
# CODESIGN_IDENTITY names a certificate; without one the signature is only good for this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product AutauPlugin
library="$(swift build -c release --show-bin-path)/libAutauPlugin.dylib"
component=.build/autau.component
rm -rf "$component"
mkdir -p "$component/Contents/MacOS" "$component/Contents/Resources"
cp packaging/Info.plist "$component/Contents/"
printf 'BNDL????' > "$component/Contents/PkgInfo"
cp "$library" "$component/Contents/MacOS/autau"
cp LICENSE THIRD_PARTY_NOTICES.md "$component/Contents/Resources/"
cp .build/checkouts/worldline-kit/THIRD_PARTY_NOTICES.md "$component/Contents/Resources/THIRD_PARTY_NOTICES-worldline-kit.md"
fetched=app/Frameworks
if [ -f "$fetched/libonnxruntime.dylib" ] && [ -f "$fetched/model.onnx" ]; then
    mkdir "$component/Contents/Frameworks"
    cp "$fetched/libonnxruntime.dylib" "$component/Contents/Frameworks/"
    cp "$fetched/model.onnx" "$fetched"/LICENSE-* "$fetched/ThirdPartyNotices-onnxruntime.txt" "$component/Contents/Resources/"
    codesign --force --sign "${CODESIGN_IDENTITY:--}" "$component/Contents/Frameworks/libonnxruntime.dylib"
fi
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$component"
echo "Built $component"

if [ "${1:-}" = --install ]; then
    folder="$HOME/Library/Audio/Plug-Ins/Components"
    mkdir -p "$folder"
    rm -rf "$folder/autau.component"
    cp -R "$component" "$folder/"
    # It keeps a list of what is installed.
    killall -9 AudioComponentRegistrar 2>/dev/null || true
    echo "Installed. To check it: auval -v aumu utau Astj"
fi
