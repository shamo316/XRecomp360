#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Writes the table by which app/update_module.c sees whether the console has every function: assembly for Clang, on stdout.
usage: imports.py <llvm-nm> <linked program or module> <names given to --wrap, separated by spaces>, or "imports.py none" for an empty table"""
import subprocess
import sys

START = """.section .data.rel.ro.update_imports,"aw",@progbits
.balign 16
.globl update_imports, update_imports_end
.hidden update_imports, update_imports_end
update_imports:"""
END = """update_imports_end:
.section .note.GNU-stack,"",@progbits"""


def used(nm, linked):
    """The names of the console's functions, in order."""
    quiet = {"creationflags": 0x08000000} if sys.platform == "win32" else {}
    text = subprocess.run([nm, "-D", "--undefined-only", linked], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, check=True, **quiet).stdout.decode()
    return sorted({line.split()[-1] for line in text.splitlines() if line.strip()})


def table(names, wrapped):
    # The linker gives a wrapped name to our own function. The console's has __real_ in front.
    lines = ['.section .rodata.update_names,"aS",@progbits', *(f'.Lname_{name}: .asciz "{name}"' for name in names), START]
    return "\n".join([*lines, *(f".quad .Lname_{name}, {'__real_' if name in wrapped else ''}{name}" for name in names), END]) + "\n"


if __name__ == "__main__":
    if sys.argv[1:] == ["none"]:
        sys.stdout.write(table([], []))
    elif len(sys.argv) == 4:
        sys.stdout.write(table(used(*sys.argv[1:3]), sys.argv[3].split()))
    else:
        sys.exit(__doc__)
