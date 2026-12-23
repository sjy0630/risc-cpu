"""Download an RV01 image over UART, then reuse the same port as a terminal."""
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
HEADER = struct.pack("<4sII", b"RV01", 8192, 8192)


def frame_from_images(rom, ram):
    """The lower half of DMEM belongs to Boot. Never send it to the board."""
    if len(rom) != 8192 or len(ram) != 16384:
        raise ValueError("expected 8 KiB IMEM and 16 KiB DMEM")
    body = HEADER + rom + ram[0x2000:0x4000]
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
    if len(frame) != 16400 or not frame.startswith(HEADER) or \
            zlib.crc32(frame[:-4]) != int.from_bytes(frame[-4:], "little"):
        raise ValueError("invalid RV01 frame")
    for attempt in (1, 2, 3):
        wait_ready(port, ready_timeout)
        sent = 0
        while sent < len(frame):
            count = port.write(frame[sent:])
            if not count:
                raise TimeoutError("UART write stalled")
            sent += count
        port.flush()
        if read_reply(port, reply_timeout) == ACK:
            return attempt
    raise OSError("Boot rejected all three attempts (NAK)")


def terminal(port):
    from serial.tools.miniterm import Miniterm

    print("Terminal connected. Ctrl+] to exit.", file=sys.stderr, flush=True)
    term = Miniterm(port, echo=False, eol="lf")
    term.raw = True
    term.set_tx_encoding("utf-8")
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
    parser.add_argument("--no-terminal", action="store_true", help="exit immediately after ACK")
    args = parser.parse_args()
    if sum((args.led_test, args.attach, bool(args.elf))) != 1 or (args.attach and args.no_terminal):
        parser.error("choose an ELF file, --led-test or --attach (terminal required)")
    try:
        import serial
        args.port = resolve_port(args.port)
        if not args.attach:
            frame = led_test_frame() if args.led_test else frame_from_elf(args.elf.read_bytes())
            print(f"RV01 {len(frame)} bytes CRC32={int.from_bytes(frame[-4:], 'little'):08X}"
                  f"  Waiting for READY on {args.port}", file=sys.stderr, flush=True)
        with serial.Serial(args.port, 115200, bytesize=8, parity="N", stopbits=1,
                           xonxoff=False, rtscts=False, dsrdtr=False, exclusive=True,
                           timeout=0.05, write_timeout=5) as port:
            if args.attach:
                print(f"Attached to {args.port}. Press Enter at the Shell for a prompt.", file=sys.stderr)
                return terminal(port)
            attempts = download(port, frame)
            print(f"ACK after {attempts} attempt(s)", file=sys.stderr, flush=True)
            if args.led_test:
                print("Expected LED: A55A. Press BTNC for the next download.", file=sys.stderr)
            elif not args.no_terminal:
                terminal(port)
    except ImportError:
        parser.exit(1, "Install pySerial first: python3 -m pip install pyserial\n")
    except (OSError, ValueError) as err:
        parser.exit(1, f"{err}\n")
    except KeyboardInterrupt:
        parser.exit(130, "Download interrupted\n")


if __name__ == "__main__":
    main()
