#!/bin/bash
#
# Builds Lister.app using nothing but `swiftc` from the Command Line Tools.
# No Xcode, no xcodebuild, no Interface Builder, no SwiftPM required.
#
#   ./build.sh          build build/Lister.app
#   ./build.sh --fast   unoptimised build that reuses an unchanged ListerCore
#   ./build.sh run      build then launch
#   ./build.sh clean    remove build/
#
set -euo pipefail

FAST=0
if [[ "${1:-}" == "--fast" ]]; then
    FAST=1
    shift
fi
ACTION="${1:-build}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/Lister.app"
MOD="$BUILD/module"
BIN="$APP/Contents/MacOS/Lister"

# Deployment target: keep it a couple of majors below the installed SDK so the
# app runs on a normal modern Mac. Set LISTER_ARCH=x86_64 for an Intel build.
TARGET="${LISTER_ARCH:-arm64}-apple-macos14.0"
SDK="$(xcrun --show-sdk-path)"

if [[ "$ACTION" == "clean" ]]; then
    rm -rf "$BUILD"
    echo "cleaned"
    exit 0
fi

if ! command -v swiftc >/dev/null 2>&1; then
    echo "error: swiftc not found. Install the Command Line Tools: xcode-select --install" >&2
    exit 1
fi

# Whole-module -O is what makes a full build slow. `--fast` drops the
# optimiser, which is plenty for running the app and the checks.
FLAGS=(-O -wmo)
if [[ $FAST == 1 ]]; then
    FLAGS=(-Onone)
fi

if [[ $FAST == 1 ]]; then
    rm -rf "$APP"
    mkdir -p "$MOD" "$APP/Contents/MacOS" "$APP/Contents/Resources"
else
    rm -rf "$BUILD"
    mkdir -p "$MOD" "$APP/Contents/MacOS" "$APP/Contents/Resources"
fi

# ---------------------------------------------------------------- ListerCore
# Compiled as a real module so the UI layer imports it the same way SwiftPM would.
CORE_SOURCES=("$ROOT"/Sources/ListerCore/*.swift)

core_hash() {
    {
        find "$ROOT/Sources/ListerCore" -name '*.swift' -exec shasum -a 256 {} + | LC_ALL=C sort
        swiftc --version 2>&1
        echo "$SDK"
        echo "$TARGET"
    } | shasum -a 256 | awk '{print $1}'
}

CORE_HASH="$(core_hash)"
if [[ $FAST == 1 && -f "$MOD/.core-hash" && -f "$MOD/ListerCore.swiftmodule" \
      && "$(cat "$MOD/.core-hash")" == "$CORE_HASH" ]]; then
    echo "ListerCore unchanged"
else
    swiftc \
        -target "$TARGET" -sdk "$SDK" \
        "${FLAGS[@]}" \
        -module-name ListerCore \
        -emit-module -emit-module-path "$MOD/ListerCore.swiftmodule" \
        -emit-library -static -o "$MOD/libListerCore.a" \
        "${CORE_SOURCES[@]}"
    printf '%s' "$CORE_HASH" > "$MOD/.core-hash"
fi

# -------------------------------------------------------------------- Lister
APP_SOURCES=("$ROOT"/Sources/Lister/*.swift)

swiftc \
    -target "$TARGET" -sdk "$SDK" \
    "${FLAGS[@]}" \
    -module-name Lister \
    -I "$MOD" -L "$MOD" -lListerCore \
    -framework AppKit -framework Quartz -framework QuickLookUI -framework JavaScriptCore \
    -o "$BIN" \
    "${APP_SOURCES[@]}"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# macOS records privacy permissions against the code-signing requirement.
# Ad-hoc signatures are based on the changing binary hash, so every rebuild
# looks like a new app and prompts again. A stable identity keeps the same
# requirement across builds. Set LISTER_SIGN_IDENTITY to use another identity.
SIGN_IDENTITY="${LISTER_SIGN_IDENTITY:-Lister Development}"
BUNDLE_ID="dev.abdus.app.lister"
if security find-identity -v -p codesigning 2>/dev/null | grep -F "\"$SIGN_IDENTITY\"" >/dev/null; then
    codesign --force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" \
        --timestamp=none "$APP" >/dev/null
    echo "signed with $SIGN_IDENTITY"
else
    # A self-signed certificate that is not marked trusted is absent from
    # `find-identity -v`, but codesign can still use it by certificate hash.
    CERT_HASH="$(security find-certificate -c "$SIGN_IDENTITY" -a -Z 2>/dev/null \
        | awk '/SHA-1 hash:/{print $3; exit}')"
    if [[ -n "$CERT_HASH" ]]; then
        codesign --force --sign "$CERT_HASH" --identifier "$BUNDLE_ID" \
            --timestamp=none "$APP" >/dev/null
        echo "signed with $SIGN_IDENTITY (certificate $CERT_HASH)"
    elif [[ -n "${LISTER_SIGN_IDENTITY:-}" ]]; then
        echo "error: code-signing identity '$SIGN_IDENTITY' was not found" >&2
        echo "       see docs/signing.md, or unset LISTER_SIGN_IDENTITY for ad-hoc signing" >&2
        exit 1
    else
        # Fall back so a clean checkout still runs. This mode will re-prompt for
        # privacy access after each rebuild.
        if codesign --force --sign - --identifier "$BUNDLE_ID" --timestamp=none "$APP" >/dev/null 2>&1; then
            echo "warning: no 'Lister Development' identity; using an ad-hoc signature"
            echo "         privacy permissions will reset after each rebuild (docs/signing.md)"
        else
            echo "note: ad-hoc codesign unavailable; app will still run locally"
        fi
    fi
fi

echo "built $APP"

if [[ "$ACTION" == "run" ]]; then
    open -n "$APP"
fi
