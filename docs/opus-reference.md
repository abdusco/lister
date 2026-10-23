# Directory Opus 13.25 — reference material

Notes on what the reference installation contains, where each artifact came from,
and which parts of it the macOS clone should treat as authoritative.

The reference is Directory Opus 13.25 (build 2026-08-24), installed from
`DOpusInstall-13.25.exe`, an Inno Setup 6.7.0 package.

## Getting the files out

The installer is Inno Setup 6.7.0. No released `innoextract` reads that format —
1.10-dev tops out at 6.3.3 — so the payload was extracted with an unmerged
innoextract PR (#210, "Add support for Inno Setup 6.4.2 through 7.0.2") plus a
local patch that skips the installer-UI header section it cannot parse. That
section only holds wizard bitmaps and plugins, none of which are program files.

`scripts/patch-inno-offsets.py` is a smaller alternative that sidesteps the
innoextract PR entirely. Inno 6.7 widened the loader offset table from 32-bit to
64-bit fields; the script reads the real table from PE resource `RCDATA/11111`
and rewrites it in the pre-6.4 form in a scratch copy of the installer, which an
unpatched innoextract then parses. Both routes are recorded here because the
scratch copy is convenient for re-running extraction.

The extracted tree lives outside version control in `reference/` (68 MB, 76
files). It is regenerable, so it is gitignored; only derived analysis is
committed.

## What was extracted

```
reference/dopus-13.25/
    dopus.exe            37 MB  the main program
    dopusrt.exe                  runtime helper for shell integration
    dopuscm.exe                  context-menu host
    dopuscma.exe                 context-menu host (elevated)
    d8viewer.exe                 standalone viewer host
    dowshlp.exe                  shell helper
    dopuslib.dll         1.3 MB  shared utility library
    dopuslib32.dll               the 32-bit build of the same library
    dopushlp.dll                 shell property-page helper
    dopusbch.dll                 batch/queue helper
    innohelp.dll                 installer help
    libeay32.dll ssleay32.dll    OpenSSL (FTP/TLS)
    transkey.opusml              translation key map
    Language/                    24 locale packs + english.dll
    VFSPlugins/                  7z.dll, opus7zip.dll, unrar64.dll
    Viewers/                     16 viewer plugins
    Images/  Policies/  stockcert.txt
reference/dopus-13.25-commonappdata/GPSoftware/Directory Opus/
    Buttons/*.dop                sample toolbars in the Opus command language
    Icons/DOpus9.dis             icon set
```

## Language packs

English ships as a resource-only DLL, `Language/english.dll`. Every other locale
ships as `Language/<locale>.opusml`, which is a ZipCrypto-encrypted ZIP holding
`details.json`, `<locale>.json`, `icon-lg.png`, `icon-sm.png` and a `signature`.
Those entries are deflate-compressed, so there is no practical known-plaintext
crack; the English DLL is the useful artifact and needs no cracking at all.

`scripts/extract-opus-strings.py` parses `english.dll` and writes the string
inventory to `analysis/english/`:

| file | contents |
| --- | --- |
| `strings.tsv`, `strings.json` | 9430 UI strings, keyed by Windows string ID |
| `accelerators.txt`, `.json` | 8 accelerator tables: shortcut → command id |
| `inventory.json` | all 1245 resources with type, name, offset, size |
| `menus.txt`, `menus.json` | empty — Opus builds its menus at runtime |

Resource types in the DLL: 657 STRINGTABLE blocks, 364 DIALOG, 211
`AFX_DIALOG_LAYOUT`, 8 ACCELERATOR, 2 BITMAP, 1 VERSION, 1 MANIFEST. There are
no MENU resources, which matches how Opus works: toolbars and menus are data
(`.dop` XML) rather than compiled resources.

The string table is a complete feature inventory in the program's own words. It
includes the full **command modifier reference** (`@set`, `@if`, `@confirm`,
`@disablenosel`, …) around ids 23816–23870, and the full **Evaluator function
reference** (`RegEx`, `Match`, `DatePart`, `Dialog`, `Run`, …) around ids
27500–30700, plus the default OnClick script templates.

## Program resources

`dopus.exe` carries its own resources, extracted to `analysis/dopus-res/` by
`scripts/extract-dopus-resources.py`:

| resource | contents |
| --- | --- |
| XML 298 | default icon set (Glass): 612 named icons with sprite row/col |
| XML 523 | default icon set (Flat): same vocabulary |
| XML 300 | toolbar button images: 165 icon names |
| XML 301–303 | swap, licence-manager and licence-restriction icon sets |
| XML 305 | Unicode CLDR `windowsZones` table (time-zone names) |
| PNG ×173 | button sprites and default icon sheets at 22/32/48/64 px |
| BIN 425 | unencrypted ZIP: the PortableApps help page |
| BIN 429 | a Chinese error string, plain text |

Derived lists are committed as `analysis/icons-default.txt` (612 icon names with
sprite positions) and `analysis/icons-buttons.txt` (165 toolbar icon names),
written by `scripts/extract-opus-icons.py`.

`BIN_274/290/293/591` begin with a ZIP central-directory signature but carry no
end-of-central-directory record and no local headers, so they are not readable
archives; they are high-entropy blobs of unknown purpose. They are most likely
encrypted auxiliary data for the built-in language. Nothing in the clone depends
on them.

## The internal command set

The command set *is* in `dopus.exe` after all.

An earlier pass concluded it was not, because a search for command tokens such
as `DRIVEBUTTONS` and `CreateFolder` found nothing. That search was ASCII-only,
and Opus is a Delphi/C++ program whose strings are **UTF-16**: `DRIVEBUTTONS`
appears three times, `OPENINDEST` three times, `NEWTAB` eighteen times. Search
`data.count(token.encode("utf-16-le"))`, not `strings`.

`scripts/extract-opus-commands.py` recovers the whole command language:

| output | contents |
| --- | --- |
| `modules.txt` | the 29 command modules, one per internal command |
| `grammars.tsv` | each command's argument grammar, with offsets |
| `option-tables.txt` | 29 groups mapping an argument value to its bitmask |
| `command-ids.tsv` | 98 records mapping a menu command id to an internal name |

The 29 modules are `cli`, `clipboard`, `close`, `contextmenu`, `copy`,
`createfolder`, `delete`, `favorites`, `filetype`, `find`, `getsizes`, `go`,
`help`, `image`, `join`, `marker`, `play`, `prefs`, `print`, `properties`,
`recent`, `rename`, `select`, `set`, `setattr`, `show`, `split`, `toolbar` and
`undo` — note `split` alongside `join`, which the sample toolbars never showed.

The argument grammars are the most useful part. Opus writes them compactly:

```
PATH,BACK/S,FORWARD/S,UP/S,ROOT/O[<normal>,collapse],NEW/O[<position>,max,min,...]
```

| notation | meaning |
| --- | --- |
| `NAME` | a positional value |
| `NAME/S` | a switch, no value |
| `NAME/K` | a keyword argument taking a value |
| `NAME/O[a,b,c]` | an option list; an entry in `<angle brackets>` is the default |
| `NAME/M` | accepts multiple values |
| `NAME/F`, `/D` | a file list, a directory |
| `NAME=ALIAS` | the argument has a second accepted spelling |
| `/N`, `/R`, `/P`, `/Z` | numeric, raw remainder, accepts a path, zero-able |
| `[!list]` | the values come from a named source, e.g. `[!filetypes]` |

There is no pointer table to the grammars and no table of command names: each
grammar is reached only from code, so the binding of grammar to command has to
be resolved by finding the function that loads it. `scripts/ghidra/OpusCommands.java`
does that, listing the other strings each such function loads — the command name
is among them.

Everything else about the language still holds: command *wording* comes from
`analysis/english/strings.tsv`, and the `.dop` sample toolbars show real usage
(`Go DRIVEBUTTONS=fixed`, `Go /mydocuments`, `Set LABEL`, `@async:... %1`).

### How commands are implemented

Two more artefacts recovered from `dopus.exe` describe the implementation side.

`analysis/rtti-classes.txt` lists **3118 C++ RTTI type descriptors**. The binary
is stripped of symbols, but RTTI survives, so the class map is intact:
`FunctionHandle` (the per-invocation context, which has an `AddLog` method),
`PathString`, `ListerThemeData`, `DOpusConfigPage`, the `Prefs*` control
hierarchy, `ExplorerCommand`, `UserCommandNode` and so on. This is the most
useful single artefact for understanding the architecture.

`analysis/commands/internal-functions.txt` lists the internal command
implementations. Opus names them `if_<Command>`, with sub-functions named
`if_<Command><Part>`:

```
if_Go     if_GoContextDriveButtons   if_GoDragOver   if_GoTooltip
if_Copy   if_Delete   if_DeleteFile   if_Find
if_Rename if_ToolbarSubMenu           if_ImageConvert
```

Only implementations that use C++ lambdas leak their name, because the lambda's
RTTI descriptor carries the enclosing function name. The 18 names are therefore
a sample; `modules.txt` is the complete command list.

### Default toolbars

`dopus.exe` also embeds its default toolbar and menu definitions as UTF-16
strings, around file offset `0x1843000`. They are written in the command
language and are the best evidence for how the commands are actually used:

```
Go DRIVEBUTTONS=lettersbeforelabels HEADING
Go /desktop USEQUALKEYS
Go /quickaccess FOLDERCONTENT=norecurse,nofiles,sortnone HEADING
Favorites SMART SHOWICONS USEQUALKEYS NOOPENINTABS HEADING
Set UTILITY=Undo,Toggle
```

### Path aliases

The aliases are *not* in a table. `/desktop`, `/mydocuments`, `/mycomputer`,
`/network`, `/programfiles` and `/trash` each appear only in the default toolbar
definitions and in one or two isolated places, so Opus resolves them somewhere
else. The mapping the clone uses in `OpusAlias` is therefore a macOS-flavoured
reconstruction from the alias *names* the reference proves exist, not a
transcription of an Opus table. Treat it as a design choice, not a finding.

## What to treat as authoritative

* **UI wording** — `analysis/english/strings.tsv`. Use the exact strings.
* **Keyboard shortcuts** — `analysis/english/accelerators.txt`. Note the tables
  are Windows-oriented; the clone maps `Cmd` where Windows uses `Ctrl`, which is
  what the extraction already assumes when printing modifiers.
* **Icon names** — `analysis/icons-buttons.txt` for toolbar buttons,
  `analysis/icons-default.txt` for the full vocabulary. Using Opus's own names
  keeps `.dop`-style definitions readable.
* **Command set and argument syntax** — `analysis/commands/`. This is the
  authoritative source: it is Opus's own grammar table, not documentation.
* **Command modifiers and Evaluator functions** — the string table.
* **Default toolbars and menus** — the embedded definitions in `dopus.exe`,
  which show the commands in real use.
* **Behaviour** — `dopus.exe` / `dopuslib.dll` under Ghidra when the observable
  behaviour is not documented.

## Reproducing

```sh
# 1. Extract the installer (needs the patched innoextract described above),
#    then copy the tree into reference/.
# 2. Rebuild the derived analysis.
scripts/extract-opus-strings.py reference/dopus-13.25/Language/english.dll analysis/english
scripts/extract-dopus-resources.py reference/dopus-13.25/dopus.exe analysis/dopus-res
scripts/extract-opus-icons.py analysis/dopus-res analysis
scripts/extract-opus-commands.py reference/dopus-13.25/dopus.exe analysis/commands
```

To run `scripts/ghidra/OpusCommands.java`, Ghidra (and REA, if used as the
analysis provider) needs an extracted Ghidra release and JDK 21. With the
Homebrew cask:

```sh
export GHIDRA_INSTALL_DIR="/opt/homebrew/opt/ghidra/libexec"
export JAVA_HOME="$(/usr/libexec/java_home -v 21)"
```
