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

Step 3 is done for everything that changes files or display state:
`ListerActions` (`Sources/Lister/ListerActions.swift`) is the shared Swift
layer, and JavaScript natives and `OpusRunner` both call it for navigation
(`Go`), selection (`Select ALL/NONE/INVERT`, patterns, evaluator filters),
transfers (`Copy`/`Move`), renames (`Rename PATTERN/PRESET`), attributes and
times (`SetAttr`), tags (`Properties SETLABEL`), `Refresh`, the clipboard and
`Set` (view, sort, grouping, filter, dual, tree, hidden files,
source/destination, status bar). What `OpusRunner` still sends straight to the
pane is interactive: commands that open a dialog or start inline editing
(`Rename` with no pattern, `CreateFolder`, `Delete` with its confirmation),
cursor moves (`Select NEXT/PREV/FIRST/LAST`), saved selections, and
`HIDESEL`/`SHOWHIDDEN`.

## Where things live

- `Sources/Lister/ScriptEngine.swift` — the `JSContext`, native functions on
  `__native`, promise plumbing, the execution watchdog.
- `Sources/Lister/ScriptPrelude.swift` — the public object model, written in
  JavaScript on top of `__native`. Change the API's shape here.
- `Sources/Lister/ScriptLibrary.swift` — the Scripts folder, permission, the Scripts menu.
- `Sources/Lister/ScriptColumns.swift` — script columns and their value cache.
- `Sources/Lister/ToolbarButtons.swift` — custom toolbar definitions, script handlers and item synchronisation.
- `Sources/Lister/Toast.swift` — `lister.toast`.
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

lister.text.encodeUtf8(text): Uint8Array        // the string as UTF-8 bytes
lister.text.decodeUtf8(bytes): string           // invalid UTF-8 becomes U+FFFD
lister.path.join(...parts): string              // lexical POSIX paths; no disk access
lister.path.normalize(path): string             // resolves ".", ".." and repeated slashes
lister.path.dirname(path): string
lister.path.basename(path, suffix?): string     // suffix such as ".txt" is removed
lister.path.extension(path): string             // without the dot; "" for dotfiles
lister.path.isAbsolute(path): boolean
lister.path.resolve(path, base?): string        // ~ and relative paths; base defaults to the active pane
lister.path.relative(from, to): string          // "to" when the roots differ
lister.path.isInside(parent, child, { includeSelf? }): boolean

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
Pane.grouping: { key, ascending, foldersOwnGroup } | null  // assignable: object, key or null;
                                    // keys: name ext size modified created kind
Pane.collapseGroups(collapse = true)
Pane.selectPattern(pattern, { regexp?, caseSensitive?, deselect?, only?: "files" | "folders" }): FileItem[]
Pane.go(path, { newWindow? }): Promise<Pane>   // ~ and relative paths allowed
Pane.tabs: { index, path, isActive }[]   // strip order; empty for a hidden pane
Pane.openTab(path = Pane.path): Promise<Pane>      // shows it and makes the pane the source
Pane.activateTab(index): Promise<Pane>   // RangeError for a missing tab; makes the pane the source
Pane.closeTab(index = shown tab): boolean   // false for a locked tab and for the only tab of the
                                    // only pane; a pane's last tab closes the pane; RangeError if missing
Pane.up() / back() / forward() / refresh(): Promise<Pane>
Pane.loaded(): Promise<Pane>
Pane.select(files): FileItem[]
Pane.selectAll() / selectNone() / invertSelection()
Pane.activate(): Pane

FileItem: { name, path, ext, isDir, isPackage, isLink, isHidden,
            size, kind, tags, modified?: Date, created?: Date,
            webUrl?: string }   // webUrl: http(s):// address on a WebDAV server

lister.fs.copy(files, to, { onConflict? }): Promise<Report>
lister.fs.move(files, to, { onConflict? }): Promise<Report>
lister.fs.link(files, to): Promise<Report>
lister.fs.trash(files): Promise<Report>
lister.fs.rename(files, { from?, to?, mode?: "wildcard" | "replace" | "regex",
                 caseSensitive?, ignoreExtension?, applyIfNoMatch?, numberOnClash?,
                 case?: "upper" | "lower" | "firstWord" | "allWords" | "upperExtension" | "lowerExtension",
                 number?, step?, width? }): Promise<Report>   // files shown in the active pane
lister.fs.setAttributes(files, { hidden?, locked?, modified?: Date, created?: Date, comment? })
  : Promise<{ failed: string[] }>
lister.fs.tag(files, names, mode = "replace" | "add" | "toggle"): string[]   // paths that failed
// Local files only, relative to the active pane; background, promise-returning, rejecting
// with an Error. Big files, big folders and network volumes don't freeze Lister.
lister.fs.exists(path): Promise<boolean>
lister.fs.stat(path): Promise<FileItem>
lister.fs.list(path = ".", { hidden? }): Promise<FileItem[]>   // sorted by name
lister.fs.readText(path): Promise<string>                     // UTF-8
lister.fs.writeText(path, text, { overwrite?, append? }): Promise<string>   // rejects if it exists
lister.fs.mkdir(path, { recursive = true }): Promise<string>
lister.fs.readJSON(path): Promise<any>
lister.fs.writeJSON(path, value, { overwrite?, indent = 2 }): Promise<string>
lister.fs.readBytes(path, { offset?, length? }): Promise<Uint8Array>
lister.fs.writeBytes(path, bytes, { overwrite?, append? }): Promise<string>   // typed array or ArrayBuffer
// The same calls blocking, with a Sync suffix (existsSync, statSync, listSync, readTextSync,
// writeTextSync, mkdirSync, readJSONSync, writeJSONSync, readBytesSync, writeBytesSync): same
// arguments, results returned directly, failures throw. Lister waits (and the 10 s watchdog
// applies) until they return; use them for small local files only.
lister.fs.hash(value, "sha256" | "sha1" | "md5" | "sha384" | "sha512"): Promise<string>   // hex;
                                    // value is a path, a typed array or an ArrayBuffer
lister.fs.walk(path = ".", { filter?, maxDepth?, hidden?, limit = 100000 })
  : Promise<(FileItem & { relativePath, depth })[]>   // depth first, name order; links and
                                                      // packages not entered; rejects past limit
  // onConflict: "ask" (default) | "replace" | "skip" | "keepBoth" | "renameOld" | "keepNewer"
  // Report: { succeeded: string[], skipped: string[],
  //           failed: {path, message}[], cancelled: boolean }

lister.ui.alert(message, detail?)
lister.ui.confirm(message, detail?): boolean
lister.ui.prompt(message, initial?): string | null
lister.ui.choose(entries, { title?, placeholder? }): entry | null   // searchable list; entries are
                                    // strings or { title, detail? }; returns the entry itself
lister.ui.form(fields, { title?, message? }): { [id]: value } | null
  // field: { id, label?, type?: "text" | "password" | "number" | "checkbox" | "select",
  //          value?, options?: string[], placeholder? }
lister.ui.progress(title | { title?, status?, value?, total?, cancellable? = true }): Progress
  // Progress: title, status, value, total (assignable), update({...}), advance(status?, step = 1),
  //           cancelled, isOpen, close(). A floating, non-modal panel over the window; total 0
  //           is indeterminate. Updates redraw at once (at most every 50 ms) even without
  //           awaiting; the Stop button is only noticed while the script awaits.
lister.ui.withProgress(options, async progress => …): Promise   // closes the panel afterwards
lister.ui.clipboard: string         // read/write
lister.ui.toast(text, timeout = 2000)  // fades after timeout ms,
                                    // kept within 500–10000; a new toast replaces the old

lister.opus(text): string           // runs Opus commands, returns the report summary
lister.commands.register({ id, title, run })  // Scripts folder only; id: [A-Za-z0-9._-]+
lister.toolbar.on(id, handler): () => void    // Scripts folder only; id is a button defined
                                     // in Settings → Toolbars. handler({ type, id, pane })
lister.toolbar.show(id) / hide(id)   // add or remove the button in every window
lister.toolbar.isVisible(id): boolean
                                     // A button without a handler is shown disabled. Showing
                                     // and hiding persists like a Customize Toolbar change.
lister.columns.add({ id, title?, value: item => string | number | Date | null | Promise,
                     width? = 100, align?: "left" | "right" | "center" })   // Scripts folder only
Pane.columns: string[]              // assignable: visible Details columns in order,
                                    // built-in ids (name size modified …) or "script.<id>"
lister.wait(ms): Promise<void>
lister.http(url, { method?, headers?, body?, json?, timeout = 30000, check? }): Promise<response>
// response: { status, ok, url, headers (lower-case names), text(), json(), bytes() }
// http and https only, through URLSession; Settings → Scripts can turn it off
// (scriptsAllowNetwork). Cleartext http is allowed (ATS is off for Lister), so
// prefer https when the server supports it. Network errors reject; with
// `check`, so do non-2xx answers.
lister.exec([program, ...args], { cwd, env, input, timeout, check }): Promise<result>
lister.execSync([program, ...args], options): result   // blocks; timeout 10 s default, 60 s max
// result: { args, code, signal, stdout, stderr, timedOut, ok }
// No shell. cwd defaults to the active pane's folder; env is merged over
// Lister's environment. Bare names are looked up on PATH plus the Homebrew
// and system bin folders (ScriptProcess.extraPaths). A timeout sends SIGTERM,
// then SIGKILL after 2 s. execSync waits on a semaphore without spinning the
// run loop, so no other script code runs during it. A program that cannot
// start throws/rejects; with `check`, so does a non-zero exit.
lister.env: { [name]: string }      // the process environment; left out when `lister` is printed
lister.log(...values) / console.log(...values)

lister.on(event, listener): () => void   // returns a function that removes the listener
lister.off(event, listener)
// "navigate"        { pane, path }    a pane shows a different folder (not on refresh)
// "selectionChange" { pane }          coalesced: once per change, not per row
// "activate"        { pane }          a pane became the source
// "fileOperation"   { kind, succeeded, skipped, failed, cancelled }   a queued job finished
// "beforeFileOperation" { kind, sources, destination, onConflict }   before a job is queued;
//                   answer false to cancel or { sources?, destination?, onConflict? } to change it
// "tabOpen", "tabClose" { pane, index, path }
// "focusChange"     { focused }       Lister gained or lost focus (app active with a Lister window key)
// "appStart"        {}                once, after scripts load at startup
// "volumeMount"     { path, name, ejectable, removable, internal, local, fileSystem, total, free }
//                   a volume was mounted; path is its mount point and capacities are in bytes
// "volumeUnmount"   { path, name }     a volume was unmounted or unplugged
```

Long messages in `lister.ui.alert`, `lister.ui.confirm`, and `lister.ui.prompt`
scroll when needed. `lister.ui.form` also scrolls when its content is too tall.
The dialog buttons stay visible.

`atob` and `btoa` are globals with the Web API's semantics: a binary string,
one character per byte, not text. `btoa` throws for characters outside Latin-1,
so encode text as UTF-8 bytes first when it is not ASCII or Latin-1; `atob`
ignores ASCII whitespace, accepts missing padding, and throws for invalid input.
Use `lister.text.encodeUtf8` and `decodeUtf8` for that conversion; there is no
browser `TextEncoder`/`TextDecoder`.

Events are delivered on the main thread for panes in the window the engine
follows. An event a listener causes itself (selecting files from a
`selectionChange` listener) is not delivered again to avoid loops. A listener
that throws is logged and the others still run. Listeners in Scripts folder
scripts live until the scripts are reloaded; listeners added in the console
live until the Run Function sheet closes.

`beforeFileOperation` goes to every loaded engine, in load order, from
`PaneView.runOperation`, so it covers menus, drag and drop and scripts alike.
Listeners must answer synchronously; a returned promise is logged and
ignored, and a listener that throws leaves the operation unchanged.

Script columns (`ScriptColumns.swift`) appear in the Details column header
menu after the built-in ones. A value is computed the first time its cell is
shown and cached per file, keyed on size and modification date; a promise
fills the cell in when it settles. A failing value function is logged and
shows an empty cell. Script columns cannot be sorted by yet. A folder format
that names a script column keeps it and shows it once the script has loaded.

`files` and `to` accept `FileItem`s, `Pane`s (for `to`) or path strings.
File operations go through the job queue: progress, Undo and the conflict
dialog work as they do for menu commands. Failures are returned in the report
rather than shown in an alert.

## Editing and debugging

- **Types.** `ScriptTypes.declarations` is written to the Scripts folder as
  `lister.d.ts` on every load (overwritten when it changes), plus a
  `jsconfig.json` unless one exists, and `AGENTS.md` (`ScriptTypes.agentsGuide`,
  guidance for coding agents writing scripts) unless one exists. The config type-checks plain JavaScript
  with top-level `await` and no browser globals, so VS Code completes and
  checks scripts with no setup. `scripts/check-script-types.sh` runs `tsc`
  over the declarations, `scripts/ui-checks/*.js` and
  `docs/script-examples/*.js`; keep the declarations in step with the
  prelude and run it after API changes. In `.js` files TypeScript does not
  check object literals assigned to properties against the property type,
  which is why `SortSpec.key` also allows any string.
- **Safari Web Inspector.** With Settings → Scripts → Allow debugging in
  Safari (`Preferences.scriptDebugging`), every engine's `JSContext` is
  `isInspectable` and named `Lister — <file>` (`Lister — Run Function` for the
  console). They are listed in Safari under Develop → this Mac → Lister, with
  breakpoints, `debugger;`, stepping and a console in that context. The
  execution watchdog is off for those engines, since a paused script would
  otherwise be stopped, and loading a library script may take up to 10
  minutes. Library scripts use their file URL as the source URL. Changing the
  setting reloads the Scripts folder; an open console keeps its engine until
  the sheet closes. The CDP (Chrome/VS Code) is not supported: JavaScriptCore
  exposes no public debugger hooks.
- **Line numbers.** The async wrapper shares the script's first line, so
  error and inspector line numbers match the file.

## Running scripts

- **The Scripts folder** (`~/Library/Application Support/Lister/Scripts`, or
  `Preferences.scriptsFolder` from Settings → Scripts; `ScriptLibrary`).
  Every `.js` file runs once at launch (unless `scriptsLoadAtStartup` is off,
  when only the menu is installed) and on Reload Scripts,
  each in its own engine, so its top-level state lives as long as its commands.
  With `scriptsReloadAutomatically`, a `DirectoryWatcher` on the folder
  reloads 0.3 s after a change, but only when the name/size/date signature of
  the `.js` files differs from the last load, so writing `lister.d.ts` does
  not loop. `scriptsRunPrograms` off makes `exec`/`execSync` fail.
  Registered commands become items in the Tools → Scripts submenu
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
