#!/bin/bash
#
# Runs Opus functions and JavaScript against a real Lister window and checks
# what happened. Setup steps use `--js`; `--function` is kept for checks of the
# Opus command language itself.
#
# The app drives itself (see SelfTest.swift): it launches with a prohibited
# activation policy, puts its window far off-screen, and renders itself to a PNG
# if asked. Nothing is typed into the desktop and nothing takes focus, so this
# can run while the machine is in use.
#
#   scripts/run-ui-checks.sh                     run the full UI suite
#   scripts/run-ui-checks.sh --shots             also render screenshots into .shots/
#   scripts/run-ui-checks.sh --only sidebar --debug
#   scripts/run-ui-checks.sh --only viewer --only columns --no-build
#   scripts/run-ui-checks.sh --list              list all UI check feature names
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/build/Lister.app/Contents/MacOS/Lister"
SHOTS="$ROOT/.shots"

ALL_FEATURES=(
    quick-go
    opus-commands tabs tab-history close-tab workspaces
    hidden-count spinner folder-sizes batch-rename viewer-pane
    sidebar swap friendly-dates flat-view navigation
    debug-log scripting script-console script-dialogs script-commands navlock external-open
    select-commands select-visibility batch-inline-rename inline-rename-keys settings-speed checkbox-mode popup-focus command-palette
    rename-presets evaluator-filter label-filters zoom paste-selection folder-format open-with form-tabbing context-menus locked-tabs trash-undo focus-outline hotkeys settings settings-layout
    tags attributes sync jobs remote archives grouping clipboard
    columns find-files find scroll-anchor quicklook filter thumbnails links
    drag-drop render-updates external-refresh navigation-performance
)

shots=no
build_mode=release
filters=()
add_filter() {
    filters+=("$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')")
}
while [[ $# -gt 0 ]]; do
    case "$1" in
        --shots) shots=yes ;;
        --debug) [[ "$build_mode" != reuse ]] || { echo "--debug and --no-build cannot be combined" >&2; exit 2; }; build_mode=debug ;;
        --no-build) [[ "$build_mode" != debug ]] || { echo "--debug and --no-build cannot be combined" >&2; exit 2; }; build_mode=reuse ;;
        --only)
            [[ $# -gt 1 ]] || { echo "--only requires a feature name" >&2; exit 2; }
            add_filter "$2"; shift ;;
        --list) printf '%s\n' "${ALL_FEATURES[@]}"; exit 0 ;;
        --list-groups) printf '%s\n' all "${ALL_FEATURES[@]}"; exit 0 ;;
        --group)
            [[ $# -gt 1 ]] || { echo "--group requires a name" >&2; exit 2; }
            case "$2" in
                all) ;;
                tabs) add_filter "close-tab" ;;
                viewer) add_filter "viewer-pane" ;;
                quickgo) add_filter "quick-go" ;;
                drag) add_filter "drag-drop" ;;
                folderformat) add_filter "folder-format" ;;
                foldersizes) add_filter "folder-sizes" ;;
                *) add_filter "$2" ;;
            esac
            shift ;;
        *) echo "usage: $0 [--shots] [--debug | --no-build] [--only <feature>]... [--list]" >&2; exit 2 ;;
    esac
    shift
done

want() {
    local feature="$1" f
    [[ ${#filters[@]} -eq 0 ]] && return 0
    for f in "${filters[@]}"; do
        [[ "$feature" == *"$f"* ]] && return 0
    done
    return 1
}

any_wanted() {
    local feature
    for feature in "$@"; do
        want "$feature" && return 0
    done
    return 1
}

if [[ ${#filters[@]} -gt 0 ]]; then
    if ! any_wanted "${ALL_FEATURES[@]}"; then
        echo "no UI feature matches: ${filters[*]} (run --list to see available features)" >&2
        exit 2
    fi
fi

if [[ "$shots" == yes && ${#filters[@]} -gt 0 ]]; then
    echo "--shots requires the full UI suite" >&2
    exit 2
fi
SECONDS=0
case "$build_mode" in
    release) "$ROOT/build.sh" >/dev/null ;;
    debug) "$ROOT/build.sh" --debug >/dev/null ;;
    reuse) [[ -x "$BIN" ]] || { echo "No built app; run ./build.sh first" >&2; exit 1; } ;;
esac
echo "UI build: ${SECONDS}s ($build_mode)"
SECONDS=0

# A folder for the viewer pane checks. The folder is a temp dir because a debug
# build has no access to the home folder's protected children.
make_viewer_fixture() {
    viewerfix="$(mktemp -d)"
    echo x > "$viewerfix/fresh.txt"
    printf 'package main\n\nfunc main() {}\n' > "$viewerfix/main.go"
    printf 'a\0b\0c' > "$viewerfix/blob.dat"
    # Quick Look has no renderer for these bytes, as for any real MKV.
    printf '\x1a\x45\xdf\xa3junk' > "$viewerfix/clip.mkv"
    # Extensions the system types as music (.mod) and structured text.
    printf 'module example.com/x\n\ngo 1.22\n' > "$viewerfix/go.mod"
    printf 'name: lister\nitems:\n  - one\n' > "$viewerfix/app.yaml"
    # 1 MB on a single line (minified JSON), which once hung the text view.
    awk 'BEGIN { printf "["; for (i = 0; i < 90000; i++) printf "{\"a\":%d},", i; print "0]" }' > "$viewerfix/oneline.xyz"
    # A database under a name with no hint of its type: only the header gives it away.
    /usr/bin/sqlite3 "$viewerfix/store.bin" 'create table people(id integer primary key autoincrement, name text); create index people_name on people(name); create view names as select name from people;'
    # A 1x1 PNG, for the info strip's pixel size.
    base64 -d > "$viewerfix/dot.png" <<< 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg=='
    awk 'BEGIN { for (i = 0; i < 110000; i++) print "a line of text" }' > "$viewerfix/big.xyz"
}

mkdir -p "$SHOTS"

if want "quick-go"; then
    output="$("$BIN" --verify-quick-go --settle 0.3 2>/dev/null)"
    if grep -qF $'FAIL\t' <<<"$output" || ! grep -qF $'ok\tquick go checks passed' <<<"$output"; then
        printf '%s\n' "$output"
        echo "Quick Go checks failed" >&2
        exit 1
    fi
fi

# A folder with known contents, so the status bar checks assert on real counts
# rather than on whatever a system folder happens to hold. The path is left
# exactly as `mktemp` returned it: the app keeps the logical path, so resolving
# /var to /private/var here would not match what it displays.
make_fixture() {
    fixture="$(mktemp -d)"
    mkdir -p "$fixture/Alpha" "$fixture/Beta"
    printf 'x'  > "$fixture/one.txt"
    printf 'n'  > "$fixture/Alpha/inner.txt"
    printf 'xx' > "$fixture/two.txt"
}

# Feature suites run in parallel, each in its own subshell with its own
# fixture and preferences suite. A step that reads or writes the shared
# pasteboard or Scripts folder runs under `exclusive`.
lock_dir="$(mktemp -d)/lock"
exclusive() {
    until mkdir "$lock_dir" 2>/dev/null; do sleep 0.1; done
    local status=0
    "$@" || status=$?
    rmdir "$lock_dir"
    return "$status"
}

begin_suite() {
    make_fixture
    export LISTER_SELFTEST_SUITE="dev.abdus.app.lister.selftest.$(exec sh -c "echo \$PPID")"
    trap 'rm -rf "$fixture"; defaults delete "$LISTER_SELFTEST_SUITE" 2>/dev/null || true; rm -f "$HOME/Library/Preferences/$LISTER_SELFTEST_SUITE.plist"' EXIT
}

run_suites() {
    local logs names=("$@") pids=() index status
    [[ ${#names[@]} -eq 0 ]] && return 0
    logs="$(mktemp -d)"
    for index in "${!names[@]}"; do
        ( "${names[$index]}"; exit $(( failures > 255 ? 255 : failures )) ) >"$logs/$index" 2>&1 &
        pids+=($!)
    done
    for index in "${!names[@]}"; do
        status=0
        wait "${pids[$index]}" || status=$?
        cat "$logs/$index"
        if (( status != 0 )); then
            echo "FAIL - ${names[$index]} exited with status $status"
        fi
        failures=$((failures + status))
    done
    rm -rf "$logs"
}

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

check_last() {
    local description="$1" needle="$2"
    if grep -qF -- "$needle" <<<"$last_state"; then
        echo "ok   - $description"
    else
        echo "FAIL - $description"
        echo "       expected to find: $needle"
        echo "       in final state:   $last_state"
        failures=$((failures + 1))
    fi
}

refute_last() {
    local description="$1" needle="$2"
    if grep -qF -- "$needle" <<<"$last_state"; then
        echo "FAIL - $description"
        echo "       did not expect: $needle"
        echo "       in final state:   $last_state"
        failures=$((failures + 1))
    else
        echo "ok   - $description"
    fi
}


capture_args=()
if [[ "$shots" == "yes" ]]; then
    capture_args=(--capture "$SHOTS/selftest.png")
fi

# Each step is run in order against the same window, so later checks see the
# state earlier ones left behind. The last step is a click, and the final state
# line is asserted on separately.
#
# macOS ships bash 3.2, where an empty array trips `set -u`, so expand the
# capture arguments defensively.
suite_tabs_and_workspaces() {
    begin_suite
if want "opus-commands"; then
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
    --function "Go $fixture" \
    --function "Select ALL" \
    --function "Set STATUSBAR=Off" \
    --function "Set STATUSBAR=On" \
    --function "Set GRIDLINESH=toggle" \
    --function "Set GRIDLINESV=Off" \
    --function "Go $fixture/Alpha" \
    --function "Set STATE=Dest" \
    --function "Set STATE=Dest" \
    --click "Enclosing Folder" \
    ${capture_args[@]+"${capture_args[@]}"} \
    --settle 1.2 2>/dev/null)"

echo "$output"
echo


# The state left by the last step, which is the click.
last_state="$(grep -F $'state\t' <<<"$output" | tail -1)"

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

# The status bar is Opus's own definition, evaluated against the listing.
check "the status bar counts folders and files" $'0 / 2 | 0 / 2'
check "the status bar follows the selection" $'2 / 2 | 2 / 2'
check "the status bar reports selected and total bytes" $'3 bytes / 3 bytes'
check "the status bar names the source pane" $'| Source |'
check "Set STATUSBAR=Off is performed" $'function\tSet STATUSBAR=Off\tSet STATUSBAR=off'
check "Set STATUSBAR=Off hides the bar" $'sb=off'
check "Set STATUSBAR=On shows it again" $'Set STATUSBAR=on'
check "Set STATE=Dest is performed" $'function\tSet STATE=Dest\tSet STATE=Dest'

# Grid lines start off, so toggle turns them on and Off turns them off again.
check "Set GRIDLINESH=toggle turns the lines on" $'Set GRIDLINESH=on'
check "Set GRIDLINESV=Off keeps the lines off" $'Set GRIDLINESV=off'

# Navigation is in the window toolbar and operates on the source pane.
check_last "the toolbar's Up moves the source pane" \
      $'state\t'"$fixture"$'\t/Applications'
refute_last "the source pane did not stay put" "$fixture/Alpha"
# If the active pane had been the one moved, the right pane would have gone up
# to the root of the volume instead of staying in /Applications.
refute_last "the active pane was not the one moved" $'\t/\t'

# Nothing should have been activated or shown.
if [[ "$shots" == "yes" ]]; then
    check "a screenshot was rendered" $'capture\t'"$SHOTS"
fi
fi

# Real tab buttons must restore the tab's own folder, history and selection.
if want "tabs"; then
output="$("$BIN" \
    --function "Set VIEW=Details" \
    --function "Go $fixture" \
    --function "Select ALL" \
    --function "Go $fixture/Alpha NEWTAB" \
    --function "Go $fixture/Beta" \
    --click "Left tab 1: $(basename "$fixture")" \
    --verify-lister \
    --settle 0.6 2>/dev/null)"
echo "$output"
last_state="$(grep -F $'state\t' <<<"$output" | tail -1)"
check_last "switching tabs restores the first tab's folder" $'state\t'"$fixture"$'\t/Applications'
check_last "switching tabs restores selection" "selected=4"
check_last "each pane has its own tab stack" "tabs=2,1 activeTabs=1,1"
check "details scroll as a whole with no swipe actions" $'ok\trow swipe actions are disabled'
check "the table scrolls horizontally" $'ok\tthe entire details table scrolls horizontally'
check "no system tab bar" $'ok\tthe Window menu has no system tab bar command'
check "clipboard paths in Edit" $'ok\tCopy to Clipboard as Paths lives in the Edit menu'
check "clipboard paths not in Tools" $'ok\tCopy to Clipboard as Paths is no longer in Tools'
refute "all tab clicks were found" "not found"
fi

if want "tab-history"; then
output="$("$BIN" \
    --function "Go $fixture" \
    --function "Go $fixture/Alpha" \
    --function "Go $fixture/Beta NEWTAB" \
    --click "Left tab 1: Alpha" \
    --function "Go BACK" \
    --function "Go FORWARD" \
    --click "Close left tab 2" \
    --function "Set STATE=Dest" \
    --function "Go $fixture/Beta NEWTAB" \
    --click "Left tab 1: Alpha" \
    --cycle-tab \
    --settle 0.6 2>/dev/null)"
echo "$output"
last_state="$(grep -F $'state\t' <<<"$output" | tail -1)"
check "Back uses the restored tab's history" $'state\t'"$fixture"$'\t/Applications'
check_last "cycling a single left tab leaves the right pane alone" \
    $'state\t'"$fixture/Alpha"$'\t'"$fixture/Beta"
check_last "closing an inactive tab preserves the active one" "tabs=1,2 activeTabs=1,2"
refute "all close and select buttons were found" "not found"
fi

if want "close-tab"; then
output="$("$BIN" --function "Go $fixture" --function "Go $fixture/Alpha NEWTAB" \
    --verify-close-tab --settle 0.6 2>/dev/null)"
echo "$output"
check "Command-W protects the last visible tab and window" \
      $'ok\tClose Tab on the last tab keeps the window'
check "last tab closes its pane" $'ok\tclosing the last tab collapses its pane'
check "reopen restores pane" $'ok\tReopen Closed Tab restores the collapsed pane'
check "reopen restores tab" $'ok\tReopen Closed Tab restores a tab in its pane'
check "reopened pane clones tab state" $'ok\tthe reopened tab clones the current tab state'
check "inactive last tab closes its pane" $'ok\tclosing an inactive pane\x27s last tab keeps the source pane'
fi

if want "workspaces"; then
output="$("$BIN" --verify-workspaces --settle 0.3 2>/dev/null)"
echo "$output"
check "workspace persists" $'ok\tworkspace and default persist'
check "workspace restores" $'ok\tworkspace restores tabs, selection, locks and panes'
check "workspace preserves pane preference" $'ok\tworkspace does not change pane preference'
check "workspace restores single pane" $'ok\tworkspace restores a right-hand single pane'
check "workspace footer controls" $'ok\tworkspace footer contains accessible management buttons'
check "workspace summary empty" $'ok\tworkspace summary explains an empty selection'
check "workspace summary definition" $'ok\tworkspace summary shows saved panes, ordered tabs, active tabs, locks and homes'
check "workspace summary text" $'ok\tworkspace summary renders selectable read-only text'
check "workspace summary scroll" $'ok\tworkspace summary scrolls long tab lists without resizing'
check "workspace summary update" $'ok\tworkspace summary refreshes after updating and marks hidden panes'
check "workspace summary delete" $'ok\tworkspace summary clears after deleting its workspace'
check "workspace settings rename" $'ok\tworkspace settings renames the default'
check "workspace settings startup" $'ok\tworkspace settings clears the startup default'
check "workspace settings update" $'ok\tworkspace settings updates from the chosen window'
check "workspace footer adds" $'ok\tworkspace footer adds a uniquely named snapshot'
check "workspace footer moves up" $'ok\tworkspace footer changes menu order'
check "workspace footer moves down" $'ok\tworkspace footer moves the selection back'
check "workspace settings delete" $'ok\tworkspace settings deletes and clears its default'
check "workspace menu management" $'ok\tworkspace menu links to settings without management submenus'
fi
}

suite_viewer_and_status() {
    begin_suite
if want "hidden-count"; then
hiddenfix="$(mktemp -d)"
touch "$hiddenfix/.secret" "$hiddenfix/visible"
output="$("$BIN" --js "await lister.activePane.go('$hiddenfix')" --verify-hidden-count --settle 0.6 2>/dev/null)"
rm -rf "$hiddenfix"
echo "$output"
check "hidden count clickable" $'ok\tthe hidden count can be clicked'
check "hidden count toggles per tab" $'ok\tclicking the hidden count shows hidden files in this tab only'
fi

if want "spinner"; then
output="$("$BIN" --verify-spinner --settle 0.6 2>/dev/null)"
echo "$output"
check "spinner idle" $'ok\tno spinner while idle'
check "spinner replaced reloads" $'ok\tquick or replaced reloads leave no spinner'
check "spinner delay" $'ok\tthe spinner waits before it shows'
check "spinner shows" $'ok\tslow work shows the spinner'
check "spinner overlap" $'ok\toverlapping work keeps the spinner showing'
check "spinner hides" $'ok\tthe spinner hides when the work ends'
check "spinner never flashes" $'ok\twork that ends within the delay never shows it'
fi

# Its own tree, so the folders with contents here do not disturb the counts the
# earlier checks assert on.
if want "folder-sizes"; then
sized="$(mktemp -d)"
mkdir -p "$sized/Alpha/inner" "$sized/Beta"
printf 'xx'  > "$sized/Alpha/a.txt"
printf 'xxx' > "$sized/Alpha/inner/b.txt"
output="$("$BIN" --js "await lister.activePane.go('$sized')" --verify-folder-sizes --settle 0.6 2>/dev/null)"
rm -rf "$sized"
echo "$output"
check "folder totals sum nested files" $'ok\ta folder\'s total is the sum of the files inside it, nested ones included'
check "an empty folder totals zero" $'ok\tan empty folder totals zero'
check "folder totals stay visible" $'ok\trefresh keeps the old folder total visible while recalculating'
check "folder totals recalculate" $'ok\trefresh replaces the old folder total with the new total'
check "folder totals can be turned off" $'ok\tturning the option off drops the totals'
check "hover totals survive external refresh" $'ok\thover totals survive an external refresh when automatic sizing is off'
check "sorting by size uses folder totals" $'ok\tsorting by size orders folders by their totals'
check "the status bar total includes folder totals" $'ok\tthe status bar\'s total includes folder totals'
fi

if want "batch-rename"; then
renamed="$(mktemp -d)"
touch "$renamed/a.bak" "$renamed/b.txt" "$renamed/c.bak"
output="$("$BIN" --js "await lister.activePane.go('$renamed')" --verify-batch-rename --settle 0.6 2>/dev/null)"
rm -rf "$renamed"
echo "$output"
check "the rename dialog builds" $'ok\tthe rename dialog builds its view'
check "rename panel is resizable" $'ok\tthe rename panel supports free resizing'
check "rename preview grows" $'ok\tresizing the rename panel expands the preview in both directions'
check "Find and Replace rows" $'ok\tfindReplace: Find and Replace have separate full-width rows at minimum size'
check "regex input rows" $'ok\tregex: Find and Replace have separate full-width rows at minimum size'
check "the rename preview follows the pattern" $'ok\tthe rename preview follows the pattern'
check "a clean preview allows Rename" $'ok\ta clean preview with changes allows Rename'
check "a clash disables Rename" $'ok\tnames that would clash disable Rename'
check "no change disables Rename" $'ok\ta pattern that changes nothing disables Rename'
check "headless Rename renames nothing" $'ok\ta headless Rename of several items renames nothing'
fi

# Fresh preferences (the harness uses a scratch suite), so this is the default.
if want "viewer-pane"; then
make_viewer_fixture
output="$("$BIN" --js "await lister.activePane.go('$viewerfix')" --verify-viewer-pane --settle 0.6 2>/dev/null)"
echo "$output"
check "viewer pane menu" $'ok\tviewer pane is in the View menu'
check "viewer pane hidden" $'ok\tthe viewer pane starts hidden'
check "viewer pane shows" $'ok\ttoggling shows the viewer pane and saves it'
check "viewer pane range" $'ok\tthe viewer pane\'s width is within its range'
check "viewer pane width" $'ok\tthe viewer pane opens at its saved width'
check "viewer pane empty" $'ok\twith nothing selected the viewer pane says so'
check "viewer pane previews" $'ok\tselecting a file previews it'
check "viewer pane clears" $'ok\tclearing the selection clears the preview'
check "viewer pane one line" $'ok\ta 1 MB single line does not freeze the viewer pane'
check "viewer pane go text" $'ok\ta .go file is shown as text'
check "viewer pane text selectable" $'ok\tthe text is selectable and read-only'
check "viewer pane select all" $'ok\tCmd-A in the viewer pane selects all the text, not the files'
check "viewer pane select all files" $'ok\tCmd-A in the viewer pane leaves the file selection alone'
check "viewer pane file outline" $'ok\tthe file pane is outlined while it has the keys'
check "viewer pane focus outline" $'ok\tfocusing the viewer text outlines the viewer and greys the pane\'s outline'
check "viewer pane esc" $'ok\tEsc in the viewer text returns the keys and the outline to the file list'
check "viewer pane binary" $'ok\ta binary file is not shown as text'
check "viewer pane go.mod" $'ok\tgo.mod is shown as text although .mod is an audio type'
check "viewer pane yaml" $'ok\ta YAML file is shown as text'
check "viewer pane sqlite" $'ok\ta SQLite file is shown as its schema'
check "viewer pane sqlite own tables" $'ok\tthe schema leaves out SQLite\'s own tables'
check "viewer pane unsupported" $'ok\ta file Quick Look can\'t render says so'
check "viewer pane summary" $'ok\tan unsupported file is described under the message'
check "viewer pane big text" $'ok\ta file over 1 MB is cut with a note'
check "viewer pane txt" $'ok\ta .txt file still uses Quick Look'
check "viewer pane info" $'ok\tthe info strip shows the file name and size'
check "viewer pane info pixels" $'ok\tthe info strip shows an image\'s pixel size'
check "viewer pane info hidden" $'ok\tthe info strip is hidden when nothing is selected'
check "viewer setting size" $'ok\tthe text size setting resizes the text at once'
check "viewer setting info off" $'ok\tturning the info strip off hides it'
check "viewer setting info on" $'ok\tturning the info strip on shows it again'
check "viewer setting plain default" $'ok\tplain text uses Quick Look by default'
check "viewer setting plain on" $'ok\tthe plain text setting switches .txt to the text view'
check "viewer setting plain off" $'ok\tand switching it off goes back to Quick Look'
check "viewer wrap default" $'ok\ttext wraps by default, with a checkbox under it'
check "viewer wrap off" $'ok\tunchecking Wrap lines stops the wrapping and saves it'
check "viewer wrap hidden" $'ok\tthe checkbox is hidden when no text is shown'
check "viewer wrap holds" $'ok\tthe choice holds for the next file'
check "viewer wrap on" $'ok\tchecking it again wraps again'
check "viewer zoom in" $'ok\tzoom in with the text focused enlarges it for the session only'
check "viewer zoom out" $'ok\tzoom out makes it smaller'
check "viewer zoom reset" $'ok\tactual size goes back to the size from Settings'
check "viewer zoom settings" $'ok\tchoosing a size in Settings replaces the session zoom'
check "viewer zoom display" $'ok\twith the file list focused the same keys still zoom the display'
check "viewer pane hides" $'ok\ttoggling again hides the viewer pane and saves it'
fi
}

suite_navigation() {
    begin_suite
# Start in a temp folder: a debug build has no access to the home folder's
# protected children, and the read waits on a permission dialog.
if want "sidebar"; then
sidebarfix="$(mktemp -d)"
output="$("$BIN" --js "await lister.activePane.go('$sidebarfix')" --verify-sidebar --settle 1.2 2>/dev/null)"
echo "$output"
check "the sidebar starts narrow" $'ok\tthe sidebar starts at its narrow width'
check "the sidebar stays narrow as the window grows" $'ok\tthe sidebar stays narrow when the window grows'
check "dropping folders adds favourites" $'ok\tfavourites: dropping folders appends them to the list'
check "dragging reorders favourites" $'ok\tfavourites: dragging one row past another reorders the list'
check "favourites show their own icons" $'ok\tfavourites: a row uses the folder\'s own icon'
check "removing a favourite keeps the rest" $'ok\tfavourites: removing one drops only that entry'
fi

# Left gets two tabs (so tab exchange is visible) and a folder with a different
# item count from the right pane's /Applications.
if want "swap"; then
output="$("$BIN" --function "Go $fixture" --function "Go $fixture/Alpha NEWTAB" \
    --script "$ROOT/scripts/ui-checks/swap.js" --settle 0.6 2>/dev/null)"
echo "$output"
check "swapping exchanges the folders" $'ok\tswapping exchanges the folders'
check "swapping redraws from memory" $'ok\tswapping shows the other listing at once, with no reload'
check "swapping exchanges sort orders" $'ok\tswapping exchanges each pane\'s sort order'
check "swapping exchanges tabs" $'ok\tswapping exchanges the tabs'
check "swapping is fast" $'ok\tswapping is a redraw'
check "swapping twice restores the layout" $'ok\tswapping twice restores the layout'
fi

if want "friendly-dates"; then
output="$("$BIN" --js "await lister.activePane.go('$fixture')" --verify-friendly-dates --settle 0.6 2>/dev/null)"
echo "$output"
check "FRIENDLYDATES=off keeps ordinary dates" $'ok\tFRIENDLYDATES=off prints the ordinary date'
check "FRIENDLYDATES=today names today" $'ok\tFRIENDLYDATES=today names today'
check "FRIENDLYDATES=toggle turns it off" $'ok\tFRIENDLYDATES=toggle turns friendly dates off when on'
check "FRIENDLYDATES=toggle turns it on" $'ok\tFRIENDLYDATES=toggle turns them on when off'
fi

if want "flat-view"; then
output="$("$BIN" --js "await lister.activePane.go('$fixture')" --script "$ROOT/scripts/ui-checks/flat-view.js" --settle 0.6 2>/dev/null)"
echo "$output"
check "flat view off shows one level" $'ok\tflat view off shows one level'
check "flat view lists nested files" $'ok\tflat view shows nested files and no folders'
check "flat view cycles" $'ok\tthe cycle command leaves Mixed (No Folders) for Off'
check "flat view restores" $'ok\tturning flat view off restores the folder'
fi

if want "navigation"; then
output="$("$BIN" --js "await lister.activePane.go('$fixture')" --verify-navigation --settle 0.6 2>/dev/null)"
echo "$output"
check "up selects the child" $'ok\tgoing up selects the folder just left'
check "back restores selection" $'ok\tBack restores the selection the folder had'
check "forward and back keep it" $'ok\tthe selection survives going forward and back again'
check "up from a folder reached another way" $'ok\tgoing up from a folder reached another way selects it too'
check "recent folders" $'ok\tvisited folders are recorded for the Recent Folders menu'
check "recent clear" $'ok\tthe Recent Folders menu can be cleared'
fi
}

suite_scripting() {
    begin_suite
if want "script-dialogs"; then
output="$("$BIN" --verify-script-dialogs --settle 0.3 2>/dev/null)"
echo "$output"
refute "no script dialog check fails" $'FAIL\t'
check "long confirmation fits" $'ok\tscript dialogs: long detail keeps its buttons on-screen'
check "long detail scrolls" $'ok\tscript dialogs: long detail can scroll to the end of its content'
check "long title scrolls" $'ok\tscript dialogs: long title can scroll to the end of its content'
check "large form fits" $'ok\tscript dialogs: large form keeps its buttons on-screen'
fi

if want "debug-log"; then
output="$(exclusive "$BIN" --verify-debug-log --settle 0.3 2>/dev/null)"
echo "$output"
refute "no debug log check fails" $'FAIL\t'
check "debug log menu" $'ok\tdebug log: Window has Debug Log on Option-Command-L'
check "debug log palette" $'ok\tdebug log: the command palette finds it'
check "debug log function" $'ok\tdebug log: an unimplemented command is logged as a warning'
check "debug log remote" $'ok\tdebug log: a failed server connection is logged as an error'
check "debug log opens" $'ok\tdebug log: the palette command opens the window'
check "debug log layout" $'ok\tdebug log: the filter bar is at the top, the list below it, details at the bottom'
check "debug log lists" $'ok\tdebug log: every entry is listed'
check "debug log level" $'ok\tdebug log: the level filter hides lesser entries'
check "debug log category" $'ok\tdebug log: the category filter'
check "debug log search" $'ok\tdebug log: search looks inside the detail'
check "debug log copy" $'ok\tdebug log: Copy includes the indented detail'
check "debug log live" $'ok\tdebug log: new entries appear while it is open'
check "debug log clear" $'ok\tdebug log: Clear empties the list'
fi

# The scripting check copies files around, so it gets a fixture of its own.
if want "scripting"; then
script_fixture="$(mktemp -d)"
mkdir -p "$script_fixture/Alpha" "$script_fixture/Beta"
printf 'x'  > "$script_fixture/one.txt"
printf 'xx' > "$script_fixture/two.txt"
output="$(LISTER_FIXTURE="$script_fixture" exclusive "$BIN" --script "$ROOT/scripts/ui-checks/scripting.js" --settle 0.3 2>/dev/null)"
rm -rf "$script_fixture"
echo "$output"
refute "no scripting check fails" $'FAIL\t'
check "script finishes" $'script\tscripting.js\tall scripting checks ran'
check "exec output" $'ok\tscripting: execSync captures output'
check "exec timeout" $'ok\tscripting: exec stops a program at its timeout'
check "exec check" $'ok\tscripting: exec with check rejects on failure'
check "script selectPattern" $'ok\tscripting: Opus pattern Select reaches the same selection'
check "script grouping" $'ok\tscripting: Opus Set GROUPBY reaches the same grouping'
check "script rename" $'ok\tscripting: fs.rename renames and the pane shows it'
check "script attributes" $'ok\tscripting: fs.setAttributes sets the modified time'
check "script tags" $'ok\tscripting: fs.tag applies Finder tags'
check "event navigate" $'ok\tscripting: navigate fires once the folder is shown'
check "event refresh" $'ok\tscripting: a refresh is not a navigation'
check "event selection" $'ok\tscripting: selectionChange fires once per change'
check "event operation" $'ok\tscripting: fileOperation reports a finished job'
check "event off" $'ok\tscripting: the function returned by on() removes the listener'
check "pane columns" $'ok\tscripting: pane.columns sets the Details columns'
check "script navigation" $'ok\tscripting: go() resolves once the folder is shown'
check "script items" $'ok\tscripting: items lists the folder'
check "script selection" $'ok\tscripting: select takes filtered items'
check "script copy" $'ok\tscripting: fs.copy resolves with the job\'s report'
check "script opus" $'ok\tscripting: lister.opus runs Opus commands'
check "script prompts" $'ok\tscripting: prompts are answered no in a self-test'
check "script failure report" $'ok\tscripting: a failed copy reports its failure'
fi

if want "script-console"; then
output="$(exclusive "$BIN" --verify-script-console --settle 0.3 2>/dev/null)"
echo "$output"
refute "no console check fails" $'FAIL\t'
check "console variables" $'ok\tconsole: variables persist between runs'
check "console log" $'ok\tconsole: console.log lines are shown before the result'
check "console await" $'ok\tconsole: top-level await works'
check "console promise" $'ok\tconsole: a returned promise is awaited'
check "console errors" $'ok\tconsole: errors are reported'
check "console opus" $'ok\tconsole: the Opus mode still runs Opus commands'
check "console resizable" $'ok\tconsole: the sheet can be resized'
check "console long output" $'ok\tconsole: long results scroll instead of growing the sheet'
check "console transcript" $'ok\tconsole: the transcript keeps each run and cuts huge results'
check "console lister summary" $'ok\tconsole: printing lister shows a summary, not the environment'
check "console cmd-return" $'ok\tconsole: Cmd-Return runs the input'
check "console return" $'ok\tconsole: Return adds a line instead of running'
check "toast shows" $'ok\tconsole: a toast shows its text'
check "toast hides" $'ok\tconsole: a toast disappears after its timeout'
check "toast cap" $'ok\tconsole: a toast\'s timeout is capped'
check "volume mount event" $'ok\tconsole: volumeMount reports a mounted volume'
check "volume unmount event" $'ok\tconsole: volumeUnmount reports an unmounted volume'
check "script inspector" $'ok\tconsole: with debugging allowed, scripts are inspectable under their name'
check "script inspector off" $'ok\tconsole: scripts are not inspectable by default'
check "script error lines" $'ok\tconsole: errors give the line in the script'
fi

if want "script-commands"; then
output="$(exclusive "$BIN" --verify-script-commands --settle 0.3 2>/dev/null)"
echo "$output"
refute "no script command check fails" $'FAIL\t'
check "scripts need permission" $'ok\tscript commands: scripts that were not allowed do not run, and each is asked about'
check "scripts declined once" $'ok\tscript commands: a declined script is not asked about again this session'
check "scripts register" $'ok\tscript commands: allowed scripts register their commands'
check "script toolbar handler" $'ok\tscript commands: scripts can handle toolbar buttons'
check "script toolbar show" $'ok\tscript commands: showing a toolbar button adds it enabled'
check "script toolbar click" $'ok\tscript commands: clicking a toolbar button runs its script'
check "script toolbar hide" $'ok\tscript commands: hiding a toolbar button removes it'
check "script toolbar disable" $'ok\tscript commands: toolbar buttons disable when their script stops'
check "script types" $'ok\tscript commands: the Scripts folder gets type definitions and an agent guide for editors'
check "script jsconfig kept" $'ok\tscript commands: an existing jsconfig.json is left alone'
check "scripts auto reload" $'ok\tscript commands: a saved script reloads automatically'
check "script programs off" $'ok\tscript commands: running programs can be turned off'
check "script network off" $'ok\tscript commands: network access can be turned off'
check "script progress shows" $'ok\tscript commands: a progress panel shows title, status and fraction'
check "script progress closes" $'ok\tscript commands: a progress panel closes'
check "script withProgress closes" $'ok\tscript commands: withProgress closes its panel when the work throws'
check "script folder setting" $'ok\tscript commands: Settings shows the Scripts folder'
check "script startup setting" $'ok\tscript commands: loading scripts at startup can be turned off'
check "script columns" $'ok\tscript commands: a script column shows its value'
check "script column promise" $'ok\tscript commands: a promised value fills in later'
check "script column menu" $'ok\tscript commands: the column header menu lists script columns'
check "script columns reload" $'ok\tscript commands: columns go away with their script'
check "scripts broken" $'ok\tscript commands: a broken script is reported'
check "scripts menu" $'ok\tscript commands: the Scripts menu lists the commands'
check "scripts hotkeys" $'ok\tscript commands: script commands can be given hotkeys'
check "scripts palette" $'ok\tscript commands: the command palette finds script commands'
check "scripts run" $'ok\tscript commands: running the command acts on the window'
check "scripts failure" $'ok\tscript commands: a failing command is logged'
check "scripts changed" $'ok\tscript commands: a changed script must be allowed again'
fi

if want "navlock"; then
output="$("$BIN" --script "$ROOT/scripts/ui-checks/navlock.js" --settle 0.3 2>/dev/null)"
echo "$output"
refute "no navigation lock check fails" $'FAIL\t'
check "navlock enables" $'ok\tnavlock: Set NAVLOCK=on enables it'
check "navlock mirrors" $'ok\tnavlock: navigation is replayed relative to the sync base'
check "navlock deep" $'ok\tnavlock: deeper folders stay in sync'
check "navlock either side" $'ok\tnavlock: either pane can lead the navigation'
check "navlock desync" $'ok\tnavlock: a missing counterpart marks the displays out of sync'
check "navlock leaves other" $'ok\tnavlock: a missing counterpart leaves the other pane alone'
check "navlock reset" $'ok\tnavlock: reset uses the current folders as the new base'
check "navlock reset clears" $'ok\tnavlock: reset clears the out-of-sync state'
check "navlock off" $'ok\tnavlock: Set NAVLOCK=off disables it'
check "navlock independent" $'ok\tnavlock: navigation is independent after it is off'
check "navlock single pane" $'ok\tnavlock: single display cannot enable it'
fi

if want "external-open"; then
output="$(exclusive "$BIN" --verify-external-open --settle 0.3 2>/dev/null)"
echo "$output"
refute "no external open check fails" $'FAIL\t'
check "open folder in place" $'ok\topen: a folder opens in the current tab'
check "open file selects it" $'ok\topen: the files are selected'
check "open reselects" $'ok\topen: revealing in the folder already shown reselects'
check "open new tabs" $'ok\topen: each folder gets a new tab'
check "open new window" $'ok\topen: the new-window setting opens a window'
check "open lister link" $'ok\topen: a lister:// link opens its folder'
check "open bad link" $'ok\topen: a link without a path is ignored'
check "close keeps app" $'ok\topen: closing a window leaves the app running'
check "keep running" $'ok\topen: Lister keeps running without windows by default'
check "dock menu" $'ok\topen: the Dock menu offers a new Lister'
check "default viewer status" $'ok\topen: Settings shows which app opens folders'
check "open in lister service" $'ok\topen: the Open in Lister service reveals the file'
check "service empty" $'ok\topen: the service reports an empty request'
fi
}

suite_selection_and_palette() {
    begin_suite
if want "select-commands"; then
select_state() {
    "$BIN" --js "await lister.activePane.go('$fixture')" "$@" --settle 0.6 2>/dev/null | grep '^state' | grep -o 'selected=[0-9]*'
}
output="$(select_state --function "Select ALLFILES")"; check "Select ALLFILES" "selected=2"
output="$(select_state --function "Select ALLDIRS")"; check "Select ALLDIRS" "selected=2"
output="$(select_state --function "Select *.txt" --function "Select ALLDIRS")"; check "Select adds to the selection" "selected=4"
output="$(select_state --function "Select ALL" --function "Select *.txt DESELECT")"; check "Select DESELECT" "selected=2"
output="$(select_state --function "Select o* DESELECTNOMATCH")"; check "Select DESELECTNOMATCH" "selected=1"
output="$(select_state --function "Select SIZE=largest")"; check "Select SIZE=largest" "selected=1"
output="$(select_state --function "Select RANGE 1-3")"; check "Select RANGE" "selected=3"
output="$(select_state --function "Select one.txt" --function "Select SIMILAR")"; check "Select SIMILAR" "selected=2"
output="$(select_state --function "Select one.txt" --function "Select SAVE" --function "Select NONE" --function "Select RESTORE")"; check "Select SAVE and RESTORE" "selected=1"
output="$(select_state --function "Select FIRST" --function "Select NEXT")"; check "Select FIRST then NEXT" "selected=1"
fi

if want "select-visibility"; then
output="$("$BIN" --script "$ROOT/scripts/ui-checks/select-visibility.js" --settle 0.3 2>/dev/null)"
echo "$output"
refute "no select visibility check fails" $'FAIL\t'
check "HIDESEL" $'ok\tselect: HIDESEL hides the selection'
check "SHOWHIDDEN" $'ok\tselect: SHOWHIDDEN reveals items hidden by Select'
check "HIDEUNSEL" $'ok\tselect: HIDEUNSEL leaves only the selection showing'
check "SHOWHIDDEN files" $'ok\tselect: SHOWHIDDEN=files reveals files but leaves folders hidden'
check "SHOWHIDDEN dirs" $'ok\tselect: SHOWHIDDEN=dirs reveals folder items'
check "HIDESEL pattern" $'ok\tselect: a pattern hides matching items'
check "HIDESEL dirs" $'ok\tselect: HIDESEL=dirs ignores files'
check "re-read reveals" $'ok\tselect: re-reading the folder reveals hidden items'
check "NONE clears" $'ok\tselect: NONE clears the selection'
check "RESELECT" $'ok\tselect: RESELECT restores what the last command deselected'
check "MAKEVISIBLE" $'ok\tselect: MAKEVISIBLE keeps the selection'
fi

if want "batch-inline-rename"; then
output="$("$BIN" --verify-batch-inline-rename --settle 0.3 2>/dev/null)"
echo "$output"
refute "no batch inline rename check fails" $'FAIL\t'
check "batch inline starts" $'ok\tbatch rename: starts with the first selected item'
check "batch inline first" $'ok\tbatch rename: the first name is committed'
check "batch inline advances" $'ok\tbatch rename: the editor advances to the next item'
check "batch inline all" $'ok\tbatch rename: every item is renamed in order'
check "batch inline ends" $'ok\tbatch rename: the run ends after the last item'
fi

if want "inline-rename-keys"; then
output="$("$BIN" --verify-inline-rename-keys --settle 0.3 2>/dev/null)"
echo "$output"
refute "no inline rename key check fails" $'FAIL\t'
check "inline keys stem" $'ok\tinline keys: the stem is selected first'
check "inline keys F2" $'ok\tinline keys: F2 selects the extension'
check "inline keys case" $'ok\tinline keys: Control-U upper-cases'
check "inline keys move" $'ok\tinline keys: Down moves the editor to the next file at once'
check "inline keys survives" $'ok\tinline keys: the editor survives the rename\'s reload'
check "inline keys borrow" $'ok\tinline keys: Control-Shift-Down copies the next file\'s name'
check "inline keys history" $'ok\tinline keys: Control-Up recalls the last typed name'
check "inline keys escape" $'ok\tinline keys: Escape leaves the other names alone'
check "inline keys command" $'ok\tinline keys: Rename INLINE=ext selects the extension'
fi

if want "settings-speed"; then
output="$("$BIN" --verify-settings-speed --settle 0.3 2>/dev/null)"
echo "$output"
refute "no settings speed check fails" $'FAIL\t'
check "settings unrelated fast" $'ok\ta setting that does not concern the listing applies at once'
check "settings listing prompt" $'ok\ta listing setting applies promptly'
fi

if want "checkbox-mode"; then
output="$("$BIN" --script "$ROOT/scripts/ui-checks/checkbox-mode.js" --settle 0.3 2>/dev/null)"
echo "$output"
refute "no checkbox mode check fails" $'FAIL\t'
check "checkbox enables" $'ok\tcheckbox: Set CHECKBOXMODE=on enables it'
check "checkbox visible" $'ok\tcheckbox: every row has a visible checkbox'
check "checkbox space" $'ok\tcheckbox: Space checks the selected row'
check "checkbox select all" $'ok\tcheckbox: Select All checks every item'
check "checkbox invert" $'ok\tcheckbox: Invert Selection changes the check states'
check "checkboxes to selection" $'ok\tcheckbox: Checkboxes to Selection selects the checked rows'
check "selection to checkboxes" $'ok\tcheckbox: Selection to Checkboxes copies the selection'
check "checkbox off clears" $'ok\tcheckbox: turning it off clears the checks'
check "checkbox off selects" $'ok\tcheckbox: turning it off selects the checked items'
check "checkbox hidden" $'ok\tcheckbox: the checkboxes disappear'
check "checkbox click" $'ok\tcheckbox: a checkbox click toggles it and sends its action'
check "checkbox toggle" $'ok\tcheckbox: CHECKBOXMODE=toggle enables it again'
check "checkbox before switch" $'ok\tcheckbox: the row is checked before switching views'
check "checkbox list" $'ok\tcheckbox: list mode also shows checkboxes'
check "checkbox list state" $'ok\tcheckbox: switching views keeps the checked state'
check "checkbox icons" $'ok\tcheckbox: icon mode also shows checkboxes'
check "checkbox icon state" $'ok\tcheckbox: icon mode keeps the checked state'
check "checkbox many" $'ok\tcheckbox: Space checks a large selection'
check "checkbox immediate" $'ok\tcheckbox: checking a multi-row selection is immediate'
fi

if want "popup-focus"; then
output="$("$BIN" --verify-popup-focus --settle 0.3 2>/dev/null)"
echo "$output"
refute "no popup focus check fails" $'FAIL\t'
check "select pattern focus" $'ok\tSelect by Pattern focuses its first input'
check "deselect pattern focus" $'ok\tDeselect by Pattern focuses its first input'
check "confirm focus" $'ok\tInteraction.confirm focuses a prompt input'
fi

if want "command-palette"; then
output="$("$BIN" --verify-command-palette --settle 0.3 2>/dev/null)"
echo "$output"
refute "no command palette check fails" $'FAIL\t'
check "palette menu" $'ok\tTools has a Command Palette command'
check "palette shortcut" $'ok\tCommand Palette uses Shift-Command-P'
check "palette indexed" $'ok\tthe palette indexes the whole menu'
check "palette file command" $'ok\ta file command is in the palette'
check "palette view command" $'ok\ta view command is in the palette'
check "palette submenu" $'ok\ta submenu command is in the palette'
check "palette pane command" $'ok\ta file-display-only command is in the palette'
check "palette excludes itself" $'ok\tthe palette does not list itself'
check "palette shows keys" $'ok\tthe palette shows the command key'
check "palette shows command key" $'ok\tthe palette shows a plain Command key'
check "palette fuzzy initials" $'ok\tfuzzy initials select New Folder'
check "palette path search" $'ok\tthe menu path is searchable too'
check "palette aliases" $'ok\tcommon alternate words reach the command'
check "palette no match" $'ok\ta query with no match shows no commands'
check "palette frequency" $'ok\tfrequently used commands rank ahead of equal matches'
check "palette empty frequency" $'ok\tan empty search starts with the most-used command'
check "palette dispatch" $'ok\ta palette command runs through the responder chain'
check "palette sheet" $'ok\tthe palette opens as a sheet'
check "palette focus" $'ok\tthe search field takes keyboard focus'
check "palette down scroll" $'ok\tholding Down keeps the highlight in view'
check "palette up scroll" $'ok\tholding Up keeps the highlight in view'
check "palette tag entry" $'ok\tthe palette finds the Red tag'
check "palette tag target" $'ok\tthe palette tags the file that was selected when it was chosen'
check "palette tag stays put" $'ok\ta key press while the palette closes does not retarget the tag'
check "palette tag keeps selection" $'ok\ttagging leaves the selection where it has moved to'
fi
}

suite_settings_and_menus() {
    begin_suite
    hkfix="$(mktemp -d)"
    echo x > "$hkfix/one.txt"
if want "rename-presets"; then
renfix="$(mktemp -d)"
echo x > "$renfix/one.txt"
output="$("$BIN" --js "await lister.activePane.go('$renfix')" --verify-rename-presets --settle 0.6 2>/dev/null)"
echo "$output"
check "preset loads" $'ok\tloading settings fills the dialog'
check "preset saved" $'ok\ta preset is saved by name'
check "preset reload" $'ok\ta saved preset loads back'
check "preset renames" $'ok\ta preset renames the selection without a dialog'
check "preset result" $'ok\tthe file has its new name'
check "preset history" $'ok\tthe rename is remembered as the last one'
fi

if want "evaluator-filter"; then
evalfix="$(mktemp -d)"
echo x > "$evalfix/one.txt"; echo y > "$evalfix/two.md"; mkdir "$evalfix/Alpha"
output="$("$BIN" --js "await lister.activePane.go('$evalfix')" --script "$ROOT/scripts/ui-checks/evaluator-filter.js" --settle 0.6 2>/dev/null)"
echo "$output"
check "eval filter" $'ok\tan = filter runs as an evaluator expression'
check "saved filter" $'ok\t?name applies a saved filter'
check "eval empty" $'ok\tan expression nothing matches shows nothing'
check "eval select" $'ok\tSelect FILTER with an expression selects the matches'
fi

if want "label-filters"; then
labelfix="$(mktemp -d)"
echo x > "$labelfix/fresh.txt"; echo y > "$labelfix/old.txt"
touch -t "$(date -v-10M +%Y%m%d%H%M.%S)" "$labelfix/fresh.txt"
touch -t 201501010000 "$labelfix/old.txt"
output="$("$BIN" --js "await lister.activePane.go('$labelfix')" --verify-label-filters --settle 0.6 2>/dev/null)"
echo "$output"
check "label off" $'ok\tno file is labelled while the Recent filter is off'
check "label save" $'ok\tswitching on a label filter saves it'
check "label recent" $'ok\ta recently modified file shows the Recent label'
check "label old" $'ok\tan older file is left alone'
check "label selected" $'ok\ta focused selection draws a labelled name in selected text, still bold'
check "label background" $'ok\ta background label tints the row'
check "label within" $'ok\tthe within interval can be edited'
check "label narrow" $'ok\tnarrowing the interval redraws the listing without the label'
check "label reset" $'ok\tswitching the filter off removes the label'
fi

if want "zoom"; then
zoomfix="$(mktemp -d)"
echo x > "$zoomfix/fresh.txt"
output="$("$BIN" --js "await lister.activePane.go('$zoomfix')" --script "$ROOT/scripts/ui-checks/zoom.js" --settle 0.6 2>/dev/null)"
echo "$output"
check "zoom keys" $'ok\tzoom is on ⌘= ⌘- ⌘0'
check "pattern keys" $'ok\tselect and deselect by pattern are on ⌥= ⌥-'
check "zoom in" $'ok\tzoom in steps the saved zoom'
check "zoom rows" $'ok\tzooming in makes rows taller'
check "zoom names" $'ok\tzooming in makes names larger'
check "zoom out" $'ok\tzoom out steps back'
check "zoom reset" $'ok\tactual size restores the standard rows'
fi

if want "paste-selection"; then
output="$(exclusive "$BIN" --verify-paste-selection --settle 0.3 2>/dev/null)"
echo "$output"
check "paste selects pasted files" $'ok\tpaste selection: the pasted files are selected'
fi

if want "folder-format"; then
formatfix="$(mktemp -d)"
mkdir -p "$formatfix/Saved/Deep" "$formatfix/Other" "$formatfix/Plain"
output="$("$BIN" --js "await lister.activePane.go('$formatfix')" --verify-folder-format --settle 0.6 2>/dev/null)"
echo "$output"
refute "no folder format check fails" $'FAIL\tformat:'
check "folder format key" $'ok\tformat: Folder Format is on ⌘J'
check "folder format off-screen" $'ok\tformat: the panel stays off-screen during tests'
check "folder format live" $'ok\tformat: choosing a view changes the pane at once'
check "folder format long path" $'ok\tformat: a long path truncates instead of widening the panel'
check "folder format columns" $'ok\tformat: ticking a column shows it'
check "folder format columns restore" $'ok\tformat: returning from a sub-folder restores the remembered columns'
check "folder format thumbnails" $'ok\tformat: ticking thumbnails changes this folder\'s rows'
check "folder format saved" $'ok\tformat: a sub-folder gets the saved format'
check "folder format default" $'ok\tformat: a folder with no format of its own uses the default'
check "folder format reset" $'ok\tformat: Reset to Default goes back to the default'
check "folder format closes" $'ok\tformat: ⌘J again closes the panel'
fi

if want "open-with"; then
openfix="$(mktemp -d)"
echo hi > "$openfix/note.txt"
mkdir -p "$openfix/Folder"
output="$("$BIN" --js "await lister.activePane.go('$openfix')" --verify-open-with --settle 0.6 2>/dev/null)"
echo "$output"
refute "no open with check fails" $'FAIL\topenWith:'
check "open with submenu" $'ok\topenWith: Open With is a submenu'
check "open with default first" $'ok\topenWith: the default app comes first'
check "open by default alternate" $'ok\topenWith: Option turns it into Open by Default With'
check "open by default icon" $'ok\topenWith: both titles keep the Open With icon'
check "open by default ticked" $'ok\topenWith: the current default is ticked'
fi

if want "form-tabbing"; then
output="$("$BIN" --verify-form-tabbing --settle 0.3 2>/dev/null)"
echo "$output"
refute "no form tabbing check fails" $'FAIL\t'
check "Full Disk Access settings link" $'ok\tFull Disk Access opens the Privacy settings pane'
check "Find to Replace tabbing" $'ok\tfindReplace: Tab moves from Find to Replace'
check "Replace to Find reverse tabbing" $'ok\tfindReplace: Shift-Tab moves from Replace to Find'
check "Settings reverse tabbing" $'ok\tSettings General: Shift-Tab reaches every visible keyboard control'
check "attributes tabbing" $'ok\tAttributes: Tab reaches every visible keyboard control'
check "Find Files tabbing" $'ok\tFind Files: Tab reaches every visible keyboard control'
check "conflict dialog tabbing" $'ok\tConflict: Tab reaches every visible keyboard control'
check "conflict name focused" $'ok\tConflict: the name field starts focused with the incoming name'
check "conflict locations" $'ok\tConflict: both locations are shown'
check "conflict newer and larger" $'ok\tConflict: the newer and larger item are marked'
check "conflict previews" $'ok\tConflict: both previews are large and can take focus for Quick Look'
check "conflict safe default" $'ok\tConflict: Return keeps both rather than replacing'
check "conflict rename button" $'ok\tConflict: editing the name turns Replace into Copy as New Name'
check "conflict apply to all" $'ok\tConflict: a clicked choice can apply to the remaining conflicts'
check "Synchronize reverse tabbing" $'ok\tSynchronize: Shift-Tab reaches every visible keyboard control'
fi

if want "context-menus"; then
output="$(exclusive "$BIN" --verify-context-menus --settle 0.6 2>/dev/null)"
echo "$output"
refute "no context menu check fails" $'FAIL\t'
check "details item menu" $'ok\tdetails: multi-selection menu has batch actions and icons'
check "icons item menu" $'ok\ticons: unselected right-click targets only that file'
check "columns archive menu" $'ok\tcolumns: archive context offers extraction'
fi

if want "locked-tabs"; then
output="$("$BIN" --verify-locked-tabs --settle 0.6 2>/dev/null)"
echo "$output"
refute "no locked tab check fails" $'FAIL\t'
check "locked navigation" $'ok\tlocked navigation opens an unlocked tab'
check "reuse unlocked tabs" $'ok\treuse lock navigates in an existing unlocked tab'
check "tab home" $'ok\tclicking the active allow-changes tab restores its home'
check "background context submenus" $'ok\tbackground context menu offers View and Sort By submenus'
check "locked tabs resist close commands" $'ok\tLocked blocks keyboard and tab close commands'
check "unlocking enables close" $'ok\tunlocking enables Close Tab'
fi

if want "trash-undo"; then
output="$("$BIN" --verify-trash-undo --settle 0.6 2>/dev/null)"
echo "$output"
refute "no Trash undo check fails" $'FAIL\t'
check "Trash skips confirmation" $'ok\tTrash does not ask for confirmation'
check "quick Trash does not flash progress" $'ok\tcompleted quick Trash never flashes the jobs bar'
check "operation toast" $'ok\ta key that asks for a toast shows one when its operation finishes'
check "Trash undo restores contents" $'ok\tUndo restores every trashed file and its contents'
check "Trash redo" $'ok\tRedo moves the restored files back to Trash'
check "Trash undo after redo" $'ok\tUndo works again after Redo'
check "permanent delete confirms" $'ok\tpermanent deletion still asks for confirmation'
check "rename undo" $'ok\tUndo restores a renamed file\x27s old name'
check "rename redo" $'ok\tRedo reapplies a rename'
check "sequential file undo" $'ok\tsequential Undo reaches the preceding rename'
check "batch rename undo" $'ok\tone Undo restores an entire batch rename'
check "batch rename redo" $'ok\tRedo reapplies an entire batch rename'
fi

if want "focus-outline"; then
output="$("$BIN" --js "await lister.activePane.go('$hkfix')" --verify-focus-outline --settle 0.6 2>/dev/null)"
echo "$output"
refute "no focus outline check fails" $'FAIL\t'
check "outline follows focus" $'ok\tthe outline moves to the other pane (switch 3)'
check "outline on click" $'ok\tclicking the right pane outlines it'
check "source stays local to window" $'ok\tanother window keeps this window\x27s source pane'
check "outline stays local to window" $'ok\tswitching back preserves the other window\x27s outline'
check "single pane fills width" $'ok\tthe single pane fills the available width'
check "single pane removes divider" $'ok\tsingle pane removes the middle divider from the layout'
check "single left pane removes divider" $'ok\tsingle left pane also removes the middle divider'
check "dual pane restores divider" $'ok\tdual pane restores the middle divider'
check "single pane has no hidden destination" $'ok\tsingle pane has no hidden transfer destination'
check "dual pane remembers paths" $'ok\tremember restores both pane paths'
check "dual pane default folder" $'ok\tdual display opens the current folder by default'
fi

if want "hotkeys"; then
output="$("$BIN" --js "await lister.activePane.go('$hkfix')" --verify-hotkeys --settle 0.6 2>/dev/null)"
echo "$output"
refute "no hotkey check fails" $'FAIL\t'
check "hotkey registry" $'ok\tNew Folder has ⇧⌘N from its menu and F7 as an extra'
check "hotkey windows excluded" $'ok\topen windows are not listed as hotkey commands'
check "hotkey rebind bare" $'ok\tpressing the new key in the file display runs it'
check "hotkey rebind menu" $'ok\ta modified key becomes the menu key'
check "hotkey disabled" $'ok\ta disabled key is switched off'
check "hotkey conflict" $'ok\ttwo commands on one key are reported'
check "hotkey reserved" $'ok\ta system key cannot be taken'
check "hotkey conflicts list" $'ok\tthe Conflicts category lists both sides'
check "hotkey extra keys named" $'ok\ta command\'s extra keys still name it'
check "hotkey keys grouped" $'ok\ta command\'s keys share one shade'
check "hotkey esc label" $'ok\tEscape is shown as Esc'
check "hotkey toast default" $'ok\tkey toasts are off by default'
check "hotkey toast per key" $'ok\ta key\'s toast can be switched on'
check "hotkey toast saved" $'ok\tthe key remembers its toast'
check "hotkey toast key match" $'ok\tF6 asks for a toast'
check "hotkey toast other key" $'ok\tanother key does not'
check "hotkey toast other pane" $'ok\ta move to the other pane names it in the toast'
check "hotkey toast singular" $'ok\tthe toast counts one item in the singular'
fi

if want "settings"; then
output="$("$BIN" --js "await lister.activePane.go('$hkfix')" --verify-settings --settle 0.6 2>/dev/null)"
echo "$output"
refute "no settings check fails" $'FAIL\t'
check "settings off-screen" $'ok\tSettings stays off-screen during tests'
check "settings sidebar and page" $'ok\tSettings shows the sidebar beside its page'
check "settings sidebar labels" $'ok\tSettings sidebar labels fit with Workspaces selected'
check "settings stable size" $'ok\tSettings sidebar opens Toolbars without resizing'
check "settings resized size" $'ok\tSettings keeps the resized window on page 8'
check "settings save at once" $'ok\ta checkbox is saved as soon as it is clicked'
check "settings reach panes" $'ok\tand reaches the open panes'
check "settings favourites add" $'ok\tfavourites: Add appends folders once each'
check "settings favourites rename" $'ok\tfavourites: a favourite can be renamed'
check "settings favourites sidebar name" $'ok\tfavourites: the sidebar shows the given name'
check "settings favourites sort" $'ok\tfavourites: Sort orders by the shown name'
check "settings favourites move" $'ok\tfavourites: rows can be moved'
check "settings favourites move down" $'ok\tfavourites: Move Down moves the selected row'
check "settings favourites move up" $'ok\tfavourites: Move Up moves it back'
check "settings favourites change folder" $'ok\tfavourites: changing the folder keeps the name'
check "settings favourites auto sort" $'ok\tfavourites: new ones are sorted when that is on'
check "settings cmd-w" $'ok\t⌘W closes Settings'
check "settings esc" $'ok\tEsc closes Settings'
fi

if want "settings-layout"; then
output="$("$BIN" --js "await lister.activePane.go('$hkfix')" --shoot-settings "$(mktemp -d)/s" --settle 0.6 2>/dev/null)"
echo "$output"
check "settings pages do not clip" $'settings\tgeneral'
refute "settings controls fit" $'  clip\t'
fi
}

suite_operations_and_remote() {
    begin_suite

if want "tags"; then
tagfix="$(mktemp -d)"
echo x > "$tagfix/one.txt"
output="$("$BIN" --js "await lister.activePane.go('$tagfix')" --verify-tags --settle 0.6 2>/dev/null)"
echo "$output"
check "tag set" $'ok\tthe Tags menu tags the selection'
check "tag selected" $'ok\tthe file stays selected after tagging'
check "tag menu" $'ok\tthe context menu offers coloured tags'
check "tag toggle" $'ok\tchoosing a tag the file has removes it'
check "tag several" $'ok\tseveral tags can be set at once'
check "tag clear" $'ok\tClear Tags removes them all'
fi

if want "attributes"; then
attrfix="$(mktemp -d)"
echo x > "$attrfix/one.txt"
output="$("$BIN" --js "await lister.activePane.go('$attrfix')" --verify-attributes --settle 0.6 2>/dev/null)"
echo "$output"
check "attr hides" $'ok\tSetAttr on the selection hides the file'
check "attr comment" $'ok\tSetAttr sets the description'
check "attr dialog flags" $'ok\tthe dialog turns checked attributes on and cleared ones off'
check "attr dialog comment" $'ok\tthe dialog\'s description becomes the request\'s'
check "attr dialog time" $'ok\ta ticked timestamp is part of the request'
check "attr dialog untick" $'ok\tan unticked timestamp is left alone'
check "attr applied" $'ok\tthe dialog\'s request is applied'
fi

if want "sync"; then
syncfix="$(mktemp -d)"
output="$("$BIN" --js "await lister.activePane.go('$syncfix')" --verify-sync --settle 0.6 2>/dev/null)"
echo "$output"
check "sync opens" $'ok\tTools ▸ Synchronize opens the panel'
check "sync compare" $'ok\tcomparing finds what has to change'
check "sync summary" $'ok\tthe summary says what will happen'
check "sync copies" $'ok\tsynchronizing copies the files'
check "sync deletes" $'ok\tsynchronizing deletes extras when asked'
check "sync again" $'ok\ta second comparison finds nothing to do'
fi

if want "jobs"; then
jobfix="$(mktemp -d)"
echo x > "$jobfix/one.txt"; echo y > "$jobfix/two.txt"
output="$("$BIN" --js "await lister.activePane.go('$jobfix')" --verify-jobs --settle 0.6 2>/dev/null)"
echo "$output"
check "job waits" $'ok\ta second job waits behind the running one'
check "jobs bar" $'ok\tthe jobs bar collapses waiting jobs'
check "jobs expanded" $'ok\tthe expanded queue lists waiting jobs'
check "jobs scrolling" $'ok\ta long expanded queue scrolls'
check "jobs speed" $'ok\ttransfer speed uses transferred bytes'
check "jobs paused speed" $'ok\ta paused job has no speed'
check "waiting cancellation toast" $'ok\tcancelling a waiting job shows a toast'
check "running cancellation toast" $'ok\tcancelling a running job shows a toast'
check "partial cancellation toast" $'ok\ta cancellation toast reports completed items'
check "cancellation logged" $'ok\tcancellation is recorded in the debug log'
check "suppressed errors logged" $'ok\tsuppressed operation errors are recorded in the debug log'
check "active job items" $'ok\texpanded active job lists its selected items'
check "item outcome states" $'ok\tjob item states distinguish skipped and failed'
check "item active state" $'ok\tjob item states identify the active file'
check "item done state" $'ok\tjob item states show completed files'
check "item progress bar" $'ok\tthe active file shows its own progress bar, waiting files none'
check "item bar cleared" $'ok\tfinished files drop their progress bar'
check "paused hands on" $'ok\tpausing a copy lets the next copy in its queue run'
check "delete skips queue" $'ok\tdeleting runs at once while a copy is paused'
check "held files wait" $'ok\tdeleting a paused copy\'s source waits for that copy, with no Run Now'
check "held files released" $'ok\tthe waiting delete runs once the copy finishes'
check "held copy intact" $'ok\tthe copy completed before its source was deleted'
check "run now" $'ok\tRun Now starts a waiting job ahead of its queue'
check "run now finishes" $'ok\ta job started with Run Now finishes'
check "waiting job items" $'ok\twaiting jobs can show their selected items'
check "job cancel" $'ok\ta waiting job can be cancelled'
check "jobs bar hides" $'ok\tthe bar hides when the queue is empty'
check "job done" $'ok\tthe running job finished'
check "job cancelled copies nothing" $'ok\tthe cancelled job copied nothing'
check "job pauses" $'ok\ta job can be paused'
check "jobs bar paused" $'ok\tthe jobs bar says the job is paused'
check "ghost listed" $'ok\tan item being copied shows in the destination before it exists'
check "ghost drawn" $'ok\tthe ghosts are drawn dimmed with their progress'
check "job resumes" $'ok\ta resumed job finishes'
check "ghost becomes real" $'ok\tthe ghost becomes the real item'
fi

# Remote folders: a private sshd on localhost, signed in with a throwaway key.
if want "remote"; then
remfix="$(mktemp -d)"
mkdir -p "$remfix/keys" "$remfix/served/inner" "$remfix/local"
echo r > "$remfix/served/remote.txt"; echo d > "$remfix/served/inner/deep.txt"; echo u > "$remfix/local/up.txt"
ssh-keygen -q -t ed25519 -N "" -f "$remfix/keys/host"
ssh-keygen -q -t ed25519 -N "" -f "$remfix/keys/client"
cp "$remfix/keys/client.pub" "$remfix/keys/authorized_keys"
sshport=$((23000 + RANDOM % 2000))
cat > "$remfix/keys/sshd_config" <<EOF
Port $sshport
ListenAddress 127.0.0.1
HostKey $remfix/keys/host
AuthorizedKeysFile $remfix/keys/authorized_keys
UsePAM no
StrictModes no
PasswordAuthentication no
PidFile $remfix/keys/pid
Subsystem sftp /usr/libexec/sftp-server
EOF
/usr/sbin/sshd -D -f "$remfix/keys/sshd_config" 2>/dev/null &
sshd_pid=$!
sleep 0.7
output="$(LISTER_TEST_SFTP_PORT=$sshport LISTER_TEST_SFTP_KEY="$remfix/keys/client" LISTER_TEST_SFTP_DIR="$remfix/served" \
    "$BIN" --js "await lister.activePane.go('$remfix/local')" --verify-remote --settle 0.6 2>/dev/null)" || true
kill "$sshd_pid" 2>/dev/null || true
rm -rf "$remfix"
echo "$output"
check "connect dialog focus" $'ok\tthe Connect to Server dialog starts in the server field'
check "connect sftp options" $'ok\tSFTP offers a sign-in method'
check "connect key file" $'ok\tpublic key sign-in asks for a key file'
check "connect smb options" $'ok\tSMB hides the SSH sign-in options'
check "connect typed address" $'ok\ta full address typed as the server is understood'
check "connect pasted address" $'ok\ta pasted address fills in the form'
check "connect pasted file link" $'ok\ta pasted link to a file opens its folder'
check "connect webdav http/https" $'ok\tone WebDAV option covers HTTP and HTTPS'
check "connect davs in pane" $'ok\tdavs:// is WebDAV browsed in the pane, not mounted'
check "connect dav plain" $'ok\tdav:// is plain HTTP, and its password can be remembered'
check "mount schemes" $'ok\tonly https:// and http:// WebDAV addresses are mounted'
check "server context menu" $'ok\ta server\'s context menu leaves out what cannot work there'
check "restore saved folders" $'ok\ta vanished saved folder opens home, a saved server folder keeps its address'
check "smb subfolder" $'ok\tSMB opens the share, then the folder inside it'
check "recent server removed" $'ok\ta recent server can be removed'
check "recent servers cleared" $'ok\trecent servers can be cleared'
check "unmount other" $'ok\tunmounting another volume leaves the pane alone'
check "unmount goes home" $'ok\ta pane on an unmounted volume goes home'
check "sftp refused" $'ok\ta refused sign-in is reported and the pane stays put'
check "sftp go" $'ok\tGo opens a folder on an SFTP server'
check "sftp sidebar" $'ok\ta connected server shows in the sidebar'
check "sftp folders" $'ok\tremote folders are listed as folders'
check "sftp folder icon" $'ok\tremote folders get the folder icon'
check "sftp path bar" $'ok\tthe path bar starts at the server'
check "sftp upload" $'ok\ta file copied to the server shows in its listing'
check "sftp download" $'ok\ta remote folder copies down with its contents'
check "sftp delete" $'ok\tdeleting on the server removes the item'
check "sftp up" $'ok\tgoing up stays on the server'
check "sftp disconnect" $'ok\tdisconnecting returns to a local folder'
check "sftp sidebar gone" $'ok\ta disconnected server leaves the sidebar'
fi

if want "archives"; then
arcfix="$(mktemp -d)"
mkdir -p "$arcfix/src/sub"; echo a > "$arcfix/src/inside.txt"; echo b > "$arcfix/src/sub/deep.txt"
(cd "$arcfix/src" && bsdtar -a -cf ../test.zip inside.txt sub); rm -rf "$arcfix/src"
output="$("$BIN" --js "await lister.activePane.go('$arcfix')" --verify-archives --settle 0.6 2>/dev/null)"
echo "$output"
check "archive lists" $'ok\tan archive lists its contents like a folder'
check "archive path" $'ok\tthe path shown is the archive\'s own'
check "archive folder" $'ok\ta folder inside the archive opens'
check "archive up" $'ok\tgoing up from an archive\'s top returns to its folder with the archive selected'
check "archive resolve" $'ok\ta path through the archive resolves'
check "archive extract" $'ok\tExtract Here unpacks into a folder named after the archive'
check "archive add" $'ok\tAdd to Archive creates the archive beside the files'
check "archive add opens" $'ok\tthe new archive opens and holds the folder'
check "archive broken" $'ok\ta broken archive reports why and stays put'
fi

if want "grouping"; then
grpfix="$(mktemp -d)"
mkdir -p "$grpfix/Alpha" "$grpfix/Beta"; echo x > "$grpfix/Alpha/inner.txt"; echo x > "$grpfix/one.txt"; echo x > "$grpfix/two.txt"; echo x > "$grpfix/a.md"
output="$("$BIN" --js "await lister.activePane.go('$grpfix')" --verify-grouping --settle 0.6 2>/dev/null)"
echo "$output"
check "group makes groups" $'ok\tgrouping by extension makes groups'
check "group headers" $'ok\teach group adds a header row'
check "group header unselectable" $'ok\ta header row does not count as selected'
check "group select all" $'ok\tselect all selects items, not headers'
check "group collapse" $'ok\tcollapsing hides the items'
check "group expand" $'ok\texpanding shows them again'
check "group reverse" $'ok\tchoosing the same column reverses the groups'
check "group off" $'ok\tno grouping restores the plain list'
check "expand folder" $'ok\texpanding a folder lists its contents beneath it'
check "expand position" $'ok\tthe contents sit right under the folder'
check "collapse folder" $'ok\tcollapsing a folder hides its contents'
check "arrow expand" $'ok\tRight opens the selected folder'
check "arrow leaves" $'ok\tRight on an open folder is left for other uses'
check "arrow parent" $'ok\tLeft on an item inside selects its folder'
check "arrow collapse" $'ok\tLeft on an open folder closes it'
fi

if want "clipboard"; then
clipfix="$(mktemp -d)"
mkdir -p "$clipfix/Alpha"; echo x > "$clipfix/one.txt"; echo y > "$clipfix/two.txt"
output="$(exclusive "$BIN" --js "await lister.activePane.go('$clipfix')" --verify-clipboard --settle 0.6 2>/dev/null)"
echo "$output"
check "copy not cut" $'ok\tcopy does not mark files as cut'
check "paste copy renames" $'ok\tpasting a copy into its own folder gets a new name'
check "cut marks" $'ok\tcut marks the file as waiting to move'
check "cut leaves" $'ok\tcut leaves the file where it is'
check "paste moves" $'ok\tpaste moves the cut file'
check "cut clears" $'ok\tthe cut mark clears after the move'
check "copy cancels cut" $'ok\tcopying something else cancels a pending cut'
check "copy webdav https" $'ok\tcopying a WebDAV file puts its https address on the pasteboard, without the password'
check "paste webdav item" $'ok\tLister pastes a server item from its own copy as the server item'
check "copy replaces webdav" $'ok\tcopying local files after a server item replaces it'
fi
}

suite_views_and_find() {
    begin_suite
if want "columns"; then
output="$("$BIN" --js "await lister.activePane.go('$fixture')" --verify-columns --settle 0.6 2>/dev/null)"
echo "$output"
check "divider found" $'ok\tthe divider after a column is found under the pointer'
check "divider fits column" $'ok\tdouble-clicking the divider shrinks a roomy column to its contents'
check "other columns" $'ok\tother columns are left alone'
check "relsize files" $'ok\trelative size bars scale files against the largest file'
check "relsize folders" $'ok\trelative size bars scale folders against the largest folder'
check "relsize unsized" $'ok\ta folder without a size has no bar'
check "relsize combined" $'ok\trelative size bars can scale files and folders together'
check "relsize behind size" $'ok\tthe graph can be drawn behind the Size column'
check "relsize redraw" $'ok\tan unchanged row redraws when the largest file changes'
check "relsize cells preserved" $'ok\trescaling graphs preserves visible cells'
check "relsize removal" $'ok\tremoving the largest file rescales the graph'
check "relsize rename" $'ok\trenaming a file leaves unrelated graphs intact'
check "folder editor preserved" $'ok\tfolder size updates preserve the new folder editor and its text'
check "relsize behind off" $'ok\tthe Size column is plain with the option off'
check "everything keeps selection" $'ok\tShow Everything keeps the selection'
check "inline details New Folder creates the folder at once" $'ok\tdetails: New Folder creates the folder at once'
check "inline details the new folder's name is being edited in place" $'ok\tdetails: the new folder\'s name is being edited in place'
check "inline details Return renames it" $'ok\tdetails: Return renames it'
check "inline icons New Folder creates the folder at once" $'ok\ticons: New Folder creates the folder at once'
check "inline icons the new folder's name is being edited in place" $'ok\ticons: the new folder\'s name is being edited in place'
check "inline icons Return renames it" $'ok\ticons: Return renames it'
check "inline details selected" $'ok\tdetails: the renamed folder stays selected'
check "inline icons selected" $'ok\ticons: the renamed folder stays selected'
check "inline taken" $'ok\ta name that is taken is refused'
check "inline retry" $'ok\tthe name stays in the field for another try'
check "columns start" $'ok\tcolumn view starts with one column'
check "image thumbnail" $'ok\tan image file gets a content thumbnail for the preview'
check "columns folder" $'ok\tselecting a folder opens its column'
check "columns preview" $'ok\tselecting a file shows a preview'
check "columns active column" $'ok\tindex-based commands act on the column being worked in'
check "columns single preview" $'ok\tpicking one file after another leaves a single preview'
check "columns replace" $'ok\tselecting another folder replaces the columns after it'
check "toolbar view" $'ok\tthe toolbar view buttons change the view'
check "format restored" $'ok\treturning to a folder restores its remembered view'
check "format lock" $'ok\tthe format lock stops the format changing on navigation'
fi

if want "find-files"; then
output="$("$BIN" --js "await lister.activePane.go('$fixture')" --verify-find-files --settle 0.6 2>/dev/null)"
echo "$output"
check "find files opens its panel" $'ok\tFind Files opens its panel'
check "find files toggles closed" $'ok\tFind Files again closes its panel'
check "find files reopens" $'ok\tFind Files a third time reopens it'
check "find inputs share a margin" $'ok\tinputs run to the same right margin'
check "find inputs stay anchored" $'ok\tinputs stay anchored when the window is resized'
check "find panel docked" $'ok\tthe panel is docked below the panes, full width'
check "find panel shrinks" $'ok\tshrinking leaves only the title bar'
check "find panel expands" $'ok\texpanding restores the panel'
check "find files recurses" $'ok\tthe search finds files in subfolders'
check "find results shown" $'ok\tthe results replace the folder listing'
check "find results listed" $'ok\tthe pane lists the results'
check "find results leave" $'ok\tnavigating away leaves the results'
check "find path bar says so" $'ok\tthe path bar says the pane shows Find Results'
check "find path bar recovers" $'ok\tthe path bar goes back to the folder path'
check "find with spotlight" $'ok\ta Spotlight search finds indexed items'
fi

if want "find"; then
output="$("$BIN" --js "await lister.activePane.go('$fixture')" --verify-find --settle 0.6 2>/dev/null)"
echo "$output"
check "a colon opens the bar" $'ok\ta colon opens the bar'
check "the listing clears the bar" $'ok\tthe listing stops above the open bar'
check "the listing recovers the space" $'ok\tthe listing takes the space back when the bar closes'
check "select mode previews" $'ok\tselect mode previews matches without disturbing the selection'
check "preview edge" $'ok\tthe preview is drawn only on matching rows'
check "return applies preview" $'ok\tReturn applies the previewed selection'
check "tilde inverts" $'ok\ta tilde previews what does not match and keeps the old selection'
check "escape restores" $'ok\tEscape leaves the earlier selection untouched'
check "range mode" $'ok\trange mode previews by index'
check "range applies" $'ok\trange mode applies the previewed rows'
check "find mode" $'ok\tFind selects one match and only highlights the others'
check "find moves" $'ok\ttyping moves the selection to the first match'
check "find applies" $'ok\tReturn leaves the selection on the match'
check "find escape" $'ok\tEscape in Find mode also leaves the selection on the match'
check "fayt escape from files" $'ok\tEscape in the files closes a find whose field lost focus'
check "fayt escape keeps selection" $'ok\tEscape in the files leaves the earlier selection untouched'
check "fayt escape passes through" $'ok\tEscape with no bar open is left to the file display'
check "fayt bar click keeps open" $'ok\tclicking the find bar itself keeps it open'
check "fayt click closes" $'ok\tclicking in the files closes the find bar'
check "fayt click recovers space" $'ok\tthe listing takes the space back after a click'
check "shift adds" $'ok\tShift-Return adds the preview to the selection'
check "option-shift removes" $'ok\tOption-Shift-Return removes the preview from the selection'
check "fayt expression" $'ok\tcolon-equals previews an expression\'s matches'
check "fayt expression error" $'ok\ta broken expression shows its error and keeps the last good preview'
check "fayt name not expression" $'ok\ta plain word after the colon is still a name search'
check "fayt expression invert" $'ok\tcolon-tilde-equals previews the rest'
check "fayt expression applies" $'ok\tReturn selects an expression\'s matches'
check "fayt appearance" $'ok\tthe find bar follows a dark to light appearance change'
fi

if want "scroll-anchor"; then
output="$("$BIN" --js "await lister.activePane.go('$fixture')" --verify-scroll-anchor --settle 0.3 2>/dev/null)"
echo "$output"
for view in details list icons; do
  check "scroll anchor $view" $'ok\t'"$view: new files keep the selected item in place on screen"
  check "scroll anchor multi $view" $'ok\t'"$view: files arriving between selected items do not move the list"
done
fi

if want "quicklook"; then
output="$("$BIN" --js "await lister.activePane.go('$fixture')" --verify-quicklook --settle 0.6 2>/dev/null)"
echo "$output"
check "quick look accepts the panel" $'ok\tthe window controller accepts control of the Quick Look panel'
check "quick look previews the selection" $'ok\tQuick Look previews every selected item'
check "quick look items are the files" $'ok\tQuick Look items are the selected files, in order'
check "quick look has no item past the end" $'ok\tasking past the end gives no item'
check "quick look needs a selection" $'ok\tnothing is previewed with nothing selected'
check "quick look keeps an unchanged selection" $'ok\tan unchanged selection does not reload Quick Look'
check "quick look follows a new selection" $'ok\ta different selection reloads Quick Look'
fi

if want "filter"; then
output="$(exclusive "$BIN" --js "await lister.activePane.go('$fixture')" --verify-filter --settle 0.6 2>/dev/null)"
echo "$output"
check "filter accepts native clipboard shortcuts" $'ok\tCommand-V pastes and updates the filter'
check "Command-Delete clears the filter" $'ok\tCommand-Delete clears the entire filter from mid-text'
check "clearing can be undone" $'ok\tCommand-Z undoes clearing the filter'
check "file shortcuts do not consume text edits" $'ok\tthe trash menu shortcut edits the filter instead of files'
check "escape clears the filter" $'ok\tEscape clears the filter'
check "escape returns focus" $'ok\tEscape hands focus back to the file display'
fi

if want "thumbnails"; then
output="$("$BIN" --verify-thumbnails --settle 0.3 2>/dev/null)"
echo "$output"
refute "no thumbnails checks fail" $'FAIL\t'
check "thumbnails view" $'ok\tthumbnails: View ▸ Thumbnails switches the view'
check "thumbnails are large" $'ok\tthumbnails: pictures are much larger than icons'
check "larger thumbnails" $'ok\tthumbnails: Larger Thumbnails steps the size up'
check "smaller thumbnails" $'ok\tthumbnails: Smaller Thumbnails steps the size down'
check "icons keep their size" $'ok\tthumbnails: Icons keeps its own size'
check "Set VIEW=Thumbnails" $'ok\tthumbnails: Set VIEW=Thumbnails selects the view'
check "mislabelled images get thumbnails" $'ok\tthumbnails: an image with the wrong extension still gets a picture'
check "thumbnails toolbar button" $'ok\tthumbnails: the toolbar has a Thumbnails button'
check "Right wraps to the next row" $'ok\tthumbnails: Right at the end of a row moves to the next row'
check "Left wraps to the previous row" $'ok\tthumbnails: Left at the start of a row moves to the previous row'
check "Shift-Right extends across rows" $'ok\tthumbnails: Shift-Right extends across the row break'
check "wrapping can be turned off" $'ok\tthumbnails: with wrapping off, Right stops at the row\'s edge'
fi

if want "links"; then
output="$("$BIN" --script "$ROOT/scripts/ui-checks/links.js" --settle 0.3 2>/dev/null)"
echo "$output"
refute "no link checks fail" $'FAIL\t'
check "make alias beside" $'ok\tlinks: Make Alias puts a Finder alias beside the file'
check "make symlink beside" $'ok\tlinks: Make Symbolic Link puts a link beside the file'
check "make alias in other pane" $'ok\tlinks: Make Alias in Other Pane makes the alias in the destination'
check "make symlink in other pane" $'ok\tlinks: Make Symbolic Link in Other Pane keeps the original\'s name'
check "Copy MAKELINK" $'ok\tlinks: Copy MAKELINK links into the destination'
check "show original" $'ok\tlinks: Show Original selects the original'
fi
}

suite_drag_and_refresh() {
    begin_suite
if want "drag-drop"; then
output="$(exclusive "$BIN" --js "await lister.activePane.go('$fixture')" --verify-drag-drop --settle 0.6 2>/dev/null)"
echo "$output"
refute "no drag checks fail" $'FAIL\t'
check "same-volume drags move" $'ok\tdrag: same-volume drags move by default'
check "cross-volume drags copy" $'ok\tdrag: cross-volume drags copy by default'
check "Option drag copies" $'ok\tdrag: Option forces a copy'
check "Command drag moves" $'ok\tdrag: Command forces a move'
check "Command-Option drag aliases" $'ok\tdrag: Command-Option creates an alias'
check "every view is a drop target" $'ok\tdrag: every listing mode is a drop target'
check "list drags out" $'ok\tdrag: list view drags a file URL out'
check "folder rows take drops" $'ok\tdrag: list view targets the folder under the pointer'
check "modifier keeps feedback" $'ok\tdrag: a local drag keeps its feedback when AppKit narrows the mask'
check "dropping into a folder" $'ok\tdrag: dropping on a folder row moves the file into it'
check "brief hover stays put" $'ok\tdrag: a brief hover does not spring-load a folder'
check "spring-loaded folders" $'ok\tdrag: hovering over a folder opens it after the spring-load delay'
check "details drags out" $'ok\tdrag: details view drags a file URL out'
check "icons drag out" $'ok\tdrag: icon view drags a file URL out'
check "columns drag out" $'ok\tdrag: column view drags a file URL out'
check "drops across panes" $'ok\tdrag: a file moves across panes'
check "alias drop" $'ok\tdrag: Command-Option creates an alias at the drop target'
check "breadcrumb targets parent" $'ok\tdrag: a parent breadcrumb accepts drops into that folder'
check "drag out of a folder" $'ok\tdrag: a breadcrumb drop moves a file out of a folder'
check "tabs show a move cursor" $'ok\tdrag: a tab shows a move cursor over the other strip'
check "tabs accept tab drops" $'ok\tdrag: dropping a tab on the other strip moves it'
check "moved tabs keep their folder" $'ok\tdrag: a moved tab keeps its folder'
check "source pane keeps a neighbour" $'ok\tdrag: the source pane falls back to its neighbour'
check "moved tab becomes selected" $'ok\tdrag: the moved tab is selected in the destination pane'
check "tabs show a file move cursor" $'ok\tdrag: files show a move cursor over a tab'
check "tabs accept files" $'ok\tdrag: a tab accepts files'
check "files drop into tab folders" $'ok\tdrag: files dropped on a tab move into its folder'
check "file drop keeps the tab" $'ok\tdrag: dropping files leaves the selected tab alone'
check "tabs can be hovered" $'ok\tdrag: files can hover a tab'
check "brief tab hover stays put" $'ok\tdrag: a brief tab hover does not switch'
check "tab spring can be cancelled" $'ok\tdrag: leaving a tab cancels the spring'
check "tabs can be waited on" $'ok\tdrag: files can wait over a tab'
check "tab springs into view" $'ok\tdrag: hovering over a tab springs to it'
check "tabs can be reordered" $'ok\tdrag: a tab can be repositioned in its own strip'
check "tab reorder is accepted" $'ok\tdrag: reordering a tab is accepted'
check "reorder keeps the folder" $'ok\tdrag: tabs reorder without changing the selected folder'
check "folders open as tabs" $'ok\tdrag: folders open in order as tabs in the destination pane and files are ignored'
check "folder tab drop leaves items in place" $'ok\tdrag: opening folders as tabs does not move the dragged items'
fi

if want "render-updates"; then
output="$("$BIN" --verify-render-updates --settle 0.3 2>/dev/null)"
echo "$output"
refute "no render update checks fail" $'FAIL\t'
check "same-identity metadata repaint" $'ok\trender: same identities repaint changed metadata'
check "removed row translation" $'ok\trender: separate removals translate surviving rows'
check "inserted row translation" $'ok\trender: separate insertions translate surviving rows'
check "mixed row translation" $'ok\trender: mixed edits translate surviving rows'
check "reordered row repaint" $'ok\trender: reordering repaints rows'
check "duplicate row repaint" $'ok\trender: duplicate metadata repaint'
check "empty row insertion" $'ok\trender: insertion into empty listing'
fi

if want "external-refresh"; then
output="$("$BIN" --verify-external-refresh --settle 0.6 2>/dev/null)"
echo "$output"
refute "no external refresh checks fail" $'FAIL\t'
check "pane watches its folder" $'ok\trefresh: the pane watches the folder it shows'
check "external addition appears" $'ok\trefresh: a file added by another process appears without Refresh'
check "addition keeps selection" $'ok\trefresh: an external addition keeps the selection'
check "addition reuses cell" $'ok\trefresh: inserting before a visible file keeps its cell'
check "navigation clears old rows" $'ok\trefresh: navigation clears the old folder before the new read finishes'
check "external rename appears" $'ok\trefresh: an external rename is reflected'
check "rename keeps selection" $'ok\trefresh: an external rename keeps the selection'
check "external removal appears" $'ok\trefresh: an external removal disappears'
check "removal keeps selection" $'ok\trefresh: an external removal keeps the selection'
check "find refreshes" $'ok\trefresh: external changes appear while find-as-you-type is open'
check "find keeps typed text" $'ok\trefresh: an external change keeps the find text'
check "find recomputes preview" $'ok\trefresh: the find preview is recomputed against the new listing'
check "find keeps new file" $'ok\trefresh: the added file stays after find closes'
check "parent changes ignored" $'ok\trefresh: a pane ignores changes in folders above the one shown'
check "navigation moves the watch" $'ok\trefresh: navigation moves the watch to the new folder'
for mode in details list icons thumbnails columns; do
    check "$mode keeps selection on view switch" "$(printf 'ok\tnavigation: switching from %s preserves selection' "$mode")"
    check "$mode clears stale rows" "$(printf 'ok\tnavigation: %s clears stale rows immediately' "$mode")"
    check "$mode loads on demand" "$(printf 'ok\tnavigation: %s shows the latest folder on demand' "$mode")"
    check "$mode cannot revive old rows" "$(printf 'ok\tnavigation: switching views during %s navigation cannot revive old rows' "$mode")"
done
fi

if want "navigation-performance"; then
output="$("$BIN" --function "Go $fixture/Alpha" --verify-navigation-performance --settle 0.3 2>/dev/null)"
echo "$output"
check "navigation benchmark finishes" $'ok\tnavigation: fresh listings finish through layout and display'
fi
}

selected_suites=()
any_wanted opus-commands tabs tab-history close-tab workspaces && selected_suites+=(suite_tabs_and_workspaces)
any_wanted hidden-count spinner folder-sizes batch-rename viewer-pane && selected_suites+=(suite_viewer_and_status)
any_wanted sidebar swap friendly-dates flat-view navigation && selected_suites+=(suite_navigation)
any_wanted debug-log scripting script-console script-dialogs script-commands navlock external-open && selected_suites+=(suite_scripting)
any_wanted select-commands select-visibility batch-inline-rename inline-rename-keys settings-speed checkbox-mode popup-focus command-palette && selected_suites+=(suite_selection_and_palette)
any_wanted rename-presets evaluator-filter label-filters zoom paste-selection folder-format open-with form-tabbing context-menus locked-tabs trash-undo focus-outline hotkeys settings settings-layout && selected_suites+=(suite_settings_and_menus)
any_wanted tags attributes sync jobs remote archives grouping clipboard && selected_suites+=(suite_operations_and_remote)
any_wanted columns find-files find scroll-anchor quicklook filter thumbnails links && selected_suites+=(suite_views_and_find)
any_wanted drag-drop render-updates external-refresh navigation-performance && selected_suites+=(suite_drag_and_refresh)

run_suites ${selected_suites[@]+"${selected_suites[@]}"}


echo
if (( failures > 0 )); then
    echo "$failures check(s) failed"
    exit 1
fi
echo "all UI checks passed in ${SECONDS}s"
