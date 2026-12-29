# SPDX-License-Identifier: GPL-3.0-or-later
"""Makes folder B equal to folder A and leaves files that are the same untouched, so only changes are compiled again. usage: sync.py A B"""
import filecmp, os, shutil, sys
a, b = sys.argv[1:]
def files(top):
    return {os.path.relpath(os.path.join(d, f), top) for d, _, names in os.walk(top) for f in names}
wanted = files(a)
for name in files(b) - wanted:
    if not name.startswith("out/"):  # made by the build
        os.remove(os.path.join(b, name))
for name in wanted:
    old, new = os.path.join(b, name), os.path.join(a, name)
    if not (os.path.lexists(old) and filecmp.cmp(new, old, shallow=False)):
        os.makedirs(os.path.dirname(old), exist_ok=True)
        shutil.copyfile(new, old)
        shutil.copymode(new, old)
