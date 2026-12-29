"""Looks for mistakes in generated code that ReXGlue does not report (FunctionImporter.check of the Mac app)."""
import concurrent.futures, json, os, re, subprocess, sys

from base import OWN_GROUP, AppError

DEFINE = re.compile(rb"^DEFINE_REX_FUNC\(([^)\n]*)\)", re.M)
LABEL = re.compile(rb"^loc_(\w+)", re.M)
JUMP = re.compile(rb"^(?!\t// |loc_).*?goto loc_(\w+)", re.M)
INSTRUCTION = re.compile(rb"^\t// (?!UNIMPLEMENTED: )", re.M)
UNKNOWN = re.compile(rb"^(?!\t// ).*REX_UNIMPLEMENTED\((?:[^\"\n]*\"([^\"\n]*)\")?", re.M)
LOST = re.compile(rb"^(?!\t// ).*(?:REXCPU_FATAL\(\"Unresolved (?:call|branch) | outside function \*/)", re.M)

# Where such a branch leads. A little further ahead it is the last part of the function, behind the game's code for errors.
AHEAD = re.compile(rb"^(?!\t// ).*REXCPU_FATAL\(\"Unresolved (?:call|branch) from 0x([0-9A-F]+) to 0x([0-9A-F]+)", re.M)


def scan(path):
    """(name, has instructions, names of the instructions without a translation, has a branch to a place without code, places it jumps to that are not in it,
    places a little further ahead without code that it branches to) for each function of a file."""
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
        found.append((match[1].decode(), INSTRUCTION.search(body) is not None, sorted({m.decode("ascii", "replace") for m in UNKNOWN.findall(body)}) if b"REX_UNIMPLEMENTED(" in body else [],
                      (b"REXCPU_FATAL(" in body or b" outside function */" in body) and LOST.search(body) is not None, sorted(int(m, 16) for m in missing),
                      sorted({int(to, 16) for start, to in AHEAD.findall(body) if 0 < int(to, 16) - int(start, 16) <= 0x1000}) if b"REXCPU_FATAL(" in body else []))
    return found


def files_of(folder):
    """The files with functions, the largest first, so that each helper gets about as much."""
    files = [entry for entry in os.scandir(folder) if "_recomp." in entry.name and entry.name.endswith(".cpp")]
    return [entry.path for entry in sorted(files, key=lambda entry: (-entry.stat().st_size, entry.name))]


def scan_all(folder):
    """Reads the files with several processes of this program. Each one gets its own input and output: a process that Windows gives those of the app
    can wait forever, because the app itself always waits for its input there."""
    count = min(max(1, (os.cpu_count() or 2) - 1), 8, max(1, len(files_of(folder))))

    def part(i):
        done = subprocess.run([sys.executable, "-X", "utf8", os.path.abspath(__file__), folder, str(i), str(count)], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **OWN_GROUP)
        if done.returncode:
            raise AppError("The generated code could not be checked", f"A helper program ended with code {done.returncode}.", "Try again. If it happens again, save a problem report.", done.stderr.decode("utf-8", "replace")[-3000:])
        return json.loads(done.stdout)
    with concurrent.futures.ThreadPoolExecutor(count) as pool:
        return [body for bodies in pool.map(part, range(count)) for body in bodies]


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
        bodies = scan_all(folder)
        written = {body[0] for body in bodies}
        self.absent = {address for name, address in addresses.items() if not name.startswith("__imp__") and name not in written}
        self.empty, self.broken, self.untranslated, self.unknown, self.lost = set(), [], 0, set(), []
        self.cut_short = []
        for name, has_instructions, unknown, is_lost, missing, ahead in bodies:
            self.untranslated += bool(unknown)
            self.unknown.update(unknown)
            address = addresses.get(name)
            if address is None:
                continue
            if is_lost:
                self.lost.append(address)
            if ahead:
                self.cut_short.append((address, ahead))
            if not has_instructions:
                self.empty.add(address)
            if missing:
                self.broken.append((address, missing))
        self.broken.sort()
        self.lost.sort()
        self.cut_short.sort()


if __name__ == "__main__":
    json.dump([body for path in files_of(sys.argv[1])[int(sys.argv[2])::int(sys.argv[3])] for body in scan(path)], sys.stdout)
