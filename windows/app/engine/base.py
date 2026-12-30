"""What all parts of the engine share: folders, errors in plain words, and running a tool."""
import ctypes, json, os, re, shutil, signal, subprocess, sys, threading, time

NATIVE = os.name == "nt"  # directly on Windows. Otherwise the engine runs in the Linux system that launcher.ps1 made
if NATIVE:
    HOME = os.path.join(os.environ.get("LOCALAPPDATA") or os.path.expanduser("~"), "XRecomp360")
    PLACES = (os.path.dirname(os.path.dirname(os.path.abspath(__file__))), os.path.join(HOME, "tools"), os.path.join(HOME, "work"))
else:
    PLACES = ("/opt/xrecomp360/app", "/opt/xrecomp360/tools", "/var/lib/xrecomp360")
APP = os.environ.get("XR_APP", PLACES[0])        # this app. In Linux, bootstrap.sh copied it from Windows
TOOLS = os.environ.get("XR_TOOLS", PLACES[1])    # what the setup made
STATE = os.environ.get("XR_STATE", PLACES[2])    # projects, queue and logs
DATA = os.path.join(APP, "data")                                 # SDKData of the Mac app
SDK_VERSION = "0.16.1"
SDK_COMMIT = "62ca06cdb403dcd7c3b87407d8295d6ec90d5e60"


def version():
    try:
        return open(os.path.join(APP, "VERSION"), encoding="utf-8").read().strip()
    except OSError:
        return "unknown"


def build():
    """The build number of the installed app, which goes up also when the version stays. None in a version without an installer."""
    return (read_json(os.path.join(APP, "data", "update.json")) or {}).get("build")


class AppError(Exception):
    def __init__(self, title, explanation="", suggestion="", details=""):
        super().__init__(title)
        self.title, self.explanation, self.suggestion, self.details = title, explanation, suggestion, details

    def json(self):
        return {"title": self.title, "explanation": self.explanation, "suggestion": self.suggestion, "details": self.details}


class Cancelled(Exception):
    pass


def size_text(n):
    for unit in ("bytes", "KB", "MB", "GB"):
        if n < 1000 or unit == "GB":
            return f"{n:.0f} {unit}" if unit in ("bytes", "KB") else f"{n:.1f} {unit}"
        n /= 1000


def write_json(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".new", "w", encoding="utf-8", newline="\n") as f:
        json.dump(value, f, indent=1, ensure_ascii=False)
        f.flush()
        os.fsync(f.fileno())
    for pause in (0.05, 0.2, 1, 3, None):
        try:
            return os.replace(path + ".new", path)
        except PermissionError:  # on Windows, while someone reads the old one
            if pause is None or not NATIVE:
                raise
            time.sleep(pause)


def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def read_record(path):
    """A record that is about to be changed or counted on. A file that is there and cannot be read stops the work, because an empty record in its
    place would be written over what is known about all other games. A damaged file gives way to its copy."""
    for pause in (0.05, 0.2, 1, 3, None):
        try:
            with open(path, encoding="utf-8") as f:
                found = json.load(f)
            if isinstance(found, dict):
                return found
            break
        except FileNotFoundError:
            break
        except ValueError:
            break
        except OSError as error:
            if pause is None:
                raise AppError("A file of XRecomp360 cannot be read", f"{os.path.basename(path)}: {error.strerror or error}", "Another program may use it at the moment, such as a virus scanner or a backup. Try again in a minute. Nothing was changed.")
            time.sleep(pause)
    copy = read_json(path + ".copy")
    if os.path.exists(path):
        try:
            os.replace(path, path + ".damaged")  # for a look later. The next record does not take its place
        except OSError:
            pass
    return copy if isinstance(copy, dict) else {}


def write_record(path, value):
    write_json(path, value)
    try:
        write_json(path + ".copy", value)
    except OSError:
        pass  # the record itself is written


def tree_size(path):
    if not os.path.isdir(path):
        return os.path.getsize(path)
    return sum(os.lstat(os.path.join(folder, name)).st_size for folder, _, names in os.walk(path) for name in names)


def remove(path):
    """Windows refuses to delete a file that is read-only, and for a moment one that a virus scanner has open."""
    def again(function, name, error):
        if not NATIVE or isinstance(error, FileNotFoundError):
            raise error
        os.chmod(name, 0o700)
        for pause in (0, 0.2, 1, 3, None):
            try:
                return function(name)
            except PermissionError:
                if pause is None:
                    raise
                time.sleep(pause)
    if os.path.islink(path) or os.path.isfile(path):
        try:
            os.remove(path)
        except PermissionError as error:
            again(os.remove, path, error)
    elif os.path.isdir(path):
        shutil.rmtree(path, onexc=again) if sys.version_info >= (3, 12) else shutil.rmtree(path)


def rename(old, new):
    """The same for a folder that was just written."""
    for pause in (0.2, 1, 3, 10, None):
        try:
            return os.rename(old, new)
        except PermissionError:
            if pause is None or not NATIVE:
                raise
            time.sleep(pause)


def memory():
    """The memory of this PC in bytes. In Linux, that of the Linux system."""
    if not NATIVE:
        return os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
    status = (ctypes.c_uint64 * 8)(64)  # MEMORYSTATUSEX: its size and the load, then the memory
    ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(status))
    return status[1]


def hexa(address):
    return f"0x{address:08X}"


class Job:
    """One piece of work that can be cancelled. It ends the tool that runs at that moment, with everything the tool started."""

    def __init__(self):
        self.lock = threading.Lock()
        self.stopped = False
        self.process = None

    def check(self):
        if self.stopped:
            raise Cancelled()

    def cancel(self):
        with self.lock:
            self.stopped = True
            process = self.process
        if process:
            end(process)


# A tool on Windows gets no window of its own, and the PC stays usable while it works.
OWN_GROUP = {"creationflags": 0x08000000 | 0x4000} if NATIVE else {"start_new_session": True}


def end(process):
    if NATIVE:
        subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)], stdin=subprocess.DEVNULL, capture_output=True, **OWN_GROUP)
        return
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except (ProcessLookupError, PermissionError):
        return

    def force():
        try:
            process.wait(10)
        except subprocess.TimeoutExpired:
            pass
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
    threading.Thread(target=force, daemon=True).start()


def run(command, job, line=None, cwd=None, env=None, log=None):
    """Runs a tool to its end and gives each line of its output to `line`. Returns the exit code and the last lines."""
    job.check()
    tail = []
    if log:
        log.write("$ " + " ".join(command) + "\n")
    environment = {**os.environ, "LANG": "C.UTF-8", **(env or {})}
    with job.lock:
        if job.stopped:
            raise Cancelled()
        process = subprocess.Popen(command, cwd=cwd, env=environment, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **OWN_GROUP)
        job.process = process
    try:
        for raw in process.stdout:
            # Programs that redraw a line put \r between its states. The last one counts.
            text = raw.decode("utf-8", "replace").rstrip("\r\n").rsplit("\r", 1)[-1]
            text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", text)
            if log:
                log.write(text + "\n")
            if text.strip():
                tail = tail[-29:] + [text]
            if line:
                line(text)
        code = process.wait()
    finally:
        if process.poll() is None:
            end(process)
            process.wait()
        with job.lock:
            job.process = None
        if log:
            log.flush()
    if job.stopped:
        raise Cancelled()
    return code, tail


def capture(command, job, env=None):
    """The output of a short tool, with the messages apart."""
    job.check()
    process = subprocess.Popen(command, env={**os.environ, "LANG": "C.UTF-8", **(env or {})}, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **OWN_GROUP)
    with job.lock:
        job.process = process
    try:
        out, problem = process.communicate()
    finally:
        with job.lock:
            job.process = None
    job.check()
    return process.returncode, out, problem.decode("utf-8", "replace").strip()


def stamp():
    return time.strftime("%Y%m%dT%H%M%S", time.gmtime())


def end_earlier(record):
    """Ends an earlier server whose window was closed, and writes down this one."""
    try:
        with open(record) as f:
            old = int(f.read())
        if old != os.getpid() and is_server(old):
            if NATIVE:
                subprocess.run(["taskkill", "/T", "/F", "/PID", str(old)], stdin=subprocess.DEVNULL, capture_output=True, **OWN_GROUP)
            else:
                os.kill(old, signal.SIGTERM)
            for _ in range(150):
                if not is_server(old):
                    break
                time.sleep(0.1)
    except (OSError, ValueError):
        pass
    with open(record, "w") as f:
        f.write(str(os.getpid()))


def is_server(pid):
    if not NATIVE:
        try:
            with open(f"/proc/{pid}/cmdline", "rb") as f:
                return b"server.py" in f.read()
        except OSError:
            return False
    # The app has its own copy of Python, so a process of that file is ours.
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.restype = ctypes.c_void_p
    process = kernel.OpenProcess(0x1000, False, pid)
    if not process:
        return False
    name, size, code = ctypes.create_unicode_buffer(1024), ctypes.c_uint32(1024), ctypes.c_uint32()
    known = kernel.QueryFullProcessImageNameW(ctypes.c_void_p(process), 0, name, ctypes.byref(size)) and kernel.GetExitCodeProcess(ctypes.c_void_p(process), ctypes.byref(code))
    kernel.CloseHandle(ctypes.c_void_p(process))
    return bool(known) and code.value == 259 and os.path.normcase(name.value) == os.path.normcase(sys.executable)


def run_installer(command):
    """Runs an installer for Windows. A program that it opens at its end is closed at once, together with everything else that it left running."""
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateJobObjectW.restype = ctypes.c_void_p
    job = ctypes.c_void_p(kernel.CreateJobObjectW(None, None))
    process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **OWN_GROUP)
    kernel.AssignProcessToJobObject(job, ctypes.c_void_p(int(process._handle)))  # everything it starts from here on belongs to the job too
    code = process.wait()
    kernel.TerminateJobObject(job, 0)
    kernel.CloseHandle(job)
    return code


def hold_children():
    """Puts this process into a job of Windows that ends all its programs when it ends in any way, so that no compiler keeps running unseen."""
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateJobObjectW.restype = kernel.GetCurrentProcess.restype = ctypes.c_void_p
    job = ctypes.c_void_p(kernel.CreateJobObjectW(None, None))
    limits = (ctypes.c_uint64 * 18)()  # JOBOBJECT_EXTENDED_LIMIT_INFORMATION, 144 bytes
    limits[2] = 0x2000  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
    if kernel.SetInformationJobObject(job, 9, ctypes.byref(limits), ctypes.sizeof(limits)):
        kernel.AssignProcessToJobObject(job, ctypes.c_void_p(kernel.GetCurrentProcess()))
