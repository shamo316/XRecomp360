"""Sends small updates to an FTP server on this computer that behaves like the ones on a PS5, and badly in every way that matters. python3 test_send.py"""
import contextlib, io, os, socket, stat, sys, tempfile, threading, time

HERE = os.path.dirname(os.path.abspath(__file__))
work = tempfile.mkdtemp(prefix="xr-send-")
os.environ["XR_STATE"], os.environ["XR_TOOLS"] = work, work
sys.path.insert(0, os.path.join(HERE, "..", "app", "engine"))
import sendtops5  # noqa: E402
from base import AppError, Cancelled  # noqa: E402

APP, checks = "PPSA97777", 0
HOME = f"/data/xrecomp360/updates/{APP}"


def check(is_right, text):
    global checks
    checks += 1
    if not is_right:
        sys.exit(f"FAIL {text}")


class Server:
    """`files` and `folders` are the console. `wrong`: password, folder, rename, full, sizes. `cut` ends the connection at the command with this number, but only
    the first `bad` connections. `new` are the permissions of a new file, and `storing` the seconds it takes to store a program."""
    def __init__(self, wrong=(), cut=None, bad=99, new=0o666, storing=0):
        self.files, self.folders, self.wrong, self.cut, self.seen, self.halt = {}, {"/", "/data"}, wrong, cut, [], None
        self.bad, self.new, self.storing, self.modes, self.connections = bad, new, storing, {}, 0
        self.listener = socket.create_server(("127.0.0.1", 0))
        self.port = self.listener.getsockname()[1]
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                connection = self.listener.accept()[0]
            except OSError:
                return
            try:
                self.talk(connection)
            except (OSError, ValueError):
                pass
            connection.close()

    def talk(self, c):
        lines, passive, source, place, n = c.makefile("r", encoding="utf-8", newline="\r\n"), None, None, "/", 0
        say = lambda text: c.sendall((text + "\r\n").encode())  # noqa: E731
        self.connections += 1
        say("220 ready")
        for line in lines:
            word, _, rest = line.strip().partition(" ")
            self.seen.append(line.strip())
            n += 1
            if n == self.cut and self.connections <= self.bad:
                return c.shutdown(socket.SHUT_RDWR)
            if word == "USER":
                say("331 password")
            elif word == "PASS":
                say("230 in" if "password" not in self.wrong or rest == "secret" else "530 no")
            elif word == "MKD":
                parent = rest.rpartition("/")[0] or "/"
                right = rest not in self.folders and parent in self.folders and not ("folder" in self.wrong and rest.endswith("updates"))
                self.folders |= {rest} if right else set()
                say("257 made" if right else "550 no")
            elif word == "CWD":
                place = rest if rest in self.folders else place
                say("250 ok" if rest in self.folders else "550 no")
            elif word == "SITE":
                if "chmod" in self.wrong:
                    say("502 no")
                    continue
                self.modes[rest.split()[-1]] = int(rest.split()[1], 8)
                say("200 ok")
            elif word == "MLST" and "mlst" not in self.wrong:
                say(f"250-Listing\r\n type=file;UNIX.mode=0{self.modes[rest]:o}; {rest}\r\n250 End")
            elif word == "TYPE":
                say("200 ok")
            elif word == "PASV":
                passive = socket.create_server(("127.0.0.1", 0))
                port = passive.getsockname()[1]
                say(f"227 (10,9,8,7,{port >> 8},{port & 255})")  # another address, which must not be used
            elif word == "STOR":
                if "full" in self.wrong and "names" in rest:
                    say("452 no space")
                    continue
                say("150 go")
                data, into = passive.accept()[0], bytearray()
                while block := data.recv(1 << 16):
                    into += block
                    if self.halt:
                        self.halt()
                self.files[rest], self.modes[rest] = bytes(into), self.new
                if self.storing and rest.endswith(".prx.part"):
                    time.sleep(self.storing)
                say("226 done")
            elif word == "SIZE":
                size = len(self.files[rest]) + (77 if rest.endswith(".prx") or "sizes" in self.wrong else 0)
                say(f"213 {size}")
            elif word == "RNFR":
                source = rest
                say("350 to?")
            elif word == "RNTO":
                if "rename" in self.wrong:
                    say("550 no")
                    continue
                self.files[rest], self.modes[rest] = self.files.pop(source), self.modes.pop(source)
                say("250 ok")
            elif word == "LIST":
                say("150 go")
                data = passive.accept()[0]
                if rest in self.files and "list" not in self.wrong:
                    data.sendall(f"{stat.filemode(stat.S_IFREG | self.modes[rest])} 1 0 0 5 Jan 1 00:00 {rest}\r\n".encode())
                for name in sorted({p[len(place) + 1:].split("/")[0] for p in (*self.files, *self.folders) if p.startswith(place + "/")}):
                    data.sendall(f"drwxrwxrwx 1 0 0 0 Jan 1 00:00 {name}\r\n".encode())
                data.close()
                say("226 done")
            elif word == "DELE":
                say("250 ok" if self.files.pop(rest, None) is not None else "550 no")
            elif word == "RMD":
                empty = not any(p.startswith(rest + "/") for p in (*self.files, *self.folders))
                self.folders -= {rest} if empty else set()
                say("250 ok" if empty else "550 no")
            elif word == "QUIT":
                return say("221 bye")
            else:
                say("500 what")


def update(number):
    """A made-up update as gameupdates.py makes it."""
    folder = os.path.join(work, f"made-{number}")
    os.makedirs(os.path.join(folder, f"update-{number}"), exist_ok=True)
    for name, size in (("update.prx", 700_000), ("settings.txt", 30), ("names.bin", 5000)):
        with open(os.path.join(folder, f"update-{number}", name), "wb") as f:
            f.write(bytes([number]) * size)
    with open(os.path.join(folder, "info.bin"), "wb") as f:
        f.write(bytes([number]) * 184)
    return folder


def send(server, number, login=None, port=None, prepare=None):
    told = []
    sender = sendtops5.Sender(update(number), APP, number, ("127.0.0.1", port or server.port), login, lambda *now: told.append(now), timeout=3, file_wait=6, retry_wait=0.01)
    if prepare:
        prepare(sender)
    try:
        with contextlib.redirect_stdout(io.StringIO()) as log:
            sender.run()
        check("127.0.0.1" not in log.getvalue() and "secret" not in log.getvalue(), "the log names the address or the password")
        send.warning, send.log = sender.warning, log.getvalue()
        return "sent", told
    except Cancelled:
        return "cancelled", told
    except AppError as error:
        check("127.0.0.1" not in str(error.json()) and "secret" not in str(error.json()), "a text names the address or the password")
        return error.title, told


def runs(server):
    """Which update the game would take: info.bin and all files of one number, or None."""
    info = server.files.get(f"{HOME}/info.bin")
    number = info and info[0]
    good = info and len(info) == 184 and all(set(server.files.get(f"{HOME}/update-{number}/{name}", b"")) == {number} for name in sendtops5.FILES)
    return number if good else None


server = Server()
result, told = send(server, 2)
check(result == "sent" and runs(server) == 2 and told[-1][1] == told[-1][2] == 705_214, f"the first update: {result}, {told[-1:]}")
check(not any("SITE SELF" in line or line.startswith("RETR") or line.startswith("SIZE") and "info.bin" not in line for line in server.seen), "a command that must never be sent")
check(all(HOME in line for line in server.seen if line.split()[0] in ("STOR", "RNFR", "RNTO", "DELE", "RMD", "SITE")), "it changes nothing outside of the game's folder")
server.files["/data/xrecomp360/saves/mine"] = server.files[f"{HOME}/update-x/mine"] = b"a file of the person"
server.folders |= {"/data/xrecomp360/saves", f"{HOME}/update-x"}
check([send(server, n)[0] for n in (3, 4, 4, 5)] == ["sent"] * 4 and runs(server) == 5, "more updates over the first")
check({f for f in server.folders if "update-" in f} == {f"{HOME}/update-{n}" for n in (4, 5, "x")} and len(server.files) == 9, "only the update before stays, with what belongs to the person")
total = len(server.seen)
last = None
for cut in range(1, 60):  # at each command of the second update
    server = Server()
    send(server, 2)
    server.cut = cut
    result, _ = send(server, 3)
    now = runs(server)
    check(now in (2, 3) and (result == "sent" if now == 3 else True) and (result != "sent" or now == 3), f"cut at command {cut}: {result}, the game takes {now}")
    server.cut = None
    check(send(server, 3)[0] == "sent" and runs(server) == 3, f"again after a cut at command {cut}")
for wrong, title in (("password", sendtops5.LOGIN[0]), ("folder", sendtops5.NOT_ALLOWED[0]), ("rename", sendtops5.NOT_RENAMED[0]), ("full", sendtops5.FULL[0]), ("sizes", sendtops5.LOST[0])):
    server = Server()
    if wrong not in ("folder", "password"):
        send(server, 2)
    server.wrong = (wrong,)
    result, _ = send(server, 3)
    check(result == title and runs(server) == (None if wrong in ("folder", "password") else 2), f"{wrong}: {result}, {runs(server)}")
server = Server(wrong=("password",))
check(send(server, 2, ("me", "secret"))[0] == "sent" and send(server, 3, ("me", "other"))[0] == sendtops5.LOGIN[0], "with a name and a password")
for new in (0o600, 0o666, 0o755):
    for wrong in ((), ("mlst",)):
        server = Server(new=new, wrong=wrong)
        check(send(server, 2)[0] == "sent" and send.warning == "" and "permissions 777 on" in send.log, f"new files {new:o}, {wrong}")
        check({server.modes[path] for path in (HOME, f"{HOME}/update-2", *server.files)} == {0o777} and len(server.files) == 4, "all files and folders may be run")
        check(max(i for i, line in enumerate(server.seen) if line.startswith("SITE")) < server.seen.index(f"RNTO {HOME}/info.bin"), "permissions come before the game sees the update")
for wrong, new, warns in ((("chmod",), 0o666, True), (("chmod",), 0o777, False), (("chmod", "mlst"), 0o666, True), (("chmod", "mlst"), 0o777, False), (("chmod", "mlst", "list"), 0o666, False)):
    server = Server(wrong=wrong, new=new)
    check(send(server, 2)[0] == "sent" and runs(server) == 2 and bool(send.warning) == warns, f"{wrong}, new files {new:o}: {send.warning}")
for cut in range(1, 40):
    server = Server(cut=cut, bad=2)
    check(send(server, 2)[0] == "sent" and runs(server) == 2, f"two ends of the connection at command {cut} are repaired")
server = Server(storing=4)
check(send(server, 2)[0] == "sent" and server.connections == 1, "storing takes longer than an answer")
server = Server(storing=8)
result, _ = send(server, 2)
check(result == sendtops5.SLOW[0] and server.connections == 2, f"storing takes too long: {result}, {server.connections}")
server = Server(wrong=("full",))
send(server, 2)
check(server.connections == 1, "a full storage is said at once")
free = socket.create_server(("127.0.0.1", 0))
port = free.getsockname()[1]
free.close()
check(send(None, 2, port=port)[0] == sendtops5.NO_PROGRAM[0], "nothing listens there")
silent = socket.create_server(("127.0.0.1", 0))
check(send(None, 2, port=silent.getsockname()[1])[0] == sendtops5.NO_ANSWER[0], "it never says a word")
server = Server()
send(server, 2)
check(send(server, 3, prepare=lambda sender: setattr(server, "halt", sender.cancel))[0] == "cancelled" and runs(server) == 2, "cancelled in the middle")
check([sendtops5.address_of(t) for t in ("192.0.2.50", " ftp://ps5.example:1337/ ")] == [("192.0.2.50", 2121), ("ps5.example", 1337)], "addresses")
for bad in ("", "a b", "1.2.3.4:0", "1.2.3.4:99999", "x\r\ny", "ftp://a:b@c"):
    try:
        sendtops5.address_of(bad)
        check(False, f"{bad!r} is no address")
    except AppError:
        checks += 1
for app_id in ("PPSA9777", "../x", "PPSA97777/.."):
    try:
        sendtops5.Sender(work, app_id, 2, ("127.0.0.1", 1), None, None)
        check(False, f"{app_id} is no app id")
    except AppError:
        checks += 1
print(f"All {checks} checks passed")
