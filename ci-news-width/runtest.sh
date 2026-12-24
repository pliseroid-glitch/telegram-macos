#!/usr/bin/env bash
set -euo pipefail
base=$(cd -- "$(dirname -- "$0")" && pwd)
source=${1:?pass path to original or patched NewsPayloadPrefetcher.swift}
out=$(mktemp -d)
trap 'rm -f -- "$out/probe"; rmdir -- "$out"' EXIT
swiftc -swift-version 5 "$source" "$base/main.swift" -o "$out/probe"
"$out/probe"
