"""Small updates of games: only the program and the settings, which the game that is installed from its .pkg finds on the PS5's storage and starts in place of its
own. xrecomp360-ps5-runtime/rexglue/app/update.h is the PS5's side. The record goes by the app id and stays when a project is removed, like the one of
gameversion.py. It never goes into a problem report."""
import importlib.util, os, random, re, shutil, threading

import disc
from base import STATE, TOOLS, AppError, read_json, read_record, remove, rename, write_record

FOLDER = "/data/xrecomp360/updates"  # on the PS5
FILES = ("update.prx", "settings.txt", "names.bin")
CONVERTER = f"{TOOLS}/host/ps5-update-tool.exe"
HOW_TO = "How to use this update.txt"
lock = threading.Lock()


# The record

def records():
    return read_json(os.path.join(STATE, "updates.json"), {})


def record(app_id):
    """maker, last: the highest number so far. packed: the program of the last finished .pkg. update: the last update, folder: where it lies.
    settings: those that the last .pkg or update holds."""
    return records().get(app_id, {})


def keep(app_id, **values):
    with lock:
        path = os.path.join(STATE, "updates.json")
        everything = read_record(path)
        write_record(path, {**everything, app_id: {**everything.get(app_id, {}), **values}})


def next_program(app_id, info):
    """The next program of a game. Its number counts only when the .pkg or the update is finished. The maker is another one for each game."""
    known = read_record(os.path.join(STATE, "updates.json")).get(app_id, {})  # another maker or a lower number would not fit the installed game
    return {"number": known.get("last", 0) + 1, "maker": known.get("maker") or random.SystemRandom().randint(1, 99_999_999),
            "title_id": (info.get("title_id") or "0").upper().zfill(8), "game": info["sha256"][:16].upper()}


def contents(project, modules=None):
    """What an update cannot change. `modules`: the checksums of default.xex and the DLL files, which are known after reading the game."""
    found = {"name": project.name, "discs": [f"{d.get('game') or ''} {d['program'] if i == 0 else d['number']}" for i, d in enumerate(project.discs)],
             "add_ons": sorted([os.path.basename(one["path"]), one["size"]] for one in project.add_ons)}
    return {**found, "modules": modules} if modules is not None else found


def keep_package(project, program, modules):
    keep(project.app_id, maker=program["maker"], last=program["number"], update=None, folder=None, settings=project.settings,
         packed={"number": program["number"], "title_id": program["title_id"], "game": program["game"], "contents": contents(project, modules)})


# When there can be no update

NEW = "This change needs a new .pkg"


def refusal(project, program=None, modules=None):
    """The reason as (title, text, whether a new .pkg helps), or None. It is cheap without `program` and `modules`, which are known after reading the game."""
    packed = record(project.app_id).get("packed")
    if not packed:
        return ("Needs one full .pkg first", "This game was made before XRecomp360 v0.6.1, so it does not look for updates yet. Make a new .pkg and install it once. After that, small updates work.", True)
    then, now = packed["contents"], contents(project, modules)
    if now["discs"] != then["discs"] or modules is not None and modules != then["modules"] or program and (program["title_id"], program["game"]) != (packed["title_id"], packed["game"]):
        return (NEW, "The game files are not the ones that the .pkg was made from.", True)
    if now["add_ons"] != then["add_ons"]:
        return (NEW, "The add-ons (DLC) changed, and an update can’t hold them.", True)
    if now["name"] != then["name"]:
        return (NEW, "The name changed. The PS5 takes the name and picture from the .pkg.", True)
    if not os.path.isfile(CONVERTER):
        return ("Small updates are not set up", "One tool is missing. Choose Continue Setup. Making a .pkg still works.", False)
    return None


def require(project, program=None, modules=None):
    found = refusal(project, program, modules)
    if found:
        raise AppError(found[0], found[1])
    return record(project.app_id)["packed"]


# The folder for the PS5

TEXT = """Update {number} for {name}

It renews the program and the settings of the game. The game must be installed from the .pkg that XRecomp360 made last, on the same computer.
It holds code made from your game. It is for your own console and not for sharing.

1. Close the game on the PS5.
2. Copy the folder {app_id} into this folder on the PS5, with PS5Upload or an FTP program:
   {place}/
   If there is a folder {app_id} already, put the new files into it.
3. Wait until everything is copied, then start the game.
4. A message says "update {number} started". If it says "installed program started", a second message says why the update was not used.
   If the console refused it, set the permissions of update.prx in the folder update-{number} to 777 with PS5Upload, then start the game again.

Leave the folder on the PS5. The game loads the update from it at every start.
For the next update, close the game and copy the new folder the same way. You don't need to delete anything.

Only if you no longer want the update: close the game and delete the folder {app_id} in {place}/.
The game then starts the program from the .pkg again. Your saves are not in that folder.
If the PS5 says that permission is denied, set the permissions of that folder to 777 in PS5Upload first.

The name, the picture and the add-ons stay those of the .pkg.
"""


def is_ours(folder, app_id):
    """Only a folder that holds nothing but updates of this game may be replaced."""
    if os.path.islink(folder) or not os.path.isdir(folder) or not set(os.listdir(folder)) <= {app_id, HOW_TO}:
        return False
    inside = os.path.join(folder, app_id)
    names = os.listdir(inside) if os.path.isdir(inside) else []
    return all(name == "info.bin" or re.fullmatch(r"update-\d+", name) and set(os.listdir(os.path.join(inside, name))) <= set(FILES) for name in names)


def info(folder, app_id, program, base):
    """info.bin, written by the same code as for the Mac app."""
    found = importlib.util.spec_from_file_location("make_update_info", f"{TOOLS}/parts/tools/make_update_info.py")
    made = importlib.util.module_from_spec(found)
    found.loader.exec_module(made)
    return made.info(folder, app_id, int(program["title_id"], 16), int(program["game"], 16), program["maker"], base, program["number"])


def place(project, program, base, files, output):
    """Puts the finished program into a folder that can be copied to the PS5. It is complete before it gets its name."""
    app_id, number, settings = project.app_id, program["number"], project.settings
    old, target = record(app_id).get("folder"), os.path.join(output, f"Update for {disc.file_name(project.name)}")
    if os.path.lexists(target) and not is_ours(target, app_id):
        target += f" {app_id}"  # another game with this name, or something of the person's
        if os.path.lexists(target) and not is_ours(target, app_id):
            raise AppError("The update could not be put into its folder", f"There are other files in {target}.", "Move them to another place, then choose Make Update again.")
    new = target + "-unfinished"
    try:
        remove(new)
        inside = os.path.join(new, app_id, f"update-{number}")
        os.makedirs(inside)
        for name, source in files.items():
            shutil.copyfile(source, os.path.join(inside, name))
        # It takes the place of all settings in the .pkg, so it is there even when every switch is off.
        with open(os.path.join(inside, "settings.txt"), "w", encoding="utf-8", newline="\n") as f:
            f.writelines([f"# Settings of update {number}\n", *(f"{key}={value}\n" for key, value in sorted(settings.items()))])
        with open(os.path.join(new, app_id, "info.bin"), "wb") as f:
            f.write(info(os.path.join(new, app_id), app_id, program, base))
        with open(os.path.join(new, HOW_TO), "w", encoding="utf-8", newline="\r\n") as f:
            f.write(TEXT.format(number=number, name=project.name, app_id=app_id, place=FOLDER))
        remove(target)
        rename(new, target)
        if old and os.path.normcase(old) != os.path.normcase(target) and is_ours(old, app_id):
            remove(old)
    except (OSError, ValueError) as error:
        raise AppError("The update could not be put into its folder", str(error), "Check that the folder in Settings can be written to. If a file of the last update is open in another program, close it.")
    finally:
        remove(new)
    keep(app_id, maker=program["maker"], last=number, update=number, folder=target, settings=settings)
    return target


def ready(app_id):
    """The last update, while its folder is there and it fits the last .pkg."""
    known = record(app_id)
    number, packed, folder = known.get("update"), known.get("packed"), known.get("folder")
    if not number or not packed or not folder or number <= packed["number"]:
        return None
    paths = [os.path.join(folder, app_id, "info.bin"), *(os.path.join(folder, app_id, f"update-{number}", name) for name in FILES)]
    return {"number": number, "folder": folder, "size": sum(map(os.path.getsize, paths))} if all(map(os.path.isfile, paths)) else None


def switches_changed(project):
    """Whether the switches are others than in the last .pkg or update."""
    def used(settings):
        return {k: v for k, v in settings.items() if (k, v) not in (("hold_at_30", "0"), ("gpu.xenos.ps5_button_icons", "true"))}
    known = record(project.app_id).get("settings")
    return known is not None and used(known) != used(project.settings)
