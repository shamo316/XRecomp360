"""The projects. Each has a folder in Linux with project.json, the ReXGlue files in rexglue, and logs."""
import json, os, re, threading, uuid

import disc
from base import NATIVE, STATE, AppError, read_json, read_record, write_json, write_record

lock = threading.RLock()


def standard_app_id(project_id):
    """The same project always gets the same id, because the console keeps saves by it. The range is that of the Mac app."""
    number = 14695981039346656037
    for byte in uuid.UUID(project_id).bytes:
        number = (number ^ byte) * 1099511628211 % (1 << 64)
    return f"PPSA{90000 + number % 9000}"


def pedals(line):
    """The strengths of brake, throttle and buzz in the line `triggers` of settings.txt, or None for all that the PS5 program takes as off."""
    found = re.fullmatch(r"pedals\.([0-8])\.([0-8])\.([0-8])", line or "")
    return found and [int(number) for number in found.groups()]


def triggers_line(strengths):
    """The line for three strengths, or None to turn the triggers off."""
    if strengths is None:
        return None
    if not isinstance(strengths, list) or len(strengths) != 3 or not all(type(number) is int and 0 <= number <= 8 for number in strengths):
        raise AppError("The strengths of the triggers must be numbers from 0 to 8")
    return "pedals." + ".".join(map(str, strengths))


class Project:
    def __init__(self, data):
        self.data = data

    def __getattr__(self, name):
        try:
            return self.__dict__["data"][name]
        except KeyError:
            raise AttributeError(name)

    @property
    def folder(self):
        return os.path.join(STATE, "projects", self.data["id"][:8] if NATIVE else self.data["id"])  # Windows likes short paths

    @property
    def rex(self):
        return os.path.join(self.folder, "rexglue")

    @property
    def ps5(self):
        return os.path.join(self.rex, "ps5")

    @property
    def app(self):
        return os.path.join(self.ps5, self.data["app_id"])

    @property
    def logs(self):
        return os.path.join(self.folder, "logs")

    @property
    def add_ons(self):
        """The add-ons (DLC) that go into the package. Projects of version 0.5.9 and earlier have none."""
        return self.data.get("add_ons", [])

    def take_add_ons(self, found):
        """Adds what belongs to this game and gives back the rest."""
        other = [one for one in found if self.title_id and one["title_id"] != self.title_id.upper()]
        with lock:
            self.data["add_ons"] = disc.unique_add_ons(self.add_ons + [one for one in found if one not in other])
            self.save()
        return other

    @property
    def package_name(self):
        """[Game name]-[X360]-[PPSA90123].pkg, as on the Mac."""
        return f"[{disc.file_name(self.data['name'])}]-[X360]-[{self.data['app_id']}].pkg"

    def save(self):
        with lock:
            write_json(os.path.join(self.folder, "project.json"), self.data)

    # settings.txt, which the program on the console reads

    @property
    def settings(self):
        try:
            with open(os.path.join(self.ps5, "settings.txt"), encoding="utf-8") as f:
                return dict(line.strip().split("=", 1) for line in f if "=" in line)
        except OSError:
            return {}

    def set(self, key, value):
        """Without a value the line goes."""
        values = {k: v for k, v in {**self.settings, key: value}.items() if v is not None}
        os.makedirs(self.ps5, exist_ok=True)
        with open(os.path.join(self.ps5, "settings.txt"), "w", encoding="utf-8", newline="\n") as f:
            f.writelines(f"{k}={v}\n" for k, v in sorted(values.items()))

    # hints: what is known about functions of one executable

    def hints(self, module):
        return self.data["hints"].setdefault(module, {})

    def add_hints(self, module, new):
        for hint in new:
            self.hints(module)[str(hint["address"])] = hint
        self.save()

    def drop_hints(self, module, addresses):
        for address in addresses:
            self.hints(module).pop(str(address), None)
        self.save()


def projects():
    folder = os.path.join(STATE, "projects")
    found = [read_json(os.path.join(folder, name, "project.json")) for name in (sorted(os.listdir(folder)) if os.path.isdir(folder) else [])]
    return [Project(data) for data in found if data]


def identity(d):
    return f"{d['game']} {d['program']}" if d.get("game") and d.get("program") else None


def find(d):
    """The project of a disc that was read. Two games never count as one because of a file name."""
    known = identity(d)
    return next((p for p in projects() if known and identity(p.discs[0]) == known), None)


def create(name, kind, discs, info, title=None):
    with lock:
        ids, project_id = {p.app_id for p in projects()}, str(uuid.uuid4())
        known = read_record(os.path.join(STATE, "known.json"))
        app_id = known.get(identity(discs[0]))
        while app_id is None or app_id in ids:
            app_id = standard_app_id(project_id)
            if app_id in ids:
                project_id, app_id = str(uuid.uuid4()), None
        project = Project({"id": project_id, "name": name, "rex_name": disc.rex_name(name), "app_id": app_id, "title_id": info.get("title_id"), "game_title": title,
                           "kind": kind, "discs": discs, "modules": [], "hints": {}, "profiles": []})
        os.makedirs(project.logs, exist_ok=True)
        project.save()
        # A project that is made again gets the same id, so that the PS5 puts it in place of the earlier one.
        if identity(discs[0]):
            write_record(os.path.join(STATE, "known.json"), {**known, identity(discs[0]): app_id})
        return project
