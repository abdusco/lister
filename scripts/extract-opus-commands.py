#!/usr/bin/env python3
"""Extract Directory Opus's internal command definitions from dopus.exe.

The command set is not in the language pack and not in any pointer table: the
argument grammars sit as UTF-16 strings in `.rdata`, reached only from code. But
`.data` does hold the supporting tables, and together they describe the whole
internal command language:

* a list of command *modules* (`cmd_go`, `cmd_copy`, ...), one per command;
* each command's argument grammar, e.g.
  `PATH,BACK/S,FORWARD/S,...,UP/S,ROOT/O[<normal>,collapse],...` for Go;
* option tables mapping an argument value to its bitmask;
* tables mapping a menu command id to the internal command name.

Grammar notation, as Opus writes it:

    NAME            positional value
    NAME/S          switch, no value
    NAME/K          keyword argument taking a value
    NAME/O[a,b,c]   option list; the first entry is the default when <angle>
    NAME/M          multiple values
    NAME/F          file list
    NAME/D          directory
    /N              numeric value
    /R              raw, unparsed remainder
    /P              accepts a path
    /Z              zero-able
    [!list]         the values come from a named source (e.g. filetypes)
    /&              repeatable

Usage:
    scripts/extract-opus-commands.py <dopus.exe> <output-directory>
"""

import os
import re
import struct
import sys

# File offsets of the tables in dopus.exe 13.25. These are not derivable from
# the PE headers; they were located by finding the pointer table that holds the
# command module names.
MODULE_TABLE = 0x1BFB310
OPTION_TABLE_START = 0x1BFB400
OPTION_TABLE_END = 0x1BFC3C0
COMMAND_ID_START = 0x1BFC3C0
COMMAND_ID_END = 0x1BFDC00

# The argument grammars live in one .rdata block.
GRAMMAR_START = 0x1827F00
GRAMMAR_END = 0x1834000


class Image:
    def __init__(self, data):
        self.data = data
        self.sections = []
        self.image_base = 0x140000000
        self._read_headers()

    def _read_headers(self):
        data = self.data
        pe_offset = struct.unpack_from("<I", data, 0x3C)[0]
        coff = pe_offset + 4
        section_count = struct.unpack_from("<H", data, coff + 2)[0]
        optional_size = struct.unpack_from("<H", data, coff + 16)[0]
        optional = coff + 20
        magic = struct.unpack_from("<H", data, optional)[0]
        self.image_base = struct.unpack_from("<Q", data, optional + 24)[0] \
            if magic == 0x20B else struct.unpack_from("<I", data, optional + 28)[0]
        for index in range(section_count):
            entry = optional + optional_size + index * 40
            name = data[entry:entry + 8].rstrip(b"\0").decode("latin-1")
            virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from(
                "<IIII", data, entry + 8)
            self.sections.append((name, virtual_address, virtual_size,
                                  raw_pointer, raw_size))

    def offset_to_rva(self, offset):
        for _name, virtual_address, virtual_size, raw_pointer, raw_size in self.sections:
            if raw_pointer <= offset < raw_pointer + raw_size:
                return virtual_address + (offset - raw_pointer)
        return None

    def rva_to_offset(self, rva):
        for _name, virtual_address, virtual_size, raw_pointer, raw_size in self.sections:
            if virtual_address <= rva < virtual_address + max(virtual_size, raw_size):
                return raw_pointer + (rva - virtual_address)
        return None

    def section_of(self, offset):
        for name, _va, _vs, raw_pointer, raw_size in self.sections:
            if raw_pointer <= offset < raw_pointer + raw_size:
                return name
        return None

    def utf16_at(self, offset, limit=2048):
        """A NUL-terminated UTF-16LE string, or None if it is not printable."""
        data = self.data
        out = []
        for index in range(limit):
            position = offset + index * 2
            if position + 1 >= len(data):
                return None
            character = data[position] | (data[position + 1] << 8)
            if character == 0:
                break
            if character < 32 or character > 126:
                return None
            out.append(chr(character))
        return "".join(out) if out else None

    def string_at_pointer(self, pointer):
        """Follow an absolute pointer to the string it names."""
        if not (self.image_base <= pointer < self.image_base + 0x4000000):
            return None
        offset = self.rva_to_offset(pointer - self.image_base)
        if offset is None:
            return None
        return self.utf16_at(offset)


def read_u64(image, offset):
    return struct.unpack_from("<Q", image.data, offset)[0]


def extract_modules(image):
    """The command module names, e.g. cmd_go."""
    modules = []
    offset = MODULE_TABLE
    while offset < MODULE_TABLE + 0x400:
        pointer = read_u64(image, offset)
        if pointer == 0:
            break
        name = image.string_at_pointer(pointer)
        if name is None:
            break
        modules.append((offset, name))
        offset += 8
    return modules


def extract_option_tables(image):
    """Groups of (value name, bitmask) pairs.

    Each group is a run of (string pointer, u64 value) pairs ending with a zero
    pointer. Groups are separated by the zero terminator.
    """
    groups = []
    current = []
    offset = OPTION_TABLE_START
    while offset < OPTION_TABLE_END:
        pointer = read_u64(image, offset)
        value = read_u64(image, offset + 8)
        if pointer == 0 and value == 0:
            if current:
                groups.append((current[0][0], current))
                current = []
        else:
            name = image.string_at_pointer(pointer)
            if name is None:
                if current:
                    groups.append((current[0][0], current))
                    current = []
            else:
                current.append((name, value))
        offset += 16
    if current:
        groups.append((current[0][0], current))
    return groups


def extract_command_ids(image):
    """Records mapping a menu command id to an internal command name.

    Record layout, 48 bytes:

        +0x00  u64 flags
        +0x08  u64 packed (low half a second id, high half a count)
        +0x10  pointer to the argument text, e.g. "VIEW=Details"
        +0x18  pointer to the internal command name, e.g. "detailsmode"
        +0x20  u64 command id, e.g. 0x702c
        +0x28  u64 modifier mask
    """
    records = []
    offset = COMMAND_ID_START
    while offset < COMMAND_ID_END - 48:
        flags = read_u64(image, offset)
        packed = read_u64(image, offset + 8)
        argument = image.string_at_pointer(read_u64(image, offset + 0x10))
        internal = image.string_at_pointer(read_u64(image, offset + 0x18))
        command_id = read_u64(image, offset + 0x20)
        mask = read_u64(image, offset + 0x28)
        if internal is not None and command_id != 0 and command_id < 0x100000:
            records.append({
                "offset": offset,
                "command_id": command_id,
                "argument": argument or "",
                "internal": internal,
                "mask": mask,
                "flags": flags,
                "packed": packed,
            })
        offset += 48
    return records


def extract_grammars(image):
    """The argument grammar strings, with their offsets."""
    grammars = []
    offset = GRAMMAR_START
    while offset < GRAMMAR_END - 1:
        text = image.utf16_at(offset)
        if text is not None and len(text) >= 8 and \
                ("/S" in text or "/O[" in text or "/K" in text) and "," in text:
            grammars.append((offset, text))
            offset += (len(text) + 1) * 2
        else:
            offset += 2
    return grammars


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)

    source, output = sys.argv[1], sys.argv[2]
    os.makedirs(output, exist_ok=True)
    with open(source, "rb") as handle:
        image = Image(handle.read())

    modules = extract_modules(image)
    with open(os.path.join(output, "modules.txt"), "w") as handle:
        handle.write("# Directory Opus command modules, one per internal command.\n")
        handle.write("# %d modules, in table order.\n\n" % len(modules))
        for offset, name in modules:
            handle.write("%s\n" % name)

    grammars = extract_grammars(image)
    with open(os.path.join(output, "grammars.tsv"), "w") as handle:
        handle.write("# offset\trva\tgrammar\n")
        for offset, text in grammars:
            handle.write("%#x\t%#x\t%s\n" % (offset, image.offset_to_rva(offset), text))

    groups = extract_option_tables(image)
    with open(os.path.join(output, "option-tables.txt"), "w") as handle:
        handle.write("# Argument option tables: value name -> bitmask.\n")
        handle.write("# %d groups.\n\n" % len(groups))
        for _first, entries in groups:
            for name, value in entries:
                handle.write("%-28s %#x\n" % (name, value))
            handle.write("\n")

    records = extract_command_ids(image)
    with open(os.path.join(output, "command-ids.tsv"), "w") as handle:
        handle.write("# command_id\targument\tinternal\tmask\tflags\n")
        for record in records:
            handle.write("%#x\t%s\t%s\t%#x\t%#x\n" % (
                record["command_id"], record["argument"], record["internal"],
                record["mask"], record["flags"]))

    print("command modules : %d" % len(modules))
    print("grammars        : %d" % len(grammars))
    print("option groups   : %d" % len(groups))
    print("command ids     : %d" % len(records))
    print("wrote to %s" % output)


if __name__ == "__main__":
    main()
