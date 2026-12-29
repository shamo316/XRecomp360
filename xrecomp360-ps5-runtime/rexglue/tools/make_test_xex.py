# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes a small made-up Xbox 360 program for testing: no game data, all code written here.

It prints a line, starts a guest thread that adds 1 to 1000 into its
creator's stack and prints the sum, waits for that
thread, asks xam.xex for the console language and prints both. Then it paints 120 pictures into
memory, 1280 x 720 with a white bar moving over a colour ramp, and has the graphics processor show
each one. After that the graphics processor draws 600 pictures itself, with Xbox 360 shaders, in the
way games do: a textured background, a triangle with a colour at each corner that moves with a
shader constant, and an indexed yellow bar that the depth test hides behind the triangle. Each
is copied out of the EDRAM into the picture, and the program reads its first point. The last one of each part stays for two seconds.
Then it reads three places of the 300 MB file game:\\large.bin, plays a tone on the left, on the right
and on both sides, and hands the picture to the player: the left stick moves the triangle, buttons
play tones, and the triggers run the motors. That ends when Start was held for 120 pictures, or after
3600 pictures. At the end the program returns to the dashboard.

usage: make_test_xex.py <out.xex>
"""
import math
import struct
import sys

import xenos_picture

BASE, CODE, PDATA, DATA = 0x82000000, 0x1000, 0x3000, 0x4000
STRINGS = {
    "start": b"proto: main started\n\0",
    "work": b"proto: worker sum %d\n\0",
    "end": b"proto: worker joined, sum %d, language %d\n\0",
    "last": b"proto: last picture\n\0",
    "drawn": b"proto: %d pictures done\n\0",
    "lastdraw": b"proto: last drawing\n\0",
    "drawings": b"proto: %d drawings done\n\0",
    "corner": b"proto: the corner of a drawing is %08x\n\0",
    "file": b"proto: file result %08x, read %08x %08x %08x\n\0",
    "sound": b"proto: sound result %08x\n\0",
    "left": b"proto: tone on the left\n\0",
    "right": b"proto: tone on the right\n\0",
    "both": b"proto: tone on both sides\n\0",
    "play": b"proto: the pad moves the triangle\n\0",
    "buttons": b"proto: buttons %04x\n\0",
    "played": b"proto: pad part done, buttons seen %04x\n\0",
    "name": b"game:\\large.bin\0",
    "stuck": b"proto: the graphics processor stopped at picture %d\n\0",
}
IMPORTS = {
    "xboxkrnl.exe": {"DbgPrint": 0x3, "ExCreateThread": 0xD, "HalReturnToFirmware": 0x28,
                     "KeDelayExecutionThread": 0x5A, "MmAllocatePhysicalMemoryEx": 0xBA,
                     "MmGetPhysicalAddress": 0xBE, "VdEnableRingBufferRPtrWriteBack": 0x1B6,
                     "VdInitializeRingBuffer": 0x1C3, "VdSwap": 0x25B,
                     "NtWaitForSingleObjectEx": 0xFD, "NtClose": 0xCF, "NtCreateFile": 0xD2, "NtReadFile": 0xF0,
                     "XAudioRegisterRenderDriverClient": 0x1F3, "XAudioUnregisterRenderDriverClient": 0x1F4,
                     "XAudioSubmitRenderDriverFrame": 0x1F5},
    "xam.xex": {"XGetLanguage": 0x3CD, "XamInputGetState": 0x191, "XamInputSetState": 0x192},
}

# The program's variables, in the second 64 KB of the image. Only those can be written.
VARIABLES = BASE + 0x1F000
SOUND_DRIVER, SOUND_FRAME, CALLBACK, SEEN, BEFORE, HELD = 0x00, 0x04, 0x08, 0x10, 0x14, 0x18
NAME, OBJECT, FILE, STATUS, OFFSETS, FOUND = 0x20, 0x28, 0x40, 0x48, 0x50, 0x70
PLACES = 0x00100000, 0x10000000, 0x12B00000  # in the file: 1 MB, 256 MB and 299 MB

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
            + la(3, strings["end"]) + bl("DbgPrint") + bl("pictures")
            + li(3, 1) + bl("HalReturnToFirmware") + LEAVE)


WORKER = (ENTER + mr(8, 3) + li(6, 0) + li(5, 1000) + [MTCTR_R5]
          + li(7, 0) + [d(14, 7, 7, 1), 0x7CC63A14, 0x4200FFF8]  # r7 += 1, r6 += r7, bdnz
          + stw(6, 0, 8) + mr(4, 6) + la(3, strings["work"]) + bl("DbgPrint")
          + li(3, 0) + LEAVE)

# ---- The pictures. Labels are strings, and a branch is (operation, options, bit, label).
WIDTH, HEIGHT, PICTURES, DRAWINGS, BAR = 1280, 720, 120, 600, 64
PICTURE_BYTES = WIDTH * (HEIGHT + 16) * 4  # the graphics processor writes rows of 32
RING_WORDS, BLOCK_WORDS, CP_RB_WPTR = 8192, 64, 0x7FC80714
# What the graphics processor reads is made here, put into the image and copied to physical memory.
GPU_DATA, TABLES, FRAMES, IMAGE = 0x8000, 0xE000, 0x10000, 0x20000
gpu_data, gpu_fixes, gpu_moves, gpu_lists, gpu_list_words = xenos_picture.build(WIDTH, HEIGHT)
gpu_steps = xenos_picture.steps()


def x31(rt, ra, rb, op): return [31 << 26 | rt << 21 | ra << 16 | rb << 11 | op << 1]
def add(r, a, b): return x31(r, a, b, 266)
def sub(r, a, b): return x31(r, b, a, 40)
def or_(r, a, b): return x31(a, r, b, 444)
def rlwinm(r, s, shift, first, last): return [21 << 26 | s << 21 | r << 16 | shift << 11 | first << 6 | last << 1]
def cmplwi(a, value): return [10 << 26 | a << 16 | value]
def cmplw(a, b): return x31(0, a, b, 32)
def branch(options, bit, label): return [("bc", options, bit, label)]
def blt(label): return branch(12, 0, label)
def bne(label): return branch(4, 2, label)
def beq(label): return branch(12, 2, label)
def bge(label): return branch(4, 0, label)


def allocate(register, size):  # physical memory, readable and writable, write combined
    return (li(3, 0) + la(4, size) + li(5, 0x404) + li(6, 0) + li(7, -1) + li(8, 0)
            + bl("MmAllocatePhysicalMemoryEx") + mr(register, 3))


def delay(units):  # of 100 ns
    return (li(11, -1) + stw(11, 0x90, 1) + la(11, -units & 0xFFFFFFFF) + stw(11, 0x94, 1)
            + li(3, 0) + li(4, 0) + [d(14, 5, 1, 0x90)] + bl("KeDelayExecutionThread"))


def store_constant(offset, value): return la(11, value) + stw(11, offset, 1)


def show(name, tiled):
    """Queues the picture at r25 for the screen and waits until the graphics processor has read it."""
    return (
        # The description of the picture as a texture, then the call that queues it.
        store_constant(0x60, tiled << 31 | 2 | WIDTH // 32 << 22) + [d(24, 25, 11, 6 | 2 << 6)] + stw(11, 0x64, 1)
        + store_constant(0x68, WIDTH - 1 | HEIGHT - 1 << 13) + store_constant(0x6C, xenos_picture.SWIZZLE << 1)
        + store_constant(0x70, 0) + store_constant(0x74, 1 << 9)
        + stw(25, 0x78, 1) + store_constant(0x7C, 6) + store_constant(0x80, 0)
        + store_constant(0x84, WIDTH) + store_constant(0x88, HEIGHT)
        + [d(14, 11, 1, 0x84)] + stw(11, 0x54, 1) + [d(14, 11, 1, 0x88)] + stw(11, 0x5C, 1)
        + rlwinm(3, 28, 2, 0, 29) + add(3, 3, 31) + [d(14, 4, 1, 0x60)] + li(5, 0) + li(6, 0) + li(7, 0)
        + [d(14, 8, 1, 0x78), d(14, 9, 1, 0x7C), d(14, 10, 1, 0x80)] + bl("VdSwap")
        + [d(14, 28, 28, BLOCK_WORDS)] + rlwinm(28, 28, 0, 19, 31) + [0x7C0004AC]
        + la(11, CP_RB_WPTR) + stw(28, 0, 11) + li(23, 0)
        + [name + " wait"] + delay(150000) + lwz(11, 0, 26) + cmplw(11, 28) + beq(name + " shown")
        + [d(14, 23, 23, 1)] + cmplwi(23, 400) + blt(name + " wait")
        + la(3, strings["stuck"]) + mr(4, 27) + bl("DbgPrint") + [("b", "leave")]
        + [name + " shown", d(14, 27, 27, 1)])


def end(first, second):
    return (la(3, strings[first]) + bl("DbgPrint") + delay(20000000)
            + la(3, strings[second]) + mr(4, 27) + bl("DbgPrint"))


def fix(name, table, amount):
    """Adds the register amount to each word of the copy at r22 that the table names."""
    return (la(11, BASE + TABLES + table) + [name] + lwz(10, 0, 11) + cmplwi(10, 0) + beq(name + " done")
            + add(10, 10, 22) + lwz(9, 0, 10) + add(9, 9, amount) + stw(9, 0, 10)
            + [d(14, 11, 11, 4), ("b", name), name + " done"])


def physical(register, source): return mr(3, source) + bl("MmGetPhysicalAddress") + mr(register, 3)


# Sound: a frame is 256 numbers for each of six channels, left and right first. Each tone fits a whole number of times.
FRAME_BYTES = 6 * 256 * 4
SILENCE, LEFT, RIGHT, TONES = 0, 1, 2, 3
FRAME_TONES = ((0, 0), (2, 0), (0, 2), (3, 3), (4, 4), (5, 5), (6, 6), (8, 8))  # waves in one frame on the left and right


def frame_at(index): return BASE + FRAMES + FRAME_BYTES * index


def make_frame(waves):
    channels = [0.2 * math.sin(2 * math.pi * count * i / 256) for count in waves for i in range(256)]
    return struct.pack(">1536f", *channels, *[0] * 1024)


def variable(register, offset): return la(register, VARIABLES + offset)
def load(register, offset): return variable(register, offset) + lwz(register, 0, register)
def store(register, offset, scratch=12): return variable(scratch, offset) + stw(register, 0, scratch)
def play(index): return la(11, frame_at(index)) + store(11, SOUND_FRAME)
def say(name): return la(3, strings[name]) + bl("DbgPrint")


SOUND_CALLBACK = ENTER + load(3, SOUND_DRIVER) + load(4, SOUND_FRAME) + bl("XAudioSubmitRenderDriverFrame") + li(3, 0) + LEAVE


def read_file():
    code = (variable(3, FILE) + la(4, 0x80100000) + variable(5, OBJECT) + variable(6, STATUS) + li(7, 0) + li(8, 0)
            + li(9, 1) + li(10, 1) + li(11, 0x60) + stw(11, 0x54, 1) + bl("NtCreateFile") + mr(24, 3) + cmplwi(24, 0) + bne("file read"))
    for i in range(len(PLACES)):
        code += (load(3, FILE) + li(4, 0) + li(5, 0) + li(6, 0) + variable(7, STATUS) + variable(8, FOUND + 4 * i) + li(9, 4)
                 + variable(10, OFFSETS + 8 * i) + bl("NtReadFile") + or_(24, 24, 3))
    code += load(3, FILE) + bl("NtClose") + ["file read"] + mr(4, 24)
    for i in range(len(PLACES)):
        code += load(5 + i, FOUND + 4 * i)
    return code + say("file")


def sounds():
    code = (play(SILENCE) + variable(3, CALLBACK) + variable(4, SOUND_DRIVER) + bl("XAudioRegisterRenderDriverClient")
            + mr(4, 3) + say("sound"))
    for name, frame in (("left", LEFT), ("right", RIGHT), ("both", TONES)):
        code += say(name) + play(frame) + delay(10000000) + play(SILENCE) + delay(3000000)
    return code


def draw(name, move):
    """Draws one picture and shows it. move writes the triangle's place into the list for this picture, whose copy starts at r11."""
    return (
        mr(25, 30) + mr(30, 29) + mr(29, 25) + add(11, 22, 20) + move
        # One block of the ring that sends the graphics processor to the list, filled up with empty packets.
        + rlwinm(11, 28, 2, 0, 29) + add(11, 11, 31)
        + la(9, xenos_picture.packet(0x3F, 2)) + stw(9, 0, 11)
        + add(9, 21, 20) + la(8, gpu_lists) + add(9, 9, 8) + stw(9, 4, 11) + li(9, gpu_list_words) + stw(9, 8, 11)
        + la(9, 0x80000000) + li(10, 12)
        + [name + " fill"] + add(8, 11, 10) + stw(9, 0, 8) + [d(14, 10, 10, 4)] + cmplwi(10, BLOCK_WORDS * 4) + blt(name + " fill")
        + [d(14, 28, 28, BLOCK_WORDS)] + rlwinm(28, 28, 0, 19, 31)
        + li(8, xenos_picture.LIST_BYTES) + sub(20, 8, 20)  # the other list next time
        + show(name, 1))


def pad():
    """The player's part. XINPUT_STATE is at r1 + 0xD0 and the motor speeds are at r1 + 0xE4."""
    code = (say("play") + li(27, 0) + ["pad"]
            + li(3, 0) + li(4, 0) + [d(14, 5, 1, 0xD0)] + bl("XamInputGetState") + cmplwi(3, 0) + beq("pad read")
            + li(11, 0) + [w for i in range(4) for w in stw(11, 0xD0 + 4 * i, 1)] + ["pad read"]
            # The triggers run the two motors.
            + [d(34, 11, 1, 0xD6)] + rlwinm(11, 11, 8, 16, 23) + [d(44, 11, 1, 0xE4), d(34, 11, 1, 0xD7)]
            + rlwinm(11, 11, 8, 16, 23) + [d(44, 11, 1, 0xE6)]
            + li(3, 0) + li(4, 0) + [d(14, 5, 1, 0xE4)] + bl("XamInputSetState")
            # Buttons: print each change, remember all, and choose the tone.
            + [d(40, 24, 1, 0xD4)] + load(11, SEEN) + or_(11, 11, 24) + store(11, SEEN)
            + load(11, BEFORE) + store(24, BEFORE) + cmplw(11, 24) + beq("same buttons") + mr(4, 24) + say("buttons") + ["same buttons"])
    code += la(11, frame_at(SILENCE)) + cmplwi(24, 0) + beq("tone") + la(11, frame_at(7))
    for bit, frame in ((0x1000, 3), (0x2000, 4), (0x4000, 5), (0x8000, 6), (0x100, LEFT), (0x200, RIGHT)):
        code += [d(28, 24, 0, bit)] + beq(f"not {bit}") + la(11, frame_at(frame)) + [f"not {bit}"]
    code += (["tone"] + store(11, SOUND_FRAME)
             + load(11, HELD) + [d(14, 11, 11, 1), d(28, 24, 0, 0x10)] + bne("held") + li(11, 0) + ["held"] + store(11, HELD))
    move = []
    for axis, place in ((0xD8, gpu_moves), (0xDA, gpu_moves + 4)):  # -32768 to 32767 becomes one of 256 numbers
        move += ([d(40, 9, 1, axis), d(26, 9, 9, 0x8000)] + rlwinm(9, 9, 26, 22, 29) + la(10, BASE + TABLES + STICK_AT) + add(9, 9, 10)
                 + lwz(9, 0, 9) + stw(9, place, 11))
    return (code + draw("playing", move)
            + load(11, HELD) + cmplwi(11, 120) + bge("pad done") + cmplwi(27, 3600) + blt("pad") + ["pad done"]
            + li(11, 0) + stw(11, 0xE4, 1) + li(3, 0) + li(4, 0) + [d(14, 5, 1, 0xE4)] + bl("XamInputSetState")
            + play(SILENCE) + delay(1000000) + load(4, SEEN) + say("played"))


SAVED = range(20, 32)
STEPS_AT, STICK_AT = 0x800, 0xC00
fix_tables = {}  # name: place in TABLES
tables_bytes = bytearray(0x2000)
place = 0
for fix_name, offsets in gpu_fixes.items():  # each ends with 0, which no table needs as an offset
    fix_tables[fix_name] = place
    struct.pack_into(f">{len(offsets) + 1}I", tables_bytes, place, *offsets, 0)
    place += 4 * len(offsets) + 4
assert place <= STEPS_AT
struct.pack_into(f">{len(gpu_steps)}f", tables_bytes, STEPS_AT, *gpu_steps)
struct.pack_into(">256f", tables_bytes, STICK_AT, *((i - 128) / 256 for i in range(256)))

PICTURE_CODE = (
    ENTER + [w for i, r in enumerate(SAVED) for w in stw(r, 0xA0 + 4 * i, 1)]
    + allocate(31, RING_WORDS * 4) + allocate(30, PICTURE_BYTES) + allocate(29, PICTURE_BYTES)
    + allocate(26, 0x1000) + li(11, 0) + stw(11, 0, 26) + allocate(22, len(gpu_data))
    + mr(3, 31) + bl("MmGetPhysicalAddress") + li(4, 12) + bl("VdInitializeRingBuffer")
    + mr(3, 26) + bl("MmGetPhysicalAddress") + li(4, 6) + bl("VdEnableRingBufferRPtrWriteBack")
    + li(28, 0) + li(27, 0)
    + ["picture"] + mr(25, 30) + mr(30, 29) + mr(29, 25)  # the two pictures take turns
    + rlwinm(24, 27, 3, 22, 31) + mr(11, 25) + li(10, 0)
    + ["row"] + li(9, 0)
    + ["column"] + sub(8, 9, 24) + cmplwi(8, BAR) + li(7, -1) + blt("store")
    + rlwinm(7, 9, 13, 0, 15) + rlwinm(8, 10, 6, 16, 23) + or_(7, 7, 8)
    + [d(25, 7, 7, 0xFF00), d(24, 7, 7, 0x40)]
    + ["store"] + stw(7, 0, 11) + [d(14, 11, 11, 4), d(14, 9, 9, 1)] + cmplwi(9, WIDTH) + blt("column")
    + [d(14, 10, 10, 1)] + cmplwi(10, HEIGHT) + blt("row")
    + show("picture", 0) + cmplwi(27, PICTURES) + blt("picture") + end("last", "drawn")

    # Copy the data for the graphics processor and put the real addresses into it.
    + la(11, BASE + GPU_DATA) + mr(10, 22) + la(9, len(gpu_data) // 4)
    + ["copy"] + lwz(8, 0, 11) + stw(8, 0, 10) + [d(14, 11, 11, 4), d(14, 10, 10, 4), d(14, 9, 9, -1)]
    + cmplwi(9, 0) + bne("copy")
    + physical(21, 22) + fix("own", fix_tables["own"], 21)
    + physical(20, 30) + fix("first", fix_tables["first"], 20)
    + physical(20, 29) + fix("second", fix_tables["second"], 20)
    + li(27, 0) + li(20, 0)
    # The triangle moves: a new number for its shader constant.
    + ["drawing"] + draw("drawn", rlwinm(10, 27, 2, 22, 29) + la(9, BASE + TABLES + STEPS_AT) + add(10, 10, 9) + lwz(9, 0, 10)
                         + stw(9, gpu_moves, 11))
    + lwz(24, 0, 29)  # the program reads what the graphics processor drew, as some games do for their brightness
    + cmplwi(27, DRAWINGS) + blt("drawing") + end("lastdraw", "drawings") + la(3, strings["corner"]) + mr(4, 24) + bl("DbgPrint")
    + read_file() + sounds() + pad()
    + load(3, SOUND_DRIVER) + bl("XAudioUnregisterRenderDriverClient")
    + ["leave"] + [w for i, r in enumerate(SAVED) for w in lwz(r, 0xA0 + 4 * i, 1)] + LEAVE)


def resolve(code):
    """Turns labels into distances."""
    places, output = {}, []
    for word in code:
        if isinstance(word, str):
            places[word] = len(output)
        else:
            output.append(word)
    for i, word in enumerate(output):
        if isinstance(word, tuple) and word[0] == "bc":
            output[i] = 16 << 26 | word[1] << 21 | word[2] << 16 | (places[word[3]] - i) * 4 & 0xFFFC
        elif isinstance(word, tuple) and word[0] == "b":
            output[i] = 18 << 26 | (places[word[1]] - i) * 4 & 0x03FFFFFC
    return output


words, functions, symbols = [], [], {}
for name, code in (("main", main_code(BASE + CODE + 4 * (len(main_code(BASE)) + 1))),
                   ("worker", WORKER), ("pictures", resolve(PICTURE_CODE)), ("callback", SOUND_CALLBACK)):
    symbols[name] = len(words)
    functions.append((len(words), len(code)))
    words += code + [0]
for library in IMPORTS.values():
    for name, ordinal in library.items():
        symbols[name] = len(words)
        words += [1 << 24 | ordinal, 0x38600000, 0x7D6903A6, BCTR]
words = [0x48000001 | (symbols[w[1]] - i) * 4 & 0x03FFFFFC if isinstance(w, tuple) else w
         for i, w in enumerate(words)]

image = bytearray(IMAGE)
struct.pack_into("<HH", image, 0, 0x5A4D, 0x90)
struct.pack_into("<I", image, 0x3C, 0x80)
struct.pack_into("<IHHIIIHH", image, 0x80, 0x4550, 0x1F2, 3, 0x44A50000, 0, 0, 0xE0, 0x100)
optional = 0x98
struct.pack_into("<H", image, optional, 0x10B)
struct.pack_into("<I", image, optional + 28, BASE)
struct.pack_into("<I", image, optional + 60, CODE)
struct.pack_into("<H", image, optional + 68, 14)
struct.pack_into("<II", image, optional + 96 + 24, PDATA, 8 * len(functions))
for i, (name, size, at, flags) in enumerate(((b".text", 0x2000, CODE, 0x20000000),
                                             (b".pdata", 0x100, PDATA, 0),
                                             (b".data", IMAGE - DATA, DATA, 0xC0000040))):
    struct.pack_into("<8sIIIIIIHHI", image, optional + 0xE0 + 40 * i, name, size, at, 0, 0, 0, 0,
                     0, 0, flags)
struct.pack_into(f">{len(words)}I", image, CODE, *words)
for i, (start, length) in enumerate(functions):
    struct.pack_into(">II", image, PDATA + 8 * i, BASE + CODE + 4 * start,
                     length << 8 | 1 << 30 | 3)
for key, text in STRINGS.items():
    image[strings[key] - BASE:strings[key] - BASE + len(text)] = text

assert address - BASE <= GPU_DATA and GPU_DATA + len(gpu_data) <= TABLES and 4 * len(words) <= PDATA - CODE
image[GPU_DATA:GPU_DATA + len(gpu_data)] = gpu_data
image[TABLES:TABLES + len(tables_bytes)] = tables_bytes
for i, waves in enumerate(FRAME_TONES):
    image[FRAMES + FRAME_BYTES * i:FRAMES + FRAME_BYTES * (i + 1)] = make_frame(waves)
assert len(image) == IMAGE
for offset, value in ((SOUND_DRIVER, 0x41550000), (SOUND_FRAME, frame_at(SILENCE)), (CALLBACK, BASE + CODE + 4 * symbols["callback"]),
                      (NAME, (len(STRINGS["name"]) - 1) << 16 | len(STRINGS["name"])), (NAME + 4, strings["name"]),
                      (OBJECT, 0xFFFFFFFD), (OBJECT + 4, VARIABLES + NAME), (OBJECT + 8, 0x40)):
    struct.pack_into(">I", image, VARIABLES - BASE + offset, value)
struct.pack_into(">3Q", image, VARIABLES - BASE + OFFSETS, *PLACES)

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
header += bytes(0x1B4)
struct.pack_into(">I", header, security + 4, len(image))
struct.pack_into(">I", header, security + 0x110, BASE)
struct.pack_into(">II", header, security + 0x180, 2, 1 << 4 | 1)  # 64 KB of code
struct.pack_into(">I", header, security + 0x19C, 1 << 4 | 2)  # 64 KB of data
struct.pack_into(">I", header, 8, len(header))
with open(sys.argv[1], "wb") as out:
    out.write(header + image)
