# Scripting

Lister is scripted in JavaScript, run by the system's JavaScriptCore. The
JavaScript API is the primary automation layer; the Opus command language stays
available on top of it as `lister.opus(...)` and in Run Function's Opus mode.

The direction ("middle path"):

1. Grow the JavaScript API until it covers what the Opus commands do.
2. Move self-tests from `--function "…"` to `--script file.js`.
3. Re-implement the Opus commands (`Go`, `Select`, `Copy`, `Set`, …) as thin
   translations onto the JavaScript-facing Swift API, and retire the parts of
   `OpusRunner` that duplicate it.

Step 3 has started: `ListerActions` (`Sources/Lister/ListerActions.swift`) is
the shared Swift layer. JavaScript natives and `OpusRunner` both call it for
navigation (`Go`), basic selection (`Select ALL/NONE/INVERT`), transfers
(`Copy`/`Move`), `Refresh`, the clipboard and most of `Set` (view, sort,
filter, dual, tree, hidden files, source/destination, status bar). Opus-only
behaviour without a JavaScript equivalent yet (pattern selection, rename
presets, attributes, grouping) still calls the pane directly.

## Where things live

- `Sources/Lister/ScriptEngine.swift` — the `JSContext`, native functions on
  `__native`, promise plumbing, the execution watchdog.
- `Sources/Lister/ScriptPrelude.swift` — the public object model, written in
  JavaScript on top of `__native`. Change the API's shape here.
- `Sources/Lister/ScriptLibrary.swift` — the Scripts folder, permission, the Scripts menu.
- `Sources/Lister/RunFunctionSheet.swift` — the console (JavaScript or Opus).
- `Sources/Lister/SelfTestScript.swift` — `--script` and `--verify-script-console`.
- `scripts/ui-checks/scripting.js` — the API's own checks.

Everything runs on the main thread. Anything that completes later returns a
promise; native code resolves it from a main-queue callback.

## API (version 1)

```ts
lister.version: 1
lister.panes: [Pane, Pane]          // left, right
lister.activePane: Pane             // the source pane
lister.otherPane: Pane              // the destination pane
lister.isDual: boolean              // assignable
lister.showsTree: boolean           // assignable: the folder tree
lister.showsHidden: boolean         // assignable: hidden files, all panes

Pane.side: "left" | "right"
Pane.path: string
Pane.isActive: boolean
Pane.items: FileItem[]              // what the pane shows, in display order
Pane.selection: FileItem[]          // assignable: files or paths
Pane.view: "details" | "list" | "icons" | "columns" | "thumbnails"
Pane.filter: string                 // the filter bar text
Pane.sort: { key, ascending, foldersFirst }  // assignable: an object or a key;
                                    // keys: name ext size modified created kind
Pane.statusBar: boolean             // assignable
Pane.go(path, { newTab?, newWindow? }): Promise<Pane>   // ~ and relative paths allowed
Pane.up() / back() / forward() / refresh(): Promise<Pane>
Pane.loaded(): Promise<Pane>
Pane.select(files): FileItem[]
Pane.selectWhere(item => boolean): FileItem[]
Pane.selectAll() / selectNone() / invertSelection()
Pane.activate(): Pane

FileItem: { name, path, ext, isDir, isPackage, isLink, isHidden,
            size, kind, tags, modified?: Date, created?: Date }

lister.fs.copy(files, to, { onConflict? }): Promise<Report>
lister.fs.move(files, to, { onConflict? }): Promise<Report>
lister.fs.link(files, to): Promise<Report>
lister.fs.trash(files): Promise<Report>
  // onConflict: "ask" (default) | "replace" | "skip" | "keepBoth" | "renameOld" | "keepNewer"
  // Report: { succeeded: string[], skipped: string[],
  //           failed: {path, message}[], cancelled: boolean }

lister.ui.alert(message, detail?)
lister.ui.confirm(message, detail?): boolean
lister.ui.prompt(message, initial?): string | null
lister.ui.clipboard: string         // read/write

lister.opus(text): string           // runs Opus commands, returns the report summary
lister.commands.register({ id, title, run })  // Scripts folder only; id: [A-Za-z0-9._-]+
lister.wait(ms): Promise<void>
lister.env: { [name]: string }      // the process environment; left out when `lister` is printed
lister.log(...values) / console.log(...values)
```

`files` and `to` accept `FileItem`s, `Pane`s (for `to`) or path strings.
File operations go through the job queue: progress, Undo and the conflict
dialog work as they do for menu commands. Failures are returned in the report
rather than shown in an alert.

## Running scripts

- **The Scripts folder** (`~/Library/Application Support/Lister/Scripts`,
  `ScriptLibrary`). Every `.js` file runs once at launch and on Reload Scripts,
  each in its own engine, so its top-level state lives as long as its commands.
  Registered commands become items in the Scripts menu
  (`runScriptCommand:` with the id as `representedObject`); the palette picks
  them up from the menu and `HotkeyRegistry` lists them as `script.<id>`. A
  command's returned promise is not awaited; a rejection is logged.
  A script runs only once allowed: the SHA-256 of the allowed contents is kept
  in `Preferences.trustedScripts`, so an edited script is asked about again.
- **Run Function (Shift-Cmd-L)** in JavaScript mode. The value of the last
  expression is shown; a returned promise is awaited. Code that uses `await` runs
  as an async function body, so `const`/`let` declared in such a run do not
  outlive it.
- **`--script file.js`** in a self-test run. The file is the body of an async
  function, so top-level `await` and `return` work. `console.log` goes to
  stdout; a thrown error prints `FAIL` and exits 1. Prompts are answered *no*.

## Safety

A script may run for 10 seconds without returning to the run loop before
JavaScriptCore stops it (`JSContextGroupSetExecutionTimeLimit`, looked up at
run time). Awaiting a promise yields, so long jobs are not affected.
`fs.trash` is undoable; there is deliberately no permanent delete yet.
