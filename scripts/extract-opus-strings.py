#!/usr/bin/env python3
"""Extract the UI string inventory from a Directory Opus language pack.

Directory Opus ships its user interface text as a Windows resource-only DLL
(`Language/english.dll`) for English and as ZipCrypto-encrypted ZIP archives
(`Language/<locale>.opusml`) for everything else. The DLL is the useful one:
it needs no cracking and it holds the complete English surface of the program.

Resource layout of english.dll:

    .rdata   the DLL entry stub and exports
    .rsrc    1.1 MB of resources, all type 6 (RT_STRING) apart from a handful
             of menus, accelerators, the version block and the manifest

Each RT_STRING block holds up to 16 length-prefixed UTF-16 strings, so the
string ID of the first entry is `block_id * 16`. Recovering the full table
gives us the exact wording Opus uses for every menu item, dialog, status
message and command, which is what the macOS clone has to match.

Usage:
    scripts/extract-opus-strings.py <language.dll> <output-directory>
"""

import json
import os
import struct
import sys

# Resource types we understand. The numbers are the standard RT_* ids.
RT_CURSOR = 1
RT_BITMAP = 2
RT_ICON = 3
RT_MENU = 4
RT_DIALOG = 5
RT_STRING = 6
RT_FONTDIR = 7
RT_FONT = 8
RT_ACCELERATOR = 9
RT_RCDATA = 10
RT_GROUP_CURSOR = 12
RT_GROUP_ICON = 14
RT_VERSION = 16
RT_MANIFEST = 24

RT_NAMES = {
    RT_CURSOR: "cursor", RT_BITMAP: "bitmap", RT_ICON: "icon",
    RT_MENU: "menu", RT_DIALOG: "dialog", RT_STRING: "string",
    RT_FONTDIR: "fontdir", RT_FONT: "font", RT_ACCELERATOR: "accelerator",
    RT_RCDATA: "rcdata", RT_GROUP_CURSOR: "group_cursor",
    RT_GROUP_ICON: "group_icon", RT_VERSION: "version", RT_MANIFEST: "manifest",
}


class Image:
    """A parsed PE image with resource-directory walking."""

    def __init__(self, data):
        self.data = data
        self.sections = []
        self.resource_rva = 0
        self._read_headers()

    def _read_headers(self):
        data = self.data
        pe_offset = struct.unpack_from("<I", data, 0x3C)[0]
        if data[pe_offset:pe_offset + 4] != b"PE\x00\x00":
            raise SystemExit("not a PE image")

        coff = pe_offset + 4
        section_count = struct.unpack_from("<H", data, coff + 2)[0]
        optional_size = struct.unpack_from("<H", data, coff + 16)[0]
        optional = coff + 20

        magic = struct.unpack_from("<H", data, optional)[0]
        if magic == 0x10B:
            data_directories = optional + 96
        elif magic == 0x20B:
            data_directories = optional + 112
        else:
            raise SystemExit("unknown optional header magic %#x" % magic)

        # Data directory index 2 is the resource table.
        self.resource_rva = struct.unpack_from("<I", data, data_directories + 2 * 8)[0]

        for index in range(section_count):
            entry = optional + optional_size + index * 40
            name = data[entry:entry + 8].rstrip(b"\0").decode("latin-1")
            virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from(
                "<IIII", data, entry + 8)
            self.sections.append((name, virtual_address, virtual_size,
                                  raw_pointer, raw_size))

    def rva_to_offset(self, rva):
        for _name, virtual_address, virtual_size, raw_pointer, raw_size in self.sections:
            if virtual_address <= rva < virtual_address + max(virtual_size, raw_size):
                return raw_pointer + (rva - virtual_address)
        return None

    def _unicode_name(self, relative):
        offset = self.rva_to_offset(self.resource_rva + relative)
        length = struct.unpack_from("<H", self.data, offset)[0]
        return self.data[offset + 2:offset + 2 + length * 2].decode("utf-16-le")

    def resources(self):
        """Yield (type_id, name_id, file_offset, size) for every resource."""
        found = []

        def walk(relative, path):
            base = self.rva_to_offset(self.resource_rva + relative)
            if base is None:
                return
            named, by_id = struct.unpack_from("<HH", self.data, base + 12)
            for index in range(named + by_id):
                entry = base + 16 + index * 8
                identifier, offset = struct.unpack_from("<II", self.data, entry)
                if identifier & 0x80000000:
                    identifier = self._unicode_name(identifier & 0x7FFFFFFF)
                if offset & 0x80000000:
                    walk(offset & 0x7FFFFFFF, path + [identifier])
                else:
                    data_entry = self.rva_to_offset(self.resource_rva + offset)
                    rva, size, _codepage, _reserved = struct.unpack_from(
                        "<IIII", self.data, data_entry)
                    file_offset = self.rva_to_offset(rva)
                    found.append((path, identifier, file_offset, size))

        walk(0, [])
        for path, identifier, file_offset, size in found:
            # path is [type, name] or [type, name, language]
            resource_type = path[0] if path else None
            name = path[1] if len(path) > 1 else identifier
            language = path[2] if len(path) > 2 else None
            yield resource_type, name, language, file_offset, size


def parse_string_table(blob):
    """Return {string_id: text} for one RT_STRING block.

    The block id is the *ordinal* of the block, not a byte offset: block `b`
    holds ids `b*16` through `b*16+15`.
    """
    strings = []
    position = 0
    while position + 2 <= len(blob):
        length = struct.unpack_from("<H", blob, position)[0]
        position += 2
        if length == 0:
            strings.append("")
            continue
        text = blob[position:position + length * 2].decode("utf-16-le", "replace")
        position += length * 2
        strings.append(text)
    return strings


def parse_menu(blob):
    """Return a nested list describing an RT_MENU template.

    Layout: a 4-byte header, then MENUITEMTEMPLATE records of
    (WORD option, WORD id, UTF-16Z text). MF_POPUP marks a submenu and MF_END
    closes the current level.
    """
    MF_POPUP = 0x0010
    MF_END = 0x0080

    position = 4  # version + header size

    def read_items():
        items = []
        nonlocal position
        while position < len(blob):
            if position + 4 > len(blob):
                break
            option, item_id = struct.unpack_from("<HH", blob, position)
            position += 4

            end = position
            while end + 2 <= len(blob) and blob[end:end + 2] != b"\x00\x00":
                end += 2
            text = blob[position:end].decode("utf-16-le", "replace")
            position = end + 2

            entry = {"id": item_id, "text": text, "flags": option}
            if option & MF_POPUP:
                entry["items"] = read_items()
            if text == "":
                entry["separator"] = True
            items.append(entry)
            if option & MF_END:
                break
        return items

    return read_items()


def render_menu(items, depth=0):
    lines = []
    for item in items:
        if item.get("separator"):
            lines.append("%s---" % ("  " * depth))
            continue
        label = item["text"].replace("&", "")
        suffix = "" if item.get("items") else "   [id %d]" % item["id"]
        lines.append("%s%s%s" % ("  " * depth, label, suffix))
        if item.get("items"):
            lines.extend(render_menu(item["items"], depth + 1))
    return lines


def parse_accelerator(blob):
    """Return [(modifiers, key, command_id)] for an RT_ACCELERATOR table."""
    FVIRTKEY = 0x01
    FNOINVERT = 0x02
    FSHIFT = 0x04
    FCONTROL = 0x08
    FALT = 0x10
    LAST = 0x80

    entries = []
    for position in range(0, len(blob) - 7, 8):
        flags, key, command_id, _padding = struct.unpack_from("<HHHH", blob, position)
        modifiers = []
        if flags & FCONTROL:
            modifiers.append("Cmd")
        if flags & FSHIFT:
            modifiers.append("Shift")
        if flags & FALT:
            modifiers.append("Opt")
        # Accelerator keys are virtual key codes: 0x41..0x5A are A..Z, and
        # 0x30..0x39 are the digit row. Named keys come from the VK_ table.
        if 0x41 <= key <= 0x5A or 0x30 <= key <= 0x39:
            key_name = chr(key)
        else:
            key_name = {0x08: "Backspace", 0x09: "Tab", 0x0D: "Return",
                        0x1B: "Escape", 0x20: "Space", 0x21: "PageUp",
                        0x22: "PageDown", 0x23: "End", 0x24: "Home",
                        0x25: "Left", 0x26: "Up", 0x27: "Right",
                        0x28: "Down", 0x2D: "Insert", 0x2E: "Delete",
                        0x70: "F1", 0x71: "F2", 0x72: "F3", 0x73: "F4",
                        0x74: "F5", 0x75: "F6", 0x76: "F7", 0x77: "F8",
                        0x78: "F9", 0x79: "F10", 0x7A: "F11", 0x7B: "F12"}.get(
                            key, "0x%02X" % key)
        entries.append((modifiers, key_name, command_id))
        if flags & LAST:
            break
    return entries


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)

    source_path, output_directory = sys.argv[1], sys.argv[2]
    with open(source_path, "rb") as handle:
        image = Image(handle.read())

    os.makedirs(output_directory, exist_ok=True)

    strings = {}
    menus = {}
    accelerators = {}
    inventory = []

    for resource_type, name, language, offset, size in image.resources():
        inventory.append({
            "type": RT_NAMES.get(resource_type, str(resource_type)),
            "type_id": resource_type if isinstance(resource_type, int) else None,
            "name": name,
            "language": language,
            "offset": offset,
            "size": size,
        })
        if offset is None:
            continue
        blob = image.data[offset:offset + size]

        if resource_type == RT_STRING and isinstance(name, int):
            for index, text in enumerate(parse_string_table(blob)):
                if text:
                    strings[name * 16 + index] = text
        elif resource_type == RT_MENU and isinstance(name, int):
            try:
                menus[name] = parse_menu(blob)
            except Exception as error:              # noqa: BLE001 - report and continue
                menus[name] = [{"error": str(error)}]
        elif resource_type == RT_ACCELERATOR and isinstance(name, int):
            try:
                accelerators[name] = parse_accelerator(blob)
            except Exception as error:              # noqa: BLE001
                accelerators[name] = [{"error": str(error)}]

    with open(os.path.join(output_directory, "strings.json"), "w") as handle:
        json.dump({str(k): v for k, v in sorted(strings.items())},
                  handle, indent=1, ensure_ascii=False, sort_keys=False)

    with open(os.path.join(output_directory, "menus.json"), "w") as handle:
        json.dump({str(k): v for k, v in sorted(menus.items())},
                  handle, indent=1, ensure_ascii=False)

    with open(os.path.join(output_directory, "accelerators.json"), "w") as handle:
        json.dump({str(k): v for k, v in sorted(accelerators.items())},
                  handle, indent=1, ensure_ascii=False)

    with open(os.path.join(output_directory, "inventory.json"), "w") as handle:
        json.dump(inventory, handle, indent=1)

    # A flat, greppable form of the string table: id, tab, text.
    with open(os.path.join(output_directory, "strings.tsv"), "w") as handle:
        for string_id in sorted(strings):
            text = strings[string_id].replace("\t", " ").replace("\n", "\\n")
            handle.write("%d\t%s\n" % (string_id, text))

    with open(os.path.join(output_directory, "menus.txt"), "w") as handle:
        for menu_id in sorted(menus):
            handle.write("=== menu resource %d ===\n" % menu_id)
            handle.write("\n".join(render_menu(menus[menu_id])))
            handle.write("\n\n")

    with open(os.path.join(output_directory, "accelerators.txt"), "w") as handle:
        for table_id in sorted(accelerators):
            handle.write("=== accelerator table %d ===\n" % table_id)
            for modifiers, key, command_id in accelerators[table_id]:
                combo = "+".join(modifiers + [key]) if modifiers else key
                handle.write("  %-24s -> %d\n" % (combo, command_id))
            handle.write("\n")

    print("string table entries : %d" % len(strings))
    print("menu resources       : %d" % len(menus))
    print("accelerator tables   : %d" % len(accelerators))
    print("total resources      : %d" % len(inventory))

    counts = {}
    for entry in inventory:
        counts[entry["type"]] = counts.get(entry["type"], 0) + 1
    print("by type              : %s"
          % ", ".join("%s=%d" % item for item in sorted(counts.items())))
    print("wrote outputs to %s" % output_directory)


if __name__ == "__main__":
    main()
