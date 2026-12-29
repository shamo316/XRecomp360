# SPDX-License-Identifier: GPL-3.0-or-later
"""linux/make-pkg.sh for Windows: packs an app folder into a fake-signed .pkg with PS5 UltraPack 3.0.0 and makes the same checks.
Only a console that was opened for homebrew installs it. A package of a game holds that game's files: it is for the owner of that copy only.
usage: python pack.py <app folder> <output folder>, with the package tools in PKG_TOOLS"""
import filecmp, hashlib, json, os, re, shutil, subprocess, sys, tempfile

QUIET = {"creationflags": 0x08000000} if os.name == "nt" else {}
OWN_LINE = "Made with PS5 RecompForge. No Sony module is included.\n"


def files(folder):
    """Path, size and time of all files but those in sce_sys."""
    found = []
    for place, folders, names in os.walk(folder):
        folders.sort()
        for name in sorted(names):
            path = os.path.relpath(os.path.join(place, name), folder).replace(os.sep, "/")
            if not path.startswith("sce_sys/") and name != ".DS_Store" and not name.startswith("._"):
                info = os.stat(os.path.join(place, name))
                found.append((path, info.st_size, info.st_mtime_ns))
    return sorted(found)


def link_tree(source, target):
    """The game's files are linked, so the copy takes no room. A drive that has no links gets a real copy."""
    def place(a, b):
        try:
            os.link(a, b)
        except OSError:
            shutil.copy2(a, b)
    shutil.copytree(source, target, copy_function=place)


def middle(path, size):
    """A program without the first 4 bytes and the signature data at the end, which UltraPack writes anew."""
    left, digest = size - 1028, hashlib.sha256()
    with open(path, "rb") as f:
        f.seek(4)
        while left > 0 and (block := f.read(min(left, 1 << 20))):
            digest.update(block)
            left -= len(block)
    return digest.digest()


def main(app, out):
    tools = os.environ["PKG_TOOLS"]
    native = os.path.join(tools, "ultrapack", "PS5 UltraPack", "_internal", "backend", "native")
    env = {**os.environ, "DOTNET_BUNDLE_EXTRACT_BASE_DIR": os.path.join(tools, "dotnet"), "DOTNET_SYSTEM_GLOBALIZATION_INVARIANT": "1"}

    def call(*words, shown=True):
        done = subprocess.run(words, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **QUIET)
        text = done.stdout.decode("utf-8", "replace").strip()
        if done.returncode:
            sys.exit("\n".join(text.splitlines()[-20:]) + f"\n{os.path.basename(words[0])} {words[1]} ended with code {done.returncode}")
        if shown and text:
            print(text, flush=True)
        return text

    def ultrapkg(*words, **more):
        return call(os.path.join(native, "ultrapkg-tool.exe"), *words, **more)
    if not os.path.isfile(f"{app}/eboot.bin") or not os.path.isfile(f"{app}/sce_sys/icon0.png"):
        sys.exit(f"{app} is not an app folder")
    with open(f"{app}/sce_sys/param.json", encoding="utf-8") as f:
        param = json.load(f)
    names = param["localizedParameters"]
    os.makedirs(out, exist_ok=True)
    work = tempfile.mkdtemp(prefix=".p", dir=out)
    try:
        copy, temp, made, back = (os.path.join(work, name) for name in ("app", "temp", "pkg", "back"))
        for folder in (copy, temp, made):
            os.mkdir(folder)
        for name in os.listdir(app):
            source, target = os.path.join(app, name), os.path.join(copy, name)
            if re.fullmatch(r"game|addons|disc[1-9]\d*", name):
                link_tree(source, target)
            elif os.path.isdir(source):
                shutil.copytree(source, target)
            else:
                shutil.copy2(source, target)
        # UltraPack adds a file sce_sys/about/right.sprx of its own that looks like one of Sony's encrypted modules. A line of text takes its place.
        about = os.path.join(copy, "sce_sys", "about", "right.sprx")
        if not os.path.isfile(about):
            os.makedirs(os.path.dirname(about), exist_ok=True)
            with open(about, "w", encoding="utf-8", newline="\n") as f:
                f.write(OWN_LINE)
        before = files(app)
        ultrapkg("build", copy, made, "--content-id", param["contentId"], "--title-id", param["titleId"], "--title", names[names["defaultLanguage"]]["titleName"],
                 "--version", param["contentVersion"], "--level", os.environ.get("LEVEL", "4"), "--temp", temp, shown=False)
        if files(app) != before:
            sys.exit("The packer changed the game's files")
        shutil.rmtree(copy), shutil.rmtree(temp), os.mkdir(temp)
        packages = [name for name in os.listdir(made) if name.endswith(".pkg")]
        if len(packages) != 1:
            sys.exit("No package was made")
        package = os.path.join(made, packages[0])
        print("=== Checks of PS5 UltraPack", flush=True)
        ultrapkg("validate", package, "--temp", temp)
        text = ultrapkg("verify-blocks", package, shown=False)
        print("\n".join(line for line in text.splitlines() if not line.startswith("[blocks]")), flush=True)
        if '"bad":0,' not in text:
            sys.exit("The check of the package's blocks failed")
        print("=== Check of Packwright", flush=True)
        call(os.path.join(tools, "packwright", "Packwright.exe"), "verify", package)
        print("=== Unpacked again and compared", flush=True)
        ultrapkg("extract-inner", package, back, shown=False)
        for path, size, _ in before:
            a, b = os.path.join(app, path), os.path.join(back, path)
            if not os.path.isfile(b):
                sys.exit(f"{path} is missing")
            if not (middle(a, size) == middle(b, size) if path.endswith((".prx", "eboot.bin")) else filecmp.cmp(a, b, shallow=False)):
                sys.exit(f"{path} differs")
        if not before:
            sys.exit("The package is empty")
        print(f"{len(before)} files are the same (the program and its library apart from the signature data)")
        with open(os.path.join(back, "sce_sys", "about", "right.sprx"), "rb") as f:
            if b"No Sony module" not in f.read():
                sys.exit("right.sprx is not ours")
        os.replace(package, os.path.join(out, packages[0]))
        print(f"Ready: {os.path.join(out, packages[0])}")
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main(*map(os.path.abspath, sys.argv[1:3]))
