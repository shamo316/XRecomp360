"""Takes made-up games through the whole engine in Linux, with the real tools, to a checked .pkg. It holds no part of a real game.
usage: test_game.py <folder with make_synthetic_xex.py> [quick], with XR_APP, XR_TOOLS and XR_STATE set. "quick" stops before the PS5 program."""
import json, os, re, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(os.environ["XR_APP"], "engine"), HERE]
import disc, library, packager  # noqa: E402
from base import AppError, Job, hexa  # noqa: E402
from make_image import make  # noqa: E402

XEX, QUICK = os.path.join(sys.argv[1], "make_synthetic_xex.py"), "quick" in sys.argv
work = tempfile.gettempdir()
checks = 0


def check(is_right, text):
    global checks
    checks += 1
    print("ok  " if is_right else "FAIL", text, flush=True)
    if not is_right:
        sys.exit(1)


def game(name, files, image=True):
    """`files` has a path and the mode of make_synthetic_xex.py, or its content."""
    folder = os.path.join(work, name)
    for path, mode in files.items():
        target = os.path.join(folder, path)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        if isinstance(mode, bytes):
            with open(target, "wb") as f:
                f.write(mode)
        else:
            subprocess.run([sys.executable, XEX, target, *mode.split()], check=True, stdout=subprocess.DEVNULL)
    if not image:
        return folder
    make(folder, folder + ".iso")
    return folder + ".iso"


def project(*paths):
    found = []
    for path in paths:
        kind = disc.detect(path)
        if kind == "image":
            disc.check_image(path)
        info = packager.read_info(Job(), path)
        found.append((disc.disc_of(path, info), kind, info))
    first, kind, info = found[0]
    return library.create(disc.name_of(paths[0], kind), kind, [d for d, _, _ in found], info)


def run(p, *steps):
    events = []
    made = packager.Packager(p, Job(), lambda kind, value: events.append((kind, value)), os.path.join(work, "Documents"))
    result = None
    if steps:
        for step in steps:
            result = getattr(made, step)()
    else:
        result = made.make()
    return result, [value["text"] for kind, value in events if kind == "note"], events



def main():
    global work
    work = tempfile.mkdtemp(prefix="xr-test-")
    extra = {"data/level 1.bin": os.urandom(3_000_000), "$SystemUpdate/su": b"console update", "sound/ü.txt": b"text"}
    good = project(game("Made Up Game (USA)", {"default.xex": "good", **extra}))
    check(good.name == "Made Up Game" and re.fullmatch(r"PPSA9\d{4}", good.app_id), f"name and app id: {good.name}, {good.app_id}")
    _, notes, _ = run(good, "read", "generate")
    check(os.path.isfile(f"{good.rex}/generated/default/sources.cmake"), f"code of a disc image: {notes}")

    pointer = project(game("Pointer Game", {"default.xex": "pointer"}))
    _, notes, _ = run(pointer, "read", "generate")
    check(any("only a pointer leads to" in note for note in notes), f"a function behind a pointer is found: {notes}")
    print("     hints:", {hexa(int(a)): h.get("size") for a, h in pointer.hints("default").items()})

    folder = project(game("Folder Game", {"default.xex": "good", "lib/Helper.dll": "dll"}, image=False))
    _, notes, _ = run(folder, "read", "generate")
    check(os.path.isfile(f"{folder.rex}/generated/helper/sources.cmake"), f"a folder with a DLL file: {notes}")

    bad = project(game("Bad Game", {"default.xex": "bad"}))
    try:
        run(bad, "read", "generate")
        check(False, "a call to empty space is refused")
    except AppError as error:
        check(True, f"a call to empty space is refused: {error.title}. {error.explanation}")

    short = game("Short", {"default.xex": "good", "z.bin": os.urandom(500_000)})
    os.truncate(short, os.path.getsize(short) - 300_000)
    try:
        disc.check_image(short)
        check(False, "a cut image is refused")
    except AppError as error:
        check("not complete" in error.title, f"a cut image is refused: {error.explanation}")

    discs = [project(game(f"Two Discs (Disc {n})", {"default.xex": f"good {n}/2", f"disc{n}.bin": os.urandom(1000)})) for n in (1, 2)]
    check(disc.same_game(discs[0].discs[0], discs[1].discs[0]) and discs[0].discs[0]["number"] == 1 and disc.missing_discs(discs[0].discs) == [2], "two discs of one game are recognised")

    log = os.path.join(work, "game.log")
    with open(log, "w") as f:
        f.write(f"XRecomp360, {good.rex_name}, build abc\nCall to invalid or unregistered function at guest address 0x82001014\nCrash at guest address 0x00000010\n")
    notes = packager.learn(good, log)
    check(len(notes) == 2 and good.settings["runtime.protect_zero"] == "false", f"a game.log repairs the project: {notes}")
    good.drop_hints("default", [0x82001014])

    if not QUICK:
        good.data["name"] = "Made: Up \"Game\" ü"
        good.save()
        result, notes, events = run(good)
        check(os.path.basename(result) == f"[Made - Up Game ü]-[X360]-[{good.app_id}].pkg" and os.path.getsize(result) > 3_000_000, f"the package: {result}, {os.path.getsize(result)} bytes")
        check(not os.path.exists(f"{good.app}/game") and not os.path.exists(f"{good.ps5}/pkg"), "the unpacked game and the inner copy are gone")
        param = json.load(open(f"{good.app}/sce_sys/param.json"))
        check(param["titleId"] == good.app_id and any(v.get("titleName") == good.name for v in param["localizedParameters"].values() if isinstance(v, dict)), "the title in the app")
        check(open(f"{good.app}/settings.txt").read() == "runtime.protect_zero=false\n", "the settings in the app")
        print("     steps:", [value for kind, value in events if kind == "step"], "notes:", notes)
        both = library.create("Two Discs", "image", [discs[0].discs[0], discs[1].discs[0]], {"title_id": "4D5307E6"})
        result, notes, _ = run(both)
        text = open(max((os.path.join(both.logs, n) for n in os.listdir(both.logs)), key=os.path.getmtime)).read()
        check("files are the same" in text and os.path.isfile(result), f"a package with two discs: {notes}")
    for p in library.projects():
        shutil.rmtree(p.folder)
    if "keep" not in sys.argv:
        shutil.rmtree(work)
    print(f"All {checks} checks passed")


if __name__ == "__main__":  # codecheck.py starts processes that load this file again
    main()
