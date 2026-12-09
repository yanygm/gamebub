#!/usr/bin/env python3
"""把真 SMD (Super Magic Drive 交错格式) 转换为线性 BIN。

绕过固件转换：转换后的 .bin 可被任何版本的固件直接加载。

用法:
    python scripts/smd2bin.py <文件或目录> [-o 输出目录] [--inplace-name]

默认输出到 <输入目录>/converted/, 保留原文件不改动。
只有检测到 SMD magic (offset 8 = AA BB) 且大小符合 512+16KiB×N 才会转换；
线性 ROM / 假 SMD 会被跳过并提示，避免误改。
"""

import argparse
import os
import struct
import sys

SMD_HEADER = 512
SMD_BLOCK = 16 * 1024


def deinterleave_block(block: bytes) -> bytes:
    """块前半→输出偶字节, 块后半→输出奇字节 (与 Genesis Plus GX 一致)。"""
    half = SMD_BLOCK // 2
    out = bytearray(SMD_BLOCK)
    for i in range(half):
        out[i * 2] = block[half + i]
        out[i * 2 + 1] = block[i]
    return bytes(out)


def probe(path: str) -> dict:
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        head = f.read(0x110)
    magic = struct.unpack_from("<H", head, 8)[0]
    return {
        "size": size,
        "magic": magic,
        "is_smd": magic == 0xBBAA,
        "size_ok": size > SMD_HEADER and (size - SMD_HEADER) % SMD_BLOCK == 0,
        "sega": head[0x100:0x104] == b"SEGA",
    }


def convert(src: str, dst: str) -> bool:
    info = probe(src)
    name = os.path.basename(src)
    if not info["is_smd"]:
        print(f"[跳过] {name}: 不是真 SMD (magic=0x{info['magic']:04X})")
        return False
    if not info["size_ok"]:
        print(f"[跳过] {name}: SMD magic 正确但大小 {info['size']} 不符合 512+16KiB×N")
        return False

    blocks = (info["size"] - SMD_HEADER) // SMD_BLOCK
    os.makedirs(os.path.dirname(dst) or ".", exist_ok=True)
    with open(src, "rb") as fin, open(dst, "wb") as fout:
        fin.seek(SMD_HEADER)
        for n in range(blocks):
            block = fin.read(SMD_BLOCK)
            if len(block) != SMD_BLOCK:
                print(f"[失败] {name}: 第 {n} 块读取不完整")
                return False
            fout.write(deinterleave_block(block))

    with open(dst, "rb") as f:
        head = f.read(0x110)
    sp, pc = struct.unpack_from(">II", head, 0)
    ok = head[0x100:0x104] == b"SEGA" and 0 <= pc <= 0x01FFFFFF
    tag = "OK" if ok else "注意: 向量可疑"
    print(f"[转换] {name} -> {os.path.basename(dst)}  ({blocks} 块, {info['size']-SMD_HEADER} 字节) "
          f"SP=0x{sp:08X} PC=0x{pc:08X} {tag}")
    return True


def main() -> None:
    ap = argparse.ArgumentParser(description="SMD (交错) → BIN (线性) 转换器")
    ap.add_argument("paths", nargs="+", help="SMD 文件或目录")
    ap.add_argument("-o", "--output-dir", default=None, help="输出目录，默认 <输入目录>/converted")
    ap.add_argument("--suffix", default=".bin", help="输出扩展名，默认 .bin")
    args = ap.parse_args()

    files = []
    for p in args.paths:
        if os.path.isdir(p):
            for root, _, names in os.walk(p):
                for n in names:
                    if n.lower().endswith(".smd"):
                        files.append(os.path.join(root, n))
        elif os.path.isfile(p):
            files.append(p)
        else:
            print(f"[警告] 路径不存在: {p}")

    if not files:
        print("没有找到 .smd 文件")
        return

    default_out = os.path.join(os.path.dirname(files[0]), "converted")
    out_dir = args.output_dir or default_out
    print(f"输出目录: {out_dir}\n")

    converted = 0
    for f in files:
        base = os.path.splitext(os.path.basename(f))[0]
        dst = os.path.join(out_dir, base + args.suffix)
        if convert(f, dst):
            converted += 1

    print(f"\n完成: {converted}/{len(files)} 个文件转换。原文件未改动。")


if __name__ == "__main__":
    main()
