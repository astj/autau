#!/bin/bash
# Fetches what WORLDLINE-R1.1 needs: the network that separates voice and noise, and ONNX Runtime for this computer and,
# on a Mac, for the iPad app. 180 MB to download.
#   tools/fetch-hnsep.sh [folder]        by default app/Frameworks, where tools/run-ipad-app.sh looks for it
set -euo pipefail
folder="${1:-$(dirname "$0")/../app/Frameworks}"
mkdir -p "$folder"
cd "$folder"

# Later official builds of ONNX Runtime send usage data to Microsoft.
version=1.23.2
fetch() { # url, sha256, file
    curl -sSfL --retry 3 -o "$3" "$1"
    echo "$2  $3" | { sha256sum -c --quiet - 2>/dev/null || shasum -a 256 -c -; }
}
fetch "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$version/microsoft.ml.onnxruntime.$version.nupkg" \
    25fe172f7fcdf34f2b5b02c8b997f6b88abc282956849d4af4335af23d0c4e4a onnxruntime.zip
fetch https://github.com/stakira/vocal-remover/releases/download/hnsep_240512-oudep/hnsep_240512.oudep \
    8f8c1046d0cacd40363e6f71d48bc1663e06a01d4625af0569055648d771ff92 hnsep.zip

case "$(uname -s) $(uname -m)" in
"Darwin arm64") library=osx-arm64/native/libonnxruntime.dylib ;;
"Darwin x86_64") library=osx-x64/native/libonnxruntime.dylib ;;
"Linux x86_64") library=linux-x64/native/libonnxruntime.so ;;
"Linux aarch64") library=linux-arm64/native/libonnxruntime.so ;;
*) echo "No ONNX Runtime for this computer" >&2; exit 1 ;;
esac
unzip -qjo onnxruntime.zip "runtimes/$library"
if [ "$(uname -s)" = Darwin ]; then
    unzip -qjo onnxruntime.zip runtimes/ios/native/onnxruntime.xcframework.zip
    rm -rf onnxruntime.xcframework
    unzip -qo onnxruntime.xcframework.zip
    rm onnxruntime.xcframework.zip
fi
unzip -qp onnxruntime.zip LICENSE > LICENSE-onnxruntime
unzip -qp onnxruntime.zip ThirdPartyNotices.txt > ThirdPartyNotices-onnxruntime.txt
unzip -qp hnsep.zip LICENSE > LICENSE-hnsep
unzip -qjo hnsep.zip model.onnx hnsep.yaml
rm onnxruntime.zip hnsep.zip
echo "Ready: $PWD"
