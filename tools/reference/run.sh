#!/bin/bash
# Renders the test songs with OpenUtau, for `AUTAU_REFERENCE=<output folder> swift test`.
# usage: run.sh <OpenUtau checkout> <output folder>
set -euo pipefail
openutau=$(cd "$1" && pwd)
mkdir -p "$2"
output=$(cd "$2" && pwd)
cd "$(dirname "$0")"

swift run --package-path ../.. -c release autau-cli make-test-data "$output"
dotnet build -v quiet -p:OpenUtauDir="$openutau" -p:NoWarn=all -clp:ErrorsOnly
pids=()
for ust in "$output"/*.ust; do
    song=$(basename "$ust" .ust)
    # Each run gets its own settings and cache, so nothing of an installed OpenUtau is read or changed.
    (
        home=$(mktemp -d)
        trap 'rm -rf "$home"' EXIT
        HOME=$home XDG_DATA_HOME=$home XDG_CACHE_HOME=$home DOTNET_ROOT=${DOTNET_ROOT:-} \
            dotnet bin/Debug/net10.0/OpenUtau.Test.dll "$output/voicebank" "$ust" "$output/ref/$song" | sed "s/^/$song: /"
    ) &
    pids+=($!)
    if (( ${#pids[@]} % 4 == 0 )); then
        for pid in "${pids[@]: -4}"; do wait "$pid"; done
    fi
done
for pid in "${pids[@]}"; do wait "$pid"; done
