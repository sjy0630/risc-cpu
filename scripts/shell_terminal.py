"""TinyOS line editor. Keep all terminal control sequences off the UART."""
from collections import deque
from contextlib import contextmanager
import os
from pathlib import Path
import re
import shutil
import sys
import time

if __package__:
    from .build_app import SOFTWARE, valid_name
else:
    from build_app import SOFTWARE, valid_name


PROMPT = b"tinyos > "
BANNER = b"TinyOS Live "
MAX_LINE = 63                     # default editor limit for short commands
BOARD_LINE = 255                  # Shell line[256] reserves the trailing NUL
MAX_ARGS = 12                     # includes argv[0], matches software/include/abi.h
PATH_PROMPT = "Local .c or .app path (Tab completes, Enter to cancel): "
PATH_SUFFIXES = (".c", ".app")
REDRAW_INPUT = object()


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


def programs():
    """Search configured folders first. Refresh on completion and submission."""
    folders = [Path(p).expanduser() for p in os.getenv("TINYOS_PROGRAMS", "").split(os.pathsep) if p]
    found = {}
    for folder in folders + [SOFTWARE / "programs"]:
        for path in folder.glob("*.c"):
            if path.suffix == ".c" and valid_name(path.stem) and path.is_file():
                found.setdefault(path.stem, path)
    return found


def background_program(path):
    """An opt-in first line keeps long-running programs from holding the Shell."""
    try:
        with path.open("rb") as source:
            return source.readline(128).strip() == b"/* tinyos: background */"
    except OSError:
        return False  # the compiler reports the file error before any upload


# Both listings use one ordinary 'apps' reply. Only consume known records,
# so asynchronous task output and board errors remain visible.
BUILTIN_ROW = re.compile(r"([a-z][a-z0-9_]*) (?:stopped|\(PID (\d+)\))")
IMAGE_ROW = re.compile(r"(?:bank \d+ )?app code=\d+ data=\d+(?: CRC32=0x[0-9a-fA-F]+)?(?: keep)? "
                       r"(?:ready|PID (\d+)) name=([a-z][a-z0-9_]{0,12})")


class ProgramListing:
    def __init__(self, detailed):
        self.detailed = detailed
        self.rows = {name: ("PC", "available", "-") for name in programs()}
        # bench is a Shell command with subcommands, absent from the task registry.
        self.rows["bench"] = ("builtin", "available", "-")

    def builtin(self, name, pid):
        self.rows[name] = ("builtin", "running" if pid else "available", pid or "-")

    def image(self, name, pid):
        source = "PC" if name in self.rows else "board"
        self.rows[name] = (source, "running" if pid else "loaded", pid or "-")

    def lines(self):
        names = sorted(self.rows)
        if self.detailed:
            yield f"{'NAME':<14}{'SOURCE':<9}{'STATUS':<11}PID"
            for name in names:
                source, status, pid = self.rows[name]
                yield f"{name:<14}{source:<9}{status:<11}{pid}"
        else:
            width = max(map(len, names)) + 2
            columns = max(1, shutil.get_terminal_size().columns // width)
            for i in range(0, len(names), columns):
                yield "".join(n.ljust(width) for n in names[i:i+columns]).rstrip()


COMMANDS = ("appinfo apps bench clear echo exit gpio help history info kill led "
            "load ls mm ps reboot restart run slots sw time top unload uptime version").split()
BUILTINS = "blink rider swsort".split()
COMMANDS += BUILTINS
APPS = ["app"] + BUILTINS
ARGUMENTS = {
    "run": APPS, "restart": APPS, "kill": APPS,
    "help": sorted(COMMANDS + ["keys"]),
    "ls": ["-l"],
    "bench": "memory sort switch syscall".split(),
    "time": [],
}
LOCAL_HELP = {
    "run": ("run blink|swsort|rider|app|NAME [args]   Start a background task.\r\n"
            "NAME args runs in the foreground. NAME args & starts a background task.\r\n"
            "Three slots are available to tasks. Long loops must yield or sleep."),
    "ls": ("ls     List program names. Use ls -l for source, status and PID.\r\n"
           "PC = local source, builtin = system, board = uploaded only.\r\n"
           "Use apps for bank, size and CRC. Use ps for task details."),
    "apps": ("apps   Show PC names, board tasks and image details (bank, size, CRC).\r\n"
             "Put NAME.c in software/programs\r\n"
             "or a directory in TINYOS_PROGRAMS. Use lowercase names up to 13 characters.\r\n"
             "Commands compile on the PC, then run on the FPGA."),
    "slots": ("slots   Free app bank mask (0 if the task table is full).\r\n"
              "Bit 0: 2048 B code / 1024 B data. Bits 1 and 2: 1024 B / 512 B each."),
    "sum": "sum [n]   Sum 1 through n (0..10000). Type sum to enter n.",
    "arithmetic": ("arithmetic [a b]   Product, quotient, remainder and their sum.\r\n"
                   "Enter a (0..65535) and b (1..32767) at the prompts or on one line."),
    "fib": "fib [n]   Fibonacci number (0..47). Try fib for a prompt or time fib 30.",
    "prime": ("prime [limit]   Count primes up to limit (0..1000000). Type prime to enter the limit.\r\n"
              "Try prime 1000000 & followed by ps or matmul."),
    "sort": ("sort [numbers]   Sort 1..11 signed 32-bit integers. Try sort or sort 9 -3 17 1.\r\n"
             "Use sort & for background. The old run sort command starts swsort."),
    "swsort": ("run swsort   Show switches on SEG. Up toggles sorting, Left/Right select order.\r\n"
               "run sort, kill sort and restart sort remain aliases."),
    "load": ("load PATH   Keep a .c or AP03 app in one bank, then start it by name.\r\n"
             "load --full PATH   Replace all idle images with one .c or AP01/AP02 image.\r\n"
             "Use appinfo to inspect banks. Use unload NAME before reloading a kept app."),
    "unload": ("unload NAME   Release an idle board image. PC files are unchanged.\r\n"
               "Stop running tasks first with kill NAME. unload app releases the active image."),
    "matmul": ("matmul or mm   Enter M K N and the rows of A and B interactively.\r\n"
               "matmul A B   2x2 digits, e.g. matmul 1234 5678\r\n"
               "matmul N A B   Square.  matmul M K N A B   Rectangular.\r\n"
               "Row-major digit strings or signed comma lists. Try mm for row prompts.\r\n"
               "Compute counts data access and arithmetic, excluding result printing."),
    "time": ("time NAME [args]   Foreground cycles and microseconds on the FPGA,\r\n"
             "including output and scheduling, excluding compilation and upload."),
    "ps": ("ps   RUNS counts dispatches, YIELDS counts voluntary yields.\r\n"
           "These are not CPU percentages. Sleeping tasks also release the CPU."),
    "top": "top       Refresh ps every second. Press q or Ctrl+C to exit.",
    "history": "history   Last 100 commands in this terminal session.",
    "clear": "clear     Clear this screen, keeping the command history.",
    "mm": ("mm   Enter M K N (1..32), then M rows of A and K rows of B. Enter alone cancels.\r\n"
           "Use spaces or commas. Single digits pack together. The board command must fit 255 characters."),
    "exit": "exit      Disconnect this terminal; board tasks keep running. Ctrl+] also works in Boot/Rider.",
    "keys": ("Up/Down   Recall matching prefixes. Down restores the draft.\r\n"
             "Left/Right  Home/End  Backspace/Delete  Ctrl+W delete word\r\n"
             "Tab       Complete a word. Tab twice lists alternatives.\r\n"
             "Ctrl+R    Search history. Repeat for older matches, Enter to edit.\r\n"
             "Ctrl+C    Cancel editing or search. Ctrl+U clears the line.\r\n"
             "Ctrl+L    Clear the screen.\r\n"
             "load [--full] PATH   Tab completes a local .c or .app path.\r\n"
             "exit      Disconnect this terminal; board tasks keep running."),
}
HELP = (
    "TinyOS Live   Four cooperative slots including the Shell. Use help COMMAND for details.",
    "System   info   version   uptime   echo TEXT   reboot",
    "Tasks    ps   apps   appinfo   kill PID|NAME   restart PID|NAME",
    "         run blink|swsort|rider|app|NAME   slots",
    "GPIO     gpio   sw   led 0x0000..0xFFFF",
    "Programs ls   ls -l   NAME [args]   NAME [args] &   time NAME [args]   help ls",
    "         Type sum, arithmetic, fib, prime, sort or matmul for prompts. Empty line cancels.",
    "         bench sort|syscall|switch|memory (stop other tasks first)",
    "PC       load [--full] PATH   unload NAME   mm   top   history   clear   help keys   exit",
)


class Editor:
    def __init__(self):
        self.history = []
        self.loaded_app = None
        self.resident = set()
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
        # User program arguments and local file paths may be long.
        name, space, _ = self.line.lstrip(" ").partition(" ")
        if space and (name in ("run", "time", "load") or name not in COMMANDS):
            return BOARD_LINE
        return MAX_LINE

    def complete(self):
        lead = len(self.line) - len(self.line.lstrip(" "))
        head = self.line[lead:]
        if head.startswith("load") and len(head) > 4 and head[4] in " \t":
            # The whole remainder is a local path (it may contain spaces).
            cut = lead + 4
            while cut < len(self.line) and self.line[cut] in " \t":
                cut += 1
            tail = self.line[cut:]
            if tail.startswith("-") and "--full".startswith(tail):
                self.line = self.line[:cut] + "--full "
                self.cursor = len(self.line)
                return
            if re.match(r"--full\s", tail):
                cut += len(tail) - len(tail[6:].lstrip())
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
        context = " ".join(args)
        words = COMMANDS if not args else ARGUMENTS.get(context, [])
        if context == "unload":
            words = sorted(self.resident | ({self.loaded_app} if self.loaded_app else set()))
        elif context in ("", "run", "restart", "kill", "time", "help"):
            words = set(words) | self.resident | programs().keys()
            if self.loaded_app:
                words.add(self.loaded_app)
            words = sorted(words)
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
        if len(prefix + tail) <= self.capacity():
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
            if len(self.line) >= self.capacity():
                self.overflow = True
                return ("255 characters max."
                        if self.capacity() == BOARD_LINE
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
        self.legacy = False
        self.raw_start = True
        self.rx = b""
        self.queued = deque()
        # Local actions run in interact(), outside the serial receive callback.
        # Hold the action until any nested upload prompt has been consumed.
        self.action = None
        self.pending = self.expect_echo = None
        self.listing = None
        self.echo_body = False
        self.top = False
        self.notices = deque(maxlen=6)  # keep background results alongside their exit codes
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
                    self.listing = None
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
            if line.startswith("TinyOS Live v1.") and (not self.pending or self.pending.strip() == "version"):
                self.legacy = line.split()[-1] in ("v1.0", "v1.1", "v1.2", "v1.3")
            # A foreground program can print the word READY too.
            if line == "READY" and (not self.pending or
                                    self.pending.split()[:1] in (["reboot"], ["run"])):
                self.enhanced = self.top = False
                self.pending = self.expect_echo = None
                self.action = self.editor.loaded_app = None
                self.listing = None
                self.editor.resident.clear()
                self.echo_body = False
                self.queued.clear()
                self.editor.reset()
                self.output("\r\x1b[KREADY\r\n")
                rest, self.rx = self.rx, b""
                return self.receive(rest)
            if line.startswith("[PID ") and self.top:
                self.notices.append(line)
                continue
            if line == "OK" and self.pending and self.pending.split()[:1] == ["unload"]:
                name = self.pending.split()[-1]
                if name == "app":
                    self.editor.resident.clear()  # alias may point to any bank
                else:
                    self.editor.resident.discard(name)
                if name in ("app", self.editor.loaded_app):
                    self.editor.loaded_app = None
            # An application can survive disconnecting and reopening the terminal.
            if self.pending and self.pending.strip() in ("appinfo", "apps"):
                image = IMAGE_ROW.fullmatch(line)
                if image:
                    pid, name = image.groups()
                    self.editor.loaded_app = name
                    self.editor.resident.add(name)
                    if self.listing:
                        self.listing.image(name, pid)
                        continue
                if self.listing:
                    task = BUILTIN_ROW.fullmatch(line)
                    if task:
                        self.listing.builtin(*task.groups())
                        continue
                    if line.startswith("No app"):
                        continue
                    if not line.startswith("[PID "):
                        self.listing = None  # unexpected reply, keep the raw error
            if self.pending is None:
                self.output("\r\x1b[K")
            self.show(line)
        if self.rx == PROMPT and self.expect_echo is None and not self.echo_body:
            self.rx = b""
            if self.listing:
                for row in self.listing.lines():
                    self.show(row)
                self.listing = None
            self.pending = None
            if self.top:
                for notice in self.notices:
                    self.show(notice)
                self.output(self.paint("q to exit", 90) + "\r\n")
            else:
                self.redraw()
                self.replay()

    def replay(self):
        """Stop at either kind of command boundary: a board reply or a local action."""
        while self.queued and self.pending is None and self.action is None:
            self.action = self.key(self.queued.popleft())

    def request(self, command):
        self.pending = self.expect_echo = command
        self.echo_body = command.split()[:1] == ["echo"]
        if command.strip() in ("apps", "appinfo"):
            self.editor.resident.clear()
            self.editor.loaded_app = None
        self.send(command.encode("ascii") + b"\r")

    def dispatch(self, command):
        """Defer local compilation until outside the serial receive callback."""
        words = command.split()
        if words and not self.legacy and words != ["run", "sort"]:
            if words[0] in BUILTINS and words[1:] in ([], ["&"]):
                return self.request("run " + words[0])
            index = int(words[0] in ("run", "time"))
            if index and words[-1] == "&":
                self.show("Use NAME args & for background or time NAME args for foreground.")
                return self.redraw()
            if index < len(words) and valid_name(words[index]):
                path = programs().get(words[index])
                if path:
                    if len(words) - index - int(words[-1] == "&") > MAX_ARGS:
                        self.show(f"EINVAL: at most {MAX_ARGS - 1} arguments after the program name.")
                        return self.redraw()
                    if words[0] != "run" and words[-1] != "&" and background_program(path):
                        if words[0] == "time":
                            self.show(f"{path.stem} runs in the background. Omit time.")
                            return self.redraw()
                        command = command.strip() + " &"
                        if len(command) > BOARD_LINE:
                            self.show("Line too long for background launch.")
                            return self.redraw()
                    return ("program", (path, command))
        return self.request(command)

    def list_programs(self):
        names = sorted(programs())
        self.show("PC       " + ("  ".join(names) if names else "(no programs found)"))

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
            full = words[1:2] == ["--full"]
            path = command.strip()[4:].strip()
            if full:
                path = path[6:].strip()
            elif path.startswith("-"):
                path = ""
            if len(path) >= 2 and path[0] == path[-1] and path[0] in "\"'":
                path = path[1:-1]
            if path:
                return ("upload_full" if full else "upload", path)
            self.show("Type 'load <path>' or 'load --full <path>' to upload a .c or .app file.")
            return self.redraw()
        if words and words[0] == "ls":
            if words in (["ls"], ["ls", "-l"]):
                self.listing = ProgramListing(detailed=len(words) == 2)
                return self.request("apps")
            self.show("Usage: ls [-l]")
        elif words == ["clear"]:
            self.output("\x1b[2J\x1b[H")
        elif words == ["history"]:
            for n, entry in enumerate(self.editor.history, 1):
                self.output(f"{n:3}  {entry}\r\n")
        elif words == ["top"]:
            self.top, self.next_refresh = True, 0
            self.notices.clear()
            return
        elif words == ["help"]:
            for line in HELP:
                self.show(line)
            self.list_programs()
        elif len(words) == 2 and words[0] == "help" and words[1] in LOCAL_HELP:
            self.show(LOCAL_HELP[words[1]])
        elif len(words) == 2 and words[0] == "help" and (path := programs().get(words[1])):
            if input_spec(path):
                self.show(f"{words[1]} [args]   Omit arguments for prompts. Empty line or Ctrl+C cancels.")
            elif background_program(path):
                self.show(f"{words[1]}   Runs in the background. Use kill {words[1]} to stop.")
            else:
                self.show(f"{words[1]} [args]   Add & for background or prefix with time for timing.")
        else:
            if words == ["apps"] and not self.legacy:
                self.list_programs()
            return self.dispatch(command)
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
        elif self.pending is not None or self.action is not None:
            # Preserve pasted input until the previous command has finished.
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


def read_input_line(term, prompt, get_key=None):
    """One editable ASCII line for local interactive prompts. Enter accepts
    (returns the stripped line), Ctrl+C cancels (returns None)."""
    console = term.console
    write = console.write_bytes
    line, pos, overflow = "", 0, False

    def draw():
        width = max(1, shutil.get_terminal_size().columns - len(prompt) - 1)
        start = max(0, pos - width)
        visible = line[start:start + width]
        write(("\r\x1b[K" + prompt + visible).encode("utf-8"))
        back = len(visible) - (pos - start)
        if back:
            write(("\x1b[%dD" % back).encode("ascii"))

    draw()
    while True:
        key = get_key() if get_key else read_key(console)
        if key is None:
            time.sleep(0.005)
            continue
        if key in ("\r", "\n"):
            write(b"\r\n")
            if overflow:
                write(b"Line too long. Please re-enter this field.\r\n")
                line, pos, overflow = "", 0, False
                draw()
                continue
            return line.strip()
        if key is REDRAW_INPUT:
            draw()
            continue
        if key in ("\x03", "\x1d"):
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
            line, pos, overflow = "", 0, False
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
        elif len(key) == 1 and " " <= key <= "~":
            if len(line) >= BOARD_LINE:
                overflow = True
                continue
            line = line[:pos] + key + line[pos:]
            pos += 1
        draw()


def _parse_ints(text, count=None):
    # Reject missing fields, Python-specific literals and non-decimal input.
    if not re.fullmatch(r"[+-]?[0-9]+(?:(?:\s*,\s*|\s+)[+-]?[0-9]+)*", text.strip()):
        return None
    values = [int(p, 10) for p in text.replace(",", " ").split()]
    if (count is not None and len(values) != count) or any(
            not -2147483648 <= n <= 2147483647 for n in values):
        return None
    return [str(n) for n in values]


def input_spec(path):
    """Only the selected source can opt in. A same-name override may be unrelated."""
    try:
        with path.open("rb") as source:
            line = source.readline(512).decode("utf-8-sig").strip()
    except (OSError, UnicodeError):
        return None
    match = re.fullmatch(r"/\* tinyos: input (.+) \*/", line)
    return match[1] if match else None


def read_program_command(term, path, command, get_key=None):
    """Collect numeric argv locally before compiling. Explicit argv always wins."""
    words = command.split()
    index = int(words[0] in ("run", "time"))
    suffix = " &" if words[-1] == "&" else ""
    if len(words) - index - int(bool(suffix)) != 1:
        return command
    spec = input_spec(path)
    if not spec or not spec.strip():
        return command
    head = " ".join(words[:index+1])
    if spec == "matrix":
        return read_matrix_command(term, get_key, head=head, suffix=suffix)

    def note(message):
        term.console.write_bytes((message + "\r\n").encode("ascii"))

    if spec == "list":
        while True:
            line = read_input_line(term, f"Enter 1..{MAX_ARGS-1} integers (empty cancels): ", get_key)
            if not line:
                return None
            args = _parse_ints(line)
            if args and len(args) < MAX_ARGS:
                break
            note(f"Enter 1..{MAX_ARGS-1} signed 32-bit integers separated by spaces or commas.")
    else:
        fields = spec.split()
        args = []
        for field in fields:
            match = re.fullmatch(r"([A-Za-z][A-Za-z0-9_]{0,19})=(-?[0-9]{1,10})\.\.(-?[0-9]{1,10})", field)
            if not match or len(fields) >= MAX_ARGS or not (
                    -2147483648 <= int(match[2]) <= int(match[3]) <= 2147483647):
                note("Invalid input declaration. Use /* tinyos: input n=0..100 */")
                return None
            label, low, high = match.groups()
            while True:
                line = read_input_line(term, f"{label} ({low}..{high}, Enter cancels): ", get_key)
                if not line:
                    return None
                values = _parse_ints(line, 1)
                if values and int(low) <= int(values[0]) <= int(high):
                    args.append(values[0])
                    break
                note(f"Enter an integer from {low} to {high}.")
    result = " ".join([head, *args]) + suffix
    note(result)
    return result


def read_matrix_command(term, get_key=None, *, head="matmul", suffix=""):
    """Interactively collect M K N and both matrices, then return the
    one-line board command ``matmul M K N A B`` (or None on cancel)."""
    write = term.console.write_bytes

    def fail(message):
        write(("\r\n" + message + "\r\n").encode("utf-8"))

    while True:
        line = read_input_line(term, "Matrix multiply: M K N (Enter cancels): ", get_key)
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

    prefix = f"{head} {m} {k} {n} "
    too_long = f"error: matrices do not fit in one {BOARD_LINE}-character board line"
    # Even the most compact encoding needs one digit per element.
    if len(prefix) + m * k + 1 + k * n + len(suffix) > BOARD_LINE:
        fail(too_long)
        return None
    args = []
    used = len(prefix) + len(suffix) + 1  # includes the separator between A and B
    for name, rows, cols, reserve in (("A", m, k, k * n), ("B", k, n, 0)):
        values = []
        for i in range(rows):
            while True:
                line = read_input_line(term, f"{name}[{i}] ({cols} ints): ", get_key)
                if not line:
                    return None
                row = _parse_ints(line, cols)
                if row is not None:
                    break
                fail(f"error: enter {cols} integers separated by spaces or commas")
            values.extend(row)
            # A signed or multi-digit value requires commas in this matrix only.
            sep = "" if all(len(v) == 1 for v in values) else ","
            packed = sep.join(values)
            remaining = (rows - i - 1) * cols * (1 + len(sep))
            if used + len(packed) + remaining + reserve > BOARD_LINE:
                fail(too_long)
                return None
        args.append(packed)
        used += len(packed)
    command = prefix + " ".join(args) + suffix
    write(("\r" + command + "\r\n").encode("utf-8"))
    return command


def interact(term, keys, write_all):
    """One serial reader. Never race the app handshake or poll ps mid-reply."""
    port, console = term.serial, term.console
    ui = ShellTerminal(console.write_bytes, lambda data: write_all(port, data))
    keys.display = ui.receive
    keys.read_path = lambda: read_local_path(term)
    after_cr = False

    def next_key():
        # A Windows paste can contain CRLF. Collapse it even when CR opened
        # an interactive prompt and LF arrives in a later read.
        nonlocal after_cr
        key = read_key(console)
        if key is not None:
            skip = after_cr and key == "\n"
            after_cr = key == "\r"
            if skip:
                return None
        return key

    def prompt_key():
        # Continue draining asynchronous task notices while a user edits a row.
        if ui.queued:
            return ui.queued.popleft()
        count = port.in_waiting
        if count:
            keys.receive(port.read(count))
            return REDRAW_INPUT if ui.enhanced else "\x03"
        return next_key()

    with console_mode(console):
        while True:
            count = port.in_waiting
            if count:
                keys.receive(port.read(count))
            ui.tick(time.monotonic())
            if ui.action is None:
                key = next_key()
                if key == "\x1d":
                    console.write_bytes(b"\r\n")
                    break
                if key is None:
                    time.sleep(.005)
                    continue
                ui.action = ui.key(key)
            if ui.action is None:
                continue
            kind, payload = ui.action
            if kind == "exit":
                break
            if kind == "mm":
                command = read_matrix_command(term, prompt_key)
                if command is None:
                    ui.redraw()
                ui.action = ui.dispatch(command) if command else None
                if ui.action is None:
                    ui.replay()
                    continue
                kind, payload = ui.action
            if kind in ("upload", "upload_full", "program"):
                if kind == "program":
                    path, command = payload
                    command = read_program_command(term, path, command, prompt_key)
                    if command is None:
                        ui.action = None
                        if ui.enhanced:
                            ui.redraw()
                            ui.replay()
                        continue
                    name = keys.prepare(path)
                    if name:
                        ui.request(command)
                else:
                    name = keys.upload(threaded=False, path=payload, full=kind == "upload_full")
                if name:
                    if kind == "upload_full":
                        ui.editor.resident.clear()
                    ui.editor.loaded_app = name
                    ui.editor.resident.add(name)
                if not name:
                    # A following "run app" must not run a previous image.
                    if ui.queued:
                        ui.queued.clear()
                        ui.show("Upload failed. Cleared queued input.")
                    if keys.tail != PROMPT:
                        ui.pending = ""   # wait for the board to return to text mode
                    elif ui.enhanced:
                        ui.redraw()
            ui.action = None
            ui.replay()
