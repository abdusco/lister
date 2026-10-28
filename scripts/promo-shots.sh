#!/bin/bash
#
# Renders the promotional screenshots.
#
# The window is put on screen and read back from the window server, so the
# picture is the window people see: the toolbar's glass, the rounded corners,
# the coloured traffic lights. It costs a second or two of being the frontmost
# window per shot, so leave the keyboard alone while it runs.
#
#   scripts/promo-shots.sh                 every scene, light and dark
#   scripts/promo-shots.sh dual-pane       one scene by name
#   scripts/promo-shots.sh --only dark     one appearance
#   scripts/promo-shots.sh --shadow        keep the window's drop shadow
#   scripts/promo-shots.sh --size 1440x900 content size in points
#
# Pictures go to artwork/promo/. At 1440x900 on a Retina display each one is
# 2880x1800, the size the App Store asks for; --shadow adds a transparent border
# for a website.
#
# The scenes are scripts/promo/scenes/*.js, run against a demo folder built by
# scripts/promo/fixture.sh. Add a scene by dropping another .js file there.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/Lister.app"
BIN="$APP/Contents/MacOS/Lister"
OUT="$ROOT/artwork/promo"
SCENES="$ROOT/scripts/promo/scenes"

looks=(light dark)
size="1440x900"
shadow=no
names=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --shadow) shadow=yes; shift ;;
        --only) looks=("$2"); shift 2 ;;
        --size) size="$2"; shift 2 ;;
        --*) echo "promo-shots: unknown option $1" >&2; exit 2 ;;
        *) names+=("$1"); shift ;;
    esac
done

"$ROOT/build.sh" >/dev/null
mkdir -p "$OUT"

work="$(mktemp -d "${TMPDIR:-/tmp}/lister-promo.XXXXXX")"

# The demo folder sits in /Users/Shared, so the path bar reads
# /Users/Shared/Studio rather than a temporary folder nobody would recognise,
# and the status bar shows the everyday system volume.
fixture="/Users/Shared/Studio"
created=no
cleanup() {
    rm -rf "$work"
    # Only this run's own folder: the check below makes sure it did not exist.
    [[ "$created" == yes ]] && rm -rf "$fixture"
    return 0
}
trap cleanup EXIT
if [[ -e "$fixture" ]]; then
    echo "promo-shots: $fixture already exists; move it out of the way first" >&2
    exit 1
fi
created=yes
"$ROOT/scripts/promo/fixture.sh" "$fixture" >/dev/null

scenes=()
if [[ ${#names[@]} -eq 0 ]]; then
    for file in "$SCENES"/*.js; do
        scenes+=("$(basename "$file" .js)")
    done
else
    scenes=("${names[@]}")
fi

# A JavaScript string literal for a path.
quoted() { printf '"%s"' "$1"; }

# Tags are Finder tags, written by the app itself so the shots show the same
# metadata Finder and the Labels column would.
"$BIN" --js "const root = $(quoted "$fixture");
$(cat "$ROOT/scripts/promo/tags.js")" >/dev/null

for scene in "${scenes[@]}"; do
    file="$SCENES/$scene.js"
    if [[ ! -f "$file" ]]; then
        echo "promo-shots: no scene called $scene (have: $(ls "$SCENES" | sed 's/\.js$//' | tr '\n' ' '))" >&2
        exit 2
    fi
    # The scenes work in the demo folder, wherever this run put it.
    script="const root = $(quoted "$fixture");
$(cat "$file")"

    # Anything the scene needs from the window itself, rather than from the app's
    # own commands: the thumbnail grid only fills a pane at a larger size.
    extra=()
    case "$scene" in
        thumbnails) extra=(--thumbnail-size 192) ;;
    esac

    for look in "${looks[@]}"; do
        picture="$OUT/$scene-$look.png"
        log="$work/$scene-$look.log"
        err="$work/$scene-$look.err"
        # A new window per shot, so nothing leaks from one picture to the next.
        args=(--js "$script" --appearance "$look" --window-size "$size" --sidebar-width 200
              ${extra[@]+"${extra[@]}"} --screen-capture --settle 1.0 --capture "$picture")
        [[ "$shadow" == yes ]] || args+=(--no-shadow)
        rm -f "$picture" "$log" "$err"
        # Not `open -W`: that waits for every Lister on the machine, including
        # one the person already has open. The run prints `capture` last, so the
        # line appearing in its output is what says the picture is finished.
        open -n -o "$log" --stderr "$err" "$APP" --args "${args[@]}"
        ticks=0
        while ! grep -q '^capture' "$log" 2>/dev/null && (( ticks < 120 )); do
            sleep 0.25
            ticks=$((ticks + 1))
        done
        if ! grep -q '^capture' "$log" 2>/dev/null; then
            echo "promo-shots: $scene ($look) did not render" >&2
            cat "$log" "$err" >&2
            exit 1
        fi
        grep -o "$picture.*" "$log" | tr '\t' ' '
        # A picture that failed halfway through is worse than none: it would be
        # picked up as a finished shot.
        [[ -s "$picture" ]] || { echo "promo-shots: $scene ($look) wrote no picture" >&2; exit 1; }
    done
done

echo "promo-shots: $(ls "$OUT"/*.png | wc -l | tr -d ' ') pictures in $OUT"
