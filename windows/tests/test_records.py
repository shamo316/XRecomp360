"""Checks that the records of games and the queue outlive a full drive, a file that is in use and a damaged file. It needs no tools: python3 test_records.py"""
import builtins, contextlib, io, json, os, shutil, sys, tempfile, threading, time, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
state = tempfile.mkdtemp(prefix="xr-records-")
os.environ.update(XR_STATE=state, XR_TOOLS=os.path.join(state, "tools"), XR_APP=os.path.join(HERE, "..", "app"))
sys.path.insert(0, os.path.join(HERE, "..", "app", "engine"))
import base, gameupdates, gameversion, library, packager, server  # noqa: E402

real_open, real_sleep = builtins.open, time.sleep
base.time.sleep = lambda seconds: None if threading.current_thread() is threading.main_thread() else real_sleep(seconds)


@contextlib.contextmanager
def in_use(name, times):
    """Another program holds a file for so many tries to read it."""
    left = [times]

    def blocked(path, mode="r", *more, **options):
        if str(path).endswith(name) and "w" not in mode and left[0]:
            left[0] -= 1
            raise PermissionError(13, "in use")
        return real_open(path, mode, *more, **options)
    builtins.open = blocked
    try:
        yield
    finally:
        builtins.open = real_open


gameupdates.keep("PPSA90001", maker=5, last=7), gameupdates.keep("PPSA90002", maker=6, last=3)
with in_use("updates.json", 1):
    gameupdates.keep("PPSA90002", last=4)
expected = {"PPSA90001": {"maker": 5, "last": 7}, "PPSA90002": {"maker": 6, "last": 4}}
assert gameupdates.records() == expected
with in_use("updates.json", 99):
    for work in (lambda: gameupdates.keep("PPSA90002", last=5), lambda: gameupdates.next_program("PPSA90001", {"sha256": "A" * 64})):
        try:
            work()
            raise SystemExit("A record that cannot be read has to stop the work")
        except base.AppError as error:
            assert "cannot be read" in error.title
assert gameupdates.records() == expected
path = os.path.join(state, "updates.json")
with open(path, "w") as f:
    f.write("{\"PPSA9")
assert gameupdates.next_program("PPSA90001", {"sha256": "A" * 64})["number"] == 8 and os.path.exists(path + ".damaged")
gameupdates.keep("PPSA90002", last=5)
assert gameupdates.record("PPSA90001") == expected["PPSA90001"] and gameupdates.record("PPSA90002")["last"] == 5
gameversion.keep("PPSA90001", {"number": "01.006.100", "app": "0.6.1"})
with in_use("versions.json", 2):
    gameversion.keep("PPSA90002", {"number": "01.006.101", "app": "0.6.1"})
assert gameversion.last_number("PPSA90001") == "01.006.100" and gameversion.last_number("PPSA90003") is None


def game(name):
    return library.create(name, "image", [{"path": name, "number": 1, "count": 1, "game": name, "program": name}], {"title_id": "00000001"}, name)


first, second = game("A"), game("B")
shutil.rmtree(os.path.join(state, "projects"))
with in_use("known.json", 1):
    assert game("A").app_id == first.app_id, "a game that is made again keeps its app id"
second = game("B")
first = next(p for p in library.projects() if p.name == "A")

# The name in game.log must not be that of somebody's folder.
assert first.title_for_log == "A"
for path, title, wanted in (("/x/Bobs_games", "Example", "Example"), ("/x/Bobs_games", None, ""), ("/x/Bobs_games/", "Example", "Example")):
    one = library.Project({**first.data, "kind": "folder", "name": "Bobs games", "game_title": title, "discs": [{"path": path}]})
    assert one.title_for_log == wanted, (path, one.title_for_log)

package, is_full = os.path.join(state, "x.pkg"), [False]
real_write = server.write_json


class Packager:
    def __init__(self, *more):
        pass

    def make(self, is_update):
        with real_open(package, "w") as f:
            f.write("x")
        is_full[0] = True
        return package


def write(path, value):
    if is_full[0]:
        raise OSError(28, "No space left on device")
    real_write(path, value)


packager.Packager, server.write_json = Packager, write
app = server.App()

# The order of the page Game Updates: an update, a failed try and a moved .pkg change nothing.
app.config["output"], entry = os.path.join(state, "out"), {"id": first.id, "state": "done", "finished": 500.0, "notes": []}
os.makedirs(app.output)
packed = os.path.join(app.output, first.package_name)
with real_open(packed, "w") as f:
    f.write("x")
os.utime(packed, (400, 400))
gameversion.keep(first.app_id, {"number": "01.006.000", "app": "0.6.0"})  # as v0.6.0 wrote it
assert app.finished_at(first, entry) == 500
entry.update(state="waiting", before=app.finished_part(entry))
assert app.finished_at(first, entry) == 500, "an update waits"
for how in ("done", "cancelled", "failed"):
    app.after_update(entry, how)
    assert app.finished_at(first, entry) == 500, "the update ended"
    entry["before"] = app.finished_part(entry)
app.after_update(entry, "done")
assert app.finished_at(first, {"state": "new", "earlier": app.finished_part(entry)}) == 500
assert app.finished_at(first, {"state": "failed", "finished": 900.0}) == 400, "the date of the file, not of the failed try"
os.remove(packed)
assert app.finished_at(first, {"state": "failed", "finished": 900.0}) is None
gameversion.keep(first.app_id, {"number": "01.006.100", "app": "0.6.1", "finished": 600.0})
for one in (entry, {"state": "new"}, {"state": "failed", "finished": 900.0}, {"state": "running", "before": app.finished_part(entry)}):
    assert app.finished_at(first, one) == 600, "the record of a finished .pkg wins"
assert gameversion.text(gameversion.of(first.app_id)) == "Made with XRecomp360 v0.6.1 (01.006.100)" and gameversion.last_number(first.app_id) == "01.006.100"
was, server.NATIVE = server.NATIVE, True
assert app.about_updates(first, entry)["finished_at"] == 600 and not app.about_updates(second, entry)["listed"]
server.NATIVE = was
del app.config["output"]

server.tools.is_ready = lambda: True  # the runtime is only in the finished app
# The title on the icon is off for every game, also for one of an earlier version, and the choice is kept without a line in settings.txt.
app.queue = [{"id": first.id, "state": "new", "error": None, "notes": [], "result": None}]
assert "names_icon" not in first.data and app.state()["queue"][0]["named"] is False
for chosen in (True, False, True):
    app.act("edit", {"id": first.id, "named": chosen})
    again = next(p for p in library.projects() if p.id == first.id)
    assert app.state()["queue"][0]["named"] is chosen and again.names_icon is chosen and not again.settings, "after a restart"
app.act("edit", {"id": first.id, "hold": True})
assert next(p for p in library.projects() if p.id == first.id).names_icon, "another switch leaves it alone"

# The picture is set in the game. A line of an earlier version stays as it is, the page has no switch for it, and the app writes none.
picture = {"gpu.xenos.present_sharp": "true", "gpu.anisotropic_override": "5", "gpu.xenos.swap_post_effect": "fxaa"}
old = next(p for p in library.projects() if p.id == first.id)
for had in (picture, {}):
    for key in picture:
        old.set(key, had.get(key))
    for sent in ({"sharp": True, "edges": True}, {"sharp": False, "edges": False}, {"hold": True}, {"buttons": True}):
        app.act("edit", {"id": first.id, **sent})
        now = next(p for p in library.projects() if p.id == first.id).settings
        assert {k: v for k, v in now.items() if k in picture} == had, (sent, now)
assert not {"sharp", "edges"} & set(app.state()["queue"][0])

app.queue = [{"id": p.id, "state": "waiting", "error": None, "notes": [], "result": None} for p in (first, second)]
with contextlib.redirect_stderr(io.StringIO()):
    app.changed()
    for _ in range(100):
        if all(entry["state"] == "done" for entry in app.queue) and not app.now:
            break
        real_sleep(0.05)
    real_sleep(0.2)
assert [entry["state"] for entry in app.queue] == ["done", "done"], app.queue
assert app.save_error["title"] == "The list of games could not be saved"
json.dumps(app.save_error)
is_full[0] = False
app.save()
assert app.save_error is None
with zipfile.ZipFile(app.report()) as z:
    assert f"  A, title ID 00000001, a, {first.app_id}\n" in z.read("about.txt").decode(), "the report names the games"
shutil.rmtree(state)
print("The records and the queue outlive a full drive, a file that is in use and a damaged file")
