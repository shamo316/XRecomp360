"""Writes a small made-up Xbox 360 program for testing: no game data, all code written here.

It prints a line, starts a guest thread that adds 1 to 1000 into its
creator's stack and prints the sum, waits for that
thread, asks xam.xex for the console language, prints both, then returns to the dashboard.

usage: make_threaded_xex.py <out.xex>
"""
import struct
import sys

BASE, CODE, PDATA, DATA = 0x82000000, 0x1000, 0x2000, 0x3000
STRINGS = {
    "start": b"proto: main started\n\0",
    "work": b"proto: worker sum %d\n\0",
    "end": b"proto: worker joined, sum %d, language %d\n\0",
}
IMPORTS = {
    "xboxkrnl.exe": {"DbgPrint": 0x3, "ExCreateThread": 0xD, "HalReturnToFirmware": 0x28,
                     "NtWaitForSingleObjectEx": 0xFD},
    "xam.xex": {"XGetLanguage": 0x3CD},
}

strings, address = {}, BASE + DATA + 0x100
for key, text in STRINGS.items():
    strings[key] = address
    address += len(text) + 15 & ~15


def d(op, rt, ra, imm):
    return op << 26 | rt << 21 | ra << 16 | imm & 0xFFFF


def li(r, v): return [d(14, r, 0, v)]
def la(r, a): return [d(15, r, 0, a >> 16), d(24, r, r, a)]
def lwz(r, off, base): return [d(32, r, base, off)]
def stw(r, off, base): return [d(36, r, base, off)]
def mr(r, s): return [31 << 26 | s << 21 | r << 16 | s << 11 | 444 << 1]
def bl(target): return [("bl", target)]


ENTER = [0x7C0802A6, d(36, 0, 1, -8), d(37, 1, 1, -0x100)]
LEAVE = [d(14, 1, 1, 0x100), d(32, 0, 1, -8), 0x7C0803A6, 0x4E800020]
MTCTR_R5, BDNZ_BACK_8, BCTR = 0x7CA903A6, 0x4200FFF8, 0x4E800420


def main_code(worker):
    return (ENTER + la(3, strings["start"]) + bl("DbgPrint")
            + [d(14, 3, 1, 0x50)] + la(4, 0x10000) + [d(14, 5, 1, 0x54)] + li(6, 0)
            + la(7, worker) + [d(14, 8, 1, 0x58)] + li(9, 0) + bl("ExCreateThread")
            + lwz(3, 0x50, 1) + li(4, 1) + li(5, 0) + li(6, 0) + bl("NtWaitForSingleObjectEx")
            + bl("XGetLanguage") + mr(5, 3) + lwz(4, 0x58, 1)
            + la(3, strings["end"]) + bl("DbgPrint")
            + li(3, 1) + bl("HalReturnToFirmware") + LEAVE)


WORKER = (ENTER + mr(8, 3) + li(6, 0) + li(5, 1000) + [MTCTR_R5]
          + li(7, 0) + [d(14, 7, 7, 1), 0x7CC63A14, 0x4200FFF8]  # r7 += 1, r6 += r7, bdnz
          + stw(6, 0, 8) + mr(4, 6) + la(3, strings["work"]) + bl("DbgPrint")
          + li(3, 0) + LEAVE)

words, functions, symbols = [], [], {}
for name, code in (("main", main_code(BASE + CODE + 4 * (len(main_code(BASE)) + 1))),
                   ("worker", WORKER)):
    symbols[name] = len(words)
    functions.append((len(words), len(code)))
    words += code + [0]
for library in IMPORTS.values():
    for name, ordinal in library.items():
        symbols[name] = len(words)
        words += [1 << 24 | ordinal, 0x38600000, 0x7D6903A6, BCTR]
words = [0x48000001 | (symbols[w[1]] - i) * 4 & 0x03FFFFFC if isinstance(w, tuple) else w
         for i, w in enumerate(words)]

image = bytearray(0x10000)
struct.pack_into("<HH", image, 0, 0x5A4D, 0x90)
struct.pack_into("<I", image, 0x3C, 0x80)
struct.pack_into("<IHHIIIHH", image, 0x80, 0x4550, 0x1F2, 3, 0x44A50000, 0, 0, 0xE0, 0x100)
optional = 0x98
struct.pack_into("<H", image, optional, 0x10B)
struct.pack_into("<I", image, optional + 28, BASE)
struct.pack_into("<I", image, optional + 60, CODE)
struct.pack_into("<H", image, optional + 68, 14)
struct.pack_into("<II", image, optional + 96 + 24, PDATA, 8 * len(functions))
for i, (name, size, at, flags) in enumerate(((b".text", 0x800, CODE, 0x20000000),
                                             (b".pdata", 0x100, PDATA, 0),
                                             (b".data", 0x1000, DATA, 0xC0000040))):
    struct.pack_into("<8sIIIIIIHHI", image, optional + 0xE0 + 40 * i, name, size, at, 0, 0, 0, 0,
                     0, 0, flags)
struct.pack_into(f">{len(words)}I", image, CODE, *words)
for i, (start, length) in enumerate(functions):
    struct.pack_into(">II", image, PDATA + 8 * i, BASE + CODE + 4 * start,
                     length << 8 | 1 << 30 | 3)
for key, text in STRINGS.items():
    image[strings[key] - BASE:strings[key] - BASE + len(text)] = text

names, tables = b"", b""
for index, (library, functions_) in enumerate(IMPORTS.items()):
    names += library.encode() + bytes(4 - len(library) % 4)
    tables += (struct.pack(">I", 0x28 + 4 * len(functions_)) + bytes(0x20)
               + struct.pack(">HH", index, len(functions_))
               + b"".join(struct.pack(">I", BASE + CODE + 4 * symbols[f]) for f in functions_))
imports = struct.pack(">III", 12 + len(names) + len(tables), len(names), len(IMPORTS))
imports += names + tables
execution = bytearray(0x18)
struct.pack_into(">II", execution, 0, 0x11223344, 3)
struct.pack_into(">I", execution, 0xC, 0x4D5307E7)
entries = [(0x3FF, struct.pack(">IHH", 8, 0, 0)), (0x10100, BASE + CODE),
           (0x40006, bytes(execution)), (0x103FF, imports)]
header = bytearray(0x18 + 8 * len(entries))
header[0:4] = b"XEX2"
struct.pack_into(">I", header, 4, 1)
struct.pack_into(">I", header, 0x14, len(entries))
for i, (key, value) in enumerate(entries):
    is_number = isinstance(value, int)
    struct.pack_into(">II", header, 0x18 + 8 * i, key, value if is_number else len(header))
    if not is_number:
        header += value
security = len(header)
struct.pack_into(">I", header, 0x10, security)
header += bytes(0x19C)
struct.pack_into(">I", header, security + 4, len(image))
struct.pack_into(">I", header, security + 0x110, BASE)
struct.pack_into(">II", header, security + 0x180, 1, 1 << 4 | 1)
struct.pack_into(">I", header, 8, len(header))
with open(sys.argv[1], "wb") as out:
    out.write(header + image)
