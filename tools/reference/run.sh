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

# Each run gets its own settings and cache, so nothing of an installed OpenUtau is read or changed.
export output DOTNET_ROOT=${DOTNET_ROOT:-}
render() {
    home=$(mktemp -d)
    trap 'rm -rf "$home"' EXIT
    HOME=$home XDG_DATA_HOME=$home XDG_CACHE_HOME=$home \
        dotnet bin/Debug/net10.0/OpenUtau.Test.dll "$output/$2" "$output/$1.ust" "$output/ref/$1" "$3" | sed "s/^/$1: /"
}
export -f render
xargs -P 4 -L 1 bash -c 'set -euo pipefail; render "$@"' _ < "$output/songs.txt"
