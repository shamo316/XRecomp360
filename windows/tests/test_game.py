"""Takes made-up games through the whole engine in Linux, with the real tools, to a checked .pkg. It holds no part of a real game.
usage: test_game.py <folder with make_synthetic_xex.py> [quick], with XR_APP, XR_TOOLS and XR_STATE set. "quick" stops before the PS5 program,
and "updates" tries only small updates."""
import hashlib, json, os, re, shutil, struct, subprocess, sys, tempfile, types

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(os.environ["XR_APP"], "engine"), HERE]
import cleanup, codecheck, disc, gameupdates, gameversion, library, packager  # noqa: E402
from base import AppError, Job, hexa, version  # noqa: E402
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


def add_on(name, title="Example Pack", title_id=0x4D5307E6, kind=2, form=0, files=("readme.txt",), size=0xE000):
    """A made-up package with the header and the list of files that the app reads."""
    data = bytearray(max(size, 0xE000))
    data[:4] = b"LIVE"
    for at, value in ((0x340, 0xAD0E), (0x344, kind), (0x360, title_id), (0x395, 2), (0x3A9, form)):
        data[at:at + 4] = value.to_bytes(4, "big")
    data[0x379:0x381] = bytes([0x24, 0, 1, 1, 0, 0, 0, 0])
    data[0x411:0x411 + 2 * len(title)] = title.encode("utf-16-be")
    for i, file in enumerate(files):  # one table of checksums comes before the first block, which holds the list
        data[0xC000 + 64 * i:0xC000 + 64 * i + len(file)] = file.encode()
        data[0xC000 + 64 * i + 0x28] = len(file)
    path = os.path.join(work, *name.split("/"))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data[:size])
    return path


def listed_in(package):
    """The files in a finished .pkg, which is unpacked for it."""
    tools, back = os.path.join(os.environ["XR_TOOLS"], "pkg-tools"), os.path.join(work, "back")
    subprocess.run([os.path.join(tools, "ultrapack", "PS5 UltraPack", "_internal", "backend", "native", "ultrapkg-tool.exe"), "extract-inner", package, back], check=True, stdout=subprocess.DEVNULL,
                   env={**os.environ, "DOTNET_BUNDLE_EXTRACT_BASE_DIR": os.path.join(tools, "dotnet"), "DOTNET_SYSTEM_GLOBALIZATION_INVARIANT": "1"})
    found = [os.path.relpath(os.path.join(place, name), back).replace(os.sep, "/") for place, _, names in os.walk(back) for name in names]
    shutil.rmtree(back)
    return found


def number_in(package):
    """The version number that a finished .pkg says, as its own file tells it."""
    with open(package, "rb") as f:
        found = set(re.findall(rb'"contentVersion"\s*:\s*"([^"]+)"', f.read()))
    return found.pop().decode() if len(found) == 1 else found


def refused(action):
    try:
        action()
    except AppError as error:
        return error.title
    return None


def test_add_ons():
    file = add_on("a/00000002/ABC", "Example  Pack \u00e9")
    check(disc.read_add_on(file) == {"path": file, "title_id": "4D5307E6", "name": "Example Pack \u00e9", "size": 0xE000} and disc.add_on_programs(file) == [], "what an add-on says about itself")
    check(disc.read_add_on(add_on("NAMELESS", ""))["name"] == "NAMELESS", "an add-on without a name has that of its file")
    check(disc.add_on_programs(add_on("CODE", files=("a.bin", "Extra.XEX", "more.dll"))) == ["Extra.XEX", "more.dll"], "programs in an add-on are found")
    check(disc.read_add_on(add_on("save", kind=1)) is None, "a save is no add-on")
    check(refused(lambda: disc.read_add_on(add_on("half", size=0xC800))) == "“Example Pack” is not complete", "an add-on that is cut off is refused")
    check(refused(lambda: disc.read_add_on(add_on("parts", form=1))) == "“Example Pack” has a form that the app cannot use", "an add-on in several files is refused")
    check(refused(lambda: disc.read_add_on(add_on("A" * 43))) == "The file name of “Example Pack” is too long" and disc.read_add_on(add_on("A" * 42)), "file names have up to 42 characters")
    add_on("dlc/00000002/B", "Two"), add_on("dlc/00000002/A", "One"), add_on("dlc/copy/a", "One again"), add_on("dlc/half", "Half", size=0xC800), add_on("dlc/.hidden", "Hidden")
    with open(os.path.join(work, "dlc", "notes.txt"), "w") as f:
        f.write("x")
    found, problems = disc.find_add_ons([os.path.join(work, "dlc")])
    check([one["name"] for one in found] == ["One", "Two"] and [e.title for e in problems] == ["“Half” is not complete"], "a folder is searched, and one file name counts once")
    found, problems = disc.find_add_ons([os.path.join(work, "dlc", "notes.txt")])
    check(not found and [e.title for e in problems] == ["“notes.txt” is not an add-on"], "a file that is no add-on is named")


def test_code_check():
    """What the warnings before the long build are made of, with made-up code in the form that ReXGlue writes."""
    path = os.path.join(work, "code.cpp")
    with open(path, "w", newline="\n") as f:
        f.write("""DEFINE_REX_FUNC(sub_82000000) {
\t// li r3,1
\tREX_UNIMPLEMENTED(0x82000000, "vfoo128");
\t// REX_UNIMPLEMENTED(0x82000000, "vbar");
\tREX_UNIMPLEMENTED(0x82000004, "vfoo128");
}
DEFINE_REX_FUNC(sub_82000100) {
\t// b 0x82000200
\tREXCPU_FATAL("Unresolved branch from 0x82000100");
}
DEFINE_REX_FUNC(sub_82000200) {
\t// REXCPU_FATAL("Unresolved call");
\t// blr
\treturn;
}
""")
    found = codecheck.scan(path)
    check([f[2] for f in found] == [["vfoo128"], [], []] and [f[3] for f in found] == [False, True, False], f"places where a game can stop are found: {found}")
    with open(path, "w", newline="\n") as f:
        f.write("""DEFINE_REX_FUNC(sub_82B5ECC8) {
\t// b 0x82b5f124
\tREXCPU_FATAL("Unresolved call from 0x82B5F05C to 0x82B5F124");
}
DEFINE_REX_FUNC(sub_82B60000) {
\t// b 0x82b7f124
\tREXCPU_FATAL("Unresolved call from 0x82B60000 to 0x82B7F124");
\tif (ctx.cr0.eq) REXCPU_FATAL("Unresolved branch from 0x82B60000 to 0x82B5F000");
}
""")
    check([f[5] for f in codecheck.scan(path)] == [[0x82B5F124], []], "only a branch a little ahead leads to the last part of a function")
    found = types.SimpleNamespace(cut_short=[(0x82B5ECC8, [0x82B5F124])], starts=[0x82B5ECC8, 0x82B5F068, 0x82B5F0C4, 0x82B5F144])
    whole = packager.whole_functions(found, {})
    check([(h["address"], h["size"]) for h in whole] == [(0x82B5ECC8, 0x47C)] and packager.whole_functions(found, {str(0x82B5ECC8): whole[0]}) == [], "a function keeps its last part, and this is tried once")
    info = {"sections": [{"address": start, "size": 0x1000, "executable": True} for start in (0x82001000, 0x82010000)], "imports": [], "pointed_code": [0x82001200, 0x82010000]}
    check(packager.pointed_starts(info, [0x82001000], []) == [0x82001200] and packager.pointed_starts(info, [0x82001000, 0x82010800], []) == [0x82001200, 0x82010000], "pointers into a section without functions are no sign of one")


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


def run(p, *steps, is_update=False):
    events = []
    made = packager.Packager(p, Job(), lambda kind, value: events.append((kind, value)), os.path.join(work, "Documents"))
    result = None
    if steps:
        for step in steps:
            result = getattr(made, step)()
    else:
        result = made.make(is_update)
    return result, [value["text"] for kind, value in events if kind == "note"], events



def test_updates():
    """A small update for a made-up game, from the .pkg to the folder for the PS5."""
    p, documents = project(game("Update Game", {"default.xex": "good", "data/level 1.bin": os.urandom(100_000)})), os.path.join(work, "Documents")

    def inside(number, name="info.bin", folder=None):
        with open(os.path.join(folder or gameupdates.record(p.app_id)["folder"], p.app_id, f"update-{number}" if name != "info.bin" else "", name), "rb") as f:
            return f.read()
    check(refused(lambda: run(p, is_update=True)) == "Needs one full .pkg first", "without a .pkg there is no update")
    gameversion.keep(p.app_id, gameversion.following("0.6.0", None))
    check(gameupdates.refusal(p)[2] and "before XRecomp360 v0.6.1" in gameupdates.refusal(p)[1], "a .pkg of an earlier version takes none")
    try:
        run(p, "read", "generate", "unpack", "build")
        check(gameupdates.record(p.app_id) == {}, "a .pkg that was not finished does not count")
    except AppError as error:
        check(False, error.title)
    p.set("gpu.xenos.present_sharp", "true"), p.set("gpu.anisotropic_override", "5")
    package, _, _ = run(p)
    known = gameupdates.record(p.app_id)
    checksum = hashlib.sha256(open(os.path.join(work, "Update Game", "default.xex"), "rb").read()).hexdigest()
    check(known["packed"]["number"] == known["last"] == 1 and 0 < known["maker"] < 10 ** 8 and known["packed"]["contents"]["modules"] == [checksum] and not gameupdates.ready(p.app_id) and not gameupdates.refusal(p), f"the .pkg takes updates: {known['packed']}")
    program, before = open(f"{p.app}/eboot.bin", "rb").read(), gameupdates.contents(p)
    whole = hashlib.sha256(open(package, "rb").read()).digest()
    p.set("gpu.xenos.present_sharp", None), p.set("gpu.anisotropic_override", None), p.set("hold_at_30", "0")
    check(gameupdates.switches_changed(p), "the page sees that a switch is another one")
    folder, notes, events = run(p, is_update=True)
    check([value for kind, value in events if kind == "step"] == ["read", "generate", "build", "update"], "the steps of an update")
    check(folder == os.path.join(documents, "Update for Update Game") and sorted(os.listdir(folder)) == ["How to use this update.txt", p.app_id] and sorted(os.listdir(os.path.join(folder, p.app_id))) == ["info.bin", "update-2"]
          and sorted(os.listdir(os.path.join(folder, p.app_id, "update-2"))) == sorted(gameupdates.FILES), f"the folder for the PS5: {folder}")
    data = inside(2)
    head = struct.unpack("<8sII16sQIIII", data[:56])
    check(len(data) == 184 and head == (b"XRUPDATE", 3, int(p.title_id, 16), p.app_id.encode().ljust(16, b"\0"), int(checksum[:16], 16), known["maker"], 1, 2, 0), f"what the update says about itself: {head}")
    check(all(data[56 + 40 * i:96 + 40 * i] == struct.pack("<Q", len(inside(2, name))) + hashlib.sha256(inside(2, name)).digest() for i, name in enumerate(gameupdates.FILES)), "sizes and checksums of its files")
    value = 2166136261
    for byte in data[:-4]:
        value = (value ^ byte) * 16777619 % (1 << 32)
    check(data[-4:] == struct.pack("<I", value), "its own checksum")
    check(inside(2, "settings.txt") == b"# Settings of update 2\nhold_at_30=0\n", f"a switch that is off now is off in the update: {inside(2, 'settings.txt')}")
    check(inside(2, "update.prx")[:4] == b"\x54\x14\xf5\xee" and b"Update for" not in inside(2, "names.bin"), "it is a signed program")
    check(open(f"{p.app}/eboot.bin", "rb").read() == program and hashlib.sha256(open(package, "rb").read()).digest() == whole and not os.path.exists(f"{p.ps5}/update"), "the .pkg and its program are as before, and nothing is left behind")
    check(gameupdates.ready(p.app_id)["number"] == 2 and not gameupdates.switches_changed(p), "the update is ready")
    cleanup.clean(p)
    second, _, _ = run(p, is_update=True)
    check(second == folder and os.listdir(os.path.join(folder, p.app_id)).count("update-2") == 0 and gameupdates.ready(p.app_id)["number"] == 3, "a second one after Clean Up takes the place of the first")

    # The triggers of the DualSense and the picture are only set in the game. A line that an earlier or a test version wrote is left alone, and nothing here makes one.
    def lines(folder, number):
        with open(os.path.join(folder, p.app_id, f"update-{number}", "settings.txt"), encoding="utf-8") as f:
            return f.read().splitlines()[1:]
    p.set("triggers", "pedals.2.1.3")
    p.set("gpu.xenos.present_sharp", "true")
    package, _, _ = run(p)
    p.set("hold_at_30", "1")
    with open(f"{p.app}/settings.txt", encoding="utf-8") as f:
        check("triggers=pedals.2.1.3" in f.read().splitlines(), "an old line for the triggers is in the .pkg")
    third, _, _ = run(p, is_update=True)
    check(lines(third, 5) == ["gpu.xenos.present_sharp=true", "hold_at_30=1", "triggers=pedals.2.1.3"], f"an update carries it along, and one for the picture: {lines(third, 5)}")
    p.set("triggers", None)
    p.set("gpu.xenos.present_sharp", None)
    p.set("hold_at_30", "0")
    fourth, _, _ = run(p, is_update=True)
    check(lines(fourth, 6) == ["hold_at_30=0"], "without one there is none")

    # Refusals
    def why(change, back):
        change()
        found = refused(lambda: run(p, is_update=True)), gameupdates.refusal(p)
        back()
        return found[0], found[1] and found[1][1]
    check(why(lambda: p.data.update(name="Other"), lambda: p.data.update(name=before["name"])) == (gameupdates.NEW, "The name changed. The PS5 takes the name and picture from the .pkg."), "another name is refused")
    one = disc.read_add_on(add_on("later/Pack", title_id=int(p.title_id, 16)))
    check(why(lambda: p.data.update(add_ons=[one]), lambda: p.data.update(add_ons=[])) == (gameupdates.NEW, "The add-ons (DLC) changed, and an update can’t hold them."), "another add-on is refused")
    packed = gameupdates.record(p.app_id)["packed"]
    for changed in ({"game": "0" * 16}, {"contents": {**packed["contents"], "modules": ["0" * 64]}}):
        found = why(lambda: gameupdates.keep(p.app_id, packed={**packed, **changed}), lambda: gameupdates.keep(p.app_id, packed=packed))
        check(found[0] == gameupdates.NEW, f"other game files are refused: {list(changed)}")
    os.rename(gameupdates.CONVERTER, gameupdates.CONVERTER + "x")
    try:
        check(gameupdates.refusal(p)[0] == "Small updates are not set up", "without its tool there is no update")
        run(p)
    finally:
        os.rename(gameupdates.CONVERTER + "x", gameupdates.CONVERTER)
    known = gameupdates.record(p.app_id)
    check(known["packed"]["number"] == 7 and gameupdates.ready(p.app_id) is None, "but a .pkg can be made. It counts on, and the old update is not offered for it")

    # The folder never takes the place of what belongs to the person, and the numbers go on when a project is made again.
    os.remove(os.path.join(folder, gameupdates.HOW_TO))
    with open(os.path.join(folder, "mine.txt"), "w") as f:
        f.write("a file of the person")
    image, app_id = p.discs[0]["path"], p.app_id
    shutil.rmtree(p.folder)
    p = project(image)
    check(p.app_id == app_id, "a project that is made again has the same app id")
    third, _, _ = run(p, is_update=True)
    check(third == f"{folder} {app_id}" and os.path.isfile(os.path.join(folder, "mine.txt")) and gameupdates.ready(app_id)["number"] == 8 and gameupdates.record(app_id)["maker"] == known["maker"], f"a file of the person stays, and the number is the next one: {third}")


def main():
    global work
    work = tempfile.mkdtemp(prefix="xr-test-")
    if "updates" in sys.argv:
        test_updates()
        return finish()
    test_add_ons()
    test_code_check()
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
    before = good.settings
    good.set("gpu.xenos.present_sharp", "true"), good.set("gpu.anisotropic_override", "5")
    kept = good.settings
    good.set("gpu.xenos.present_sharp", None), good.set("gpu.anisotropic_override", None)
    check(kept == {**before, "gpu.xenos.present_sharp": "true", "gpu.anisotropic_override": "5"} and good.settings == before, "a setting that is off again leaves no line")

    first, second, other = add_on("own/First", "First Pack", size=20_000_000), add_on("own/Second", "Second Pack", files=("x.xex",)), add_on("own/Other", "Other Pack", title_id=1)
    left = good.take_add_ons(disc.find_add_ons([os.path.join(work, "own")])[0])
    kept = next(p for p in library.projects() if p.id == good.id)
    check([one["name"] for one in left] == ["Other Pack"] and [one["name"] for one in kept.add_ons] == ["First Pack", "Second Pack"], "the project keeps its add-ons, and that of another game stays out")
    good.take_add_ons(disc.find_add_ons([first])[0])
    check(len(good.add_ons) == 2, "the same add-on counts once")
    _, notes, _ = run(good, "read")
    check(any(n == "With 2 add-ons: First Pack, Second Pack." for n in notes) and any("x.xex" in n for n in notes), f"the add-ons are named, and one with a program gets a warning: {notes}")
    os.rename(second, second + "x")
    check(refused(lambda: run(good, "read")) == "The add-on “Second Pack” is missing", "a missing add-on stops the work")
    check(packager.missing_source(good) == "add-on", "a game with a missing add-on cannot become the same package again")
    os.rename(second + "x", second)
    image = good.discs[0]["path"]
    check(packager.missing_source(good) is None, "with its disc image and add-ons it can")
    os.rename(image, image + "x")
    check(packager.missing_source(good) == "disc image", "without its disc image it cannot")
    os.rename(image + "x", image)

    if not QUICK:
        good.data["name"] = "Made: Up \"Game\" ü"
        good.save()
        result, notes, events = run(good)
        check(os.path.basename(result) == f"[Made - Up Game ü]-[X360]-[{good.app_id}].pkg" and os.path.getsize(result) > 3_000_000, f"the package: {result}, {os.path.getsize(result)} bytes")
        check(not os.path.exists(f"{good.app}/game") and not os.path.exists(f"{good.ps5}/pkg"), "the unpacked game and the inner copy are gone")
        text = open(max((os.path.join(good.logs, n) for n in os.listdir(good.logs)), key=os.path.getmtime), encoding="utf-8").read()
        check("files are the same" in text and os.path.getsize(first) == 20_000_000 and os.path.isfile(second) and not os.path.exists(f"{good.app}/addons"), "the add-ons are untouched, and only their copies are gone")
        inside = [n for n in listed_in(result) if "addons" in n]
        check(len(inside) == 2, f"both add-ons are in the package: {inside}")
        param = json.load(open(f"{good.app}/sce_sys/param.json"))
        check(param["titleId"] == good.app_id and any(v.get("titleName") == good.name for v in param["localizedParameters"].values() if isinstance(v, dict)), "the title in the app")
        first_made = gameversion.of(good.app_id)
        check(first_made == {**gameversion.following(version(), None), "finished": first_made["finished"]} and number_in(result) == first_made["number"] == param["contentVersion"], f"the version number in the package: {number_in(result)}, {gameversion.text(first_made)}")
        check(open(f"{good.app}/settings.txt").read() == "runtime.protect_zero=false\n", "the settings in the app")
        # The icon in the app, for a game that has a picture. The choice reaches it, and a made-up game without one gets its title.
        def icons(picture):
            real, packager.card, found = packager.card, lambda *_: {"title": None, "icon": picture, "picture": None}, []
            for good.data["names_icon"] in (False, True):
                packager.Packager(good, Job(), lambda *_: None, os.path.join(work, "out")).finish_app(number_in(result))
                with open(f"{good.app}/sce_sys/icon0.png", "rb") as f:
                    found.append(f.read())
            packager.card = real
            del good.data["names_icon"]
            return found
        with open(f"{good.app}/sce_sys/icon0.png", "rb") as f:
            packed = f.read()
        plain, named = icons(packed)
        check(plain != named and len({packed, *icons(None)}) == 1, "the icon has the title when it is chosen, and always without a picture")
        print("     steps:", [value for kind, value in events if kind == "step"], "notes:", notes)
        # Clean up, as on the Settings page. Everything that is not named there has to stay, and the game has to become the same package again.
        def tree(folder):
            return {os.path.relpath(os.path.join(place, name), folder).replace(os.sep, "/"): os.path.getsize(os.path.join(place, name)) for place, _, names in os.walk(folder) for name in names}
        older = os.path.join(good.ps5, "build", "symbols", "0000.elf")
        with open(older, "wb") as f:
            f.write(b"older")
        os.utime(older, (1, 1))
        with open(os.path.join(good.app, "mine.txt"), "w") as f:
            f.write("a file of the person")
        before, expected, inside = tree(good.folder), cleanup.size(good), sorted(listed_in(result))
        freed, after = cleanup.clean(good), tree(good.folder)
        gone = {path for path in before if path not in after}
        allowed = ("rexglue/generated/", "rexglue/ps5/build/objects/", "rexglue/ps5/build/symbols/0000.elf", *(f"rexglue/ps5/{good.app_id}/{name}" for name in cleanup.PROGRAM))
        check(freed == expected == sum(before[path] for path in gone) > 30_000_000, f"clean up frees what it said: {freed} bytes")
        check(all(path.startswith(allowed) for path in gone) and not any(path.startswith(allowed) for path in after) and all(after[path] == before[path] for path in after), "only the named files are gone")
        check(sum(path.endswith(".elf") for path in after) == 1 and "project.json" in after and "rexglue/ps5/settings.txt" in after and f"rexglue/ps5/{good.app_id}/mine.txt" in after and os.path.isfile(result), "the newest names, the project, its settings and the .pkg stay")
        check(cleanup.clean(good) == 0, "a second time there is nothing to do")
        os.remove(os.path.join(good.app, "mine.txt"))
        good = next(p for p in library.projects() if p.id == good.id)
        result, notes, _ = run(good)
        check(sorted(listed_in(result)) == inside, f"the cleaned game is made again, with the same files: {notes}")
        check(number_in(result) == gameversion.following(version(), first_made["number"])["number"] > first_made["number"], f"the game that was made again has a higher number: {number_in(result)}")
        both = library.create("Two Discs", "image", [discs[0].discs[0], discs[1].discs[0]], {"title_id": "4D5307E6"})
        result, notes, _ = run(both)
        text = open(max((os.path.join(both.logs, n) for n in os.listdir(both.logs)), key=os.path.getmtime)).read()
        check("files are the same" in text and os.path.isfile(result), f"a package with two discs: {notes}")
        test_updates()
    finish()


def finish():
    for p in library.projects():
        shutil.rmtree(p.folder)
    if "keep" not in sys.argv:
        shutil.rmtree(work)
    print(f"All {checks} checks passed")


if __name__ == "__main__":  # codecheck.py starts processes that load this file again
    main()
