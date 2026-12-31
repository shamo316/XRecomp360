"""Takes a project from its game to a .pkg (AutomaticPackager, Recompiler and PS5Builder of the Mac app). It repairs what it knows how to repair and checks
that each repair worked. Anything else ends it with the reason. It never forces code that ReXGlue calls wrong."""
import binascii, hashlib, json, os, re, shutil, sys, time

import disc, gameupdates, gameversion, manifest, tile
from base import APP, DATA, NATIVE, SDK_VERSION, STATE, TOOLS, AppError, Cancelled, Job, capture, hexa, memory, read_json, remove, rename, run, size_text, stamp, tree_size, version, write_json
from codecheck import Check

STEPS = [("read", "Look at the game"), ("generate", "Generate and repair the code"), ("unpack", "Unpack the game files"), ("build", "Build the PS5 program"), ("package", "Make and check the .pkg")]
UPDATE_STEPS = [STEPS[0], STEPS[1], STEPS[3], ("update", "Make and check the update")]
MOST_ROUNDS = 25
OWN = "Found by XRecomp360"
POINTER_REASON = f"{OWN}: a pointer leads to it"
POINTER_NOTE = "that only a pointer leads to"
LAST_PART_REASON = f"{OWN}: its last part begins at "
LAST_PART_NOTE = "before the last part"
GB = 1 << 30
COPYING = "Copying the .pkg to its folder" if NATIVE else "Copying the .pkg to Windows"
REXGLUE = os.environ.get("XR_REXGLUE", f"{TOOLS}/host/rexglue" + (".exe" if NATIVE else ""))
XEXINFO = os.environ.get("XR_XEXINFO", f"{TOOLS}/host/xexinfo" + (".exe" if NATIVE else ""))


def count(n, word):
    return f"{n} {word}{'' if n == 1 else 's'}"


def listed(items):
    items = list(items)
    return ", ".join(items[:4]) + (f" and {len(items) - 4} more" if len(items) > 4 else "")


# Reading a game

def xexinfo(job, *arguments):
    code, out, problem = capture([XEXINFO, *arguments], job)
    if code:
        raise AppError("The game could not be read", problem or f"The helper ended with code {code}.", "Check that the file is a complete Xbox 360 game.")
    try:
        return json.loads(out)
    except ValueError as error:
        raise AppError("The answer of the helper could not be read", str(error), "This is a problem of XRecomp360. Send the problem report.")


def read_info(job, source, path="default.xex"):
    return xexinfo(job, "read", source, path)


def card(job, source, path="default.xex"):
    """The name and pictures that the game carries. No step depends on them."""
    try:
        found = xexinfo(job, "card", source, path)
        title = found.get("title") and disc.tidied(binascii.unhexlify(found["title"]).decode("utf-8", "replace"))
        return {"title": title, "icon": found.get("icon") and binascii.unhexlify("".join(found["icon"])), "picture": found.get("picture") and binascii.unhexlify("".join(found["picture"]))}
    except (AppError, ValueError):
        return {"title": None, "icon": None, "picture": None}


def missing_source(project):
    """What a finished game would need to be made again but is not there or was changed: "disc image" or "add-on". None when all of it is there."""
    job, p = Job(), project
    try:
        for i, d in enumerate(p.discs):
            if disc.detect(d["path"]) == "image":
                disc.check_image(d["path"])
            now = disc.disc_of(d["path"], read_info(job, d["path"]))
            if now["game"] != d["game"] or (now["program"] != d["program"] if i == 0 else now["number"] != d["number"]):
                return "disc image"
    except (AppError, OSError):
        return "disc image"
    try:
        return None if all(disc.read_add_on(one["path"]) == one for one in p.add_ons) else "add-on"
    except (AppError, OSError):
        return "add-on"


class Packager:
    def __init__(self, project, job, event, output, ask_free=None):
        """`event(kind, value)` gets step, note, activity and line. `output` is the folder for the finished package. `ask_free` tells the free bytes of the disk."""
        self.project, self.job, self.event, self.output = project, job, event, output
        self.is_update, self.program = False, None  # the program that is being made, see gameupdates.py
        self.free = ask_free or (lambda: shutil.disk_usage(STATE).free)
        os.makedirs(project.logs, exist_ok=True)
        self.log_path = os.path.join(project.logs, f"{stamp()}.log")
        self.log = open(self.log_path, "w", encoding="utf-8")

    def note(self, kind, text):
        self.log.write(f"[{kind}] {text}\n")
        self.event("note", {"kind": kind, "text": text})

    def step(self, name):
        self.job.check()
        self.log.write(f"=== {time.strftime('%H:%M:%S')} {dict(STEPS + UPDATE_STEPS)[name]}\n")
        self.event("step", name)

    def tool(self, command, line=None, cwd=None, env=None):
        def seen(text):
            self.event("line", text)
            if line:
                line(text)
        return run(command, self.job, seen, cwd, env, self.log)

    def make(self, is_update=False):
        """Gives back the finished .pkg, or with `is_update` the folder of a new small update for the last one."""
        p, self.is_update = self.project, is_update
        self.log.write(f"XRecomp360 for Windows {version()}, {p.name}, {p.app_id}, title {p.title_id}{', small update' if is_update else ''}\n")
        try:
            self.step("read")
            self.read()
            self.step("generate")
            self.generate()
            if is_update:
                self.step("build")
                self.build()
                self.step("update")
                return self.finish_update()
            self.step("unpack")
            self.unpack()
            self.step("build")
            self.build()
            self.step("package")
            return self.package()
        except AppError as error:
            self.log.write(f"[error] {error.title}. {error.explanation} {error.suggestion}\n{error.details}\n")
            raise
        except Cancelled:
            self.log.write("[cancelled]\n")
            raise
        finally:
            self.log.close()

    # The game

    def read(self):
        p = self.project
        remove(self.add_on_folder)  # copies that a stop in the middle left
        add_ons = [] if self.is_update else self.checked_add_ons()
        discs = p.discs[:1] if self.is_update else p.discs  # the program comes from the first one
        for i, d in enumerate(discs):
            kind = disc.detect(d["path"])
            if kind == "image":
                warning = disc.image_warning(d["path"])
                if warning:
                    self.note("warning", warning)
            elif kind == "package" and i:
                raise AppError("The other discs must be disc images or folders", os.path.basename(d["path"]), "Choose the .iso of each disc.")
        self.need_space()
        source, infos = p.discs[0]["path"], []
        for i, d in enumerate(discs):
            info = read_info(self.job, d["path"])
            now = disc.disc_of(d["path"], info)
            if i == 0:
                infos.append(info)
                if (now["game"], now["program"]) != (d["game"], d["program"]):
                    raise AppError("The file holds another game now", f"“{os.path.basename(source)}” is not the game that this project was made for.", "Remove it from the list and choose it again.")
            elif (now["game"], now["number"]) != (d["game"], d["number"]):
                raise AppError(f"Disc {d['number']} is another disc now", f"“{os.path.basename(d['path'])}” is not disc {d['number']} of this game anymore.", "Choose all discs of the game together again.")
        if add_ons:
            self.note("info", f"With {count(len(add_ons), 'add-on')}: {listed(one['name'] for one in add_ons)}.")
        for one in add_ons:
            programs = disc.add_on_programs(one["path"])
            if programs:
                self.note("warning", f"The add-on “{one['name']}” holds program code ({listed(programs)}), which the app does not translate. It will probably not work, and the game may stop when it starts it.")
        self.program = gameupdates.next_program(p.app_id, infos[0])
        if self.is_update:
            gameupdates.require(p, self.program)
        else:
            self.disc_warnings(infos[0])
        self.find_modules(infos[0])
        if self.is_update:
            gameupdates.require(p, self.program, self.checksums())  # before the long part
        self.known_fixes(infos[0])

    def need_space(self):
        """The unpacked game, the packer's copy of it and the package are there at the same time, and 6 GB are for the build."""
        if self.is_update:
            if (free := self.free()) is not None and free < 6 * GB:
                raise AppError("There is not enough free space", f"Making an update needs up to {size_text(6 * GB)} for a while, and {size_text(free)} are free.", "Free some space on this drive, then try again.")
            return
        size, unpacked = sum(tree_size(d["path"]) for d in self.project.discs), self.is_unpacked()
        needed, free = (2 if unpacked else 3) * size + 3 * sum(one["size"] for one in self.project.add_ons) + 6 * GB, self.free()
        if free is not None and free < needed:
            raise AppError("There is not enough free space", f"Making this package needs up to {size_text(needed)} for a while, and {size_text(free)} are free. Most of it is free again afterwards.", "Free some space on the drive with XRecomp360 and try again.")

    # Add-ons (DLC). The PS5 program looks for them in addons, next to game.

    @property
    def add_on_folder(self):
        return os.path.join(self.project.app, "addons")

    def checked_add_ons(self):
        """The add-ons as they are now. A package is never made without one that somebody chose, because a save can need it."""
        p, now = self.project, []
        for old in p.add_ons:
            one = disc.read_add_on(old["path"]) if os.path.isfile(old["path"]) else None
            if not one:
                raise AppError(f"The add-on “{old['name']}” is missing", f"It is no longer at {old['path']}.", "Connect the drive with it, or choose the game again and remove the add-on from it.")
            if p.title_id and one["title_id"] != p.title_id.upper():
                raise AppError(f"“{one['name']}” belongs to another game", f"It is for the title {one['title_id']}, and this game is {p.title_id}.", "Choose the game again and remove the add-on from it.")
            now.append(one)
        if now != p.add_ons:
            p.data["add_ons"] = now
            p.save()
        return now

    def place_add_ons(self):
        """Copies the add-ons next to the game as they are. The copies are only there while a package is made."""
        remove(self.add_on_folder)
        add_ons = self.checked_add_ons()
        if not add_ons:
            return
        done, total = 0, sum(one["size"] for one in add_ons)
        try:
            os.makedirs(self.add_on_folder)
            for one in add_ons:
                target = os.path.join(self.add_on_folder, os.path.basename(one["path"]))
                with open(one["path"], "rb") as source, open(target, "wb") as copy:
                    while block := source.read(16 << 20):
                        self.job.check()
                        copy.write(block)
                        done += len(block)
                        self.event("activity", {"text": "Copying the add-ons", "done": done >> 20, "all": max(1, total >> 20)})
                if os.path.getsize(target) != one["size"]:
                    raise OSError(f"{os.path.basename(target)} changed while it was copied")
        except OSError as error:
            if error.errno == 28:
                raise
            raise AppError("The add-ons could not be copied", str(error), "Check that the drive with them is connected, then try again.")

    def disc_warnings(self, info):
        discs = self.project.discs
        first = discs[0]
        if first["count"] < 2:
            return
        missing = disc.missing_discs(discs)
        if missing:
            self.note("warning", f"The game has {first['count']} discs, and this .pkg is made without disc {listed(map(str, missing))}. The game stops when it asks for a disc that is missing.")
        others = [str(d["number"]) for d in discs[1:] if d["program"] != first["program"]]
        if others:
            self.note("warning", f"Disc {listed(others)} holds another program than disc {first['number']}. The .pkg runs the program of disc {first['number']} and takes only files from the others.")
        if len(discs) > 1 and not any(f["name"] == "XamSwapDisc" for library in info["imports"] for f in library["functions"]):
            self.note("warning", "The game has no call that changes the disc, so it may never use the others.")

    def find_modules(self, info):
        """The main executable and every DLL file of the game, because a game can load one by a name that nothing else shows."""
        p = self.project
        source, modules, programs, unreadable = p.discs[0]["path"], [{"name": "default", "guest": None, "path": "default.xex", "info": info}], [], []
        before = {m["path"]: m["name"] for m in p.modules}
        for entry in sorted(xexinfo(self.job, "list", source)["executables"], key=lambda e: e["path"]):
            path = entry["path"]
            if path.lower() == "default.xex" or path.startswith("$"):  # $SystemUpdate belongs to the console
                continue
            try:
                other = read_info(self.job, source, path)
            except AppError:
                unreadable.append(path)
                continue
            if not other["is_dll"]:
                programs.append(path)
                continue
            name = re.sub(r"[^a-z0-9]", "_", os.path.splitext(os.path.basename(path))[0].lower())
            if not name[:1].isalpha():
                name = "module_" + name
            if name == "default":
                name = "default_dll"
            taken, plain, n = {m["name"] for m in modules}, name, 2
            while name in taken:
                name, n = f"{plain}_{n}", n + 1
            modules.append({"name": before.get(path, name), "guest": "game:\\" + path.replace("/", "\\"), "path": path, "info": other})
        self.modules = modules
        p.data["modules"] = [{"name": m["name"], "path": m["path"]} for m in modules]
        p.save()
        if len(modules) > 1:
            self.note("info", f"The game has {count(len(modules) - 1, 'DLL file')}: {listed(m['path'] for m in modules[1:])}.")
        present = {os.path.splitext(os.path.basename(m["path"]))[0].lower() for m in modules[1:]}
        for i, m in enumerate(modules):
            missing = [lib["library"] for lib in m["info"]["imports"] if not lib["is_kernel"] and os.path.splitext(lib["library"].replace("\\", "/").split("/")[-1])[0].lower() not in present]
            if missing and i == 0:
                raise AppError("A part of the game is missing", f"The game cannot start without {listed(missing)}. It belongs on the game's disc, next to default.xex, and is not in the files you chose.",
                               "Your copy of the game is probably not complete. Make the disc image again from your own disc. Do not download single DLL files.")
            if missing:
                self.note("warning", f"{m['path']} needs {listed(missing)}, which is not in the game's files. The game stops if it uses that part.")
        if programs:
            self.note("warning", f"The game has more programs: {listed(programs)}. The PS5 version holds default.xex and its DLL files, so the game stops if it starts one of them.")
        if unreadable:
            self.note("warning", f"These program files could not be read and are left out: {listed(unreadable)}.")
        unknown = {(lib["library"], f["ordinal"]) for m in modules for lib in m["info"]["imports"] if lib["is_kernel"] for f in lib["functions"] if not f["exported_by_sdk"]}
        if unknown:
            self.note("warning", f"ReXGlue lacks {len(unknown)} of the console functions that this game names.")

    def known_fixes(self, info):
        """Fixes for exactly this game (SDKData/profiles), and settings from the list of known problems."""
        p, folder = self.project, os.path.join(DATA, "profiles")
        self.hooks = []
        for name in sorted(os.listdir(folder)):
            profile = read_json(os.path.join(folder, name)) if name.endswith(".json") else None
            if not profile:
                continue
            game = profile["game"]
            digest = (game.get("section_digest") or "").lower()
            if game["executable_sha256"].lower() != info["sha256"].lower() and not (digest and digest == (info.get("section_digest") or "").lower()):
                continue
            if SDK_VERSION in profile["tested_with_sdk"] and profile["functions"] and profile["name"] not in p.profiles:
                known = p.hints("default")
                new = [{"address": int(f["address"], 16), "name": f.get("name"), "size": f.get("size"), "reason": f"{f['reason']} (profile {profile['name']})"} for f in profile["functions"]]
                new = [hint for hint in new if str(hint["address"]) not in known]
                p.add_hints("default", new)
                p.profiles.append(profile["name"])
                p.save()
                if new:
                    self.note("fixed", f"Used {len(new)} known function hints for this exact game.")
            self.hooks += [hook for hook in profile.get("hooks") or [] if SDK_VERSION in hook["tested_with_sdk"]]
        actions = {
            "first_page": (("runtime.protect_zero", "false"), "fixed", "This game is known to touch the first 64 KB of memory, so that is allowed."),
            "fetch_constants": (("gpu.xenos.allow_invalid_fetch_constants", "true"), "fixed", "This game is known to send incomplete graphics commands, so they are accepted."),
            "needs_kinect": (None, "warning", "This game is reported to need Kinect. The PS5 version has none, so it may not be playable."),
            "install_to_disk": (None, "warning", "This game is reported to want an installation on the hard disk. The PS5 version cannot do that yet, so the game may stop."),
        }
        games = (read_json(os.path.join(DATA, "known-problems.json")) or {}).get("games", {})
        for problem in games.get((info.get("title_id") or "").upper(), {}).get("problems", []):
            setting, kind, text = actions.get(problem, (None, None, None))
            if setting:
                # A value that is there was chosen before.
                if setting[0] in p.settings:
                    continue
                p.set(*setting)
            if kind:
                self.note(kind, text)

    # Code

    def place(self, module):
        """Where ReXGlue finds a file of the game: a path in the image, or the file itself."""
        source = self.project.discs[0]["path"]
        return os.path.join(source, module["path"]) if os.path.isdir(source) else module["path"]

    def create_files(self):
        p = self.project
        if not manifest.path_of(p.rex, p.rex_name):
            os.makedirs(p.rex, exist_ok=True)
            code, tail = self.tool([REXGLUE, "init", "--project-name", p.rex_name, "--project-root", p.rex], cwd=p.rex)
            if code or not manifest.path_of(p.rex, p.rex_name):
                raise self.failed("The project files could not be made", tail)
        hooks_file = os.path.join(p.rex, "src", f"{p.rex_name}_hooks.cpp")
        for hook in self.hooks:
            with open(hooks_file, encoding="utf-8") as f:
                text = f.read()
            if any(name in text for name in hook["functions"]):
                continue
            with open(os.path.join(DATA, "profiles", hook["file"]), encoding="utf-8") as f:
                text = text.strip("\n") + "\n\n" + f.read().strip("\n") + "\n"
            with open(hooks_file, "w", encoding="utf-8") as f:
                f.write(text)
            self.note("fixed", f"Added a known fix for this exact game: {hook['title']}. {hook['reason']}.")

    def write_manifest(self):
        p, modules = self.project, []
        os.makedirs(os.path.join(p.rex, "config"), exist_ok=True)
        for m in self.modules:
            hints, fibers, jumps = list(p.hints(m["name"]).values()), m["info"].get("fiber_functions") or {}, m["info"].get("jump_functions") or {}
            include, file = f"config/{m['name']}.toml", os.path.join(p.rex, "config", f"{m['name']}.toml")
            if hints or fibers or jumps or os.path.exists(file):
                write_if_new(file, manifest.config(hints, fibers, jumps))
            else:
                include = None
            modules.append({"name": m["name"], "guest": m["guest"], "file": self.place(m), "include": include})
        path = manifest.path_of(p.rex, p.rex_name)
        with open(path, encoding="utf-8") as f:
            text = f.read()
        write_if_new(path, manifest.update(text, p.discs[0]["path"], modules, manifest.tables(self.modules) if len(modules) > 1 else {}))
        return path

    def run_codegen(self):
        """Returns the errors by executable, or None when ReXGlue wrote the code."""
        path = self.write_manifest()
        state = {"in": False, "category": None, "binary": None, "first": None, "image": None, "before": ""}
        errors, failed = [], []

        def line(text):
            if m := re.fullmatch(r"  phase  (.+): (.+)", text):
                self.event("activity", {"text": f"{m[1]}: {m[2]}"})
                state["binary"] = m[1]
                state["first"] = state["first"] or m[1]
            elif m := re.fullmatch(r"  start  (.+)", text):
                self.event("activity", {"text": m[1]})
            elif text.startswith("Failed: "):
                failed.append(text[8:])
            elif text == "=== ANALYSIS ERRORS ===":
                state["in"] = True
            elif state["in"] and re.fullmatch(r"Total: \d+ errors", text):
                state["in"] = False
            elif state["in"] and (m := re.fullmatch(r"(\w+) \(\d+\):", text)):
                state["category"] = m[1]
            elif state["in"] and (m := re.fullmatch(r"  (0x[0-9A-F]{8})(?: from (0x[0-9A-F]{8}))?: (.+)", text)):
                main = state["binary"] == (state["image"] or state["first"])
                errors.append({"file": None if main else state["binary"], "address": int(m[1], 16), "from": m[2], "text": m[3], "category": state["category"]})
            elif text.startswith("  Title ID:") and state["image"] is None:
                state["image"] = state["before"].strip()
            if text.strip():
                state["before"] = text
        code, tail = self.tool([REXGLUE, "codegen", os.path.basename(path)], line, cwd=self.project.rex)
        if code == 0:
            return None
        if not errors:
            raise self.failed("“Generate code” failed", failed or tail)
        return errors

    def generate(self):
        self.create_files()
        p, repairs, not_code, use = self.project, [], {}, {"pointers": True}

        def where(m):
            return f" in {m['path']}" if m["guest"] else ""

        def drop_pointers():
            """A pointer is only a sign of a function, and so is a branch to a last part. When the code does not work out with these hints, it is made without them."""
            found = False
            for m in self.modules:
                wrong = [h["address"] for h in p.hints(m["name"]).values() if h["reason"] == POINTER_REASON or h["reason"].startswith(LAST_PART_REASON)]
                p.drop_hints(m["name"], wrong)
                found |= bool(wrong)
            use["pointers"] = False
            repairs[:] = [r for r in repairs if POINTER_NOTE not in r and LAST_PART_NOTE not in r]
            return found
        # ReXGlue stops at the first executable with a mistake, so each one can need its own rounds.
        for _ in range(MOST_ROUNDS * len(self.modules)):
            self.job.check()
            errors = self.run_codegen()
            if errors is not None:
                is_new = False
                for m in self.modules:
                    new, known = {}, p.hints(m["name"])
                    for e in errors:
                        if belongs(e, m) and e["category"] == "UnresolvedCall" and is_code(e["address"], m["info"]) and str(e["address"]) not in known:
                            new[e["address"]] = {"address": e["address"], "reason": f"{OWN}: a branch{' at ' + e['from'] if e['from'] else ''} leads to it"}
                    if new:
                        is_new = True
                        p.add_hints(m["name"], new.values())
                        repairs.append(f"ReXGlue had missed {count(len(new), 'function')}{where(m)}: {listed(hexa(a) for a in sorted(new))}.")
                if not is_new and not drop_pointers():
                    raise self.failed("“Generate code” failed", [f"{hexa(e['address'])}: {e['text']}" for e in errors[:3]])
                continue
            is_right, untranslated, unknown, lost = True, 0, set(), []
            self.event("activity", {"text": "Checking the code"})
            for m in self.modules:
                known, folder = p.hints(m["name"]), os.path.join(p.rex, "generated", m["name"])
                check = Check(folder)
                doubtful = {a for a in check.empty | check.absent if known.get(str(a), {}).get("reason") == POINTER_REASON}
                if doubtful:
                    p.drop_hints(m["name"], doubtful)
                    not_code.setdefault(m["name"], set()).update(doubtful)
                    is_right = False
                    continue
                wrong = sorted(a for a in check.empty if known.get(str(a), {}).get("reason", "").startswith(OWN))
                if wrong:
                    p.drop_hints(m["name"], wrong)
                    remove(folder)  # made with the wrong hints, so nobody should build it
                    raise AppError("The code calls places that hold no code", f"There is nothing to translate at {listed(map(hexa, wrong))}{where(m)}.", "The game file may be damaged or packed in a way that ReXGlue does not know. Check your copy of the game.")
                untranslated += check.untranslated
                unknown |= check.unknown
                lost += check.lost
                if not check.broken:
                    if not use["pointers"]:
                        continue
                    whole = whole_functions(check, known)
                    if whole:
                        is_right = False
                        p.add_hints(m["name"], whole)
                        repairs.append(f"ReXGlue had ended {count(len(whole), 'function')} {LAST_PART_NOTE}{where(m)}: {listed(hexa(h['address']) for h in whole)}.")
                        continue
                    new = pointed_starts(m["info"], check.starts, not_code.get(m["name"], set()) | {int(a) for a in known})
                    if new:
                        is_right = False
                        p.add_hints(m["name"], [{"address": a, "reason": POINTER_REASON} for a in new])
                        repairs.append(f"ReXGlue had missed {count(len(new), 'function')} {POINTER_NOTE}{where(m)}: {listed(map(hexa, new))}.")
                    continue
                is_right = False
                try:
                    longer = longer_functions(check, known)
                except AppError:
                    if not drop_pointers():
                        raise
                    break
                p.add_hints(m["name"], longer)
                repairs.append(f"ReXGlue had ended {count(len(longer), 'function')} too early{where(m)}: {listed(hexa(h['address']) for h in longer)}.")
            if is_right:
                for repair in repairs:
                    self.note("fixed", repair)
                if untranslated:
                    self.note("warning", f"ReXGlue could not translate every instruction in {count(untranslated, 'function')} ({listed(sorted(unknown))}). The game stops if it reaches one of them.")
                if lost:
                    self.note("warning", f"In {count(len(lost), 'function')}, a jump leads to a place where ReXGlue found no code: {listed(map(hexa, lost))}. The game can stop there.")
                return
        raise AppError("The code could not be repaired", "ReXGlue still reports new problems after many rounds.", "Check that the game file is complete.")

    # The files of the game

    def parts(self):
        """Every disc and its folder in the app. The PS5 program looks for disc 2 in disc2, next to game."""
        p = self.project
        return [(d["path"], os.path.join(p.app, "game" if i == 0 else f"disc{d['number']}")) for i, d in enumerate(p.discs)]

    def mark(self, path):
        info = os.stat(path)
        return [path, info.st_size, int(info.st_mtime)]

    def is_unpacked(self):
        done = read_json(os.path.join(self.project.ps5, "unpacked.json"), {})
        return all(os.path.isfile(path) and executable(folder) and done.get(os.path.basename(folder)) == self.mark(path) for path, folder in self.parts())

    def unpack(self):
        p, record = self.project, os.path.join(self.project.ps5, "unpacked.json")
        os.makedirs(p.app, exist_ok=True)
        wanted = {os.path.basename(folder) for _, folder in self.parts()}
        for name in os.listdir(p.app):
            if name.endswith("-unfinished") or re.fullmatch(r"disc\d+", name) and name not in wanted:
                remove(os.path.join(p.app, name))
        for path, folder in self.parts():
            done = read_json(record, {})
            if os.path.isfile(path) and executable(folder) and done.get(os.path.basename(folder)) == self.mark(path):
                continue
            done.pop(os.path.basename(folder), None)
            write_json(record, done)
            partial = os.path.join(p.app, f".{os.path.basename(folder)}-unfinished")
            self.event("activity", {"text": f"Reading {os.path.basename(path)}"})
            if NATIVE and os.path.isdir(path):
                code, tail = 0, []
                self.copy_folder(path, partial)
            else:
                command = ["cp", "-r", path, partial] if os.path.isdir(path) else [REXGLUE, "vfs", "dump", path, partial]
                code, tail = self.tool(command, cwd=p.app)
            if code:
                raise self.failed("The game files could not be unpacked", tail, "Check that the drive with the game is still connected. If it is, the file may be damaged, so copy it again.")
            if not executable(partial):
                raise AppError("The game has no default.xex", f"There is none at the top of {path}.", "Choose the folder or image that holds it.")
            update = os.path.join(partial, "$SystemUpdate")
            if os.path.exists(update):
                remove(update)  # an update for the Xbox 360 that the game does not use
            remove(folder)
            rename(partial, folder)
            done[os.path.basename(folder)] = self.mark(path)
            write_json(record, done)

    def copy_folder(self, source, target):
        def one(a, b):
            self.job.check()
            shutil.copyfile(a, b)
        shutil.copytree(source, target, copy_function=one)

    # The PS5 program

    def build(self):
        p = self.project

        def line(text):
            if m := re.match(r"\[(\d+)/(\d+)\] (.+)", text):
                self.event("activity", {"text": "Compiling" if m[3].startswith("Building") else "Linking" if m[3].startswith("Linking") else "Building", "done": int(m[1]), "all": int(m[2])})
        command = ["sh", f"{APP}/runtime/rexglue/build-game.sh", p.rex, p.rex_name, p.app_id, p.name]
        env = {"PS5_CHECK": f"{TOOLS}/ps5-check", "LOG_TITLE": p.title_for_log, "APP_VERSION": version(), "APP_PLATFORM": "Windows", "NINJA_EXTRA": jobs()}
        if NATIVE:
            command = [sys.executable, "-X", "utf8", f"{APP}/native/build_ps5.py", f"{TOOLS}/parts", f"{TOOLS}/llvm/bin", f"{TOOLS}/host/ps5-native-tool.exe", p.rex, p.rex_name, p.app_id, p.name, os.path.join(p.ps5, "build"), p.ps5]
            env.update(JOBS=jobs()[2:], BUILD_NUMBER=str(self.program["number"]), TITLE_ID=f"0x{self.program['title_id']}", GAME_CHECK=f"0x{self.program['game']}", MAKER=f"0x{self.program['maker']:x}")
            if self.is_update:
                remove(self.update_parts)
                env["UPDATE_OUT"] = self.update_parts
        for attempt in (1, 2):
            self.event("activity", {"text": "Preparing"})
            code, tail = self.tool(command, line, env=env)
            if code == 0 and os.path.isfile(os.path.join(self.update_parts, "update.prx") if self.is_update else os.path.join(p.app, "eboot.bin")):
                return
            errors = [text for text in tail if re.search(r"(fatal )?error: ", text)]
            if attempt == 2 or any(re.match(r".+?:\d+:(\d+:)? (fatal )?error: ", text) for text in errors):
                raise self.failed("“Build the PS5 program” failed", errors or tail[-6:])
            # Too little memory is the likely reason here, so the second try compiles fewer files at once.
            self.note("warning", "The build stopped without an error in the code, so it was started once more with fewer files at the same time.")
            env.update(NINJA_EXTRA="-j2", JOBS="2")

    @property
    def update_parts(self):
        return os.path.join(self.project.ps5, "update")

    def finish_update(self):
        p, parts = self.project, self.update_parts

        def line(text):
            if text.startswith("=== "):
                self.event("activity", {"text": text[4:]})
        try:
            self.event("activity", {"text": "Packing"})
            finished = os.path.join(parts, "finished.prx")
            code, tail = self.tool([sys.executable, "-X", "utf8", f"{APP}/engine/pack_update.py", os.path.join(parts, "update.prx"), f"{TOOLS}/parts/console", finished], line, env={"PKG_TOOLS": f"{TOOLS}/pkg-tools"})
            if code or not os.path.isfile(finished):
                raise self.failed("“Make and check the update” failed", tail[-6:])
            os.makedirs(self.output, exist_ok=True)
            self.job.check()
            packed = gameupdates.require(p, self.program, self.checksums())
            folder = gameupdates.place(p, self.program, packed["number"], {"update.prx": finished, "names.bin": os.path.join(parts, "names.bin")}, self.output)
        finally:
            remove(parts)
        self.log.write(f"Update {self.program['number']} for the .pkg with program {packed['number']}\n")
        return folder

    def checksums(self):
        return [m["info"]["sha256"] for m in self.modules]

    def package(self):
        p = self.project
        for name in os.listdir(p.app):
            if name.endswith("-unfinished"):
                remove(os.path.join(p.app, name))
        made = gameversion.following(version(), gameversion.last_number(p.app_id))
        self.finish_app(made["number"])
        packages = os.path.join(p.ps5, "pkg")
        remove(packages)

        def line(text):
            if text.startswith("=== "):
                self.event("activity", {"text": text[4:]})
        command = [sys.executable, "-X", "utf8", f"{APP}/engine/pack.py", p.app, packages] if NATIVE else ["sh", f"{APP}/linux/make-pkg.sh", p.app, packages]
        try:
            self.place_add_ons()
            self.event("activity", {"text": "Packing"})
            code, tail = self.tool(command, line, env={"PKG_TOOLS": f"{TOOLS}/pkg-tools"})
        finally:
            remove(self.add_on_folder)
        found = [name for name in os.listdir(packages) if name.endswith(".pkg")] if os.path.isdir(packages) else []
        if code or len(found) != 1:
            raise self.failed("“Make and check the .pkg” failed", tail[-6:])
        # The unpacked game goes first, so that it is not there next to two copies of the package.
        for _, folder in self.parts():
            remove(folder)
        remove(os.path.join(p.ps5, "unpacked.json"))
        self.event("activity", {"text": COPYING})
        target = self.hand_over(os.path.join(packages, found[0]))
        if NATIVE:
            gameupdates.keep_package(p, self.program, self.checksums())
        gameversion.keep(p.app_id, {**made, "finished": time.time()})  # only now, so that a package that was not finished does not count
        self.log.write(gameversion.text(made) + "\n")
        remove(packages)
        return target

    def hand_over(self, made):
        """Copies the package to the Windows folder and compares it there. It takes the place of an older one of the same app id."""
        p, target = self.project, os.path.join(self.output, self.project.package_name)
        try:
            os.makedirs(self.output, exist_ok=True)
            total, done, first = os.path.getsize(made), 0, hashlib.sha256()
            with open(made, "rb") as source, open(target + ".part", "wb") as copy:
                while block := source.read(16 << 20):
                    self.job.check()
                    first.update(block)
                    copy.write(block)
                    done += len(block)
                    self.event("activity", {"text": COPYING, "done": done >> 20, "all": total >> 20})
                copy.flush()
                os.fsync(copy.fileno())
            second = hashlib.sha256()
            self.event("activity", {"text": "Comparing the copy"})
            with open(target + ".part", "rb") as copy:
                while block := copy.read(16 << 20):
                    self.job.check()
                    second.update(block)
            if first.digest() != second.digest():
                raise AppError("The copy of the .pkg is not the same", f"The file in {self.output} differs from the one that was checked.", "The drive may have a problem. Choose another folder in Settings and try again.")
            for name in os.listdir(self.output):
                if name.startswith("[") and name.endswith(f"-[X360]-[{p.app_id}].pkg"):
                    os.remove(os.path.join(self.output, name))
            os.replace(target + ".part", target)
        except OSError as error:
            raise AppError("The .pkg could not be copied to its folder", str(error), "Check that the folder in Settings can be written to and has room for the .pkg. If the package is open in another program, close it.")
        finally:
            if os.path.exists(target + ".part"):
                os.remove(target + ".part")
        return target

    def finish_app(self, number):
        """Writes the version number of the package and the present title, picture and settings into the app folder."""
        p = self.project
        path = os.path.join(p.app, "sce_sys/param.json")
        param = read_json(path)
        if not param or param.get("titleId") != p.app_id:
            raise AppError("The app folder is not as expected", f"{path} has another form or app id.", "Try again.")
        names = param["localizedParameters"]
        names[names["defaultLanguage"]]["titleName"] = p.name
        param["contentVersion"] = number
        write_json(path, param)
        copy, settings = os.path.join(p.app, "settings.txt"), p.settings
        remove(copy)
        if any(item != ("hold_at_30", "0") for item in settings.items()):
            shutil.copyfile(os.path.join(p.ps5, "settings.txt"), copy)
        game = os.path.join(p.app, "game")
        found = card(self.job, game, executable(game) or "default.xex")
        try:
            tile.draw(p.name, found["picture"], found["icon"], os.path.join(p.app, "sce_sys/icon0.png"), p.names_icon)
        except Exception as error:  # the program's own picture stays
            self.note("warning", f"The picture for the PS5 library could not be drawn: {error}.")

    def failed(self, title, lines, suggestion="XRecomp360 knows no repair for this. Choose Save Problem Report on the Logs page and send the file."):
        text = "\n".join(line.strip() for line in lines if line.strip())
        if re.search("No space left on device|disk is full|Disk quota exceeded|not enough space on the disk", text, re.I):
            return AppError("The disk is full", f"{title.strip('“”')}: a file could not be written.", "Free some space on the drive with XRecomp360, then try again. What is done already is kept.", text)
        if "Killed" in text or "out of memory" in text.lower():
            return AppError("There was not enough memory", f"{title}. A program was stopped because the memory was full.", "Close other large programs and try again. What was compiled is kept.", text)
        if "Read-only file system" in text:
            return AppError("The Linux system cannot write", "Linux stopped writing after a problem with its disk, which happens when the Windows drive was full.", "Free some space, restart Windows and try again.", text)
        return AppError(title, text[-900:], suggestion, text)


def jobs():
    """Large files of a game take up to about 1.5 GB each while they are compiled."""
    return f"-j{max(2, min(os.cpu_count() or 2, int(memory() / GB / 1.5)))}"


def write_if_new(path, text):
    try:
        with open(path, encoding="utf-8") as f:
            if f.read() == text:
                return
    except OSError:
        pass
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def executable(folder):
    """A disc can write the name as Default.xex."""
    return next((name for name in os.listdir(folder) if name.lower() == "default.xex"), None) if os.path.isdir(folder) else None


def belongs(error, module):
    """ReXGlue names the DLL that an error is in, with its folder when another folder holds a file of that name."""
    if module["guest"] is None:
        return error["file"] is None
    return error["file"] is not None and error["file"].lower() in (module["path"].lower(), os.path.basename(module["path"]).lower())


def is_code(address, info):
    return address % 4 == 0 and any(s["executable"] and s["address"] <= address < s["address"] + s["size"] for s in info["sections"])


def pointed_starts(info, starts, known):
    """Small functions that ReXGlue took for a part of another one. It stops the game when the game calls one of them."""
    everything = set(starts) | set((info.get("fiber_functions") or {}).values()) | set(known) | {f["thunk"] for lib in info["imports"] for f in lib["functions"] if f["thunk"]}
    # A section without a single function holds data, such as shaders, although the game marks it as code.
    code = [s for s in info["sections"] if any(s["address"] <= a < s["address"] + s["size"] for a in starts)]
    return [a for a in info.get("pointed_code") or [] if a not in everything and is_code(a, info) and any(s["address"] <= a < s["address"] + s["size"] for s in code)]


def longer_functions(check, known):
    """A function that jumps past its end goes on to the start of the next one."""
    result = []
    for address, missing in check.broken:
        end = next((s for s in check.starts if s > missing[-1]), None)
        hint = dict(known.get(str(address), {"address": address}))
        if missing[0] <= address or end is None or end - address >= 1 << 20 or end - address <= (hint.get("size") or 0):
            raise AppError("A function could not be repaired", f"The code at {hexa(address)} jumps to {listed(map(hexa, missing))}, which is not in the function.", "Its size has to be worked out by hand. Send the problem report.")
        hint.update(size=end - address, reason=f"{OWN}: it jumps to {hexa(missing[-1])}")
        result.append(hint)
    return result


def whole_functions(check, known):
    """ReXGlue ends some functions where the game's code for errors begins, although their last part comes after it. The game stops when it gets there."""
    result = []
    for address, missing in check.cut_short:
        end = next((s for s in check.starts if s > missing[-1]), None)
        if str(address) not in known and missing[0] > address and end is not None and end - address < 1 << 20:
            result.append({"address": address, "size": end - address, "reason": f"{LAST_PART_REASON}{hexa(missing[-1])}"})
    return result


# A log from the console

def learn(project, path):
    """Reads the game.log of a game and adds what it shows. The next run builds it in."""
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()
    game = re.search(r"XRecomp360, (.+), build \w+", text)
    if not game:
        raise AppError("This is not a game log", f"{os.path.basename(path)} does not start like a log of a game made with XRecomp360.", "Choose the file game.log of the game.")
    if game[1] != project.rex_name:
        raise AppError("The log is from another game", f"It names “{game[1]}”, and this project is “{project.rex_name}”.", "Choose the log on the row of that game.")
    known, notes = project.hints("default"), []
    new = sorted({int(a, 16) for a in re.findall(r"Call to invalid or unregistered function at guest address (0x[0-9A-Fa-f]{8})", text)})
    new = [a for a in new if str(a) not in known and a % 4 == 0]
    if new:
        project.add_hints("default", [{"address": a, "reason": f"{OWN}: the game called it on the console"} for a in new])
        notes.append(f"The game had stopped at {', '.join(map(hexa, new))}, a function that ReXGlue had missed.")
    crash = any("function at guest" not in line and "is in no heap" not in line for line in re.findall(r".*guest address 0x0000[0-9A-Fa-f]{4}\b.*", text))
    for found, key, value, reason in ((crash, "runtime.protect_zero", "false", "The game had stopped because it touched the first 64 KB of memory. That is allowed from now on."),
                                      ('has "invalid" type' in text, "gpu.xenos.allow_invalid_fetch_constants", "true", "The game sent incomplete graphics commands. They are accepted from now on.")):
        if found and project.settings.get(key) != value:
            project.set(key, value)
            notes.append(reason)
    if not notes:
        raise AppError("The log shows nothing that can be repaired", "XRecomp360 looks for functions that ReXGlue had missed, incomplete graphics commands and crashes in the first 64 KB of memory. There is nothing new in it.", "Another cause needs someone to look at the log.")
    return notes
