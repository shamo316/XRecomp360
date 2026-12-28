"""Sets up everything that a PS5 build needs, inside the app's own Linux system (PS5Installer of the Mac app). A setup that was stopped goes on at the step
where it was, and a newer app repeats only what changed. The steps in Linux are the same script as on the Mac, SDKData/ps5-setup/linux.sh."""
import glob, hashlib, os, re, shutil, time, urllib.request

from base import APP, DATA, NATIVE, SDK_COMMIT, SDK_VERSION, STATE, TOOLS, AppError, Cancelled, read_json, remove, run, size_text, write_json
from packager import jobs

STEPS = [
    ("check", "Check this PC"), ("tools", "Get the package tools"), ("packages", "Install the compiler"), ("sources", "Get the source code of the tools"), ("toolkit", "Build the PS5 toolkit"),
    ("cxx", "Build the C++ library"), ("graphics", "Build the graphics driver"), ("rexglue", "Get the source code of ReXGlue"), ("host", "Build ReXGlue's tool"), ("finish", "Check the result"),
]
GITHUB = "https://github.com"
# Everything comes from its own publisher and is compared with the checksum or commit here. The ones that the Mac uses too are those of PS5SetupCatalog.swift.
ULTRAPACK = (f"{GITHUB}/knutwurst/ps5-ultrapack/releases/download/v3.0.0/PS5-UltraPack-3.0.0-linux-x64.tar.gz", 91260321, "e5976f2f72555c15845b5579b84bdf370ae04c23401873d783a36b904b72ef57")
PACKWRIGHT = (f"{GITHUB}/itsmemac/Packwright/releases/download/v1.5.3/Packwright-v1.5.3-linux-x64.deb", 33776856, "5c8989a1a181a7bb487f938d524e514390f5ceb9c0c9de22320e13659899471b")
LLVM = (f"{GITHUB}/llvm/llvm-project/releases/download/llvmorg-20.1.8/llvm-project-20.1.8.src.tar.xz", 147242952, "6898f963c8e938981e6c4a302e83ec5beb4630147c7311183cf61069af16333d")
MESON = (f"{GITHUB}/mesonbuild/meson/releases/download/1.6.1/meson-1.6.1.tar.gz", 2276144, "1eca49eb6c26d58bbee67fd3337d8ef557c0804e30a6d16bfdf269db997464de")
COMMITS = {"PAYLOAD_COMMIT": "dfcd88c5b30c6afd60a8ee771e46fef23e6a6aa0", "MESA_COMMIT": "25771336e69cad54f8d8a6dacdfa198fd00cf9a9",
           "VULKAN_COMMIT": "7f492b4c6f67a4e8c8c67a4272cfeef22abea9cc", "REXGLUE_COMMIT": SDK_COMMIT, "REXGLUE_VERSION": SDK_VERSION}
PARTS = [
    ("Ubuntu 24.04 and its packages", "The Linux system, with the Clang 20 compiler", "Each package has its own", "https://ubuntu.com"),
    ("ps5-payload-sdk", "The open homebrew toolkit for the PS5", "GPL-3.0-or-later", f"{GITHUB}/ps5-payload-dev/sdk"),
    ("LLVM 20.1.8", "The C++ library for the PS5", "Apache-2.0 with LLVM exception", f"{GITHUB}/llvm/llvm-project"),
    ("PS5_Mesa", "The graphics driver", "MIT, and others in Mesa", f"{GITHUB}/mihawk-99/PS5_Mesa"),
    ("PS5_Vulkan", "Turns a program into the form that the PS5 starts", "GPL-3.0-or-later", f"{GITHUB}/mihawk-99/PS5_Vulkan"),
    (f"ReXGlue {SDK_VERSION} source", "Reads, recompiles and runs the game", "BSD-3-Clause, its tool GPL-3.0", f"{GITHUB}/rexglue/rexglue-sdk"),
    ("Meson 1.6.1", "Builds the graphics driver", "Apache-2.0", f"{GITHUB}/mesonbuild/meson"),
    ("PS5 UltraPack 3.0.0", "Makes the .pkg", "GPL-3.0-or-later", f"{GITHUB}/knutwurst/ps5-ultrapack"),
    ("Packwright 1.5.3", "Checks the .pkg", "GPL-3.0", f"{GITHUB}/itsmemac/Packwright"),
]
SPACE = 14 << 30
RECORD, SHARED, DOWNLOADS = f"{TOOLS}/setup.json", f"{TOOLS}/ps5-check/shared", f"{TOOLS}/downloads"


def digest(*files):
    result = hashlib.sha256()
    for name in files:
        with open(name, "rb") as f:
            result.update(f.read())
    return result.hexdigest()


def stamps():
    """What each step was made from. A step is repeated when this changes."""
    graphics, host = f"{APP}/runtime/graphics", f"{APP}/linux/host-tools"
    return {
        "tools": f"{ULTRAPACK[2]} {PACKWRIGHT[2]}", "packages": "1", "sources": " ".join(["1", *(COMMITS[k] for k in ("PAYLOAD_COMMIT", "MESA_COMMIT", "VULKAN_COMMIT")), MESON[2]]), "toolkit": "1", "cxx": f"1 {LLVM[2]}",
        "graphics": "1 " + digest(*(f"{graphics}/{n}" for n in ("build-driver.sh", "build-test.sh", "build-app.sh")), *sorted(glob.glob(f"{graphics}/include/**/*.h", recursive=True))),
        "rexglue": f"1 {SDK_COMMIT}",
        "host": "1 " + digest(f"{host}/CMakeLists.txt", f"{host}/shim/CommonCrypto/CommonDigest.h", f"{DATA}/xexinfo/xexinfo.cpp", f"{DATA}/sdk-patches/{SDK_VERSION}-mac.patch"),
    }


def is_ready():
    done = read_json(RECORD, {})
    return all(done.get(name) == value for name, value in stamps().items())


def has_started():
    return os.path.exists(RECORD)


class Setup:
    def __init__(self, job, event, free):
        self.job, self.event, self.free = job, event, free
        os.makedirs(f"{STATE}/logs", exist_ok=True)

    def note(self, text):
        self.log.write(text + "\n")
        self.event("line", text)

    def install(self):
        """Each step in Linux builds on the ones before, so the rest is repeated after a step that changed. The package tools stand alone."""
        with open(f"{STATE}/logs/setup.log", "a", encoding="utf-8") as self.log:
            try:
                wanted, again = stamps(), False
                self.event("step", "check")
                self.check()
                for folder in (SHARED, f"{SHARED}/setup", DOWNLOADS, f"{TOOLS}/pkg-tools"):
                    os.makedirs(folder, exist_ok=True)
                self.place_scripts()
                for name, title in STEPS:
                    self.job.check()
                    if name not in wanted:
                        continue
                    done = read_json(RECORD, {})
                    if done.get(name) == wanted[name] and not (again and name != "tools"):
                        continue
                    if name != "tools":
                        again = True
                    names = [n for n, _ in STEPS]
                    for later in [name] if name == "tools" else names[names.index(name):]:
                        done.pop(later, None)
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
            except OSError as error:
                self.log.write(f"[error] {error}\n")
                raise AppError("The setup stopped", str(error), "Check the internet connection and the free space, then choose Continue Setup.")

    def check(self):
        free = self.free()
        if free is not None and not has_started() and free < SPACE:
            raise AppError("There is not enough free space", f"The setup needs {size_text(SPACE)}, and {size_text(free)} are free on the drive with the Linux system.", "Free some space on this drive and choose Set Up again.")
        if os.uname().machine != "x86_64":
            raise AppError("This PC has another kind of processor", f"The PS5 tools need an Intel or AMD processor, and this one is {os.uname().machine}.", "Use another PC.")
        with open("/proc/meminfo") as f:
            memory = int(re.search(r"MemTotal:\s+(\d+)", f.read())[1]) * 1024
        self.note(f"{os.cpu_count()} processor threads and {size_text(memory)} of memory for Linux, {size_text(free) if free is not None else 'an unknown amount'} free")

    def place_scripts(self):
        """The scripts of the PS5 runtime look for the shared folder at /shared, as in the virtual machine of the Mac."""
        shutil.copyfile(f"{APP}/linux/vm.sh", f"{TOOLS}/ps5-check/vm.sh")
        os.chmod(f"{TOOLS}/ps5-check/vm.sh", 0o755)
        if os.environ.get("XR_SHARED") or os.path.realpath("/shared") == os.path.realpath(SHARED):
            return
        if os.path.lexists("/shared"):
            raise AppError("There is another folder named /shared", "The Linux system of this app should not have one.", "This is a problem of XRecomp360. Send the problem report.")
        os.symlink(SHARED, "/shared")

    def fetch(self, file):
        url, size, sha256 = file
        name = url.rsplit("/", 1)[1]
        target = f"{DOWNLOADS}/{name}"
        if os.path.isfile(target) and digest(target) == sha256:
            return target
        self.note(f"Downloading {url}")
        for pause in (5, 15, 30, None):
            try:
                self.job.check()
                have = hashlib.sha256()
                with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "XRecomp360"}), timeout=60) as source, open(target + ".part", "wb") as f:
                    done = 0
                    while block := source.read(1 << 20):
                        self.job.check()
                        f.write(block)
                        have.update(block)
                        done += len(block)
                        self.event("activity", {"text": f"Downloading {name}", "done": done >> 20, "all": size >> 20})
                break
            except OSError as error:
                self.note(f"The download stopped: {error}")
                if pause is None:
                    raise AppError("A download failed", f"{name}: {error}", "Check the internet connection and choose Continue Setup.")
                time.sleep(pause)
        if have.hexdigest() != sha256:
            remove(target + ".part")
            raise AppError("The download is not the expected file", f"The SHA-256 of {name} does not match, so it was deleted without being used.", "Try again. If it happens again, do not use the file.")
        os.replace(target + ".part", target)
        return target

    def tool(self, command, env=None, cwd="/"):
        def line(text):
            self.event("line", text)
            if m := re.match(r"\[(\d+)/(\d+)\] ", text):
                self.event("activity", {"text": "Building", "done": int(m[1]), "all": int(m[2])})
            elif m := re.match(r"\[ *(\d+)%\] ", text):  # make counts in percent
                self.event("activity", {"text": "Building, percent", "done": int(m[1]), "all": 100})
        clean = {} if NATIVE else {"HOME": "/root", "PATH": "/usr/sbin:/usr/bin:/sbin:/bin", **COMMITS, **(env or {})}
        code, tail = run(command, self.job, line, cwd, clean, self.log)
        if code:
            raise AppError("A step of the setup failed", f"{tail[-1] if tail else 'The tool gave no reason.'}", "Check the internet connection and the free space, then choose Continue Setup. It goes on where it stopped.", "\n".join(tail))

    def linux(self, step):
        self.event("activity", {"text": dict(STEPS)[step]})
        self.tool(["bash", f"{DATA}/ps5-setup/linux.sh", step])

    # The steps

    def tools(self):
        for name, file, command in (("ultrapack", ULTRAPACK, ["tar", "xzf"]), ("packwright", PACKWRIGHT, ["dpkg-deb", "-x"])):
            archive, target = self.fetch(file), f"{TOOLS}/pkg-tools/{name}"
            remove(target + ".new")
            os.makedirs(target + ".new")
            self.tool([*command, archive, *(["-C"] if command[0] == "tar" else []), target + ".new"])
            remove(target)
            os.rename(target + ".new", target)

    def packages(self):
        self.linux("packages")
        # For the picture in the PS5 library, and what the two package tools need.
        self.tool(["apt-get", "install", "-y", "-q", "-o", "Acquire::Retries=5", "--no-install-recommends", "python3-pil", "fonts-dejavu-core", "libssl3t64", "libfontconfig1", "zlib1g"], {"DEBIAN_FRONTEND": "noninteractive"})

    def sources(self):
        shutil.copyfile(self.fetch(MESON), f"{SHARED}/setup/meson.tar.gz")
        self.linux("sources")

    def toolkit(self):
        self.linux("toolkit")

    def cxx(self):
        shutil.copyfile(self.fetch(LLVM), f"{SHARED}/setup/llvm.tar.xz")
        self.linux("cxx")

    def graphics(self):
        self.tool(["sh", f"{APP}/runtime/graphics/build-on-mac.sh"], {"PS5_CHECK": f"{TOOLS}/ps5-check", "OUT": "none", "NINJA_EXTRA": jobs()})

    def rexglue(self):
        self.linux("rexglue")

    def host(self):
        self.tool(["bash", f"{APP}/linux/host-tools/build.sh", f"/root/sdk-{SDK_VERSION}", DATA, f"{TOOLS}/host", jobs()])

    def finish(self):
        native = f"{TOOLS}/pkg-tools/ultrapack/PS5 UltraPack/_internal/backend/native"
        for file in (f"{TOOLS}/host/rexglue", f"{TOOLS}/host/xexinfo", "/root/ps5sdk/bin/prospero-clang", "/root/ps5sdk/target/lib/libc++.a", "/root/radv/work/test/libradv.a", f"/root/sdk-{SDK_VERSION}/CMakeLists.txt",
                     f"{native}/ultrapkg-tool", f"{TOOLS}/pkg-tools/packwright/opt/packwright/Packwright"):
            if not os.path.isfile(file):
                remove(RECORD)
                raise AppError("The PS5 tools are not complete", f"There is no {file}.", "Choose Continue Setup. It makes the tools again.")
        self.tool([f"{TOOLS}/host/rexglue", "--version"], cwd="/tmp")
        for folder in (DOWNLOADS, f"{SHARED}/setup"):
            remove(folder)
