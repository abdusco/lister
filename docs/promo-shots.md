# Promo screenshots

`scripts/promo-shots.sh` renders the pictures used for the website and the App
Store. Each picture is a real Lister window: it goes on screen, becomes the
active window, and is then read back from the window server, so the toolbar's
glass background, the rounded corners and the coloured traffic lights are the
ones people see.

```sh
./scripts/promo-shots.sh                  # every scene, light and dark
./scripts/promo-shots.sh dual-pane        # one scene
./scripts/promo-shots.sh --only dark      # one appearance
./scripts/promo-shots.sh --shadow         # keep the window's drop shadow
./scripts/promo-shots.sh --size 1440x900  # content size in points
```

Pictures land in `artwork/promo/<scene>-<light|dark>.png` (gitignored). At the
default 1440x900 on a Retina display each one is 2880x1800, the size the Mac App
Store asks for. `--shadow` adds the window's drop shadow on a transparent
border, which is the version to drop onto a web page.

Two things to know:

- The window takes the focus for a second or two per picture. Leave the keyboard
  alone while the script runs.
- It needs Screen Recording permission for `build/Lister.app`; macOS asks the
  first time a picture is taken.

## Scenes

A scene is a JavaScript file in `scripts/promo/scenes/`. It runs with `root` set
to the demo folder described below:

```js
// scripts/promo/scenes/icons.js
const pane = lister.activePane;
lister.isDual = false;
await pane.go(root + "/Projects");
pane.view = "icons";
pane.sort = "name";
```

The driver passes each scene to a fresh window through `--js`, then captures it,
so a scene only has to leave the window looking the way it should be
photographed. Anything the scene needs from the window rather than from the app's
own commands — the thumbnail size, for example — goes in the `case "$scene"`
block of `scripts/promo-shots.sh`.

## The demo folder

`scripts/promo/fixture.sh` builds the folder tree the pictures show: a small
design studio's projects, downloads and archive. Sizes and dates are fixed, so a
picture only changes when the app does.

- It is built in `/Users/Shared/Studio`, so the path bar reads
  `/Users/Shared/Studio/Projects` rather than a temporary folder nobody would
  recognise. The script refuses to run if that folder already exists, and deletes
  it afterwards.
- The pictures in the folders are drawn by `scripts/promo/images.swift` rather
  than committed, so the repository stays text and there are real thumbnails to
  show.
- The labels are Finder tags written by the app itself (`scripts/promo/tags.js`
  calls `lister.fs.tag`), so the shots show the same tags Lister sets.

## The flags behind it

`Sources/Lister/SelfTest.swift` grew a handful of options for this. They work
alongside the existing `--js`, `--settle` and `--capture`, and leave the UI
checks' behaviour alone:

| Flag | What it does |
| --- | --- |
| `--screen-capture` | Reads the window back from the window server with `screencapture -l` instead of drawing its views. The window goes on screen and becomes the key window. |
| `--no-shadow` | Leaves the shadow out, so the picture is exactly the window: 1440x900 points is 2880x1800 pixels. |
| `--appearance light\|dark` | Forces the look instead of following the system. |
| `--window-size WxH` | Content size in points. |
| `--sidebar-width N` | Sidebar width. It starts at 120 points, which truncates every name. |
| `--thumbnail-size N` | Thumbnail size in points, one of 64, 96, 128, 160, 192, 256. |

## Why the window has to be on screen

`cacheDisplay` draws the view hierarchy itself and leaves out everything the
window server composites. On macOS 26 that is visible: the toolbar's controls
come out as blank white pills, and the window has no rounded corners or shadow.
The UI checks keep using `cacheDisplay` — they must run without touching the
screen — while the promo shots ask `/usr/sbin/screencapture` for the window.

The other half is activation. Since macOS 14 an app launched from a shell cannot
make itself frontmost, and a window that is not the key window draws in its
inactive look: grey traffic lights, a dimmed title. Launching through `open -n`
counts as a user launch and gets the active look, so the driver does that and
watches the output for the `capture` line rather than waiting on `open -W`, which
would also wait for a Lister the person already has open.
