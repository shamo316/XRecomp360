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
