# SPDX-License-Identifier: GPL-3.0-or-later
"""Puts the Mac app's icon pictures into one .ico file. usage: make_icon.py <AppIcon.appiconset> <icon.ico>"""
import struct, sys
source, target = sys.argv[1:]
pictures = []
for size, name in ((16, "16@1x"), (32, "32@1x"), (64, "32@2x"), (128, "128@1x"), (256, "256@1x")):
    with open(f"{source}/icon_{name}.png", "rb") as f:
        data = f.read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", data[16:24]) == (size, size), name
    pictures.append((size, data))
place, head, body = 6 + 16 * len(pictures), struct.pack("<HHH", 0, 1, len(pictures)), b""
for size, data in pictures:
    head += struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(data), place + len(body))
    body += data
with open(target, "wb") as f:
    f.write(head + body)
