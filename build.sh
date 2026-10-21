#!/bin/bash
#
# Builds Lister.app using nothing but `swiftc` from the Command Line Tools.
# No Xcode, no xcodebuild, no Interface Builder, no SwiftPM required.
#
#   ./build.sh          build build/Lister.app
#   ./build.sh run      build then launch
#   ./build.sh clean    remove build/
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/Lister.app"
MOD="$BUILD/module"
BIN="$APP/Contents/MacOS/Lister"

# Deployment target: keep it a couple of majors below the installed SDK so the
# app runs on a normal modern Mac.
TARGET="arm64-apple-macos14.0"
SDK="$(xcrun --show-sdk-path)"

if [[ "${1:-build}" == "clean" ]]; then
    rm -rf "$BUILD"
    echo "cleaned"
    exit 0
fi

if ! command -v swiftc >/dev/null 2>&1; then
    echo "error: swiftc not found. Install the Command Line Tools: xcode-select --install" >&2
    exit 1
fi

rm -rf "$BUILD"
mkdir -p "$MOD" "$APP/Contents/MacOS" "$APP/Contents/Resources"

# ---------------------------------------------------------------- ListerCore
# Compiled as a real module so the UI layer imports it the same way SwiftPM would.
CORE_SOURCES=("$ROOT"/Sources/ListerCore/*.swift)

swiftc \
    -target "$TARGET" -sdk "$SDK" \
    -O -wmo \
    -module-name ListerCore \
    -emit-module -emit-module-path "$MOD/ListerCore.swiftmodule" \
    -emit-library -static -o "$MOD/libListerCore.a" \
    "${CORE_SOURCES[@]}"

# -------------------------------------------------------------------- Lister
APP_SOURCES=("$ROOT"/Sources/Lister/*.swift)

swiftc \
    -target "$TARGET" -sdk "$SDK" \
    -O \
    -module-name Lister \
    -I "$MOD" -L "$MOD" -lListerCore \
    -framework AppKit -framework Quartz -framework QuickLookUI \
    -o "$BIN" \
    "${APP_SOURCES[@]}"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# Ad-hoc signature: enough for Keychain-free local running, Quick Look and
# appearing as a normal app. Re-sign on each build because the binary changes.
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || \
    echo "note: ad-hoc codesign unavailable; app will still run locally"

echo "built $APP"

if [[ "${1:-build}" == "run" ]]; then
    open -n "$APP"
fi
