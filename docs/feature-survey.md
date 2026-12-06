# Directory Opus feature survey

Maps the Opus manual to what Lister implements. This page is about status and
gaps; for how each feature works from a user's point of view, follow the
**Guide** links into [FEATURES.md](../FEATURES.md).

Source: the official manual, mirrored as DokuWiki raw text in
`reference/manual/` (967 pages, gitignored, fetched from `docs.dopus.com` with
`?do=export_raw`). Page names below are file stems in that folder, with `__`
standing for `:`.

Status: **done** = in the app and checked, **part** = some of it, **todo** =
not started, **n/a** = no Mac equivalent worth building.

| Manual namespace           | Pages                                                     |
| -------------------------- | --------------------------------------------------------- |
| `reference`                | 398 (internal commands 38, control codes, argument types) |
| `preferences`              | 178 (20 categories)                                       |
| `basic_concepts`           | 87                                                        |
| `scripting`                | 64                                                        |
| `file_operations`          | 63                                                        |
| `release_history`          | 55                                                        |
| `customize`                | 35                                                        |
| `evaluator`                | 27                                                        |
| `additional_functionality` | 25                                                        |
| `ftp`, `file_types`        | 18, 11                                                    |

## The Lister (`basic_concepts__the_lister__*`)

| Feature | Status | Missing / notes | Guide |
| ------- | ------ | --------------- | ----- |
| Dual display, source/destination | done | | [Dual pane](../FEATURES.md#dual-pane) |
| Single display | done | Horizontal layout and cross-window source/destination | [Dual pane](../FEATURES.md#dual-pane) |
| Navigation lock | done | | [Navigation lock](../FEATURES.md#navigation-lock) |
| Folder tabs | done | Linked tabs, tab groups (`tabs__*`); option to close locked tabs individually, bulk locking, auto home reset on switching, `Go TABLOCK` arguments | [Folder tabs](../FEATURES.md#folder-tabs), [Locked tabs](../FEATURES.md#locked-tabs) |
| Folder tree | done | One sidebar rather than Opus's per-pane tree | [Sidebar](../FEATURES.md#sidebar) |
| Status bar and its code language | done | | [Status bar](../FEATURES.md#status-bar) |
| Location bar / breadcrumbs | done | Editable path with local completion, quick locations and aliases; no remote completion | [Quick Go](../FEATURES.md#quick-go-and-quick-locations) |
| Back / forward / up | done | Fresh complete listings; basic-record prefetch with up to four workers reading full per-file metadata for ordinary local folders, bounded process-wide native Kind-description cache keyed by resolved UTI for ordinary files (restart invalidation), locale folding reused within each sort, and only the active file view populated | [Moving around](../FEATURES.md#moving-around) |
| Favorites, SmartFavorites, recent/history | part | SmartFavorites, branches, separators/headings, favourite files, favourite hotkeys, richer history lists | [Sidebar](../FEATURES.md#sidebar) |
| Paired folders, aliases, home folder | part | Paired folders (`navigation__paired_folders`) | |
| Drive buttons and lists | part | Volumes are in the sidebar only | [Sidebar](../FEATURES.md#sidebar) |
| View modes | part | Thumbnails done (64–256 pt, pinch to resize). Missing: tiles, power mode, thumbnail borders/folder contents | [View modes](../FEATURES.md#view-modes), [Thumbnails](../FEATURES.md#thumbnails), [Zoom](../FEATURES.md#zoom) |
| Filter bar | part | A full filter builder | [Quick filter](../FEATURES.md#quick-filter) |
| Find-as-you-type | done | | [Find as you type](../FEATURES.md#find-as-you-type) |
| Viewer pane | part | Toggleable, resizable panel right of the panes with a saved state; previews the selected file with Quick Look; source and unknown-type text files are detected by content and shown as selectable text; an info strip above the preview shows name, kind, size, image pixel size and date; SQLite files (by header) show their schema; types Quick Look can't render get a message plus an `ffprobe` or `file` summary. Missing: hex view, fit/zoom/rotate, placement at the bottom, previews for remote and archive files | [Viewer pane](../FEATURES.md#viewer-pane) |
| Metadata pane | todo | `metadata_pane` | |
| Utility panel | part | Find, Synchronize and Jobs exist; Opus's shared utility tabs and other tools | [Find Files](../FEATURES.md#find-files) |
| Layouts, styles, themes | part | Named workspaces save pane and tab arrangements; Settings shows the selected snapshot's layout, tab paths, active tabs, locks and homes; no full Opus layouts, styles or themes | [Workspaces](../FEATURES.md#workspaces) |
| Toolbars, dynamic toolbars | part | Custom buttons defined in Settings for scripts, with show/hide. Missing: named toolbar sets, toolbar filter fields, other toolbar types | [Toolbar](../FEATURES.md#toolbar) |
| Command palette | done | | [Command palette](../FEATURES.md#command-palette) |
| External change detection | done | Details refreshes use stable-edge row diffs for unchanged identities and contiguous insertions/removals; visible-row metadata comparisons translate edit indexes rather than building a whole-folder URL lookup | [Live updates](../FEATURES.md#live-updates) |
| Context menus | part | Customisable and per-file-type menus; Power Mode right-button selection modes | [Context menus](../FEATURES.md#context-menus) |

## Selecting, sorting, grouping

| Feature | Status | Missing / notes | Guide |
| ------- | ------ | --------------- | ----- |
| Select all / none / invert | done | | [Select commands](../FEATURES.md#select-commands) |
| Select by pattern, deselect | done | | [Select commands](../FEATURES.md#select-commands) |
| Advanced selection (size, date, type, filters) | todo | `advanced_selection` dialog | |
| `Select` command arguments | part | `NEXT=mark/row/sortfield`, `DUPES`, `PATH` | [Opus commands](../FEATURES.md#opus-commands) |
| Checkbox mode | done | | [Checkbox mode](../FEATURES.md#checkbox-mode) |
| Single-click mode | todo | | |
| Sort by column | done | | [View modes](../FEATURES.md#view-modes) |
| Details columns | done | Visible columns, order and widths are automatically remembered per folder | [Details columns](../FEATURES.md#details-columns), [Relative size graphs](../FEATURES.md#relative-size-graphs) |
| Grouping | done | Details view only | [Grouping](../FEATURES.md#grouping) |
| Manual sorting | todo | `manual_sorting` | |
| Folder formats | part | Folder Format panel (Cmd-J) edits view, sort, grouping and columns live; formats are saved per folder (optionally with sub-folders) or as the User Default, plus session-only auto-remembered formats and Format Lock. No favourite, content-type or folder-type formats, and no filters in a format | [Folder Format](../FEATURES.md#folder-format) |
| Expandable folders | done | Details view only | [Expandable folders](../FEATURES.md#expandable-folders) |
| Flat View | part | Grouped mode; the Recreate/Same Folder copy choice | [Flat View](../FEATURES.md#flat-view) |
| Folder sizes | done | | [Folder sizes](../FEATURES.md#folder-sizes) |

Note: `COMPARE`, `UNMATCHED` and `NEWER` are **not** Select arguments. Our
compare-with-other-pane commands are menu-only; Opus's equivalents are
`SOURCETODEST` / `DESTTOSOURCE`.

## Searching

| Feature | Status | Missing / notes | Guide |
| ------- | ------ | --------------- | ----- |
| Quick filter | done | | [Quick filter](../FEATURES.md#quick-filter) |
| Show Everything | done | | [Show Everything](../FEATURES.md#show-everything) |
| Toolbar filter fields | todo | | |
| Find Files | part | Advanced mode's filter expressions | [Find Files](../FEATURES.md#find-files) |
| Duplicate file finder | part | Only selects duplicates in a pane; no folder search or report | [Duplicates](../FEATURES.md#duplicates) |

## File operations (`file_operations__*`)

| Feature | Status | Missing / notes | Guide |
| ------- | ------ | --------------- | ----- |
| Copy, move, delete, new folder | done | | [Copy, move, delete, new folder](../FEATURES.md#copy-move-delete-new-folder) |
| Drag and drop | done | In-pane server items can be dropped into local panes; folders dropped on empty tab-strip space open as tabs; customisable file-type drop menus missing | [Drag and drop](../FEATURES.md#drag-and-drop) |
| Copy queues, ghost files, jobs bar | done | Per-disk copy queues as in Opus (trash, delete, rename, links and same-volume moves skip them; jobs touching a queued job's files wait for it), pausing hands the queue on, Run Now, compact expandable jobs bar with per-item transfer status, byte progress, transfer speed, estimated time and pause/resume, ghost items in the destination | [Copy progress](../FEATURES.md#copy-progress-pause-and-ghost-files) |
| Confirm replace dialog | part | `the_confirm_file_replace_dialog` options; per-item dialog with side-by-side comparison, Replace, Keep Both (Rename New), Rename Old, Keep Newer, Skip, typed name and apply-to-all, large previews with Quick Look. Missing: Skip Identical, rename presets | [Name conflicts](../FEATURES.md#name-conflicts) |
| Synchronize / copy updated files | done | No "copy updated files" option | [Synchronize](../FEATURES.md#synchronize) |
| Secure delete | n/a | No useful modern Mac equivalent | |
| Undo | part | Session only; no Undo List/Log UI or metadata undo | [Undo](../FEATURES.md#undo) |
| Batch rename | part | Macros and macro builder, scripts, metadata, sub-folders, "rename matching as one", "hide unaffected" | [Batch rename](../FEATURES.md#batch-rename) |
| Inline rename | done | Rename into other folders, auto-number on clash, suggestions, rename-all-at-once, configurable control keys | [Inline rename](../FEATURES.md#inline-rename), [While renaming in place](../FEATURES.md#while-renaming-in-place) |
| Attributes, timestamps (`SetAttr`) | done | | [Attributes and dates](../FEATURES.md#attributes-and-dates) |
| Archives | done | Read-only inside archives | [Archives](../FEATURES.md#archives) |
| Metadata editing | todo | `editing_metadata__*` | |
| Labels, file descriptions | done | Wildcard/path labels, label icons, status icons, pin to top | [Labels and tags](../FEATURES.md#labels-and-tags) |
| Filtered operations | todo | `filtered_operations__*` | |
| UAC / administrator mode | n/a | | |

## Virtual file system (`basic_concepts__virtual_file_system__*`)

Archives are done ([Archives](../FEATURES.md#archives)). FTP and SFTP
(`ftp`) and WebDAV over `dav(s)://` are browsed in the pane; SMB and
`http(s)://` WebDAV are mounted by macOS
([Servers](../FEATURES.md#servers-sftp-ftp-smb-and-webdav)). MTP, libraries,
collections (`file_collections`) and system virtual folders are todo; MTP,
libraries and system folders have no counterpart on a Mac.

| Feature | Status | Notes | User docs |
| ------- | ------ | ----- | --------- |
| FTP / SFTP | done | SFTP over the system `ssh` (password, key, SSH config/agent); FTP/FTPS over `curl`. No server-side symlink creation, no live updates, no undo, no Opus FTP address book | [Servers](../FEATURES.md#servers-sftp-ftp-smb-and-webdav) |
| WebDAV (in pane) | done | Own client over `URLSession` (`dav://`, `davs://`): one `PROPFIND` per folder, GET/PUT with progress, MKCOL, DELETE, MOVE, COPY on the server. Basic/Digest sign-in. No locking, no live updates, no undo; opening a file edits a downloaded copy | [Servers](../FEATURES.md#servers-sftp-ftp-smb-and-webdav) |
| SMB / WebDAV (mounted) | done | Mounted with NetFS, then ordinary folders. A mounted WebDAV folder is read a file at a time by macOS, so huge folders are slow; `dav(s)://` avoids that | [Servers](../FEATURES.md#servers-sftp-ftp-smb-and-webdav) |

## Additional functionality (`additional_functionality__*`)

| Feature | Status | Missing / notes |
| ------- | ------ | --------------- |
| Image viewer, image conversion | todo | Quick Look covers preview |
| Split / join files | todo | |
| Print folder | todo | |
| Links and junctions | part | Symlinks and aliases shown and opened; File ▸ Make Alias / Make Symbolic Link (here or in the other pane), Show Original, Option-Cmd drag, `Copy MAKELINK`. No hard links, relative links or link editing |
| Filetype summary | todo | |
| CLI | todo | |
| System-wide hotkeys, floating toolbars | todo | |
| Task manager | todo | |
| Debug log (Opus Output window / script log) | part | Window ▸ Debug Log: in-memory log of server connections and failures (with ssh/curl output), file operation failures and command results; level, category and text filters, Copy, Clear. Not saved between launches; no script `Log` command | [Debug log](../FEATURES.md#debug-log) |
| Everything integration, USB export, crash logs, update checker, sounds | n/a | |

## Customization and scripting

| Feature | Status | Missing / notes | Guide |
| ------- | ------ | --------------- | ----- |
| Opus command language | part | See the internal commands list below and `docs/opus-command-language.md` | [Opus commands](../FEATURES.md#opus-commands) |
| Customize dialog: commands, keys, toolbars, menus | part | Keys done (Settings → Hotkeys) and custom toolbar buttons done (Settings → Toolbars); menus todo | [Keyboard shortcuts](../FEATURES.md#keyboard-shortcuts) |
| User-defined commands and buttons | part | Commands: JavaScript files in the Scripts folder register commands for the Scripts menu, palette and hotkeys. Buttons: defined in Settings → Toolbars and handled by scripts; named toolbar sets still todo | [Script commands](../FEATURES.md#script-commands) |
| File types (actions, context menus) | todo | Mac idiom: Launch Services plus user-defined open-with | |
| Replacing Explorer / default file manager | done | Mac idiom; Finder keeps the Desktop, Trash and Open/Save panels | [Default file manager](../FEATURES.md#default-file-manager) |
| Scripting (JScript, VBScript) | part | JavaScriptCore instead: `lister` object model (panes, items, selection, navigation, `fs` jobs, prompts, `lister.opus`), console in Run Function, `--script` for self-tests, 10 s watchdog, Scripts folder with permission prompts and registered commands in the menu/palette/hotkeys, toasts, events (`navigate`, `selectionChange`, `activate`, `fileOperation`, `beforeFileOperation` with cancel/change, `tabOpen`, `tabClose`, `focusChange`, `appStart`), pane tabs (`tabs`, `openTab`, `activateTab`, `closeTab`), script columns in Details view, `lister.d.ts`/`jsconfig.json` for editors, debugging in Safari's Web Inspector, running programs (`exec`, `execSync`), direct file access (text, JSON, bytes, background `hash` and `walk`), `lister.http`, `ui.choose`/`ui.form` dialogs, Settings → Scripts (folder, startup loading, automatic reload, program and network permissions). Todo: sorting by script columns. See `docs/scripting.md` | [JavaScript](../FEATURES.md#javascript) |
| Evaluator | part | Expressions, if/else, ternary, ~40 functions; no loops, maps or arrays | |

Internal commands (`reference__command_reference__internal_commands__*`):
done in some form: Clipboard, Close, Copy, CreateFolder, Delete, Find, Go,
Properties, Rename, Select, Set, SetAttr, Undo. Not started: CLI, ContextMenu,
Favorites, FileType, GetSizes, Help, Image, Join, Marker, Play, Prefs, Print,
Recent, Show, Split, Toolbar.

## Preferences (`preferences__preferences_categories__*`)

20 categories in Opus; Lister's Settings window covers a small part. See
`docs/settings-survey.md` for the category-by-category comparison and
[Settings](../FEATURES.md#settings) for what users can change.
The native Settings window uses sidebar categories and scrollable pages, with
consistent window dimensions across category changes.

## Suggested order

1. Advanced Find: filter-clause expressions.
2. The rest of `Select` (`NEXT` variants, `DUPES`, `PATH`).
3. Paired folders, recent/history lists, linked tabs and tab groups.
4. User-editable toolbars, user-defined commands and file types.
5. Metadata editing, advanced selection and filtered operations.
6. Remote folders beyond SFTP/FTP/SMB/WebDAV (cloud storage), and a saved
   server address book.
7. Image viewer, split/join, print folder and filetype summary.
