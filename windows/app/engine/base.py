"""What all parts of the engine share: folders, errors in plain words, and running a tool."""
import json, os, re, shutil, signal, subprocess, threading, time

APP = os.environ.get("XR_APP", "/opt/xrecomp360/app")            # this app, copied from Windows by bootstrap.sh
TOOLS = os.environ.get("XR_TOOLS", "/opt/xrecomp360/tools")      # what the setup made
STATE = os.environ.get("XR_STATE", "/var/lib/xrecomp360")        # projects, queue and logs
DATA = os.path.join(APP, "data")                                 # SDKData of the Mac app
SDK_VERSION = "0.16.1"
SDK_COMMIT = "62ca06cdb403dcd7c3b87407d8295d6ec90d5e60"


def version():
    try:
        return open(os.path.join(APP, "VERSION"), encoding="utf-8").read().strip()
    except OSError:
        return "unknown"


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
    with open(path + ".new", "w", encoding="utf-8") as f:
        json.dump(value, f, indent=1, ensure_ascii=False)
        f.flush()
        os.fsync(f.fileno())
    os.replace(path + ".new", path)


def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def tree_size(path):
    if not os.path.isdir(path):
        return os.path.getsize(path)
    return sum(os.lstat(os.path.join(folder, name)).st_size for folder, _, names in os.walk(path) for name in names)


def remove(path):
    if os.path.islink(path) or os.path.isfile(path):
        os.remove(path)
    elif os.path.isdir(path):
        shutil.rmtree(path)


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


def end(process):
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
        process = subprocess.Popen(command, cwd=cwd, env=environment, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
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
    process = subprocess.Popen(command, env={**os.environ, "LANG": "C.UTF-8", **(env or {})}, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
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
