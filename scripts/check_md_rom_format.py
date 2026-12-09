#!/usr/bin/env python3
"""检查 Mega Drive ROM 文件的真实格式，判断固件 SMD 转换是否会触发。

用法:
    python scripts/check_md_rom_format.py <文件或目录> [更多路径...]

判定规则与 firmware/handheld/src/bitstream/megadrive/mod.rs 完全一致:
  - 真 SMD: offset 8..9 = AA BB (LE u16 = 0xBBAA), 且 (size - 512) % 16384 == 0
  - 线性 ROM: 0x100 处有 "SEGA", 原样加载
  - 假 SMD: 扩展名 .smd 但内容是线性 ROM (无需转换, 本来就能玩)
  - 可疑 SMD: 有 SMD magic 但大小不符合整块, 当前固件会跳过转换 -> 加载失败
"""

import os
import struct
import sys

SMD_HEADER = 512
SMD_BLOCK = 16 * 1024


def deinterleave_block(block: bytes) -> bytes:
    half = SMD_BLOCK // 2
    out = bytearray(SMD_BLOCK)
    for i in range(half):
        out[i * 2] = block[half + i]
        out[i * 2 + 1] = block[i]
    return bytes(out)


def check(path: str) -> dict:
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        head = f.read(0x110)

    sega_at_100 = head[0x100:0x104] == b"SEGA"
    magic = struct.unpack_from("<H", head, 8)[0]
    has_smd_magic = magic == 0xBBAA
    size_ok = size > SMD_HEADER and (size - SMD_HEADER) % SMD_BLOCK == 0
    ext = os.path.splitext(path)[1].lower().lstrip(".")

    sp, pc = struct.unpack_from(">II", head, 0) if len(head) >= 8 else (0, 0)

    result = {
        "path": path,
        "size": size,
        "ext": ext,
        "sega": sega_at_100,
        "magic": magic,
        "smd_magic": has_smd_magic,
        "size_ok": size_ok,
        "sp": sp,
        "pc": pc,
    }

    if has_smd_magic and size_ok:
        # 真 SMD: 模拟固件转换, 看结果是否是合法线性 ROM
        with open(path, "rb") as f:
            f.seek(SMD_HEADER)
            first_block = f.read(SMD_BLOCK)
        converted = deinterleave_block(first_block)
        result["converted_sega"] = converted[0x100:0x104] == b"SEGA"
        result["converted_sp_pc"] = struct.unpack_from(">II", converted, 0)
        result["kind"] = "真 SMD -> 会被转换"
    elif has_smd_magic and not size_ok:
        result["kind"] = "可疑 SMD -> 固件跳过转换, 会黑屏!"
    elif sega_at_100:
        result["kind"] = ("假 SMD (线性ROM改扩展名) -> 原样加载" if ext == "smd"
                          else "线性 ROM -> 原样加载")
    else:
        result["kind"] = "未知格式 -> 无法判定"

    return result


def main() -> None:
    paths = sys.argv[1:]
    if not paths:
        print(__doc__)
        return

    files = []
    for p in paths:
        if os.path.isdir(p):
            for root, _, names in os.walk(p):
                for n in names:
                    files.append(os.path.join(root, n))
        elif os.path.isfile(p):
            files.append(p)

    print(f"{'格式判定':<42} {'magic@8':>9} {'SEGA':>5} {'大小合理':>8} {'SP':>10} {'PC':>10}  文件")
    print("-" * 130)
    for path in sorted(files):
        try:
            r = check(path)
        except Exception as e:
            print(f"{'读取失败: ' + str(e):<42}  {path}")
            continue
        print(f"{r['kind']:<42} 0x{r['magic']:04X}    {str(r['sega']):>5} "
              f"{str(r['size_ok']):>8} 0x{r['sp']:08X} 0x{r['pc']:08X}  {path}")
        if r.get("kind", "").startswith("真 SMD"):
            print(f"{'  转换后 0x100 是否 SEGA:':<42} {r['converted_sega']}, "
                  f"SP=0x{r['converted_sp_pc'][0]:08X} PC=0x{r['converted_sp_pc'][1]:08X}")


if __name__ == "__main__":
    main()
