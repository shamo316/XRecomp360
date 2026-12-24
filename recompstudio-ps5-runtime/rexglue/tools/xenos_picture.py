# SPDX-License-Identifier: GPL-3.0-or-later
"""What the made-up program of make_test_xex.py gives to the Xbox 360 graphics processor: shaders, corners, a texture and lists of commands.

The bit layouts are those of ReXGlue 0.15.0 (include/rex/xenos, tests/unit/gpu/ucode_corpus.h, BSD-3-Clause).
../app/main.cpp computes the same picture and compares."""
import struct

SWIZZLE = 2 | 1 << 3 | 0 << 6 | 3 << 9  # a word of a picture is alpha, red, green, blue
TEXTURE_SIZE = 64
TEXTURE, CORNERS, INDICES, COPY_CORNERS, LISTS, LIST_BYTES = 0, 0x4000, 0x4400, 0x4800, 0x5000, 0x800
TEXTURED, TRIANGLE, YELLOW = 0, 3, 6  # first corner of each thing


def packet(operation, count): return 3 << 30 | count - 1 << 16 | operation << 8
def registers(first, *values): return [len(values) - 1 << 16 | first, *values]
def number(value): return struct.unpack(">I", struct.pack(">f", value))[0]
def shader_constants(first, *values): return [packet(0x2D, len(values) + 1), first * 4, *map(number, values)]
def fetch_constant(word, *values): return [packet(0x2D, len(values) + 1), 1 << 16 | word, *values]


# ---- Shaders. One instruction is three words, and one more triple in front says what to run.
XYZW = 0b011_010_001_000
MULTIPLY_ADD, MAXIMUM = 11, 2


def vertex_fetch(target, offset):  # 4 floats of fetch constant 95 at the corner number in r0.x, 8 floats for each corner
    return True, (target << 12 | 1 << 19 | 31 << 20 | 2 << 25, XYZW | 38 << 16, 8 | offset << 8)


def texture_fetch(target, source, constant):
    use = 3  # each filter as the fetch constant says
    return True, (1 | source << 5 | target << 12 | 1 << 19 | constant << 20 | 0b100100 << 26,
                  XYZW | use << 12 | use << 14 | use << 16 | 7 << 18 | 7 << 21 | use << 24 | use << 26 | 1 << 28, 1 << 1 | 1 << 14)


def calculate(operation, target, first, second, third, export):  # a source is (index, is it a register or a constant)
    return False, (target | export << 15 | 0xF << 16 | 50 << 26, 0,
                   third[0] | second[0] << 8 | first[0] << 16 | operation << 24 | third[1] << 29 | second[1] << 30 | first[1] << 31)


def export(target, source): return calculate(MAXIMUM, target, (source, 1), (source, 1), (0, 1), 1)


def shader(*instructions):  # up to 6
    fetches = sum(is_fetch << 2 * i for i, (is_fetch, _) in enumerate(instructions))
    run = [1 | len(instructions) << 12 | fetches << 16, 1 << 9 | 2 << 12, 0]  # run them, then end
    return run + [word for _, words in instructions for word in words]


# The place is corner * c1 + c0.
VERTEX_SHADER = shader(vertex_fetch(1, 0), vertex_fetch(2, 4), calculate(MULTIPLY_ADD, 62, (1, 1), (1, 0), (0, 0), 1), export(0, 2))
COLOUR_SHADER = shader(export(0, 0))
TEXTURE_SHADER = shader(texture_fetch(1, 0, 1), export(0, 1))


def load(kind, code): return [packet(0x2B, len(code) + 2), kind, len(code), *code]


def steps():
    """Where the triangle is, 256 steps from left to right and back."""
    return [(128 - abs(i - 128)) / 128 * 0.8 - 0.4 for i in range(256)]


def texel(u, v):
    red, green, blue = (u * 4, v * 4, 128) if (u >> 3 ^ v >> 3) & 1 else (32, 32, 64)
    return 0xFF000000 | red << 16 | green << 8 | blue


def build(width, height):
    """Returns the data, which words need an address added, where the moving number is, where the lists start and their length."""
    data = bytearray(LISTS + 2 * LIST_BYTES)
    for v in range(TEXTURE_SIZE):
        for u in range(TEXTURE_SIZE):
            struct.pack_into(">I", data, TEXTURE + 4 * (v * TEXTURE_SIZE + u), texel(u, v))
    down = height / 20 / TEXTURE_SIZE  # one texel is 20 x 20 points
    corners = [(-1, 1, 1, 1, 0, 0, 0, 0), (1, 1, 1, 1, 1, 0, 0, 0), (1, -1, 1, 1, 1, down, 0, 0),
               (-0.5, -0.6, 0.3, 1, 1, 0, 0, 1), (0, 0.7, 0.3, 1, 0, 1, 0, 1), (0.5, -0.6, 0.3, 1, 0, 0, 1, 1),
               (-0.9, -0.1, 0.6, 1, 1, 1, 0, 1), (0.9, -0.1, 0.6, 1, 1, 1, 0, 1), (0.9, -0.3, 0.6, 1, 1, 1, 0, 1), (-0.9, -0.3, 0.6, 1, 1, 1, 0, 1)]
    for i, corner in enumerate(corners):
        struct.pack_into(">8f", data, CORNERS + 32 * i, *corner)
    struct.pack_into(">6H", data, INDICES, *(YELLOW + i for i in (0, 1, 2, 0, 2, 3)))
    struct.pack_into(">6f", data, COPY_CORNERS, 0, 0, width, 0, width, height)

    fixes = {"own": [], "first": [], "second": []}
    move = None
    for which, target in enumerate(("first", "second")):
        words = []

        def address(kind, back):  # the word that was written "back" words ago holds an address
            fixes[kind].append(LISTS + which * LIST_BYTES + 4 * (len(words) - back))

        size = width | height << 16
        words += registers(0x2208, 4)  # colour and depth
        words += registers(0x2000, width, 0, 720)  # width; colour at tile 0; depth at tile 720, 24 + 8 bits
        words += registers(0x200E, 0, size)
        words += registers(0x2080, 0, 1 << 31, size)
        words += registers(0x2100, 0xFFFFFF, 0, 0)
        words += registers(0x2104, 0xF)
        words += registers(0x210F, *map(number, (width / 2, width / 2, -height / 2, height / 2, 1, 0)))
        words += registers(0x2180, 3 | 3 << 8 | 1 << 16 | 1 << 17, 1 << 2, 0xFFFFFFFF)
        words += registers(0x2201, 1 | 1 << 16, 7)  # no blending, no alpha test
        words += registers(0x2204, 1 << 19, 0, 0x43F)
        words += registers(0x2284, 0) + registers(0x2293, 0)
        words += registers(0x2301, 0, 1 | 2 << 1) + registers(0x2307, 255 << 12, 256 | 255 << 12) + registers(0x2312, 0xFFFFFFFF)
        words += fetch_constant(6, 2 | 2 << 10 | 2 << 13 | 2 << 16 | TEXTURE_SIZE // 32 << 22, TEXTURE | 6 | 2 << 6,
                                TEXTURE_SIZE - 1 | TEXTURE_SIZE - 1 << 13, SWIZZLE << 1 | 2 << 23, 0, 1 << 9)
        address("own", 5)
        words += fetch_constant(190, CORNERS | 3, 2 | len(corners) * 8 << 2)
        address("own", 2)
        words += load(0, VERTEX_SHADER)

        # The background is a rectangle, given by 3 corners. It also sets the depth to 1.
        words += load(1, TEXTURE_SHADER)
        words += registers(0x2200, 1 << 1 | 1 << 2 | 7 << 4)
        words += shader_constants(0, 0, 0, 0, 0, 1, 1, 1, 1)
        words += [packet(0x36, 1), 8 | 2 << 6 | 3 << 16]
        # The triangle.
        words += load(1, COLOUR_SHADER)
        words += registers(0x2200, 1 << 1 | 1 << 2 | 3 << 4)
        words += registers(0x2102, TRIANGLE)
        words += shader_constants(0, 0, 0, 0, 0)
        place = LISTS + which * LIST_BYTES + 4 * (len(words) - 4)
        assert which == 0 or place - LIST_BYTES == move
        move = move or place
        words += [packet(0x36, 1), 4 | 2 << 6 | 3 << 16]
        # The yellow bar, farther away, with a list of corner numbers.
        words += registers(0x2102, 0)
        words += shader_constants(0, 0, 0, 0, 0)
        words += [packet(0x22, 4), 0, 4 | 6 << 16, INDICES, 6 | 1 << 30]
        address("own", 2)
        # Copy the colours out of the EDRAM into the picture.
        words += registers(0x2208, 6)
        words += fetch_constant(0, COPY_CORNERS | 3, 2 | 6 << 2)
        address("own", 2)
        words += registers(0x2318, 1 << 20, 0, width | height << 16, 2 | 6 << 7 | 1 << 24)
        address(target, 3)
        words += [packet(0x36, 1), 8 | 2 << 6 | 3 << 16]
        assert 4 * len(words) <= LIST_BYTES
        struct.pack_into(f">{len(words)}I", data, LISTS + which * LIST_BYTES, *words)
    return bytes(data), fixes, move, LISTS, len(words)
