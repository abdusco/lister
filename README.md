<p align="center"><img src="Resources/AppIcon.svg" alt="Lister icon" width="256"></p>

# Lister

A macOS file manager built in the idiom of [Directory Opus](https://www.gpsoft.com.au/):
a native Mac surface with Opus's command model underneath.

See [FEATURES.md](FEATURES.md) for what it can do and its keyboard shortcuts.

## Building

Only the Xcode **Command Line Tools** are required — no Xcode, no SwiftPM, no
Interface Builder. The app is built by a script that calls `swiftc` directly.

```sh
./build.sh          # build build/Lister.app, reusing the previous build
./build.sh --clean  # remove build/ first, then build
./build.sh --debug  # faster compilation, unoptimised app
```

Builds are optimised for runtime speed; use `--debug` for a shorter development
build. `ListerCore` is only recompiled when its sources, compiler, SDK, target
or optimisation flags change; `--clean` forces a from-scratch build.

To measure fresh folder navigation through layout and display (off-screen):

```sh
build/Lister.app/Contents/MacOS/Lister --function "Go /path/to/folder" --verify-navigation-performance
```

The benchmark reports five runs, including synchronous navigation dispatch and
total time to display. It does not measure WindowServer presentation or provide
a cold filesystem-cache benchmark.

`Package.swift` exists so the code can be opened by editors that expect SwiftPM,
but `build.sh` is the supported build.

## Testing

Two kinds of check, neither of which needs to take over the desktop.

```sh
./scripts/run-tests.sh       # ListerCore unit checks
./scripts/run-ui-checks.sh   # drives a real window and asserts on the result
```

`run-tests.sh` compiles the core sources together with `Tests/ListerCoreTests`
into one binary and runs it. There is no XCTest, because there is no SwiftPM.

`run-ui-checks.sh` exercises the real UI, but the app drives *itself* rather
than being driven through the screen: it launches with a prohibited activation
policy, puts its window far off-screen, takes its instructions from the command
line and renders itself to a PNG with `cacheDisplay`. Nothing is typed into the
desktop, nothing steals focus, and the checks can be run while the machine is in
use. Add `--shots` to also render `.shots/selftest.png`.

Because nobody can answer a dialog in that mode, prompts are answered
automatically and the default answer is **no** — a headless run cannot delete or
overwrite anything. `--assume-yes` opts into the affirmative answer.

For a one-off file-list benchmark, point the app at a large folder; it prints
timings for loading, selection, checkbox toggling, filtering and view changes:

```sh
LISTER_STRESS_DIR=/path/to/large/folder \
  build/Lister.app/Contents/MacOS/Lister --stress-files 50000
```

The same mechanism is available by hand:

```sh
build/Lister.app/Contents/MacOS/Lister \
    --function "Go /Applications" \
    --function "Select ALL" \
    --capture /tmp/lister.png \
    --settle 1.2
```

## Layout

```
Sources/ListerCore/   Foundation-only model: listing, sorting, file operations,
                      preferences, the Opus command language and its conditions.
Sources/Lister/       The AppKit app. Programmatic UI, no nibs.
Tests/                Unit checks for ListerCore.
scripts/              Build, test and analysis tools.
analysis/             Derived reference material (see docs/opus-reference.md).
docs/                 Notes on the reference installation.
```

`ListerCore` never imports AppKit, so the model and the command language stay
testable on their own.

## The Opus command language

Commands dispatch through the AppKit responder chain, so the focused pane is the
implicit target — Opus's source-pane concept done idiomatically. On top of that,
Opus's own function language is parsed and executed:

```
@disablenosel:files
@confirm:Really copy these files?
Copy TO="/Volumes/Archive" HERE
```

`OpusCommandLanguage` parses functions into commands and `@` modifiers;
`OpusGoRequest` and `OpusPathPattern` decode destinations and path patterns;
`OpusRunner` executes them against the window. Anything not implemented is
reported rather than silently ignored — the Run Function sheet (⌘⇧L) shows
what ran, what was skipped and what is not supported yet. The command palette
(⇧⌘P) searches every menu command, with fuzzy matching and frequency ranking.

See `docs/opus-reference.md` for what the reference installation does and does
not tell us about the command set.

## Reference material

The clone is built against Directory Opus 13.25. `docs/opus-reference.md`
records how the installation was extracted, what each artifact is authoritative
for, and how to regenerate the derived analysis in `analysis/`. The extracted
binaries themselves live in gitignored `reference/`.

The manual is mirrored as raw wiki text in `reference/manual/` (not shipped with
the installer; fetched from docs.dopus.com). `docs/feature-survey.md` maps it to
what is and is not built.
