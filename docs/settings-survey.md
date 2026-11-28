# Settings survey

What Directory Opus 13 lets you configure, and what Lister offers. Sources: the
manual's `preferences`, `preferences_categories__*` and `customize__the_customize_dialog__keys`
pages (mirrored in `reference/manual/`). For what each Lister setting does from
a user's point of view, see [FEATURES.md](../FEATURES.md#settings).

## How Opus is organised

Opus has two places for settings.

- **Preferences** (about 20 categories, 150-odd pages). Most pages need OK or Apply;
  the cosmetic ones (colours, fonts) apply immediately and carry an auto-apply mark.
  It has page search (F3), starred favourite pages, per-page and global
  revert and factory reset, backup and restore, and `Prefs PAGE=` to open a page.
- **Customize** (Toolbars, Menus, Keys, User Commands). Hotkeys live here, not in Preferences.

Lister follows the Mac convention instead: a sidebar-navigated Settings window
(⌘,), every change applied as it is made, no OK or Apply. `Prefs PAGE=<name>`
opens a category.

## Preferences categories

| Opus category | What is in it | Lister |
|---|---|---|
| Launching Opus | explorer replacement, startup, shutdown, taskbar/desktop launch | Not applicable on macOS |
| Folders | automatic reading, folder formats and auto formats, folder sizes, special and virtual folders, network servers, folder images | **Saved** tab: remove saved path formats, forget the User Default and remembered formats. Formats are edited and saved from the Folder Format panel (Cmd-J); remembered formats keep 200 folders. Sizes: General. |
| Folder Tabs | tab bar look, locking, groups, options | Not yet |
| Folder Tree | contents, expand/collapse, appearance, sorting | Sidebar only; no options yet |
| Frequently Used Paths | favourites, recent list, paired folders, aliases, home folder, SmartFavorites | **Favourites** tab lists named favourites with Add, Remove, Change Folder, Sort, drag reordering, folder drops and auto-sort; missing folders show in red. The sidebar supports drop-to-add, drag reordering, Delete/context-menu removal and custom folder icons. Branches, separators, headings, favourite files and hotkeys, and the rest not yet |
| File Displays | mouse and single-click, navigation, options, folder expansion, status bar, title bar, tab key | **General**: expandable folders. Status bar definition is `Set STATUSBAR`. Rest not yet |
| File Display Modes | details, power, thumbnails, tiles | Details, List, Icons and Columns exist; no options pages |
| File Display Columns | columns, appearance, filenames, icons, evaluator columns | Column menu on the Details header (Tags column). No pages |
| Filtering and Sorting | filter bar, global and permanent filters, find-as-you-type, quick keys, sorting | **General**: folders first, case-sensitive sort, show hidden. **Saved** tab: saved filters. FAYT modes are not configurable |
| File Operations | copying (confirmations, attributes, metadata), deleting, renaming control keys, logging, progress, options | **General**: ask before deleting. **Hotkeys**: a Toast box per key. **Saved** tab: rename presets. Rest not yet |
| Labels | label definitions, assignments, options | **Labels** tab: label definitions (colours, bold, italic) and filter label assignments. Finder tags are shown as dots |
| Colors and Fonts | colours, dark mode, fonts, themes | Follows macOS appearance; not configurable |
| Toolbars | sets, icons, appearance, floating | **Toolbars** tab defines script buttons; double-click opens an editor for title, tooltip and SF Symbol (the system catalog is listed, filters by any part of the name, and previews the highlighted result), and the native **Customize Toolbar** handles placement. No named sets, appearance options or floating toolbars yet |
| Location Bar | path fields, completion, toolbars | Not yet |
| Layouts and Styles | layouts, styles, default Lister | Not yet |
| Viewer | viewer pane, standalone viewer, plugins | Quick Look is the viewer |
| Zip and Other Archives | zip options, plugins, context menu | Not yet |
| Internet | email, updates | Not applicable |
| Miscellaneous | advanced options, external tools, privacy, sounds, shell extensions | Not applicable or not yet |
| User Interface | language, spacing, transition animations | Not applicable |

## Keys (Customize ▸ Keys)

| Opus | Lister |
|---|---|
| Categories: Conflicts; Lister keys (hotkeys, toolbars, folder tree, quick keys, favourites); system-wide keys; viewer keys | **All Keys**, **Conflicts**, and one category per menu (File, Edit, View, Go, Tools, Lister) plus **File Display** for keys with no menu item |
| One row per key; a command with several keys has several rows | Same |
| Per-key enable checkbox | Same |
| Hotkey control: click and press the keys | Click the key button and press the keys. Esc cancels |
| Add Alternative, Remove, Original/Previous | **Add Alternative**, **Remove Key**, **Reset Command**, **Reset All…** |
| Add To Sequence (two-key sequences) | Not supported |
| Left/Right (key for one side only) | Not supported; keys act on the active pane |
| Filter by key and by command | One search field matches both. A key can be typed as `⇧⌘N` or `cmd+shift+n` |
| Conflict list | Conflicting keys are red with a tooltip naming the other command; Conflicts category; count in the status line |
| New hotkey-only commands (running a function) | Not yet. Needs a user-command editor |
| System-wide hotkeys, viewer hotkeys, media keys | Not supported |
| Export: importable format, CSV, text | **Export** ▸ Importable List (JSON), Comma-Separated, Text Format. **Import…** reads the JSON |
| Keys set elsewhere (toolbar buttons, favourites, quick keys) | Not applicable |

Keys bound without ⌘, ⌥ or ⌃ only fire while a file display has focus, system
commands (Quit, Cut/Copy/Paste, Undo…) are reserved, and when two commands
share a key the first in the list runs. The default keys are listed in
`FEATURES.md`.

## Built here

| Tab | Controls |
|---|---|
| General | Show hidden files · Folders before files · Case-sensitive sorting · Show folder sizes · Expandable folders · Relative size graphs (separate files/folders, behind Size column) · Icons/Thumbnails arrow wrapping and list thumbnails · Checkbox mode exit behaviour · Inline rename default selection and retain cursor · Ask before deleting permanently · Servers: use server commands for SFTP folders |
| Viewer | Viewer pane text size, plain text as selectable text, file info strip |
| System | Default folder viewer (Lister/Finder) · Reveal files from other apps in Lister (`NSFileViewer`) · Open folders from other apps in current tab / new tab / new window · Keep running without windows · New Lister when activated with no window in the current Space · Open at login. Opus's "Launching Opus" page, Mac idiom |
| Favourites | Sidebar favourites: names, folders, order, sort, auto-sort · Quick Locations and Quick Go favourites toggle |
| Saved | Saved filters (remove) · Rename presets (remove) · Saved folder formats (remove) · Forget folder formats · Forget default format |
| Workspaces | Named pane and tab arrangements: inspect layout, rename, remove |
| Labels | Label definitions and filter label assignments |
| Scripts | Scripts folder, startup loading, automatic reload, program and network permissions |
| Hotkeys | The Keys page above |
| Toolbars | Custom script toolbar buttons: add/remove; double-click edits title, tooltip and SF Symbol with suggestions; placement through **View → Customize Toolbar…** |

## Next, in order of value

1. Folder Tabs options and tab-group saving.
2. Command editor for hotkey-only user commands (needs the macro/function builder).
3. File Operations: confirmations for overwrite and merge, "deselect files used in functions", logging.
4. File Displays: mouse options (single-click mode, hover to switch source), navigation options (select previous folder, ".." item).
5. Status bar and column editors.
