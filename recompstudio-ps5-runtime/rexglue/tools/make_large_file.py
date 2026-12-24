# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes a 300 MB file for the test: each megabyte starts with its own place in the file, and the rest is zeros.

usage: make_large_file.py <out>
"""
import struct
import sys

MEGABYTES = 300
with open(sys.argv[1], "wb") as out:
    for i in range(MEGABYTES):
        out.seek(i << 20)
        out.write(struct.pack(">I", i << 20))
    out.truncate(MEGABYTES << 20)
