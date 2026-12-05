#!/bin/bash
#
# Builds Lister.app using nothing but `swiftc` from the Command Line Tools.
# No Xcode, no xcodebuild, no Interface Builder, no SwiftPM required.
#
#   ./build.sh          build build/Lister.app, reusing the previous build
#   ./build.sh --clean  remove build/ first, then build
#   ./build.sh --debug  disable optimisation for faster development builds
#
set -euo pipefail

CLEAN=0
MODE=release
FLAGS=(-O)
while [[ $# -gt 0 ]]; do
    case "$1" in
        --clean) CLEAN=1 ;;
        --debug) MODE=debug; FLAGS=(-Onone) ;;
        *) echo "usage: ./build.sh [--clean] [--debug]" >&2; exit 2 ;;
    esac
    shift
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/Lister.app"
MOD="$BUILD/module-$MODE"
OBJ="$BUILD/obj-$MODE"
BIN="$APP/Contents/MacOS/Lister"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

# Deployment target: keep it a couple of majors below the installed SDK so the
# app runs on a normal modern Mac. Set LISTER_ARCH=x86_64 for an Intel build.
TARGET="${LISTER_ARCH:-arm64}-apple-macos14.0"
SDK="$(xcrun --show-sdk-path)"
SWIFTC_VERSION="$(swiftc --version 2>&1)"
SIGN_IDENTITY="${LISTER_SIGN_IDENTITY:-Lister Development}"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "error: swiftc not found. Install the Command Line Tools: xcode-select --install" >&2
    exit 1
fi

if [[ $CLEAN == 1 ]]; then
    rm -rf "$BUILD"
fi
mkdir -p "$MOD" "$OBJ/core" "$OBJ/app"

# Invalidate incremental object caches when compiler, SDK, target, or flags change.
ENV_HASH="$(printf '%s\n' "$SWIFTC_VERSION" "$SDK" "$TARGET" "${FLAGS[*]}" | shasum -a 256 | awk '{print $1}')"
if [[ ! -f "$OBJ/.env-hash" || "$(cat "$OBJ/.env-hash")" != "$ENV_HASH" ]]; then
    rm -rf "$OBJ/core" "$OBJ/app"
    mkdir -p "$OBJ/core" "$OBJ/app"
    printf '%s' "$ENV_HASH" > "$OBJ/.env-hash"
fi

write_output_file_map() {
    local map_path="$1"
    local dir="$2"
    shift 2
    {
        printf '{\n  "": { "swift-dependencies": "%s/master.swiftdeps" }' "$dir"
        local src base
        for src in "$@"; do
            base="$(basename "$src")"
            printf ',\n  "%s": { "object": "%s/%s.o", "dependencies": "%s/%s.d", "swift-dependencies": "%s/%s.swiftdeps" }' \
                "$src" "$dir" "$base" "$dir" "$base" "$dir" "$base"
        done
        printf '\n}\n'
    } > "$map_path"
}

# Build the app people run with optimisation; --debug trades runtime speed for
# a shorter edit/build cycle using incremental per-file compilation.

# ---------------------------------------------------------------- ListerCore
# Compiled as a real module so the UI layer imports it the same way SwiftPM would.
CORE_SOURCES=("$ROOT"/Sources/ListerCore/*.swift)

CORE_HASH="$(
    {
        find "$ROOT/Sources/ListerCore" -name '*.swift' -exec shasum -a 256 {} + | LC_ALL=C sort
        printf '%s\n' "$ENV_HASH"
    } | shasum -a 256 | awk '{print $1}'
)"

if [[ -f "$MOD/.core-hash" && -f "$MOD/ListerCore.swiftmodule" && -f "$MOD/libListerCore.a" \
      && "$(cat "$MOD/.core-hash")" == "$CORE_HASH" ]]; then
    echo "ListerCore unchanged"
else
    CORE_EXTRA=()
    if [[ "$MODE" == debug ]]; then
        CORE_MAP="$OBJ/core/output-file-map.json"
        write_output_file_map "$CORE_MAP" "$OBJ/core" "${CORE_SOURCES[@]}"
        CORE_EXTRA=(-incremental -output-file-map "$CORE_MAP")
    fi
    swiftc \
        -j "$JOBS" \
        -target "$TARGET" -sdk "$SDK" \
        "${FLAGS[@]}" \
        ${CORE_EXTRA[@]+"${CORE_EXTRA[@]}"} \
        -module-name ListerCore \
        -emit-module -emit-module-path "$MOD/ListerCore.swiftmodule" \
        -emit-library -static -o "$MOD/libListerCore.a" \
        "${CORE_SOURCES[@]}"
    printf '%s' "$CORE_HASH" > "$MOD/.core-hash"
fi

# -------------------------------------------------------------------- Lister
APP_SOURCES=("$ROOT"/Sources/Lister/*.swift)

APP_HASH="$(
    {
        find "$ROOT/Sources/Lister" -name '*.swift' -exec shasum -a 256 {} + | LC_ALL=C sort
        shasum -a 256 "$ROOT/Resources/Info.plist"
        if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
            shasum -a 256 "$ROOT/Resources/AppIcon.icns"
        fi
        printf '%s\n' "$CORE_HASH" "$SIGN_IDENTITY"
    } | shasum -a 256 | awk '{print $1}'
)"

if [[ -x "$BIN" && -f "$BUILD/.app-hash" && "$(cat "$BUILD/.app-hash")" == "$APP_HASH" ]]; then
    echo "Lister unchanged ($MODE)"
    exit 0
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

APP_EXTRA=()
if [[ "$MODE" == debug ]]; then
    APP_MAP="$OBJ/app/output-file-map.json"
    write_output_file_map "$APP_MAP" "$OBJ/app" "${APP_SOURCES[@]}"
    APP_EXTRA=(-incremental -output-file-map "$APP_MAP")
fi

swiftc \
    -j "$JOBS" \
    -target "$TARGET" -sdk "$SDK" \
    "${FLAGS[@]}" \
    ${APP_EXTRA[@]+"${APP_EXTRA[@]}"} \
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

printf '%s' "$APP_HASH" > "$BUILD/.app-hash"
echo "built $APP"
