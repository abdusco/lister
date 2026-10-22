# The Opus command language

Everything recovered about Opus's internal command language, and how to pick the
work back up. Parked here deliberately: the clone is concentrating on interface
and behaviour first, and the command language can be wired up afterwards.

All of it is extracted from `reference/dopus-13.25/dopus.exe` (SHA-256
`f7abb6e5ac16b3889fe7c2666e693df040fb6a0e398b3361afbb0cfe76115979`) with
`scripts/extract-opus-commands.py`. Nothing here is guesswork or documentation
recall: it is Opus's own tables.

## Where the data lives

| file | contents |
| --- | --- |
| `analysis/commands/command-table.tsv` | the 29 commands: display name, internal name, grammar, handler address |
| `analysis/commands/grammars.tsv` | each command's full argument grammar, by offset and RVA |
| `analysis/commands/modules.txt` | the 29 module identifiers (`cmd_go`, `cmd_copy`, …) |
| `analysis/commands/option-tables.txt` | 29 groups mapping an argument value to its bitmask |
| `analysis/commands/command-ids.tsv` | 98 records mapping a menu command id to an internal name |
| `analysis/commands/default-toolbars.txt` | the embedded default toolbars and menus, in the command language |
| `analysis/commands/internal-functions.txt` | leaked `if_<Command>` implementation names |
| `analysis/rtti-classes.txt` | 3118 C++ RTTI class names |

Regenerate everything with:

```sh
scripts/extract-opus-commands.py reference/dopus-13.25/dopus.exe analysis/commands
```

## Grammar notation

Opus writes each command's arguments as one compact string:

```
PATH,BACK/S,FORWARD/S,UP/S,ROOT/O[<normal>,collapse],NEW/O[<position>,max,min,...]
```

| notation | meaning |
| --- | --- |
| `NAME` | a positional value |
| `NAME/S` | a switch — present or absent, takes no value |
| `NAME/K` | a keyword argument that takes a value |
| `NAME/O[a,b,c]` | an option list; an entry in `<angle brackets>` is the default |
| `NAME/M` | accepts multiple values |
| `NAME/F` | a file list; `/D` a directory |
| `NAME=ALIAS` | the argument has a second accepted spelling |
| `/N` | numeric value |
| `/R` | raw, unparsed remainder |
| `/P` | accepts a path |
| `/Z` | zero-able |
| `/&` | repeatable |
| `[!list]` | the accepted values come from a named source, e.g. `[!filetypes]` |
| `/Q[<normal>,shift,alt,ctrl]` | the argument is qualified by a held modifier key |
| `/*[<always>,shift,alt,ctrl]` | as above, and `always` is the default |

A `<placeholder>` inside an option list means "any value here", e.g.
`ROOT/O[<normal>,collapse]` accepts `ROOT`, `ROOT=normal` or `ROOT=collapse`.

## The command table

All 29 commands, with the internal name Opus registers them under and the
address of the handler function. Addresses are file-relative RVAs; add the image
base `0x140000000` for a Ghidra address.

| command | internal | handler | grammar |
| --- | --- | --- | --- |
| Clipboard | *(none)* | `0xabf480` | 762 chars |
| CLI | *(none)* | — | 526 |
| Close | `closelister` | `0xac8400` | 337 |
| ContextMenu | *(none)* | `0xacaea0` | 151 |
| Copy | `copy` | `0xacded0` | 1613 |
| Print | `print` | `0xb73bb0` | 381 |
| CreateFolder | `makedir` | `0xb5b260` | 218 |
| Undo | `undo` | `0xbc4e30` | 98 |
| SetAttr | `setattr` | `0xaaa8d0` | 540 |
| FileType | *(none)* | `0xaf7ce0` | 462 |
| GetSizes | `getsizes` | `0xb10030` | 205 |
| Delete | `delete` | `0xae8f50` | 297 |
| Properties | `properties` | `0xb49a90` | 514 |
| Find | *(none)* | `0xb02a00` | 1025 |
| Go | *(none)* | `0xb13cc0` | 3663 |
| Toolbar | *(none)* | `0xbc10a0` | 736 |
| Recent | `recentlist` | `0xb768f0` | 266 |
| Show | `show` | `0xbb4f90` | 694 |
| Prefs | `prefs` | `0xb6c9f0` | 1435 |
| Help | `help` | `0xb32220` | 546 |
| Select | `selectwild` | `0xb8fb00` | 1180 |
| Set | *(none)* | `0xb9dfa0` | 5970 |
| Rename | `rename` | `0xb7c090` | 560 |
| Favorites | `favoriteslist` | `0xaef770` | 573 |
| Join | `join` | `0xb52450` | 52 |
| Play | `play` | `0xb68240` | 26 |
| Split | `split` | `0xbbab80` | 95 |
| Image | *(none)* | `0xb355f0` | 598 |
| Marker | *(none)* | `0xb65700` | 76 |

Two things to note:

* `Clipboard` and `CLI` have no internal name in the table. `CLI`'s grammar has
  no `lea` reference at all — it is reached some other way, so its registration
  was not visible to the scan. Everything else is complete.
* `Set` has the largest grammar by far, and the display names in the table are
  the ones Opus shows; the internal names are what the *command id* table and the
  default toolbars refer to.

## Full grammars

`analysis/commands/grammars.tsv` has all of them. The ones most worth reading
first, because they are what a file manager actually needs:

### Go

```
PATH, BACK/S, FORWARD/S,
BACKLIST/O[<normal>,namesonly,noicons,keys,sort,maxwidth=],
FORWARDLIST/O[<normal>,namesonly,noicons,keys,sort,maxwidth=],
UP/S, ROOT/O[<normal>,collapse], CURRENT/S,
NEW/O[<position>,max,min,norm,source,dest,lockoff,tree,notree,dual,dualhoriz,dualvert,
      nodual,viewpane,noviewpane,findpanel,findsimple,findadvanced,syncpanel,dupepanel,
      noutilitypanel,metapane,nometapane],
OPENINDUAL/O[<default>,horiz,vert],
REFRESH/O[<current>,tree,both,all,source,dest,viewpane,left,right,expanded,noexpanded,
          state,nostate,filterclear,filterkeep,groupstate,nogroupstate],
PATHFIELD/S/P, PATHFIELDHISTORY/S/P, PATHFIELDTREE/S/P, PATHFIELDFAVES/S/P,
PATHENTRY/O[<source>,dest,left,right],
DRIVEBUTTONS/O[<all>,fixed,network,cdrom,removable,ramdisk,mtp,labels,noletters,multifunc,
               multifunctabs,lettersbeforelabels,offline,online,hideempty,iconletterson,
               iconlettersoff],
FTPSITE/K[!ftpsites], FTPSITELIST/O, FTP/S, USER/K, CONTEXT/O/P, CONNECT/O, DISCONNECT/S,
FTPSITEICONS/S, OPENINLEFT/S, OPENINRIGHT/O[<default>,horiz,vert], OPENINDEST/S, SWAP/S,
DESTPATH/S, DUALPATH/K, IGNOREQUAL=IGNORESHIFT/S/P, EXPANDTREE/S/P,
REFRESHTHUMBS/Q[<always>,shift,alt,ctrl], OPENCONTAINER/O[<parent>,target,noselect],
FROMSEL/S, VIEW/K[LargeIcons,SmallIcons,List,Details,Power,Thumbnails,Tiles],
LAYOUT/K[!layouts],
HISTORYLIST/O[<normal>,namesonly,noicons,keys,sort,maxwidth=], LASTACTIVELISTER/S,
NEWTAB/O[<normal>,nofocus,nofindexisting,findexisting,findinactive,tofront,deflister,
          default,dupe],
TABCLOSE/O[<current>,left,right,source,dest],
TABCLOSEALL/O[<all>,left,right,force,expand,no,dest],
TABDUPLICATE/O[<here>,dual,full,nolock,nocolor,active],
TABMOVE/O[<normal>,<position>,active,split,splitlister],
TABSELECT/K[first,last,prev,+1,-1,<index>,home,noload], TABGROUPLOAD/K[!tabgroups],
TABGROUPSAVE/O[<normal>,<name>,!both,!closeall,!nocloseall,!current,!quiet,!unless,!forget],
TABGROUPLIST/O[<normal>,keys,icons,nohighlight,savecurrent], SWITCHPATH/K/M, IE/O/P,
PATHFIELDPATHTREE/S/P, USEQUALKEYS/S, FOLDERCONTENT/O[!foldercontentargs],
FROMFOLDERCONTENT/S/P, NOSWITCH/S/P, KEYARGS/K/M, TABUNDOCLOSE/S,
TABLOCK/K[lock,lockchanges,lockreuse,off,toggle,all,left,right,menu], COMPATIBILITYFILES/S,
TABNAME/O[<name>,!edit], UNDOCLOSELISTER/O[<normal>,closeexisting], TABSCROLL/O, FTPCMD/K/R,
GROUPCOLLAPSE/K, GROUPEXPAND/K, PATHFLAGS/K/N/P, QUERYFIELD/S/P, EJECT/S, TABLOCKDIR/S,
CURDIR/O[<normal>,rootmode], DRIVEDROPDOWN/S/P,
TABLIST/O[<normal>,keys,sort,sortpath,icons,namesonly,maxwidth=,lockicons],
EXISTINGLISTER/O[<alltabs>,seltabsonly], TABFINDEXISTING/S,
TABLINK/K[on,off,toggle,navlock,reset,unlinkall,menu], TITLE/K, FINDTITLE/K, TABSWAP/O,
INITIALDIR/S, RUNEMBEDDEDIFNOTFOUND/S, FROMFAVES/O/P,
FDBBUTTONS/O[<auto>,back,forward,up,upback,copy,swap,layout,noicons,nolabels,dropdowns],
WHENDUAL/K[checkmouse,deffocus,anydevice], NOSCRIPT/S, TABPOS/K[first,last,+1,-1,<index>],
NEXTCRUMB/S, LASTCRUMB/S, TOFRONT/S, TABCOLOR/K[<color>,reset,edit], TABGROUPFORCE/S,
REBUILDTREE/O[<source>,dest,left,right,both], HEADING/O, AUTOPARENT/S/P,
EXPANDBRANCH/O[<expand>,toggle,toggleall,collapse,top,wild,regexp,noparent,clearselect,
                case,script,subsequent,deepest,levels:],
BACKGROUNDCOLOR/K[<color>,reset,edit], COPYARGS/K/R,
REMEMBERTREEEXPANSION/O[<source>,dest,left,right,both],
RESTORETREEEXPANSION/O[<source>,dest,left,right,both,reset,list], NAME/K,
TREECOLLAPSE/O[<source>,dest,left,right,both,focus,all,first,second,full],
TABSWITCHER/O[<normal>,taborder], DISKREMOVAL/S/P,
TREEEXPAND/O[<source>,dest,left,right,both,focus,all,first,second],
TREESETPINSTATE/O[<toggle>,on,off], FAVEBRANCH/O/P, HOMEDIR/O[<normal>,update,reset],
LIMITPATH/K/M/P[<path>,current,reset], ROOTTREE/S/P, TABGROUPDESC/K, SETFOCUS/S,
FORMATPATH/S, OPENIFFILE/S/P, NETUSER/K, NETPASS/K, NETPROMPT/S
```

Worth calling out: `Go` is not just navigation. It owns the path field, the
folder tree, drive buttons, tabs, tab groups, FTP sites, layouts, the file
display's back/forward/up buttons (`FDBBUTTONS`) and even the breadcrumb
(`NEXTCRUMB`, `LASTCRUMB`).

### Select

```
PATTERN, ALL/S, ALLFILES/S, ALLDIRS/S, NONE/S, INVERT/S, RESELECT/S, SIMPLE/S,
ADVANCED/O[<normal>,<filter>], FILTER/O[<normal>,list], HIDESEL/O[<normal>,files,dirs],
HIDEUNSEL/O[<normal>,files,dirs], SHOWHIDDEN/O[<normal>,files,dirs], DESELECT/S, NOPATTERN/S,
SYNC/K/P, MAKEVISIBLE/O[<normal>,immediate], TYPE/K[files,dirs,focus],
FILTERFLAGS/K[select,deselect,hide,hidenomatch,showhidden,deselectnomatch], DESELECTNOMATCH/S,
SOURCETODEST/O[<normal>,noext,notin,in], DESTTOSOURCE/O[<normal>,noext,notin,in],
FIRST/O[<normal>,visible], NEXT/O[<normal>,mark,nodeselect,row,sortfield],
PREV/O[<normal>,mark,nodeselect,row,sortfield], DEFEXT/S/P, FROMCHECKS/S, TOCHECKS/S, REGEXP/S,
SIMILAR/O[<normal>,trueext,sortfield], SIMILARBASE/S, THIS/S, RANGE/K,
LAST/O[<normal>,visible], EXACT/S, HIDEUNAFFECTED/S, SHOWUNAFFECTED/S,
DATE/K[created,both,<date>,newest,oldest], SIZE/K[<size>,largest,smallest],
FROMSCRIPT/O[<normal>,unhide], SHOWFOCUS/S, SETFOCUS/S, DESELECTOTHERTYPE/S, FILTERDEF/K/R,
GROUPNAME/O, DUPES/S, EXCLUDE/K/M/P, HIGHLIGHTCLEAR/S, HIGHLIGHTCOLUMN/K, IGNORECHECKBOXMODE/S,
PATH/K, NOTCOPYING/S, NOCOLUMN/S, CASE/S, IGNOREDIACRITICS/S, TOGGLECHECKS/S,
SAVE/O[<default>,name:], RESTORE/O[<default>,name:,nodeselect,ignorepath]
```

`Select` is the wildcard-matching command, and the reason its module is called
`selectwild`. It does far more than "select all": it hides, highlights, syncs
selection between the two panes (`SOURCETODEST`, `DESTTOSOURCE`) and drives the
checkbox selection mode (`TOGGLECHECKS`, `FROMCHECKS`).

### Copy

```
FILE/M/F, MOVE/S, AS/O, HERE/S/&, DUPLICATE/S, MOVEWHENSAME/S, RENAMEWHENSAME/S,
MAKELINK=MAKESHORTCUT/O[<shortcut>,junction,hardlink,softlink,auto,relsoftlink,autonosoft],
FILTER/O/*[<always>,shift,alt,ctrl], EXTRACT/O[<top>,sub,checkout],
ARCHIVE=ZIP/O[<all>,single,keepfolder,nokeepfolder],
UPDATEALL/O[<both>,size,date,smaller,larger],
UPDATEEXISTING/O[<both>,size,date,smaller,larger], UPDATETOLERANCE/K/N, SKIPFOLDERS/S/P,
JOINTO/K/P, DATES/S/P, NODATES/S/P, NOCACHE/S/P, MOVEWHENFS/S/P,
ADDTOARCHIVE=ADDTOZIP/O[<default>,fullpaths,nofullpaths,keepfolder,nokeepfolder],
TO/K/D[<path>,ask,ask$], SENDMAIL/O, NOZIPBATCH/S/P, SENDTO/K, BURNCD/S,
INSTALLFONT/O[<all>,user], FORCE/S, SYNC/S, WINMSGR/K/P,
WHENEXISTS/K[ask,skip,replace,rename,renameold,resume,merge,keepnewer,recycle], COLLLIST/S,
CREATEFOLDER/O, MAKECOLLSHORTCUT/S/P, CLEARREADONLY/K[yes,no], COPYSECURITY/K[yes,no],
COPYPROPERTIES/K[yes,no,fastest], MARKSOURCEARCHIVE/K[yes,no], MARKDESTARCHIVE/K[yes,no],
COPYATTR/K[yes,no], COPYDESC/K[yes,no],
COPYFILETIMES=COPYTIME/K[all,none,onlymodified,onlycreated], UPDATESECURITY/K[yes,no],
COPYDIRTIMES=COPYDIRDATES/K[all,none,onlymodified,onlycreated], COPYCREATIONTIME/K/P,
FLATVIEWCOPY/K[single,recreate,ask,autosingle], COPYTOCOLL/K[member,sub,ask], BUFSIZE/K,
MOVEWITHSHIFT/S, MAKEDEST/S/P, MAKESFX/O, INCLUDEINLIBRARY/O[!liblist],
QUEUE/O[<auto>,none,shift,quiet,noisy], COPYOWNER/K[local,all,no], UNATTENDED/K[yes,no],
PATTERN/K, NONBUFIO/K[yes,no,<threshold>], NOQUEUEWHENSAME/S, AUTOSELECT/K[yes,no],
IGNOREEXT/S, COPYSPARSE/K[yes,no], FILTERDEF/K/R/?, DELEGATE/K[yes,no], SYNCSTAGE/S/P,
STRIPMOTW/K[yes,no], READAUTO/O[<yes>,no,dual,left,right,tab,nofocus]
```

`Copy` and `Move` are the same command: `MOVE/S` switches it. `WHENEXISTS` is
Opus's conflict policy (note `keepnewer`, `renameold`, `recycle` — richer than
the three cases the clone has). `QUEUE` is the copy-queue behaviour, and
`EXTRACT` makes it an archive command.

### Delete

```
FILE/M/F, ALL/S, QUIET/S, FORCE/S, RECYCLE/S, NORECYCLE/S, SHIFT/S,
FILTER/O/*[<always>,shift,alt,ctrl], FROMFOCUS/S/P, REMOVECOLLECTION/O[<normal>,auto],
SECURE/O, SYNCSTAGE/S/P, NOFROMFOCUS/S/W, EMPTYRECYCLE/O, FAILNOTEMPTY/S, UNDORENAME/S/P,
SKIPNOTEMPTY/S, SKIPNOTEMPTYREC/S/P, FILTERDEF/K/R/?, ERASEEMPTYSPACE/O
```

`RECYCLE`/`NORECYCLE` rather than a `FORCE` boolean is worth noting: the clone
currently maps `FORCE` and `NORECYCLE` to permanent deletion, which matches
`NORECYCLE` but not `RECYCLE`.

### Set

`Set` has **157 arguments**. `analysis/commands/grammars.tsv` has the whole
grammar; the argument names alone are worth having to hand, because they are the
complete list of things about a Lister that can be changed:

```
VIEW STATE TREE DUAL COPYFILTER DELFILTER FILTERS OUTPUT LISTERCMD FORMAT SORTBY
SORTNUMERIC SORTREVERSE SORTWORDS SORTORDER COLUMNS COLUMNSADD COLUMNSREMOVE
COLUMNSTOGGLE SOUNDS VIEWPANE VIEWPANESIZE FTPMODE HIDE LISTERPOS LISTERSIZE READONLY
SHOWFILTERFILENAME SHOWFILTERATTR SHOWFILTERFOLDERS HIDEFILTERFILENAME HIDEFILTERATTR
HIDEFILTERFOLDERS LAYOUT FILESFROMDROPONLY UTILITY FLATVIEW WINMSGR CHECKBOXMODE
AUTOSIZECOLUMNS CONTENTTYPE STATUSBAR FORMATLOCK CONTENTFORMAT HIDESYSTEMFILES FILTER
SPACER SOURCE DEST FOCUS NAVLOCK CLEARFILTERS ICONS KEEPFOLDERSALPHA QUICKFILTER ADMIN
SHOWCOMPATIBILITYFILES LANGUAGE FULLROWSELECT METAPANE METAPANESIZE GROUPBY GROUPREVERSE
GROUPCOLLAPSE GLOBALHIDEFILENAME GLOBALHIDEFOLDERS GLOBALHIDEFILTER GLOBALHIDEHIDDEN
GRIDLINESH QUICKFILTERFLAGS QUICKFILTERCLEAR INVERT DUALSIZE RELDIMENSIONOVERLAYS
GROUPFOLDERSATTOP FOLDERTREESIZE THUMBNAILLABELS TREESHOWPATHTOSEL FONTSCALE LISTERTITLE
THUMBNAILRATINGS SORTNAMEEXTSEPARATELY STATUSBARSTYLE ENABLELABELFILTER LABEL SHOWSECONDS
SHOWMILLIS JOBSBAR SIDE CALCFOLDERSIZES VIEWPANESHELLTHUMBS VIEWPANESHELLICONS HIDEEXT
AUTOSIZE SHOWFILTERFOLDERATTR HIDEFILTERFOLDERATTR MANUALSORT MANUALSORTRESET
MANUALSORTSAVE ICONMODESORTHEADER RECYCLEBINEMPTY GRIDLINESV TREELOCK COMBINESINGLEGROUPS
SHOWEVERYTHING SAVEFORMAT SCRIPTDISABLE VIEWERTOOLBAR FDBTOOLBAR NOSCRIPT RELATIVESIZEGRAPHS
RELATIVEDATEGRAPHS DISABLEGLOBALHOTKEYS BLURFILENAMES VIEWPANELOCK TABPOSITION
GROUPINDIVIDUAL TABWIDTH DELRECYCLEBIN EXPANDABLEFOLDERS HEADING CLEARSYNC GROUPORDER
SORTNEWFILES FORMATLIST GROUPCOMBINE COLUMNSFREEZE GROUPSCHEME IMAGEASPECTOVERLAYS
THUMBSTRETCH DARKMODE SPACING SPACINGSCHEME FRIENDLYDATES PRESET DELRECYCLECONFIRM
MINIMIZEPROGRESS CONFIRM NOOP PROGRESSCMD EVALUATORDISABLE THUMBNAILBORDERS BACKGROUNDIMAGE
BACKGROUNDIMAGEOPTS INFOTIPS PAIREDFOLDERS TITLEBARTOOLBARS FORMATREMEMBER FORMATRESTORE
HIDEFOLDERTABS FAYTFINDOPTIONS TYPEFILTERMENU PERMANENTHIDEFILENAME PERMANENTHIDEFOLDERS
PERMANENTHIDEFILTER CLEARAUTOFORMATS DELAY
```

This is the single most useful list in the whole extraction for the interface
work: it is the definitive inventory of Opus's visible surface. `STATUSBARSTYLE`,
`FRIENDLYDATES`, `GRIDLINESH`/`GRIDLINESV`, `FULLROWSELECT`, `SPACING`,
`DARKMODE`, `THUMBNAILLABELS`, `RELATIVESIZEGRAPHS`, `BLURFILENAMES`,
`VIEWPANELOCK`, `JOBSBAR` and `INFOTIPS` are all things the clone can grow into.

## Option tables

`analysis/commands/option-tables.txt` has 29 groups of `value → bitmask`. They
are the internal enum values for arguments that take a fixed set, and they
confirm the accepted spellings:

```
default 0x0  largeicons 0x1  smallicons 0x2  list 0x3  details 0x4
power 0x5  thumbnails 0x6  tiles 0x7  cycle 0x9

On 0x1  Off 0x2  Toggle 0x4  ToggleOff 0x40  Grouped 0x8  Mixed 0x10
MixedNoFolders 0x20  KeepFormat 0x80
```

## Command ids

`analysis/commands/command-ids.tsv` maps a menu command id to the internal name
and the argument text:

```
0x7029  VIEW=LargeIcons  largeicons    0x2000
0x702c  VIEW=Details     detailsmode   0x10000
0x7011  (none)           delete       0x4
0x7012  (none)           rename       0x80
0x7990  (none)           makedir      0x10
```

This is the bridge between the *language* and the *interface*: it is how a menu
item or accelerator key names a command.

## Default toolbars

`analysis/commands/default-toolbars.txt` holds the toolbars and menus Opus ships
with, written in the command language. They are the best evidence for real
usage and are a ready-made specification for the clone's default toolbar:

```
Go DRIVEBUTTONS=lettersbeforelabels HEADING
Go /desktop USEQUALKEYS
Go /quickaccess FOLDERCONTENT=norecurse,nofiles,sortnone HEADING
Go * EXPANDBRANCH=wild,toggleall,top
Set FLATVIEW=On,Grouped
Set DUAL=Toggle,Remember
Set VIEWPANE=Toggle
Set METAPANE=Toggle
Set STATUSBAR=Toggle
Set TREE=Toggle,Right
Set FRIENDLYDATES=today
Set GRIDLINESH=toggle CONFIRM
Set FULLROWSELECT=Toggle,NameCol
Set CHECKBOXMODE=Toggle CONFIRM
Copy DUPLICATE
Favorites SMART SHOWICONS USEQUALKEYS NOOPENINTABS HEADING
Set UTILITY=Undo,Toggle
```

## Modifiers and Evaluator functions

These come from the *language pack*, not the binary, and are already extracted:

* `analysis/english/strings.tsv`, ids **23816–23870** — the 63 `@` modifiers
  (`@set`, `@if`, `@confirm`, `@disablenosel`, `@async`, …), each with the
  description Opus shows.
* ids **27500–30700** — the Evaluator function reference (`RegEx`, `Match`,
  `DatePart`, `Dialog`, `Run`, `ParseDate`, …).
* ids **30463–30759** — later additions (`@clearoutput`, `@requires`,
  `@nodrop`, `@skipallerrors`).

The full modifier table is already encoded in the clone, in
`OpusCommandLanguage.modifierReference`, keyed by name with the reference string
id so it can be diffed after an Opus upgrade.

## How this was recovered

Recorded because the method has two traps that cost real time.

1. **Search UTF-16, not ASCII.** An earlier pass concluded the command set was
   absent from the binary because a search for `DRIVEBUTTONS` found nothing. It
   is a Delphi/C++ program; the strings are UTF-16. Search
   `data.count(token.encode("utf-16-le"))`.

2. **Do not cap string reads.** The first extractor read at most 2048 UTF-16
   characters per string, which silently truncated `Set` (5970 characters) into
   three fragments and made the grammar table look like it had 32 entries. Read
   to the terminator.

Finding the tables:

* The **command modules** are in a pointer array in `.data` at file offset
  `0x1BFB310`; the 29 `cmd_*` names are the entries.
* The **grammars** are UTF-16 strings in `.rdata` around `0x18293B0`–`0x1834EE0`.
* There is **no pointer table to the grammars and no table of command names**.
  They are reached only from code, so binding a grammar to its command needs the
  code. `scripts/extract-opus-commands.py` scans `.text` for RIP-relative `lea`
  instructions and reads the registration sequence, which is:

  ```
  lea reg, [Display name]      e.g. "Close"
  lea reg, [Internal name]     e.g. "closelister"   (often absent)
  lea reg, [Grammar]           e.g. "PROGRAM/O[<normal>,...]"
  lea reg, [Handler]           a .text address
  ```

  Walking backwards from a grammar gives its names; walking forwards gives its
  handler.

The `option-tables`, `command-ids` and `default-toolbars` offsets are hard-coded
in the script because they are not derivable from the PE headers.

## What the clone already has

| piece | where |
| --- | --- |
| function/command/modifier parsing | `Sources/ListerCore/OpusCommand.swift` |
| modifier reference (63 entries, with ids) | `OpusCommandLanguage.modifierReference` |
| `Go` decoding, path aliases | `Sources/ListerCore/OpusGo.swift` |
| `Set` decoding against the real grammar | `Sources/ListerCore/OpusSet.swift` |
| path patterns, `@ifsel` | `Sources/ListerCore/OpusConditions.swift` |
| execution against the window | `Sources/Lister/OpusRunner.swift` |
| Run Function sheet (⌘⇧L) | `Sources/Lister/RunFunctionSheet.swift` |
| command palette (⇧⌘P) | `Sources/Lister/CommandPalette.swift` |
| unit checks | `Tests/ListerCoreTests/main.swift` (511 checks) |

Implemented commands: `Go`, `Copy`, `Move`, `Delete`, `Rename`, `CreateFolder`,
`Properties`, `Select`, `Set`, `Refresh`, `Close`, `Clipboard`, `Copy DUPLICATE`. Everything else is reported as
not implemented rather than silently ignored.

## Open questions and next steps

* **`CLI`'s grammar has no `lea` reference**, so its registration was not found.
  Its display name is also missing from the table. Worth resolving with a
  disassembler: the handler is not known.
* **`if_` implementations** — 18 names leaked (`if_Go`, `if_Copy`,
  `if_GoContextDriveButtons`, `if_DeleteFile`, …). Only implementations using
  C++ lambdas leak a name, so the list is a sample. With the handler RVAs in
  `command-table.tsv` the real function names can be applied in Ghidra, which
  makes the rest of the analysis far easier.
* **Handler addresses: confirmed.** They were derived from the `lea` immediately
  after each grammar. Every one checked lands exactly on a function entry point
  in Ghidra, and the function sizes track the grammars, which is good evidence
  the binding is right:

  | command | handler | body size |
  | --- | --- | --- |
  | Set | `0x140b9dfa0` | 38,687 bytes |
  | Go | `0x140b13cc0` | 33,907 |
  | Copy | `0x140acded0` | 8,632 |
  | Delete | `0x140ae8f50` | 6,629 |
  | Marker | `0x140b65700` | 141 |

  `Set` and `Go` being the two largest matches their grammar sizes (5970 and
  3663 characters); `Marker` taking 141 bytes matches its 76-character grammar.

  The binary is loaded in Ghidra as `/dopus/dopus.exe` in the `zyxel` project
  and is fully analysed (63,176 functions), so resuming means opening it and
  decompiling from these addresses.
* **`Set` is the big one.** 157 arguments; the clone decodes a handful. It is
  the natural next piece of command work, and it maps almost one-to-one onto
  interface work — every argument is something visible.
* **The Evaluator** (Opus's expression language, used by `@if`, `@eval`,
  `@label`, `@icon`) is only known from its reference strings so far. Its grammar
  is a separate system and has not been extracted.
* **Where Opus resolves path aliases** is still unknown. `/desktop`,
  `/mydocuments`, `/mycomputer`, `/network`, `/programfiles` and `/trash` each
  appear only in the toolbar definitions and one or two isolated places, so
  `OpusAlias` in the clone is a macOS-flavoured reconstruction rather than a
  transcription. See `docs/opus-reference.md`.

## For the interface work

One extraction is run and one is written; they are the ones that matter most for
interface and UX.

* **Dialogs — done.** `scripts/extract-opus-dialogs.py` parses the **364
  RT_DIALOG** resources in `english.dll` into
  `analysis/english/dialogs.json` and a readable `dialogs.txt`: each dialog's
  title, font, size and position, and every control's class, id, text and
  rectangle in dialog units. 113 distinct titles, and they are exactly the
  surfaces the clone needs — *Rename*, *Confirm File Replace*, *Print Folder
  Contents*, *Change Attributes and Timestamps*, *Image Conversion*, *Command
  Editor*, *Script Management*, *Edit Evaluator Column*, *Edit Thumbnail Render
  Style*, *Window Info*.

```sh
scripts/extract-opus-dialogs.py reference/dopus-13.25/Language/english.dll analysis/english
```

* **Dialog layouts — empty.** The 211 `AFX_DIALOG_LAYOUT` resources are all
  2-byte stubs (`00 00`). MFC's layout resource is present but carries nothing,
  so Opus does its own resizing and there is no geometry data to recover from
  there. The dialog rectangles above are the only layout evidence.

* **Icons and wording — already extracted.** `analysis/icons-default.txt` and
  `analysis/icons-buttons.txt` hold the icon vocabulary: 612 named icons with
  sprite positions, and the 165 names a toolbar button may use.
  `analysis/english/strings.tsv` holds the wording.

### The `Set` argument list is the interface specification

For the interface phase the most valuable single artefact is the `Set` argument
list above. Every entry is something visible or adjustable, so it works as a
checklist of Opus's surface: `STATUSBAR` and `STATUSBARSTYLE`, `TREE` and
`FOLDERTREESIZE`, `GRIDLINESH`/`GRIDLINESV`, `FULLROWSELECT`, `SPACING`,
`FRIENDLYDATES`, `THUMBNAILLABELS`/`THUMBNAILRATINGS`/`THUMBNAILBORDERS`,
`RELATIVESIZEGRAPHS`/`RELATIVEDATEGRAPHS`, `BLURFILENAMES`, `VIEWPANELOCK`,
`JOBSBAR`, `INFOTIPS`, `DARKMODE`, `METAPANE`/`VIEWPANE`/`UTILITYPANE`,
`CHECKBOXMODE`, `GROUPBY`/`GROUPORDER`/`GROUPSCHEME`, `COLUMNS*`, and
`FDBBUTTONS`/`TITLEBARTOOLBARS`/`VIEWERTOOLBAR` for the chrome.
