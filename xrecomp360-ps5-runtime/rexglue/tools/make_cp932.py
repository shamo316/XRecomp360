# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes src/cp932_table_ps5.h from Python's own cp932 codec. usage: make_cp932.py > ../src/cp932_table_ps5.h"""
def decode(code):
    try:
        text = code.to_bytes(2, "big").decode("cp932")
    except UnicodeDecodeError:
        return 0
    return ord(text) if len(text) == 1 else 0
codes = [lead << 8 | trail for lead in (*range(0x81, 0xA0), *range(0xE0, 0xFD)) for trail in range(0x40, 0xFD)]
table = [decode(code) for code in codes]
first, preferred = {}, {}
for code, c in zip(codes, table):
    if c and first.setdefault(c, code) >> 8 in (0xED, 0xEE) and code >> 8 >= 0xFA:
        preferred[c] = code  # Windows writes the IBM characters with their later code
# Characters that are close to one in the code page. glibc's iconv, which ReXGlue uses on Linux, accepts them too.
preferred |= {0xA2: 0x8191, 0xA3: 0x8192, 0xA5: 0x5C, 0xAC: 0x81CA, 0x2014: 0x815C, 0x2016: 0x8161, 0x203E: 0x7E,
              0x2212: 0x817C, 0x301C: 0x8160}
preferred = sorted(preferred.items())
print("// SPDX-License-Identifier: GPL-3.0-or-later\n// Made by tools/make_cp932.py. Do not edit.\n#pragma once\n")
print("#include <utility>\n\n#include <rex/types.h>\n\nnamespace rex::string {\n")
print("/// First bytes 0x81 to 0x9F and 0xE0 to 0xFC, second bytes 0x40 to 0xFC. 0 is not a character.")
print("inline constexpr size_t kCP932Trails = 189;\ninline constexpr u16 kCP932[] = {")
for i in range(0, len(table), 21):
    print("    " + ",".join(f"0x{c:X}" if c else "0" for c in table[i:i + 21]) + ",")
print("};\n\n/// Characters that do not use the first code in the table, or are written as a similar one.")
print("inline constexpr std::pair<u16, u16> kCP932Preferred[] = {")
for i in range(0, len(preferred), 8):
    print("    " + " ".join(f"{{0x{c:X}, 0x{code:X}}}," for c, code in preferred[i:i + 8]))
print("};\n\n}  // namespace rex::string")
