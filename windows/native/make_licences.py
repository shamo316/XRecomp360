#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Collects the licence texts of the programs and libraries that package.sh puts into the Windows app, from the very versions that are used.
usage: make_licences.py <llvm-mingw> <prebuilt ReXGlue for the Mac> <PS5_Mesa> <parts made by make_parts.sh> <output folder>

The texts of Python and Pillow are in their own archives, and package.sh takes the one of WebView2 from its package."""
import re, shutil, sys
from pathlib import Path

mingw, rexglue, mesa, parts, out = map(Path, sys.argv[1:])
SOURCES = {".c", ".h", ".cpp", ".hpp", ".inl", ".py"}


def notices(files, title):
    """Every different notice at the start of these files, with the first file that has it. Many files have their own authors."""
    found = {}
    for file, name in files:
        text = file.read_text("utf-8", "replace")
        blocks = re.findall(r"/\*[\s\S]*?\*/|(?:^[ \t]*//.*\n)+|(?:^#(?!include|define|if|pragma).*\n)+", text, re.M)
        for block in blocks:
            if not re.search(r"copyright|SPDX-License|public domain", block, re.I):
                continue
            lines = [re.sub(r"^\s*(/\*+|\*+/|\*(?!/)|//+|#+)?\s?|\s*\*+/\s*$", "", line).rstrip() for line in block.splitlines()]
            words = "\n".join(lines).strip()
            found.setdefault(re.sub(r"\W+", " ", words).lower(), (name, words))
    if not found:
        sys.exit("No notice found for " + title)
    return title + "\n" + "".join(f"\n{'=' * 78}\nFirst found in {name}\n\n{words}\n" for name, words in found.values())


def save(name, text):
    file = out / name
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_bytes(text.replace("\n", "\r\n").encode())


def together(files):
    return "\n\n".join(f"{'=' * 20} {file.name} {'=' * 20}\n\n{file.read_text('utf-8', 'replace')}" for file in files)


if out.exists():
    shutil.rmtree(out)
save("LLVM.txt", (mingw / "LICENSE.TXT").read_text("utf-8"))  # clang, lld, libc++, libunwind and llvm-mingw have the same one
runtime = mingw / "x86_64-w64-mingw32/share/mingw32"
save("mingw-w64.txt", together([runtime / ("COPYING." + name + ".txt") for name in ("MinGW-w64", "MinGW-w64-runtime", "winpthreads")]))

# MoltenVK is only in the Mac app. The changes are in SDKData/sdk-patches and recompstudio-ps5-runtime.
for file in sorted((rexglue / "licenses").rglob("*")):
    name = file.relative_to(rexglue / "licenses")
    if file.is_file() and name.parts[0] not in ("MoltenVK", "changes.patch", "changes.txt"):
        save(f"ReXGlue/{name}" + ("" if name.suffix == ".txt" else ".txt"), file.read_text("utf-8", "replace"))
save("ReXGlue/rexglue-NOTICE.txt", (rexglue / "bin/rexglue-NOTICE.txt").read_text("utf-8"))

for file in sorted((mesa / "licenses").iterdir()):
    if file.is_file():
        save(f"PS5_Mesa/{file.name}.txt", file.read_text("utf-8", "replace"))
save("PS5_Mesa/license.txt", (mesa / "docs/license.rst").read_text("utf-8"))
files = [file for folder in ("src/amd", "src/c11", "src/compiler", "src/util", "src/vulkan", "include") for file in sorted((mesa / folder).rglob("*")) if file.suffix in SOURCES and file.is_file()]
save("PS5_Mesa/notices.txt", notices([(file, file.relative_to(mesa)) for file in files], "The notices in the source files of the graphics driver"))

headers = parts / "toolkit/target/include"
files = [headers / name for name in ("regex.h", "runetype.h", "stdlib.h", "time.h")]
save("FreeBSD.txt", notices([(file, file.name) for file in files], "The notices of the parts of the C library of ps5-payload-sdk that games use, from their headers. They are of FreeBSD.\nThe other headers have their notices in themselves."))
print(f"Ready: {out}, {sum(file.is_file() for file in out.rglob('*'))} files")
