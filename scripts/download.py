"""Boot RV01/RV02 images or upload an AP01 application to a live TinyOS."""
import argparse
from pathlib import Path
import struct
import sys
import time
import zlib

if __package__:
    from .build_system import system_images
else:
    from build_system import system_images


READY = b"READY\r\n"
ACK, NAK = b"\x06", b"\x15"
HEADERS = {8192: struct.pack("<4sII", b"RV01", 8192, 8192),
           16384: struct.pack("<4sII", b"RV02", 16384, 8192)}
HEADER = HEADERS[8192]  # legacy callers
APP_HEADER = struct.Struct("<4sIII")
APP_READY = b"APP READY\r\n"
APP_OK = b"APP OK\r\n"
PROMPT = b"tinyos > "


def validate_app(frame):
    """Validate the complete AP01 packet before entering binary mode."""
    if len(frame) < APP_HEADER.size:
        raise ValueError("truncated AP01 header")
    magic, code, data, crc = APP_HEADER.unpack_from(frame)
    if (magic != b"AP01" or not 4 <= code <= 4096 or code % 4 or data > 2048
            or len(frame) != APP_HEADER.size + code + data):
        raise ValueError("invalid AP01 magic, section sizes or packet length")
    if zlib.crc32(frame[APP_HEADER.size:]) != crc:
        raise ValueError("AP01 payload CRC mismatch")


def read_app(path):
    """Compile on this computer if given C source, otherwise read a packaged app."""
    path = Path(path)
    if path.suffix.lower() == ".c":
        if __package__:
            from .compile_local import compile_source
        else:
            from compile_local import compile_source
        frame = compile_source(path)
    elif path.suffix.lower() == ".app":
        with path.open("rb") as src:
            frame = src.read(APP_HEADER.size + 4096 + 2048 + 1)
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


def _app_reply(port, ready, timeout):
    # Accept only complete protocol lines. A Boot ROM READY, an echoed
    # partial command or an unknown firmware must never trigger a transfer.
    accepted = (APP_READY, b"load\r\n" + APP_READY) if ready else (APP_OK + PROMPT,)
    response = bytearray()
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        response.extend(port.read(1))
        if response in accepted:
            return
        for error in (b"EBUSY", b"EINVAL", b"EIO"):
            if response.endswith(error + b"\r\n"):
                raise OSError("TinyOS load failed: " + error.decode())
        if response.endswith(PROMPT) or len(response) > 512 or response == READY:
            raise OSError(f"unexpected TinyOS load response: {bytes(response[:80])!r}")
    stage = "APP READY" if ready else "APP OK and the Shell prompt"
    raise TimeoutError(f"missing {stage}; no automatic retry")


def load_app(port, frame, *, timeout=4.0):
    """At an empty TinyOS prompt, load one app without running it or rebooting."""
    validate_app(frame)
    _write_all(port, b"load\r")
    _app_reply(port, True, timeout)
    _write_all(port, frame)
    _app_reply(port, False, timeout)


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
    """Intercept Ctrl+L locally, while retaining Miniterm's other key bindings."""

    def __init__(self, term):
        self.term = term
        self.key = term.console.getkey
        self.display = term.console.write_bytes
        self.tail = b""
        self.pending = False

    def receive(self, data):
        self.tail = (self.tail + data)[-len(PROMPT):]
        self.display(data)

    def getkey(self):
        while True:
            key = self.key()
            if key != "\x0c":
                self.pending = key not in ("\r", "\n")
                self.tail = b""
                return key
            if self.pending or self.tail != PROMPT:
                self.term.console.write("\r\nCtrl+L needs an empty tinyos > prompt. "
                                        "Finish the current line first.\r\n")
                continue
            self.upload()

    def upload(self, *, threaded=True):
        term = self.term
        try:
            with term.console:
                path = input("\nLocal .c or .app path (Enter to cancel): ").strip()
            if not path:
                self.display(PROMPT)
                return
            if path[0] in ("'", '"') and path[-1] == path[0]:
                path = path[1:-1]
            frame = read_app(Path(path).expanduser())
        except (OSError, RuntimeError, ValueError, ImportError, EOFError) as err:
            term.console.write(f"\r\nLocal file error: {err}\r\n")
            self.display(PROMPT)
            return

        # The terminal receiver and the uploader must never race for the
        # same bytes. Pause only during the handshake, not during compilation.
        if threaded:
            term._stop_reader()
        try:
            if not threaded:
                # The single-threaded editor was away during compilation.
                # Show any intervening [PID ...] messages before the handshake.
                count = term.serial.in_waiting
                if count:
                    self.receive(term.serial.read(count))
            if self.tail != PROMPT:
                raise OSError("Shell is no longer at an empty prompt")
            self.tail = b""
            load_app(term.serial, frame)
            term.console.write("APP OK. Enter 'run app' to start.\r\n")
            self.receive(PROMPT)
        except OSError as err:
            term.console.write(f"\r\n{err}. Wait for the Shell prompt before retrying.\r\n")
        finally:
            if threaded and term.alive:
                term._start_reader()


def terminal(port, *, raw=False):
    from serial.tools.miniterm import Miniterm

    print("Terminal connected. Ctrl+] to exit. At an empty tinyos > prompt, "
          "Ctrl+L loads a local .c or .app file.", file=sys.stderr, flush=True)
    term = Miniterm(port, echo=False, eol="lf")
    term.raw = True
    term.set_tx_encoding("utf-8")
    keys = AppKeys(term)
    if not raw:
        if __package__:
            from .shell_terminal import interact
        else:
            from shell_terminal import interact
        print("At tinyos > use arrows, Tab, Ctrl+R or help keys.", file=sys.stderr, flush=True)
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
    parser.add_argument("--no-terminal", action="store_true", help="exit immediately after ACK")
    parser.add_argument("--raw", action="store_true", help="use original miniterm without the line editor")
    args = parser.parse_args()
    if sum((args.led_test, args.attach, bool(args.elf), bool(args.load))) != 1 or (args.attach and args.no_terminal):
        parser.error("choose an ELF file, --led-test, --load FILE or --attach (terminal required)")
    try:
        import serial
        args.port = resolve_port(args.port)
        if args.load:
            frame = read_app(args.load)
            print(f"AP01 {len(frame)} bytes. Expecting an empty TinyOS prompt on {args.port}.",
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
                load_app(port, frame)
                print("APP OK. Reattach and enter 'run app' to start.")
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
