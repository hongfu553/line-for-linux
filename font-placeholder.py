#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
"""產生一個只有空白字元的 TrueType 字型：font-placeholder.py <字型名稱> <輸出檔>

只有點陣圖、沒有輪廓的彩色 emoji 字型（例如 Noto Color Emoji）在 Wine 裡會讓 GetOutlineTextMetrics
回傳 0；LINE 用的 Qt 沒有檢查，會把未初始化的記憶體當成指標讀取而隨機閃退。
Wine 遇到同名字型只保留版本較新的，所以在 prefix 放一個同名、版本號很高的空白字型，就能蓋掉它。
"""
import os
import struct
import sys

REVISION = 0x7FFF0000


def build(family):
    ps_name = "".join(c for c in family if c.isascii() and c.isalnum()) or "Placeholder"
    names = {1: family, 2: "Regular", 3: family + " placeholder", 4: family,
             5: "Version 32767.0", 6: ps_name}
    records, strings = b"", b""
    for name_id, text in names.items():
        raw = text.encode("utf-16-be")
        records += struct.pack(">6H", 3, 1, 0x409, name_id, len(raw), len(strings))
        strings += raw
    # 字符 0：方框；字符 1：空白（對應 U+0020）
    box = struct.pack(">hhhhhHH", 1, 100, 0, 500, 700, 3, 0) + bytes([1] * 4) \
        + struct.pack(">4h", 100, 400, 0, -400) + struct.pack(">4h", 0, 0, 700, 0)
    box += b"\0" * (-len(box) % 4)
    cmap4 = struct.pack(">7H", 4, 32, 0, 4, 4, 1, 0) + struct.pack(">2H", 0x20, 0xFFFF) + b"\0\0" \
        + struct.pack(">2H", 0x20, 0xFFFF) + struct.pack(">2H", (1 - 0x20) & 0xFFFF, 1) + struct.pack(">2H", 0, 0)
    os2 = struct.pack(">HhHHH", 4, 600, 400, 5, 0) + struct.pack(">10h", 650, 600, 0, 75, 650, 600, 0, 350, 50, 250) \
        + struct.pack(">h", 0) + bytes(10) + struct.pack(">4I", 1, 0, 0, 0) + b"NONE" \
        + struct.pack(">3H", 0x40, 0x20, 0x20) + struct.pack(">3h2H", 800, -200, 0, 800, 200) \
        + struct.pack(">2I", 1, 0) + struct.pack(">2h3H", 500, 700, 0, 0x20, 1)
    tables = {
        b"OS/2": os2,
        b"cmap": struct.pack(">4HI", 0, 1, 3, 1, 12) + cmap4,
        b"glyf": box,
        b"head": struct.pack(">4I2H2Q4h2H3h", 0x10000, REVISION, 0, 0x5F0F3CF5, 0, 1000, 0, 0,
                             0, 0, 500, 700, 0, 8, 2, 0, 0),
        b"hhea": struct.pack(">I3hH3h3h5hH", 0x10000, 800, -200, 0, 600, 0, 0, 500, 1, 0, 0, 0, 0, 0, 0, 0, 2),
        b"hmtx": struct.pack(">HhHh", 600, 100, 600, 0),
        b"loca": struct.pack(">3H", 0, len(box) // 2, len(box) // 2),
        b"maxp": struct.pack(">I14H", 0x10000, 2, 4, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0),
        b"name": struct.pack(">3H", 0, len(names), 6 + len(records)) + records + strings,
        b"post": struct.pack(">Ii2h5I", 0x30000, 0, -100, 50, 0, 0, 0, 0, 0),
    }

    def checksum(data):
        data += b"\0" * (-len(data) % 4)
        return sum(struct.unpack(">%dI" % (len(data) // 4), data)) & 0xFFFFFFFF

    offset = 12 + 16 * len(tables)
    directory, body = b"", b""
    for tag, data in tables.items():
        directory += tag + struct.pack(">3I", checksum(data), offset + len(body), len(data))
        body += data + b"\0" * (-len(data) % 4)
    font = struct.pack(">I4H", 0x10000, len(tables), 128, 3, 16 * len(tables) - 128) + directory + body
    adjust = (0xB1B0AFBA - checksum(font)) & 0xFFFFFFFF
    head = offset + body.index(tables[b"head"]) + 8
    return font[:head] + struct.pack(">I", adjust) + font[head + 4:]


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    temporary = sys.argv[2] + ".tmp"
    with open(temporary, "wb") as output:
        output.write(build(sys.argv[1]))
    os.replace(temporary, sys.argv[2])
