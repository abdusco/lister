#!/usr/bin/env python3
"""Dump the embedded resources of a Directory Opus binary.

`dopus.exe` keeps its own artwork and data in the PE resource section rather
than on disk: the default icon sets, the toolbar button sprites, the Unicode
time-zone table and a small help archive. None of that is reachable through
`strings`, so this walks the resource directory and writes each entry out.

Resource types are written as `<type>_<name>.<ext>`; types that have no obvious
extension keep `.bin`. Anything larger than `--max-size` is skipped so that the
multi-hundred-kilobyte icon sheets do not have to be written every time.

Usage:
    scripts/extract-dopus-resources.py <binary> <output-directory> [--max-size N]
"""

import argparse
import os
import struct
import sys

# Resource type ids that have a natural file extension.
EXTENSIONS = {
    1: "cur", 2: "bmp", 3: "ico", 4: "rcmenu", 5: "dlg", 6: "str",
    7: "fntdir", 8: "fnt", 9: "accel", 10: "rcdata", 12: "grpcur",
    14: "grpico", 16: "ver", 24: "manifest",
}

# Standard RT_* names, used for the filename so that output is greppable.
NAMES = {
    1: "cursor", 2: "bitmap", 3: "icon", 4: "menu", 5: "dialog",
    6: "string", 7: "fontdir", 8: "font", 9: "accelerator", 10: "rcdata",
    11: "msgtable", 12: "groupcursor", 14: "groupicon", 16: "version",
    17: "dlginclude", 19: "plugplay", 20: "vxd", 21: "anicursor",
    22: "aniicon", 23: "html", 24: "manifest",
}


class Image:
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

        self.resource_rva = struct.unpack_from("<I", data, data_directories + 2 * 8)[0]

        for index in range(section_count):
            entry = optional + optional_size + index * 40
            virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from(
                "<IIII", data, entry + 8)
            self.sections.append((virtual_address, virtual_size, raw_pointer, raw_size))

    def rva_to_offset(self, rva):
        for virtual_address, virtual_size, raw_pointer, raw_size in self.sections:
            if virtual_address <= rva < virtual_address + max(virtual_size, raw_size):
                return raw_pointer + (rva - virtual_address)
        return None

    def resources(self):
        """Yield (type, name, file_offset, size)."""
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
                    found.append((path + [identifier],
                                  self.rva_to_offset(rva), size))

        walk(0, [])
        for path, file_offset, size in found:
            resource_type = path[0] if path else None
            name = path[1] if len(path) > 1 else resource_type
            yield resource_type, name, file_offset, size


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("binary")
    parser.add_argument("output_directory")
    parser.add_argument("--max-size", type=int, default=None,
                        help="skip resources larger than this many bytes")
    arguments = parser.parse_args()

    with open(arguments.binary, "rb") as handle:
        image = Image(handle.read())

    os.makedirs(arguments.output_directory, exist_ok=True)

    written = skipped = 0
    for resource_type, name, file_offset, size in image.resources():
        if file_offset is None or size == 0:
            continue
        if arguments.max_size is not None and size > arguments.max_size:
            skipped += 1
            continue

        if isinstance(resource_type, str):
            label = resource_type
            extension = "xml" if resource_type == "XML" else "bin"
        else:
            label = NAMES.get(resource_type, str(resource_type))
            extension = EXTENSIONS.get(resource_type, "bin")

        filename = "%s_%s.%s" % (label, name, extension)
        with open(os.path.join(arguments.output_directory, filename), "wb") as handle:
            handle.write(image.data[file_offset:file_offset + size])
        written += 1

    print("wrote %d resources to %s" % (written, arguments.output_directory))
    if skipped:
        print("skipped %d resources above --max-size" % skipped)


if __name__ == "__main__":
    main()
