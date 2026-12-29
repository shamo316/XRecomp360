"""Checks the version numbers of games against the table that the Mac app's tests use too. It needs no tools: python3 test_versions.py"""
import json, os, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
os.environ["XR_STATE"] = state = tempfile.mkdtemp(prefix="xr-versions-")
sys.path.insert(0, os.path.join(HERE, "..", "app", "engine"))
import gameversion  # noqa: E402

with open(os.path.join(HERE, "..", "..", "Tests", "game-versions.json"), encoding="utf-8") as f:
    table = json.load(f)
for app, last, number in table["numbers"]:
    found = gameversion.following(app, last)["number"]
    assert found == number, f"{app} after {last}: {found}, not {number}"
for app, number, running, text, hint in table["texts"]:
    made = {"number": number, "app": app}
    assert (gameversion.text(made), gameversion.hint(made, running)) == (text, hint), f"{made} in {running}: {gameversion.text(made)}, {gameversion.hint(made, running)}"
last = None
for app in ["0.6.1"] * 250 + ["0.6.0", "unknown", "0.6.2", "0.6.9"] + ["0.6.10"] * 150 + ["0.7.0", "1.0.0"]:
    number = gameversion.following(app, last)["number"]
    assert last is None or gameversion.value(number) > gameversion.value(last), f"{number} is not higher than {last}"
    last = number
assert gameversion.of("PPSA90001") == gameversion.UNCOUNTED
gameversion.keep("PPSA90001", gameversion.following("0.6.1", None))
gameversion.keep("PPSA90002", gameversion.following("0.6.1", "01.006.100"))
assert [gameversion.of(f"PPSA9000{n}")["number"] for n in (1, 2, 3)] == ["01.006.100", "01.006.101", "01.000.000"]
os.remove(os.path.join(state, "versions.json")), os.rmdir(state)
print(f"All {len(table['numbers']) + len(table['texts'])} lines of the table are right, and a number never goes down")
