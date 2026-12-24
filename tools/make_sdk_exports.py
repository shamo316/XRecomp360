#!/usr/bin/env python3
"""Lists the console functions that one ReXGlue release exports, with what its source says about each.

Usage: python3 -I tools/make_sdk_exports.py ThirdParty/rexglue-sdk RecompStudio/SDKData/exports/0.15.0.json

State of an export:
  code      its definition calls a host function. That does not prove that the function is complete or correct.
  stub      it only logs that it was called.
  variable  a data export. The table says nothing about its value.
The category is RecompStudio's own grouping, made from the source file and the name.
"""
import json, re, subprocess, sys
from pathlib import Path

root, target = Path(sys.argv[1]), Path(sys.argv[2])
commit = subprocess.check_output(["git", "-C", str(root), "rev-parse", "HEAD"], text=True).strip()
version = subprocess.check_output(["git", "-C", str(root), "describe", "--tags", "--exact-match"], text=True).strip().lstrip("v")

STUBS = re.compile(r"^\s*REX_(?:EXPORT_STUB|EXPORT_STUB_RETURN|XBDM_BODY|XBDM_BODY_RETURN)\(\s*__imp__(\w+)", re.M)
CODE = re.compile(r"^\s*REX_(?:EXPORT|EXPORT_NO_STOP_CHECK|XAM_BODY)\(\s*__imp__(\w+)\s*,\s*([\w:]+)", re.M)
RAW = re.compile(r"^\s*REX_HOOK_RAW\(\s*__imp__(\w+)", re.M)

sources = {p.relative_to(root).as_posix(): p.read_text(errors="replace")
           for part in ("kernel", "xam", "xbdm") for p in sorted((root / "src" / part).rglob("*.cpp"))}
found, bodies = {}, {}
for path, text in sources.items():
    for name in STUBS.findall(text): found[name] = ("stub", path)
for path, text in sources.items():
    for name, function in CODE.findall(text): found[name] = ("code", path); bodies[name] = function.split("::")[-1]
    for name in RAW.findall(text): found[name] = ("code", path)

# A function whose whole body is the stub message is a stub too.
for name, function in bodies.items():
    text = sources[found[name][1]]
    match = re.search(r"\b" + re.escape(function) + r"\([^;{]*\)\s*\{(.*?)\n\}", text, re.S)
    if match:
        lines = [l.strip() for l in match[1].splitlines() if l.strip() and not l.strip().startswith("//")]
        if lines and re.match(r"REX_(KERNEL|XAM)_STUB\(", lines[0]) and all(l.startswith("return") for l in lines[1:]): found[name] = ("stub", found[name][1])

RULES = [
    ("audio", r"XAudio|XMA|XVoiced|Mic|XamVoice|Xamp|XMP|HalSetAudio|VdEnableWMAPro|XamPlayback"),
    ("input", r"XInput|Hid|XamInput|XUsbcam|XamNui|Nui|XamEnableInactivity"),
    ("network", r"NetDll_|XNet|Xnp|Nic|Wifi|Etx|Curl|XHttp|XamNetwork|XamWeb|XOnline|Upnp|XamDownload|XamXlfs"),
    ("save", r"XamContent|XamWriteGamer|XamUserReadProfile|XamUserWriteProfile|XamPackage|Stfs|Svod"),
    ("gpuMemory", r"VdInitializeRingBuffer|VdEnableRingBufferRPtrWriteBack|Vd(Get|Set|Query)SystemCommandBuffer|Vd\w*EDRAM|MmAllocatePhysicalMemory|MmFreePhysicalMemory|MmGetPhysicalAddress|MmPersistPhysical|MmSplitPhysical"),
    ("timing", r"Ke(Query|Set)?(SystemTime|InterruptTime|PerformanceFrequency)|KeTimeStamp|KeStall|KeDelayExecution|\w*Timer(?!ObjectType)\w*|NtSetSystemTime|RtlTime|Ex\w*Alarm|XamGetSystemTime|GetTickCount|GetSystemTime|GetLocalTime"),
    ("graphics", r"Vd|D3DDevice|Vgc|XGetVideo|Xam\w*(Texture|Tile|Png|Display)|Ani"),
    ("threads", r"(Ke|Nt|Ex|Kf|Ki)\w*(Thread|Event|Semaphore|Mutant|SpinLock|Irql|Wait|Apc|Dpc|Queue|CriticalRegion|ReadWriteLock|Yield|Tls|Process|IoCompletion|Priority|Interrupt|Fiber)\w*|Rtl\w*CriticalSection\w*|Interlocked|XamTask|CreateThread|CreateEvent|CreateMutex|SetEvent|ResetEvent|WaitFor|ResumeThread|Sleep|InterlockedFlush"),
    ("filesystem", r"Nt\w*File\w*|Nt\w*Directory\w*|Nt\w*SymbolicLink\w*|Io[A-Z]|NtDeviceIo|Fsc|Sata|Mtpd|FileTime|GetFile|FindFirst|FindNext|ReadFile|WriteFile|CreateFile|CreateDirectory|SetFile|CopyFile|DeleteFile|MoveFile|OpenFile|XFile|HalOpenCloseODD"),
    ("memory", r"Mm|\w*VirtualMemory|Ex\w*Pool\w*|XMem|XamAlloc|XamFree|NtAllocate|NtFree|Local(Alloc|Free)|Rtl(Fill|Zero|Copy|Move)Memory"),
]
def category(library, name):
    for title, rule in RULES:
        if re.match(rule, name): return title
    return "xam" if library == "xam" else "kernel"

libraries, missing = {}, []
for library in ("xboxkrnl", "xam", "xbdm"):
    rows = []
    for ordinal, name, kind in re.findall(rf"^REX_EXPORT\({library},\s*0x([0-9A-Fa-f]+),\s*(\w+),\s*(kFunction|kVariable)\)", (root / f"src/kernel/{library}/export_table.inc").read_text(), re.M):
        state, path = ("variable", None) if kind == "kVariable" else found.get(name, (None, None))
        if state is None: missing.append(name); state = "unknown"
        rows.append([int(ordinal, 16), name, state, category(library, name), path])
    libraries[library] = rows
target.write_text(json.dumps({
    "sdk_version": version, "sdk_commit": commit,
    "source": "Export tables and definitions in src/kernel, src/xam and src/xbdm of https://github.com/rexglue/rexglue-sdk. BSD 3-Clause, Copyright (c) 2026 Tom Clay, with parts from Xenia, Copyright (c) 2022 Ben Vanik and Xenia project contributors.",
    "libraries": libraries,
}, indent=0, separators=(",", ":")).replace("[\n", "[").replace(",\n\"", ",\"") + "\n")
from collections import Counter
for library, rows in libraries.items(): print(library, len(rows), dict(Counter(r[2] for r in rows)), dict(Counter(r[3] for r in rows)))
print("no definition found:", missing)
