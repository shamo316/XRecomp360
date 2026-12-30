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
server.tools.is_ready = lambda: True  # the runtime is only in the finished app
with zipfile.ZipFile(app.report()) as z:
    assert f"  A, title ID 00000001, a, {first.app_id}\n" in z.read("about.txt").decode(), "the report names the games"
shutil.rmtree(state)
print("The records and the queue outlive a full drive, a file that is in use and a damaged file")
