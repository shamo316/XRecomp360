"""Recognises a game, checks a disc image, and finds a name. The rules are those of the Mac app (GameSourceDetector, DiscImageChecker, ProjectNaming)."""
import os, re, struct

from base import AppError, size_text

MAGIC = b"MICROSOFT*XBOX*MEDIA"
# Start positions of the game partition in ReXGlue 0.16.1, src/filesystem/gdfx.cpp. The text is in sector 32 of it.
OFFSETS = (0x0, 0xFB20, 0x20600, 0x2080000, 0xFD90000)
SECTOR, LARGEST_LIST = 2048, 32 << 20


def detect(path):
    """'folder', 'package' or 'image'."""
    if not os.path.exists(path):
        raise AppError("The game was not found", f"There is nothing at {path}.", "Choose the game again. If it is on a USB drive, check that the drive is connected.")
    if os.path.isdir(path):
        if not any(name.lower() == "default.xex" for name in os.listdir(path)):
            raise AppError("There is no default.xex in this folder", path, "Choose the folder that has default.xex at its top, or the disc image.")
        return "folder"
    try:
        with open(path, "rb") as f:
            start = f.read(4)
            if start in (b"CON ", b"LIVE", b"PIRS"):
                return "package"
            for offset in OFFSETS:
                f.seek(offset + 0x10000)
                if f.read(len(MAGIC)) == MAGIC:
                    return "image"
    except OSError as error:
        raise AppError("The file could not be read", str(error), "Check that Windows lets you open the file.")
    if start in (b"XEX1", b"XEX2"):
        raise AppError("This is one file of a game", os.path.basename(path), "Choose the folder that contains it, or the disc image.")
    raise AppError("This file is not a game that XRecomp360 knows", f"{os.path.basename(path)} is not an Xbox 360 disc image or package.", "Choose an .iso of an Xbox 360 game, a package, or a folder with the game's files.")


def check_image(path):
    """Refuses an image whose end is missing. Returns the names of .xex files that do not start like a program."""
    name = os.path.basename(path)
    again = "Copy the disc image again, or make it again from your own disc. Then choose it again."
    damaged = AppError("The disc image is damaged", f"The list of files in “{name}” cannot be read.", again)
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        def read(offset, count):
            f.seek(offset)
            data = f.read(count) if offset + count <= size else b""
            if len(data) != count:
                raise AppError("The disc image is not complete", f"“{name}” has {size_text(size)}, and the files in its list need at least {size_text(offset + count)}. The end is missing, as after a copy that was interrupted.", again)
            return data
        start = None
        for offset in OFFSETS:
            f.seek(offset + 0x10000)
            if f.read(len(MAGIC)) == MAGIC:
                start = offset
                break
        if start is None:
            return []
        folders, seen, needed, programs = [struct.unpack("<II", read(start + 0x10000 + 20, 8))], set(), 0, []
        if not 13 <= folders[0][1] <= LARGEST_LIST:
            raise damaged
        while folders:
            sector, length = folders.pop()
            if sector in seen:
                raise damaged
            seen.add(sector)
            place = start + sector * SECTOR
            listing = read(place, min(length, LARGEST_LIST))

            # ReXGlue also takes an entry behind the length that its folder gives.
            def part(offset, count):
                return listing[offset:offset + count] if offset + count <= len(listing) else read(place + offset, count)
            entries, known = [0], set()
            while entries:
                entry = entries.pop()
                if entry in known:
                    raise damaged
                known.add(entry)
                item = part(entry, 14)
                left, right, at, bytes_, flags, letters = struct.unpack("<HHIIBB", item)
                if letters == 0 or item == b"\xff" * 14:
                    raise damaged
                entries += [side * 4 for side in (left, right) if side]
                if not bytes_:
                    continue
                if flags & 0x10:
                    folders.append((at, bytes_))
                else:
                    needed = max(needed, start + at * SECTOR + bytes_)
                    title = part(entry + 14, letters).decode("utf-8", "replace")
                    if title.lower().endswith(".xex"):
                        programs.append((title, start + at * SECTOR))
        if needed > size:
            read(needed - 1, 1)
        return sorted(title for title, at in programs if read(at, 4) not in (b"XEX1", b"XEX2"))


def image_warning(path):
    bad = check_image(path)
    return bad and f"“{os.path.basename(path)}” may be damaged: {', '.join(bad[:4])} {'does' if len(bad) == 1 else 'do'} not start like a program of the Xbox 360. If the game does not work, make the disc image again."


def tidied(name):
    """The name of a game without what collections add to file names."""
    text = re.sub("[®™©]", "", name)
    text = re.sub(r"\s*(\([^()]*\)|\[[^\[\]]*\])", " ", text)
    if " " not in text.strip():
        text = re.sub(r"[_.]+", " ", text)
    text = " ".join(text.split()).strip(" -_")
    match = re.fullmatch(r"([^,]+), (The|A|An)( - .+)?", text)
    if match:
        text = f"{match[2]} {match[1]}{match[3] or ''}"
    return text if any(c.isalnum() for c in text) else None


def name_of(path, kind, title=None):
    """A file name is usually the full name. The title in the game is only used when the file is called disc1 or has the number of a package."""
    name = os.path.basename(path.rstrip("/"))
    if kind != "folder":
        for ending in (".iso", ".xiso", ".xex"):
            if name.lower().endswith(ending):
                name = name[:-len(ending)]
    name = tidied(name) or name
    general = {"game", "games", "disc", "disk", "dvd", "image", "iso", "xiso", "xbox", "default", "files", "data", "extracted", "new", "folder", "untitled"}
    words = [word.strip("0123456789") for word in re.split(r"[^\w]|_", name.lower())]
    if title and (re.fullmatch(r"[0-9A-Fa-f]{8,}", name) or not any(len(word) > 2 and word not in general for word in words)):
        return title
    return name


def rex_name(name):
    """The name for ReXGlue: the part before the first " - " with only a-z, 0-9 and _."""
    kept = re.sub(r"[^a-z0-9_]", "", name.split(" - ")[0].lower())
    trimmed = kept.lstrip("_")
    if not trimmed:
        return "game"
    return kept if kept[0].isalpha() else "game_" + trimmed


def disc_of(path, info):
    """What an executable says about its disc. Some games leave the numbers at zero."""
    count, number = info.get("disc_count") or 1, info.get("disc") or 1
    several = count > 1 and 1 <= number <= count
    return {"path": path, "number": number if several else 1, "count": count if several else 1,
            "game": f"{info['title_id']} {info.get('version') or ''}" if info.get("title_id") else None, "program": info.get("section_digest") or info["sha256"]}


def same_game(a, b):
    return a["count"] > 1 and a["count"] == b["count"] and a["game"] is not None and a["game"] == b["game"]


def missing_discs(discs):
    count = discs[0]["count"] if discs else 1
    return [n for n in range(1, count + 1) if count > 1 and all(d["number"] != n for d in discs)]


def file_name(title):
    """A name that Windows and the FAT and exFAT drives for the console accept."""
    text = re.sub(r"\s*:\s+", " - ", title)
    text = re.sub(r'[?*"<>]', "", re.sub(r"[/\\:|]", "-", text)).replace("[", "(").replace("]", ")")
    text = " ".join("".join(" " if ord(c) < 32 or ord(c) == 127 else c for c in text).split())
    while len(text.encode()) > 150:
        text = text[:-1]
    return text.strip() or "Game"


# Add-ons (DLC), with the rules of AddOnReader.swift. Only the header and the list of files are read, and never what is in them.

BLOCK, ADD_ON_KIND = 0x1000, 2  # content for a game that the person got in the shop; the other kinds are saves, updates, whole games and more
ADD_ON_HINT = "Choose the add-on as it was on the hard disk of the Xbox 360, or the folder with it."


def is_add_on(path):
    """Also true for one that a game could not use."""
    try:
        with open(path, "rb") as f:
            return is_add_on_head(f.read(0x1800))
    except OSError:
        return False


def is_add_on_head(head):
    return len(head) == 0x1800 and head[:4] in (b"CON ", b"LIVE", b"PIRS") and int.from_bytes(head[0x344:0x348], "big") == ADD_ON_KIND


def add_on_name(head):
    """The English name, or the first one there is."""
    for start in range(0x411, 0x411 + 0x900, 0x100):
        letters = head[start:start + 0x100].decode("utf-16-be", "replace").split("\0")[0]
        if letters.split():
            return " ".join(letters.split())
    return None


def read_add_on(path):
    """None for a file that is no add-on. It refuses an add-on that a game could not use."""
    file = os.path.basename(path)
    with open(path, "rb") as f:
        head = f.read(0x1800)
        if not is_add_on_head(head):
            return None
        size = f.seek(0, 2)
    number, name = lambda at: int.from_bytes(head[at:at + 4], "big"), add_on_name(head) or file
    # ReXGlue uses only this form without unpacking it first. The other one is for whole games.
    if number(0x3A9):
        raise AppError(f"“{name}” has a form that the app cannot use", f"{file} is a package in several files.", "Leave this add-on out.")
    # A name of the console has 42 characters. A longer one would be cut, and the game could not open the add-on.
    if len(file.encode()) > 42:
        raise AppError(f"The file name of “{name}” is too long", f"{file} has more than the 42 characters that a game can ask for.", "Give the file its first name again, which has 42 characters or less.")
    needed = (number(0x340) + BLOCK - 1) // BLOCK * BLOCK + number(0x395) * BLOCK
    if size < needed:
        raise AppError(f"“{name}” is not complete", f"{file} has {size_text(size)} and needs {size_text(needed)}. The end is missing, as after a copy that was interrupted.", "Copy the add-on again.")
    return {"path": path, "title_id": f"{number(0x360):08X}", "name": name, "size": size}


def unique_add_ons(add_ons):
    """The first one of each file name, because all of them go into one folder, and a game asks for an add-on by that name."""
    found = {}
    for one in add_ons:
        found.setdefault(os.path.basename(one["path"]).lower(), one)
    return list(found.values())


def find_add_ons(paths):
    """Goes through folders too. Gives the add-ons, and why others cannot be used. A file that is no package is only a problem when it was chosen itself."""
    found, problems = [], []

    def take(path, chosen):
        try:
            one = read_add_on(path)
            if one:
                found.append(one)
            elif chosen:
                problems.append(AppError(f"“{os.path.basename(path)}” is not an add-on", "It is not a package of the Xbox 360 with content for a game.", ADD_ON_HINT))
        except AppError as error:
            problems.append(error)
        except OSError as error:
            problems.append(AppError(f"“{os.path.basename(path)}” could not be read", str(error), ADD_ON_HINT))
    for path in paths:
        if not os.path.isdir(path):
            take(path, True)
            continue
        inside = []
        for place, folders, names in os.walk(path):
            folders[:] = [name for name in folders if not name.startswith(".")]
            inside += [os.path.join(place, name) for name in names if not name.startswith(".")]
        for file in sorted(inside):
            take(file, False)
    return unique_add_ons(found), problems


def add_on_programs(path):
    """The programs in an add-on. The code of a game is translated on this PC, and that of an add-on is not."""
    names = []
    try:
        with open(path, "rb") as f:
            head = f.read(0x400)
            if len(head) < 0x400:
                return []
            start = (int.from_bytes(head[0x340:0x344], "big") + BLOCK - 1) // BLOCK * BLOCK
            # The numbers of this part have their lowest byte first. One table of checksums comes before each 170 blocks, and two in a package that can be written.
            tables, count, first = 1 if head[0x37B] & 1 else 2, int.from_bytes(head[0x37C:0x37E], "little"), int.from_bytes(head[0x37E:0x381], "little")
            for index in range(first, first + min(count, 1024)):
                place = index + (index // 170 + 1) * tables + ((index // 28_900 + 1) * tables if index >= 170 else 0) + (tables if index >= 28_900 else 0)
                f.seek(start + place * BLOCK)
                block = f.read(BLOCK)
                if len(block) < BLOCK:
                    break
                for at in range(0, BLOCK, 64):
                    flags = block[at + 0x28]
                    if 0 < flags & 0x3F <= 40 and not flags & 0x80:
                        names.append(block[at:at + (flags & 0x3F)].decode("utf-8", "replace"))
    except OSError:
        return []
    return sorted(name for name in names if name.lower().endswith((".xex", ".dll", ".xexp")))
