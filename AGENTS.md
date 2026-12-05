# Lister — agent guide

Lister is a native macOS file manager built to feel like Directory Opus 13.25:
an AppKit surface with Opus's source/destination model, folder tabs, command
language, and menu-driven commands underneath.

The project is a work in progress. `FEATURES.md` describes what users can do
today; `docs/feature-survey.md` is the honest map of
what exists, what is partial, and what is still missing. Read it before choosing
the next task.

## Ground rules

- Do not edit anything under `reference/`, `analysis/dopus-res/`, `packs/`,
  `packs2/`, `zips/`, `carve/`, `overlay.bin`, or `image.bin`; these are
  regenerable reference material and are gitignored.
- Keep `ListerCore` free of AppKit. It is the Foundation-only model and is tested
  without a window.
- The UI is built entirely in code. Do not add nibs, storyboards, or Interface
  Builder files.
- Preserve the stable bundle id (`dev.abdus.app.lister`) and signing setup. See
  `docs/signing.md`.
- Commit each feature or fix separately. Do not mix unrelated changes.
- Write commit messages in Conventional Commits style: `type: summary` with no
  trailing period (`feat`, `fix`, `perf`, `test`, `docs`, `refactor`, `ci`,
  `chore`), matching `git log`. Don't capitalize the first word, but keep the
  normal case of names, acronyms and identifiers (`SIGNING_P12_BASE64`,
  `Info.plist`, `FSEvents`).

## Build and check

Use the scripts, not SwiftPM. `Package.swift` is only there for editors.

```sh
./build.sh                    # build/Lister.app, reusing the previous build
./build.sh --clean            # remove build/ first, then build
./scripts/run-tests.sh        # ListerCore checks
./scripts/run-ui-checks.sh    # real off-screen Lister window checks
./scripts/promo-shots.sh      # promo screenshots into artwork/promo/
./scripts/check-script-types.sh  # tsc over lister.d.ts and the JS checks (needs Node)
./scripts/audit-main-thread.sh   # blocking calls in Sources/Lister must be reviewed
```

For a quicker development loop, `./scripts/run-ui-checks.sh --list-groups`
lists focused groups; for example, use `--group workspaces --debug` to build
without optimization and run only workspace checks. Use `--no-build` instead
of `--debug` to explicitly reuse the current app build (which may be stale).
When a feature has its own `--verify-*` self-test, give it a group: add the name
to `--list-groups`, the usage line and the `case` lists in `run-ui-checks.sh`,
and a `case` arm with the self-test flag and its final `ok` line (see `viewer`,
which also builds a fixture folder). Develop against that group; run the full
suite once at the end of a larger change, not after every edit. Focused groups
do not replace the full UI suite. The full run executes its steps in nine
parallel segments (`seg1` to `seg9`); use `--segment seg3 --debug` (repeatable)
to run specific segments when a check has no focused group. Each segment has its own fixture and
preferences suite. Put a new step in a segment, and start it with `exclusive`
if it uses the pasteboard or the Scripts folder. The UI runner reports build
and test time. `run-tests.sh` caches its executable when its sources and compiler
inputs are unchanged; use `--rebuild` to force a fresh compilation, `--fast` to
skip slow network/archive integration sections during tight edit loops, or
`--only "Flat view"` to run only the sections whose name contains that text.
You can repeat `--only`. Start a new section with `if want("Name") { ... }`,
not with `do`. Do not run
builds concurrently against the same `build/` directory.

`run-tests.sh` compiles `Sources/ListerCore/*.swift` plus
`Tests/ListerCoreTests/*.swift` into one executable. There is no XCTest.

`run-ui-checks.sh` rebuilds the app, launches it with a prohibited activation
policy, keeps the window off-screen, and drives it through self-test commands.
It can run while the machine is in use. Add `--shots` to write screenshots to
`.shots/`.

`promo-shots.sh` is the opposite trade: it puts a real window on screen, lets it
be the active window and reads it back from the window server, so the pictures
have the toolbar's glass, the rounded corners and the active look. It takes the
focus briefly per picture and writes to `artwork/promo/`. See
`docs/promo-shots.md`.

Focused checks are available directly:

```sh
build/Lister.app/Contents/MacOS/Lister --verify-checkbox-mode --settle 0.3
build/Lister.app/Contents/MacOS/Lister --verify-navlock
build/Lister.app/Contents/MacOS/Lister --function "Go /Applications" --verify-lister
```

Self-test prompts are answered automatically with **no**. Only use
`--assume-yes` when a check explicitly needs the destructive path.

## Layout

```text
Sources/ListerCore/   Foundation-only model:
                      directory listings, sorting/filtering, file operations,
                      preferences, Opus command language and conditions.
Sources/Lister/       AppKit application:
                      window, panes, views, menus, dialogs, prompts, self-tests.
Tests/                ListerCore unit checks, compiled by run-tests.sh.
scripts/              Build, test, and reference-analysis helpers.
scripts/promo/        The demo folder and scenes the promo screenshots show.
artwork/              Rendered promo pictures (gitignored).
docs/                 Reference notes and feature surveys.
analysis/             Derived reference material (mostly gitignored).
reference/manual/     Mirrored Opus manual (gitignored).
```

Important app files:

- `MainWindowController.swift` — split window, panes, tabs, navigation lock,
  toolbar, responder-chain command implementation.
- `PaneView.swift` — the central file display: listing state, view switching,
  selection, filtering, sorting, inline rename, checkboxes, find/navigation.
- `FileListView.swift` — Details and List table views.
- `IconViews.swift` — List/icon cells and the icon collection view.
- `ColumnsView.swift` — column view.
- `AppMenu.swift` — programmatic menu bar.
- `CommandActions.swift` — `FileCommandActions` protocol, responder-chain
  dispatch, validation, fallback target.
- `CommandPalette.swift` — searchable command palette. The catalog is derived
  from the menu bar plus file-display-only commands, with usage persisted for
  frequency ranking.
- `OpusRunner.swift` — executes parsed Opus functions against a controller.
- `PreferencesWindow.swift` — Settings.
- `FormKeyLoop.swift` — explicit keyboard loops for programmatic forms and
  first-input focus in prompts.

## Architecture notes

### Command dispatch

Menu items use `target: nil`, so AppKit walks the responder chain and lands on the
key window's `MainWindowController`. That makes the active pane the implicit
target, matching Opus's source pane. New menu commands normally need:

1. a selector in the `FileCommandActions` protocol,
2. an implementation in the `MainWindowController` extension,
3. a menu item in `AppMenu.swift`,
4. a fallback no-op in `CommandFallback`,
5. a focused or self-test check.

Commands with no menu item (pane keys, expand/collapse, find next) live in
`PaneKeys`/`HotkeyRegistry`.

### Listings

`DirectoryModel` reads a folder on a background queue. It uses
`contentsOfDirectory` for direct children, then `URLResourceValues` to build
`FileItem`s, sorts and filters, and delivers one `DirectoryListing` to the pane.
`DirectoryWatcher` uses FSEvents for external changes. Refreshes are coalesced
while a read is in flight; avoid starting overlapping full reloads.

The file views use native `NSTableView`/`NSCollectionView`, which are already
view-virtualized. Thousands of files are supported. Do not replace them with a
custom "virtual table" unless profiling shows AppKit itself is the bottleneck.

### Opus command language

`OpusCommandLanguage` parses functions, `@` modifiers, commands and switches.
`OpusGoRequest`/`OpusPathPattern` decode destinations. `OpusRunner` executes
what this clone implements and reports unsupported commands instead of silently
ignoring them. The Run Function sheet is ⌘⇧L; the command palette is ⇧⌘P.

### JavaScript scripting

JavaScript (JavaScriptCore) is the primary automation layer; Opus commands are
kept on top of it. `ScriptEngine` exposes native functions and
`ScriptPrelude` builds the public `lister` API from them. Prefer `--script
file.js` for new self-tests over `--function`. See `docs/scripting.md`.

### Preferences and tests

`Preferences.shared` wraps `UserDefaults`. A self-test run replaces it with a
scratch suite, so checks do not touch real user settings. When adding persisted
state, add it to `Preferences` rather than writing ad-hoc defaults elsewhere.

### Writing core checks

`Tests/ListerCoreTests/main.swift` holds `check`, `checkEqual` and `want`. It
calls one `run…Checks()` function in each area file. Add a check to the file
for its area. For a new area, add a file and a call in `main.swift`.

- **Fixtures:** use `TestTree("a/", "a/b.txt", "link -> a")` for a temporary
  folder. Assert the whole `snapshot()` so that any unexpected change fails.
  Keep the tree in a variable until the last assertion. Swift frees an unused
  tree and deletes its folder, and the check then passes without testing.
- **Clocks:** do not read `Date()` in logic that a check must pin. Add a `now:`
  parameter that defaults to the current time.
- **Waiting:** poll for a condition. Do not sleep for a fixed time. Do not
  assert speed or memory use.
- **Isolation:** do not touch the real Trash, `NSPasteboard.general`,
  `~/Library/Preferences` or `Preferences.shared`. Use a scratch `UserDefaults`
  suite. To test a refusal, call the decision function. Do not crash a process
  on purpose, because it leaves a crash report.
- **Decisions:** keep each decision in a function with no alert or window, so
  that a check can call it.

Code that deletes, trashes, moves, renames, overwrites or changes the
attributes of user files needs checks in the same commit. The checks must show
these four points:

- Only the chosen items change. A sibling, a look-alike name (`a` and `ab`),
  the same name in another folder, a parent and a link target stay the same.
  Nested selections (`a` and `a/b`) are handled once.
- Refusals happen before any change. Examples are a read-only folder, a folder
  copied into itself and an archive.
- Nothing is replaced without an explicit decision. A replacement starts only
  after a complete copy exists.
- Undo restores exactly those items. It does not touch an item that took
  their place.

To prove that a check works, break the rule once. The check must fail. Then
restore the rule.

## Adding a feature

1. Check `docs/feature-survey.md` for the reference behavior and current status.
2. Put model behavior in `ListerCore` with core tests.
3. Put UI behavior in `Lister` using existing panes/views and `PaneAction` where
   the action is shared with context menus.
4. Add a `--verify-*` self-test step when behavior is visible or interactive:
   register the step in `SelfTest.swift`, implement it in a `SelfTest*.swift`
   file, and add its assertions to `scripts/run-ui-checks.sh`.
5. Update the relevant docs and the status row in `docs/feature-survey.md`.
6. Update `FEATURES.md`: add or revise the section for the feature under the
   right heading, written for end users (what it does and how to use it, no
   implementation details). Write keys out as names joined by hyphens
   (`Shift-Cmd-P`, `Option-Down Arrow`), not ⌘/⌥/⇧/⌃ or arrow symbols, and
   mention any related Settings options. Change it in the same commit as the
   feature.
7. Run `./build.sh`, `./scripts/run-tests.sh`, and the feature's UI group
   (`./scripts/run-ui-checks.sh --group <name> --debug`). Add a group if the
   feature has none. Run the full `./scripts/run-ui-checks.sh` before finishing
   a larger change.

### UI conventions

- Use `FormKeyLoop.install` for programmatic forms and `FormKeyLoop.prepare`
  for an `NSAlert` with an accessory input. The first input should be focused
  and ready for typing when the prompt appears.
- Use `NSButton` normally. Do not reintroduce custom mouse-down checkbox
  behavior; controls actuate on mouse-up.
- For prompts with text fields, set the prompt's first responder before showing
  it and make it the first key-view item.
- Keep the menu and palette in sync: the command-palette catalog is built from
  `NSApp.mainMenu`, so a new menu item becomes searchable automatically. Include
  `representedObject` values when the command has variants (tags, grouping,
  archive formats).
- Keep dark-mode row backgrounds subtle. Use translucent label-color tints, not
  opaque system alternating colors.
- Settings: put every option under a section header that names its topic
  (`SettingsLayout.header`), adding a new section rather than appending to an
  unrelated one. Keep checkbox and popup labels short (a few words); put
  explanations, caveats and command names in a `SettingsLayout.note` below the
  control. Make sure the page's size still fits everything.
- Avoid blocking the main thread with directory reads, folder sizing or archive
  work. Use the existing background queues/jobs. `audit-main-thread.sh` fails
  on a blocking call that is not in `scripts/main-thread-allowlist.txt`. Move
  the call to a background queue. If it must stay, add it to the list with a
  reason.

## Reference material

- `docs/opus-reference.md` — how the Opus 13.25 installation was extracted, what
  each artifact is authoritative for, and how to regenerate `analysis/`.
- `docs/feature-survey.md` — manual namespace → implemented feature map.
- `docs/opus-command-language.md` — parser and command-language coverage.
- `docs/settings-survey.md` — Preferences coverage.
- `docs/signing.md` — code signing and privacy permissions.

Implementation notes (AppKit workarounds, why something is done a certain way)
live as short comments next to the code they explain, not in separate docs.
User-facing behaviour belongs in `FEATURES.md`.

The mirrored manual in `reference/manual/` is gitignored; use it as behavioral
reference but do not rely on it being present in a fresh checkout.
