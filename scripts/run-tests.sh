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
OBJ="$BUILD/obj"
TARGET="${LISTER_ARCH:-arm64}-apple-macos14.0"
SDK="$(xcrun --show-sdk-path)"
SWIFTC_VERSION="$(swiftc --version 2>&1)"
SDK_VERSION="$(xcrun --show-sdk-version)"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
REBUILD=0
ARGS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --rebuild) REBUILD=1; shift ;;
        --fast) ARGS+=(--fast); shift ;;
        --only)
            [[ $# -ge 2 ]] || { echo "--only needs a section name" >&2; exit 2; }
            ARGS+=(--only "$2"); shift 2 ;;
        *)
            echo "usage: $0 [--rebuild] [--fast] [--only <section text>]..." >&2
            exit 2 ;;
    esac
done

mkdir -p "$BUILD" "$OBJ/core" "$OBJ/tests"

ENV_HASH="$(printf '%s\n' "$SWIFTC_VERSION" "$SDK_VERSION" "$SDK" "$TARGET" 'swift-version=5' 'module=ListerCoreTests' | shasum -a 256 | cut -d ' ' -f 1)"
HASH="$(
    {
        find "$ROOT/Sources/ListerCore" "$ROOT/Tests/ListerCoreTests" -name '*.swift' -exec shasum -a 256 {} + | LC_ALL=C sort
        printf '%s\n' "$ENV_HASH"
    } | shasum -a 256 | cut -d ' ' -f 1
)"

if [[ $REBUILD == 1 || ! -x "$BUILD/ListerCoreTests" || ! -f "$BUILD/.hash" || "$(cat "$BUILD/.hash")" != "$HASH" ]]; then
    rm -f "$BUILD/.hash"
    if [[ $REBUILD == 1 || ! -f "$OBJ/.env-hash" || "$(cat "$OBJ/.env-hash")" != "$ENV_HASH" ]]; then
        rm -rf "$OBJ/core" "$OBJ/tests" "$OBJ/master.swiftdeps"
        mkdir -p "$OBJ/core" "$OBJ/tests"
        printf '%s' "$ENV_HASH" > "$OBJ/.env-hash"
    fi

    CORE_SOURCES=("$ROOT"/Sources/ListerCore/*.swift)
    TEST_SOURCES=("$ROOT"/Tests/ListerCoreTests/*.swift)
    MAP="$OBJ/output-file-map.json"
    {
        printf '{\n  "": { "swift-dependencies": "%s/master.swiftdeps" }' "$OBJ"
        for src in "${CORE_SOURCES[@]}"; do
            base="$(basename "$src")"
            printf ',\n  "%s": { "object": "%s/core/%s.o", "dependencies": "%s/core/%s.d", "swift-dependencies": "%s/core/%s.swiftdeps" }' \
                "$src" "$OBJ" "$base" "$OBJ" "$base" "$OBJ" "$base"
        done
        for src in "${TEST_SOURCES[@]}"; do
            base="$(basename "$src")"
            printf ',\n  "%s": { "object": "%s/tests/%s.o", "dependencies": "%s/tests/%s.d", "swift-dependencies": "%s/tests/%s.swiftdeps" }' \
                "$src" "$OBJ" "$base" "$OBJ" "$base" "$OBJ" "$base"
        done
        printf '\n}\n'
    } > "$MAP"

    swiftc \
        -j "$JOBS" \
        -target "$TARGET" -sdk "$SDK" \
        -swift-version 5 \
        -incremental -output-file-map "$MAP" \
        -module-name ListerCoreTests \
        -o "$BUILD/ListerCoreTests" \
        "${CORE_SOURCES[@]}" \
        "${TEST_SOURCES[@]}"
    printf '%s' "$HASH" > "$BUILD/.hash"
else
    echo "ListerCore tests unchanged; reusing executable"
fi

"$BUILD/ListerCoreTests" ${ARGS[@]+"${ARGS[@]}"}
