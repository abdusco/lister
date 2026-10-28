#!/bin/bash
#
# Builds the folder tree the promo shots show.
#
#   scripts/promo/fixture.sh /Users/Shared/Studio
#
# Sizes and dates are fixed, so a picture only changes when the app does rather
# than when the person running it happens to have saved a file. The content is a
# small design studio: folders to move between, an exported mockup, documents and
# a couple of downloads.
set -euo pipefail

target="${1:?usage: fixture.sh DIR}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

projects="$target/Projects"
mkdir -p "$projects/Website Redesign" "$projects/App Icons" "$projects/Photography" \
         "$target/Downloads" "$target/Archive"

# Pictures are drawn rather than committed, so there are real thumbnails to show.
pictures="$target/.pictures"
swift "$here/images.swift" "$pictures" >/dev/null
mv "$pictures/Homepage mockup.png" "$projects/Homepage mockup.png"
mv "$pictures/Team offsite.jpg" "$projects/Team offsite.jpg"
mv "$pictures/Hero image.jpg" "$projects/Website Redesign/Hero image.jpg"
mv "$pictures/App Icon.png" "$projects/App Icons/App Icon.png"
mv "$pictures/Icon grid.png" "$projects/App Icons/Icon grid.png"
mv "$pictures"/Offsite\ *.jpg "$projects/Photography/"
mv "$pictures/Moodboard.jpg" "$projects/Photography/Moodboard.jpg"
rm -rf "$pictures"

# A file of a given size, so the Size column says the same thing every run.
file() {
    local path="$1" kilobytes="$2" when="$3"
    dd if=/dev/zero of="$path" bs=1024 count="$kilobytes" 2>/dev/null
    touch -t "$when" "$path"
}

# A text file with real words in it: a preview of an empty one is a blank page,
# which looks like a broken thumbnail rather than a note.
text() {
    local path="$1" when="$2"
    shift 2
    printf '%s\n' "$@" > "$path"
    touch -t "$when" "$path"
}

text "$projects/Website Redesign/Style notes.md" 202609211015 \
    "# Style notes" "" \
    "- Headings are 32px, body 16px, both in the system font" \
    "- The accent colour is #3D6BFF on light, #6C8CFF on dark" \
    "- Space between sections is always a multiple of eight"

text "$projects/Website Redesign/Homepage copy.txt" 202609211017 \
    "A file manager that thinks in two panes." \
    "Source on the left, destination on the right, one keystroke between them."

text "$projects/Website Redesign/Shot list.md" 202610021415 \
    "# Offsite shot list" "" \
    "1. Arrivals, wide" \
    "2. Workshop, close" \
    "3. Dinner, table" \
    "4. Group photo before the light goes"

text "$projects/App Icons/Icon sizes.txt" 202609240910 \
    "16  32  64  128  256  512  1024" \
    "Export one of each, named icon_<size>.png."

file "$projects/Brand guidelines.pdf" 2480 202609180930
file "$projects/Client brief.pdf" 860 202609151010

text "$projects/Launch checklist.md" 202610201130 \
    "# Launch checklist" "" \
    "- [x] Homepage copy" \
    "- [x] Icon set" \
    "- [ ] Screenshots for the store" \
    "- [ ] Press mail"

text "$projects/Licences.txt" 202608051220 \
    "Typeface: Söhne, licensed for web and print." \
    "Photography: shot in house, model releases on file."

text "$projects/README.md" 202610241050 \
    "# Projects" "" \
    "Everything for the new site, the icon set and the offsite pictures." \
    "The exports in each folder are the ones to use."

file "$target/Downloads/Invoice 2026-03.pdf" 96 202610270905
file "$target/Downloads/Lister 1.4.dmg" 14800 202610261540
file "$target/Downloads/Screenshot 2026-10-26.png" 1840 202610261545

text "$target/Archive/Notes.txt" 202604011010 \
    "Older exports live here. Nothing to do unless someone asks for them."

file "$target/Archive/Logo old.svg" 38 202603281700

# Pictures are drawn fresh every run, so they get their date back; otherwise the
# Date Modified column would read "just now".
touch -t 202610241050 "$projects/Homepage mockup.png" "$projects/Team offsite.jpg" \
      "$projects/App Icons/App Icon.png" "$projects/App Icons/Icon grid.png"
touch -t 202610021415 "$projects/Website Redesign/Hero image.jpg" "$projects/Photography/Moodboard.jpg"
touch -t 202610031130 "$projects"/Photography/Offsite\ *.jpg
touch -t 202610201130 "$projects" "$projects/Website Redesign" "$projects/App Icons" \
      "$projects/Photography" "$target/Downloads" "$target/Archive"

echo "fixture	$target"
