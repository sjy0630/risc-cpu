"""TinyOS line editor. Keep all terminal control sequences off the UART."""
from collections import deque
from contextlib import contextmanager
import os
import shutil
import sys
import time


PROMPT = b"tinyos > "
BANNER = b"TinyOS Live "
MAX_LINE = 63                     # char line[64] on the board
PATH_PROMPT = "Local .c or .app path (Tab completes, Enter to cancel): "
PATH_SUFFIXES = (".c", ".app")


def _path_match(text):
    """Return local completions for a path prefix (directories and .c/.app files)."""
    sep = "\\" if "\\" in text and "/" not in text else ("/" if "/" in text else os.sep)
    cut = max(text.rfind("/"), text.rfind("\\"))
    prefix, base = text[:cut + 1], text[cut + 1:]
    directory = os.path.expanduser(prefix) if prefix else "."
    try:
        entries = list(os.scandir(directory))
    except OSError:
        return []
    ignore_case = os.name == "nt"
    needle = base.lower() if ignore_case else base
    matches = []
    for entry in entries:
        name = entry.name
        if name.startswith(".") and not base.startswith("."):
            continue
        probe = name.lower() if ignore_case else name
        if not probe.startswith(needle):
            continue
        try:
            is_dir = entry.is_dir()
        except OSError:
            continue
        if not is_dir and not name.lower().endswith(PATH_SUFFIXES):
            continue
        matches.append(prefix + name + (sep if is_dir else ""))
    return sorted(matches)
COMMANDS = ("appinfo apps bench clear echo exit fib gpio help history info kill led "
            "load matmul mm prime ps reboot restart run sort sw time top uptime version").split()
APPS = "app blink prime rider sort".split()
ARGUMENTS = {
    "run": APPS, "restart": APPS, "kill": APPS,
    "help": sorted(COMMANDS + ["keys"]),
    "bench": "memory sort switch syscall".split(),
    "time": "fib matmul prime sort".split(),
}
LOCAL_HELP = {
    "top": "top       Refresh ps every second. Press q or Ctrl+C to exit.",
    "history": "history   Last 100 commands in this terminal session.",
    "clear": "clear     Clear this screen, keeping the command history.",
    "mm": "mm        Interactive M x K * K x N matrix multiply; prompts for each row and sends data to the board.",
    "exit": "exit      Disconnect this terminal; board tasks keep running. Ctrl+] also works in Boot/Rider.",
    "keys": ("Up/Down   Recall matching prefixes. Down restores the draft.\r\n"
             "Left/Right  Home/End  Backspace/Delete  Ctrl+W delete word\r\n"
             "Tab       Complete a word. Tab twice lists alternatives.\r\n"
             "Ctrl+R    Search history. Repeat for older matches, Enter to edit.\r\n"
             "Ctrl+C    Cancel editing or search. Ctrl+U clears the line.\r\n"
             "Ctrl+L    Clear the screen.\r\n"
             "load PATH Upload a local .c/.app; Tab completes the local path.\r\n"
             "exit      Disconnect this terminal; board tasks keep running."),
}


class Editor:
    def __init__(self):
        self.history = []
        self.reset()

    def reset(self):
        self.line, self.cursor = "", 0
        self.draft = None
        self.search = None
        self.tabbed = False
        self.overflow = False

    def submit(self):
        command = self.line
        if command.strip() and (not self.history or self.history[-1] != command):
            self.history.append(command)
            del self.history[:-100]
        self.reset()
        return command

    def recall(self, step):
        if self.draft is None:
            if step > 0:
                return
            self.draft = self.line, self.cursor
            self.index = len(self.history)
        prefix = self.draft[0][:self.draft[1]]
        i = self.index + step
        while 0 <= i < len(self.history):
            if self.history[i].startswith(prefix):
                self.index, self.line = i, self.history[i]
                self.cursor = len(self.line)
                return
            i += step
        if step > 0:
            self.line, self.cursor = self.draft
            self.draft = None

    def find(self, key):
        if key in ("\x03", "\x1b"):
            self.search = None
            return
        if key in ("\r", "\n"):
            if self.match >= 0:
                self.line = self.history[self.match]
                self.cursor = len(self.line)
                self.draft = None
            self.search = None
            return
        stop = len(self.history)
        if self.search is None:
            self.search = ""
        elif key == "\x12":
            stop = self.match
        elif key in ("\x08", "\x7f"):
            self.search = self.search[:-1]
        elif len(key) == 1 and " " <= key <= "~" and len(self.search) < MAX_LINE:
            self.search += key
        else:
            return
        self.match = next((i for i in range(stop - 1, -1, -1)
                           if self.search in self.history[i]), -1)

    def capacity(self):
        # "load PATH" is handled on this computer, and "matmul N A B" can be
        # longer than 63 characters; the board line buffer now accepts 255.
        head = self.line.lstrip(" ")
        return 255 if head.startswith(("load ", "matmul ")) else MAX_LINE

    def complete(self):
        lead = len(self.line) - len(self.line.lstrip(" "))
        head = self.line[lead:]
        if head.startswith("load") and len(head) > 4 and head[4] in " \t":
            # The whole remainder is a local path (it may contain spaces).
            cut = lead + 4
            while cut < len(self.line) and self.line[cut] in " \t":
                cut += 1
            matches = _path_match(self.line[cut:])
            if not matches:
                return
            if len(matches) > 1 and self.tabbed:
                return "  ".join(matches)
            self.tabbed = len(matches) > 1
            common = os.path.commonprefix(matches)
            if len(matches) == 1 and not common.endswith(("/", "\\")):
                common += " "
            if cut + len(common) <= self.capacity():
                self.line = self.line[:cut] + common
                self.cursor = len(self.line)
            return
        before, after = self.line[:self.cursor], self.line[self.cursor:]
        start = before.rfind(" ") + 1
        args = before[:start].split()
        words = COMMANDS if not args else ARGUMENTS.get(" ".join(args), [])
        matches = [word for word in words if word.startswith(before[start:])]
        if not matches:
            return
        if len(matches) > 1 and self.tabbed:
            return "  ".join(matches)
        self.tabbed = len(matches) > 1
        if self.tabbed and after and not after.startswith(" "):
            return  # Never delete the rest of a word to insert a common prefix.
        # Replace the current token even when the cursor is in its middle.
        tail = after[len(after.split(" ", 1)[0]):]
        prefix = before[:start] + os.path.commonprefix(matches)
        if not self.tabbed and not tail:
            prefix += " "
        if len(prefix + tail) <= MAX_LINE:
            self.line = prefix + tail
            self.cursor = len(prefix) + int(not self.tabbed and bool(tail))

    def edit(self, key):
        """Return an optional hint. Enter during a search only recalls the match."""
        if key != "\t":
            self.tabbed = False
        if self.search is not None or key == "\x12":
            return self.find(key)
        if key in ("\x1b[A", "\x1b[B"):
            return self.recall(-1 if key.endswith("A") else 1)
        self.draft = None
        pos = self.cursor
        if key == "\t":
            return self.complete()
        if key in ("\x03", "\x15"):
            self.reset()
        elif key == "\x1b[D":
            self.cursor = max(pos - 1, 0)
        elif key == "\x1b[C":
            self.cursor = min(pos + 1, len(self.line))
        elif key in ("\x01", "\x1b[H", "\x1bOH", "\x1b[1~", "\x1b[7~"):
            self.cursor = 0
        elif key in ("\x05", "\x1b[F", "\x1bOF", "\x1b[4~", "\x1b[8~"):
            self.cursor = len(self.line)
        elif key == "\x1b[3~":
            self.line = self.line[:pos] + self.line[pos+1:]
            self.overflow = False
        elif key in ("\x08", "\x7f", "\x17"):
            start = max(0, pos - 1)
            if key == "\x17":
                start = self.line[:pos].rstrip().rfind(" ") + 1
            self.line = self.line[:start] + self.line[pos:]
            self.cursor = start
            self.overflow = False
        elif len(key) == 1 and " " <= key <= "~":
            if len(self.line) == self.capacity():
                self.overflow = True
                return ("255 characters max."
                        if self.line.lstrip(" ").startswith(("load ", "matmul "))
                        else "63 characters max. Shorten the line before submitting.")
            self.line = self.line[:pos] + key + self.line[pos:]
            self.cursor += 1


class ShellTerminal:
    """Single owner for input, board messages, redraws and timed ps requests."""

    def __init__(self, write, send):
        self.write, self.send = write, send
        self.color = "NO_COLOR" not in os.environ
        self.editor = Editor()
        self.enhanced = False
        self.raw_start = True
        self.rx = b""
        self.queued = deque()
        self.pending = self.expect_echo = None
        self.echo_body = False
        self.top = False
        self.notice = ""
        self.next_refresh = 0

    def paint(self, text, code):
        return f"\x1b[{code}m{text}\x1b[0m" if self.color else text

    def output(self, text):
        self.write(text.encode("utf-8"))

    def redraw(self):
        edit = self.editor
        prompt = self.paint(PROMPT.decode(), 32)
        line, pos = edit.line, edit.cursor
        if edit.search is not None:
            prompt = self.paint("search > ", 36)
            found = edit.history[edit.match] if edit.match >= 0 else "(no match)"
            line, pos = edit.search + "  |  " + found, len(edit.search)
        width = max(1, shutil.get_terminal_size().columns - len(PROMPT) - 1)
        start = max(0, pos - width)
        line = line[start:start + width]
        back = len(line) - (pos - start)
        self.output("\r\x1b[K" + prompt + line + (f"\x1b[{back}D" if back else ""))

    def show(self, line):
        if line.startswith(("EBUSY", "ENOSPC")):
            line = self.paint(line, 33)
        elif line.startswith(("EINVAL", "EIO", "EPERM", "ESRCH", "ENOSYS")):
            line = self.paint(line, 31)
        elif line.startswith(("OK", "[ OK ]", "[PID ", "APP OK", "PID ")) and "NAME" not in line:
            line = self.paint(line, 32)
        elif line.startswith(("TinyOS", "Basys3", "System", "Tasks", "Compute", "GPIO",
                              "PC ", "PID ", "Time ", "Cycles:", "SW=", "Uptime ")):
            line = self.paint(line, 36)
        elif line.lstrip().startswith(("Try ", "Hint", "Use ", "Ctrl+", "help ")):
            line = self.paint(line, 90)
        self.output(line + "\r\n")

    def passthrough(self, data):
        # Bare-metal Rider and Boot ROM receive individual keys. Only hold a
        # possible partial banner or prompt, and only at the start of a line.
        data, self.rx = self.rx + data, b""
        while data:
            line, sep, data = data.partition(b"\n")
            if self.raw_start:
                if line == PROMPT or line.startswith(BANNER):
                    self.enhanced = True
                    self.pending = ""  # defer input until the first complete prompt
                    return self.receive(line + sep + data)
                if not sep and (BANNER.startswith(line) or PROMPT.startswith(line)):
                    self.rx = line
                    return
            self.write(line + sep)
            self.raw_start = bool(sep)

    def receive(self, data):
        if not self.enhanced:
            return self.passthrough(data)
        self.rx += data
        while b"\n" in self.rx:
            raw, self.rx = self.rx.split(b"\n", 1)
            line = raw.rstrip(b"\r").decode("ascii", "replace")
            if self.expect_echo is not None:
                if line.startswith(("EIO", "EINVAL")) and line != self.expect_echo:
                    # FIFO errors can make a complete local echo impossible.
                    # Report the board's error and resume only at the prompt.
                    self.expect_echo, self.echo_body = None, False
                    self.queued.clear()
                    self.show(line)
                    continue
                # A completion may interrupt a command's echo. TinyOS then
                # redraws the prefix it received and finishes echoing the line.
                if line in (self.expect_echo, PROMPT.decode() + self.expect_echo):
                    self.expect_echo = None
                    continue
                if self.expect_echo.startswith(line):
                    continue
            if self.echo_body and self.expect_echo is None:
                # An echo argument can itself be "READY" or "tinyos > ".
                self.echo_body = False
                self.output(line + "\r\n")
                continue
            if not line or line == PROMPT.decode():
                continue
            if line == "READY":
                self.enhanced = self.top = False
                self.pending = self.expect_echo = None
                self.echo_body = False
                self.queued.clear()
                self.editor.reset()
                self.output("\r\x1b[KREADY\r\n")
                rest, self.rx = self.rx, b""
                return self.receive(rest)
            if line.startswith("[PID ") and self.top:
                self.notice = line
                continue
            if self.pending is None:
                self.output("\r\x1b[K")
            self.show(line)
        if self.rx == PROMPT and self.expect_echo is None and not self.echo_body:
            self.rx = b""
            self.pending = None
            if self.top:
                if self.notice:
                    self.show(self.notice)
                self.output(self.paint("q to exit", 90) + "\r\n")
            else:
                self.redraw()
                while self.queued and self.pending is None:
                    self.key(self.queued.popleft())

    def request(self, command):
        self.pending = self.expect_echo = command
        self.echo_body = command.split()[:1] == ["echo"]
        self.send(command.encode("ascii") + b"\r")

    def tick(self, now):
        if self.top and self.pending is None and not self.rx and now >= self.next_refresh:
            self.output("\x1b[2J\x1b[H" + self.paint("TinyOS  top  |  ps every 1s", 36) + "\r\n")
            self.next_refresh = now + 1
            self.request("ps")

    def submit(self):
        if self.editor.overflow:
            self.output("\r\nLine too long. Edit or press Ctrl+U to clear.\r\n")
            return self.redraw()
        command = self.editor.submit()
        self.output("\r\n")
        words = command.split()
        if words == ["mm"]:
            return ("mm", None)
        if words and words[0] == "mm":
            self.show("mm starts interactive matrix multiply; type mm with no arguments.")
            return self.redraw()
        if words and words[0] == "exit":
            if len(words) == 1:
                return ("exit", None)
            self.show("exit takes no arguments.")
            return self.redraw()
        if words and words[0] == "load":
            path = command.strip()[4:].strip()
            if len(path) >= 2 and path[0] == path[-1] and path[0] in "\"'":
                path = path[1:-1]
            if path:
                return ("upload", path)
            self.show("Type 'load <path>' to upload a local .c or .app file.")
            return self.redraw()
        if words == ["clear"]:
            self.output("\x1b[2J\x1b[H")
        elif words == ["history"]:
            for n, entry in enumerate(self.editor.history, 1):
                self.output(f"{n:3}  {entry}\r\n")
        elif words == ["top"]:
            self.top, self.next_refresh, self.notice = True, 0, ""
            return
        elif len(words) == 2 and words[0] == "help" and words[1] in LOCAL_HELP:
            self.show(LOCAL_HELP[words[1]])
        else:
            return self.request(command)
        self.redraw()

    def key(self, key):
        """Handle one key. Returns an optional local action tuple."""
        if not self.enhanced:
            # CR always submits, including after reattaching just after
            # another terminal sent CR (TinyOS coalesces CR followed by LF).
            self.send(b"\r" if key == "\n" else key.encode("utf-8"))
        elif self.top:
            if key in ("q", "Q", "\x03"):
                self.top = False
                if self.pending is None:
                    self.redraw()
        elif self.pending is not None:
            # Preserve pasted input while the previous command runs. Never
            # defer a file transfer or send a second command before its prompt.
            if key == "\x03":
                self.queued.clear()
            elif key == "\x0c":
                self.output("\x1b[2J\x1b[H")
            else:
                self.queued.append(key)
        else:
            hint = None
            if key == "\x03":
                self.output("^C\r\n")
                self.editor.edit(key)
            elif key == "\x0c":
                self.output("\x1b[2J\x1b[H")
            elif key in ("\r", "\n") and self.editor.search is None:
                return self.submit()
            else:
                hint = self.editor.edit(key)
            if hint:
                self.output("\r\n" + self.paint(hint, 90) + "\r\n")
            self.redraw()


@contextmanager
def console_mode(console):
    """pySerial configures POSIX raw keys. Enable VT on Windows 11 as well."""
    console.setup()
    saved = []
    try:
        if os.name == "nt":
            import ctypes
            api = ctypes.WinDLL("kernel32")
            api.GetStdHandle.restype = ctypes.c_void_p
            for which in (-10, -11):
                handle = ctypes.c_void_p(api.GetStdHandle(which))
                mode = ctypes.c_uint()
                if api.GetConsoleMode(handle, ctypes.byref(mode)):
                    # Ctrl+C as a key, VT output on stdout.
                    flags = mode.value & ~1 if which == -10 else mode.value | 5
                    if api.SetConsoleMode(handle, flags):
                        saved.append((handle, mode.value))
        yield
    finally:
        for handle, flags in saved:
            api.SetConsoleMode(handle, flags)
        console.cleanup()


def read_key(console):
    if os.name == "nt":
        import msvcrt
        if not msvcrt.kbhit():
            return None
        code = msvcrt.getwch()
        if code in ("\x00", "\xe0"):
            return console.navcodes.get(msvcrt.getwch())
        return code
    import select
    fd = sys.stdin.fileno()
    if not select.select([fd], [], [], 0)[0]:
        return None
    key = os.read(fd, 1)
    if not key:
        return "\x1d"
    if key == b"\x1b":
        while len(key) < 8 and select.select([fd], [], [], 0.035)[0]:
            extra = os.read(fd, 1)
            key += extra
            if not extra or (len(key) > 2 and b"@" <= extra <= b"~"):
                break
    return key.decode("ascii", "replace")


def read_local_path(term):
    """Read one local path with Tab completion for the upload prompt."""
    console = term.console
    write = console.write_bytes
    line, pos, tabbed = "", 0, False

    def draw():
        write(("\r\x1b[K" + PATH_PROMPT + line).encode("utf-8"))
        back = len(line) - pos
        if back:
            write(("\x1b[%dD" % back).encode("ascii"))

    write(("\r\n" + PATH_PROMPT).encode("utf-8"))
    while True:
        key = read_key(console)
        if key is None:
            time.sleep(0.005)
            continue
        if key != "\t":
            tabbed = False
        if key in ("\r", "\n"):
            write(b"\r\n")
            return line.strip()
        if key == "\x03":
            write(b"^C\r\n")
            return ""
        if key == "\x0c":
            write(b"\x1b[2J\x1b[H")
            draw()
            continue
        if key == "\t":
            matches = _path_match(line[:pos])
            if matches:
                if len(matches) > 1 and tabbed:
                    write(("\r\n" + "  ".join(matches) + "\r\n").encode("utf-8"))
                    draw()
                    continue
                tabbed = len(matches) > 1
                common = os.path.commonprefix(matches)
                if len(matches) == 1 and not common.endswith(("/", "\\")):
                    common += " "
                if len(common) <= 255:
                    line = common + line[pos:]
                    pos = len(common)
            draw()
            continue
        if key in ("\x08", "\x7f"):
            if pos:
                line = line[:pos - 1] + line[pos:]
                pos -= 1
        elif key == "\x15":
            line, pos = "", 0
        elif key == "\x1b[D":
            pos = max(pos - 1, 0)
        elif key == "\x1b[C":
            pos = min(pos + 1, len(line))
        elif key in ("\x01", "\x1b[H", "\x1bOH", "\x1b[1~", "\x1b[7~"):
            pos = 0
        elif key in ("\x05", "\x1b[F", "\x1bOF", "\x1b[4~", "\x1b[8~"):
            pos = len(line)
        elif key == "\x1b[3~":
            line = line[:pos] + line[pos + 1:]
        elif len(key) == 1 and " " <= key <= "~" and len(line) < 255:
            line = line[:pos] + key + line[pos:]
            pos += 1
        draw()


def read_input_line(term, prompt):
    """One editable ASCII line for local interactive prompts. Enter accepts
    (returns the stripped line), Ctrl+C cancels (returns None)."""
    console = term.console
    write = console.write_bytes
    line, pos = "", 0

    def draw():
        write(("\r\x1b[K" + prompt + line).encode("utf-8"))
        back = len(line) - pos
        if back:
            write(("\x1b[%dD" % back).encode("ascii"))

    draw()
    while True:
        key = read_key(console)
        if key is None:
            time.sleep(0.005)
            continue
        if key in ("\r", "\n"):
            write(b"\r\n")
            return line.strip()
        if key == "\x03":
            write(b"^C\r\n")
            return None
        if key == "\x0c":
            write(b"\x1b[2J\x1b[H")
            draw()
            continue
        if key in ("\x08", "\x7f"):
            if pos:
                line = line[:pos - 1] + line[pos:]
                pos -= 1
        elif key == "\x15":
            line, pos = "", 0
        elif key == "\x1b[D":
            pos = max(pos - 1, 0)
        elif key == "\x1b[C":
            pos = min(pos + 1, len(line))
        elif key in ("\x01", "\x1b[H", "\x1bOH", "\x1b[1~", "\x1b[7~"):
            pos = 0
        elif key in ("\x05", "\x1b[F", "\x1bOF", "\x1b[4~", "\x1b[8~"):
            pos = len(line)
        elif key == "\x1b[3~":
            line = line[:pos] + line[pos + 1:]
        elif len(key) == 1 and " " <= key <= "~" and len(line) < 255:
            line = line[:pos] + key + line[pos:]
            pos += 1
        draw()


def _parse_ints(text, count):
    parts = text.replace(",", " ").split()
    if len(parts) != count:
        return None
    values = []
    for part in parts:
        try:
            value = int(part, 10)
        except ValueError:
            return None
        if value < -2147483648 or value > 2147483647:
            return None
        values.append(str(value))
    return values


def read_matrix_command(term):
    """Interactively collect M K N and both matrices, then return the
    one-line board command ``matmul M K N A B`` (or None on cancel)."""
    write = term.console.write_bytes

    def fail(message):
        write(("\r\n" + message + "\r\n").encode("utf-8"))

    while True:
        line = read_input_line(term, "Matrix multiply: M K N (Enter cancels): ")
        if line is None or not line.strip():
            return None
        dims = _parse_ints(line, 3)
        if dims is not None:
            m, k, n = (int(x) for x in dims)
            if 1 <= m <= 32 and 1 <= k <= 32 and 1 <= n <= 32:
                break
            fail("error: dimensions must be 1..32")
        else:
            fail("error: enter three integers: rows A, shared dim, cols B")

    a_vals = []
    for i in range(m):
        while True:
            line = read_input_line(term, f"A[{i}] ({k} ints): ")
            if line is None or not line.strip():
                return None
            row = _parse_ints(line, k)
            if row is None:
                fail(f"error: enter {k} integers separated by spaces or commas")
                continue
            a_vals.extend(row)
            break
    b_vals = []
    for i in range(k):
        while True:
            line = read_input_line(term, f"B[{i}] ({n} ints): ")
            if line is None or not line.strip():
                return None
            row = _parse_ints(line, n)
            if row is None:
                fail(f"error: enter {n} integers separated by spaces or commas")
                continue
            b_vals.extend(row)
            break
    command = f"matmul {m} {k} {n} " + ",".join(a_vals) + " " + ",".join(b_vals)
    if len(command) > 255:
        fail("error: matrices do not fit in one 255-character board line")
        return None
    write(("\r" + command + "\r\n").encode("utf-8"))
    return command


def interact(term, keys, write_all):
    """One serial reader. Never race the AP01 handshake or poll ps mid-reply."""
    port, console = term.serial, term.console
    ui = ShellTerminal(console.write_bytes, lambda data: write_all(port, data))
    keys.display = ui.receive
    keys.read_path = lambda: read_local_path(term)
    with console_mode(console):
        while True:
            count = port.in_waiting
            if count:
                keys.receive(port.read(count))
            ui.tick(time.monotonic())
            key = read_key(console)
            if key == "\x1d":
                console.write_bytes(b"\r\n")
                break
            if key is None:
                time.sleep(.005)
            else:
                action = ui.key(key)
                if action:
                    kind, path = action if isinstance(action, tuple) else ("upload", None)
                    if kind == "upload":
                        keys.upload(threaded=False, path=path)
                    elif kind == "mm":
                        command = read_matrix_command(term)
                        if command is None:
                            ui.redraw()
                        else:
                            ui.request(command)
                    elif kind == "exit":
                        break
