# SPDX-License-Identifier: GPL-3.0-or-later
"""xrecomp360-ps5-runtime/make-update.sh for Windows: gives the program of a small update the start and the end that the console wants. PS5 UltraPack does that
to every program that it packs, so the program is packed alone, without the game, checked as a real package is, and taken out again. The package is thrown away.
usage: python pack_update.py <update.prx> <folder with icon0.png and param.json> <new file>, with the package tools in PKG_TOOLS"""
import os, shutil, subprocess, sys, tempfile

import pack


def main(program, console, target):
    if not os.path.isfile(program) or not os.path.getsize(program):
        sys.exit(f"There is no program at {program}")
    work = tempfile.mkdtemp(prefix=".u", dir=os.path.dirname(target))
    try:
        app, back = os.path.join(work, "app"), os.path.join(work, "back")
        os.makedirs(os.path.join(app, "sce_sys"))
        for name in ("update.prx", "eboot.bin"):  # a package needs an eboot.bin, whichever it is
            shutil.copyfile(program, os.path.join(app, name))
        for name in ("icon0.png", "param.json"):
            shutil.copyfile(os.path.join(console, name), os.path.join(app, "sce_sys", name))
        os.environ["LEVEL"] = "1"
        pack.main(app, os.path.join(work, "pkg"))
        package, = [os.path.join(work, "pkg", name) for name in os.listdir(os.path.join(work, "pkg")) if name.endswith(".pkg")]
        tools = os.environ["PKG_TOOLS"]
        env = {**os.environ, "DOTNET_BUNDLE_EXTRACT_BASE_DIR": os.path.join(tools, "dotnet"), "DOTNET_SYSTEM_GLOBALIZATION_INVARIANT": "1"}
        done = subprocess.run([os.path.join(tools, "ultrapack", "PS5 UltraPack", "_internal", "backend", "native", "ultrapkg-tool.exe"), "extract-inner", package, back],
                              env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **pack.QUIET)
        if done.returncode:
            sys.exit(done.stdout.decode("utf-8", "replace")[-900:] + "\nThe update could not be taken out")
        found, size = os.path.join(back, "update.prx"), os.path.getsize(program)
        if os.path.getsize(found) < size or pack.middle(found, size) != pack.middle(program, size):
            sys.exit("The update differs from the program that was built")
        with open(found, "rb") as a, open(os.path.join(back, "eboot.bin"), "rb") as b:
            if a.read(4) != b.read(4):
                sys.exit("The update was not finished")
        os.replace(found, target)
        print(f"Ready: {target}")
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main(*map(os.path.abspath, sys.argv[1:4]))
