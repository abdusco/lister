#!/usr/bin/env python3
"""Extract the dialog templates from a Directory Opus language pack.

`english.dll` holds 364 RT_DIALOG resources plus 211 AFX_DIALOG_LAYOUT blobs.
Between them they describe what Opus's dialogs actually contain: their titles,
every control's class, id, text, and position in dialog units. That is the
evidence for rebuilding the interface, which is why this is worth parsing rather
than guessing at layouts.

Both are Microsoft formats:

* a dialog template is `DLGTEMPLATEEX` followed by `DLGITEMTEMPLATEEX` records,
  with items DWORD-aligned and strings either null-terminated UTF-16 or a
  0xFFFF prefix introducing an ordinal;
* an `AFX_DIALOG_LAYOUT` is MFC's per-control record of how each control is
  allowed to grow when the dialog is resized.

Usage:
    scripts/extract-opus-dialogs.py <language.dll> <output-directory>
"""

import json
import os
import struct
import sys

RT_DIALOG = 5
AFX_DIALOG_LAYOUT = 241


class Image:
    def __init__(self, data):
        self.data = data
        self.sections = []
        self.resource_rva = 0
        self._read_headers()

    def _read_headers(self):
        data = self.data
        pe_offset = struct.unpack_from("<I", data, 0x3C)[0]
        coff = pe_offset + 4
        section_count = struct.unpack_from("<H", data, coff + 2)[0]
        optional_size = struct.unpack_from("<H", data, coff + 16)[0]
        optional = coff + 20
        magic = struct.unpack_from("<H", data, optional)[0]
        data_directories = optional + (96 if magic == 0x10B else 112)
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

    def resources(self):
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
                    name_offset = self.rva_to_offset(
                        self.resource_rva + (identifier & 0x7FFFFFFF))
                    length = struct.unpack_from("<H", self.data, name_offset)[0]
                    identifier = self.data[
                        name_offset + 2:name_offset + 2 + length * 2].decode("utf-16-le")
                if offset & 0x80000000:
                    walk(offset & 0x7FFFFFFF, path + [identifier])
                else:
                    data_entry = self.rva_to_offset(self.resource_rva + offset)
                    rva, size, _codepage, _reserved = struct.unpack_from(
                        "<IIII", self.data, data_entry)
                    found.append((path, identifier,
                                  self.rva_to_offset(rva), size))

        walk(0, [])
        for path, identifier, file_offset, size in found:
            resource_type = path[0] if path else None
            name = path[1] if len(path) > 1 else identifier
            yield resource_type, name, file_offset, size


class Cursor:
    """A byte cursor with the alignment and string rules the format needs."""

    def __init__(self, blob):
        self.blob = blob
        self.position = 0

    def u16(self):
        value = struct.unpack_from("<H", self.blob, self.position)[0]
        self.position += 2
        return value

    def i16(self):
        value = struct.unpack_from("<h", self.blob, self.position)[0]
        self.position += 2
        return value

    def u32(self):
        value = struct.unpack_from("<I", self.blob, self.position)[0]
        self.position += 4
        return value

    def skip(self, count):
        self.position += count

    def align(self, boundary=4):
        self.position = (self.position + boundary - 1) // boundary * boundary

    def string(self):
        """A null-terminated UTF-16 string, or `#<ordinal>` for an ordinal."""
        if self.position + 1 < len(self.blob):
            if struct.unpack_from("<H", self.blob, self.position)[0] == 0xFFFF:
                self.position += 2
                return "#%d" % self.u16()
        out = []
        while self.position + 1 < len(self.blob):
            character = struct.unpack_from("<H", self.blob, self.position)[0]
            self.position += 2
            if character == 0:
                break
            out.append(chr(character))
        return "".join(out)


def parse_dialog(blob):
    """Parse a DIALOGEX template into a dict."""
    cursor = Cursor(blob)
    version = cursor.u16()
    signature = cursor.u16()
    if signature != 0xFFFF:
        # A DIALOG (not DIALOGEX) template: rewind and read the old header.
        cursor = Cursor(blob)
        cursor.skip(8)
        dialog = {"format": "dialog"}
        cursor.u32()   # style
        cursor.u32()   # exstyle
        cursor.u16()   # item count
        dialog["x"], dialog["y"] = cursor.i16(), cursor.i16()
        dialog["cx"], dialog["cy"] = cursor.i16(), cursor.i16()
        dialog["menu"] = cursor.string()
        dialog["class"] = cursor.string()
        dialog["title"] = cursor.string()
        count = None
    else:
        dialog = {"format": "dialogex"}
        cursor.u32()   # help id
        cursor.u32()   # exstyle
        dialog["style"] = cursor.u32()
        count = cursor.u16()
        dialog["x"], dialog["y"] = cursor.i16(), cursor.i16()
        dialog["cx"], dialog["cy"] = cursor.i16(), cursor.i16()
        dialog["menu"] = cursor.string()
        dialog["class"] = cursor.string()
        dialog["title"] = cursor.string()

    if dialog.get("style", 0) & 0x40:      # DS_SETFONT
        dialog["pointsize"] = cursor.u16()
        dialog["typeface"] = cursor.string()

    dialog["items"] = []
    cursor.align()
    while cursor.position + 4 < len(blob):
        item = {}
        if version and signature == 0xFFFF:
            cursor.u32()      # help id
            cursor.u32()      # exstyle
            item["style"] = cursor.u32()
        else:
            item["style"] = cursor.u32()
            cursor.u32()      # exstyle
        item["x"], item["y"] = cursor.i16(), cursor.i16()
        item["cx"], item["cy"] = cursor.i16(), cursor.i16()
        if version and signature == 0xFFFF:
            item["id"] = cursor.u32()
        else:
            item["id"] = cursor.u16()
        item["class"] = cursor.string()
        item["text"] = cursor.string()
        extra = cursor.u16()
        cursor.skip(extra)
        cursor.align()
        dialog["items"].append(item)
        if count is not None and len(dialog["items"]) >= count:
            break
    return dialog


def parse_afx_layout(blob):
    """MFC's AFX_DIALOG_LAYOUT: how each control moves when the dialog grows.

    Layout: WORD version, WORD count, then per control a WORD id followed by
    two bytes -- size flags and move flags.
    """
    if len(blob) < 4:
        return None
    version, count = struct.unpack_from("<HH", blob, 0)
    controls = []
    position = 4
    for _ in range(count):
        if position + 4 > len(blob):
            break
        control_id, size_flags, move_flags, _pad = struct.unpack_from("<HBBH", blob, position)
        controls.append({"id": control_id, "size": size_flags, "move": move_flags})
        position += 4
    return {"version": version, "controls": controls}


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)

    source, output = sys.argv[1], sys.argv[2]
    os.makedirs(output, exist_ok=True)
    with open(source, "rb") as handle:
        image = Image(handle.read())

    dialogs = {}
    layouts = {}
    for resource_type, name, offset, size in image.resources():
        if offset is None:
            continue
        blob = image.data[offset:offset + size]
        if resource_type == RT_DIALOG:
            try:
                dialogs[str(name)] = parse_dialog(blob)
            except Exception as error:                       # noqa: BLE001
                dialogs[str(name)] = {"error": str(error)}
        elif resource_type in (AFX_DIALOG_LAYOUT, "AFX_DIALOG_LAYOUT"):
            try:
                parsed = parse_afx_layout(blob)
                if parsed:
                    layouts[str(name)] = parsed
            except Exception:                                # noqa: BLE001
                pass

    with open(os.path.join(output, "dialogs.json"), "w") as handle:
        json.dump(dialogs, handle, indent=1, ensure_ascii=False)

    with open(os.path.join(output, "dialog-layouts.json"), "w") as handle:
        json.dump(layouts, handle, indent=1, ensure_ascii=False)

    # A readable form: title, geometry and every control.
    with open(os.path.join(output, "dialogs.txt"), "w") as handle:
        for identifier in sorted(dialogs, key=lambda k: int(k) if k.isdigit() else 0):
            dialog = dialogs[identifier]
            handle.write("=== dialog %s: %s  [%dx%d at %d,%d]%s\n" % (
                identifier, dialog.get("title", ""), dialog.get("cx", 0),
                dialog.get("cy", 0), dialog.get("x", 0), dialog.get("y", 0),
                "  ERROR: " + dialog["error"] if "error" in dialog else ""))
            if "typeface" in dialog:
                handle.write("    font: %s %dpt\n" % (dialog["typeface"], dialog["pointsize"]))
            for item in dialog.get("items", []):
                text = item.get("text", "")
                if text:
                    handle.write("    %-14s id=%-6s [%3d,%3d %3dx%d]  %s\n" % (
                        item.get("class", ""), item.get("id", ""), item["x"], item["y"],
                        item["cx"], item["cy"], text))
            handle.write("\n")

    titles = sorted({d.get("title", "") for d in dialogs.values() if d.get("title")})
    print("dialogs        : %d" % len(dialogs))
    print("dialog layouts : %d" % len(layouts))
    print("distinct titles: %d" % len(titles))
    print("wrote to %s" % output)


if __name__ == "__main__":
    main()
