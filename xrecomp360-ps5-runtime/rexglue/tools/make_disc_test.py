# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes a small made-up Xbox 360 game on two discs for testing: no game data, all code written here.

It reads the same file name before and after it asks for the other disc, there and back, and once for a third disc that is missing.
The program prints "discs: ..." lines, which ../tests/run-discs.sh compares.

usage: make_disc_test.py <folder>, which gets the folders game and disc2
"""
import pathlib
import struct
import sys

from make_dll_test import BASE, DATA, ENTER, LEAVE, VARIABLES, bl, build, d, la, li, lwz, mr

KERNEL = {"DbgPrint": 0x3, "HalReturnToFirmware": 0x28, "KeInitializeEvent": 0x70, "KeWaitForSingleObject": 0xB0,
          "NtClose": 0xCF, "NtOpenFile": 0xDF, "NtReadFile": 0xF0}
XAM = {"XamSwapDisc": 0xA28, "XamSwapCancel": 0xA2A}

strings, place = {}, BASE + DATA


def data(key, value):
    global place
    strings[key] = (place, value)
    place += len(value) + 16 & ~15


def at(key, r=3): return la(r, strings[key][0])


for key, value in {"read": b"discs: %s, open %08x\n", "swap": b"discs: asked for %d, got %08x, wait %08x\n", "cancel": b"discs: cancelled %d, wait %08x\n",
                   "end": b"discs: end\n", "path": b"game:\\which.txt"}.items():
    data(key, value)
data("name", struct.pack(">HHI", 15, 16, strings["path"][0]))
data("object", struct.pack(">III", 0, strings["name"][0], 0x40))
data("message", bytes(16))
data("no time", bytes(8))
HANDLE, STATUS, EVENT = BASE + VARIABLES, BASE + VARIABLES + 0x10, BASE + VARIABLES + 0x20
TEXT = BASE + VARIABLES + 0x40


def load(r, address): return la(r, address) + lwz(r, 0, r)


READ = (la(3, HANDLE) + la(4, 0x80100000) + at("object", 5) + la(6, STATUS) + li(7, 1) + li(8, 0x20) + bl("NtOpenFile") + mr(30, 3)
        + load(3, HANDLE) + li(4, 0) + li(5, 0) + li(6, 0) + la(7, STATUS) + la(8, TEXT) + li(9, 5) + li(10, 0) + bl("NtReadFile")
        + load(3, HANDLE) + bl("NtClose") + at("read") + la(4, TEXT) + mr(5, 30) + bl("DbgPrint"))
# XamSwapDisc takes the event itself and not a handle.
WAIT = la(3, EVENT) + li(4, 3) + li(5, 1) + li(6, 0) + at("no time", 7) + bl("KeWaitForSingleObject")


def ask(disc):
    return (li(3, disc) + la(4, EVENT) + at("message", 5) + bl("XamSwapDisc") + mr(30, 3) + WAIT
            + mr(6, 3) + mr(5, 30) + li(4, disc) + at("swap") + bl("DbgPrint"))


main = (ENTER + la(3, EVENT) + li(4, 1) + li(5, 0) + bl("KeInitializeEvent")
        + READ + ask(2) + READ + ask(1) + READ + ask(3) + READ
        + bl("XamSwapCancel") + mr(30, 3) + WAIT + mr(5, 3) + mr(4, 30) + at("cancel") + bl("DbgPrint")
        + at("end") + bl("DbgPrint") + li(3, 1) + bl("HalReturnToFirmware") + LEAVE)
folder = pathlib.Path(sys.argv[1])
for disc, name in ((1, "game"), (2, "disc2")):
    (folder / name).mkdir(parents=True, exist_ok=True)
    build(folder / name / "default.xex", BASE, {"main": main}, {"xboxkrnl.exe": KERNEL, "xam.xex": XAM}, strings=strings.values(), disc=(disc, 3))
    (folder / name / "which.txt").write_text(f"disc{disc}")
