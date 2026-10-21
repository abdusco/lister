#!/bin/bash
#
# Runs Opus functions against a real Lister window and checks what happened.
#
# The app drives itself (see SelfTest.swift): it launches with a prohibited
# activation policy, puts its window far off-screen, and renders itself to a PNG
# if asked. Nothing is typed into the desktop and nothing takes focus, so this
# can run while the machine is in use.
#
#   scripts/run-ui-checks.sh          run the checks
#   scripts/run-ui-checks.sh --shots  also render screenshots into .shots/
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/build/Lister.app/Contents/MacOS/Lister"
SHOTS="$ROOT/.shots"

shots=no
[[ "${1:-}" == "--shots" ]] && shots=yes

"$ROOT/build.sh" >/dev/null
mkdir -p "$SHOTS"

capture_args=()
if [[ "$shots" == "yes" ]]; then
    capture_args=(--capture "$SHOTS/selftest.png")
fi

# Each function is run in order against the same window, so later checks see the
# state earlier ones left behind.
# macOS ships bash 3.2, where an empty array trips `set -u`, so expand it
# defensively.
output="$("$BIN" \
    --function "Go /usr/share" \
    --function "Select NONE" \
    --function "@ifsel:files
Refresh" \
    --function "Select ALL" \
    --function "@ifsel:files
Refresh" \
    --function "Set VIEW=List" \
    --function "@confirm:Are you sure?
Refresh" \
    --function "Frobnicate NOW" \
    --function "Go /desktop" \
    ${capture_args[@]+"${capture_args[@]}"} \
    --settle 1.2 2>/dev/null)"

echo "$output"
echo

failures=0

check() {
    local description="$1" needle="$2"
    if grep -qF -- "$needle" <<<"$output"; then
        echo "ok   - $description"
    else
        echo "FAIL - $description"
        echo "       expected to find: $needle"
        failures=$((failures + 1))
    fi
}

refute() {
    local description="$1" needle="$2"
    if grep -qF -- "$needle" <<<"$output"; then
        echo "FAIL - $description"
        echo "       did not expect: $needle"
        failures=$((failures + 1))
    else
        echo "ok   - $description"
    fi
}

# Navigation reaches the requested folder.
check "Go /usr/share navigates the active pane" $'state\t/usr/share'
check "Go /desktop resolves the alias to the Desktop" \
      $'state\t/Users/'"$(whoami)"$'/Desktop'

# Selection and view commands are reported as performed.
check "Select NONE is performed" $'function\tSelect NONE\tSelect'
check "Select ALL is performed" $'function\tSelect ALL\tSelect'
check "Set VIEW=List is performed" $'function\tSet VIEW=List\tSet'

# A condition that is false skips the function instead of running it.
check "@ifsel:files skips when nothing is selected" \
      $'function\t@ifsel:files | Refresh\tskipped:'

# The same condition passes once something is selected, so the check above is
# really testing the condition and not just the command.
check "@ifsel:files runs once files are selected" \
      $'function\t@ifsel:files | Refresh\tRefresh'

# A prompt cannot be answered in a headless run, so it is declined rather than
# allowed to block, and the function is reported as cancelled.
check "@confirm is auto-declined instead of blocking" \
      $'function\t@confirm:Are you sure? | Refresh\tCancelled'
refute "@confirm did not let the command run" \
      $'function\t@confirm:Are you sure? | Refresh\tRefresh'

# An unimplemented command is reported rather than silently ignored.
check "an unknown command is reported" $'function\tFrobnicate NOW\t'
check "the unknown command is named" "not implemented: Frobnicate"

# Nothing should have been activated or shown.
if [[ "$shots" == "yes" ]]; then
    check "a screenshot was rendered" $'capture\t'"$SHOTS"
fi

echo
if (( failures > 0 )); then
    echo "$failures check(s) failed"
    exit 1
fi
echo "all UI checks passed"
