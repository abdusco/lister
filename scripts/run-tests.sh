#!/bin/bash
#
# Runs the ListerCore tests. Like build.sh this uses only `swiftc`, so there is
# no SwiftPM or XCTest involved: the core sources and the test harness are
# compiled into one executable and run. Unchanged inputs reuse that executable;
# --rebuild forces recompilation.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/build/tests"
TARGET="arm64-apple-macos14.0"
SDK="$(xcrun --show-sdk-path)"
REBUILD=0
ONLY=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --rebuild) REBUILD=1; shift ;;
        --only)
            [[ $# -ge 2 ]] || { echo "--only needs a section name" >&2; exit 2; }
            ONLY+=(--only "$2"); shift 2 ;;
        *)
            echo "usage: $0 [--rebuild] [--only <section text>]..." >&2
            echo "  --only runs just the sections whose name contains the text" >&2
            echo "  (see the // MARK: lines in Tests/ListerCoreTests/main.swift)" >&2
            exit 2 ;;
    esac
done

mkdir -p "$BUILD"

HASH="$(
    {
        find "$ROOT/Sources/ListerCore" "$ROOT/Tests/ListerCoreTests" -name '*.swift' -exec shasum -a 256 {} + | LC_ALL=C sort
        swiftc --version 2>&1
        xcrun --show-sdk-version
        printf '%s\n' "$SDK" "$TARGET" 'swift-version=5' 'module=ListerCoreTests'
    } | shasum -a 256 | cut -d ' ' -f 1
)"
if [[ $REBUILD == 1 || ! -x "$BUILD/ListerCoreTests" || ! -f "$BUILD/.hash" || "$(cat "$BUILD/.hash")" != "$HASH" ]]; then
    rm -f "$BUILD/.hash"
    swiftc \
        -target "$TARGET" -sdk "$SDK" \
        -swift-version 5 \
        -module-name ListerCoreTests \
        -o "$BUILD/ListerCoreTests" \
        "$ROOT"/Sources/ListerCore/*.swift \
        "$ROOT"/Tests/ListerCoreTests/*.swift
    printf '%s' "$HASH" > "$BUILD/.hash"
else
    echo "ListerCore tests unchanged; reusing executable"
fi

"$BUILD/ListerCoreTests" ${ONLY[@]+"${ONLY[@]}"}
