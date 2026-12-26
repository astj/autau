#!/bin/bash
# Fetches what Hifisampler needs: its vocoder, and what tools/fetch-hnsep.sh does unless that is there. 280 MB to download
# in all, 100 MB of them for the vocoder.
#   tools/fetch-hifisampler.sh [folder]  by default app/Frameworks, where the tools that build the app and the plugin
#                                        look for it
# The vocoder is by the OpenVPI Team, under CC BY-NC-SA 4.0: not for commercial use, and neither is what contains it. Pass on
# NOTICE-vocoder.txt with it.
set -euo pipefail
folder="${1:-$(dirname "$0")/../app/Frameworks}"
mkdir -p "$folder"
[ -f "$folder/model.onnx" ] || "$(dirname "$0")/fetch-hnsep.sh" "$folder"
cd "$folder"

curl -sSfL --retry 3 -o vocoder.zip \
    https://github.com/openvpi/vocoders/releases/download/pc-nsf-hifigan-44.1k-hop512-128bin-2025.02/pc_nsf_hifigan_44.1k_hop512_128bin_2025.02.oudep
echo "ba7d43142d41f6900c8264b5662ca7125a50feb8760bb8b9615c61a8f5e6902e  vocoder.zip" |
    { sha256sum -c --quiet - 2>/dev/null || shasum -a 256 -c -; }
unzip -qp vocoder.zip pc_nsf_hifigan_44.1k_hop512_128bin_2025.02.onnx > vocoder.onnx
unzip -qp vocoder.zip NOTICE.txt > NOTICE-vocoder.txt
unzip -qjo vocoder.zip vocoder.yaml
rm vocoder.zip
echo "The vocoder is licensed under CC BY-NC-SA 4.0 (not for commercial use): https://creativecommons.org/licenses/by-nc-sa/4.0/"
