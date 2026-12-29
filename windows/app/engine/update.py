"""Finds a new version of the installed app on Windows, checks it, and hands its installer to XRecomp360.exe.

Each release on GitHub has XRecomp360-Windows.json next to the installer. It names the installer with its size and SHA-256, and
XRecomp360-Windows.json.sig is its Ed25519 signature, made with the key that also signs the updates of the Mac app. So a changed list or installer is
refused. native/release.sh makes both files."""
import base64, ctypes, hashlib, json, os, re, sys, threading, time, urllib.error, urllib.request

from base import APP, STATE, AppError, Cancelled, Job, read_json, remove, version

SETTINGS = os.path.join(APP, "data", "update.json")  # {feed, key, build}, written by native/package.sh
DAY = 24 * 3600


def verify(key, signature, message):
    """Ed25519 with the OpenSSL that comes with Python, which has no function of its own for it."""
    crypto = ctypes.CDLL(os.path.join(os.path.dirname(sys.executable), "libcrypto-3.dll") if os.name == "nt" else os.environ["XR_CRYPTO"])
    pointer = ctypes.c_void_p
    crypto.EVP_PKEY_new_raw_public_key.restype = crypto.EVP_MD_CTX_new.restype = pointer
    crypto.EVP_PKEY_new_raw_public_key.argtypes = [ctypes.c_int, pointer, ctypes.c_char_p, ctypes.c_size_t]
    crypto.EVP_DigestVerifyInit.argtypes = [pointer] * 5
    crypto.EVP_DigestVerify.argtypes = [pointer, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t]
    crypto.EVP_MD_CTX_free.argtypes = crypto.EVP_PKEY_free.argtypes = [pointer]
    if len(key) != 32 or len(signature) != 64:
        return False
    public, context = crypto.EVP_PKEY_new_raw_public_key(1087, None, key, len(key)), crypto.EVP_MD_CTX_new()
    try:
        return bool(public and context) and crypto.EVP_DigestVerifyInit(context, None, None, None, public) == 1 and crypto.EVP_DigestVerify(context, signature, len(signature), message, len(message)) == 1
    finally:
        crypto.EVP_MD_CTX_free(context)
        crypto.EVP_PKEY_free(public)


def get(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "XRecomp360"}), timeout=30)


class Updates:
    """state: idle, checking, available, downloading, waiting, installing, current, failed"""

    def __init__(self, app, install):
        self.app, self.install_now = app, install
        self.settings = read_json(SETTINGS) or {}
        self.state, self.found, self.message, self.done, self.job, self.file = "idle", None, "", 0, None, None
        self.folder = os.path.join(STATE, "update")
        if self.settings:
            threading.Thread(target=self.watch, daemon=True).start()

    def json(self):
        if not self.settings:
            return None
        found = self.found or {}
        return {"state": self.state, "version": found.get("version"), "build": found.get("build"), "notes": found.get("notes", ""), "message": self.message, "done": self.done, "automatic": self.automatic, "size": found.get("size", 0)}

    @property
    def automatic(self):
        return self.app.config.get("updates", True)

    def set(self, state, message="", done=0):
        self.state, self.message, self.done = state, message, done
        self.app.changed()

    def watch(self):
        """Looks when the app opens and then once a day. The clock of the PC counts, so that a day in which it slept is a day."""
        try:
            remove(self.folder)  # the installer of the version that runs now
        except OSError:
            pass
        last = 0
        while True:
            if self.automatic and abs(time.time() - last) > DAY and self.state in ("idle", "available", "current"):
                last = time.time()
                self.check(asked=False)
            time.sleep(60)

    def check(self, asked=True):
        if self.state in ("checking", "downloading", "waiting", "installing"):
            return
        before = self.state
        if asked:
            self.set("checking")
        try:
            self.found = self.read()
            self.set("available" if self.found else "current" if asked else "idle")
        except AppError as error:
            print(f"Updates: {error.title}. {error.explanation}", flush=True)
            self.set("failed", f"{error.title}. {error.explanation}") if asked else self.set(before)

    def read(self):
        """The newer version, or None."""
        try:
            with get(self.settings["feed"]) as answer:
                data = answer.read(1 << 20)
            with get(self.settings["feed"] + ".sig") as answer:
                signature = answer.read(1000)
        except urllib.error.HTTPError as error:
            if error.code == 404:
                raise AppError("No list of updates was found", "The newest release may not have a version for Windows yet.")
            raise AppError("The list of updates could not be read", str(error))
        except OSError as error:
            raise AppError("The list of updates could not be read", str(getattr(error, "reason", error)))
        try:
            if not verify(base64.b64decode(self.settings["key"]), base64.b64decode(signature), data):
                raise AppError("The list of updates is not signed by XRecomp360", "It was not used.")
            new = json.loads(data)
            if not (isinstance(new["build"], int) and isinstance(new["size"], int) and re.fullmatch(r"[0-9a-f]{64}", new["sha256"]) and re.fullmatch(r"[\w.-]+\.exe", new["file"]) and re.fullmatch(r"[\w.-]+", new["tag"])
                    and re.fullmatch(r"[\w.-]+", new["version"]) and isinstance(new["notes"], str) and new["platform"] == "windows"):
                raise ValueError
        except (ValueError, KeyError, TypeError, AttributeError):
            raise AppError("The list of updates cannot be understood", "It was not used.")
        return new if new["build"] > int(self.settings["build"]) else None

    def start(self):
        with self.app.change:
            if self.state != "available":
                return
            self.job = Job()
            self.set("downloading")
        threading.Thread(target=self.download, daemon=True).start()

    def download(self):
        new, job = self.found, self.job
        try:
            os.makedirs(self.folder, exist_ok=True)
            target = os.path.join(self.folder, new["file"])
            have, done, shown = hashlib.sha256(), 0, 0
            base = self.settings["feed"].rsplit("/latest/download/", 1)
            url = f"{base[0]}/download/{new['tag']}/{new['file']}" if len(base) == 2 else self.settings["feed"].rsplit("/", 1)[0] + "/" + new["file"]
            with get(url) as source, open(target + ".part", "wb") as f:
                while block := source.read(1 << 20):
                    job.check()
                    done += len(block)
                    if done > new["size"]:
                        break
                    f.write(block)
                    have.update(block)
                    if time.monotonic() - shown > 0.3:
                        shown = time.monotonic()
                        self.set("downloading", done=done)
            if done != new["size"] or have.hexdigest() != new["sha256"]:
                raise AppError("The download is not the expected file", "It was deleted without being used. Try again later.")
            os.replace(target + ".part", target)
            self.file = target
            self.set("waiting")
            while True:  # until nothing is being made and no window for files is open
                job.check()
                with self.app.change:
                    if self.app.idle():
                        self.set("installing")
                        break
                time.sleep(1)
            self.install_now(target)
        except Cancelled:
            self.set("available")
        except AppError as error:
            self.set("failed", f"{error.title}. {error.explanation}")
        except OSError as error:
            self.set("failed", f"The update could not be downloaded. {getattr(error, 'reason', error)}")
        finally:
            if self.state != "installing":
                try:
                    remove(self.folder)
                except OSError:
                    pass

    def close(self):
        if self.state in ("downloading", "waiting") and self.job:
            self.job.cancel()
        elif self.state in ("available", "current", "failed"):
            self.set("idle")
