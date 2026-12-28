# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes a small made-up Xbox 360 game with five DLL files for testing: no game data, all code written here.

default.xex imports a function from adder.dll by number, as games do. Then it loads first.dll and second.dll by name, one after the
other, twice. Both have the same address, so each must be gone before the other comes. All DLL files have functions with the same names
once they are recompiled. first.dll also imports from adder.dll. The start code of each DLL leaves a number in its memory that the
results need. That of first.dll also reads the address of adder.dll's function from its import table, which is read-only as in real games.
one/plug.dll and two/plug.dll have the same name in different folders, and each must bring its own code.
At the end the program starts itself again and hands over a number, as the menu of a disc with several games does. The second start prints it.
The program prints "dlls: ..." lines, which ../tests/run-dlls.sh compares.

usage: make_dll_test.py <folder>
"""
import pathlib
import struct
import sys

KERNEL = {"DbgPrint": 0x3, "HalReturnToFirmware": 0x28, "XexGetProcedureAddress": 0x197, "XexLoadImage": 0x199, "XexUnloadImage": 0x1A1}
XAM = {"XamLoaderLaunchTitle": 0x1A4, "XamLoaderSetLaunchData": 0x1A6, "XamLoaderGetLaunchData": 0x1A8}
BASE = 0x82000000
CODE, PDATA, SLOTS, DATA, EXPORTS, VARIABLES, SIZE = 0x1000, 0x3000, 0x3800, 0x4000, 0x5000, 0x10000, 0x20000


def d(op, rt, ra, imm): return op << 26 | rt << 21 | ra << 16 | imm & 0xFFFF
def li(r, v): return [d(14, r, 0, v)]
def la(r, a): return [d(15, r, 0, a >> 16), d(24, r, r, a)]
def lwz(r, off, base): return [d(32, r, base, off)]
def stw(r, off, base): return [d(36, r, base, off)]
def mr(r, s): return [31 << 26 | s << 21 | r << 16 | s << 11 | 444 << 1]
def add(r, a, b): return [31 << 26 | r << 21 | a << 16 | b << 11 | 266 << 1]
def sub(r, a, b): return [31 << 26 | r << 21 | b << 16 | a << 11 | 40 << 1]
def mulli(r, a, v): return [d(7, r, a, v)]
def bl(target): return [("bl", target)]
def if_zero(r, code): return [0x2C000000 | r << 16, 0x40820000 | 4 * (len(code) + 1)] + code


ENTER = [0x7C0802A6, d(36, 0, 1, -8), d(37, 1, 1, -0x100)]
LEAVE = [d(14, 1, 1, 0x100), d(32, 0, 1, -8), 0x7C0803A6, 0x4E800020]
CALL_R11 = [0x7D6903A6, 0x4E800421]


def build(path, base, functions, imports, strings=(), exports=(), dll=False, disc=(0, 0)):
    """functions: name -> code, the first one is the entry point. A call goes to one of them or to an import. disc: its number and how many there are."""
    words, pdata, symbols = [], [], {}
    for name, code in functions.items():
        symbols[name] = len(words)
        pdata.append((len(words), len(code)))
        words += code + [0]
    for library in imports.values():
        for name, ordinal in library.items():
            symbols[name] = len(words)
            words += [1 << 24 | ordinal, 0x38600000, 0x7D6903A6, 0x4E800420]
    words = [0x48000001 | (symbols[w[1]] - i) * 4 & 0x03FFFFFC if isinstance(w, tuple) else w for i, w in enumerate(words)]
    assert 4 * len(words) <= PDATA - CODE

    image = bytearray(SIZE)
    struct.pack_into("<HH", image, 0, 0x5A4D, 0x90)
    struct.pack_into("<I", image, 0x3C, 0x80)
    struct.pack_into("<IHHIIIHH", image, 0x80, 0x4550, 0x1F2, 3, 0x44A50000, 0, 0, 0xE0, 0x2100 if dll else 0x100)
    optional = 0x98
    struct.pack_into("<H", image, optional, 0x10B)
    struct.pack_into("<I", image, optional + 28, base)
    struct.pack_into("<I", image, optional + 60, CODE)
    struct.pack_into("<H", image, optional + 68, 14)
    struct.pack_into("<II", image, optional + 96 + 24, PDATA, 8 * len(pdata))
    for i, (name, size, at, flags) in enumerate(((b".text", 0x2000, CODE, 0x20000000), (b".pdata", 0x100, PDATA, 0), (b".data", SIZE - DATA, DATA, 0xC0000040))):
        struct.pack_into("<8sIIIIIIHHI", image, optional + 0xE0 + 40 * i, name, size, at, 0, 0, 0, 0, 0, 0, flags)
    struct.pack_into(f">{len(words)}I", image, CODE, *words)
    for i, (start, length) in enumerate(pdata):
        struct.pack_into(">II", image, PDATA + 8 * i, base + CODE + 4 * start, length << 8 | 1 << 30 | 3)
    for at, text in strings:
        image[at - base:at - base + len(text) + 1] = text + b"\0"
    if exports:
        struct.pack_into(">11I", image, EXPORTS, 0x48000000, 0x00485645, 0x48000000, 0, 0, 0, 0, 0, base >> 16, len(exports), 1)
        struct.pack_into(f">{len(exports)}I", image, EXPORTS + 0x2C, *(CODE + 4 * symbols[name] for name in exports))

    names, tables, slot = b"", b"", SLOTS
    for index, (library, functions_) in enumerate(imports.items()):
        names += library.encode() + bytes(4 - len(library) % 4)
        places = []
        for name, ordinal in functions_.items():
            if library.endswith(".dll"):  # the loader writes the function's address here
                struct.pack_into(">I", image, slot, ordinal)
                places.append(base + slot)
                slot += 4
            places.append(base + CODE + 4 * symbols[name])
        tables += (struct.pack(">I", 0x28 + 4 * len(places)) + bytes(0x20) + struct.pack(">HH", index, len(places))
                   + b"".join(struct.pack(">I", place) for place in places))
    execution = bytearray(0x18)
    struct.pack_into(">II", execution, 0, 0x11223344, 3)
    struct.pack_into(">I", execution, 0xC, 0x4D5307E8)
    execution[0x12:0x14] = bytes(disc)
    entries = [(0x3FF, struct.pack(">IHH", 8, 0, 0)), (0x10100, base + CODE), (0x40006, bytes(execution))]
    if disc[1] > 1:
        entries.append((0x30000, 0x8000))  # the game may ask for another disc
    if imports:
        entries.append((0x103FF, struct.pack(">III", 12 + len(names) + len(tables), len(names), len(imports)) + names + tables))
    header = bytearray(0x18 + 8 * len(entries))
    header[0:4] = b"XEX2"
    struct.pack_into(">I", header, 4, 1 | (8 if dll else 0))
    struct.pack_into(">I", header, 0x14, len(entries))
    for i, (key, value) in enumerate(entries):
        is_number = isinstance(value, int)
        struct.pack_into(">II", header, 0x18 + 8 * i, key, value if is_number else len(header))
        if not is_number:
            header += value
    security = len(header)
    struct.pack_into(">I", header, 0x10, security)
    header += bytes(0x1B4)
    struct.pack_into(">I", header, security + 4, len(image))
    struct.pack_into(">I", header, security + 0x110, base)
    struct.pack_into(">I", header, security + 0x160, base + EXPORTS if exports else 0)
    struct.pack_into(">II", header, security + 0x180, 2, 1 << 4 | 1)  # 64 KB of code
    struct.pack_into(">I", header, security + 0x19C, 1 << 4 | 2)  # 64 KB of data
    struct.pack_into(">I", header, 8, len(header))
    path.write_bytes(header + image)


def dll(path, base, start_number, work, imports, imported=0):
    """The start code keeps start_number when it is called for the loading. work gets its argument in r31 and leaves the result in r3.
    imported: the address that the first place of the import table must hold by then. Any other changes the number."""
    check = la(9, base + SLOTS) + lwz(10, 0, 9) + la(11, imported) + sub(10, 10, 11) + add(8, 8, 10) if imported else []
    start = ENTER + li(8, start_number) + check + la(9, base + VARIABLES) + stw(8, 0, 9) + li(3, 1) + LEAVE
    main = (ENTER + stw(31, 0x80, 1) + stw(4, 0x84, 1) + mr(31, 3) + work + la(9, base + VARIABLES) + lwz(8, 0, 9) + add(3, 3, 8)
            + lwz(31, 0x80, 1) + LEAVE)
    build(path, base, {"start": start, "work": main}, imports, exports=["work"], dll=True)


def write_game(folder):
    folder.mkdir(parents=True, exist_ok=True)
    dll(folder / "adder.dll", 0x88000000, 1000, mr(3, 31) + lwz(4, 0x84, 1) + add(3, 3, 4), {})                     # a + b + 1000
    dll(folder / "first.dll", 0x8A000000, 20000, mr(3, 31) + li(4, 100) + bl("add"), {"adder.dll": {"add": 1}},
        imported=0x88000000 + CODE + 4 * 13)  # adder.dll's work comes after 12 words of start code and one more. x + 100 + 1000 + 20000
    dll(folder / "second.dll", 0x8A000000, 30000, mulli(3, 31, 3), {})                                            # 3 x + 30000
    for name, number in (("one", 12000), ("two", 13000)):
        (folder / name).mkdir(exist_ok=True)
        dll(folder / name / "plug.dll", 0x8C000000, number, mulli(3, 31, 5), {})                                 # 5 x + 12000 or 13000

    strings, place = {}, BASE + DATA
    for key, text in {"imported": b"dlls: imported %d\n", "loaded": b"dlls: %s gave %d, load %08x, address %08x\n", "end": b"dlls: end\n",
                      "again": b"dlls: started again with %d\n", "program": b"game:\\default.xex",
                      "first": b"game:\\first.dll", "second": b"game:\\second.dll",
                      "one": b"game:\\one\\plug.dll", "two": b"game:\\two\\plug.dll"}.items():
        strings[key] = (place, text)
        place += len(text) + 16 & ~15

    def text(key, r=3): return la(r, strings[key][0])

    def use(name, number):
        return (li(11, 0) + stw(11, 0x50, 1) + stw(11, 0x54, 1)
                + text(name) + li(4, 0) + li(5, 0) + [d(14, 6, 1, 0x50)] + bl("XexLoadImage") + mr(30, 3)
                + lwz(3, 0x50, 1) + li(4, 1) + [d(14, 5, 1, 0x54)] + bl("XexGetProcedureAddress") + mr(29, 3)
                + li(3, number) + lwz(11, 0x54, 1) + CALL_R11
                + mr(5, 3) + mr(6, 30) + mr(7, 29) + text("loaded") + text(name, 4) + bl("DbgPrint")
                + lwz(3, 0x50, 1) + bl("XexUnloadImage"))

    again = lwz(4, 0x58, 1) + text("again") + bl("DbgPrint") + li(3, 1) + bl("HalReturnToFirmware")
    main = (ENTER + [d(14, 3, 1, 0x58)] + li(4, 4) + bl("XamLoaderGetLaunchData") + if_zero(3, again) + li(3, 40) + li(4, 2) + bl("add") + mr(4, 3) + text("imported") + bl("DbgPrint")
            + use("first", 5) + use("second", 7) + use("first", 6) + use("second", 8) + use("one", 9) + use("two", 9)
            + text("end") + bl("DbgPrint") + li(3, 77) + stw(3, 0x58, 1) + [d(14, 3, 1, 0x58)] + li(4, 4) + bl("XamLoaderSetLaunchData")
            + text("program") + li(4, 0) + bl("XamLoaderLaunchTitle") + LEAVE)
    build(folder / "default.xex", BASE, {"main": main}, {"xboxkrnl.exe": KERNEL, "xam.xex": XAM, "adder.dll": {"add": 1}}, strings=strings.values())


if __name__ == "__main__":
    write_game(pathlib.Path(sys.argv[1]))
