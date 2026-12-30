"""Which version of XRecomp360 made a game, and the version number of its package, which the PS5 and other programs show.
GameVersion.swift of the Mac app has the same rule. Tests/game-versions.json checks both."""
import os, re, threading

from base import STATE, read_json, read_record, write_record

FIRST_COUNTED = "0.6.0"  # the first version that kept a record for everybody
UNCOUNTED = {"number": "01.000.000", "app": None}  # every package had this number before the app counted
lock = threading.Lock()


def value(number):
    m = re.fullmatch(r"([0-9]{2})\.([0-9]{3})\.([0-9]{3})", number or "")
    return int("".join(m.groups())) if m else None


def parts(app):
    m = re.fullmatch(r"([0-9]{1,2})\.([0-9]{1,3})(?:\.([0-9]{1,6}))?", app or "")
    return [int(part or 0) for part in m.groups()] if m else None


def following(app, last):
    """The number for the next package of a game. v0.6.1 begins at 01.006.100 and counts up by one each time it makes the same game.
    An update for the PS5 must have a higher number than the game it is for, so the number always rises, also when an older app makes the game.
    Each patch version has room for 100 packages, and the ones from 9 on share the last hundred. Whoever goes beyond that only gets a higher number."""
    known = parts(app)
    first = (1 + known[0]) * 1_000_000 + known[1] * 1_000 + min(known[2], 9) * 100 if known else 1_000_001
    n = max(first, (value(last) or -1) + 1)
    return {"number": f"{n // 1_000_000:02}.{n // 1_000 % 1_000:03}.{n % 1_000:03}", "app": app if known else None}


def text(made):
    return f"Made {'with XRecomp360 v' + made['app'] if made['app'] else 'before XRecomp360 v' + FIRST_COUNTED} ({made['number']})"


def hint(made, running):
    """Only when the app that runs is surely newer than the one that made the game."""
    now, then = parts(running), parts(made["app"])
    is_newer = now and (then < now if then else now >= parts(FIRST_COUNTED))
    return f"You can make it again with the newer v{running}." if is_newer else None


# The record goes by the app id, as the PS5 does, and stays when a project is removed. A project that is made again gets the same id.

def record():
    return read_json(os.path.join(STATE, "versions.json"), {})


def last_number(app_id):
    """The number of the last package, for the next one. It has to be right, so a record that cannot be read is an error."""
    return read_record(os.path.join(STATE, "versions.json")).get(app_id, {}).get("number")


def of(app_id):
    """For a game with a finished package."""
    return record().get(app_id) or UNCOUNTED


def keep(app_id, made):
    with lock:
        path = os.path.join(STATE, "versions.json")
        write_record(path, {**read_record(path), app_id: made})
