"""Changes the parts of a ReXGlue manifest that XRecomp360 manages (RexManifestEditor, ProjectFiles and FunctionTables of the Mac app, for one release)."""
import os, re

from base import AppError, hexa

MARK = "  # placed by XRecomp360"


def quoted(text):
    return '"' + "".join("\\" + c if c in '"\\' else f"\\u{ord(c):04X}" if ord(c) < 32 or ord(c) == 127 else c for c in text) + '"'


def unusual(reason):
    return AppError("The manifest could not be changed", f"{reason} XRecomp360 left it as it is.", "This is a problem of XRecomp360. Send the problem report.")


class Part:
    """A header and the lines below it. The first part has no header."""

    def __init__(self, header, lines):
        self.header, self.lines = header, lines

    def value(self, key):
        for line in self.lines:
            name, sep, value = line.partition("=")
            if sep and name.strip() == key:
                return value.strip()
        return None

    def add(self, line):
        last = max((i for i, text in enumerate(self.lines) if text.strip()), default=0)
        self.lines.insert(last + 1, line)

    def set(self, key, value):
        for i, line in enumerate(self.lines):
            if line.partition("=")[0].strip() == key and "=" in line:
                self.lines[i] = f"{key} = {value}"
                return
        raise unusual(f"It has no line for {key}.")

    def include(self, path):
        entry, value = quoted(path), self.value("includes")
        if value is None:
            self.add(f"includes = [{entry}]")
        elif entry not in value:
            if not (value.startswith("[") and value.endswith("]")):
                raise unusual("Its includes are not on one line.")
            inner = value[1:-1].strip().rstrip(",")
            self.set("includes", f"[{inner + ', ' if inner else ''}{entry}]")

    def place(self, table):
        """A place that somebody else wrote stays."""
        self.lines = [line for line in self.lines if not (line.startswith("function_table_base") and line.endswith(MARK))]
        if table is not None and self.value("function_table_base") is None:
            self.add(f"function_table_base = {hexa(table)}{MARK}")


def parts(text):
    result = [Part(None, [])]
    for line in text.split("\n"):
        short = line.strip()
        if '"""' in short or "'''" in short:
            raise unusual("It has a text of several lines.")
        if short.startswith("[") and "]" in short and not short.endswith(","):
            result.append(Part(short.split("#")[0].strip(), [line]))
        else:
            result[-1].lines.append(line)
    return result


def update(text, root, modules, tables):
    """`modules` starts with the main executable: {name, guest, file, include}. `tables` has free places by module name."""
    found = parts(text)

    def one(header):
        for part in found:
            if part.header == header:
                return part
        raise unusual(f"It has no {header} table.")
    one("[project]").set("game_root", quoted(root))
    main = one("[entrypoint]")
    main.set("file_path", quoted(modules[0]["file"]))
    if modules[0]["include"]:
        main.include(modules[0]["include"])
    if len(modules) > 1 or "function_table_base" in text:
        main.place(tables.get(modules[0]["name"]))
    # The DLL files of the game that the project has now, and no others.
    kept, skips = [], False
    guests = {quoted(m["guest"]) for m in modules[1:]}
    for part in found:
        if part.header == "[[modules]]":
            skips = part.value("guest_path") not in guests
        elif not (part.header or "").startswith(("[modules.", "[[modules.")):
            skips = False
        if not skips:
            kept.append(part)
    for m in modules[1:]:
        part = next((p for p in kept if p.header == "[[modules]]" and p.value("guest_path") == quoted(m["guest"])), None)
        if part is None:
            part = Part("[[modules]]", ["", "[[modules]]", f"file_path = {quoted(m['file'])}", f"guest_path = {quoted(m['guest'])}", f"out_directory_path = {quoted('generated/' + m['name'])}", "includes = []"])
            kept.append(part)
        part.set("file_path", quoted(m["file"]))
        if m["include"]:
            part.include(m["include"])
        part.place(tables.get(m["name"]))
    return "\n".join(line for part in kept for line in part.lines).strip("\n") + "\n"


def config(hints, fibers, jumps):
    """The `[functions]` table that ReXGlue includes, and the functions of the game that ReXGlue has its own versions of."""
    lines = ["# Written by XRecomp360. Changes here are overwritten.", ""]
    if jumps:
        lines += ["# The game leaves several functions at once with these, for example after an error in a picture. ReXGlue must know both."]
        lines += [f"{name}_address = {hexa(address)}" for name, address in sorted(jumps.items())] + [""]
    lines.append("[functions]")
    for hint in sorted(hints, key=lambda h: h["address"]):
        keys = ([f"name = {quoted(hint['name'])}"] if hint.get("name") else []) + ([f"size = 0x{hint['size']:X}"] if hint.get("size") else [])
        note = " ".join(re.split(r"[\x00-\x1f\x7f]+", hint.get("reason", ""))).strip()
        if note:
            lines.append(f"# {note}")
        lines.append(f"{hexa(hint['address'])} = {{{' ' + ', '.join(keys) if keys else ''} }}")
    if fibers:
        lines += ["", "# The game changes between fibers. Its own functions for that change the stack, which recompiled code cannot do.", "[shim]"]
        lines += [f"{name} = {hexa(address)}" for name, address in sorted(fibers.items())]
    return "\n".join(lines) + "\n"


def tables(modules):
    """ReXGlue puts a table for calls behind each executable in the game's memory. With DLL files another one can lie there, and this finds a free place."""
    end, start, unit = 0x90000000, 0x80000000, 0x10000
    images = [(m["info"]["load_address"], m["info"]["load_address"] + m["info"]["image_size"]) for m in modules]
    taken, homeless, result = [], [], {}

    def hits(low, high):
        return [a for a, b in images + taken if a < high and low < b]
    for m, (_, top) in zip(modules, images):
        code = [s for s in m["info"]["sections"] if s["executable"]]
        if not code:
            continue
        span = max(s["address"] + s["size"] for s in code) - min(s["address"] for s in code)
        size = ((span + unit) * 2 + unit - 1) // unit * unit
        if top % unit == 0 and top >= start and top + size <= end and not hits(top, top + size):
            taken.append((top, top + size))
        else:
            homeless.append((m["name"], size))
    for name, size in homeless:
        top = end
        while top >= start + size:
            hit = hits(top - size, top)
            if not hit:
                taken.append((top - size, top))
                result[name] = top - size
                break
            top = min(hit) // unit * unit
    return result


def path_of(folder, rex):
    own = os.path.join(folder, f"{rex}_manifest.toml")
    if os.path.isfile(own):
        return own
    names = [name for name in (os.listdir(folder) if os.path.isdir(folder) else []) if name.endswith("_manifest.toml")]
    return os.path.join(folder, names[0]) if len(names) == 1 else None
