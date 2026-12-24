"""Asks clang which SDK source files it accepts for the PS5 target. It reads and checks only: no
object files, no linking, nothing that could run on a console.

usage: ps5_syntax_check.py <static build folder> <SDK source> <SDK source to check> <payload SDK>

The headers are LLVM 20's libc++ and the FreeBSD headers of the PS5 payload SDK. The SDK has no PS5
platform yet, so __gnu_linux__ is defined and the Linux branches are checked.

Optional environment variables, for another compiler or a Mac:
  CLANG            compiler, clang++-20 by default
  CXX_HEADERS      folder of the libc++ headers
  BUILTIN_HEADERS  the compiler's own headers
  COMPDB           saved output of "ninja -t compdb". Paths in it must exist on this computer
"""
import collections
import json
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

build, sdk, checked, payload = sys.argv[1:5]
CXX_HEADERS = os.environ.get("CXX_HEADERS", "/usr/lib/llvm-20/include/c++/v1")
BUILTIN_HEADERS = os.environ.get("BUILTIN_HEADERS", "/usr/lib/llvm-20/lib/clang/20/include")
FLAGS = [os.environ.get("CLANG", "clang++-20")] + ("-target x86_64-sie-ps5 -fsyntax-only -nostdinc -nostdinc++ -std=c++23 "
         "-march=znver2 -femulated-tls -fexperimental-library -frtti -fexceptions -fno-char8_t -w "
         "-ferror-limit=0 -D__gnu_linux__").split() + [
             "-isystem", CXX_HEADERS, "-isystem", BUILTIN_HEADERS]


def check(command):
    words, kept = command["command"].split(), []
    for word, following in zip(words, words[1:] + [""]):
        if word.startswith(("-D", "-I")):
            kept.append(word.replace('\\"', '"').replace(sdk + "/", checked + "/"))
        elif word == "-isystem" and "/usr/include" not in following:
            kept += [word, following.replace(sdk + "/", checked + "/")]
    name = command["file"].removeprefix(sdk + "/")
    result = subprocess.run(
        FLAGS + ["-isystem", payload + "/include/freebsd"] + kept + [f"{checked}/{name}"],
        capture_output=True, text=True, cwd=command["directory"])
    return name, [line for line in result.stderr.splitlines() if "error:" in line]


if "COMPDB" in os.environ:
    with open(os.environ["COMPDB"]) as saved:
        database = json.load(saved)
else:
    database = json.loads(subprocess.run(["ninja", "-C", build, "-t", "compdb"],
                                         capture_output=True, text=True, check=True).stdout)
# src/codegen and src/rexglue are the recompiler, which runs on the computer.
files = {c["file"]: c for c in database
         if c["file"].startswith(sdk + "/src/") and c["file"].endswith((".cpp", ".c"))
         and not c["file"].startswith((sdk + "/src/codegen/", sdk + "/src/rexglue/"))}
with ThreadPoolExecutor() as pool:
    results = list(pool.map(check, files.values()))
failed = [(name, errors) for name, errors in results if errors]
print(f"{len(results) - len(failed)} of {len(results)} files accepted")
for name, errors in sorted(failed):
    print(f"\n{name}: {len(errors)} errors")
    kinds = collections.Counter(re.sub(r"^.*?error: ", "", e) for e in errors)
    for text, count in kinds.most_common(12):
        print(f"  {count:3} {text[:130]}")
