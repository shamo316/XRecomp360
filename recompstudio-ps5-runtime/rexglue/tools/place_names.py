#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes the names of a program's functions into a file next to it, so that game.log can name the places of a crash (app/place_names.h).
usage: llvm-nm -n -C --defined-only <program> | place_names.py <output>"""
import struct
import sys


def short(name):
    """The name without its parameters, which are long and say little."""
    end = name.rfind(")")
    if end > 0:
        depth = 0
        for i in range(end, -1, -1):
            depth += (name[i] == ")") - (name[i] == "(")
            if depth == 0:
                if i and not name.startswith("(anonymous namespace)", i) and not name[:i].endswith("operator"):
                    name = name[:i]
                break
    return name[:150]


start, places = 0, {}
for line in sys.stdin:
    parts = line.rstrip("\n").split(" ", 2)
    if len(parts) < 3 or not parts[0]:
        continue
    if parts[2] == "__image_start":
        start = int(parts[0], 16)
    elif parts[1] in "tTwW":
        places.setdefault(int(parts[0], 16), short(parts[2]))
places = sorted((place - start, name) for place, name in places.items() if 0 <= place - start < 1 << 32)
table, names, known = bytearray(), bytearray(), {}
for place, name in places:
    if name not in known:
        known[name] = len(names)
        names += name.encode("utf-8", "replace") + b"\0"
    table += struct.pack("<II", place, known[name])
if not places:
    sys.exit("The program has no names")
with open(sys.argv[1], "wb") as file:
    file.write(struct.pack("<4sI", b"XRN1", len(places)) + table + names)
print(f"{len(places)} names of functions")
