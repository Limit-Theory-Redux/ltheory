#!/usr/bin/env python3
"""Prints what a Limit Theory Redux save holds: its header, its info block and its section table,
and with --section ID one section's data as JSON. Checks every checksum on the way.

    python3 tools/savegame/savedump.py <file.ltrsave>
    python3 tools/savegame/savedump.py <file.ltrsave> --section ecs.entities

The format is specified in doc/script/savegame.md; this reader follows it independently of the
engine's (engine/lib/phx/src/system/save/), so it also checks the specification.
"""

import argparse
import json
import struct
import sys
import zlib

MAGIC = b"LTRSAVE\x1a"
HEADER_SIZE = 64


class Reader:
    """The value codec: tagged values, varints, numbered strings."""

    def __init__(self, data):
        self.data, self.pos, self.strings = data, 0, []

    def byte(self):
        b = self.data[self.pos]
        self.pos += 1
        return b

    def varint(self):
        v, shift = 0, 0
        while True:
            b = self.byte()
            v |= (b & 0x7F) << shift
            if not b & 0x80:
                return v
            shift += 7

    def value(self):
        tag = self.byte()
        if tag == 0x00:
            return None
        if tag in (0x01, 0x02):
            return tag == 0x02
        if tag == 0x03:
            z = self.varint()
            return (z >> 1) ^ -(z & 1)
        if tag == 0x04:
            v = struct.unpack_from("<d", self.data, self.pos)[0]
            self.pos += 8
            return v
        if tag == 0x05:
            n = self.varint()
            s = self.data[self.pos:self.pos + n].decode("utf-8", "replace")
            self.pos += n
            if n <= 128:
                self.strings.append(s)
            return s
        if tag == 0x06:
            return self.strings[self.varint()]
        if tag == 0x07:
            return [self.value() for _ in range(self.varint())]
        if tag == 0x08:
            out = {}
            for _ in range(self.varint()):
                k = self.value()
                out[str(k)] = self.value()
            return out
        raise ValueError(f"unknown tag 0x{tag:02x} at byte {self.pos - 1}")


def decode(data):
    r = Reader(data)
    v = r.value()
    if r.pos != len(data):
        raise ValueError(f"{len(data) - r.pos} trailing bytes")
    return v


def crc(b):
    return zlib.crc32(b) & 0xFFFFFFFF


def read(path):
    data = open(path, "rb").read()
    if data[:8] != MAGIC:
        sys.exit("not a save file")
    (fmt, hsize, flags, seed, created, info_size, info_crc, count, table_size, table_crc) = struct.unpack_from(
        "<HHIQqIIIII", data, 8)
    header_crc = struct.unpack_from("<I", data, 60)[0]
    problems = []
    if crc(data[:60]) != header_crc:
        problems.append("header checksum")
    info = data[HEADER_SIZE:HEADER_SIZE + info_size]
    if crc(info) != info_crc:
        problems.append("info checksum")
    table = data[HEADER_SIZE + info_size:HEADER_SIZE + info_size + table_size]
    if crc(table) != table_crc:
        problems.append("table checksum")
    sections, p = [], 0
    for _ in range(count):
        (n,) = struct.unpack_from("<H", table, p)
        p += 2
        sid = table[p:p + n].decode()
        p += n
        version, sflags, offset, stored, raw, stored_crc, raw_crc = struct.unpack_from("<IIQQQII", table, p)
        p += 40
        sections.append(dict(id=sid, version=version, flags=sflags, offset=offset, stored=stored, raw=raw,
                             stored_crc=stored_crc, raw_crc=raw_crc))
    return data, dict(format=fmt, seed=seed, created=created, info=decode(info), problems=problems), sections


def section_data(data, s):
    stored = data[s["offset"]:s["offset"] + s["stored"]]
    if crc(stored) != s["stored_crc"]:
        raise ValueError("stored checksum")
    raw = zlib.decompress(stored, -15) if s["flags"] & 1 else stored
    if len(raw) != s["raw"] or crc(raw) != s["raw_crc"]:
        raise ValueError("raw size or checksum")
    return decode(raw)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("file")
    ap.add_argument("--section", help="print this section's data as JSON")
    args = ap.parse_args()
    data, head, sections = read(args.file)
    if args.section:
        for s in sections:
            if s["id"] == args.section:
                json.dump(section_data(data, s), sys.stdout, indent=1, sort_keys=True)
                print()
                return
        sys.exit(f"no section {args.section}")
    print(f"format {head['format']}, seed {head['seed']}, created {head['created']} ms"
          + (f", BROKEN: {', '.join(head['problems'])}" if head["problems"] else ""))
    print("info: " + json.dumps(head["info"], sort_keys=True))
    print(f"{'section':40} {'ver':>4} {'stored':>10} {'raw':>10}  check")
    for s in sections:
        try:
            section_data(data, s)
            check = "ok"
        except (ValueError, zlib.error, IndexError) as e:
            check = f"BROKEN ({e})"
        print(f"{s['id']:40} {s['version']:>4} {s['stored']:>10} {s['raw']:>10}  {check}")


if __name__ == "__main__":
    main()
