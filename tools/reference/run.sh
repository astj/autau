#!/bin/bash
# Renders the test songs with OpenUtau, for `AUTAU_REFERENCE=<output folder> swift test`.
# usage: run.sh <OpenUtau checkout> <output folder> [<folder of tools/fetch-hnsep.sh>]
# With the last one, also with WORLDLINE-R1.1.
set -euo pipefail
openutau=$(cd "$1" && pwd)
mkdir -p "$2"
output=$(cd "$2" && pwd)
hnsep=${3:+$(cd "$3" && pwd)}
cd "$(dirname "$0")"

swift run --package-path ../.. -c release autau-cli make-test-data "$output"
dotnet build -v quiet -p:OpenUtauDir="$openutau" -p:NoWarn=all -clp:ErrorsOnly

# Each run gets its own settings and cache, so nothing of an installed OpenUtau is read or changed.
export output hnsep DOTNET_ROOT=${DOTNET_ROOT:-} ORT_DISABLE_TELEMETRY=1
render() {
    home=$(mktemp -d)
    trap 'rm -rf "$home"' EXIT
    openutau() {
        HOME=$home XDG_DATA_HOME=$home XDG_CACHE_HOME=$home \
            dotnet bin/Debug/net10.0/OpenUtau.Test.dll "$output/$2" "$output/$1.ust" "$output/$4/$1" "$3" "$5" | sed "s/^/$4 $1: /"
    }
    openutau "$@" ref 10
    if [ -n "$hnsep" ]; then
        for data in "$home/OpenUtau" "$home/Library/OpenUtau"; do
            mkdir -p "$data/Dependencies/hnsep_240512"
            cp "$hnsep/model.onnx" "$hnsep/hnsep.yaml" "$data/Dependencies/hnsep_240512/"
        done
        openutau "$@" ref11 11
    fi
}
export -f render
xargs -P 4 -L 1 bash -c 'set -euo pipefail; render "$@"' _ < "$output/songs.txt"
