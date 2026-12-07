#!/usr/bin/env python3
"""Read-only .nes header audit (mapper dispatch is not a playability test)."""

import argparse
from collections import Counter
from pathlib import Path
import re


def nes2_size(low, high, unit):
    if high == 15:
        return (1 << (low >> 2)) * (2 * (low & 3) + 1)
    return ((high << 8) | low) * unit


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rom_dir", type=Path)
    parser.add_argument("--list", action="store_true", help="list files that need attention")
    args = parser.parse_args()
    if not args.rom_dir.is_dir():
        parser.error(f"not a directory: {args.rom_dir}")

    root = Path(__file__).resolve().parents[1]
    cart = (root / "fpga/verilog/nes/rtl/cart.sv").read_text()
    # Current cart uses explicit me[<mapper>] dispatch; this does not establish
    # support for every submapper or prove the game boots.
    mapper_ids = {int(n) for n in re.findall(r"\bme\[(\d+)\]", cart)}
    problems = Counter()
    missing_mappers = Counter()
    total = 0

    for path in sorted(args.rom_dir.rglob("*")):
        if not path.is_file() or path.suffix.lower() != ".nes":
            continue
        total += 1
        with path.open("rb") as f:
            header = f.read(16)
        if header.startswith(b"UNIF"):
            issue = "UNIF"
        elif len(header) < 16 or header[:4] != b"NES\x1a":
            issue = "Invalid header"
        else:
            trainer = bool(header[6] & 4)
            nes2 = header[7] & 0x0C == 8
            dirty = not nes2 and (header[9] & 0xFE or any(header[10:16]))
            mapper = (header[6] >> 4) | (0 if dirty else header[7] & 0xF0)
            if nes2:
                mapper |= (header[8] & 15) << 8
            prg = nes2_size(header[4], (header[9] & 15) if nes2 else 0, 16384)
            chr_size = nes2_size(header[5], (header[9] >> 4) if nes2 else 0, 8192)
            if not (0 < prg <= 0x200000 and chr_size <= 0x100000 and mapper < 1024):
                issue = "Outside core address limits"
            elif mapper == 176 and nes2 and chr_size and max(header[11] >> 4, header[11] & 15) > 11:
                issue = "Outside core address limits"
            elif path.stat().st_size < 16 + 512 * trainer + prg + chr_size:
                issue = "Truncated payload"
            elif mapper not in mapper_ids:
                issue = "No mapper dispatch"
                missing_mappers[mapper] += 1
            else:
                continue
        problems[issue] += 1
        if args.list:
            detail = f" ({mapper})" if issue == "No mapper dispatch" else ""
            print(f"{issue}{detail}: {path.relative_to(args.rom_dir)}")

    print(f"{total} .nes files; {total - sum(problems.values())} pass this static audit")
    for issue, count in sorted(problems.items()):
        print(f"  {issue}: {count}")
    for mapper, count in sorted(missing_mappers.items()):
        print(f"    mapper {mapper}: {count}")


if __name__ == "__main__":
    main()
