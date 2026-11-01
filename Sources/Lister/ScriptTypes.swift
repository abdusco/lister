/// TypeScript declarations for the scripting API, written into the Scripts
/// folder as `lister.d.ts` (with a `jsconfig.json`) so editors such as VS Code
/// complete and check scripts. Keep in step with `ScriptPrelude.source`.
enum ScriptTypes {
    static let fileName = "lister.d.ts"
    static let configName = "jsconfig.json"
    static let agentsName = "AGENTS.md"

    /// Guidance for coding agents (and people) writing scripts in this folder.
    /// Written once; the person's edits are kept.
    static let agentsGuide = #"""
    # Lister scripts — agent guide

    This folder holds JavaScript scripts for Lister, a macOS file manager. Every
    `.js` file here is run by Lister's JavaScriptCore engine when Lister starts
    and on **Tools → Scripts → Reload Scripts**. By default Lister also reloads
    them by itself shortly after a `.js` file here is saved.

    ## The API

    - `lister.d.ts` is the complete, authoritative API reference. Read it before
      writing code and do not use anything it does not declare. Lister rewrites
      it on every load; do not edit it.
    - `jsconfig.json` makes editors and `tsc` type-check the scripts. Check your
      work with `npx -p typescript@5 tsc -p jsconfig.json` (no output means it
      passes).
    - Everything goes through the global `lister` object, plus `console.log`.

    ## The runtime is not Node and not a browser

    - No `require`, `import`, `process`, `fs`, `fetch`, `setTimeout`, DOM or
      npm packages. Use `lister.wait(ms)` instead of timers, `lister.fs` for
      files and `lister.http(url, options)` instead of `fetch`; `lister.env`
      holds environment variables. Run programs
      with `lister.exec([program, ...args])` (async) or `lister.execSync`
      (blocks Lister; short commands only). There is no shell: pass arguments
      as an array, or run `["/bin/sh", "-c", "…"]` explicitly.
    - `btoa` and `atob` work on binary strings, one character per byte, as in
      browsers; convert text to UTF-8 bytes before `btoa` when it is not plain
      ASCII or Latin-1.
    - `lister.text.encodeUtf8` and `decodeUtf8` convert between strings and
      UTF-8 bytes. `lister.path` has `join`, `normalize`, `dirname`,
      `basename`, `extension`, `isAbsolute`, `resolve`, `relative` and
      `isInside` for path text.
    - Each file runs as the body of an async function: top-level `await` works,
      and each file has its own global scope.
    - Everything runs on Lister's main thread. A script that keeps it busy for
      more than 10 seconds without awaiting is stopped (unless debugging is
      allowed in Settings). Keep work small or `await` between chunks.

    ## What a script usually does

    A script in this folder runs once to register things, then stays loaded:

    ```js
    lister.commands.register({ id: "my-command", title: "My Command", run: async () => { … } })
    lister.columns.add({ id: "my-column", title: "Mine", value: item => … })
    lister.on("navigate", event => { … })
    ```

    - Command and column ids: letters, digits, `.`, `_`, `-`; unique across all
      scripts. Commands appear in Tools → Scripts, the command palette and
      Settings → Hotkeys. Columns appear in the Details view column header menu
      as `script.<id>`.
    - Column `value` functions are called for every file shown, so keep them
      fast; return a promise for slow work.
    - Event listeners must not trigger the same event in a loop.
    - `beforeFileOperation` listeners must answer synchronously: return `false`
      to cancel, or `{ destination, sources, onConflict }` to change the operation.
    - Prefer `lister.fs.walk` over repeated `list` calls for trees,
      and `lister.ui.choose` / `lister.ui.form` over several prompts.

    ## Safety

    - Scripts run with the user's permissions. Prefer `lister.fs.trash` (undoable)
      and never delete permanently; there is no permanent delete API on purpose.
    - `lister.fs.readText`, `writeText`, `readJSON`, `writeJSON`, `readBytes`,
      `writeBytes`, `list`, `stat`, `exists` and `mkdir` run in the background
      and return promises: always `await` them. The `Sync` versions
      (`readTextSync`, ...) block Lister while they run; use them only for
      small local files. The writers won't replace a file without
      `{ overwrite: true }`.
    - Ask before destructive or bulk changes with `lister.ui.confirm(...)`.
      Report results with `lister.ui.toast(...)` rather than alerts.
    - Lister asks the user to allow each new or changed script before it runs.
      After editing a script, tell the user to reload scripts and allow it.

    ## Debugging

    - `console.log` output and load errors go to Lister's Debug Log
      (Option-Cmd-L). Error messages include the line number in the file.
    - Try code interactively in **Run Function** (Shift-Cmd-L), a JavaScript
      console with the same API; Cmd-Return runs it.
    - With **Settings → Scripts → Allow debugging in Safari**, each script appears
      in Safari under Develop → this Mac → Lister, with breakpoints and
      `debugger;` statements.

    """#

    /// Settings that let editors check scripts: plain JavaScript run with
    /// top-level `await` (hence each file is a module), no browser globals.
    static let config = """
    {
      "compilerOptions": {
        "target": "ES2022",
        "lib": ["ES2022"],
        "module": "ES2022",
        "moduleDetection": "force",
        "checkJs": true,
        "strict": false,
        "noEmit": true
      },
      "include": ["*.js", "lister.d.ts"]
    }

    """

    static let declarations = #"""
// Lister scripting API, version 1. Written by Lister when scripts load; edits
// are overwritten. VS Code picks it up through jsconfig.json in this folder.

declare namespace Lister {
  /** A file or folder as a pane shows it. Snapshots: they do not update. */
  interface FileItem {
    readonly name: string;
    readonly path: string;
    /** The extension without the dot, lower-case; "" for none. */
    readonly ext: string;
    readonly isDir: boolean;
    readonly isPackage: boolean;
    readonly isLink: boolean;
    readonly isHidden: boolean;
    /** Bytes; 0 for folders. */
    readonly size: number;
    readonly kind: string;
    /** Finder tag names. */
    readonly tags: readonly string[];
    readonly modified?: Date;
    readonly created?: Date;
    /** The http(s):// address of a file on a WebDAV server, for a player or browser; no password. Absent elsewhere. */
    readonly webUrl?: string;
  }

  /** Files given to an API: items, paths (absolute, ~ or relative to the active pane), or one of them. */
  type Files = FileItem | string | ReadonlyArray<FileItem | string>;

  type ViewMode = "details" | "list" | "icons" | "columns" | "thumbnails";
  type SortKey = "name" | "ext" | "extensionName" | "size" | "modified" | "created" | "kind" | "added";
  type GroupKey = "name" | "ext" | "extensionName" | "size" | "modified" | "created" | "kind";

  interface Sort {
    key: SortKey;
    ascending: boolean;
    foldersFirst: boolean;
  }

  // In a .js file an object literal assigned to a property is not checked
  // against the property's type, so its `key` widens to string; allowing any
  // string here keeps `pane.sort = { key: "size" }` valid while still offering
  // the known keys for completion.
  interface SortSpec {
    key?: SortKey | (string & {});
    ascending?: boolean;
    foldersFirst?: boolean;
  }

  interface Grouping {
    key: GroupKey;
    ascending: boolean;
    foldersOwnGroup: boolean;
  }

  interface SelectPatternOptions {
    /** Treat the pattern as a regular expression instead of wildcards. */
    regexp?: boolean;
    caseSensitive?: boolean;
    /** Remove matches from the selection instead of adding them. */
    deselect?: boolean;
    only?: "files" | "folders";
  }

  interface Tab {
    readonly index: number;
    readonly path: string;
    /** The tab the pane is showing. */
    readonly isActive: boolean;
  }

  interface Pane {
    readonly side: "left" | "right";
    readonly path: string;
    readonly isActive: boolean;
    /** What the pane shows, in display order. */
    readonly items: readonly FileItem[];
    /** Assign items or paths to select exactly those. */
    selection: readonly FileItem[];
    view: ViewMode;
    /** The filter bar text. */
    filter: string;
    /** Assign a key (starts ascending) or a partial sort. */
    get sort(): Readonly<Sort>;
    set sort(order: SortKey | SortSpec);
    statusBar: boolean;
    /** null when not grouped; assign a key, a grouping or null. */
    get grouping(): Readonly<Grouping> | null;
    set grouping(group: GroupKey | (Omit<Partial<Grouping>, "key"> & { key: GroupKey | (string & {}) }) | null);
    /** Visible Details columns in order: built-in ids ("name", "size", …) or "script.<id>". */
    get columns(): readonly string[];
    set columns(ids: string | readonly string[]);

    select(files: Files): FileItem[];
    /** Wildcards such as "*.jpg"; adds to the selection. */
    selectPattern(pattern: string, options?: SelectPatternOptions): FileItem[];
    selectAll(): void;
    selectNone(): void;
    invertSelection(): void;
    collapseGroups(collapse?: boolean): void;
    /** Makes this the source pane. */
    activate(): this;

    /** Resolves once the folder is shown. ~ and relative paths are allowed. */
    go(path: string, options?: { newWindow?: boolean }): Promise<this>;
    /** The folder tabs in strip order; empty for a hidden pane (single-pane mode). */
    readonly tabs: readonly Tab[];
    /** Opens a tab on `path` (the current folder by default), shows it and makes this pane the source. */
    openTab(path?: string): Promise<this>;
    /** Shows a tab and makes this pane the source. Throws a RangeError if there is no such tab. */
    activateTab(index: number): Promise<this>;
    /** Closes a tab (the shown one by default). Returns false for a locked tab and for the only tab
     *  of the only pane. Closing a pane's last tab closes the pane, like the tab's close button.
     *  Throws a RangeError if there is no such tab. */
    closeTab(index?: number): boolean;
    up(): Promise<this>;
    back(): Promise<this>;
    forward(): Promise<this>;
    refresh(): Promise<this>;
    /** Resolves when the pane has finished loading. */
    loaded(): Promise<this>;
  }

  interface Report {
    succeeded: string[];
    skipped: string[];
    failed: { path: string; message: string }[];
    cancelled: boolean;
  }

  type Conflict = "ask" | "replace" | "skip" | "keepBoth" | "renameOld" | "keepNewer";

  interface RenameOptions {
    /** Old name pattern; with mode "wildcard", e.g. "IMG_*.jpg". */
    from?: string;
    /** New name pattern, e.g. "Holiday *.jpg". */
    to?: string;
    mode?: "wildcard" | "replace" | "regex";
    caseSensitive?: boolean;
    ignoreExtension?: boolean;
    applyIfNoMatch?: boolean;
    numberOnClash?: boolean;
    case?: "none" | "upper" | "lower" | "firstWord" | "allWords" | "upperExtension" | "lowerExtension";
    /** Start number for numbering, used in the new name as [#]. */
    number?: number;
    step?: number;
    /** Zero-padded width of the number. */
    width?: number;
  }

  interface AttributeOptions {
    hidden?: boolean;
    /** The Finder's Locked flag. */
    locked?: boolean;
    modified?: Date;
    created?: Date;
    /** The Finder comment. */
    comment?: string;
  }

  interface Fs {
    copy(files: Files, to: Pane | string, options?: { onConflict?: Conflict }): Promise<Report>;
    move(files: Files, to: Pane | string, options?: { onConflict?: Conflict }): Promise<Report>;
    link(files: Files, to: Pane | string): Promise<Report>;
    /** Moves to the Trash; undoable. There is no permanent delete. */
    trash(files: Files): Promise<Report>;
    /** Works on files shown in the active pane. */
    rename(files: Files, options: RenameOptions): Promise<Report>;
    setAttributes(files: Files, options: AttributeOptions): Promise<{ failed: string[] }>;
    /** Returns the paths that could not be tagged. */
    tag(files: Files, names: string | readonly string[], mode?: "replace" | "add" | "toggle"): string[];

    // Local files only, run in the background. Relative paths start at the active
    // pane's folder (home if it isn't on this Mac). Failures reject with an Error.
    // Await them: a write you don't await may not have finished when the script ends.
    exists(path: string): Promise<boolean>;
    stat(path: string): Promise<FileItem>;
    /** A folder's contents sorted by name; hidden files only with `hidden: true`. */
    list(path?: string, options?: { hidden?: boolean }): Promise<FileItem[]>;
    /** Reads a UTF-8 text file. */
    readText(path: string): Promise<string>;
    /** Writes UTF-8 text and resolves to the full path. Rejects if the file exists
     *  unless `overwrite` (replace) or `append` is set. */
    writeText(path: string, text: string, options?: { overwrite?: boolean; append?: boolean }): Promise<string>;
    /** Creates a folder, with missing parents unless `recursive: false`.
     *  Resolves to the full path; an existing folder is fine. */
    mkdir(path: string, options?: { recursive?: boolean }): Promise<string>;
    /** Parses a JSON file. */
    readJSON(path: string): Promise<any>;
    /** Writes `value` as indented JSON; same overwrite rule as writeText. */
    writeJSON(path: string, value: unknown, options?: { overwrite?: boolean; indent?: number }): Promise<string>;
    /** The file's bytes, or `length` bytes from `offset` (a header, say). */
    readBytes(path: string, options?: { offset?: number; length?: number }): Promise<Uint8Array>;
    /** Same overwrite rule as writeText. */
    writeBytes(path: string, bytes: ArrayBufferView | ArrayBuffer, options?: { overwrite?: boolean; append?: boolean }): Promise<string>;
    // The same calls, blocking: Lister waits until they return (the 10 s watchdog applies)
    // and failures throw an Error. For small local files only.
    existsSync(path: string): boolean;
    statSync(path: string): FileItem;
    listSync(path?: string, options?: { hidden?: boolean }): FileItem[];
    readTextSync(path: string): string;
    writeTextSync(path: string, text: string, options?: { overwrite?: boolean; append?: boolean }): string;
    mkdirSync(path: string, options?: { recursive?: boolean }): string;
    readJSONSync(path: string): any;
    writeJSONSync(path: string, value: unknown, options?: { overwrite?: boolean; indent?: number }): string;
    readBytesSync(path: string, options?: { offset?: number; length?: number }): Uint8Array;
    writeBytesSync(path: string, bytes: ArrayBufferView | ArrayBuffer, options?: { overwrite?: boolean; append?: boolean }): string;
    /** Lower-case hex digest, computed in the background, of a file's contents
     *  or of bytes already in memory. */
    hash(value: string | ArrayBufferView | ArrayBuffer, algorithm?: "sha256" | "sha1" | "md5" | "sha384" | "sha512"): Promise<string>;
    /** Everything below a folder, depth first, read in the background.
     *  Links are listed but not followed, and packages are not entered.
     *  Rejects when there are more than `limit` items (default 100000). */
    walk(path?: string, options?: WalkOptions): Promise<WalkItem[]>;
  }

  interface WalkItem extends FileItem {
    /** The path below the starting folder, such as "src/main.js". */
    readonly relativePath: string;
    /** 1 for the folder's own contents. */
    readonly depth: number;
  }

  interface WalkOptions {
    /** Applied to the results once the walk is done. */
    filter?: (item: WalkItem) => unknown;
    maxDepth?: number;
    hidden?: boolean;
    limit?: number;
  }

  /** An entry for ui.choose: a string, or an object with a title. */
  type Choice = string | { title: string; detail?: string; [key: string]: unknown };

  interface FormField {
    id: string;
    /** Defaults to the id. */
    label?: string;
    type?: "text" | "password" | "number" | "checkbox" | "select";
    value?: string | number | boolean;
    /** The entries of a select field. */
    options?: readonly string[];
    placeholder?: string;
  }

  interface ProgressOptions {
    title?: string;
    status?: string;
    value?: number;
    /** 0 or missing shows a bar without a known end. */
    total?: number;
    /** Shows a Stop button (default true); check `cancelled`. */
    cancellable?: boolean;
  }

  interface Progress {
    title: string;
    /** The line under the bar, such as the current file. */
    status: string;
    value: number;
    total: number;
    update(changes: { title?: string; status?: string; value?: number; total?: number }): void;
    /** Adds `step` (default 1) to the value, optionally with new status text. */
    advance(status?: string, step?: number): void;
    /** True once Stop was clicked. The click is only seen while the script
     *  awaits, so await something (lister.wait(0) will do) inside loops. */
    readonly cancelled: boolean;
    readonly isOpen: boolean;
    close(): void;
  }

  interface HttpOptions {
    /** Defaults to GET, or POST when there is a body. */
    method?: string;
    headers?: Record<string, string>;
    body?: string | ArrayBufferView | ArrayBuffer;
    /** Sent as JSON with a Content-Type of application/json. */
    json?: unknown;
    /** Milliseconds; default 30000, at most 300000. */
    timeout?: number;
    /** Reject when the status is not 2xx. */
    check?: boolean;
  }

  interface HttpResponse {
    readonly status: number;
    /** The status is 2xx. */
    readonly ok: boolean;
    /** The final URL, after redirects. */
    readonly url: string;
    /** Header names in lower case. */
    readonly headers: Readonly<Record<string, string>>;
    text(): string;
    json(): any;
    bytes(): Uint8Array;
  }

  interface Ui {
    alert(message: string, detail?: string): void;
    confirm(message: string, detail?: string): boolean;
    /** null when cancelled. */
    prompt(message: string, initial?: string): string | null;
    /** A searchable list; returns the chosen entry itself, or null when cancelled. */
    choose<T extends Choice>(entries: readonly T[], options?: { title?: string; placeholder?: string }): T | null;
    /** Several inputs in one dialog; returns values by field id, or null when
     *  cancelled. Numbers that don't parse come back as null. */
    form(fields: readonly FormField[], options?: { title?: string; message?: string }): Record<string, string | number | boolean | null> | null;
    /** A floating panel with a title, a progress bar and a status line. It
     *  isn't modal: close it when done, or use withProgress. */
    progress(options?: string | ProgressOptions): Progress;
    /** Runs `work` with a progress panel and closes the panel afterwards,
     *  even when `work` throws. */
    withProgress<T>(options: string | ProgressOptions, work: (progress: Progress) => T | Promise<T>): Promise<T>;
    /** A message that fades after `timeout` ms (default 2000, kept within 500–10000). */
    toast(text: unknown, timeout?: number): void;
    clipboard: string;
  }

  interface Command {
    /** Letters, digits, ".", "_" or "-". */
    id: string;
    title?: string;
    run(): unknown;
  }

  interface ToolbarEvent {
    readonly type: "toolbar";
    readonly id: string;
    /** The active pane in the window whose button was clicked. */
    readonly pane: Pane;
  }

  interface Toolbar {
    /** Handles clicks on a button defined in Settings; returns an unsubscribe function. */
    on(id: string, run: (event: ToolbarEvent) => unknown): () => void;
    /** Places the button in every window's toolbar. */
    show(id: string): void;
    hide(id: string): void;
    isVisible(id: string): boolean;
  }

  interface Column {
    /** Letters, digits, ".", "_" or "-"; the column's id is "script.<id>". */
    id: string;
    title?: string;
    /** Points; default 100. */
    width?: number;
    align?: "left" | "right" | "center";
    value(item: FileItem): string | number | Date | null | undefined | Promise<string | number | Date | null | undefined>;
  }

  interface PaneEvent { readonly type: string; readonly pane: Pane }
  interface NavigateEvent extends PaneEvent { readonly type: "navigate"; readonly path: string }
  interface SelectionChangeEvent extends PaneEvent { readonly type: "selectionChange" }
  interface ActivateEvent extends PaneEvent { readonly type: "activate" }
  /** A volume was mounted, such as an external drive or disk image. */
  interface VolumeMountEvent {
    readonly type: "volumeMount";
    /** The mount point, e.g. "/Volumes/My SSD". */
    readonly path: string;
    readonly name: string;
    readonly ejectable: boolean;
    readonly removable: boolean;
    readonly internal: boolean;
    readonly local: boolean;
    /** The volume format, or null when it cannot be read. */
    readonly fileSystem: string | null;
    /** Capacity and remaining space, in bytes. */
    readonly total: number;
    readonly free: number;
  }
  /** A volume was unmounted, such as an external drive being unplugged. */
  interface VolumeUnmountEvent {
    readonly type: "volumeUnmount";
    /** The mount point, e.g. "/Volumes/My SSD". */
    readonly path: string;
    /** The last path component, used as the volume's name. */
    readonly name: string;
  }
  interface FileOperationEvent extends Readonly<Report> {
    readonly type: "fileOperation";
    readonly kind: "copy" | "move" | "duplicate" | "trash" | "delete" | "rename" | "newFolder" | "alias" | "symlink" | (string & {});
  }

  interface Events {
    navigate: NavigateEvent;
    selectionChange: SelectionChangeEvent;
    activate: ActivateEvent;
    fileOperation: FileOperationEvent;
    beforeFileOperation: BeforeFileOperationEvent;
    tabOpen: TabEvent;
    tabClose: TabEvent;
    focusChange: FocusChangeEvent;
    /** Once, after scripts load when Lister starts (not on reloads). */
    appStart: { readonly type: "appStart" };
    volumeMount: VolumeMountEvent;
    volumeUnmount: VolumeUnmountEvent;
  }

  /** Listeners answer synchronously: return false (or { cancel: true }) to
   *  cancel, an object to change the operation, or nothing to leave it. */
  interface BeforeFileOperationEvent {
    readonly type: "beforeFileOperation";
    readonly kind: FileOperationEvent["kind"];
    readonly sources: readonly string[];
    readonly destination: string | null;
    readonly onConflict: Conflict;
  }

  type BeforeFileOperationAnswer = false | void | undefined | {
    cancel?: boolean;
    sources?: Files;
    destination?: Pane | string;
    onConflict?: Conflict;
  };

  interface TabEvent extends PaneEvent {
    readonly type: "tabOpen" | "tabClose";
    /** The tab's position in the pane's tab bar. */
    readonly index: number;
    /** The tab's folder. */
    readonly path: string;
  }

  /** Lister became or stopped being the focused app with a Lister window key. */
  interface FocusChangeEvent { readonly type: "focusChange"; readonly focused: boolean }

  interface ExecOptions {
    /** Working folder; ~ and relative paths allowed. Defaults to the active pane's folder. */
    cwd?: string;
    /** Added to (and overriding) Lister's environment. */
    env?: Record<string, string>;
    /** Text written to the program's standard input. */
    input?: string;
    /** Milliseconds before the program is terminated. */
    timeout?: number;
    /** Throw (or reject) when the program does not exit with code 0. */
    check?: boolean;
  }

  interface ExecResult {
    readonly args: readonly string[];
    /** The exit code; -1 when killed by a signal. */
    readonly code: number;
    readonly signal: number | null;
    readonly stdout: string;
    readonly stderr: string;
    readonly timedOut: boolean;
    /** Exited with code 0 in time. */
    readonly ok: boolean;
  }

  interface TextHelpers {
    /** The string as UTF-8 bytes. */
    encodeUtf8(text: string): Uint8Array;
    /** UTF-8 bytes as a string; invalid sequences become U+FFFD. */
    decodeUtf8(bytes: ArrayBufferView | ArrayBuffer): string;
  }

  /** Lexical POSIX path helpers; no folder is read and links are not followed. */
  interface PathHelpers {
    /** Joins parts with "/" and resolves ".", ".." and repeated slashes. */
    join(...parts: string[]): string;
    normalize(path: string): string;
    /** The parent, or "." for a bare name; "/" stays "/". */
    dirname(path: string): string;
    /** The last component, with an optional suffix such as ".txt" removed. */
    basename(path: string, suffix?: string): string;
    /** Without the dot; "" for none and for dotfiles such as ".gitignore". */
    extension(path: string): string;
    isAbsolute(path: string): boolean;
    /** Expands ~ and makes `path` absolute; relative paths use `base`, or the
     *  active pane's folder when it is omitted. */
    resolve(path: string, base?: string): string;
    /** The path from `from` to `to`; `to` when they have different roots. */
    relative(from: string, to: string): string;
    /** Whether `child` is below `parent` after normalization. Symlinks are not
     *  followed, so a link that points outside still counts as inside. */
    isInside(parent: string, child: string, options?: { includeSelf?: boolean }): boolean;
  }

  interface Api {
    readonly version: 1;
    readonly panes: readonly [Pane, Pane];
    readonly activePane: Pane;
    readonly otherPane: Pane;
    isDual: boolean;
    showsTree: boolean;
    showsHidden: boolean;
    readonly fs: Fs;
    readonly ui: Ui;
    readonly text: TextHelpers;
    readonly path: PathHelpers;
    readonly commands: { register(command: Command): void };
    readonly toolbar: Toolbar;
    readonly columns: { add(column: Column): void };
    /** Runs Opus commands; returns the report summary. */
    opus(text: string): string;
    wait(milliseconds: number): Promise<void>;
    /** A small fetch for http and https URLs. Rejects on network errors (and,
     *  with `check`, on non-2xx answers). Needs Settings → Scripts → network access. */
    http(url: string, options?: HttpOptions): Promise<HttpResponse>;
    /**
     * Runs a program without a shell, like Python's subprocess.run:
     * `await lister.exec(["git", "status", "--short"], { cwd: pane.path })`.
     * Rejects if the program cannot be started, or (with `check`) fails.
     */
    exec(args: readonly string[], options?: ExecOptions): Promise<ExecResult>;
    /**
     * Like exec, but blocks Lister until the program ends: keep it short.
     * The timeout defaults to 10 s and is kept within 60 s.
     */
    execSync(args: readonly string[], options?: ExecOptions): ExecResult;
    readonly env: Readonly<Record<string, string>>;
    log(...values: unknown[]): void;
    /** Returns a function that removes the listener. */
    on<E extends keyof Events>(event: E, listener: (event: Events[E]) => unknown): () => void;
    off<E extends keyof Events>(event: E, listener: (event: Events[E]) => unknown): void;
  }
}

declare const lister: Lister.Api;

/** Encodes a binary string (one character per byte, 0–255) as Base64.
 *  Throws an InvalidCharacterError for characters outside Latin-1; encode
 *  text as UTF-8 bytes first when it has other characters. */
declare function btoa(value: string): string;

/** Decodes Base64 to a binary string (one character per byte, 0–255).
 *  ASCII whitespace is ignored and padding is optional. Throws an
 *  InvalidCharacterError for invalid input. */
declare function atob(value: string): string;

declare const console: {
  log(...values: unknown[]): void;
  info(...values: unknown[]): void;
  warn(...values: unknown[]): void;
  error(...values: unknown[]): void;
};

"""#
}
