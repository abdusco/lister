# Settings survey

What Directory Opus 13 lets you configure, and what Lister offers. Sources: the
manual's `preferences`, `preferences_categories__*` and `customize__the_customize_dialog__keys`
pages (mirrored in `reference/manual/`).

## How Opus is organised

Opus has two places for settings.

- **Preferences** (about 20 categories, 150-odd pages). Most pages need OK or Apply;
  the cosmetic ones (colours, fonts) apply immediately and carry an auto-apply mark.
  It has page search (F3), starred favourite pages, per-page and global
  revert and factory reset, backup and restore, and `Prefs PAGE=` to open a page.
- **Customize** (Toolbars, Menus, Keys, User Commands). Hotkeys live here, not in Preferences.

Lister follows the Mac convention instead: a toolbar-tabbed Settings window
(⌘,), every change applied as it is made, no OK or Apply. `Prefs PAGE=<name>`
opens a tab.

## Preferences categories

| Opus category | What is in it | Lister |
|---|---|---|
| Launching Opus | explorer replacement, startup, shutdown, taskbar/desktop launch | Not applicable on macOS |
| Folders | automatic reading, folder formats and auto formats, folder sizes, special and virtual folders, network servers, folder images | **Saved** tab: forget remembered folder formats. Sizes: General. Formats themselves are remembered automatically (200 folders) |
| Folder Tabs | tab bar look, locking, groups, options | Not yet |
| Folder Tree | contents, expand/collapse, appearance, sorting | Sidebar only; no options yet |
| Frequently Used Paths | favourites, recent list, paired folders, aliases, home folder, SmartFavorites | **Favourites** tab edits the sidebar list as paths; the sidebar itself supports drop-to-add, drag reordering, Delete/context-menu removal and custom folder icons. The rest not yet |
| File Displays | mouse and single-click, navigation, options, folder expansion, status bar, title bar, tab key | **General**: expandable folders. Status bar definition is `Set STATUSBAR`. Rest not yet |
| File Display Modes | details, power, thumbnails, tiles | Details, List, Icons and Columns exist; no options pages |
| File Display Columns | columns, appearance, filenames, icons, evaluator columns | Column menu on the Details header (Tags column). No pages |
| Filtering and Sorting | filter bar, global and permanent filters, find-as-you-type, quick keys, sorting | **General**: folders first, case-sensitive sort, show hidden. **Saved** tab: saved filters. FAYT modes are not configurable |
| File Operations | copying (confirmations, attributes, metadata), deleting, renaming control keys, logging, progress, options | **General**: ask before deleting. **Saved** tab: rename presets. Rest not yet |
| Labels | label definitions, assignments, options | Labels are Finder tags; nothing to configure |
| Colors and Fonts | colours, dark mode, fonts, themes | Follows macOS appearance; not configurable |
| Toolbars | sets, icons, appearance, floating | Not yet |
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

### How keys behave in Lister

- Every menu command can be given keys; the list is built from the menus.
- A key with ⌘, ⌥ or ⌃ is the menu item's own key equivalent, so the menu shows it.
- Bare keys and ⇧-keys (F-keys, Return, Backspace, Space, arrows, Tab) run only while a
  file display has focus, so typing in text fields is never taken over. Binding a plain
  letter does take it from find-as-you-type.
- System commands (Quit, Hide, Cut/Copy/Paste, Undo, Minimize…) are reserved and cannot be reassigned.
- If two commands share a key, the first in the list runs.

## Built here

| Tab | Controls |
|---|---|
| General | Show hidden files · Folders before files · Case-sensitive sorting · Show folder sizes · Expandable folders · Ask before deleting permanently. Trash is immediate and undoable. |
| System | Default folder viewer (Lister/Finder) · Reveal files from other apps in Lister (`NSFileViewer`) · Open folders from other apps in current tab / new tab / new window · Keep running without windows · Open at login. Opus's "Launching Opus" page, Mac idiom; see `docs/default-file-manager.md` |
| Favourites | Sidebar favourite folders, one path per line |
| Saved | Saved filters (remove) · Rename presets (remove) · Forget folder formats |
| Hotkeys | The Keys page above |

## Next, in order of value

1. Folder Tabs options and tab-group saving.
2. Command editor for hotkey-only user commands (needs the macro/function builder).
3. File Operations: confirmations for overwrite and merge, "deselect files used in functions", logging.
4. File Displays: mouse options (single-click mode, hover to switch source), navigation options (select previous folder, ".." item).
5. Status bar and column editors.
