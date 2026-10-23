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
| Folder tabs                                     | done   | Closing a pane's last tab switches to single pane; the last visible tab is protected. Reopening dual pane clones the current tab. Four lock modes are implemented. Linked tabs and tab groups remain todo (`tabs__*`). |
| Folder tree                                     | done   | the sidebar; Opus's tree is per-pane, ours is one sidebar                                |
| Status bar with Opus's code language            | done   | `status_bar`, `reference__status_bar_codes`                                              |
| Location bar / breadcrumbs                      | done   | `navigation__breadcrumbs_location_field`                                                 |
| Back / forward / up                             | done   |                                                                                          |
| Favorites, SmartFavorites, recent/history lists | part   | favourites in the sidebar: drop folders on it to add, drag rows to reorder, Delete or the context menu to remove, and each row shows the folder's own (including custom) icon; a persisted Go ▸ Recent Folders menu; SmartFavorites, branches, separators/headings, hotkeys and richer history lists remain todo |
| Paired folders, aliases, home folder            | part   | home folder and Opus path aliases work; paired folders (`navigation__paired_folders`) remain todo |
| Drive buttons and lists                         | part   | volumes in the sidebar                                                                   |
| View modes (details, list, icons)               | part   | `view_modes` also has thumbnails, tiles, power mode. View ▸ Zoom In/Out/Actual Size (⌘= ⌘- ⌘0) scales text, rows, icons and tiles in every mode, saved across launches |
| Filter bar                                      | part   | options, file types, hide files/folders, evaluator expressions, saved filters and `?name` quick filters done; a full filter builder is todo |
| Find-as-you-type                                | done   | `find-as-you-type_field`; find, `:` name select, `:=` expression select (`:~=` inverts, `:\=` is a literal `=`; errors show in the bar and keep the last good preview) and `#` range modes. Matches preview with a left edge and leave the old selection intact until Return; Shift-Return adds and Option-Shift-Return removes |
| Viewer pane                                     | todo   | Quick Look is the Mac idiom; an in-window pane is todo                                   |
| Metadata pane                                   | todo   | `metadata_pane`                                                                          |
| Utility panel (find, jobs, etc.)                | part   | docked Find, Synchronize and Jobs panels exist; Opus's shared utility-panel tabs and other tools are todo                                                                          |
| Layouts, styles, themes                         | todo   | `layouts`, `styles`, `themes`                                                            |
| Toolbars, dynamic toolbars                      | part   | toolbar exists and can be reordered/customized; user-defined buttons and dynamic toolbars are todo |
| Command palette                                 | done   | Tools → Command Palette (⇧⌘P); indexes every menu command plus file-display-only keys, searches titles, menu paths and initials, ranks repeats by frequency, and persists usage with the other preferences |

## Selecting, sorting, grouping

| Feature                                        | Status                                          | Notes                                                                                                                                                                                                                                              |
| ---------------------------------------------- | ----------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Select all / none / invert                     | done                                            |                                                                                                                                                                                                                                                    |
| Select by pattern, deselect                    | done                                            | `simple_wildcard_selection`                                                                                                                                                                                                                        |
| Advanced selection (size, date, type, filters) | todo                                            | `advanced_selection`                                                                                                                                                                                                                               |
| `Select` command arguments                     | part                                            | handles ALL, INVERT, NONE, PATTERN/EXACT/REGEXP/CASE, ALLDIRS/ALLFILES/TYPE, DATE, SIZE, RANGE, SIMILAR, SIMILARBASE, SOURCETODEST, DESTTOSOURCE, DESELECT/DESELECTNOMATCH/DESELECTOTHERTYPE, FIRST/LAST/NEXT/PREV, SAVE/RESTORE, HIDESEL/HIDEUNSEL/SHOWHIDDEN/NOPATTERN, RESELECT, MAKEVISIBLE and FILTER. Still to do: NEXT=mark/row/sortfield, DUPES and PATH |
| Checkbox mode, single-click mode               | part                                            | Checkbox mode and `Set CHECKBOXMODE` are done in all four views, including Space, Selection to Checkboxes, Checkboxes to Selection and a Settings choice for what happens when it is turned off; single-click mode remains todo |
| Sort by column                                 | done                                            |                                                                                                                                                                                                                                                    |
| Details columns                                | done (ForkLift set)                             | Header menu toggles Date Added/Last Opened, relative-date twins of each date, a Relative Size bar graph (files green against the largest file, folders blue against the largest calculated folder, per parent folder; Settings can scale files and folders together and draw the graph behind the Size column), permissions, owner, group, and Spotlight media columns (dimensions, duration, codecs, title, album, authors, year, genre, track, rating, comments), read lazily off the main thread; not persisted yet |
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
| Find Files (simple and advanced) | part   | `find_files`; Simple mode is done: name/wildcard/regex/any-word, text, kind, date, size, exclude, subfolders, hidden, Refine and results collection. Advanced filter expressions and Spotlight (`NSMetadataQuery`) are todo |
| Duplicate file finder            | part   | selects duplicates in the pane; the real one searches folders and reports (`additional_functionality__duplicate_file_finder`)                              |

## File operations (`file_operations__*`)

| Feature                            | Status                                                     | Notes                                                                                                                                                                                                                                                                          |
| ---------------------------------- | ---------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Copy, move, delete, new folder     | done                                                       |                                                                                                                                                                                                                                                                                |
| Drag and drop                      | done                                                       | across panes, folder rows, pane background and breadcrumbs; modifier copy/move/alias; spring-loaded folders and translucent feedback. Tab spring-loading and customizable file-type menus remain todo |
| Copy queues, ghost files, jobs bar | partial (serial queue and jobs bar; no ghost files)        | `copy_queues`, `the_jobs_bar`                                                                                                                                                                                                                                                  |
| Confirm replace dialog             | part                                                       | `the_confirm_file_replace_dialog`                                                                                                                                                                                                                                              |
| Synchronize / copy updated files   | done (panel; no copy-updated-files option)                 | `copying_updated_files__synchronize`                                                                                                                                                                                                                                           |
| Secure delete                      | todo                                                       | (no modern Mac equivalent; low value)                                                                                                                                                                                                                                          |
| Undo                               | part                                                       | Session-only sequential ⌘Z/⌘⇧Z for Trash, rename (including batch/cyclic renames), move, copy, duplicate and new folder. Undo never overwrites an occupied path. Replaced destinations are kept in Trash for restoration. No Undo List/Log UI or metadata undo yet (`tracking_and_undoing_file_operations`). |
| Batch rename                       | part                                                       | modes, capitalization, numbering with `[#]`, clash detection, preview, presets and recent-rename history done. Still to do: macros and the macro builder, scripts, rename with metadata, sub-folders, "Rename matching filenames as one", "Hide unaffected items" (`renaming_files__advanced_rename__*`) |
| Inline rename                      | done                                                       | `inline_rename`; F2 cycles stem/extension/all, Control-N/F/E/A select, Control-L/U/W/P change case, Up/Down/Tab move to the next/previous file, Control/Shift-Up/Down walk typed-name history, Control-Shift-Up/Down (or Control-') copy a neighbour's name (Option adds the extension), Control-Shift-Home resets; Settings has default selection and retain-cursor; `Rename INLINE=all/name/endstem/ext/home/end,single`; a Batch Inline Rename command walks the selection. Still to do: rename into other folders, auto-number on clash, suggestion popups, rename-all-at-once, configurable control keys |
| Attributes, timestamps (`SetAttr`) | done (locked/hidden, times, Finder comment)                | `changing_attributes`, `time_shifting`                                                                                                                                                                                                                                         |
| Archives (zip, 7z, rar, tar)       | done (browse by unpacking, add, extract; read-only inside) | `creating_archives`, `virtual_file_system__archives`; Mac idiom: `ditto`/Archive Utility formats plus libarchive                                                                                                                                                               |
| Metadata editing                   | todo                                                       | `editing_metadata__*`                                                                                                                                                                                                                                                          |
| Labels, file descriptions          | done (Finder tags, Finder comments, filter labels)         | `labels`, `file_descriptions`; Mac idiom: Finder tags. Settings ▸ Labels has label definitions (text/background colour, bold, italic) and filter label assignments (files/folders, name wildcards, modified/created/accessed within, evaluator expression, in specific folders, stop on match, priority order); matching labels stack. Still to do: wildcard/file/folder path labels, label icons, status icons, pin to top |
| Filtered operations                | todo                                                       | `filtered_operations__*`                                                                                                                                                                                                                                                       |
| UAC / administrator mode           | n/a                                                        |                                                                                                                                                                                                                                                                                |

## Virtual file system (`basic_concepts__virtual_file_system__*`)

Archives are implemented (browse by unpacking, create, extract). FTP/SFTP
(`ftp`), MTP, libraries, collections (`file_collections`, stored queries) and
system virtual folders remain todo. The Mac fit: SFTP/SMB are the useful next
ones; MTP, libraries and system folders have no counterpart.

## Additional functionality (`additional_functionality__*`)

| Feature                                                                | Status                           |
| ---------------------------------------------------------------------- | -------------------------------- |
| Image viewer (QuickShow, marking), image conversion                    | todo (Quick Look covers preview) |
| Split / join files                                                     | todo                             |
| Print folder                                                           | todo                             |
| Links and junctions                                                    | part (symlinks and aliases)      | symlinks and aliases are shown, opened and created by Command-Option drag; a create-link command and link editing are todo |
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
| Replacing Explorer / default file manager                 | done (Mac idiom)                                                               | `launching_opus`; default folder viewer, `NSFileViewer`, Services, Dock menu, `lister://` links, open at login — see `docs/default-file-manager.md` |
| Scripting (JScript, VBScript)                             | n/a                                                                            | Windows Script Host; a JavaScript engine (JavaScriptCore) is possible   |
| Evaluator                                                 | partial (expressions, if/else, ternary, ~40 functions; no loops, maps, arrays) | `evaluator`, 27 pages; needed by filters, status bar, conditions        |

Internal commands (`reference__command_reference__internal_commands__*`):
done in some form: Clipboard, Close, Copy, CreateFolder, Delete, Find, Go,
Properties, Rename, Select, Set, SetAttr, Undo. Not started: CLI, ContextMenu,
Favorites, FileType, GetSizes, Help, Image, Join, Marker, Play, Prefs, Print,
Recent, Show, Split, Toolbar.

## Preferences (`preferences__preferences_categories__*`)

20 categories: colors and fonts, file display columns, file display modes, file
displays, file operations, filtering and sorting, folder tabs, folder tree,
folders, frequently used paths, internet, labels, launching Opus, layouts and
styles, location bar, miscellaneous, toolbars, user interface, viewer, zip and
other archives. We have one Settings window covering a small part.

## Suggested order

1. Advanced Find: filter-clause expressions and a Spotlight-backed search path.
2. The rest of `Select` (`HIDESEL`/`HIDEUNSEL`, `NOPATTERN`, `RESELECT`,
   `MAKEVISIBLE`, and the `NEXT` variants).
3. Paired folders, recent/history lists, linked tabs and tab groups.
4. User-editable toolbars, user-defined commands and file types.
5. Metadata editing, advanced selection and filtered operations.
6. SFTP/SMB and other remote virtual folders.
7. Image viewer, split/join, print folder and filetype summary.
