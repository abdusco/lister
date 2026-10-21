#!/bin/bash
#
# Runs the ListerCore tests. Like build.sh this uses only `swiftc`, so there is
# no SwiftPM or XCTest involved: the core sources and the test harness are
# compiled into one executable and run.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/build/tests"
TARGET="arm64-apple-macos14.0"
SDK="$(xcrun --show-sdk-path)"

mkdir -p "$BUILD"

swiftc \
    -target "$TARGET" -sdk "$SDK" \
    -swift-version 5 \
    -module-name ListerCoreTests \
    -o "$BUILD/ListerCoreTests" \
    "$ROOT"/Sources/ListerCore/*.swift \
    "$ROOT"/Tests/ListerCoreTests/*.swift

"$BUILD/ListerCoreTests"
