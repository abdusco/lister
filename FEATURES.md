# Lister features

Lister is a file manager for macOS modelled on Directory Opus. This page
describes what you can do with it today. For what is still missing, see
`docs/feature-survey.md`.

Key combinations are written out with a hyphen, for example **Shift-Cmd-P**
means hold Shift and Cmd (⌘) and press P. Option is the ⌥ key and Ctrl is
the Control (⌃) key.

## Windows and panes

### Dual pane
Each window shows two folders side by side. The pane you are working in is
the **source**; the other is the **destination**, so Copy and Move send files
straight across. Turn the second pane off with **View → Dual Pane** to work in
a single pane; Copy and Move then ask where to put the files.

### Navigation lock
Lock the two panes together so that opening a sub-folder in one opens the
matching sub-folder in the other. Handy for comparing two copies of a project.
Turn it on with **View → Navigation Lock** (only available in dual pane).

### Folder tabs
Each pane has its own tabs. **Cmd-T** opens a new tab, **Cmd-W** closes one,
**Ctrl-Tab** or **Ctrl-Right Arrow** moves to the next, **Ctrl-Left Arrow** to
the previous.
**Shift-Cmd-T** reopens the last closed tab in the pane it came from; if
closing it had switched to a single pane, the second pane comes back too.
Right-click a tab for **New Tab**, **Duplicate Tab**, **Close Tab** and
**Lock Tab**. Closing a pane's last tab switches to a single pane.
Drag a tab sideways to reorder it, or onto the other pane's tab strip to move it
there. Dropping files on a tab copies or moves them into that tab's folder
without changing the tab you are viewing. Drop folders onto an empty part of
the tab strip to open each one in a new tab; files in the drop are ignored.
Hold the pointer over another tab
while dragging for two seconds and it springs to that tab, like a folder row;
move away before then and the tab you were on stays put. A pane always keeps at
least one tab, so its last tab stays put.

### Workspaces
Use **File → Workspaces → Save Workspace** to save a named set of tabs from
both panes. A workspace remembers tab order, the active tabs, tab locks and
their home folders, the active pane, and whether one or both panes are shown.
Folder formats remain separate. Select **Open** followed by a workspace name
in the same menu, or search for it in the command palette, to open it in a new
window without disturbing the current one.

Use **Settings → Workspaces** (or **File → Workspaces → Manage Workspaces**) to
rename or delete a workspace, choose the startup workspace, or update a saved
snapshot from an open window. Changes to tabs are not saved until you update
the workspace. Use the list's plus and minus buttons to save or delete one,
and the arrows to change the order in the menu. Choose **Last folders** to
restore the usual startup behavior.
The pencil and refresh buttons rename the selected workspace or update it from
an open window.
Select a workspace to see its saved layout in **Workspace Summary**: each pane's
folder tabs in order, active tabs, lock modes and home folders. Hidden panes are
marked. The summary shows the saved snapshot, not the current window; it changes
when you update the workspace. You can select and copy its text, and scroll to
see longer tab lists.
Opening a folder from another app continues to open that folder instead.
Unavailable folders remain in their tabs and can be retried when available.

### Locked tabs
Lock a tab to keep it on a folder. Right-click it and choose a lock mode, or
Option-click the tab to cycle through them:

- **Unlocked:** the tab navigates normally.
- **Locked:** opening another folder opens it in a new tab, so the locked tab
  stays where it is.
- **Locked (Allow Folder Changes):** you can browse away inside the tab; click
  the active tab to go back to the folder it was locked on.
- **Locked (Reuse Unlocked Tab):** opening another folder uses the first
  unlocked tab in the same pane, creating one if needed.

A lock icon marks locked tabs. A locked tab can't be closed on its own (its
close button is hidden and Cmd-W does nothing); unlock it first. Closing the
whole pane or window still works.

*Example:* lock a tab on your project folder with **Locked (Reuse Unlocked
Tab)**. Double-clicking sub-folders opens them in a neighbouring tab, and the
project folder is always one click away.

### Sidebar
The sidebar shows your favourite folders and mounted volumes. Drop a folder
between rows to add a favourite, drag rows to reorder them, and press Delete to
remove one. Drop files onto a row to copy or move them into that folder, using
the same modifier keys as the file display. Right-click a row and choose
**Paste Into Folder** to paste copied or cut files there. Show or hide the
sidebar with **Option-Cmd-S**.

**Settings → Favourites** manages the same list. Click **+** below the list to
choose folders, or drop folders onto the list; **−** removes the selected ones. Double-click a name to give the
favourite a different name in the sidebar; clear it to go back to the folder's
own name. **Change Folder…** points a favourite somewhere else and keeps its
name, **Sort by Name** puts the list in order, and the up and down arrows
below the list (or dragging) rearrange it.
Turn on **Automatically sort newly added favourites** to keep it sorted as you
add more. Favourites whose folder no longer exists are shown in red.

### Viewer pane
The viewer pane is a panel to the right of the file displays. Show or hide it
with **Option-Cmd-V** or **View → Show Viewer Pane**. Drag the divider to
resize it; Lister remembers whether it is shown and how wide it is.

Select a file in the active pane and the viewer pane previews it: images, PDFs,
audio and video, documents and text, anything Quick Look can show. It follows
the selection as you arrow through the list. Folders, several selected items,
and files on servers or inside archives show a short note instead.

SQLite databases are recognised by their contents, whatever the file is called,
and shown as their schema: the `CREATE` statements for tables, indexes, views
and triggers. The file is opened read-only and is never changed.

When Quick Look has no preview for a file type (MKV video, for example), the
pane says so instead of showing a blank icon, and describes the file under that
message. Audio and video get their container, duration, bit rate and each
stream's codec, size and language when `ffprobe` (part of ffmpeg, for example
from Homebrew) is installed. Anything else gets the one-line description that
the `file` command gives.

A strip above the preview names the selected file and shows its kind, size and
modified date, plus the pixel size for images.

**Settings → Viewer** has the text size (10 to 18 pt), a switch for the info
strip, and a switch that shows plain text files (`.txt`, `.log`, `.md`) in the
text view instead of Quick Look, which makes them selectable and applies the
1 MB limit to big logs. Changes apply to every open window at once.

Source code, YAML, JSON, XML, and other text files with no registered type
(such as `.go`) are shown as text in a monospaced font. Files whose extension
the system types as audio or video (`go.mod`, `app.ts`) are checked by their
contents too: text is shown as text, real media goes to Quick Look. Click the
text to select it; **Cmd-A** then selects all of the text rather than the
files, and **Cmd-C** copies it. Only the first 1 MB is shown.

Whichever panel has the keyboard wears the accent outline. Clicking the text
moves the keys into the viewer, and the file pane's outline turns grey. Press
**Esc** to hand the keys back to the file list (then the arrow keys move through
the files again).

With the text focused, **Cmd-=** and **Cmd-Minus** make it larger or smaller for
this session and **Cmd-0** goes back to the size from Settings. Without focus in
the text, the same keys still zoom the file displays (see Zoom). Under the text,
**Wrap lines** switches between wrapping at the pane's edge and scrolling
sideways; Lister remembers the choice.

### Location bar and history
The breadcrumb bar shows where you are; click any part to jump there or type a
path. Back, Forward and Up work as in Finder, and **Go → Recent Folders**
remembers where you have been between launches. Lister also reopens the folders
each pane showed when you last closed it, including server folders. A folder
that is gone (a share that is no longer mounted) opens your home folder instead.

### Quick Go and Quick Locations
Press **Cmd-L** or **Shift-Cmd-G** to edit the active pane's location. The
current path is selected, ready to replace. From a focused file display, type
`/` or `~` to start an absolute or home-relative path immediately. Local paths,
relative paths and server addresses are accepted. Folder suggestions appear as
you type; use **Down Arrow** and **Up Arrow** to choose one, **Tab** to complete
it, **Return** to navigate, or **Esc** to cancel. Folder completion reads in
the background. An exact match, or the only match, is selected automatically;
the arrow keys can change that choice. Hidden folders are suggested when hidden files are shown or
the component begins with a dot.

Choose **Go → Save Quick Location…** to add the current local folder and edit
its alias in Settings. In the location field, type `@` to find quick locations and
sidebar favourites. Type an alias such as `@work`, or a path beneath it such as
`@work/design`, to navigate directly. Favourites are suggestions rather than
aliases: select one with the arrow keys. **Settings → Favourites → Quick Locations**
manages saved folders and controls whether favourites appear in these suggestions.
Double-click a name, alias or folder in the list to edit it in place. Use the
plus and minus buttons to add or remove locations, and the arrows to reorder them.
Aliases and favourite suggestions are local only; server addresses can still
be entered directly.

### Status bar
The bottom of each pane shows the number of files and folders, what is
selected, total sizes and free disk space. When a folder takes more than a
moment to open (a network drive, a server with thousands of files), or Lister
is connecting to a server or downloading a file to open it, a small spinner
appears at the right end of the bar until it's done. A folder that opens
quickly never shows it.

### Live updates
Each pane watches its folder. Files that other apps create, rename, change or
delete show up within a moment, without pressing Refresh. Your selection,
sort, filter and calculated folder sizes are kept. If you are in the middle of
renaming a file or typing to find one, the update waits until you finish.
The list doesn't jump: the selected file (or the top file, if the selection is
off screen) stays in the same place on screen while files appear around it,
even when several files are selected and new ones land between them.
An open Quick Look preview keeps its zoom and position, because it only
reloads when the selection changes.
A live update rereads only the files that changed and leaves the rest of the
listing alone, so a folder that is filling up stays cheap on the processor even
when it holds thousands of files. Finder tag changes are picked up live.
In Details view, unchanged files and contiguous additions or removals take a
lighter update path, keeping large-folder refreshes responsive without
rebuilding cells that haven't changed.
**Cmd-R** rereads the whole folder, including type descriptions, and
recalculates folder sizes too.

### Context menus
Right-click a file or folder for actions that suit it: Open in New Tab (for
folders), Open With (for files), Batch Rename (several items), Extract (for
archives), tags, and Eject (for volumes). Right-click empty space for View and
Sort By submenus, Paste, New Folder, selection commands, Refresh, Copy Path,
Reveal in Finder and Open in Terminal. Right-clicking an item already in a
multiple selection keeps the whole selection.

In a folder on an SFTP, FTP or WebDAV (in pane) server the menu only lists
what works there: no Open With, Get Info, attributes, tags, links, archives,
Reveal in Finder, Open in Terminal or Trash. Deleting is **Delete…**.

### Open With
Right-click a file and choose **Open With** to pick from the apps that can open
it. The default app is listed first, and **Other…** lets you choose any app.

Hold **Option** while the menu is open and it becomes **Open by Default With**.
Choosing an app there makes it the default for every file of that type (for
example, all PDF documents) and opens the selected files with it. The current
default is ticked. This is only offered when the selected files all share one
type.

### Command palette
Press **Shift-Cmd-P** and type to find any command by name. Commands you use
often rise to the top.

## Viewing files

### View modes
Choose Details, List, Icons, Columns or Thumbnails. Lister remembers the view, sort,
grouping and Details columns for each folder you change. **View → Format Lock**
stops that, keeping the current look as you move between folders.
These automatic changes last until you quit; after restarting, each folder uses
its saved format or the default.
Switching views keeps the selected files and shows the current folder's latest
contents. Opening a folder does not prepare the other view modes first.

### Thumbnails
**View → Thumbnails** (Control-Cmd-3) shows a large preview of each file's
contents: photos, video frames, PDF pages and anything else Quick Look can
picture. Files with no preview show their icon at the same size. Use
**View → Larger Thumbnails** (Control-Cmd-=) and **Smaller Thumbnails**
(Control-Cmd-Minus), or pinch on the trackpad, to change the size from 64 to
256 points. The size is shared by every pane and remembered. The Opus command
`Set VIEW=Thumbnails` also switches to this view.

In the Icons and Thumbnails views, Left Arrow and Right Arrow move through the
files in order, carrying on to the next or previous row at the edge. Hold Shift
to extend the selection. Turn this off with **Settings → General → Icons and
Thumbnails → Arrow keys wrap between rows** to have the arrows stop at the end
of each row.

### Thumbnails in Details and List
Details and List can show a picture of each file's contents (photos, video
frames, PDF pages) in place of its small icon, as ForkLift does. Files with no
preview, and folders, keep their icon. Files on a network volume or a server
never get thumbnails, so a slow share is not read just to draw a row.

Tick **Show thumbnails** in **Cmd-J** (Folder Format) to turn
them on or off for one folder; it is remembered and saved with the rest of the
folder's format. Folders with no choice of their own follow **Settings →
General → Icons and Thumbnails → Show thumbnails in Details and List**, which
is on by default.

### Folder Format
Press **Cmd-J** (or **View → Folder Format…**) to open a small panel for the
active pane. Changing the view, sort, grouping, the ticked Details columns or
the thumbnails box updates the pane straight away. The panel also says where the current look
came from: a remembered change, a saved format or the default.

- **Save for This Folder** keeps the look for this folder. Tick *Include
  sub-folders* to use it for every folder inside it too.
- **Use as Default…** makes it the look for every folder that has none of its
  own. You can choose to forget the formats of other folders at the same time.
- **Reset to Default** forgets this folder's own look and goes back to the
  default.

New tabs, and the panes when Lister starts, open with their folder's own
format (or the default) rather than copying the tab they came from.

Press **Cmd-J** or **Esc** again to close the panel. Saved formats can be
removed, and the default forgotten, in **Settings → Saved**.

**Settings → General:** *Folders before files* lists folders at the top;
*Case-sensitive sorting* stops treating upper- and lower-case letters as the
same when sorting by name.

### Zoom
**Cmd-=**, **Cmd-Minus** and **Cmd-0** make text, rows and icons larger,
smaller, or back to normal in every view. The zoom level is kept between
launches.

### Details columns
Right-click the column header to show or hide columns: extension, size,
dates (modified, created, added, last opened, each also as "2 days ago"),
kind, tags, permissions, owner, group, and media details such as dimensions,
width, height, aspect ratio (shown as "16:9", or "1.85:1" when the ratio has no
short form), duration, codecs, title, album, artist, year, genre, track, rating
and comments. Image sizes are read from Spotlight, or from the image itself
when Spotlight has not indexed it. Relative dates under five seconds old or in
the future read “just now”. Double-click the divider after a column to fit it
to its contents.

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
Turn on **Settings → General → Show folder sizes** (or **Tools → Toggle Folder
Sizes**) to see how much each folder holds. Hovering a folder's name also
shows its size, even with the setting off.

### Expandable folders
Turn on **Settings → General → Open folders in place in the Details view**.
Then click the arrow beside a folder, or press **Right Arrow**, to open it in
place and work with several levels at once; **Left Arrow** closes it again.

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

Right-click a selection to tag it from a row of coloured dots in the menu.
Click a colour to add or remove that tag; a tick means every selected item
has it, a dash means only some do. The cross at the end of the row clears all
tags.

### Show Everything
Temporarily reveal hidden files (**Option-Cmd-E**) without changing your
settings. To always see them, turn on **Settings → General → Show hidden
files** or press **Shift-Cmd-H**.

Click the red "hidden" count in the status bar to show or hide hidden files in
the current tab only; other tabs and your settings stay as they are.

## Finding and selecting

### Find as you type
Just start typing in a pane to jump to a matching name. What you type first
picks the mode:

| Type | What happens | Example |
| ---- | ------------ | ------- |
| plain text | selects the first matching name, preferring names that start with it | `rep` jumps to `report.pdf` |
| `:` | selects every name containing the text | `:.jpg` selects all JPEGs |
| `:~` | selects everything that does *not* match | `:~.jpg` selects all but JPEGs |
| `:=` | selects by expression | `:=ext == "txt"` selects text files |
| `:~=` | selects what the expression does not match | `:~=ext == "txt"` |
| `#` | selects rows by position | `#5-10`, `#1,3,7-9`, `#+10` (next ten), `#-5` (previous five) |

In plain-text Find mode only one file is ever selected: the other matches are
highlighted, **Up Arrow** and **Down Arrow** move between them while you
type, and **Return** or **Escape** closes the bar leaving the selection on
the match. **F3** and **Shift-F3** jump to the next and previous match.

In the selecting modes, matches are previewed with a coloured edge until you
press **Return**, so your old selection stays put if you change your mind.
**Shift-Return** adds the matches to the selection and
**Option-Shift-Return** removes them.

**Escape** closes the bar even after you have clicked into the file list, and
clicking anywhere outside the bar closes it too, leaving the item you clicked
selected.

Files that other apps add, rename or remove keep appearing while the bar is
open: the pane refreshes the listing underneath it, keeps what you typed, and
recalculates the matches and highlights.

### Quick filter
Filter the current pane to names that match what you type
(**Shift-Cmd-F**). The text filter clears when you change folders. Filters you
save are listed in **Settings → Saved**, where you can delete them.

### Select commands
Select all, none or inverse; select by pattern, type, date or size; select what
is selected in the other pane.

For example, **Option-=** (Select by Pattern) with `*.png` selects every PNG,
and **Option-Minus** with `draft*` then deselects the drafts among them.

**Tools → Filter Selection** hides everything except the selected items. Choose
it again, or click the hidden-items count in the filter bar, to show everything.

### Checkbox mode
Show a checkbox on every row and tick files instead of selecting them. Space
ticks the current row.

**Settings → General → Checkbox Mode → When turned off** decides what happens
to ticked files when you leave checkbox mode: dismiss them, select them (the
default), or add them to the current selection.

### Find Files
Search a folder and its sub-folders by name, wildcard, regular expression,
text inside files, kind, date and size. Results open in their own list and can
be refined. Press Cmd-F to open the Find panel and Cmd-F again to close it.

Turn on **Use Spotlight index** to search with macOS's Spotlight index instead
of reading every folder. It's nearly instant, even for a whole drive (enter `/`
in **Find in**), and its text search also looks inside documents like PDFs.
It only finds items Spotlight has indexed, so folders excluded in
**System Settings → Spotlight** won't show up. All the other options still
apply to the results.

### Duplicates
Select duplicate files within a pane.

## Working with files

### Copy, move, delete, new folder
The usual file operations, run in the background with progress in the jobs
bar. Deleting goes to the Trash unless you ask otherwise.
**Settings → General → Ask before deleting permanently** controls the warning
shown by Delete Immediately (**Option-Cmd-Delete**).

Lister refuses a copy or move of a folder into itself, or of an item onto
itself with Replace or Rename Old. It also refuses a copy or move of two items
with the same name, unless the policy is Keep Both or Skip or you type a new
name. It reports the refusal and changes nothing.

### Copy progress, pause and ghost files
Copies and moves that carry data to or from a disk wait their turn in a queue
for that disk, shown in the jobs bar at the bottom of the window. Copies to
different disks run side by side, and an external or network drive gets its
own queue. Trashing, deleting, renaming, new folders, links and moves within
one volume never wait for a copy; they run straight away. The exception is an
operation on files a queued or paused copy is still reading or writing: it
waits for that copy to finish. Each job shows the item it's working on, how
much has been copied so far ("1.2 GB of 4 GB") and a progress bar. During a
transfer, the bar also shows the current speed and an estimated time
remaining when enough information is available. Waiting jobs are collapsed
into a count; click it to expand the queue and cancel individual waiting
jobs, or click **Run Now** to start one immediately, alongside the running
job. Long queues scroll within the expanded list. For a copy or move of
multiple items, click the disclosure arrow beside the job to see the selected
items and their individual status; this also works for waiting jobs. The item
being copied has its own progress bar and percentage. Folders appear as
single items, and long item lists scroll. Click the pause button to pause a
job, even in the middle of a big file; the next job in its queue starts
meanwhile. Click it again to resume: if another job in that queue is running,
the paused one says **Resuming next** and continues as soon as that job ends,
or click **Run Now** to resume it at once. The cross cancels it; a file that
was only partly copied is removed. A brief message confirms the cancellation
and notes any items that finished first. Errors are still reported
separately. Cancellations and error details are also recorded in
**Window → Debug Log** (**Option-Cmd-L**).

While a copy runs, the items it's bringing in already appear in the
destination folder, dimmed, with a thin progress bar under each name. They
turn into normal items as each one finishes.

### Drag and drop
Drag between panes, onto folders, onto breadcrumbs, or to and from Finder and
other apps. What happens depends on where you drop and which keys you hold:

| While dragging | Result |
| -------------- | ------ |
| no key, same disk | Move |
| no key, different disk | Copy |
| Option | Copy |
| Cmd | Move |
| Option-Cmd | Make a Finder alias |

Files in an in-pane SFTP, FTP or WebDAV connection can be dragged into a local
pane; they copy by default, or move with Cmd. Server files cannot be dragged
out to other apps or made into local aliases this way.

The pointer shows which one will happen, and you can change keys mid-drag.
Where you can drop:

- a folder row or icon drops into that folder; empty space drops into the
  folder the pane is showing;
- a folder tab drops into that tab's folder without switching to it;
- a breadcrumb in the location bar drops into that folder, which is the
  quickest way to move something up a level;
- in Columns view, any folder in any column.

Hold the pointer over a folder or another folder tab for two seconds and it
springs open, so you can drill down without letting go. Lister won't let you
drop a folder into itself,
a file onto another file, or into a folder you can't write to. Dropping on the
same folder with Option makes a copy with a new name. If a name is already
taken, the [name conflict dialog](#name-conflicts) asks what to do. Every drop
can be undone with **Cmd-Z**.

*Example:* drag `notes.txt` onto the parent folder's name in the breadcrumb bar
to move it up a level; hold Option first to leave a copy behind.

### Name conflicts
When a copy or move (by dragging, pasting, or copying or moving to the other
pane) meets an item with the same name, Lister asks about each clash in turn.
The dialog shows both items side by side, with a large preview, location, kind,
size and modified date. Values that differ are in bold, and the larger and newer
item are marked. Click a preview (or Tab to it) and press **Space** to open it
in Quick Look; the arrow keys there flip between the existing and incoming
item. Double-clicking a preview does the same. Your choices:

- **Replace:** the existing item goes to the Trash and the incoming one takes
  its place.
- **Keep Both:** the incoming item gets a free name, such as `report 2.txt`.
  This is what Return does.
- **Rename Old:** the existing item gets the free name instead, so the
  incoming one keeps its own.
- **Keep Newer:** replace only if the incoming item was modified more
  recently; otherwise leave the existing one alone.
- **Skip:** leave this item out.
- **Cancel** (Escape): stop the whole operation.

To pick your own name, edit the **Name** field; the Replace button turns into
**Copy as New Name** (or **Move as New Name**) and Return uses it. When there
are several clashes, tick **Do the same for the remaining conflicts** to answer
them all at once. Copying something into its own folder always keeps both
without asking. Every choice can be undone with **Cmd-Z**.

### Cut and paste
Cut files with **Cmd-X** (they dim until pasted) and paste them elsewhere to
move them. The pasted files are selected once they arrive. Right-click a
folder and choose **Paste Into Folder** to paste into it without opening it.

Copying files from a WebDAV server (a `dav://` or `davs://` connection) puts
their `https://` or `http://` address on the clipboard, as a link and as text,
so you can paste it into a player or a browser. **Copy Path**
(**Option-Cmd-C**) copies the same address. It includes your user name but never
your password. Pasting those files into another folder in Lister still copies
the files themselves, from the server. Quick Look (**Space**) on such a file
uses the same address and shows the file's name as its title. Quick Look can't
sign in, so it can only preview files the server lets anyone read. Scripts get
the address as `webUrl` on the file.

### Aliases and symbolic links
Choose **File → Make Alias** (Control-Cmd-A) to make a Finder alias next to
the selected files, or **Make Symbolic Link** to make a symbolic link instead.
**Make Alias in Other Pane** and **Make Symbolic Link in Other Pane** put them
in the other pane's folder. The same commands are under **Make Link** when you
right-click a file. A link in the other pane keeps the original's name; one made
next to the original is called "name alias" or "name link". You can undo making
a link with Cmd-Z.

Select an alias or symbolic link and choose **File → Show Original** to go to
the file it points to and select it. The Opus command `Copy MAKELINK` makes
symbolic links in the destination pane.

### Inline rename
Rename in place. Press F2 to cycle between the name, extension and whole name,
use the arrow keys to move to the next file while still renaming, and use
keyboard shortcuts to change case or copy a neighbour's name.

You can also click a file that is already the only selection, wait a moment,
and its name opens for editing, as in Finder. In Details view, click the name
column. A double-click, a drag or a key press cancels it.

**Settings → General → Inline Rename:**
- *Default selection* chooses what is highlighted when renaming starts: the
  name without its extension (`report` in `report.pdf`), the extension, the
  whole name, or just a cursor at the start, end, or end of the name.
- *Keep the cursor position when moving to the next or previous file* keeps
  the cursor in the same place as you press **Down Arrow** through a list,
  handy when changing the same part of every name.

### Batch rename
Rename many files at once with find-and-replace, regular expressions,
capitalisation and numbering, with a live preview and saved presets. Presets
are listed in **Settings → Saved**, where you can delete them. The renamed
files stay selected under their new names.
### Undo
**Cmd-Z** undoes the last rename, move, copy, new folder or delete-to-Trash
during the session. Undo checks that each item is still the one the operation
left. If another file now has that name, or an editor saved the file as a new
file, Undo stops and leaves it alone.

### Attributes and dates
Change the locked and hidden flags, file dates and Finder comments.

### Archives
Browse into zip, 7z, rar and tar archives, extract them, and create new ones.

### Servers: SFTP, FTP, SMB and WebDAV
**Go → Connect to Server…** (**Cmd-K**) opens a server in the active pane.
Pick the protocol, type the server name and, if you like, a port, a user name
and a starting folder. Servers you've connected to are listed under
**Recent** so you can fill the form again in one click. To remove one, open
the Recent menu and hold Option: each server turns into **Remove …**. **Clear
Recent Servers** at the bottom removes them all. You can also type a
full address, such as `sftp://me@example.com/var/www`, into the Server field,
into **Go to Folder** (**Shift-Cmd-G**) or after a `Go` command. Pasting an
address like `https://user:password@server:8443/path` into the Server field
fills in the protocol, server, port, user, password and folder for you. A link
to a file, such as `…/team/report.pdf`, opens the folder it's in.

- **SFTP** signs in one of three ways:
  - **Password**: type the password. Tick **Remember password in the
    keychain** to skip typing it next time.
  - **Public Key**: choose a private key file. If the key has a passphrase,
    type it in the password field.
  - **SSH Config / Agent**: uses whatever your `~/.ssh/config` and SSH agent
    give the host. Host aliases from the config work as the server name, with
    their users, ports, keys and jump hosts.
- **FTP** and **FTP with TLS** sign in with a user name and password, or
  anonymously when you leave the user name empty.
- **WebDAV (in pane)** talks to the server itself, with a user name and
  password (Basic or Digest sign-in; **Remember password in the keychain**
  works). It uses HTTPS unless you untick **Use HTTPS**. Typed addresses use
  `davs://server/path`, or `dav://server/path` for plain HTTP. A folder is
  listed in one request, so folders with thousands of files open quickly.
- **SMB** and **WebDAV (mounted)** shares are mounted by macOS, the same way
  Finder's Connect to Server does it, and open as ordinary folders, so other
  apps can open and save files on them directly. macOS asks for a password if
  it needs one. WebDAV (mounted) uses HTTPS unless you untick **Use HTTPS**,
  and an `https://` or `http://` address always means this kind. macOS reads
  such a folder one file at a time, so a folder with thousands of files can
  take minutes to open; use WebDAV (in pane) for those.

SFTP, FTP and WebDAV (in pane) folders open inside Lister, starting in your
home folder on the server when you don't give one (the top folder for WebDAV). The path bar starts with the server's name.
You can browse, copy and move files to and from the server (with progress,
pause and cancel in the jobs bar), rename, make folders and delete. Deleting
on a server removes items outright, because servers have no Trash, and these
changes can't be undone. Lister always asks first (even when **Ask before
deleting** is off), whether you use Delete, Delete Immediately or the
Backspace key. Double-clicking a file downloads a copy and opens
it; changes to that copy stay on your Mac. Server folders don't update on
their own, so use Refresh (**Cmd-R**) to see changes made elsewhere.

Renaming and moving within a server happen on the server. WebDAV also deletes
a whole folder and copies within the server on the server (a server that
doesn't support copying has it go through your Mac). SFTP and FTP can
only delete a folder's contents one item at a time, and copying within a
server goes through your Mac. For SFTP servers you can turn on **Settings →
General → Servers → Use server commands for SFTP folders**: Lister then
runs `rm -rf` and `cp -Rp` on the server through your SSH login, which is much
faster for big folders. It's off by default. Servers that only allow SFTP, or
don't have a Unix shell, keep working item by item.
**Go → Disconnect from Server** closes the connection and goes back to your
home folder.

SFTP, FTP and WebDAV (in pane) servers aren't mounted, so they don't appear
under Volumes. While you're connected, each one is listed in the sidebar's
**Servers** section: click it to go back to the server, or click its eject
button (or right-click → Disconnect) to disconnect. Any pane showing that
server goes to your home folder. SMB and WebDAV (mounted) shares are mounted by
macOS and appear under **Volumes**; ejecting one also sends panes showing it
home.

If a server won't connect or something fails on it, open the
[Debug Log](#debug-log): it records each connection attempt and the full
output of `ssh` or `curl` when they fail.

### Synchronize
Compare two folders and copy across what is new or different.

### Get Info
**Cmd-I** opens an info panel for the selected items: their combined size,
shared details (or "Multiple values" where they differ), paths, tags,
comments, and the Locked and Hidden flags. Folder contents aren't counted, so
it opens instantly even on huge folders. From the panel you can copy the
paths, reveal the items, or change their attributes. The panel stays open
while you keep working and remembers its position.

### Debug log
**Window → Debug Log** (**Option-Cmd-L**, or "debug log" in the command
palette) lists what Lister has been doing behind the scenes, newest at the
bottom: server connections, disconnects and failures, items a copy, move or
delete couldn't process, and the result of every command you run with Run
Function or a button. Each entry has a time, a level (Debug, Info, Warning or
Error) and a category such as Remote, Connect, Files or Function.

- Pick a level to hide less serious entries, a category to see only one kind,
  or type in the search field to find text anywhere in an entry.
- Click an entry to see its full details below the list. When an `ssh` or
  `curl` connection fails, the details hold the command that was run and
  everything it printed. Passwords are never shown.
- **Copy** (or **Cmd-C** in the list) copies the selected entries, or all the
  shown entries if none are selected, ready to paste into a bug report.
  **Clear** empties the log.

New entries appear while the window is open. The log keeps the most recent
2,000 entries and starts empty each time Lister launches. Entries also go to
the macOS log, so you can find them in Console.app under Lister.

## Customising

### Settings
Open with **Cmd-,** and choose a category in the sidebar. The window stays the
same size when switching categories; scroll a page to see its remaining options.
Changes apply to every open window straight away.

- **General:** hidden files, folders first, case-sensitive sorting, folder
  sizes, expandable folders, relative size graphs, checkbox mode, inline
  rename, and the permanent-delete warning (each is described in its section
  above).
- **System:** make Lister the default folder viewer, reveal "Show in Finder"
  requests in Lister, choose where folders from other apps open (current tab,
  new tab or new window), keep running with no windows open, open a new window
  when activated with no window in the current Space, and open at login.
- **Favourites:** add, rename, repoint, sort and reorder the sidebar's
  favourite folders.
- **Saved:** saved filters, rename presets, saved and remembered folder
  formats, and the default folder format.
- **Labels:** label styles and the rules that apply them.
- **Hotkeys:** change, add or remove keys for any command. Conflicts are
  highlighted, any command can be reset, and the whole set can be exported
  and imported. Each key has a **Toast** box: tick it to see a short message
  when that key's file operation finishes, such as “Moved 3 items to the other
  pane” after F6.
- **Toolbars:** add buttons for scripts and set their id, title, tooltip and
  icon in a small editor, then place them with **View → Customize Toolbar…**.

### Toolbar
Choose what appears in the window toolbar with **View → Customize Toolbar…**.
Drag built-in buttons in or out, or change their order. The toolbar remembers
its layout for every Lister window.

**Settings → Toolbars** defines buttons for scripts. Add a button, give it an
id, then double-click it to set its title, tooltip and SF Symbol icon. The list
shows each button's icon, and the editor shows a large preview at the top left.
The icon field lists the SF Symbols installed on your Mac, filters as you type
by any part of the name, and previews the highlighted symbol as you move
through the list with the arrow keys. Any symbol name can still be typed. Add
the button
with **Customize Toolbar**. Until a script handles the button it is shown
disabled. Scripts use the same id to handle clicks and to show or hide the
button; see
[JavaScript](#javascript) and [Script commands](#script-commands).

### Opus commands
Run Directory Opus-style commands from **Run Function (Shift-Cmd-L)** by
switching it to **Opus** at the top right. For example:

- `Go ~/Downloads` opens your Downloads folder.
- `Go /Applications NEWTAB` opens Applications in a new tab.
- `Select PATTERN=*.mov` selects every movie.
- `Set DUAL=toggle` turns the second pane on or off.
- `Set CHECKBOXMODE=on` shows checkboxes on every row.

### JavaScript
**Run Function (Shift-Cmd-L)** is also a JavaScript console, and that is what
it starts in. Type your code and press Cmd-Return (or click **Run**) to run it;
Return starts a new line. Each run and its result are added to the output area below, after
anything the code printed with `console.log`; very long results are cut short,
and **Clear** empties the output. Drag the divider or resize the sheet to make
either area bigger. Variables you define stay around until the sheet is closed, and
you can use `await` directly. Lister remembers which language you used last.

```js
await lister.activePane.go("~/Downloads")
lister.activePane.select(lister.activePane.items.filter(f => f.ext === "jpg" && f.size > 5_000_000))
await lister.fs.copy(lister.activePane.selection, lister.otherPane)
lister.opus("Set VIEW=Thumbnails")
```

- `lister.activePane` and `lister.otherPane` give you the panes: their `path`,
  `items`, `selection`, `view`, `filter`, `sort`, `grouping` and `statusBar`, and `go`
  (also with `newWindow`), `up`, `back`,
  `forward`, `refresh`, `select`, `selectPattern` (wildcards
  such as `*.jpg`, or a regular expression), `selectAll`, `selectNone`,
  `invertSelection` and `collapseGroups`.
- A pane's `tabs` lists its folder tabs (`index`, `path`, `isActive`).
  `openTab(path)` opens a tab (on the current folder if you give no path),
  `activateTab(index)` shows one and `closeTab(index)` closes one (the shown tab
  if you give no index). `closeTab` returns `false` for a locked tab and for the
  only tab of the only pane; closing a pane's last tab closes the pane, as the
  tab's close button does. Opening or showing a tab makes its pane the source.
- `lister.isDual`, `lister.showsTree` and `lister.showsHidden` read or switch
  the dual display, the folder tree and hidden files.
- `lister.fs.copy`, `move`, `link` and `trash` run as normal file jobs, with
  progress and Undo, and give back what succeeded and what failed.
- `lister.fs.rename` renames files in the active pane by pattern, find and
  replace, or regular expression, and can change case or add numbers.
  `lister.fs.setAttributes` hides, locks, comments or re-dates files, and
  `lister.fs.tag` sets Finder tags.
- `lister.fs.readText`, `writeText`, `list`, `stat`, `exists` and `mkdir` read
  and write text files, list folders and create folders. Relative
  paths start at the active pane's folder. `writeText` won't replace an existing
  file unless you pass `{ overwrite: true }` (or `{ append: true }` to add to it).
  `readJSON` and `writeJSON` do the same for JSON, and `readBytes` and
  `writeBytes` work with raw bytes (a `Uint8Array`), for example to read just a
  file's first few bytes with `{ length: 16 }`. They work in the background and
  return promises, so `await` them (`await lister.fs.readText(path)`) and Lister
  stays responsive on big files, big folders and network volumes. The same names
  with a `Sync` suffix (`lister.fs.readTextSync(path)`) return the result
  directly but block Lister while they run; use them only for small local files.
- `await lister.fs.hash(fileOrBytes)` gives a file's SHA-256 (or `"md5"`,
  `"sha1"`, `"sha384"`, `"sha512"`); pass a path or bytes you already have as a
  `Uint8Array` or `ArrayBuffer`. `await lister.fs.walk(folder, { maxDepth,
  filter })` lists everything inside a folder and its subfolders. Both work in
  the background, so Lister stays responsive on big files and folders.
  `btoa` and `atob` convert binary strings to and from Base64, as in a browser.
- `lister.text.encodeUtf8` and `decodeUtf8` convert between strings and UTF-8
  bytes. `lister.path.join`, `dirname`, `basename`, `extension`, `normalize`,
  `resolve`, `relative` and `isInside` work on path text without reading the
  folder first.
- `await lister.http(url, options)` fetches a web page or calls a web API, like
  `fetch` in a browser: `response.text()`, `response.json()`, `response.status`.
  Both HTTP and HTTPS work; prefer HTTPS when the server supports it.
  Pass `{ json: data }` to send JSON. You can turn this off with **Allow scripts
  to use the network** in Settings → Scripts.
- `lister.ui.alert`, `confirm`, `prompt` and `lister.ui.clipboard` talk to you.
  Long dialog messages scroll, so buttons like **OK** and **Cancel** stay
  on-screen. Alert and confirmation text can be selected and copied.
- `lister.ui.choose(list)` shows a searchable list like the command palette:
  type to filter, use Up Arrow and Down Arrow, and press Return to pick.
  `lister.ui.form(fields)` asks several things in one dialog, with text,
  password, number, checkbox and pop-up menu fields. Scroll to reach fields
  in a long form; its buttons stay visible.
- `lister.ui.withProgress("Copying", async p => { … })` shows a small panel
  over the window with a title, a progress bar and a status line, and closes
  it when the work is done. Set `p.total`, then call `p.advance(fileName)` for
  each item. The Stop button sets `p.cancelled`, so a script can stop part way:

  ```js
  await lister.ui.withProgress({ title: "Hashing", total: files.length }, async p => {
    for (const f of files) {
      if (p.cancelled) break
      p.advance(f.name)
      await lister.fs.hash(f.path)
    }
  })
  ```
- `lister.ui.toast("Done", 3000)` shows a short message at the bottom of the
  window that fades away by itself, like a phone notification. The time is in
  milliseconds; it defaults to 2 seconds and is kept between half a second and
  10 seconds.
- `lister.opus("…")` runs any Opus command.
- `lister.toolbar.on(id, handler)` handles clicks on a button defined in
  **Settings → Toolbars**. `lister.toolbar.show(id)` and `hide(id)` add or
  remove it from the toolbar, and `isVisible(id)` reports the current state.
  A button stays disabled until a script handles it.

Scripts can also react to what happens in Lister with `lister.on(event,
listener)`. The events are `navigate` (a pane opened a different folder),
`selectionChange`, `activate` (the other pane became the source) and
`fileOperation` (a copy, move, trash or other file job finished), `tabOpen`,
`tabClose`, `focusChange` (Lister gained or lost focus), `appStart` (once,
after scripts load when Lister starts), `volumeMount` (a drive, disk image or
network volume was mounted) and `volumeUnmount` (one was unmounted or
unplugged). For
example, a script in the Scripts folder could always sort Downloads by date:

```js
lister.on("navigate", e => {
  if (e.path.endsWith("/Downloads")) e.pane.sort = { key: "modified", ascending: false }
})
```

`beforeFileOperation` runs before any copy, move, trash or other file job
starts, whether it comes from a menu, drag and drop or a script. Return `false`
to stop it, or `{ destination, onConflict }` to change it:

```js
lister.on("beforeFileOperation", e => {
  if (e.kind === "trash" && e.sources.some(p => p.includes("/Important/"))) return false
})
```

`lister.on` gives back a function that stops listening. Listeners in Scripts
folder scripts stay active until you reload scripts; ones added in Run
Function stop when you close it.

A script that keeps the app busy for more than 10 seconds without pausing is
stopped. See `docs/scripting.md` for the full reference.

### Script commands
Put `.js` files in the Scripts folder (**Tools → Scripts → Open Scripts Folder**) to
add your own commands:

```js
lister.commands.register({
  id: "select-large-images",
  title: "Select Large Images",
  run: () => lister.activePane.select(lister.activePane.items.filter(f => f.ext === "jpg" && f.size > 5_000_000)),
})
```

Each command appears in the **Tools → Scripts** menu and in the command palette
(Shift-Cmd-P), and you can give it a key in **Settings → Hotkeys**. Scripts
load when Lister starts and reload by themselves when you save a script; you
can also choose **Tools → Scripts → Reload Scripts**.

A toolbar button combines a definition from **Settings → Toolbars** with a
handler in a script. This example shows a backup button only while an external
disk called `Backup SSD` is mounted:

```js
lister.toolbar.on("backup", () => {
  lister.opus("Copy TO /Volumes/Backup")
})

lister.on("volumeMount", e => {
  if (e.name === "Backup SSD") lister.toolbar.show("backup")
})
lister.on("volumeUnmount", e => {
  if (e.name === "Backup SSD") lister.toolbar.hide("backup")
})
```

**Settings → Scripts** has the related options:
- **Scripts Folder:** use a different folder (for example one you keep in a
  synced or version-controlled place), or go back to the default.
- **Load scripts when Lister starts:** turn off to start without scripts;
  they then load only when you choose Reload Scripts.
- **Reload when scripts change:** turn off to reload only by hand.
- **Allow scripts to run programs:** turn off to stop `lister.exec` and
  `lister.execSync` from starting other programs.
- **Allow scripts to use the network:** turn off to stop `lister.http`.
- **Allow debugging in Safari:** see below.

The first time a script would run, Lister asks whether to allow it, and asks
again whenever the file changes. Scripts run with your permissions, so only
allow scripts you trust. If a script fails to load or a command fails, the
reason is shown and recorded in the Debug Log (Option-Cmd-L).

### Writing and debugging scripts
The Scripts folder includes `lister.d.ts` and `jsconfig.json`, so opening the
folder in VS Code (or another editor that understands TypeScript) gives you
completion and documentation for the whole `lister` API and underlines
mistakes as you type. Lister keeps `lister.d.ts` up to date; your own
`jsconfig.json` is never replaced. An `AGENTS.md` in the folder tells coding
assistants such as Claude Code or Codex how Lister scripts work, so you can
ask one to write a script for you; edit it as you like, Lister won't replace
it.

To step through a script, turn on **Settings → Scripts → Allow debugging in
Safari**, then in Safari turn on **Settings → Advanced → Show features for
web developers**. Each script then appears under **Develop → (this Mac) →
Lister** as "Lister — *file name*", and Run Function as "Lister — Run
Function". Open one to set breakpoints, step through code, inspect values
and type into a console that runs inside the script. A `debugger;` line in
a script pauses there while the inspector is open. While debugging is
allowed, busy scripts are not stopped after 10 seconds. Turn it off when you
are done.

### Running programs from scripts
Scripts can run other programs and read their output:

```js
const result = await lister.exec(["git", "status", "--short"], { timeout: 5000 })
lister.ui.toast(result.ok ? result.stdout : result.stderr)
```

Arguments are given as a list, so names with spaces need no quoting; there
is no shell unless you run one yourself (`["/bin/sh", "-c", "…"]`). The
program runs in the active pane's folder unless you give `cwd`, and gets
Lister's environment plus anything in `env`. Use `input` to send it text and
`timeout` (milliseconds) to stop it if it takes too long. With `check: true`,
a program that fails raises an error. The result has `stdout`, `stderr`,
`code`, `ok` and `timedOut`.

`lister.exec` lets Lister keep working while the program runs.
`lister.execSync` waits for it and freezes Lister meanwhile, so use it only
for quick commands; it gives up after 10 seconds by default and at most 60.

### Script columns
A script in the Scripts folder can also add its own column to Details view:

```js
lister.columns.add({
  id: "kb",
  title: "KB",
  align: "right",
  value: f => f.isDir ? "" : Math.ceil(f.size / 1024),
})
```

The value can be text, a number, a date, or a promise of one for slower work;
the cell fills in when it is ready. Show the column by right-clicking the
column header and picking it from the list, below the built-in columns. It is
remembered with the folder's format like any other column. From a script,
`pane.columns = ["name", "script.kb", "size"]` sets the columns directly.
Script columns can't be sorted by yet.

### Default file manager
**Settings → System → Make Lister the Default** makes folders open in Lister
everywhere macOS allows it; **Restore Finder** switches back. Other ways in:

- **Reveal files from other apps in Lister** makes "Show in Finder" in other
  apps open Lister instead, with the file selected.
- **Open folders from other apps in** chooses the current tab, a new tab or a
  new window.
- The Services menu has **Open in Lister** and **New Lister Window Here**.
- Links and scripts: `lister:///Users/me/Documents`,
  `lister://reveal/Users/me/Downloads/file.zip`, or `open -a Lister ~/Desktop`.
- The Dock icon opens a window when none is open, and its menu offers a new
  window, Home and recent folders.
- **Open a new Lister when activated with no window in this Space** makes
  Spotlight, Alfred and the Dock open a window where you are when every Lister
  window is in another Space. The new window opens on the display the pointer
  is on. Left off, they only bring the app forward.
- **Keep running after the last window closes** and **Open Lister at login**
  make it behave like Finder.

Opening a file opens its folder with the file selected. The Desktop, the
Trash, Dock stacks, Open and Save panels, and apps that talk to Finder
directly (such as Spotlight) still use Finder; macOS doesn't let another app
take those over.

### Full Disk Access
Some folders, like Mail, Messages, Safari data and Time Machine backups, need
Full Disk Access. On first launch Lister explains this and offers to open the
right page in System Settings, or you can continue without it; everything else
works normally. You can come back to it any time from **Lister → Full Disk
Access…**. In System Settings, switch Lister on, or click **+** and choose
`Lister.app` if it isn't listed.

## Keyboard shortcuts

Every shortcut can be changed in **Settings → Hotkeys**, and a command can have
more than one key. Keys used without Cmd, Option or Ctrl (like Return, Space
or F5) only act when a file list has focus, so they never get in the way of
typing.

### Moving around

Lister reuses macOS's Kind descriptions for ordinary file types across folders
and revisits while it is running. Files still arrive as one complete listing;
tags and file attributes are read afresh. Large local folders read their metadata
in parallel before appearing, reducing the wait without showing an incomplete
list. No setting is needed. Restart Lister
after changing the system language or installing apps that change file-type names.

| Keys | Action |
| ---- | ------ |
| **Return** or **Cmd-Down Arrow** | Open the selected file or folder |
| **Delete** or **Cmd-Up Arrow** or **Cmd-Esc** | Go up to the enclosing folder |
| **Cmd-[** or **Cmd-Left Arrow** | Back |
| **Cmd-]** or **Cmd-Right Arrow** | Forward |
| **Tab** / **Shift-Tab** or **Cmd-7** | Switch to the other pane |
| **Ctrl-Tab** or **Ctrl-Right Arrow** | Next folder tab |
| **Ctrl-Left Arrow** | Previous folder tab |
| **Shift-Cmd-G** | Go to a folder by typing its path |
| **Cmd-K** | Connect to a server (SFTP, FTP, SMB, WebDAV) |
| **Option-Shift-Cmd-H** / **D** / **L** / **A** | Home, Desktop, Downloads, Applications |
| **Shift-Cmd-U** | Swap the two panes' folders |

*Example:* press **Tab** to jump to the right pane, type `doc` to land on
`Documents`, press **Return** to open it, and **Delete** to come back out.

### Files

| Keys | Action |
| ---- | ------ |
| **F5** or **Cmd-5** | Copy the selection to the other pane |
| **F6** or **Cmd-6** | Move the selection to the other pane |
| **F7** or **Shift-Cmd-N** | New folder |
| **F8** or **Cmd-Delete** | Move to Trash |
| **Option-Cmd-Delete** | Delete immediately (asks first) |
| **F2** | Rename |
| **Cmd-D** | Duplicate |
| **Control-Cmd-A** | Make an alias |
| **Cmd-X**, **Cmd-C**, **Cmd-V** | Cut, copy and paste files |
| **Option-Cmd-C** | Copy the selected paths as text |
| **Shift-Cmd-M** | Move to a folder you choose |
| **Cmd-I** | Get Info |
| **Space** or **Cmd-Y** | Quick Look |
| **Cmd-O** / **Option-Cmd-O** | Open / open in a new tab |
| **Option-Shift-Cmd-O** | Open With… |
| **Shift-Cmd-R** | Reveal in Finder |
| **Option-Cmd-T** | Open the folder in Terminal |
| **Cmd-Z** / **Shift-Cmd-Z** | Undo / redo the last file operation |

*Example:* select three photos, press **F5**, and they are copied into the
folder shown in the other pane. Changed your mind? **Cmd-Z** removes the
copies. Tick **Settings → Hotkeys → Toast** on a key to see a short message
like “Copied 3 items to the other pane” when that key's operation finishes.

### Selecting

| Keys | Action |
| ---- | ------ |
| **Cmd-A** | Select all |
| **Option-Cmd-A** | Invert the selection |
| **Option-=** / **Option-Minus** | Select / deselect by pattern |
| **Option-Shift-Cmd-C** | Checkbox mode on or off |
| **Space** (checkbox mode) | Tick or untick the selected rows |

### Views and display

| Keys | Action |
| ---- | ------ |
| **Cmd-1** to **Cmd-4** | Details, List, Icons, Columns |
| **Control-Cmd-3** | Thumbnails |
| **Control-Cmd-=** / **Control-Cmd-Minus** | Larger or smaller thumbnails |
| **Option-Cmd-1** to **Option-Cmd-5** | Sort by name, extension, size, date modified, kind |
| **Cmd-J** | Folder Format: view, sort, grouping, columns and thumbnails, and save them |
| **Cmd-=** / **Cmd-Minus** / **Cmd-0** | Zoom in, zoom out, actual size |
| **Shift-Cmd-H** | Show or hide hidden files |
| **Option-Cmd-E** | Show Everything |
| **Option-Cmd-F** | Cycle Flat View |
| **Option-Cmd-S** | Show or hide the sidebar |
| **Shift-Cmd-F** | Jump to the filter field |
| **Cmd-R** | Refresh |
| **Right Arrow** / **Left Arrow** | Open / close a folder in place (expandable folders, Details view) |
| **Option-Down Arrow** / **Option-Up Arrow** | Expand / collapse the selected folder |

*Example:* press **Option-Cmd-3** to sort by size and **Cmd-3** to switch to
icons; Lister remembers both for that folder next time.

### Windows, tabs and tools

| Keys | Action |
| ---- | ------ |
| **Cmd-N** | New window |
| **Cmd-T** | New tab |
| **Cmd-W** / **Shift-Cmd-W** | Close tab / close window |
| **Shift-Cmd-T** | Reopen closed tab |
| **Shift-Cmd-P** | Command palette |
| **Shift-Cmd-L** | Run Function |
| **Option-Cmd-L** | Debug Log |
| **Cmd-F** | Find Files |
| **Cmd-,** | Settings |

### While renaming in place

| Keys | Action |
| ---- | ------ |
| **F2** | Cycle the selection: name only, extension, whole name |
| **Ctrl-N** / **Ctrl-E** / **Ctrl-A** | Select the name / extension / everything |
| **Ctrl-U** / **Ctrl-L** / **Ctrl-W** / **Ctrl-P** | Upper case, lower case, Title Case, Sentence case |
| **Up Arrow** / **Down Arrow** or **Shift-Tab** / **Tab** | Save and rename the previous / next file |
| **Ctrl-Up Arrow** / **Ctrl-Down Arrow** | Step through names you typed earlier |
| **Ctrl-Shift-Up Arrow** / **Ctrl-Shift-Down Arrow** | Copy the name of the file above / below (add **Option** to include its extension) |
| **Ctrl-Shift-Home** | Put the original name back |
| **Return** / **Esc** | Save / cancel |

*Example:* to rename a run of photos, press **F2** on the first, type
`Beach 01`, press **Down Arrow**, type `Beach 02`, and so on; each name is
saved as you move on.
