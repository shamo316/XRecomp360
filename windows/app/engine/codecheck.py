"""Looks for mistakes in generated code that ReXGlue does not report (FunctionImporter.check of the Mac app)."""
import multiprocessing, os, re

from base import AppError

DEFINE = re.compile(rb"^DEFINE_REX_FUNC\(([^)\n]*)\)", re.M)
LABEL = re.compile(rb"^loc_(\w+)", re.M)
JUMP = re.compile(rb"^(?!\t// |loc_).*?goto loc_(\w+)", re.M)
INSTRUCTION = re.compile(rb"^\t// (?!UNIMPLEMENTED: )", re.M)
UNKNOWN = re.compile(rb"^(?!\t// ).*REX_UNIMPLEMENTED\(", re.M)


def scan(path):
    """(name, has instructions, not translated, places it jumps to that are not in it) for each function of a file."""
    with open(path, "rb") as f:
        data = f.read()
    found = []
    for match in DEFINE.finditer(data):
        end = data.find(b"\n}", match.end())
        if end < 0:
            continue
        body = data[match.end():end + 1]
        jumps = set(JUMP.findall(body))
        missing = jumps - set(LABEL.findall(body)) if jumps else ()
        found.append((match[1].decode(), INSTRUCTION.search(body) is not None, b"REX_UNIMPLEMENTED(" in body and UNKNOWN.search(body) is not None, sorted(int(m, 16) for m in missing)))
    return found


def read_map(text):
    start = text.find("kPPCFuncMappings[] = {")
    end = text.find("{ 0, nullptr }", start)
    if start < 0 or end < 0:
        raise AppError("The function map could not be read", "The generated code has no complete kPPCFuncMappings table.", "Make the game again.")
    return {name: int(address, 16) for address, name in re.findall(r"\{\s*(0x[0-9A-Fa-f]+),\s*(\w+)\s*\}", text[start:end])}


class Check:
    def __init__(self, folder):
        names = os.listdir(folder) if os.path.isdir(folder) else []
        maps = [name for name in names if name.endswith("_init.cpp")]
        if len(maps) != 1 or "codegen.partition.json" not in names:
            raise AppError("There is no generated code yet", f"{folder} has no function map.", "Make the game again.")
        with open(os.path.join(folder, maps[0]), encoding="utf-8", errors="replace") as f:
            addresses = read_map(f.read())
        self.starts = sorted(address for name, address in addresses.items() if not name.startswith("__imp__"))
        files = [os.path.join(folder, name) for name in names if "_recomp." in name and name.endswith(".cpp")]
        with multiprocessing.get_context("spawn").Pool(min(max(1, (os.cpu_count() or 2) - 1), 8, max(1, len(files)))) as pool:
            bodies = [body for part in pool.imap_unordered(scan, files) for body in part]
        written = {body[0] for body in bodies}
        self.absent = {address for name, address in addresses.items() if not name.startswith("__imp__") and name not in written}
        self.empty, self.broken, self.untranslated = set(), [], 0
        for name, has_instructions, unknown, missing in bodies:
            self.untranslated += unknown
            address = addresses.get(name)
            if address is None:
                continue
            if not has_instructions:
                self.empty.add(address)
            if missing:
                self.broken.append((address, missing))
        self.broken.sort()
