# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes a small made-up Xbox 360 game with add-ons for testing: no game data, all code written here.

The game lists its add-ons as games do, opens each under the name it got, prints its licence and the first letters of a file in it, and
closes it. The folder addons holds one good add-on, one that is cut off, and a hidden file. With "less" the good one is another add-on, as
when a game is packed again without one that it had. The program prints "addons: ..." lines, which ../tests/run-addons.sh compares.

usage: make_addon_test.py <folder> [less], which gets the folders game and addons
"""
import hashlib
import pathlib
import struct
import sys

from make_dll_test import BASE, DATA, ENTER, LEAVE, VARIABLES, bl, build, if_zero, la, li, lwz, mr, stw

TITLE = 0x4D5307E8  # as in make_dll_test.py
KERNEL = {"DbgPrint": 0x3, "HalReturnToFirmware": 0x28, "NtClose": 0xCF, "NtOpenFile": 0xDF, "NtReadFile": 0xF0}
XAM = {"XamEnumerate": 0x250, "XamContentCreateEx": 0x259, "XamContentClose": 0x25A, "XamContentCreateEnumerator": 0x25C}
BLOCK = 0x1000


def package(name, text):
    """A package with one file, in the form that can only be read. ReXGlue follows the list of blocks and checks no signature."""
    head = bytearray(0xB000)
    head[0:4] = b"LIVE"
    struct.pack_into(">QII", head, 0x22C, 0xFFFFFFFFFFFFFFFF, 5, 1)
    struct.pack_into(">QII", head, 0x23C, 0xFFFFFFFFFFFFFFFF, 0x80, 0)  # without its flag this one does not count
    head[0x32C:0x340] = hashlib.sha1(name.encode()).digest()
    struct.pack_into(">III", head, 0x340, 0xAD0E, 2, 2)
    struct.pack_into(">I", head, 0x360, TITLE)
    head[0x379:0x381] = bytes([0x24, 0, 1, 1, 0, 0, 0, 0])
    struct.pack_into(">II", head, 0x395, 2, 0)
    title = name.encode("utf-16-be")
    head[0x411:0x411 + len(title)] = title
    table = bytearray(BLOCK)
    for block in range(2):
        table[24 * block + 20:24 * block + 24] = b"\x80\xff\xff\xff"
    entry = bytearray(BLOCK)
    entry[0:9] = b"which.txt"
    entry[0x28] = 9 | 0x40
    entry[0x29:0x32] = bytes([1, 0, 0, 1, 0, 0, 1, 0, 0])
    struct.pack_into(">hI", entry, 0x32, -1, len(text))
    return bytes(head + table + entry) + text.ljust(BLOCK, b"\0")


strings, place = {}, BASE + DATA


def data(key, value):
    global place
    strings[key] = (place, value)
    place += len(value) + 16 & ~15


def at(key, r=3): return la(r, strings[key][0])


for key, value in {"one": b"addons: %s, open %08x, licence %08x, %s\n", "end": b"addons: end\n", "root": b"extra", "path": b"extra:\\which.txt"}.items():
    data(key, value)
data("name", struct.pack(">HHI", 15 + 1, 17, strings["path"][0]))
data("object", struct.pack(">III", 0, strings["name"][0], 0x40))
data("no time", bytes(8))
HANDLE, STATUS, LIST, LICENCE, COUNT, SIZE = (BASE + VARIABLES + i for i in (0, 0x10, 0x20, 0x24, 0x28, 0x2C))
TEXT, FOUND = BASE + VARIABLES + 0x40, BASE + VARIABLES + 0x100


def load(r, address): return la(r, address) + lwz(r, 0, r)


SHOW = (at("root", 4) + li(3, 0) + la(5, FOUND) + li(6, 3) + li(7, 0) + la(8, LICENCE) + li(9, 0) + li(10, 0)
        + li(11, 0) + stw(11, 0x54, 1) + stw(11, 0x5C, 1) + bl("XamContentCreateEx") + mr(30, 3)
        + la(3, HANDLE) + la(4, 0x80100000) + at("object", 5) + la(6, STATUS) + li(7, 1) + li(8, 0x20) + bl("NtOpenFile")
        + load(3, HANDLE) + li(4, 0) + li(5, 0) + li(6, 0) + la(7, STATUS) + la(8, TEXT) + li(9, 5) + li(10, 0) + bl("NtReadFile")
        + load(3, HANDLE) + bl("NtClose") + at("root") + li(4, 0) + bl("XamContentClose")
        + at("one") + la(4, FOUND + 0x108) + mr(5, 30) + load(6, LICENCE) + la(7, TEXT) + bl("DbgPrint"))
# The name of the file lies 0x108 bytes into what the list gives for an add-on. Each request gives one, and the last ones give none.
NEXT = load(3, LIST) + li(4, 0) + la(5, FOUND) + la(6, 0x134) + la(7, COUNT) + li(8, 0) + bl("XamEnumerate") + if_zero(3, SHOW)
main = (ENTER + li(3, 0) + li(4, 1) + li(5, 2) + li(6, 0) + li(7, 1) + la(8, SIZE) + la(9, LIST) + bl("XamContentCreateEnumerator")
        + NEXT + NEXT + NEXT + at("end") + bl("DbgPrint") + li(3, 1) + bl("HalReturnToFirmware") + LEAVE)
folder = pathlib.Path(sys.argv[1])
less = sys.argv[2:] == ["less"]
(folder / "game").mkdir(parents=True, exist_ok=True)
(folder / "addons").mkdir(exist_ok=True)
for old in (folder / "addons").iterdir():
    old.unlink()
build(folder / "game" / "default.xex", BASE, {"main": main}, {"xboxkrnl.exe": KERNEL, "xam.xex": XAM}, strings=strings.values())
# Names of games have 42 letters, which fills the place for them, so this one is as long.
for name, text in ((("SECOND",  b"other"),) if less else (("A" * 42, b"first"), ("SECOND", b"other"))):
    (folder / "addons" / name).write_bytes(package("Made-up add-on " + text.decode(), text))
(folder / "addons" / "HALF").write_bytes(package("Half", b"half")[:0x800])
(folder / "addons" / ".DS_Store").write_bytes(b"x")
