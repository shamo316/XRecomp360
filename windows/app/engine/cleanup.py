"""Clean up on the Settings page: removes what a finished game leaves behind and the app can make again from the disc image.

It names each file that may go. All others stay: the project with its hints and add-ons, the settings, the logs, every .pkg, and what belongs to the person."""
import glob, os

from base import remove, rename, tree_size

PROGRAM = ("eboot.bin", "names.bin", "sce_sys", "sce_module", "settings.txt")  # the last one is a copy that belongs to the package
DOOMED = ".clean-up"


def leftovers(project):
    """The files and folders of a finished game that can go."""
    p, build = project, os.path.join(project.ps5, "build")
    home = os.path.realpath(p.folder)
    if any(os.path.normcase(os.path.realpath(path)) != os.path.normcase(os.path.join(home, os.path.relpath(path, p.folder))) for path in (p.rex, p.ps5, p.app, build)):
        return []  # a link could lead to a place that is not the project's
    wanted = [os.path.join(p.rex, "generated"), os.path.join(build, "objects"), *(os.path.join(p.app, name) for name in PROGRAM)]
    # The names in the newest program explain a crash of the .pkg that was made with it, and so do those of the newest update.
    every = sorted(glob.glob(os.path.join(glob.escape(build), "symbols", "*.elf")), key=os.path.getmtime)
    updates = [path for path in every if "-update-" in os.path.basename(path)]
    symbols = [path for path in every if path not in updates][:-1] + updates[:-1]
    return [path for item in wanted for path in (item, item + DOOMED) if os.path.lexists(path)] + symbols


def size(project):
    return sum(tree_size(path) for path in leftovers(project))


def clean(project):
    """Returns how many bytes went. A folder loses its name first, so that a stop in the middle never leaves half of one that looks whole."""
    gone = 0
    for path in leftovers(project):
        bytes_ = tree_size(path)
        if os.path.isdir(path) and not path.endswith(DOOMED):
            remove(path + DOOMED)
            rename(path, path + DOOMED)
            path += DOOMED
        remove(path)
        gone += bytes_
    return gone
