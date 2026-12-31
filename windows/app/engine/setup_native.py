"""The setup without Linux. What needs Linux to build is the same for every game, so it comes with the app as tools.zip (native/package.sh).
Only the two package tools are downloaded: they belong to their own publishers, and UltraPack must not come with this app."""
import os, platform, shutil, time, zipfile

import setup
from base import APP, SDK_VERSION, STATE, TOOLS, AppError, memory, read_json, remove, rename, run_installer, size_text, write_json

STEPS = [("check", "Check this PC"), ("unpack", "Unpack the PS5 tools"), ("ultrapack", "Get PS5 UltraPack"), ("packwright", "Get Packwright"), ("finish", "Check the result")]
GITHUB = setup.GITHUB
ULTRAPACK = (f"{GITHUB}/knutwurst/ps5-ultrapack/releases/download/v3.0.0/PS5-UltraPack-3.0.0-windows-x64.zip", 78355346, "0ecb1425f3a054ca3543131a9d29b26354deb71973464b895bce502ba9d0d5b4")
PACKWRIGHT = (f"{GITHUB}/itsmemac/Packwright/releases/download/v1.5.3/Packwright-Setup-v1.5.3-windows-x64.exe", 36222748, "0c99dbe45f580b30a486f73d0ea33ecf274eb9dfecb20f68111172104381e9aa")
PARTS = [
    ("LLVM 20.1.8", "The compiler, and the C++ library for the PS5", "Apache-2.0 with LLVM exception", f"{GITHUB}/llvm/llvm-project"),
    ("ps5-payload-sdk", "The open homebrew toolkit for the PS5", "GPL-3.0-or-later", f"{GITHUB}/ps5-payload-dev/sdk"),
    ("PS5_Mesa", "The graphics driver", "MIT, and others in Mesa", f"{GITHUB}/mihawk-99/PS5_Mesa"),
    ("PS5_Vulkan", "Turns a program into the form that the PS5 starts", "GPL-3.0-or-later", f"{GITHUB}/mihawk-99/PS5_Vulkan"),
    ("ps5-native-app-boilerplate", "Makes the program of a small update", "GPL-3.0-or-later", f"{GITHUB}/mpereiraesaa/ps5-native-app-boilerplate"),
    (f"ReXGlue {SDK_VERSION}", "Reads, recompiles and runs the game", "BSD-3-Clause, its tool GPL-3.0", f"{GITHUB}/rexglue/rexglue-sdk"),
    ("Crux2, OGBox and PSGopher by Press5elect", "Frame generation, and SMAA for smoother edges", "GPL-3.0-or-later", f"{GITHUB}/Press5elect/Crux2"),
    ("MihawkGen by Mihawk", "Frame generation", "GPL-3.0-or-later", f"{GITHUB}/mihawk-99/PS5_MihawkGen"),
    ("FidelityFX SDK 2.3.0 and SMAA", "Optical flow of FSR 3, and smoother edges", "MIT", f"{GITHUB}/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK"),
    ("Python and Pillow", "Run this app and draw the game's picture", "PSF-2.0, MIT-CMU", "https://www.python.org"),
    ("PS5 UltraPack 3.0.0", "Makes the .pkg", "GPL-3.0-or-later", f"{GITHUB}/knutwurst/ps5-ultrapack"),
    ("Packwright 1.5.3", "Checks the .pkg", "GPL-3.0", f"{GITHUB}/itsmemac/Packwright"),
]
SPACE = 2 << 30
RECORD, PACKAGE_TOOLS = setup.RECORD, os.path.join(TOOLS, "pkg-tools")


def stamps():
    try:
        with open(f"{APP}/native/tools.version", encoding="utf-8") as f:
            made = f.read().strip()
    except OSError:
        made = "missing"
    return {"unpack": made, "ultrapack": ULTRAPACK[2], "packwright": PACKWRIGHT[2]}


def is_ready():
    done = read_json(RECORD, {})
    return all(done.get(name) == value for name, value in stamps().items())


has_started = setup.has_started


class Setup(setup.Setup):
    def install(self):
        with open(f"{STATE}/logs/setup.log", "a", encoding="utf-8") as self.log:
            try:
                wanted = stamps()
                self.event("step", "check")
                self.check()
                for folder in (setup.DOWNLOADS, PACKAGE_TOOLS):
                    os.makedirs(folder, exist_ok=True)
                for name, title in STEPS:
                    self.job.check()
                    done = read_json(RECORD, {})
                    if name not in wanted or done.get(name) == wanted[name]:
                        continue
                    done.pop(name, None)
                    write_json(RECORD, done)
                    self.event("step", name)
                    self.log.write(f"=== {time.strftime('%H:%M:%S')} {title}\n")
                    getattr(self, name)()
                    write_json(RECORD, {**done, name: wanted[name]})
                self.event("step", "finish")
                self.finish()
            except AppError as error:
                self.log.write(f"[error] {error.title}. {error.explanation}\n{error.details}\n")
                raise
            except (OSError, zipfile.BadZipFile) as error:
                self.log.write(f"[error] {error}\n")
                raise AppError("The setup stopped", str(error), "Check the internet connection, the free space and whether a virus scanner took a file, then choose Continue Setup.")

    def check(self):
        free = self.free()
        if not is_ready() and free < SPACE:
            raise AppError("There is not enough free space", f"The setup needs {size_text(SPACE)}, and {size_text(free)} are free.", "Free some space on this drive and choose Set Up again.")
        self.note(f"{platform.platform()}, {os.cpu_count()} processor threads, {size_text(memory())} of memory, {size_text(free)} free")

    def extract(self, archive, target):
        """A folder is complete before it gets its name."""
        remove(target + ".new")
        with zipfile.ZipFile(archive) as z:
            members = z.infolist()
            for i, member in enumerate(members):
                if i % 50 == 0:
                    self.job.check()
                    self.event("activity", {"text": "Unpacking", "done": i, "all": len(members)})
                z.extract(member, target + ".new")
        remove(target)
        rename(target + ".new", target)

    def unpack(self):
        new = os.path.join(TOOLS, "unpacked")
        self.extract(f"{APP}/native/tools.zip", new)
        for name in ("host", "llvm", "parts"):
            remove(os.path.join(TOOLS, name))
            rename(os.path.join(new, name), os.path.join(TOOLS, name))
        remove(new)

    def ultrapack(self):
        self.extract(self.fetch(ULTRAPACK), os.path.join(PACKAGE_TOOLS, "ultrapack"))

    def packwright(self):
        """Its installer is the only form for Windows. It installs for this person only and into the folder of this app, so Windows asks for no permission.
        It opens Packwright at its end, also with /VERYSILENT, and has no setting against that."""
        target = os.path.join(PACKAGE_TOOLS, "packwright")
        file = self.fetch(PACKWRIGHT)
        remove(target)
        self.event("activity", {"text": "Installing Packwright"})
        code = run_installer([file, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CURRENTUSER", "/NOICONS", "/MERGETASKS=!desktopicon", f"/DIR={os.path.normpath(target)}"])
        if code:
            raise AppError("Packwright could not be installed", f"Its installer ended with code {code}.", "Choose Continue Setup to try again.")

    def finish(self):
        native = f"{PACKAGE_TOOLS}/ultrapack/PS5 UltraPack/_internal/backend/native"
        for name, file in (("unpack", f"{TOOLS}/host/rexglue.exe"), ("unpack", f"{TOOLS}/host/xexinfo.exe"), ("unpack", f"{TOOLS}/host/ps5-native-tool.exe"), ("unpack", f"{TOOLS}/llvm/bin/clang++.exe"),
                           ("unpack", f"{TOOLS}/llvm/bin/ld.lld.exe"), ("unpack", f"{TOOLS}/parts/options.json"), ("ultrapack", f"{native}/ultrapkg-tool.exe"), ("packwright", f"{PACKAGE_TOOLS}/packwright/Packwright.exe")):
            if not os.path.isfile(file):
                done = read_json(RECORD, {})
                done.pop(name, None)
                write_json(RECORD, done)
                raise AppError("The PS5 tools are not complete", f"There is no {file}.", "A virus scanner may have taken the file. Allow it there, then choose Continue Setup.")
        self.tool([f"{TOOLS}/host/rexglue.exe", "--version"], cwd=TOOLS)
        self.tool([f"{TOOLS}/llvm/bin/clang++.exe", "--version"], cwd=TOOLS)
        shutil.rmtree(setup.DOWNLOADS, ignore_errors=True)
