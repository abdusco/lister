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

`dopus.exe` carries its own resources, extracted to `analysis/dopus-res/`:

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
sprite positions) and `analysis/icons-buttons.txt` (165 toolbar icon names).

`BIN_274/290/293/591` begin with a ZIP central-directory signature but carry no
end-of-central-directory record and no local headers, so they are not readable
archives; they are high-entropy blobs of unknown purpose. They are most likely
encrypted auxiliary data for the built-in language. Nothing in the clone depends
on them.

## Where the command reference is *not*

The internal command set (`Go`, `Copy`, `Move`, `Delete`, `Rename`, `Set`,
`Select`, …) is not present as plaintext anywhere in the binaries. A raw search
for command tokens such as `DRIVEBUTTONS`, `ADDTOOLBAR`, `OpenInDest` or
`CreateFolder` finds zero hits in `dopus.exe`, `dopuslib.dll`, `dopushlp.dll`
and `english.dll`. `dopus.exe` has 76,648 extractable strings and none of them
are command names, so the command table is either obfuscated or assembled at
runtime.

Two consequences for the clone:

* Command *names and argument syntax* have to come from the published Opus
  command reference and from the `.dop` sample toolbars, which do spell out
  commands in the real language (`Go DRIVEBUTTONS=fixed`,
  `Go /mydocuments`, `Set LABEL`, `@async:... %1`).
* Command *wording as the user sees it* comes from the string table, which is
  authoritative.

## What to treat as authoritative

* **UI wording** — `analysis/english/strings.tsv`. Use the exact strings.
* **Keyboard shortcuts** — `analysis/english/accelerators.txt`. Note the tables
  are Windows-oriented; the clone maps `Cmd` where Windows uses `Ctrl`, which is
  what the extraction already assumes when printing modifiers.
* **Icon names** — `analysis/icons-buttons.txt` for toolbar buttons,
  `analysis/icons-default.txt` for the full vocabulary. Using Opus's own names
  keeps `.dop`-style definitions readable.
* **Command language** — `.dop` files for syntax, string table for the `@`
  modifier and Evaluator references.
* **Behaviour** — `dopus.exe` / `dopuslib.dll` under Ghidra when the observable
  behaviour is not documented.

## Reproducing

```sh
# 1. Extract the installer (needs the patched innoextract described above),
#    then copy the tree into reference/.
# 2. Rebuild the derived analysis.
scripts/extract-opus-strings.py reference/dopus-13.25/Language/english.dll analysis/english
```
