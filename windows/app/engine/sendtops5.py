"""Sends a small update to the PS5 with FTP. It only ever writes below /data/xrecomp360/updates/<app id>. The files come under other names first and info.bin
comes last, so the game keeps what it had until everything is there. The address, the name and the password never get into a text or a log."""
import ftplib, os, re, socket, time

from base import AppError, Cancelled, stamp
from gameupdates import FILES, FOLDER

PORT, LAST = 2121, "info.bin"
AGAIN = "Try again."
NO_ANSWER = ("No PS5 answered at this address", "Check the address and that the PS5 is on.")
NO_PROGRAM = ("The PS5 answered, but no FTP program is running there", "Start NASPkg on the PS5, or another FTP program, and check the port.")
LOGIN = ("The FTP program wants a name and password", "Type the ones that you set in it. XRecomp360 does not keep them.")
NOT_ALLOWED = ("The PS5 did not allow the folder for updates", "Check the settings of the FTP program on the PS5.")
FULL = ("The PS5’s storage is full", "Free some space on it, then try again.")
LOST = ("The connection was lost", "The game still uses what it had before. Try again.")
SLOW = ("The PS5 did not answer in time", "It was perhaps busy. The game still uses what it had before. Try again.")
NOT_RENAMED = ("The FTP program did not accept the update", "The game still uses what it had before. Try another FTP program.")
NOT_RUNNABLE = ("But the FTP program did not give update.prx the permission to run. If the game says that the update was refused, set the permissions of that file to 777 with your "
                "FTP program or PS5Upload.")
FILE_WAIT = 180  # the console may stop for a long time while it writes a large file, also after the last byte came


def problem(texts, step=""):
    return AppError(texts[0], step and f"This happened while {step}.", texts[1])


def note(text):
    """For server.log. Never with the address, the name or the password."""
    print(f"{stamp()} Send to PS5: {text}", flush=True)


def address_of(text):
    """What somebody typed, as (address, port)."""
    text = re.sub(r"^ftp://", "", text.strip(), flags=re.I).rstrip("/")
    found = re.fullmatch(r"([A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?)(?::(\d{1,5}))?", text)
    port = int(found[2] or PORT) if found else 0
    if not 0 < port < 65536:
        raise AppError("This is not an address", "The address of the PS5 looks like 192.0.2.50. A port can follow, as in 192.0.2.50:2121.")
    return found[1], port


class Sender:
    def __init__(self, folder, app_id, number, address, login, event, timeout=30, file_wait=FILE_WAIT, retry_wait=1):
        """`folder` holds info.bin and update-<number>. `event(text, done, all)` tells how far it is."""
        if not re.fullmatch(r"PPSA\d{5}", app_id):
            raise AppError("The app id is not right")
        self.folder, self.home, self.number, self.address, self.login, self.event, self.timeout = folder, f"{FOLDER}/{app_id}", int(number), address, login, event, timeout
        self.inside, self.ftp, self.stopped = f"{self.home}/update-{self.number}", None, False
        self.file_wait, self.retry_wait, self.step = file_wait, retry_wait, "connecting"
        self.warning = ""  # what the person should know about an update that was sent

    def cancel(self):
        self.stopped = True
        try:
            self.ftp.sock.shutdown(socket.SHUT_RDWR)
        except (AttributeError, OSError):
            pass

    def check(self):
        if self.stopped:
            raise Cancelled()

    def run(self):
        """A connection that ends is opened again before anybody hears of it, and then everything is sent from the beginning. That is safe, because the game uses
        nothing of it before info.bin has its name."""
        time_now = 1
        while True:
            try:
                return self.send()
            except (ftplib.Error, OSError, EOFError) as error:
                self.check()
                if isinstance(error, ftplib.Error) and self.is_full(error):
                    raise problem(FULL) from None
                texts, most = (SLOW, 2) if isinstance(error, socket.timeout) else (LOST, 3)
                note(f"{'no answer in time' if texts is SLOW else 'the connection ended'} while {self.step}. Try {time_now} of {most}")
                if time_now >= most:
                    raise problem(texts, self.step) from None
            finally:
                if self.ftp:
                    self.ftp.close()
            time.sleep(self.retry_wait * time_now)
            self.check()
            time_now += 1

    @staticmethod
    def is_full(error):
        return str(error)[:3] in ("452", "552") or re.search(r"no space|disk full|storage full", str(error), re.I) is not None

    def connect(self):
        self.step = "connecting"
        self.event("Connecting", 0, 0)
        self.ftp = ftplib.FTP(timeout=self.timeout, encoding="utf-8")  # it never uses the address in a PASV answer
        try:
            self.ftp.connect(*self.address)
        except ConnectionRefusedError:
            raise problem(NO_PROGRAM) from None
        except (OSError, EOFError, ftplib.Error):
            self.check()
            raise problem(NO_ANSWER) from None
        self.check()
        try:
            self.ftp.login(*(self.login or ("anonymous", "")))
        except ftplib.Error:
            raise problem(LOGIN) from None

    def open_folder(self, path):
        try:
            self.ftp.mkd(path)
        except ftplib.Error:
            try:
                self.ftp.cwd(path)
            except ftplib.Error:
                raise problem(NOT_ALLOWED) from None

    def allow(self, path):
        """The game and every FTP program may then replace and delete it, and the PS5 only loads an update.prx that may be run. Without an FTP program that knows this
        it goes on."""
        try:
            self.ftp.sendcmd(f"SITE CHMOD 777 {path}")
        except ftplib.Error:
            pass

    def mode(self, path):
        """The permissions as the console has them, or None when the FTP program does not tell."""
        self.step = "looking at the permissions"
        try:
            if found := re.search(r"unix\.mode=([0-7]{3,5});", self.ftp.sendcmd(f"MLST {path}"), re.I):
                return int(found[1], 8)
        except ftplib.Error:
            pass
        lines = []
        try:
            self.ftp.retrlines(f"LIST {path}", lines.append)
        except ftplib.Error:
            return None
        found = re.match(r"-([r-][w-][xsS-][r-][w-][xsS-][r-][w-][xtT-])", lines[0] if lines else "")
        return int("".join("0" if letter in "-ST" else "1" for letter in found[1]), 2) if found else None

    def store(self, path, f, whole, count):
        """As storbinary, but the console gets more time, and when it ends the transfer it is asked why."""
        name = path.rpartition("/")[2].removesuffix(".part")
        self.step = f"opening the connection for {name}"
        with self.ftp.transfercmd(f"STOR {path}") as line:
            line.settimeout(self.file_wait)
            sent = 0
            try:
                while block := f.read(1 << 16):
                    self.step = f"sending {name}, {sent} of {whole} bytes sent"
                    line.sendall(block)
                    sent += len(block)
                    count(block)
            except socket.timeout:
                raise
            except OSError:
                self.check()
                self.ftp.sock.settimeout(3)
                self.ftp.voidresp()  # an error with the reason, when it still can tell
                raise ConnectionError() from None
        self.step = f"waiting until the PS5 has stored {name}, all {whole} bytes sent"
        self.ftp.sock.settimeout(self.file_wait)
        self.ftp.voidresp()
        self.ftp.sock.settimeout(self.timeout)
        self.step = f"giving {name} its permissions and its name"

    def send(self):
        files = [(os.path.join(self.folder, f"update-{self.number}", name), f"{self.inside}/{name}") for name in FILES] + [(os.path.join(self.folder, LAST), f"{self.home}/{LAST}")]
        whole, done = sum(os.path.getsize(source) for source, _ in files), 0
        self.connect()
        self.ftp.voidcmd("TYPE I")
        self.step = "making the folder"
        for path in ("/data/xrecomp360", FOLDER, self.home, self.inside):
            self.open_folder(path)
        self.allow(self.home), self.allow(self.inside)

        def count(block):
            nonlocal done
            self.check()
            done += len(block)
            self.event("Sending", done, whole)
        for source, target in files:
            if target.endswith(LAST):  # the game sees the update from this one on
                mode = self.mode(f"{self.inside}/update.prx")
                self.warning = NOT_RUNNABLE if mode is not None and not mode & 1 else ""
                note(f"update.prx has the permissions {mode:o} on the PS5" + (", but it needs 777" if self.warning else "") if mode is not None else "the FTP program does not tell the permissions of update.prx")
            with open(source, "rb") as f:
                try:
                    self.store(f"{target}.part", f, os.path.getsize(source), count)
                except ftplib.error_perm as error:
                    raise problem(FULL if self.is_full(error) else NOT_ALLOWED) from None
            self.check()
            # Only for this file: of a program, the FTP program may show the size of another form.
            if target.endswith(LAST):
                try:
                    size = self.ftp.size(f"{target}.part")
                except ftplib.Error:
                    size = None
                if size not in (None, os.path.getsize(source)):
                    raise ConnectionError()
            self.allow(f"{target}.part")
            try:
                self.ftp.rename(f"{target}.part", target)
            except ftplib.Error:
                raise problem(NOT_RENAMED) from None
        # The update is there. What comes now only makes room.
        try:
            self.tidy()
            self.ftp.quit()
        except (ftplib.Error, OSError, EOFError):
            pass

    def tidy(self):
        """Removes older updates of this game but the one before, which the game may still be running."""
        lines = []
        self.ftp.cwd(self.home)
        self.ftp.retrlines("LIST", lines.append)
        found = {int(match[1]) for line in lines if (match := re.fullmatch(r"update-(\d+)", (line.split() or [""])[-1]))}
        for number in found - {self.number, max((n for n in found if n < self.number), default=0)}:
            for name in FILES:
                for path in (f"{self.home}/update-{number}/{name}", f"{self.home}/update-{number}/{name}.part"):
                    try:
                        self.ftp.delete(path)
                    except ftplib.Error:
                        pass
            try:
                self.ftp.rmd(f"{self.home}/update-{number}")
            except ftplib.Error:
                pass
