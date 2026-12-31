"""The app itself: a small web server inside Linux. The window on Windows is a page of it, and launcher.ps1 asks it what to do on Windows, like showing the
window that chooses a file. It answers only this PC, and only with the key that the launcher made for this start.
usage: python3 server.py <port> <address to listen on>, with the key in XR_KEY"""
import glob, http.server, json, mmap, os, platform, re, shutil, signal, socket, subprocess, sys, threading, time, traceback, urllib.parse, uuid, zipfile

import cleanup, disc, gameupdates, gameversion, library, packager, sendtops5
from base import APP, NATIVE, SDK_VERSION, STATE, AppError, Cancelled, Job, build, end_earlier, hold_children, memory, read_json, remove, size_text, stamp, version, write_json

if NATIVE:
    import desktop, update
    import setup_native as tools
else:
    import setup as tools

WEB = os.path.join(APP, "web")
TYPES = {".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".css": "text/css; charset=utf-8", ".png": "image/png"}
PROTECTION = {"Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
              "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer", "Cache-Control": "no-store"}
UNEXPECTED = "This is a problem of XRecomp360. Choose Save Problem Report on the Logs page and send the file."


def as_error(error):
    if isinstance(error, AppError):
        return error
    if isinstance(error, OSError) and error.errno == 28:
        return AppError("The disk is full", str(error), "Free some space on the drive with XRecomp360, then try again.")
    return AppError("Something unexpected happened", f"{type(error).__name__}: {error}", UNEXPECTED, traceback.format_exc())


# Paths of Windows

def from_windows(path):
    """The path in Linux of a path that Windows gave. A drive that was connected later is not there yet, so it is added."""
    path = path.strip().strip('"')
    if NATIVE and re.match(r"[A-Za-z]:[\\/]|\\\\[^\\]+\\[^\\]+", path):
        return os.path.normpath(path)
    if path.startswith("/") and not NATIVE:
        return path
    drive, share = (None, None) if NATIVE else re.match(r"([A-Za-z]):[\\/]", path), re.match(r"\\\\([^\\]+)\\([^\\]+)", path)
    if drive:
        letter = drive[1].lower()
        return mounted(f"{letter.upper()}:", f"/mnt/{letter}", path[3:])
    if share and share[1].lower() in ("wsl.localhost", "wsl$"):
        return path[share.end():].replace("\\", "/") or "/"
    if share:
        return mounted(share[0], "/mnt/xrecomp360-" + re.sub(r"\W", "_", f"{share[1]}_{share[2]}").lower(), path[share.end():])
    raise AppError("This is not a full path", path, "Choose the file with the button, or paste its whole path, like D:\\Games\\Game.iso.")


def mounted(source, folder, rest):
    def works():
        try:
            return os.path.ismount(folder) and os.listdir(folder) is not None
        except OSError:
            return False
    if not works():
        # A drive that was taken out and put in again leaves a dead entry.
        subprocess.run(["umount", "-l", folder], capture_output=True)
        os.makedirs(folder, exist_ok=True)
        done = subprocess.run(["mount", "-t", "drvfs", source, folder], capture_output=True, text=True)
        if done.returncode:
            raise AppError("Linux could not open the drive", f"{source}: {(done.stderr or done.stdout).strip()}", "Check that the drive is connected and that you can open it in Explorer. A copy of the game on drive C: always works.")
    return os.path.join(folder, *[part for part in re.split(r"[\\/]", rest) if part])


def to_windows(path):
    """For the texts on the page."""
    if NATIVE:
        return path.replace("/", "\\")
    m = re.match(r"/mnt/([a-z])(/.*)?$", path)
    return f"{m[1].upper()}:{(m[2] or '/')}".replace("/", "\\") if m else path


def check_readable(path):
    """ReXGlue maps a disc image into memory. Some network drives cannot do that."""
    if not os.path.isfile(path):
        return
    try:
        with open(path, "rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as view:
            view[0], view[len(view) - 1]
    except (OSError, ValueError) as error:
        raise AppError("The game cannot be read from this drive", f"{to_windows(path)}: {error}", "Copy the game to drive C: and choose it there.")


class App:
    """What the page shows, and the one worker that does the long jobs."""

    def __init__(self):
        self.change = threading.Condition(threading.RLock())
        self.revision, self.job, self.now, self.lines = 1, None, None, []
        self.save_error = None  # why the list of games could not be written
        self.setup_error, self.wants_setup, self.cleaning = None, False, False
        self.requests, self.answers, self.open_request = [], {}, None
        self.sending, self.sender = {}, None  # small updates on their way to the PS5, by project, and the one that is sent now
        self.windows = {"seen": None, "free": None, "disk": None}
        self.config = read_json(f"{STATE}/settings.json", {})
        self.updates = update.Updates(self, lambda file: desktop.say(f"install {file}")) if NATIVE else None
        # Work that ran when the app was closed waits for Continue.
        self.queue = [{**entry, "state": "stopped" if entry["state"] in ("running", "waiting") else entry["state"]} for entry in read_json(f"{STATE}/queue.json", [])]
        for entry in self.queue:
            if entry["state"] == "stopped" and entry.get("before"):
                self.after_update(entry, "stopped")
        have = {p.id for p in library.projects()}
        self.queue = [entry for entry in self.queue if entry["id"] in have]
        threading.Thread(target=self.work, daemon=True).start()

    def changed(self):
        with self.change:
            self.revision += 1
            self.change.notify_all()

    def save(self):
        with self.change:
            write_json(f"{STATE}/queue.json", self.queue)
            self.save_error = None
        self.changed()

    def save_or_tell(self):
        """For the worker, which must go on with the next game. The page shows the problem until the list was written again."""
        try:
            self.save()
        except Exception as error:
            print(f"The list of games could not be saved: {error}", file=sys.stderr, flush=True)
            self.save_error = AppError("The list of games could not be saved", str(error), "Check that there is free space on the drive. The games go on, but after a restart the list may show them as they were before.").json()
            self.changed()

    def entry(self, project_id):
        found = next((e for e in self.queue if e["id"] == project_id), None)
        if not found:
            raise AppError("This game is not in the list anymore")
        return found

    @staticmethod
    def finished_part(entry):
        """What the list knows about a finished .pkg."""
        return {key: entry.get(key) for key in ("state", "error", "notes", "result", "size", "finished")}

    @staticmethod
    def after_update(entry, state, **more):
        """An update leaves the finished .pkg as it is, so afterwards the game is what it was before, with a word about the update."""
        notes = entry["notes"]
        entry.update(entry.pop("before"))
        entry["update"] = {"state": state, "notes": notes, "error": None, **more}

    def project(self, project_id):
        found = next((p for p in library.projects() if p.id == project_id), None)
        if not found:
            raise AppError("This game is not in the list anymore")
        return found

    @property
    def output(self):
        return self.config.get("output") or os.path.join(STATE, "packages")

    def free(self):
        """The disk of the Linux system is a file on Windows that grows. What Linux deleted stays in the file and can be used again."""
        disk = shutil.disk_usage(STATE)
        if NATIVE:
            return disk.free
        if self.windows["free"] is None:
            return disk.free
        return min(disk.free, self.windows["free"] + max(0, (self.windows["disk"] or 0) - disk.used))

    # The worker

    def event(self, kind, value):
        with self.change:
            if not self.now:
                return
            if kind == "step":
                self.now.update(step=value, activity=None)
                self.now["times"].append([value, time.time()])
            elif kind == "activity":
                if self.now["activity"] == value:
                    return
                self.now["activity"] = value
            elif kind == "note" and self.now["id"]:
                self.entry(self.now["id"])["notes"].append(value)
            elif kind == "line":
                if value.strip():
                    self.lines = self.lines[-199:] + [value[:400]]
        self.changed()

    def work(self):
        while True:
            with self.change:
                while True:
                    entry = next((e for e in self.queue if e["state"] == "waiting"), None)
                    if (self.wants_setup or entry) and not self.cleaning:
                        break
                    self.change.wait()
                self.job, self.lines = Job(), []
                is_setup, self.wants_setup = self.wants_setup, False
                self.now = {"id": None if is_setup else entry["id"], "step": None, "activity": None, "started": time.time(), "times": []}
                is_update = not is_setup and bool(entry.get("before"))
                self.now["steps"] = packager.UPDATE_STEPS if is_update else packager.STEPS
                if is_setup:
                    self.setup_error = None
                else:
                    entry.update(state="running", error=None, notes=[], result=None)
            self.save_or_tell()
            if NATIVE:
                desktop.busy(True)
            try:
                if is_setup:
                    tools.Setup(self.job, self.event, self.free).install()
                else:
                    result = packager.Packager(self.project(entry["id"]), self.job, self.event, self.output, self.free).make(is_update)
                    if is_update:
                        with self.change:
                            self.after_update(entry, "done")
                    else:
                        entry.pop("update", None)
                        entry.update(state="done", result=result, size=os.path.getsize(result), finished=time.time())
            except Cancelled:
                if is_update:
                    with self.change:
                        self.after_update(entry, "cancelled")
                elif not is_setup:
                    entry["state"] = "cancelled"
            except Exception as error:  # the worker must go on with the next game
                problem = as_error(error).json()
                if is_setup:
                    self.setup_error = problem
                elif is_update:
                    with self.change:
                        self.after_update(entry, "failed", error=problem)
                else:
                    entry.update(state="failed", error=problem, finished=time.time())
            with self.change:
                self.now, self.job = None, None
            self.save_or_tell()
            if NATIVE and not any(e["state"] == "waiting" for e in self.queue):
                desktop.busy(False, tell=self.sender is None)

    # What the page asks for

    def state(self):
        with self.change:
            projects, rows = {p.id: p for p in library.projects()}, []
            for entry in self.queue:
                p = projects.get(entry["id"])
                if not p:
                    continue
                first = p.discs[0]
                rows.append({**entry, "name": p.name, "app_id": p.app_id, "title_id": p.title_id, "path": [to_windows(d["path"]) for d in p.discs], "missing": disc.missing_discs(p.discs),
                             "add_ons": [{"file": os.path.basename(one["path"]), "name": one["name"], "size": one["size"], "path": to_windows(one["path"])} for one in p.add_ons], "discs": first["count"],
                             "buttons": p.settings.get("gpu.xenos.ps5_button_icons") != "false", "hold": p.settings.get("hold_at_30") == "1",
                             "sharp": p.settings.get("gpu.xenos.present_sharp") == "true", "edges": p.settings.get("gpu.xenos.swap_post_effect", "none") != "none", "named": p.names_icon, "file": p.package_name, "made": self.made(p) if entry["state"] == "done" else None, **self.about_updates(p, entry), "result": entry.get("result") and to_windows(entry["result"])})
            return {"revision": self.revision, "version": version(), "build": build(), "sdk": SDK_VERSION, "queue": rows, "now": self.now, "save_error": self.save_error, "lines": self.lines[-60:], "steps": packager.STEPS, "time": time.time(),
                    "setup": {"ready": tools.is_ready(), "started": tools.has_started(), "wanted": self.wants_setup, "error": self.setup_error, "native": NATIVE, "steps": tools.STEPS, "parts": tools.PARTS, "space": tools.SPACE},
                    "ps5": self.config.get("ps5", ""), "cleanable": bool(self.idle() and any(e["state"] == "done" for e in self.queue)), "output": to_windows(self.output), "free": self.free(), "windows": NATIVE or self.windows["seen"] is not None, "updates": self.updates and self.updates.json()}

    def made(self, p):
        made = gameversion.of(p.app_id)
        return {"text": gameversion.text(made), "hint": gameversion.hint(made, version())}

    def finished_at(self, p, entry):
        """When the last whole .pkg was finished, or None. An update does not change it. Up to v0.6.0 only the list knew it, and it forgets that when a game
        is made again. Then the date of the .pkg tells."""
        if when := gameversion.of(p.app_id).get("finished"):
            return when
        for known in (entry, entry.get("before") or {}, entry.get("earlier") or {}):
            if known.get("state") == "done" and known.get("finished"):
                return known["finished"]
        try:
            return os.path.getmtime(os.path.join(self.output, p.package_name))
        except OSError:
            return None

    def about_updates(self, p, entry):
        """What the page Game Updates shows about a game. It lists those of which a .pkg was made at some time."""
        if not NATIVE or not (gameversion.record().get(p.app_id) or gameupdates.record(p.app_id)):
            return {"listed": False, "refusal": None, "ready_update": None}
        why, found = gameupdates.refusal(p), gameupdates.ready(p.app_id)
        return {"listed": True, "finished_at": self.finished_at(p, entry), "refusal": why and {"title": why[0], "text": why[1], "remake": why[2]}, "changed": gameupdates.switches_changed(p), "sending": self.sending.get(p.id),
                "ready_update": {"number": found["number"], "size": found["size"], "place": gameupdates.FOLDER} if found else None}

    def send(self, project_id, login):
        """Sends the last update of a game to the PS5, next to what else the app does."""
        p = self.project(project_id)
        found, address = gameupdates.ready(p.app_id), self.config.get("ps5")
        if not address:
            raise AppError("The address of the PS5 is missing", "XRecomp360 sends updates to the FTP program that runs on your PS5, for example NASPkg.", "Type the address on the Settings page.")
        if not found:
            raise AppError("There is no update to send", suggestion="Choose Make Update first.")
        place = sendtops5.address_of(address)
        with self.change:
            if self.sender:
                raise AppError("Another update is being sent", suggestion="Wait until it is on the PS5.")
            if self.updates.state == "installing":
                raise AppError("XRecomp360 is being updated", suggestion="It opens again in a moment.")
            if self.entry(project_id)["state"] == "running":
                raise AppError("This game is being made", suggestion="Wait until it is ready.")
            now = self.sending[project_id] = {"state": "running", "number": found["number"], "text": "Connecting", "done": 0, "all": 0, "error": None}

            def event(text, done, whole):
                percent = done * 100 // whole if whole else 0
                if (text, percent) != (now["text"], now["done"]):
                    now.update(text=text, done=percent, all=100 if whole else 0)
                    self.changed()
            self.sender = sendtops5.Sender(os.path.join(found["folder"], p.app_id), p.app_id, found["number"], place, login, event)
        threading.Thread(target=self.send_now, args=(self.sender, now), daemon=True).start()
        self.changed()

    def send_now(self, sender, now):
        desktop.busy(True)
        try:
            sender.run()
            now.update(state="done", warning=sender.warning)
        except Cancelled:
            now["state"] = "cancelled"
        except AppError as error:
            now.update(state="failed", error=error.json(), login=error.title == sendtops5.LOGIN[0])
        except Exception as error:  # its text could hold the address
            now.update(state="failed", error=AppError("The update could not be sent", type(error).__name__, "Copy the folder to the PS5 instead. The text file in it says how.").json())
        with self.change:
            self.sender = None
            desktop.busy(False, tell=self.now is None)
        self.changed()

    def idle(self):
        """Nothing is being made or waits, and no window is open."""
        return not (self.now or self.sender or self.wants_setup or self.cleaning or self.open_request or any(e["state"] == "waiting" for e in self.queue))

    def add(self, paths):
        if not tools.is_ready():
            raise AppError("The PS5 tools are not set up yet", "XRecomp360 needs them to read a game.", "Open the Settings page and choose Set Up.")
        added, problems, add_ons = [], [], []
        for given in paths:
            try:
                path = from_windows(given)
                is_folder = os.path.isdir(path)
                # Somebody can choose add-ons together with the games, or a folder that holds nothing else. A folder with a program is a game.
                if disc.is_add_on(path) or is_folder and not packager.executable(path):
                    found, wrong = disc.find_add_ons([path])
                    if found or wrong:
                        add_ons += found
                        problems += [error.json() for error in wrong]
                        continue
                added.append(self.add_one(path))
            except Exception as error:
                problems.append({**as_error(error).json(), "file": re.split(r"[\\/]", given.rstrip("\\/"))[-1]})
        problems += self.place_add_ons(disc.unique_add_ons(add_ons))
        self.save()
        return {"added": added, "problems": problems}

    def place_add_ons(self, found):
        """Gives each add-on to the chosen game that it belongs to, and tells about the rest."""
        problems = []
        for title_id in sorted({one["title_id"] for one in found}):
            these = [one for one in found if one["title_id"] == title_id]
            with self.change:
                p = next((p for p in (self.project(e["id"]) for e in self.queue if e["state"] == "new") if (p.title_id or "").upper() == title_id), None)
                if p:
                    p.take_add_ons(these)
                    continue
            problems.append(AppError("The game of an add-on is not chosen" if len(these) == 1 else f"The game of {len(these)} add-ons is not chosen",
                                     f"{', '.join(one['name'] for one in these)}: this is for the game with the title {title_id}, which is not in the list.", "Choose the game first, or together with its add-ons.").json())
        return problems

    def add_add_ons(self, project_id, paths):
        """Adds files or folders with add-ons to one game."""
        if self.entry(project_id)["state"] in ("running", "waiting"):
            raise AppError("The game is being made", suggestion="Cancel it first, then change it.")
        found, problems = disc.find_add_ons([from_windows(path) for path in paths])
        with self.change:
            if self.entry(project_id)["state"] in ("running", "waiting"):  # reading a large folder takes a while
                raise AppError("The game is being made", suggestion="Cancel it first, then change it.")
            p = self.project(project_id)
            for other in p.take_add_ons(found):
                problems.append(AppError(f"“{other['name']}” belongs to another game", f"It is for the title {other['title_id']}, and “{p.name}” is {p.title_id}.", "Add it to the game it was made for."))
        if not found and not problems:
            problems.append(AppError("There are no add-ons in this folder", ", ".join(paths), "Choose the add-ons as they were on the hard disk of the Xbox 360."))
        self.changed()
        return {"problems": [error.json() for error in problems]}

    def finished(self):
        """The games whose checked .pkg is at its place, or was moved while the game can still be made again, and the others with the reason."""
        ready, kept = [], []
        for entry in list(self.queue):
            p = self.project(entry["id"])
            try:
                if entry["state"] != "done" or not entry.get("result"):
                    kept.append((p, "its .pkg is not finished"))
                elif os.path.isfile(entry["result"]) and os.path.getsize(entry["result"]) == entry["size"]:
                    ready.append((p, False))
                elif missing := packager.missing_source(p):
                    kept.append((p, f"its .pkg was moved, and {'its disc image' if missing == 'disc image' else 'an add-on'} is not there or was changed"))
                else:
                    ready.append((p, True))
            except (OSError, KeyError):
                kept.append((p, "its .pkg could not be looked at"))
        return ready, kept

    def clean_up(self, ids):
        """Without `ids` it tells what can go. With them it removes that. Nothing is made meanwhile, and a game that is started waits until the end."""
        with self.change:
            if not self.idle() or self.updates and self.updates.state == "installing":
                raise AppError("XRecomp360 is working", suggestion="Wait until no game is being made or waits in the queue, then clean up.")
            self.cleaning = True
        problems, freed = [], 0
        try:
            games, kept = self.finished()
            if ids is None:
                found = [{"id": p.id, "name": p.name, "size": cleanup.size(p), "moved": moved} for p, moved in games]
                return {"games": [game for game in found if game["size"]],
                        "kept": [{"name": p.name, "reason": reason} for p, reason in kept if cleanup.leftovers(p)]}
            for p, _ in games:
                if p.id in ids:
                    try:
                        freed += cleanup.clean(p)
                    except OSError as error:
                        problems.append(AppError(f"“{p.name}” could not be cleaned up", str(error), "Another program may have one of its files open. Close it, then clean up again.").json())
            print(f"{stamp()} Clean up: {size_text(freed)} of {len(ids)} games", flush=True)
            return {"freed": freed, "problems": problems}
        finally:
            with self.change:
                self.cleaning = False
            self.changed()

    def add_one(self, path):
        job, kind = Job(), disc.detect(path)
        check_readable(path)
        if kind == "image":
            disc.check_image(path)
        info = packager.read_info(job, path)
        if info["is_dll"]:
            raise AppError("This is not a game", "Its default.xex is a DLL file.", "Choose the disc image of the game.")
        found = disc.disc_of(path, info)
        with self.change:
            for entry in self.queue:  # another disc of a game that is there
                p = self.project(entry["id"])
                if disc.same_game(p.discs[0], found) and entry["state"] != "running":
                    p.data["discs"] = sorted([d for d in p.discs if d["number"] != found["number"]] + [found], key=lambda d: d["number"])
                    p.save()
                    entry.update(state="new", error=None, notes=[], result=None)
                    return p.id
        title = packager.card(job, path)["title"]
        with self.change:
            earlier = None
            p = library.find(found)
            entry = p and next((e for e in self.queue if e["id"] == p.id), None)
            if entry and entry["state"] in ("running", "waiting"):
                raise AppError("The game is in the queue already", p.name)
            if p:
                p.data["discs"] = [found]
                p.save()
                if entry:
                    earlier = self.finished_part(entry) if entry["state"] == "done" else entry.get("earlier")
            else:
                p = library.create(disc.name_of(path, kind, title), kind, [found], info, title)
            self.queue = [e for e in self.queue if e["id"] != p.id] + [{"id": p.id, "state": "new", "error": None, "notes": [], "result": None, **({"earlier": earlier} if earlier else {})}]
        return p.id

    def ask_windows(self, kind, **more):
        """Lets launcher.ps1 do something on Windows, and waits for the answer. The person can take their time with a window."""
        if NATIVE:
            return self.ask_directly(kind, **more)
        if self.windows["seen"] is None:
            raise AppError("The window for files is not there", "The black window of XRecomp360 is closed or did not start.", "Paste the path of the file into the field instead, or start XRecomp360 again.")
        request = {"id": str(uuid.uuid4()), "kind": kind, **more}
        with self.change:
            if self.open_request:
                raise AppError("Another window is open already", "It may be behind this one.", "Close it first.")
            self.open_request = request
            self.requests.append(request)
            self.change.notify_all()
            try:
                while request["id"] not in self.answers:
                    self.change.wait(5)
                    if time.monotonic() - self.windows["seen"] > 3600:
                        raise AppError("Windows did not answer", suggestion="Start XRecomp360 again.")
                return self.answers.pop(request["id"])
            finally:
                self.open_request = None

    def ask_directly(self, kind, title="", path=""):
        if kind == "open":
            return desktop.show_folder(path) or []
        with self.change:
            if self.open_request:
                raise AppError("Another window is open already", "It may be behind this one.", "Close it first.")
            if self.updates.state == "installing":
                raise AppError("XRecomp360 is being updated", suggestion="It opens again in a moment.")
            self.open_request = kind
        try:
            return desktop.choose(kind, title)
        except OSError as error:
            raise AppError("The window for files could not be shown", str(error), "Paste the path of the file into the field instead.")
        finally:
            self.open_request = None

    def act(self, name, body):
        if name == "update" and NATIVE:
            if "automatic" in body:
                self.set("updates", bool(body["automatic"]))
            else:
                {"check": self.updates.check, "install": self.updates.start, "close": self.updates.close}[body["do"]]()
            self.changed()
            return {}
        if NATIVE and self.updates.state == "installing" and name in ("start", "again", "setup"):
            raise AppError("XRecomp360 is being updated", suggestion="It opens again in a moment.")
        if self.cleaning and name in ("add", "choose", "remove", "learn"):
            raise AppError("XRecomp360 is cleaning up", suggestion="Try again in a moment.")
        if name == "clean":
            return self.clean_up(body.get("ids"))
        if name == "choose":
            chosen = self.ask_windows("files" if body.get("kind") != "folder" else "folder", title="Choose the games")
            return self.add(chosen) if chosen else {}
        if name == "add_ons":
            p = self.project(body["id"])
            chosen = body.get("paths") or self.ask_windows("folder" if body.get("kind") == "folder" else "addons" if NATIVE else "files", title=f"Choose the add-ons (DLC) of {p.name}")
            return self.add_add_ons(p.id, chosen) if chosen else {}
        if name == "add":
            return self.add([line for line in body["paths"].splitlines() if line.strip()])
        if name == "start":
            with self.change:
                for entry in self.queue:
                    if entry["state"] == "new" and (body.get("id") in (None, entry["id"])):
                        entry["state"] = "waiting"
                        entry.pop("earlier", None)
            self.save()
        elif name == "again":
            with self.change:
                entry = self.entry(body["id"])
                if entry["state"] in ("failed", "cancelled", "stopped", "done"):
                    entry["state"] = "waiting"
            self.save()
        elif name == "make_update":
            if not NATIVE:
                raise AppError("Small updates are not made here")
            gameupdates.require(self.project(body["id"]))
            with self.change:
                entry = self.entry(body["id"])
                if self.sender and self.sending.get(body["id"], {}).get("state") == "running":
                    raise AppError("The last update is being sent", suggestion="Wait until it is on the PS5.")
                if entry["state"] not in ("running", "waiting"):
                    # Afterwards the game is what it was: finished, or, with another state, still to be made.
                    before = entry.pop("earlier", None) or self.finished_part(entry)
                    entry.pop("update", None)
                    self.sending.pop(body["id"], None)
                    entry.update(state="waiting", before=before, notes=[])
            self.save()
        elif name == "remake":
            with self.change:
                entry = self.entry(body["id"])
                if entry["state"] not in ("running", "waiting", "new"):
                    if entry["state"] == "done":
                        entry["earlier"] = self.finished_part(entry)
                    entry.update(state="new", error=None, result=None, notes=[])
            self.save()
        elif name == "send":
            login = (str(body["user"]), str(body.get("password", ""))) if body.get("user") else None
            if login and re.search(r"[\r\n]", "".join(login)):
                raise AppError("The name or password is not right")
            self.send(body["id"], login)
        elif name == "stop_sending":
            if self.sender:
                self.sender.cancel()
        elif name == "ps5":
            text = str(body.get("address", "")).strip()
            if text:
                host, port = sendtops5.address_of(text)
                text = host if port == sendtops5.PORT else f"{host}:{port}"
            self.set("ps5", text)
        elif name == "cancel":
            with self.change:
                if self.now and self.job and self.now["id"] == body.get("id"):
                    self.job.cancel()
                elif body.get("id"):
                    entry = self.entry(body["id"])
                    if entry["state"] == "waiting" and entry.get("before"):
                        self.after_update(entry, "cancelled")
                    elif entry["state"] == "waiting":
                        entry["state"] = "cancelled"
                else:
                    self.wants_setup = False
            self.save()
        elif name == "edit":
            with self.change:
                p, entry = self.project(body["id"]), self.entry(body["id"])
                if entry["state"] in ("running", "waiting"):
                    raise AppError("The game is being made", suggestion="Cancel it first, then change it.")
                if "name" in body:
                    title = " ".join(str(body["name"]).split())
                    if not title or len(title) > 100:
                        raise AppError("The name must have 1 to 100 letters")
                    p.data["name"] = title
                    p.save()
                if "remove_add_on" in body:
                    p.data["add_ons"] = [one for one in p.add_ons if os.path.basename(one["path"]) != body["remove_add_on"]]
                    p.save()
                if "buttons" in body:
                    p.set("gpu.xenos.ps5_button_icons", "true" if body["buttons"] else "false")
                if "hold" in body:
                    p.set("hold_at_30", "1" if body["hold"] else "0")
                if "sharp" in body:
                    p.set("gpu.xenos.present_sharp", "true" if body["sharp"] else None)
                    p.set("gpu.anisotropic_override", "5" if body["sharp"] else None)
                if "edges" in body:
                    p.set("gpu.xenos.swap_post_effect", "fxaa" if body["edges"] else None)
                if "named" in body:
                    p.data["names_icon"] = bool(body["named"])
                    p.save()
            self.changed()
        elif name == "remove":
            with self.change:
                entry = self.entry(body["id"])
                if entry["state"] == "running":
                    raise AppError("The game is being made", suggestion="Cancel it first.")
                self.queue.remove(entry)
                p = self.project(body["id"])
            self.save()
            remove(p.folder)
            self.changed()
        elif name == "setup":
            with self.change:
                self.wants_setup = not (self.now and self.now["id"] is None)
                self.setup_error = None
            self.changed()
        elif name == "output":
            chosen = [body["path"]] if body.get("path") else self.ask_windows("folder", title="Choose the folder for finished .pkg files")
            if chosen:
                folder = from_windows(chosen[0])
                if not os.path.isdir(folder):
                    raise AppError("This is not a folder", chosen[0])
                self.set("output", folder)
        elif name == "show":
            update = body.get("update") and gameupdates.ready(self.project(body["update"]).app_id)
            self.ask_windows("open", path=to_windows(update["folder"] if update else self.output))
        elif name == "log":
            return {"text": self.read_log(body["name"])}
        elif name == "logs":
            return {"logs": self.logs()}
        elif name == "learn":
            chosen = [body["path"]] if body.get("path") else self.ask_windows("log", title="Choose the game.log of this game, or game1.log for the run before")
            if not chosen:
                return {}
            entry = self.entry(body["id"])
            if entry["state"] in ("running", "waiting"):
                raise AppError("The game is being made", suggestion="Wait until it is ready, then choose the log again.")
            p = self.project(body["id"])
            notes = packager.learn(p, from_windows(chosen[0]))
            if entry["state"] == "done":
                entry["earlier"] = self.finished_part(entry)
            entry.update(state="new", error=None, result=None, notes=[{"kind": "fixed", "text": note} for note in notes])
            self.save()
            return {"notes": notes}
        elif name == "report":
            return {"path": to_windows(self.report())}
        else:
            raise AppError("Unknown action", name, UNEXPECTED)
        return {}

    def set(self, key, value):
        self.config[key] = value
        write_json(f"{STATE}/settings.json", self.config)
        self.changed()

    # Logs

    def logs(self):
        found = [{"name": "setup", "title": "Setup", "time": os.path.getmtime(f"{STATE}/logs/setup.log")}] if os.path.exists(f"{STATE}/logs/setup.log") else []
        for p in library.projects():
            for path in glob.glob(f"{glob.escape(p.logs)}/*.log"):
                found.append({"name": f"{p.id}/{os.path.basename(path)}", "title": p.name, "time": os.path.getmtime(path)})
        return sorted(found, key=lambda item: -item["time"])

    def read_log(self, name):
        if name == "setup":
            path = f"{STATE}/logs/setup.log"
        elif re.fullmatch(r"[0-9a-f-]{36}/\w+\.log", name):
            path = os.path.join(self.project(name[:36]).logs, name[37:])
        else:
            raise AppError("There is no such log")
        with open(path, "rb") as f:
            f.seek(max(0, os.path.getsize(path) - 300_000))
            return f.read().decode("utf-8", "replace")

    def report(self):
        """The logs without names of people and folders. It holds no file of a game."""
        projects = library.projects()
        folders = sorted({part for p in projects for d in p.discs + p.add_ons for part in (os.path.dirname(d["path"]), to_windows(os.path.dirname(d["path"])))}, key=len, reverse=True)

        def clean(text):
            for folder in folders:
                if len(folder) > 3:
                    text = text.replace(folder, "<folder>").replace(folder.replace("\\", "\\\\"), "<folder>")  # JSON writes each of its backslashes twice
            text = re.sub(r"(?i)((?:[a-z]:|/mnt/[a-z])[\\/]+Users[\\/]+)[^\\/\r\n\"']+", r"\1<user>", text)
            return text.replace(socket.gethostname(), "<pc>") if len(socket.gethostname()) > 2 else text
        os.makedirs(self.output, exist_ok=True)
        target = os.path.join(self.output, f"XRecomp360-report-{stamp()}.zip")
        kernel = platform.platform() + " " + platform.machine() if NATIVE else " ".join(os.uname()[i] for i in (0, 2, 3, 4))
        about = [f"XRecomp360 for Windows {version()}, build {build()}, ReXGlue {SDK_VERSION}", kernel, f"{os.cpu_count()} threads, {size_text(memory())} of memory",
                 f"{size_text(self.free())} free", f"Setup ready: {tools.is_ready()}", "Games:", *(f"  {p.title_for_log or 'without a name'}, title ID {p.data.get('title_id') or 'unknown'}, {p.rex_name}, {p.app_id}" for p in projects),
                 json.dumps(self.setup_error or {}, indent=1), json.dumps(self.queue, indent=1, ensure_ascii=False)]
        with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("about.txt", clean("\n".join(about)))
            for name, path in (("setup.log", f"{STATE}/logs/setup.log"), ("server.log", f"{STATE}/logs/server.log"), ("launcher.log", "" if NATIVE else self.config.get("launcher_log") or "")):
                if os.path.isfile(path):
                    with open(path, encoding="utf-8-sig", errors="replace") as f:
                        z.writestr(name, clean(f.read()))
            for p in projects:
                for path in sorted(glob.glob(f"{glob.escape(p.logs)}/*.log"))[-3:]:
                    with open(path, encoding="utf-8", errors="replace") as f:
                        z.writestr(f"{p.rex_name}-{p.app_id}/{os.path.basename(path)}", clean(f.read()))
                z.writestr(f"{p.rex_name}-{p.app_id}/project.json", clean(json.dumps(p.data, indent=1, ensure_ascii=False)))
        return target

    # launcher.ps1

    def next_request(self, query):
        with self.change:
            self.windows.update(seen=time.monotonic(), free=int(query["free"]) if query.get("free", "").isdigit() else None, disk=int(query["disk"]) if query.get("disk", "").isdigit() else None)
            if not self.requests:
                self.change.wait_for(lambda: self.requests, 5)
            return {"request": self.requests.pop(0) if self.requests else None, "busy": self.now is not None}

    def answer(self, body):
        with self.change:
            if self.open_request and body.get("id") == self.open_request["id"]:
                self.answers[body["id"]] = [str(path) for path in body.get("paths") or []]
            self.windows["seen"] = time.monotonic()
            self.change.notify_all()
        return {}

    def hello(self, body):
        """Where things are on Windows. A folder that the person chose stays."""
        if body.get("output") and not self.config.get("output"):
            folder = from_windows(body["output"])
            os.makedirs(folder, exist_ok=True)
            self.set("output", folder)
        if body.get("log"):
            self.set("launcher_log", from_windows(body["log"]))
        return {}


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    app, key, hosts = None, "", ()

    def log_message(self, *_):
        pass

    def send(self, code, data, kind="application/json; charset=utf-8"):
        body = data if isinstance(data, bytes) else json.dumps(data, ensure_ascii=False).encode()
        self.send_response(code)
        for name, value in {**PROTECTION, "Content-Type": kind, "Content-Length": str(len(body))}.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def allowed(self):
        # The name in Host keeps out pages of the internet that point a name of their own at this PC, the key keeps out everything else.
        host = (self.headers.get("Host") or "").rsplit(":", 1)[0]
        if host not in self.hosts or self.headers.get("X-Key") != self.key:
            self.send(403, {"error": {"title": "This page belongs to an earlier start of XRecomp360", "explanation": "", "suggestion": "Close it and use the newest window.", "details": ""}})
            return False
        return True

    def reply(self, action):
        try:
            self.send(200, action())
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as error:
            if not isinstance(error, AppError):
                traceback.print_exc()
            self.send(200, {"error": as_error(error).json()})

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        query = dict(urllib.parse.parse_qsl(url.query))
        if not url.path.startswith("/api/"):
            name = "index.html" if url.path == "/" else url.path[1:]
            path = os.path.join(WEB, name)
            if not re.fullmatch(r"[\w-]+\.(html|js|css|png)", name) or not os.path.isfile(path):
                return self.send(404, b"Not found", "text/plain")
            with open(path, "rb") as f:
                return self.send(200, f.read(), TYPES[os.path.splitext(name)[1]])
        if not self.allowed():
            return
        if url.path == "/api/state":
            def state():
                with self.app.change:
                    known = int(query.get("since") or 0)
                    self.app.change.wait_for(lambda: self.app.revision != known, 20)
                return self.app.state()
            self.reply(state)
        elif url.path == "/api/windows/next":
            self.reply(lambda: self.app.next_request(query))
        else:
            self.send(404, {})

    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        if length > 1 << 20:
            self.close_connection = True
            return self.send(413, {})
        data = self.rfile.read(length)
        if not self.allowed():
            return
        path = urllib.parse.urlsplit(self.path).path

        def action():
            body = json.loads(data or b"{}")
            if path == "/api/windows/answer":
                return self.app.answer(body)
            if path == "/api/windows/hello":
                return self.app.hello(body)
            return self.app.act(path.removeprefix("/api/"), body)
        self.reply(action)


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client):
        if not isinstance(sys.exc_info()[1], (ConnectionError, TimeoutError)):
            super().handle_error(request, client)


def main():
    port, address = int(sys.argv[1]), sys.argv[2]
    os.makedirs(f"{STATE}/logs", exist_ok=True)
    if NATIVE:
        log = f"{STATE}/logs/server.log"
        sys.stdout = sys.stderr = open(log, "a" if os.path.isfile(log) and os.path.getsize(log) < 500_000 else "w", encoding="utf-8", buffering=1)
    end_earlier(f"{STATE}/server.pid")
    if NATIVE:
        hold_children()
    app = App()
    Handler.app, Handler.key = app, os.environ["XR_KEY"]
    Handler.hosts = {"localhost", "127.0.0.1", *(subprocess.run(["hostname", "-I"], capture_output=True, text=True).stdout.split() if address == "0.0.0.0" else [])}
    server = Server((address, port), Handler)
    port = server.server_address[1]

    def stop(*_):
        def finish():
            job = app.job
            if job:
                job.cancel()
                for _ in range(100):
                    if app.job is not job:
                        break
                    time.sleep(0.1)
            os._exit(0)
        threading.Thread(target=finish).start()
    for number in (signal.SIGTERM, signal.SIGINT, *([] if NATIVE else [signal.SIGHUP])):
        signal.signal(number, stop)

    if NATIVE and "XR_WINDOW" in os.environ:
        if not app.config.get("output"):
            app.hello({"output": desktop.default_output()})
        desktop.listen(stop)
        desktop.say(f"ready {port}")
        print(f"{time.strftime('%Y-%m-%d %H:%M:%S')} XRecomp360 {version()} is ready", flush=True)
        return server.serve_forever()

    def watch():
        """Ends the work when the window on Windows is gone or never came, so that nothing keeps running unseen. XR_ALONE is for tests."""
        # It counts its own looks and not the time: when the PC wakes up, hours can have passed in which nobody could answer.
        last, looks = None, 0
        while True:
            time.sleep(10)
            seen = app.windows["seen"]
            looks = 0 if app.open_request or seen != last else looks + 1
            last = seen
            if looks >= 18 and not os.environ.get("XR_ALONE"):
                print("The window of the launcher does not ask anymore, so the app ends.", flush=True)
                return stop()
    threading.Thread(target=watch, daemon=True).start()
    print(f"XRecomp360 {version()} is ready on {address}:{port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
