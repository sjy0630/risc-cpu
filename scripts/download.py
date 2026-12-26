"""Boot RV01/RV02 images or upload an AP01, AP02 or AP03 app to TinyOS."""
import argparse
from pathlib import Path
import re
import struct
import sys
import time
import zlib

if __package__:
    from .build_app import HEADER as APP_HEADER, HEADER2 as APP_HEADER2, CODE_SIZE, DATA_SIZE, parse_app, source_name
    from .build_system import system_images
else:
    from build_app import HEADER as APP_HEADER, HEADER2 as APP_HEADER2, CODE_SIZE, DATA_SIZE, parse_app, source_name
    from build_system import system_images


READY = b"READY\r\n"
ACK, NAK = b"\x06", b"\x15"
HEADERS = {8192: struct.pack("<4sII", b"RV01", 8192, 8192),
           16384: struct.pack("<4sII", b"RV02", 16384, 8192)}
HEADER = HEADERS[8192]  # legacy callers
APP_READY = b"APP READY\r\n"
APP_OK = b"APP OK\r\n"
PROMPT = b"tinyos > "


def validate_app(frame):
    parse_app(frame)


def source_path(path):
    """Honor existing files before the pre-v1.4 example directory alias."""
    path = Path(path).expanduser()
    if path.suffix.lower() == ".c" and not path.exists():
        old = Path(str(path).replace("\\", "/"))
        if old.parent.name == "live" and old.parent.parent.name == "software":
            moved = old.parent.parent / "programs" / old.name
            if moved.is_file():
                return moved
    return path


def read_app(path):
    """Read a packet as linked, or compile a whole-area AP02 source."""
    path = source_path(path)
    if path.suffix.lower() == ".c":
        if __package__:
            from .compile_local import compile_source
        else:
            from compile_local import compile_source
        frame = compile_source(path)
    elif path.suffix.lower() == ".app":
        with path.open("rb") as src:
            frame = src.read(APP_HEADER2.size + CODE_SIZE + DATA_SIZE + 1)
    else:
        raise ValueError("select a .c source file or an .app packet")
    validate_app(frame)
    return frame


def _write_all(port, data):
    sent = 0
    while sent < len(data):
        count = port.write(data[sent:])
        if not count:
            raise TimeoutError("UART write stalled")
        sent += count
    port.flush()


def _app_reply(port, command, expected, timeout, notify):
    """Accept only exact replies, allowing TinyOS to redraw an interrupted echo."""
    deadline = time.monotonic() + timeout

    def read(prompt=False):
        buf = bytearray()
        while time.monotonic() < deadline:
            buf.extend(port.read(1))
            if prompt:
                if buf == PROMPT:
                    return
                if not PROMPT.startswith(buf):
                    break
            elif buf.endswith(b"\r\n"):
                return bytes(buf)
            elif buf == PROMPT or len(buf) > 512:
                break
        else:
            raise TimeoutError("missing TinyOS reply or prompt; no automatic retry")
        raise OSError(f"unexpected TinyOS response: {bytes(buf[:80])!r}")

    while True:
        line = read()
        if (expected.fullmatch(line) if isinstance(expected, re.Pattern) else line in expected):
            if line != APP_READY:
                read(prompt=True)
            return line
        if command and line == command + b"\r\n":
            command = None
            continue
        if command and command.startswith(line[:-2]):
            # A task may finish during compilation or after some echo bytes.
            # Its event is followed by a prompt and the full command echo.
            event = read()
            if re.fullmatch(rb"\[PID [1-3]\] [^\r\n]*\r\n", event):
                read(prompt=True)
                if notify:
                    notify(event)
                continue
        # Leave the prompt for the editor on rejection. Never send binary
        # after a Boot READY, a partial command or an unfamiliar response.
        raise OSError("TinyOS load failed: " + line[:-2].decode("ascii", "replace"))


def load_app(port, frame, *, timeout=4.0, notify=None, keep=False):
    """At an empty TinyOS prompt, load one app without running it or rebooting."""
    app = parse_app(frame)
    command = b"load" if app.slot is None else f"load {app.slot} {app.name}".encode()
    if keep and app.slot is not None:
        command += b" keep"
    _write_all(port, command + b"\r")
    _app_reply(port, command, (APP_READY,), timeout, notify)
    _write_all(port, frame)
    _app_reply(port, None, (APP_OK,), timeout, notify)
    return app.name


def _program_frame(source, free, preferred=0):
    """Use the preferred bank set first. Banks 1 and 2 have equal size."""
    if not free:
        raise RuntimeError("ENOSPC: no writable bank. Check apps, then kill or unload an app.")
    if __package__:
        from .compile_local import compile_cached, ProgramTooLarge
    else:
        from compile_local import compile_cached, ProgramTooLarge
    slot = ((preferred & free) or free).bit_length() - 1
    try:
        frame = compile_cached(source, slot)
    except ProgramTooLarge:
        if not slot:
            raise ProgramTooLarge("Program exceeds bank 0. Try load --full PATH.") from None
        if not (free & 1):
            raise RuntimeError("ENOSPC: this program needs bank 0. Check ps and apps.") from None
        slot = 0
        try:
            frame = compile_cached(source, slot)
        except ProgramTooLarge:
            raise ProgramTooLarge("Program exceeds bank 0. Try load --full PATH.") from None
    app = parse_app(frame)
    if app.slot != slot or app.name != source_name(source.stem):
        raise ValueError("compiled app does not match the requested name and bank")
    return frame


# New firmware reports writable, empty, same-name and manually retained masks.
# Older v1.4 firmware rejects the extra argument. Only automatic launches may
# fall back to its replaceable-bank protocol.
_BANK_REPLY = re.compile(rb"(?:BANKS [0-7] [0-7] [0124] [0-7]|EINVAL slots)\r\n")


def _banks(port, name, keep, timeout, notify):
    command = b"slots " + name.encode("ascii")
    _write_all(port, command + b"\r")
    reply = _app_reply(port, command, _BANK_REPLY, timeout, notify)
    if reply.startswith(b"EINVAL"):
        if keep:
            raise RuntimeError("Banked load needs TinyOS Live v1.5. Update the board firmware.")
        _write_all(port, b"slots\r")
        masks = [f"SLOTS {i}\r\n".encode() for i in range(8)]
        free = masks.index(_app_reply(port, b"slots", masks, timeout, notify))
        return free, free, 0
    free, empty, same, held = map(int, reply.split()[1:])
    if empty & ~free or held & free or same & empty:
        raise RuntimeError("Invalid bank state from TinyOS. Check apps.")
    if same & held:
        if keep:
            raise RuntimeError(f"EBUSY: {name} is loaded. Use unload {name} before replacing it.")
        return 0, 0, same
    if same and not same & free:
        raise RuntimeError(f"EBUSY: {name} is running. Check ps.")
    # Prefer reusing the same image, then a genuinely empty partition.
    return free, same or empty, 0


def prepare_program(port, source, *, timeout=4.0, notify=None, keep=False):
    """Resolve a command or an explicit load against the current board state."""
    source = source_path(source)
    name = source_name(source.stem)
    free, preferred, retained = _banks(port, name, keep, timeout, notify)
    if retained:
        return name  # launch exactly the image selected by an earlier load
    try:
        frame = _program_frame(source, free, preferred)
    except OSError as err:  # local file error after consuming the slots prompt
        raise RuntimeError(f"local build failed: {err}") from err
    return load_app(port, frame, timeout=timeout, notify=notify, keep=keep)


def manual_input(path, full):
    """Pin a bank by default. Never convert a prelinked binary to another layout."""
    path = source_path(path)
    if path.suffix.lower() == ".c" and not full:
        return path
    frame = read_app(path)
    app = parse_app(frame)
    if full and app.slot is not None:
        raise ValueError("AP03 is linked to one bank. Omit --full or supply a C file.")
    if not full and app.slot is None:
        raise ValueError("AP01/AP02 replace all banks. Use load --full PATH.")
    return frame


def manual_upload(port, item, *, notify=None):
    if isinstance(item, Path):
        return prepare_program(port, item, keep=True, notify=notify)
    return load_app(port, item, keep=True, notify=notify)


def frame_from_images(rom, ram):
    """The lower half of DMEM belongs to Boot. Never send it to the board."""
    if len(rom) not in HEADERS or len(ram) != 16384:
        raise ValueError("expected 8 or 16 KiB IMEM and 16 KiB DMEM")
    body = HEADERS[len(rom)] + rom + ram[0x2000:0x4000]
    return body + struct.pack("<I", zlib.crc32(body))


def frame_from_elf(elf):
    return frame_from_images(*system_images(elf))


def led_test_frame():
    """Reference frame from docs/UartBoot.md. The program lights LED 0xA55A."""
    code = (0x000022B7, 0x0002A303, 0x400003B7, 0x0063A423, 0x0000006F)
    rom = struct.pack("<5I", *code) + struct.pack("<I", 0x13) * 2043
    ram = bytearray(16384)
    struct.pack_into("<I", ram, 0x2000, 0xa55a)
    return frame_from_images(rom, ram)


def wait_ready(port, timeout):
    deadline = time.monotonic() + timeout
    line = b""
    while time.monotonic() < deadline:
        byte = port.read(1)
        if not byte:
            continue
        line = (line + byte)[:len(READY)]
        if line == READY:
            return
        if byte == b"\n":
            line = b""
    raise TimeoutError("No READY line. Press BTNC and start the download again.")


def read_reply(port, timeout):
    """Consume exactly through ACK/NAK. Leave even the first prompt byte queued."""
    deadline = time.monotonic() + timeout
    line = b""
    while time.monotonic() < deadline:
        byte = port.read(1)
        if not byte:
            continue
        if not line and byte in (ACK, NAK):
            return byte
        line += byte
        if not READY.startswith(line):
            raise OSError("Unexpected reply. No retry without an explicit NAK.")
        if line == READY:  # A repeated prompt may already have been queued.
            line = b""
    raise TimeoutError("ACK missing. Do not resend blindly. Press BTNC to restart.")


def download(port, frame, *, ready_timeout=10.0, reply_timeout=3.0):
    """Send at most three copies. Retry only after NAK and a fresh READY."""
    header = HEADERS.get(len(frame) - (12 + 8192 + 4))
    if header is None or not frame.startswith(header) or \
            zlib.crc32(frame[:-4]) != int.from_bytes(frame[-4:], "little"):
        raise ValueError("invalid RV01/RV02 frame")
    for attempt in (1, 2, 3):
        wait_ready(port, ready_timeout)
        _write_all(port, frame)
        if read_reply(port, reply_timeout) == ACK:
            return attempt
    raise OSError("Boot rejected all three attempts (NAK)")


class AppKeys:
    """Host-side terminal helper: key passthrough, display, and app upload."""

    def __init__(self, term):
        self.term = term
        self.key = term.console.getkey
        self.display = term.console.write_bytes
        self.tail = b""
        self.pending = False
        self.read_path = None

    def receive(self, data):
        self.tail = (self.tail + data)[-len(PROMPT):]
        self.display(data)

    def getkey(self):
        key = self.key()
        self.pending = key not in ("\r", "\n")
        self.tail = b""
        return key

    def _take_prompt(self):
        # The single-threaded editor may have been compiling while a task
        # printed an event. Finish receiving any partial redraw first.
        port = self.term.serial
        count = port.in_waiting
        if count:
            self.receive(port.read(count))
        deadline = time.monotonic() + 2.0
        while self.tail != PROMPT and time.monotonic() < deadline:
            self.receive(port.read(1))
        if self.tail != PROMPT:
            raise OSError("Shell is no longer at an empty prompt")
        self.tail = b""

    def prepare(self, source):
        """Prepare a PC command in the single-reader editor without a nested prompt."""
        console = self.term.console
        try:
            self._take_prompt()
            name = prepare_program(self.term.serial, source, notify=console.write_bytes)
            self.tail = PROMPT
            return name
        except (RuntimeError, ValueError, ImportError) as err:
            self.tail = PROMPT  # local error after the slots response
            console.write(f"{err}\r\n")
        except OSError as err:
            console.write(f"{err}. Wait for the Shell prompt before retrying.\r\n")

    def upload(self, *, threaded=True, path=None, full=False):
        term = self.term
        try:
            if path is None:
                if self.read_path is not None:
                    path = self.read_path()
                else:
                    with term.console:
                        path = input("\nLocal .c or .app path (Enter to cancel): ").strip()
                if not path:
                    self.display(PROMPT)
                    return
            if len(path) >= 2 and path[0] in ("'", '"') and path[-1] == path[0]:
                path = path[1:-1]
            item = manual_input(path, full)
        except (OSError, RuntimeError, ValueError, ImportError, EOFError) as err:
            term.console.write(f"\r\nLocal file error: {err}\r\n")
            self.display(PROMPT)
            return

        # One reader owns the complete bank query, build and transfer.
        if threaded:
            term._stop_reader()
        try:
            if threaded:
                if self.tail != PROMPT:
                    raise OSError("Shell is no longer at an empty prompt")
                self.tail = b""
            else:
                self._take_prompt()
            name = manual_upload(term.serial, item, notify=term.console.write_bytes)
            term.console.write(f"APP OK. Enter 'run {name}' to start.\r\n")
            self.receive(PROMPT)
            return name
        except (RuntimeError, ValueError, ImportError) as err:
            term.console.write(f"{err}\r\n")
            self.receive(PROMPT)
        except OSError as err:
            term.console.write(f"\r\n{err}. Wait for the Shell prompt before retrying.\r\n")
        finally:
            if threaded and term.alive:
                term._start_reader()


def terminal(port, *, raw=False):
    from serial.tools.miniterm import Miniterm

    print("Terminal connected. Type exit at the tinyos > prompt to disconnect "
          "(Ctrl+] also works in Boot/Rider). At an empty prompt, 'load [--full] <path>' "
          "uploads a local .c or .app file; Ctrl+L clears the screen.",
          file=sys.stderr, flush=True)
    term = Miniterm(port, echo=False, eol="lf")
    term.raw = True
    term.set_tx_encoding("utf-8")
    keys = AppKeys(term)
    if not raw:
        if __package__:
            from .shell_terminal import interact
        else:
            from shell_terminal import interact
        print("At tinyos > use ls to list programs or ls -l for status. Try prime 100000 & or time fib 30. "
              "Use arrows, Tab, Ctrl+R or help keys.", file=sys.stderr, flush=True)
        return interact(term, keys, _write_all)
    term.console.getkey = keys.getkey
    term.console.write_bytes = keys.receive
    try:
        term.start()
        term.join()
    finally:
        term.stop()
        term.console.cleanup()


def resolve_port(port):
    if port != "auto":
        return port
    from serial.tools.list_ports import comports
    # Only choose an unambiguous FT2232H UART, never a random Bluetooth COM.
    choices = [p.device for p in comports() if (p.vid, p.pid) == (0x0403, 0x6010)]
    if len(choices) != 1:
        raise ValueError("Select a serial port explicitly. FT2232H candidates: " + str(choices))
    return choices[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("elf", nargs="?", type=Path, help="build/system/tinyos.elf")
    parser.add_argument("--port", required=True, help="COM5, /dev/ttyUSB1 or auto (single FT2232H port)")
    parser.add_argument("--led-test", action="store_true", help="send the A55A LED test instead")
    parser.add_argument("--attach", action="store_true", help="open an already-running Shell without sending a frame")
    parser.add_argument("--load", type=Path, metavar="FILE",
                        help="load .c or .app at an empty running TinyOS prompt, then disconnect")
    parser.add_argument("--full", action="store_true", help="use with --load to replace all idle images")
    parser.add_argument("--no-terminal", action="store_true", help="exit immediately after ACK")
    parser.add_argument("--raw", action="store_true", help="use original miniterm without the line editor")
    args = parser.parse_args()
    if args.full and not args.load:
        parser.error("--full requires --load FILE")
    if sum((args.led_test, args.attach, bool(args.elf), bool(args.load))) != 1 or (args.attach and args.no_terminal):
        parser.error("choose an ELF file, --led-test, --load FILE or --attach (terminal required)")
    try:
        import serial
        args.port = resolve_port(args.port)
        if args.load:
            item = manual_input(args.load, args.full)
            print(f"Expecting an empty TinyOS prompt on {args.port}.",
                  file=sys.stderr, flush=True)
        elif not args.attach:
            frame = led_test_frame() if args.led_test else frame_from_elf(args.elf.read_bytes())
            print(f"{frame[:4].decode('ascii')} {len(frame)} bytes CRC32={int.from_bytes(frame[-4:], 'little'):08X}"
                  f"  Waiting for READY on {args.port}", file=sys.stderr, flush=True)
        with serial.Serial(args.port, 115200, bytesize=8, parity="N", stopbits=1,
                           xonxoff=False, rtscts=False, dsrdtr=False, exclusive=True,
                           timeout=0.05, write_timeout=5) as port:
            if args.attach:
                print(f"Attached to {args.port}. Press Enter at the Shell for a prompt.", file=sys.stderr)
                return terminal(port, raw=args.raw)
            if args.load:
                name = manual_upload(port, item)
                print(f"APP OK. Reattach and enter 'run {name}' to start.")
                return
            attempts = download(port, frame)
            print(f"ACK after {attempts} attempt(s)", file=sys.stderr, flush=True)
            if args.led_test:
                print("Expected LED: A55A. Press BTNC for the next download.", file=sys.stderr)
            elif not args.no_terminal:
                terminal(port, raw=args.raw)
    except ImportError:
        parser.exit(1, "Install pySerial first: python3 -m pip install pyserial\n")
    except (OSError, RuntimeError, ValueError) as err:
        parser.exit(1, f"{err}\n")
    except KeyboardInterrupt:
        parser.exit(130, "Download interrupted\n")


if __name__ == "__main__":
    main()
