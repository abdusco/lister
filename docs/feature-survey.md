# Directory Opus feature survey

Source: the official manual, mirrored as DokuWiki raw text in
`reference/manual/` (967 pages, gitignored). The 13.25 installer has no local
help file — Opus 13's manual is online only (`docs.dopus.com`) — so the mirror
was fetched with `?do=export_raw`. Page names below are file stems in that
folder, with `__` standing for `:`.

Status: **done** = in the app and checked, **part** = some of it, **todo** =
not started. "Mac idiom" notes where the port should not copy Windows.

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

| Feature                                         | Status | Notes                                                                                    |
| ----------------------------------------------- | ------ | ---------------------------------------------------------------------------------------- |
| Dual display, source/destination                | done   | `source_and_destination`, `dual_display`                                                 |
| Single display                                 | done   | View → Dual Pane; `Set DUAL=on/off/toggle`, `left/right`, `source/dest`, `remember`. Single-display Copy/Move prompts for a folder. Horizontal layout and cross-window source/destination modes remain unimplemented. |
| Dual display navigation lock                    | done   | `dual_display__navigation_lock`; bases reset on tab changes, with reset/off/ignore when a counterpart is missing |
| Folder tabs                                     | done   | Closing a pane's last tab switches to single pane; the last visible tab is protected. Reopening dual pane clones the current tab. Linked, locked tabs and tab groups are todo (`tabs__*`). |
| Folder tree                                     | done   | the sidebar; Opus's tree is per-pane, ours is one sidebar                                |
| Status bar with Opus's code language            | done   | `status_bar`, `reference__status_bar_codes`                                              |
| Location bar / breadcrumbs                      | done   | `navigation__breadcrumbs_location_field`                                                 |
| Back / forward / up                             | done   |                                                                                          |
| Favorites, SmartFavorites, recent/history lists | part   | favourites in the sidebar; `navigation__recent_and_history_lists`, `smartfavorites` todo |
| Paired folders, aliases, home folder            | todo   |                                                                                          |
| Drive buttons and lists                         | part   | volumes in the sidebar                                                                   |
| View modes (details, list, icons)               | part   | `view_modes` also has thumbnails, tiles, power mode                                      |
| Filter bar                                      | part   | options, file types, hide files/folders done; Evaluator, saved filters todo              |
| Find-as-you-type                                | todo   | `find-as-you-type_field`                                                                 |
| Viewer pane                                     | todo   | Quick Look is the Mac idiom; an in-window pane is todo                                   |
| Metadata pane                                   | todo   | `metadata_pane`                                                                          |
| Utility panel (find, jobs, etc.)                | todo   | `utility_panel`                                                                          |
| Layouts, styles, themes                         | todo   | `layouts`, `styles`, `themes`                                                            |
| Toolbars, dynamic toolbars                      | part   | toolbar exists; user-editable toolbars todo                                              |

## Selecting, sorting, grouping

| Feature                                        | Status                                          | Notes                                                                                                                                                                                                                                              |
| ---------------------------------------------- | ----------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Select all / none / invert                     | done                                            |                                                                                                                                                                                                                                                    |
| Select by pattern, deselect                    | done                                            | `simple_wildcard_selection`                                                                                                                                                                                                                        |
| Advanced selection (size, date, type, filters) | todo                                            | `advanced_selection`                                                                                                                                                                                                                               |
| `Select` command arguments                     | part                                            | the manual lists 55; we handle ALL, INVERT, NONE, PATTERN, DESELECT, ADD. Still to do: ALLDIRS, ALLFILES, CASE, REGEXP, DATE, SIZE, TYPE, RANGE, DUPES, SIMILAR, SOURCETODEST, DESTTOSOURCE, FIRST/LAST/NEXT/PREV, SAVE/RESTORE, HIDESEL/HIDEUNSEL |
| Checkbox mode, single-click mode               | todo                                            | `selecting_with_the_mouse_and_keyboard__*`                                                                                                                                                                                                         |
| Sort by column                                 | done                                            |                                                                                                                                                                                                                                                    |
| Grouping                                       | done (Details view)                             | `sorting_and_grouping`                                                                                                                                                                                                                             |
| Manual sorting                                 | todo                                            | `manual_sorting`                                                                                                                                                                                                                                   |
| Folder formats (per-folder columns/sort/view)  | partial: auto-remembered view+sort, format lock | `folder_options__*`; a good Mac fit as per-folder view settings                                                                                                                                                                                    |
| Expandable folders                             | done (Details view)                             | `expandable_folders`; NSOutlineView                                                                                                                                                                                                                |
| Flat View                                      | part                                            | Mixed and Mixed (No Folders); Grouped, and the Recreate/Same Folder copy choice, todo                                                                                                                                                              |
| Folder sizes                                   | done                                            | `folder_sizes`                                                                                                                                                                                                                                     |

Note: the keywords `COMPARE`, `UNMATCHED` and `NEWER` are **not** Select
arguments. Our compare-with-other-pane commands are menu-only; Opus's
equivalents are `SOURCETODEST` / `DESTTOSOURCE` (select what is selected in the
other pane).

## Searching

| Feature                          | Status | Notes                                                                                                                                                      |
| -------------------------------- | ------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Quick filter                     | done   |                                                                                                                                                            |
| Show Everything                  | done   | `show_everything`                                                                                                                                          |
| Toolbar filter fields            | todo   |                                                                                                                                                            |
| Find Files (simple and advanced) | todo   | `find_files`, `find_files__advanced_find`; the next one planned. Spotlight (`NSMetadataQuery`) is the Mac counterpart of "Windows search" and "Everything" |
| Duplicate file finder            | part   | selects duplicates in the pane; the real one searches folders and reports (`additional_functionality__duplicate_file_finder`)                              |

## File operations (`file_operations__*`)

| Feature                            | Status                                                     | Notes                                                                                                                                                                                                                                                                          |
| ---------------------------------- | ---------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Copy, move, delete, new folder     | done                                                       |                                                                                                                                                                                                                                                                                |
| Drag and drop                      | part                                                       |                                                                                                                                                                                                                                                                                |
| Copy queues, ghost files, jobs bar | partial (serial queue and jobs bar; no ghost files)        | `copy_queues`, `the_jobs_bar`                                                                                                                                                                                                                                                  |
| Confirm replace dialog             | part                                                       | `the_confirm_file_replace_dialog`                                                                                                                                                                                                                                              |
| Synchronize / copy updated files   | done (panel; no copy-updated-files option)                 | `copying_updated_files__synchronize`                                                                                                                                                                                                                                           |
| Secure delete                      | todo                                                       | (no modern Mac equivalent; low value)                                                                                                                                                                                                                                          |
| Undo                               | part                                                       | Session-only sequential ⌘Z/⌘⇧Z for Trash, rename (including batch/cyclic renames), move, copy, duplicate and new folder. Undo never overwrites an occupied path. Replaced destinations are kept in Trash for restoration. No Undo List/Log UI or metadata undo yet (`tracking_and_undoing_file_operations`). |
| Batch rename                       | part                                                       | modes, capitalization, numbering with `[#]`, clash detection, preview done. Still to do: presets, macros and the macro builder, scripts, rename with metadata, sub-folders, "Rename matching filenames as one", "Hide unaffected items" (`renaming_files__advanced_rename__*`) |
| Inline rename                      | done                                                       | `inline_rename`                                                                                                                                                                                                                                                                |
| Attributes, timestamps (`SetAttr`) | done (locked/hidden, times, Finder comment)                | `changing_attributes`, `time_shifting`                                                                                                                                                                                                                                         |
| Archives (zip, 7z, rar, tar)       | done (browse by unpacking, add, extract; read-only inside) | `creating_archives`, `virtual_file_system__archives`; Mac idiom: `ditto`/Archive Utility formats plus libarchive                                                                                                                                                               |
| Metadata editing                   | todo                                                       | `editing_metadata__*`                                                                                                                                                                                                                                                          |
| Labels, file descriptions          | done (Finder tags, Finder comments)                        | `labels`, `file_descriptions`; Mac idiom: Finder tags                                                                                                                                                                                                                          |
| Filtered operations                | todo                                                       | `filtered_operations__*`                                                                                                                                                                                                                                                       |
| UAC / administrator mode           | n/a                                                        |                                                                                                                                                                                                                                                                                |

## Virtual file system (`basic_concepts__virtual_file_system__*`)

Archives (browse as folders), FTP/SFTP (`ftp`), MTP, libraries, collections
(`file_collections`, stored queries), system virtual folders. All todo. The Mac
fit: archives as folders and SFTP/SMB are the useful ones; MTP, libraries and
system folders have no counterpart.

## Additional functionality (`additional_functionality__*`)

| Feature                                                                | Status                           |
| ---------------------------------------------------------------------- | -------------------------------- |
| Image viewer (QuickShow, marking), image conversion                    | todo (Quick Look covers preview) |
| Split / join files                                                     | todo                             |
| Print folder                                                           | todo                             |
| Links and junctions                                                    | todo (symlinks and aliases)      |
| Filetype summary                                                       | todo                             |
| CLI                                                                    | todo                             |
| System-wide hotkeys, floating toolbars                                 | todo                             |
| Task manager                                                           | todo                             |
| Everything integration, USB export, crash logs, update checker, sounds | n/a or low value                 |

## Customization and scripting

| Feature                                                   | Status                                                                         | Notes                                                                   |
| --------------------------------------------------------- | ------------------------------------------------------------------------------ | ----------------------------------------------------------------------- |
| Opus command language (`@` modifiers, commands)           | part                                                                           | parser and runner exist; 38 internal commands in the manual, see below  |
| Customize dialog: commands, keys, toolbars, context menus | todo                                                                           | `the_customize_dialog__*`                                               |
| User-defined commands and buttons                         | todo                                                                           | `creating_your_own_buttons__*`                                          |
| File types (actions, context menus)                       | todo                                                                           | `file_types__*`; Mac idiom: Launch Services plus user-defined open-with |
| Scripting (JScript, VBScript)                             | n/a                                                                            | Windows Script Host; a JavaScript engine (JavaScriptCore) is possible   |
| Evaluator                                                 | partial (expressions, if/else, ternary, ~40 functions; no loops, maps, arrays) | `evaluator`, 27 pages; needed by filters, status bar, conditions        |

Internal commands (`reference__command_reference__internal_commands__*`):
done in some form: Clipboard, Close, Copy, CreateFolder, Delete, Go, Properties,
Rename, Select, Set. Not started: CLI, ContextMenu, Favorites, FileType, Find,
GetSizes, Help, Image, Join, Marker, Play, Prefs, Print, Recent, SetAttr, Show,
Split, Toolbar, Undo.

## Preferences (`preferences__preferences_categories__*`)

20 categories: colors and fonts, file display columns, file display modes, file
displays, file operations, filtering and sorting, folder tabs, folder tree,
folders, frequently used paths, internet, labels, launching Opus, layouts and
styles, location bar, miscellaneous, toolbars, user interface, viewer, zip and
other archives. We have one Settings window covering a small part.

## Suggested order

1. **Find Files** (simple and advanced) on Spotlight, with a results lister.
2. The rest of `Select` (it is a documented argument list, cheap and testable).
3. Folder formats, grouping and Show Everything.
4. Expandable folders.
5. Archives as folders (browse and extract), then Add to Archive.
6. Copy queues / jobs bar and Synchronize.
7. SetAttr and timestamps; labels as Finder tags.
8. The Evaluator, then saved filters, advanced selection and filtered operations.
9. Rename presets and the macro builder.
