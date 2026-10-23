# Lister features

Lister is a file manager for macOS modelled on Directory Opus. This page
describes what you can do with it today. For what is still missing, see
`docs/feature-survey.md`.

## Windows and panes

### Dual pane
Each window shows two folders side by side. The pane you are working in is
the **source**; the other is the **destination**, so Copy and Move send files
straight across. Turn the second pane off with **View → Dual Pane** to work in
a single pane; Copy and Move then ask where to put the files.

### Navigation lock
Lock the two panes together so that opening a sub-folder in one opens the
matching sub-folder in the other. Handy for comparing two copies of a project.

### Folder tabs
Each pane has its own tabs. Open, close and reorder them, and lock a tab so it
cannot be navigated away from. Closing a pane's last tab switches to a single
pane.

### Sidebar
The sidebar shows your favourite folders and mounted volumes. Drop a folder on
it to add a favourite, drag rows to reorder them, and press Delete to remove
one.

### Location bar and history
The breadcrumb bar shows where you are; click any part to jump there or type a
path. Back, Forward and Up work as in Finder, and **Go → Recent Folders**
remembers where you have been between launches.

### Status bar
The bottom of each pane shows the number of files and folders, what is
selected, total sizes and free disk space.

### Command palette
Press **⇧⌘P** and type to find any command by name. Commands you use often
rise to the top.

## Viewing files

### View modes
Choose Details, List, Icons or Columns. Lister remembers the view and sort
order for each folder.

### Zoom
**⌘=**, **⌘-** and **⌘0** make text, rows and icons larger, smaller, or back to
normal in every view. The zoom level is kept between launches.

### Details columns
Right-click the column header to show or hide columns: extension, size,
dates (modified, created, added, last opened, each also as "2 days ago"),
kind, tags, permissions, owner, group, and media details such as dimensions,
duration, codecs, title, album, artist, year, genre, track, rating and
comments. Double-click the divider after a column to fit it to its contents.

### Relative size graphs
The **Relative Size** column draws a bar for each item showing how big it is
compared with the largest item in the same folder: the largest file has a full
bar, a file half its size has a half bar. Files are drawn in green and folders
in blue. Folders get a bar once their size has been calculated.

Two options in **Settings → General**:

- **Scale relative size graphs separately for files and folders** (on by
  default). Turn it off to compare files and folders on one scale.
- **Show graphs behind the Size column** draws the same bar faintly behind the
  Size column, so you don't need a separate column.

### Folder sizes
Turn on **Show folder sizes** in Settings to see how much each folder holds.
Hovering a folder's name also shows its size.

### Expandable folders
In the Details view, click the arrow beside a folder to open it in place and
work with several levels at once.

### Grouping
Group the Details view by name, size, date, kind and more. Click a group header
to select its items, or fold it away.

### Flat View
See every file inside a folder and its sub-folders in one list, with a
Location column showing where each one lives.

### Labels and tags
Finder tags appear as coloured dots. In **Settings → Labels** you can define
your own labels (text colour, background, bold, italic) and apply them
automatically by name, date, folder or expression.

### Show Everything
Temporarily reveal hidden files without changing your settings.

## Finding and selecting

### Find as you type
Just start typing in a pane to jump to a matching name. Prefix with `:` to
select by wildcard, `:=` to select by expression, or `#` to select a range.
Matches are previewed until you press Return.

### Quick filter
Filter the current pane to names that match what you type.

### Select commands
Select all, none or inverse; select by pattern, type, date or size; select what
is selected in the other pane.

### Checkbox mode
Show a checkbox on every row and tick files instead of selecting them. Space
ticks the current row.

### Find Files
Search a folder and its sub-folders by name, wildcard, regular expression,
text inside files, kind, date and size. Results open in their own list and can
be refined.

### Duplicates
Select duplicate files within a pane.

## Working with files

### Copy, move, delete, new folder
The usual file operations, run in the background with progress in the jobs
bar. Deleting goes to the Trash unless you ask otherwise.

### Drag and drop
Drag between panes, onto folders, onto breadcrumbs, or to and from Finder.
Hold Option to copy, Command to move, or Command-Option to make an alias.
Hovering over a folder opens it.

### Cut and paste
Cut files with **⌘X** (they dim until pasted) and paste them elsewhere to
move them.

### Inline rename
Rename in place. Press F2 to cycle between the name, extension and whole name,
use the arrow keys to move to the next file while still renaming, and use
keyboard shortcuts to change case or copy a neighbour's name.

### Batch rename
Rename many files at once with find-and-replace, regular expressions,
capitalisation and numbering, with a live preview and saved presets.

### Undo
**⌘Z** undoes the last rename, move, copy, new folder or delete-to-Trash
during the session.

### Attributes and dates
Change the locked and hidden flags, file dates and Finder comments.

### Archives
Browse into zip, 7z, rar and tar archives, extract them, and create new ones.

### Synchronize
Compare two folders and copy across what is new or different.

### Get Info
See detailed information about the selected files.

## Customising

### Settings
Choose whether to show hidden files, list folders first, sort case-sensitively,
calculate folder sizes, use expandable folders, confirm permanent deletes, and
how checkbox mode and inline rename behave.

### Toolbar
Rearrange and customise the window toolbar.

### Opus commands
Run Directory Opus-style commands such as `Go`, `Select`, `Set` and `Copy`
from **Run Function (⇧⌘L)**.

### Default file manager
Make Lister open folders from other apps, "Show in Finder" requests, the Dock
menu and `lister://` links, and start it at login.
