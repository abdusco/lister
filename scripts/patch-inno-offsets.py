#!/usr/bin/env python3
"""Rewrite the Inno Setup loader offset table into the layout innoextract expects.

Why this is needed
------------------
Directory Opus 13.25 is packaged with Inno Setup 6.7.0. innoextract 1.10-dev
supports installers up to 6.3.3 and fails with:

    Warning: Unexpected setup loader revision: 2
    Warning: Setup loader checksum mismatch!
    Could not determine setup data version!

The loader's offset table lives in PE resource RCDATA/11111. Inno Setup 6.7
declares it as (Projects/Src/Shared.Struct.pas, TSetupLdrOffsetTable):

    ID: array[1..12] of AnsiChar;   // 12 bytes
    Version: UInt32;                // record version, 2 in this installer
    TotalSize: Int64;               // minimum expected setup.exe size
    OffsetEXE: Int64;               // offset of compressed setup.e32/64
    UncompressedSizeEXE: UInt32;
    CRCEXE: Int32;
    Offset0: Int64;                 // offset of embedded setup-0.bin (the header)
    Offset1: Int64;                 // offset of embedded setup-1.bin (the data)
    ReservedPadding: UInt32;
    TableCRC: Int32;                // CRC32 of all prior fields
                                    // => 64 bytes total, with 8-byte alignment

innoextract reads the pre-6.4 form, which used 32-bit offsets and had no
TotalSize field:

    magic[12] | revision u32 | unused u32 | exe_offset u32
    exe_uncompressed_size u32 | exe_crc u32 | header_offset u32
    data_offset u32 | crc32 u32

Both record versions agree on the two fields that actually matter, so rather
than patching and rebuilding innoextract we rewrite just this 64-byte resource
into the older layout in a scratch copy of the installer. The original file is
never modified, and Authenticode validity is irrelevant for offline extraction.

Usage:
    scripts/patch-inno-offsets.py <installer.exe> <output.exe>
"""

import struct
import sys
import zlib

RESOURCE_ID = 11111
RT_RCDATA = 10


def read_pe(data):
    """Return (sections, resource_rva)."""
    pe_offset = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe_offset:pe_offset + 4] != b"PE\x00\x00":
        raise SystemExit("not a PE file")

    coff = pe_offset + 4
    section_count = struct.unpack_from("<H", data, coff + 2)[0]
    optional_size = struct.unpack_from("<H", data, coff + 16)[0]
    optional = coff + 20

    magic = struct.unpack_from("<H", data, optional)[0]
    if magic == 0x10B:      # PE32
        data_directories = optional + 96
    elif magic == 0x20B:    # PE32+
        data_directories = optional + 112
    else:
        raise SystemExit("unknown optional header magic %#x" % magic)

    resource_rva = struct.unpack_from("<I", data, data_directories + 2 * 8)[0]

    sections = []
    for index in range(section_count):
        entry = optional + optional_size + index * 40
        virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from(
            "<IIII", data, entry + 8)
        sections.append((virtual_address, virtual_size, raw_pointer, raw_size))
    return sections, resource_rva


def rva_to_offset(sections, rva):
    for virtual_address, virtual_size, raw_pointer, raw_size in sections:
        if virtual_address <= rva < virtual_address + max(virtual_size, raw_size):
            return raw_pointer + (rva - virtual_address)
    return None


def find_resource(data, sections, resource_rva, wanted_type, wanted_id):
    """Return (file_offset, size, path) of a resource's data."""
    results = []

    def walk(relative, path):
        base = rva_to_offset(sections, resource_rva + relative)
        if base is None:
            return
        named, by_id = struct.unpack_from("<HH", data, base + 12)
        for index in range(named + by_id):
            entry = base + 16 + index * 8
            identifier, offset = struct.unpack_from("<II", data, entry)
            if offset & 0x80000000:
                walk(offset & 0x7FFFFFFF, path + [identifier])
            else:
                data_entry = rva_to_offset(sections, resource_rva + offset)
                if data_entry is None:
                    continue
                rva, size, _codepage, _reserved = struct.unpack_from(
                    "<IIII", data, data_entry)
                results.append((path + [identifier], rva, size))

    walk(0, [])

    for path, rva, size in results:
        if len(path) >= 2 and path[0] == wanted_type and path[1] == wanted_id:
            return rva_to_offset(sections, rva), size, path
    return None, None, None


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)

    source_path, output_path = sys.argv[1], sys.argv[2]
    with open(source_path, "rb") as handle:
        data = bytearray(handle.read())

    sections, resource_rva = read_pe(data)
    offset, size, path = find_resource(data, sections, resource_rva, RT_RCDATA, RESOURCE_ID)
    if offset is None:
        raise SystemExit("resource RCDATA/%d not found" % RESOURCE_ID)
    if size != 64:
        raise SystemExit("unexpected offset table size %d" % size)

    table = bytes(data[offset:offset + size])
    print("resource %s at file offset %#x, %d bytes" % (path, offset, size))

    magic = table[0:12]
    version = struct.unpack_from("<I", table, 12)[0]
    total_size = struct.unpack_from("<q", table, 16)[0]
    offset_exe = struct.unpack_from("<q", table, 24)[0]
    uncompressed_exe = struct.unpack_from("<I", table, 32)[0]
    crc_exe = struct.unpack_from("<i", table, 36)[0]
    offset0 = struct.unpack_from("<q", table, 40)[0]     # setup-0.bin = header
    offset1 = struct.unpack_from("<q", table, 48)[0]     # setup-1.bin = data
    padding = struct.unpack_from("<I", table, 56)[0]
    table_crc = struct.unpack_from("<i", table, 60)[0]

    computed = zlib.crc32(table[0:60]) & 0xFFFFFFFF
    if computed != (table_crc & 0xFFFFFFFF):
        raise SystemExit("TableCRC mismatch: %#x != %#x"
                         % (computed, table_crc & 0xFFFFFFFF))

    print("  Version             = %d" % version)
    print("  TotalSize           = %d" % total_size)
    print("  OffsetEXE           = %d" % offset_exe)
    print("  UncompressedSizeEXE = %d" % uncompressed_exe)
    print("  CRCEXE              = %#x" % (crc_exe & 0xFFFFFFFF))
    print("  Offset0 (header)    = %d" % offset0)
    print("  Offset1 (data)      = %d" % offset1)
    print("  ReservedPadding     = %d" % padding)
    print("  TableCRC            = OK")

    legacy = bytearray(64)
    legacy[0:12] = magic
    struct.pack_into("<I", legacy, 12, 1)                  # revision must be 1
    struct.pack_into("<I", legacy, 16, 0)                  # unused
    struct.pack_into("<I", legacy, 20, offset_exe)         # exe_offset
    struct.pack_into("<I", legacy, 24, uncompressed_exe)   # exe_uncompressed_size
    struct.pack_into("<I", legacy, 28, crc_exe & 0xFFFFFFFF)
    struct.pack_into("<I", legacy, 32, offset0)            # header_offset
    struct.pack_into("<I", legacy, 36, offset1)            # data_offset
    struct.pack_into("<I", legacy, 40, zlib.crc32(bytes(legacy[0:40])) & 0xFFFFFFFF)

    data[offset:offset + 64] = legacy

    with open(output_path, "wb") as handle:
        handle.write(data)

    print("wrote %s with a pre-6.4 offset table" % output_path)
    print("  header_offset = %d, data_offset = %d" % (offset0, offset1))


if __name__ == "__main__":
    main()
