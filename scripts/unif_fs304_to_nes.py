#!/usr/bin/env python3
"""Wrap a UNIF FS304 dump in a NES 2.0 header for Game Bub (mapper 162)."""

import argparse
from pathlib import Path
import re
import struct
import zlib


def convert(data):
    if len(data) < 32 or data[:4] != b"UNIF":
        raise ValueError("not a UNIF file")
    chunks = {}
    offset = 32
    while offset < len(data):
        if len(data) - offset < 8:
            raise ValueError("truncated UNIF chunk header")
        kind, size = struct.unpack_from("<4sI", data, offset)
        offset += 8
        if size > len(data) - offset or kind in chunks:
            raise ValueError(f"truncated or duplicate chunk: {kind!r}")
        chunks[kind] = data[offset:offset + size]
        offset += size

    if chunks.get(b"MAPR", b"").rstrip(b"\0") not in (b"UNL-FS304", b"FS304"):
        raise ValueError("only the FS304 board is supported")
    if any(key.startswith(b"CHR") for key in chunks):
        raise ValueError("expected FS304 with 8 KiB CHR RAM, not CHR ROM")
    mirroring = chunks.get(b"MIRR", b"\x00")
    if mirroring not in (b"\x00", b"\x01"):
        raise ValueError("unsupported nametable mirroring")
    prg_keys = sorted(key for key in chunks if re.fullmatch(rb"PRG[0-9A-F]", key))
    if prg_keys != [f"PRG{n:X}".encode() for n in range(len(prg_keys))]:
        raise ValueError("non-contiguous PRG chunks")
    prg = b"".join(chunks[key] for key in prg_keys)
    if len(prg) not in tuple(0x8000 << n for n in range(7)):
        raise ValueError("expected 32 KiB–2 MiB power-of-two PRG ROM")

    # Mesen's database identifies this FS304 payload by CRC as battery-backed
    # Dendy, even though its UNIF header lacks BATR and TVCI chunks.
    known_dump = zlib.crc32(prg) == 0xF5D34C8E
    timing = chunks.get(b"TVCI", b"\x00")
    if timing not in (b"\x00", b"\x01", b"\x02"):
        raise ValueError("invalid TVCI chunk")
    battery = known_dump or b"BATR" in chunks
    header = bytearray(b"NES\x1a" + bytes(12))
    header[4] = len(prg) // 0x4000
    header[6] = 0x20 | (2 if battery else 0) | mirroring[0]
    header[7] = 0xA8  # NES 2.0, mapper 0x0A2
    header[10] = 0x70 if battery else 0x07
    header[11] = 0x07
    header[12] = 3 if known_dump else timing[0]
    return bytes(header) + prg


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        converted = convert(args.source.read_bytes())
        with args.output.open("xb") as f:
            f.write(converted)
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
