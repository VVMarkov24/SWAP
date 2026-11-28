#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sdk=macosx
arch="$(uname -m)"
target="$arch-apple-macosx26.0"
simulator=
live=()

usage() {
    echo "Usage: $0 [--live] [--simulator <booted device UDID>]"
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --live) live=(--live); shift ;;
        --simulator)
            if [ "$#" -lt 2 ] || [[ "$2" == -* ]]; then usage >&2; exit 2; fi
            simulator="$2"
            sdk=iphonesimulator
            target="$arch-apple-ios26.0-simulator"
            shift 2
            ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

mkdir -p "$root/.build"
build_dir="$(mktemp -d "$root/.build/ai-evals.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT

compiler=(xcrun --sdk "$sdk" swiftc -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" -target "$target" -swift-version 6)

"${compiler[@]}" -emit-library -static -emit-module -module-name SwapCore \
    -emit-module-path "$build_dir/SwapCore.swiftmodule" -o "$build_dir/libSwapCore.a" \
    "$root"/ios/Packages/SwapCore/Sources/SwapCore/*.swift

"${compiler[@]}" -D DEBUG -parse-as-library -I "$build_dir" -L "$build_dir" -lSwapCore \
    "$root"/ios/Swap/Intelligence/*.swift "$root/scripts/IntelligenceEvalRunner.swift" \
    -o "$build_dir/swap-ai-evals"

if [ -n "$simulator" ]; then
    xcrun simctl spawn "$simulator" "$build_dir/swap-ai-evals" ${live+"${live[@]}"}
else
    "$build_dir/swap-ai-evals" ${live+"${live[@]}"}
fi
