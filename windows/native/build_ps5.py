#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Builds a game's recompiled project into an app folder for the PS5, on Windows or any other system with Clang 20 and Python 3.
It does the work of recompstudio-ps5-runtime/rexglue/build.sh and graphics/pack-app.sh with the finished parts of make_parts.sh.
The output holds code made from the game: it is for the owner of that copy only.
usage: build_ps5.py <parts> <folder of clang, ld.lld and llvm-*> <converter> <project> <game name> <app id> <title> <work folder> <output folder>
APP_VERSION is shown in game.log, JOBS is the number of files compiled at once."""
import bisect, concurrent.futures, glob, hashlib, json, os, re, shutil, struct, subprocess, sys

EXE = ".exe" if os.name == "nt" else ""
QUIET = {"creationflags": 0x08000000} if os.name == "nt" else {}  # no console window for each program
WRAPPED = """abort malloc calloc realloc free posix_memalign aligned_alloc opendir readdir closedir pthread_create pthread_join pthread_detach sceVideoOutOpen
_ZNSt3__14__fs10filesystem12__remove_allERKNS1_4pathEPNS_10error_codeE""".split()
STUBS = "libkernel libSceLibcInternal libSceAgc libSceAgcDriver libSceVideoOut libSceSystemService libSceAudioOut libScePad libSceUserService libSceSaveData_native".split()


class BuildError(Exception):
    pass


def slashes(path):
    return os.path.abspath(path).replace("\\", "/")


def read(path, mode="rb"):
    with open(path, mode, **({} if "b" in mode else {"encoding": "utf-8"})) as f:
        return f.read()


def write(path, data):
    data = data.encode() if isinstance(data, str) else data
    if not os.path.isfile(path) or read(path) != data:
        with open(path, "wb") as f:
            f.write(data)


def run(command, env=None, quiet=False):
    done = subprocess.run(command, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **QUIET)
    text = done.stdout.decode("utf-8", "replace").strip()
    if done.returncode:
        raise BuildError(text or f"{os.path.basename(command[0])} ended with code {done.returncode}")
    if text and not quiet:
        print(text, flush=True)
    return text


def quoted(word):
    return '"' + word.replace("\\", "\\\\").replace('"', '\\"') + '"'


class Build:
    def __init__(self, parts, llvm, converter, project, game, app_id, title, work, out):
        self.parts, self.llvm, self.converter, self.project, self.work = slashes(parts), slashes(llvm), slashes(converter), slashes(project), slashes(work)
        self.game, self.app_id, self.title, self.app = game, app_id, title, f"{slashes(out)}/{app_id}"
        if not re.fullmatch(r"PPSA\d{5}", app_id):
            raise BuildError("The app id must be PPSA and five digits")
        self.main = f"{self.project}/generated/default"
        if not os.path.isfile(f"{self.main}/sources.cmake"):
            raise BuildError(f"There is no generated code in {self.main}")
        self.toolkit, self.objects = f"{self.parts}/toolkit", f"{self.work}/objects"
        os.makedirs(self.objects, exist_ok=True)
        self.options, self.version = json.loads(read(f"{self.parts}/options.json")), read(f"{self.parts}/version", "r").strip()
        # Clang looks for the toolkit of this target here.
        self.env = {**os.environ, "SCE_PROSPERO_SDK_DIR": self.toolkit + "/"}
        self.used = set()

    def program(self, name):
        return f"{self.llvm}/{name}{EXE}"

    def listed(self, name, words):
        """Long commands go into a file: Windows allows 32767 characters."""
        path = f"{self.work}/{name}.rsp"
        write(path, "\n".join(quoted(word) for word in words) + "\n")
        return "@" + path

    def compiler(self, folders, defines):
        kit = self.toolkit
        before = ["--start-no-unused-arguments", "-target", "x86_64-sie-ps5", "-fvisibility-nodllstorageclass=default", "-isysroot", kit,
                  "-stdlib++-isystem", f"{kit}/target/include/c++/v1", "--sysroot", kit,
                  "-fno-stack-protector", "-fno-plt", "-femulated-tls", "-frtti", "-fexceptions", "--end-no-unused-arguments"]
        made = [f"{self.parts}/include/{name}" for name in ("rex", "made", "imgui", "simde", "simde/simde")]
        return [*before, *(f"-D{name}={value}" for name, value in defines.items()), *(f"-I{folder}" for folder in (f"{self.parts}/include/src", *folders, *made)), *self.options]

    def jobs_of(self, name, sources, folders, defines, header=None, own=()):
        """What to compile: (group, output, options, source, what else it depends on)."""
        place, options = f"{self.objects}/{name}", self.compiler(folders, defines)
        os.makedirs(place, exist_ok=True)
        jobs, loaded, first = [], [], None
        if header:
            # The generated files start with the same large header. It is compiled once and then only loaded.
            write(f"{place}/header.hxx", f'#pragma clang system_header\n#include "{header}"\n')
            write(f"{place}/header.cxx", "")
            # Clang writes the header's folder into the output, so the options are those of CMake.
            first = (f"{place}/header.pch", [*options, "-Winvalid-pch", "-fpch-instantiate-templates", "-Xclang", "-emit-pch", "-Xclang", "-include", "-Xclang", f"{place}/header.hxx", "-x", "c++-header"], f"{place}/header.cxx")
            loaded = ["-Winvalid-pch", "-Xclang", "-include-pch", "-Xclang", f"{place}/header.pch", "-Xclang", "-include", "-Xclang", f"{place}/header.hxx"]
        for source in sources:
            jobs.append((f"{place}/{os.path.basename(source)}.o", options + loaded, source))
        for source, more in own:
            jobs.append((f"{place}/own_{os.path.basename(source)}.o", options + more, source))
        return first, jobs

    def compile(self, groups):
        """Each output has a file with the key of all it was made from, so only what changed is compiled again."""
        def key(options, source, more=""):
            return hashlib.sha256("\0".join([self.version, more, *options, hashlib.sha256(read(source)).hexdigest()]).encode()).hexdigest()

        def missing(job, more):
            output, options, source = job
            self.used.add(output)
            value = key(options, source, more)
            fresh = os.path.isfile(output) and os.path.isfile(output + ".key") and read(output + ".key", "r") == value
            return None if fresh else (job, value)

        def make(item):
            (output, options, source), value = item
            if os.path.exists(output + ".key"):
                os.remove(output + ".key")
            words = self.listed("objects/" + os.path.relpath(output, self.objects).replace(os.sep, "/"), [*options, "-o", output, "-c", source])
            run([self.program("clang++"), words], self.env)
            os.remove(words[1:])
            write(output + ".key", value)

        waves = [[], []]
        for (first, jobs), headers in groups:
            digest = hashlib.sha256(b"".join(hashlib.sha256(read(path)).digest() for path in headers)).hexdigest()
            waves[0] += [missing(first, digest)] if first else []
            waves[1] += [missing(job, digest) for job in jobs]
        waves = [[item for item in wave if item] for wave in waves]
        total, done = sum(map(len, waves)) + 1, 0
        self.total = total
        with concurrent.futures.ThreadPoolExecutor(max(1, int(os.environ.get("JOBS") or os.cpu_count() or 2))) as pool:
            for wave in waves:
                running = {pool.submit(make, item): item[0][2] for item in wave}
                for future in concurrent.futures.as_completed(running):
                    try:
                        future.result()
                    except BaseException:
                        for other in running:
                            other.cancel()
                        raise
                    done += 1
                    print(f"[{done}/{total}] Building {os.path.basename(running[future])}", flush=True)

    def sources(self, folder):
        text = read(f"{folder}/sources.cmake", "r")
        found = re.search(r"set\(GENERATED_SOURCES\s(.*?)\)", text, re.S)
        names = [line.strip() for line in found[1].splitlines() if line.strip()] if found else []
        paths = [name.replace("${CMAKE_CURRENT_LIST_DIR}", folder) for name in names]
        if not paths or any("$" in path or not os.path.isfile(path) for path in paths):
            raise BuildError(f"{folder}/sources.cmake is not in the form of this version of ReXGlue")
        header = glob.glob(glob.escape(folder) + "/*_pch.h")
        return paths, slashes(header[0]) if len(header) == 1 else None

    def dlls(self):
        """The game's DLL files: ReXGlue lists them as libraries of their own."""
        path = f"{self.main}/dll_targets.cmake"
        text = read(path, "r") if os.path.isfile(path) else ""
        names, folders = re.findall(r"add_library\(([^ ]+) SHARED", text), re.findall(r"\n *include\(([^)]+)/sources.cmake\)", text)
        if len(names) != len(folders):
            raise BuildError(f"{path} is not in the form of this version of ReXGlue")
        return [(name, re.sub(r"\W", "_", re.sub(r"^(\d)", r"_\1", name)), slashes(f"{self.project}/{folder}")) for name, folder in zip(names, folders)]

    def join_dll(self, name, objects):
        """Joins a DLL's objects and hides the names that all recompiled files share, as rexglue/app/hide-names.sh does."""
        out, keep = f"{self.objects}/dll_{name}.o", {f"ReXRegisterModule_{name}", f"ReXGetModuleImage_{name}"}
        run([self.program("ld.lld"), "--rsp-quoting=posix", self.listed(f"dll_{name}", ["-r", "-o", out + ".all", *objects])])
        defined = set(run([self.program("llvm-nm"), "--defined-only", "--extern-only", "--format=just-symbols", out + ".all"], quiet=True).split())
        if keep - defined:
            raise BuildError(f"The recompiled DLL lacks {', '.join(sorted(keep - defined))}")
        write(out + ".names", "\n".join(sorted(n for n in defined - keep if not n.startswith("_Z"))) + "\n")
        run([self.program("llvm-objcopy"), f"--localize-symbols={out}.names", out + ".all", out])
        os.remove(out + ".all")
        return out

    def link(self, build_id, objects):
        parts, lib = self.parts, f"{self.toolkit}/target/lib"
        os.makedirs(f"{self.work}/symbols", exist_ok=True)
        program = f"{self.work}/symbols/{build_id}.elf"
        ready = [f"{parts}/objects/{name}.o" for name in ("app_crt", "app_ps5", "system_ps5", "folders_ps5", "threads_ps5")] + sorted(slashes(p) for p in glob.glob(glob.escape(f"{parts}/objects") + "/libc_*.o"))
        whole = read(f"{parts}/lib/whole.txt", "r").split()
        others = sorted(slashes(p) for p in glob.glob(glob.escape(f"{parts}/lib") + "/*.a") if os.path.basename(p) != "libradv.a")
        run([self.program("ld.lld"), "--rsp-quoting=posix", self.listed("link", [
            "-m", "elf_x86_64", "-pie", "--eh-frame-hdr", "-z", "max-page-size=0x4000", "-mllvm", "-emulated-tls",
            "-T", f"{parts}/link/app.ld", "-L", f"{parts}/link", "-e", "_start", "--no-relax", "--no-dependent-libraries", "--no-dynamic-linker", *(f"--wrap={name}" for name in WRAPPED),
            "--version-script", f"{parts}/link/symbols.map", "--exclude-libs=ALL", "-o", program, *ready,
            "--whole-archive", *objects, *(f"{parts}/lib/{name}" for name in whole), "--no-whole-archive",
            "--start-group", *others, *(f"{lib}/{name}.a" for name in ("libc++", "libc++experimental", "libc++abi", "libunwind")), "--end-group",
            "--as-needed", *(f"{lib}/{name}.so" for name in STUBS), "--hash-style=gnu"])])
        return program

    def check_calls(self, program):
        """Looks for system calls in the program's code. One is the bytes 0F 05, but these can also be a part of another instruction. So only the functions
        that hold them are disassembled: for a large game that takes seconds instead of minutes."""
        data = read(program)
        table, size, count = int.from_bytes(data[40:48], "little"), int.from_bytes(data[58:60], "little"), int.from_bytes(data[60:62], "little")
        found = []
        for i in range(count):
            kind, flags, address, offset, length = struct.unpack_from("<4xIQQQQ", data, table + i * size)
            if kind == 1 and flags & 4:  # filled by the program, and code
                at = data.find(b"\x0f\x05", offset, offset + length)
                while at >= 0:
                    found.append(address + at - offset)
                    at = data.find(b"\x0f\x05", at + 1, offset + length)
        del data
        if not found:
            return
        names = {}
        for line in run([self.program("llvm-nm"), "-n", "--defined-only", program], quiet=True).splitlines():
            parts = line.split(" ", 2)
            if len(parts) == 3 and parts[1] in "tTwW":
                names[int(parts[0], 16)] = parts[2]
        starts = sorted(names)
        if not starts or found[0] < starts[0]:
            raise BuildError("The program could not be checked")
        wanted, groups = sorted({names[starts[bisect.bisect_right(starts, address) - 1]] for address in found}), [[]]
        for name in wanted:
            if sum(len(other) + 1 for other in groups[-1]) + len(name) > 20000:
                groups.append([])
            groups[-1].append(name)

        def look(group):
            done = subprocess.run([self.program("llvm-objdump"), "-d", "--no-show-raw-insn", "--disassemble-symbols=" + ",".join(group), program], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **QUIET)
            if done.returncode or done.stdout.count(b">:\n") + done.stdout.count(b">:\r\n") < len(group):
                raise BuildError("The program could not be checked: " + done.stderr.decode("utf-8", "replace")[-300:])
            return re.search(rb"\tsyscall\b", done.stdout) is not None
        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            if any(pool.map(look, groups)):
                raise BuildError("The program makes a system call of its own")
        print(f"No system calls ({len(wanted)} functions looked at)", flush=True)

    def pack(self, program):
        """Converts and fake-signs the program and adds what an installed app has. An app may only call the console's libraries."""
        lib, console = f"{self.toolkit}/target/lib", f"{self.parts}/console"
        names = f"{self.work}/names.txt"
        with open(names, "wb") as f:
            if subprocess.run([self.program("llvm-nm"), "-n", "-C", "--defined-only", program], stdin=subprocess.DEVNULL, stdout=f, **QUIET).returncode:
                raise BuildError("The names of the program could not be read")
        self.check_calls(program)
        new = self.app + "/.program-unfinished"
        shutil.rmtree(new, ignore_errors=True)
        os.makedirs(new + "/sce_sys"), os.makedirs(new + "/sce_module")
        converted = program + ".converted"
        stubs = [word for name in STUBS for word in ("--stub", f"{lib}/{name}.so")]
        run([self.converter, "link", "--in", program, "--out", converted, *stubs, "--module-sdk", "0x02000009", "--companion-sdk", "0x08050001", "--file-name", "eboot.elf"])
        # The console's file is libSceSaveData.native.prx and the library in it libSceSaveData_native. The converter would shorten the second name.
        write(converted, re.sub(rb"libSceSaveData_native\.(s?prx)", rb"libSceSaveData.native.\1", read(converted)))
        run([self.converter, "self", "--sign", "--in", converted, "--out", new + "/eboot.bin", "--magic", "0x1D3D154F"])
        os.remove(converted)
        run([self.converter, "self", "--inspect", "--file", new + "/eboot.bin"])
        shutil.copyfile(f"{console}/libc.prx", new + "/sce_module/libc.prx")
        shutil.copyfile(f"{console}/icon0.png", new + "/sce_sys/icon0.png")
        param = json.loads(read(f"{console}/param.json", "r").replace("99872", self.app_id.removeprefix("PPSA")))
        param["localizedParameters"]["en-US"]["titleName"] = self.title
        write(new + "/sce_sys/param.json", json.dumps(param, indent=2))
        # With the names next to the program, game.log can name the places of a crash.
        with open(names, "rb") as f:
            named = subprocess.run([sys.executable, "-I", "-X", "utf8", f"{self.parts}/tools/place_names.py", new + "/names.bin"], stdin=f, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **QUIET)
        if named.returncode or not os.path.getsize(new + "/eboot.bin"):
            raise BuildError("The names of the program could not be written: " + named.stdout.decode("utf-8", "replace").strip())
        os.remove(names)
        # Whole first, so that a stop in the middle never leaves half of a program under its name. The game's files stay.
        for name in ("eboot.bin", "names.bin", "sce_sys", "sce_module"):
            old = f"{self.app}/{name}"
            shutil.rmtree(old) if os.path.isdir(old) else os.path.exists(old) and os.remove(old)
        for name in ("names.bin", "sce_sys", "sce_module", "eboot.bin"):
            os.rename(f"{new}/{name}", f"{self.app}/{name}")
        os.rmdir(new)

    def build(self):
        app, dlls = f"{self.parts}/app", self.dlls()
        generated = [self.main] + [folder for _, _, folder in dlls]
        hooks = sorted(slashes(p) for p in glob.glob(glob.escape(self.project) + "/src/*.cpp") if os.path.basename(p) != "main.cpp")
        headers = {folder: sorted(glob.glob(glob.escape(folder) + "/*.h")) for folder in generated}
        own_headers = sorted(glob.glob(glob.escape(self.project) + "/src/*.h"))
        if dlls:
            write(f"{self.work}/linked_modules.cpp", "#include <rex/kernel/linked_module.h>\n" + "".join(
                f'extern "C" void ReXRegisterModule_{i}(rex::kernel::IFunctionRegistrar*);\nextern "C" const rex::ppc::PPCImage* ReXGetModuleImage_{i}();\n' for _, i, _ in dlls)
                + "static constexpr rex::kernel::LinkedModule kModules[] = {\n" + "".join(f'    {{"{name}", ReXRegisterModule_{i}, ReXGetModuleImage_{i}}},\n' for name, i, _ in dlls)
                + "    {nullptr, nullptr, nullptr},\n};\n[[maybe_unused]] static const bool kSet = (rex::kernel::linked_modules = kModules, true);\n")
        digest = hashlib.sha256((self.version + self.app_id).encode())
        for path in [*sorted(p for folder in generated for p in glob.glob(glob.escape(folder) + "/*.cpp")), *hooks]:
            digest.update(hashlib.sha256(read(path)).digest())
        build_id = os.environ.get("BUILD_ID") or digest.hexdigest()[:8]
        os.makedirs(f"{self.work}/title", exist_ok=True)
        titles = {"APP_TITLE": self.title, "APP_VERSION": os.environ.get("APP_VERSION") or "unknown", "APP_PLATFORM": "Windows"}
        write(f"{self.work}/title/app_title.h", "".join(f"#define {name} {json.dumps(value, ensure_ascii=False)}\n" for name, value in titles.items()))

        paths, header = self.sources(self.main)
        text = '"{}"'.format
        defines = {"BUILD_ID": text(build_id), "GAME_INIT_HEADER": text(self.game + "_init.h"), "GAME_NAME": text(self.game)}
        folders = [self.main, f"{self.project}/generated", self.project]
        own = [(f"{app}/{name}.cpp", []) for name in ("console_drivers", "console_screen", "save_copies", "saved_data_place", "thread_variables_ps5", "remove_folder_ps5")]
        own += [(path, []) for path in hooks] + ([(f"{self.work}/linked_modules.cpp", [])] if dlls else [])
        # Only the start of the app has the build's name and the title, so a new title does not compile the game again.
        start = (f"{app}/game_main.cpp", [f'-DAPP_ID="{self.app_id}"', f"-I{self.work}/title"])
        del defines["BUILD_ID"]
        plain = self.jobs_of("game", paths, folders, defines, header)
        ours = self.jobs_of("app", [], folders, defines, own=own)
        first = self.jobs_of("app", [], folders, {**defines, "BUILD_ID": text(build_id)}, own=[start])
        title = [f"{self.work}/title/app_title.h"]
        groups = [(plain, headers[self.main]), (ours, headers[self.main] + own_headers), (first, headers[self.main] + title)]
        joined = []
        for _, i, folder in dlls:
            sources, dll_header = self.sources(folder)
            made = self.jobs_of(f"dll_{i}", sources, [folder], {"ReXRegisterModule": f"ReXRegisterModule_{i}", "ReXGetModuleImage": f"ReXGetModuleImage_{i}"}, dll_header)
            groups.append((made, headers[folder]))
            joined.append((i, [job[0] for job in made[1]]))
        self.compile(groups)
        # What an earlier state of the game left would only take room.
        for path in glob.glob(glob.escape(self.objects) + "/*/*"):
            if path.endswith((".o", ".pch")) and slashes(path) not in self.used:
                os.remove(path)
        print(f"[{self.total}/{self.total}] Linking {self.title}", flush=True)
        # The order is that of CMake, so that the program is the same as the one made in Linux.
        late = ("own_thread_variables_ps5.cpp.o", "own_remove_folder_ps5.cpp.o", "own_linked_modules.cpp.o")
        ours = [job[0] for job in ours[1]]
        last = [path for name in late for path in ours if path.endswith("/" + name)]
        objects = [first[1][0][0], *(path for path in ours if path not in last), *(job[0] for job in plain[1]), *last[:2],
                   *(self.join_dll(i, files) for i, files in joined), *last[2:]]
        program = self.link(build_id, objects)
        os.makedirs(self.app, exist_ok=True)
        self.pack(program)
        # A crash of an earlier build is looked up here too. Without the code the names take little room.
        run([self.program("llvm-objcopy"), "--only-keep-debug", program, program + ".new"])
        os.replace(program + ".new", program)
        for old in sorted(glob.glob(glob.escape(self.work) + "/symbols/*.elf"), key=os.path.getmtime)[:-20]:
            os.remove(old)
        print(f"Ready: {self.app}, build {build_id}")


if __name__ == "__main__":
    if len(sys.argv) != 10:
        sys.exit(__doc__)
    try:
        Build(*sys.argv[1:]).build()
    except (BuildError, OSError) as error:
        sys.exit(f"{error}\nThe build stopped")
