#!/usr/bin/env python3
"""Turn Directory Opus icon-set XML into flat, greppable name lists.

Two icon sets matter for the clone:

* the *default* icon set (`XML_298`, `XML_523`) maps 612 logical icon names to
  a cell in a sprite sheet, and is what `#name` references in `.dop` toolbars
  resolve against;
* the *button images* set (`XML_300`) lists the 165 names that a toolbar button
  may use for `<icon1>`.

Keeping Opus's own names means a `.dop` definition can be read and reproduced
without a translation table.

Usage:
    scripts/extract-opus-icons.py <dopus-res-directory> <output-directory>
"""

import os
import re
import sys

# `<icon col="3" name="copy" row="1" />` in the default icon sets.
SPRITE_ICON = re.compile(r'<icon col="(\d+)"\s+name="([^"]+)"\s+row="(\d+)"\s*/>')
# `<icon name="browse" row="1" col="1"/>` and friends in the button images set.
NAMED_ICON = re.compile(r'<icon name="([^"]+)"')


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)

    resources, output = sys.argv[1], sys.argv[2]
    os.makedirs(output, exist_ok=True)

    default_xml = os.path.join(resources, "XML_298.xml")
    button_xml = os.path.join(resources, "XML_300.xml")
    for path in (default_xml, button_xml):
        if not os.path.exists(path):
            raise SystemExit("missing %s — run extract-dopus-resources.py first" % path)

    with open(default_xml, encoding="utf-8-sig") as handle:
        icons = SPRITE_ICON.findall(handle.read())
    with open(os.path.join(output, "icons-default.txt"), "w") as handle:
        handle.write("# Directory Opus default icon set (Glass)\n")
        handle.write("# %d icons, name -> row/col in DEFAULT_ICONS_*.PNG\n\n"
                     % len(icons))
        for col, name, row in icons:
            handle.write("%-24s row=%-3s col=%s\n" % (name, row, col))

    with open(button_xml, encoding="utf-8-sig") as handle:
        names = NAMED_ICON.findall(handle.read())
    with open(os.path.join(output, "icons-buttons.txt"), "w") as handle:
        handle.write("# Directory Opus toolbar button images (%d names)\n" % len(names))
        handle.write("# Referenced from .dop buttons as <icon1>#name</icon1>\n\n")
        for name in names:
            handle.write(name + "\n")

    print("default icon set : %d icons" % len(icons))
    print("button images    : %d names" % len(names))
    print("wrote lists to %s" % output)


if __name__ == "__main__":
    main()
