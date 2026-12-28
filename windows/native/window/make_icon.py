# SPDX-License-Identifier: GPL-3.0-or-later
"""Puts the Mac app's icon into one .ico file, with sips of macOS. usage: make_icon.py <AppIcon.appiconset> <icon.ico> [<picture.png>]
The Mac's icon has an empty edge that other icons on Windows do not have, so it is cut off. The third file is the picture for the page, 64 by 64."""
import os, struct, subprocess, sys, tempfile
source, target = sys.argv[1:3]
SIZES = (16, 20, 24, 32, 40, 48, 64, 128, 256)
pictures = []


def plain(data):
    """The PNG without its texts and dates."""
    result, place = data[:8], 8
    while place < len(data):
        size = 12 + struct.unpack(">I", data[place:place + 4])[0]
        if data[place + 4:place + 8] in (b"IHDR", b"sRGB", b"IDAT", b"IEND"):
            result += data[place:place + size]
        place += size
    return result


with tempfile.TemporaryDirectory() as work:
    def sips(*words):
        subprocess.run(["sips", *map(str, words)], check=True, stdout=subprocess.DEVNULL)
    sips("-c", 832, 832, os.path.join(source, "icon_512@2x.png"), "--out", f"{work}/whole.png")
    for size in SIZES:
        sips("-z", size, size, f"{work}/whole.png", "--out", f"{work}/{size}.png")
        with open(f"{work}/{size}.png", "rb") as f:
            data = plain(f.read())
        assert data[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", data[16:24]) == (size, size), size
        pictures.append((size, data))
place, head, body = 6 + 16 * len(pictures), struct.pack("<HHH", 0, 1, len(pictures)), b""
for size, data in pictures:
    head += struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(data), place + len(body))
    body += data
with open(target, "wb") as f:
    f.write(head + body)
if len(sys.argv) > 3:
    with open(sys.argv[3], "wb") as f:
        f.write(dict(pictures)[64])
