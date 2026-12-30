"""Sends a small update to the PS5 with FTP. It only ever writes below /data/xrecomp360/updates/<app id>. The files come under other names first and info.bin
comes last, so the game keeps what it had until everything is there. The address, the name and the password never get into a text or a log."""
import ftplib, os, re, socket

from base import AppError, Cancelled
from gameupdates import FILES, FOLDER

PORT, LAST = 2121, "info.bin"
AGAIN = "Try again."
NO_ANSWER = ("No PS5 answered at this address", "Check the address and that the PS5 is on.")
NO_PROGRAM = ("The PS5 answered, but no FTP program is running there", "Start NASPkg on the PS5, or another FTP program, and check the port.")
LOGIN = ("The FTP program wants a name and password", "Type the ones that you set in it. XRecomp360 does not keep them.")
NOT_ALLOWED = ("The PS5 did not allow the folder for updates", "Check the settings of the FTP program on the PS5.")
FULL = ("The PS5’s storage is full", "Free some space on it, then try again.")
LOST = ("The connection was lost", "The game still uses what it had before. Try again.")
NOT_RENAMED = ("The FTP program did not accept the update", "The game still uses what it had before. Try another FTP program.")


def problem(texts):
    return AppError(texts[0], suggestion=texts[1])


def address_of(text):
    """What somebody typed, as (address, port)."""
    text = re.sub(r"^ftp://", "", text.strip(), flags=re.I).rstrip("/")
    found = re.fullmatch(r"([A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?)(?::(\d{1,5}))?", text)
    port = int(found[2] or PORT) if found else 0
    if not 0 < port < 65536:
        raise AppError("This is not an address", "The address of the PS5 looks like 192.0.2.50. A port can follow, as in 192.0.2.50:2121.")
    return found[1], port


class Sender:
    def __init__(self, folder, app_id, number, address, login, event, timeout=20):
        """`folder` holds info.bin and update-<number>. `event(text, done, all)` tells how far it is."""
        if not re.fullmatch(r"PPSA\d{5}", app_id):
            raise AppError("The app id is not right")
        self.folder, self.home, self.number, self.address, self.login, self.event, self.timeout = folder, f"{FOLDER}/{app_id}", int(number), address, login, event, timeout
        self.inside, self.ftp, self.stopped = f"{self.home}/update-{self.number}", None, False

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
        try:
            self.send()
        except Cancelled:
            raise
        except (ftplib.Error, OSError, EOFError) as error:
            self.check()
            if isinstance(error, ftplib.Error) and self.is_full(error):
                raise problem(FULL) from None
            raise problem(LOST) from None
        finally:
            if self.ftp:
                self.ftp.close()

    @staticmethod
    def is_full(error):
        return str(error)[:3] in ("452", "552") or re.search(r"no space|disk full|storage full", str(error), re.I) is not None

    def connect(self):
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

    def allow(self, mode, path):
        """The game and every FTP program may then replace and delete it. A server that does not know this is no problem."""
        try:
            self.ftp.sendcmd(f"SITE CHMOD {mode} {path}")
        except ftplib.Error:
            pass

    def send(self):
        files = [(os.path.join(self.folder, f"update-{self.number}", name), f"{self.inside}/{name}") for name in FILES] + [(os.path.join(self.folder, LAST), f"{self.home}/{LAST}")]
        whole, done = sum(os.path.getsize(source) for source, _ in files), 0
        self.connect()
        for path in ("/data/xrecomp360", FOLDER, self.home, self.inside):
            self.open_folder(path)
        self.allow(777, self.home), self.allow(777, self.inside)

        def count(block):
            nonlocal done
            self.check()
            done += len(block)
            self.event("Sending", done, whole)
        for source, target in files:
            with open(source, "rb") as f:
                try:
                    self.ftp.storbinary(f"STOR {target}.part", f, 1 << 16, count)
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
                    raise problem(LOST)
            self.allow(666, f"{target}.part")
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
