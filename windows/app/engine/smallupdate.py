"""Small updates: only the program of a game, which the installed .pkg finds in /data on the PS5 and starts in place of its own (PS5Update of the Mac app).
xrecomp360-ps5-runtime/rexglue/app/update.h is the PS5's side. The record goes by the app id, like the one of gameversion.py."""
import hashlib, os, shutil, struct, threading

import disc
from base import STATE, AppError, read_json, remove, rename, write_json

FOLDER = "/data/xrecomp360/updates"  # on the PS5
FILES = ("update.prx", "names.bin", "info.bin")  # the last one is written last, there and here
AGAIN = "Choose Make Again and install the new .pkg. Later updates then fit it."
lock = threading.Lock()


def record(app_id):
    """last: the highest number so far. packed: the program in the last finished .pkg. update: the last update for it."""
    return read_json(os.path.join(STATE, "programs.json"), {}).get(app_id, {})


def keep(app_id, **values):
    path = os.path.join(STATE, "programs.json")
    with lock:
        everything = read_json(path, {})
        known = {**everything.get(app_id, {}), **values}
        write_json(path, {**everything, app_id: {k: v for k, v in known.items() if v is not None}})


def next_program(app_id, info):
    """The next program of a game. An update must have a higher number than the installed program."""
    return {"number": record(app_id).get("last", 0) + 1, "title": (info.get("title_id") or "0").upper().zfill(8), "game": info["sha256"][:16].upper()}


def require_fit(app_id, program):
    packed = record(app_id).get("packed")
    if not packed:
        raise AppError("This game has no .pkg that takes updates", "Its .pkg was made before games looked for updates.", AGAIN)
    if (packed["title"], packed["game"]) != (program["title"], program["game"]):
        raise AppError("The update would not fit the installed game", "The .pkg was made from another default.xex than the one that is chosen now.", AGAIN)
    return packed


def info_file(app_id, program, base, size, checksum):
    """struct UpdateInfo. `base` is the oldest installed program that it fits."""
    data = struct.pack("<8sII16sQIIQ32sI", b"XRUPDATE", 2, int(program["title"], 16), app_id.encode(), int(program["game"], 16), base, program["number"], size, checksum, 0)
    check = 2166136261
    for byte in data:
        check = (check ^ byte) * 16777619 & 0xFFFFFFFF
    return data + struct.pack("<I", check)


def checksum(path):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        while block := f.read(1 << 20):
            digest.update(block)
    return digest.digest()


def folder_name(name):
    return f"Update for {disc.file_name(name)}"


def ready(app_id):
    """The last update, while its folder is there and it fits the last .pkg."""
    known = record(app_id)
    update, packed = known.get("update"), known.get("packed")
    if update and packed and update["number"] > packed["number"] and all(os.path.isfile(os.path.join(update["folder"], app_id, name)) for name in FILES):
        return update
    return None


def is_ours(folder, app_id):
    """Only a folder that holds nothing but an update of this game may be replaced."""
    if os.path.islink(folder) or not os.path.isdir(folder):
        return False
    inside = os.path.join(folder, app_id)
    return set(os.listdir(folder)) <= {app_id, HOW_TO} and (not os.path.isdir(inside) or set(os.listdir(inside)) <= set(FILES))


HOW_TO = "How to use this update.txt"
TEXT = """Update {number} for {name}

It renews the program of the game. The game itself must be installed from the .pkg that XRecomp360 made last.
It holds code made from your game. It is for your own PS5 and not for sharing.

1. Close the game on the PS5.
2. Copy the folder {app_id} into this folder on the PS5, with PS5Upload or an FTP program:
   {place}/
   The game makes that folder at its first start. If there is a folder {app_id} already, replace the files in it.
3. Wait until everything is copied, then start the game.
4. A message says "update {number} started". If it says "installed program started", a second message says why the update was not used.

To go back to the installed program, close the game and delete the folder {app_id} on the PS5. Your saves are not in it.
If the PS5 says that permission is denied, set the permissions of the folder to 777 in PS5Upload first.

The name, the picture, the settings and the add-ons of the game stay those of the .pkg.
"""


def place(name, app_id, program, base, files, output):
    """Puts the finished program into a folder that can be copied to the PS5, and gives back what the record keeps."""
    old, target = record(app_id).get("update"), os.path.join(output, folder_name(name))
    if os.path.lexists(target) and not is_ours(target, app_id):
        target += f" {app_id}"  # another game with this name, or something of the person's
        if os.path.lexists(target) and not is_ours(target, app_id):
            raise AppError("The update could not be put into its folder", f"There are other files in {target}.", "Move them to another place, then choose Make Update again.")
    new = target + "-unfinished"
    try:
        remove(new)
        os.makedirs(os.path.join(new, app_id))
        for file, source in files.items():
            shutil.copyfile(source, os.path.join(new, app_id, file))
        size, first = os.path.getsize(files["update.prx"]), checksum(files["update.prx"])
        if checksum(os.path.join(new, app_id, "update.prx")) != first:
            raise OSError("The copy of the update is not the same")
        with open(os.path.join(new, app_id, "info.bin"), "wb") as f:
            f.write(info_file(app_id, program, base, size, first))
        with open(os.path.join(new, HOW_TO), "w", encoding="utf-8", newline="\r\n") as f:
            f.write(TEXT.format(number=program["number"], name=name, app_id=app_id, place=FOLDER))
        if os.path.lexists(target):
            remove(target)
        rename(new, target)
        # A game that got another name leaves the update with the old one behind.
        if old and os.path.normcase(old["folder"]) != os.path.normcase(target) and is_ours(old["folder"], app_id):
            remove(old["folder"])
    except OSError as error:
        raise AppError("The update could not be put into its folder", str(error), "Check that the folder in Settings can be written to. If a file of the last update is open in another program, close it.")
    finally:
        if os.path.isdir(new):
            remove(new)
    whole = sum(os.path.getsize(os.path.join(target, app_id, file)) for file in FILES)
    return {"number": program["number"], "folder": target, "size": whole}
