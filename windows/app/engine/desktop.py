"""What the installed app does on Windows itself: the windows that choose files, keeping the PC awake, and talking with XRecomp360.exe.

XRecomp360.exe shows the window and starts this program. It reads lines from this program's output (ready, busy, install), and it holds the other end of this
program's input: when that closes, the window is gone and the work ends. Unlike a clock, that also stays right while the PC sleeps."""
import ctypes, os, subprocess, sys, threading, uuid
from ctypes import wintypes

from base import OWN_GROUP

output = None
lock = threading.Lock()


class GUID(ctypes.Structure):
    _fields_ = [("bytes", ctypes.c_ubyte * 16)]

    def __init__(self, text):
        super().__init__((ctypes.c_ubyte * 16)(*uuid.UUID(text).bytes_le))


class Filter(ctypes.Structure):
    _fields_ = [("name", ctypes.c_wchar_p), ("pattern", ctypes.c_wchar_p)]


FILTERS = {"files": [("Xbox 360 games (*.iso;*.xiso)", "*.iso;*.xiso"), ("All files, for packages (*.*)", "*.*")], "log": [("Game logs (*.log;*.log.*;*.txt)", "*.log;*.log.*;*.txt"), ("All files (*.*)", "*.*")]}
CANCELLED = 0x800704C7
FOLDERS, FILE_SYSTEM, SEVERAL, MUST_EXIST = 0x20, 0x40, 0x200, 0x1800


def say(line):
    with lock:
        if output:
            try:
                output.write(line + "\n")
                output.flush()
            except OSError:
                pass


def listen(stop):
    """Takes over the pipes from XRecomp360.exe and puts nothing in their places. Windows gives a program's input and output to the programs it starts, and
    one that only looks at this input would wait until the read below ends, which is when the window closes."""
    global output
    output, held = os.fdopen(os.dup(1), "w", encoding="utf-8"), os.dup(0)
    nothing = os.open(os.devnull, os.O_RDWR)
    for number in (0, 1, 2):
        os.dup2(nothing, number)
    if os.name == "nt":
        import msvcrt
        kernel = ctypes.windll.kernel32
        for name, number in ((-10, 0), (-11, 1), (-12, 2)):
            kernel.SetStdHandle(wintypes.DWORD(name & 0xFFFFFFFF), wintypes.HANDLE(msvcrt.get_osfhandle(number)))

    def wait():
        try:
            while os.read(held, 100):
                pass
        except OSError:
            pass
        stop()
    threading.Thread(target=wait, daemon=True).start()


def method(thing, number, *types):
    """The function at a place in the table of a COM object. An error in its answer becomes an OSError."""
    table = ctypes.cast(thing, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
    function = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, *types)(table[number])

    def call(*values):
        answer = function(thing, *values) & 0xFFFFFFFF
        if answer & 0x80000000:
            raise OSError(answer, f"Windows answered {answer:#x}")
        return answer
    return call


def release(thing):
    if thing:
        table = ctypes.cast(thing, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
        ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(table[2])(thing)


def path_of(item):
    text = ctypes.c_void_p()
    method(item, 5, ctypes.c_uint, ctypes.POINTER(ctypes.c_void_p))(0x80058000, ctypes.byref(text))  # GetDisplayName, SIGDN_FILESYSPATH
    try:
        return ctypes.wstring_at(text)
    finally:
        ctypes.windll.ole32.CoTaskMemFree(text)


def choose(kind, title, shown=None):
    """The window of Windows that chooses files or a folder. Returns full paths, and none when it was cancelled. `shown` is for tests."""
    ole, dialog, results = ctypes.windll.ole32, ctypes.c_void_p(), ctypes.c_void_p()
    ole.CoInitializeEx(None, 2)
    try:
        code = ole.CoCreateInstance(ctypes.byref(GUID("DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7")), None, 1, ctypes.byref(GUID("D57C7288-D4AD-4768-BE02-9D969532D960")), ctypes.byref(dialog))
        if code:
            raise OSError(code, "Windows could not make the window for files")
        options = wintypes.DWORD()
        method(dialog, 10, ctypes.POINTER(wintypes.DWORD))(ctypes.byref(options))
        method(dialog, 9, wintypes.DWORD)(options.value | FILE_SYSTEM | MUST_EXIST | (FOLDERS if kind == "folder" else 0) | (SEVERAL if kind in ("files", "addons") else 0))
        method(dialog, 17, ctypes.c_wchar_p)(title)
        if kind in FILTERS:
            method(dialog, 4, ctypes.c_uint, ctypes.POINTER(Filter))(len(FILTERS[kind]), (Filter * len(FILTERS[kind]))(*FILTERS[kind]))
        if shown:
            shown(dialog)
        try:
            method(dialog, 3, ctypes.c_void_p)(int(os.environ.get("XR_WINDOW") or 0) or None)
        except OSError as error:
            if error.errno == CANCELLED:
                return []
            raise
        method(dialog, 27, ctypes.POINTER(ctypes.c_void_p))(ctypes.byref(results))
        count, paths = wintypes.DWORD(), []
        method(results, 7, ctypes.POINTER(wintypes.DWORD))(ctypes.byref(count))
        for i in range(count.value):
            item = ctypes.c_void_p()
            method(results, 8, wintypes.DWORD, ctypes.POINTER(ctypes.c_void_p))(i, ctypes.byref(item))
            try:
                paths.append(path_of(item))
            finally:
                release(item)
        return paths
    finally:
        release(results)
        release(dialog)
        ole.CoUninitialize()


def show_folder(path):
    subprocess.Popen(["explorer.exe", os.path.normpath(path)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def default_output():
    """Documents, but not inside OneDrive, which would send every package to the internet."""
    text, folder = ctypes.c_void_p(), ""
    if not ctypes.windll.shell32.SHGetKnownFolderPath(ctypes.byref(GUID("FDD39AD0-238F-46AF-ADB4-6C85480369C7")), 0, None, ctypes.byref(text)):
        folder = ctypes.wstring_at(text)
        ctypes.windll.ole32.CoTaskMemFree(text)
    if not folder or "onedrive" in folder.lower():
        folder = os.path.expanduser("~")
    return os.path.join(folder, "XRecomp360")


def busy(on, tell=True):
    """Keeps the PC awake while it works: ES_CONTINUOUS, with ES_SYSTEM_REQUIRED. The screen may still turn off. Windows counts it for the thread that calls."""
    ctypes.windll.kernel32.SetThreadExecutionState(ctypes.c_uint(0x80000001 if on else 0x80000000))
    if tell:
        say(f"busy {int(on)}")
