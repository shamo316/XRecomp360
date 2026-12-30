#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes info.bin for a small update: app/update.h describes it. Write it last, because without it the console sees no update.
The update's files update.prx, settings.txt and names.bin must be in the folder update-<build> of the given folder, and info.bin goes next to that.
usage: make_update_info.py <folder> <app id> <title id, hex> <check of the game, hex> <maker, hex> <oldest base build> <build>"""
import hashlib
import os
import struct
import sys

FILES = ("update.prx", "settings.txt", "names.bin")


def info(folder, app, title, game, maker, base, build):
    """184 bytes. title, game and maker are numbers here."""
    if not app.isascii() or not 0 < len(app) < 16:
        raise ValueError("The app id must have 1 to 15 letters")
    if not build > base > 0:
        raise ValueError("The update's number must be higher than the installed program's")
    data = struct.pack("<8sII16sQIIII", b"XRUPDATE", 3, title, app.encode(), game, maker, base, build, 0)
    for name in FILES:
        checksum, size = hashlib.sha256(), 0
        with open(os.path.join(folder, f"update-{build}", name), "rb") as file:
            while block := file.read(1 << 20):
                checksum.update(block)
                size += len(block)
        if not size:
            raise ValueError(f"{name} is empty")
        data += struct.pack("<Q32s", size, checksum.digest())
    data += bytes(4)
    check = 2166136261
    for byte in data:
        check = (check ^ byte) * 16777619 & 0xFFFFFFFF
    return data + struct.pack("<I", check)


if __name__ == "__main__":
    if len(sys.argv) != 8:
        sys.exit(__doc__)
    place, app_id, title_id, game_check, maker_id, base_build, own_build = sys.argv[1:]
    try:
        made = info(place, app_id, int(title_id, 16), int(game_check, 16), int(maker_id, 16), int(base_build), int(own_build))
    except (OSError, ValueError) as error:
        sys.exit(str(error))
    with open(os.path.join(place, "info.bin"), "wb") as out:
        out.write(made)
