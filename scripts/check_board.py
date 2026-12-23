"""Live Basys3 acceptance test. Use only with this project's UART Boot bitstream."""
import argparse
from pathlib import Path
import re
import sys
import time

from download import download, read_reply, wait_ready, NAK, frame_from_elf

PROMPT = b"tinyos > "


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def run(port, frame, demo):
    start = time.monotonic()

    def log(msg):
        print(f"[{time.monotonic()-start:7.3f}] {msg}", flush=True)

    def send(cmd):
        require(port.write(cmd) == len(cmd), "short UART write")
        port.flush()

    def expect(marker=PROMPT, timeout=5):
        deadline = time.monotonic() + timeout
        data = bytearray()
        while time.monotonic() < deadline:
            b = port.read(1)
            if b:
                data.extend(b)
                if data.endswith(marker):
                    log(data.decode("ascii", "backslashreplace").rstrip().replace("\r", ""))
                    return bytes(data)
        raise TimeoutError(f"missing {marker!r}, RX={data[-320:]!r}")

    def command(line, match):
        send(line + b"\r\n")
        out = expect()
        require(match in out, f"{line!r}: expected {match!r}")
        return out

    def load():
        attempts = download(port, frame)
        log(f"ACK attempts={attempts} crc32={int.from_bytes(frame[-4:], 'little'):08X}")
        require(b"TinyOS" in expect(), "missing system banner")

    def launch():
        command(b"run blink", b"PID 1\r\n")
        command(b"run sort", b"PID 2\r\n")
        s = command(b"ps", b"0 shell RUNNING")
        for row in (b"1 blink ", b"2 sort "):
            require(row in s, f"missing {row!r}")
        return s

    # Raw writes are intentional here. The production sender rejects corrupt frames.
    bad = bytearray(frame)
    bad[8204] ^= 1
    for name, payload in (("bad magic", b"X"), ("bad length", b"RV01\x01"),
                          ("partial frame", frame[:32]), ("bad CRC", bad)):
        wait_ready(port, 6)
        send(payload)
        require(read_reply(port, 4) == NAK, name + ": missing NAK")
        log(f"NAK {name}")
    load()
    command(b"help", b"run blink|sort")
    command(b"infz\x08o", b"50MHz")
    command(b"sw", b"0x")
    command(b"led 0x1234", b"\r\nOK\r\n")
    command(b"info", b"LED=0x1234")
    command(b"led 0x10000", b"EINVAL")
    command(b"run blink extra", b"EINVAL")
    command(b"run blink" + b" " * 55, b"EINVAL")
    command(b"unknown", b"EINVAL")
    for expr, answer in (
        (b"fib 0", b"0"), (b"fib 30", b"832040"), (b"fib 47", b"2971215073"),
        (b"prime 1", b"0"), (b"prime 2", b"1"), (b"prime 1000", b"168"),
        (b"prime 10000", b"1229"), (b"sort 9 3 7 1", b"1 3 7 9"),
        (b"matmul", b"19 22\r\n43 50"), (b"matmul 1001 9876", b"9 8\r\n7 6"),
    ):
        command(expr, b"\r\n" + answer + b"\r\n")
    for expr in (b"fib 48", b"fib -1", b"prime 10001", b"run prime 1000001",
                 b"run prime 1 2", b"run prime 99999999999999999", b"sort 1 2 3",
                 b"matmul 1234 56x8", b"matmul 0 1234"):
        command(expr, b"EINVAL")
    first = launch()
    command(b"run rider", b"EBUSY")
    command(b"run prime 1000000", b"PID 3\r\n")
    full = command(b"ps", b"3 prime ")
    require(b"1 blink " in full and b"2 sort " in full, "not all four slots active")
    command(b"run prime", b"EBUSY")
    command(b"kill 3", b"\r\nOK\r\n")
    command(b"kill 3", b"ESRCH")
    command(b"run blink", b"EBUSY")
    command(b"led 0x1234", b"EBUSY")
    command(b"bench sort", b"EBUSY")
    command(b"kill 0", b"EPERM")
    seen = set()
    for _ in range(6):
        time.sleep(0.20)
        info = command(b"info", b"SEG=0x")
        m = re.search(rb"LED=0x([0-9A-F]{4})", info)
        require(m, "missing LED readback")
        seen.add(m[1])
    require(seen == {b"0000", b"FFFF"}, "LED did not alternate")
    second = command(b"ps", b"1 blink ")
    for task in (b"blink", b"sort"):
        def runs(snapshot):
            m = re.search(rb"\d " + task + rb" \w+ (\d+) ", snapshot)
            require(m, "missing task counters")
            return int(m[1])
        require(runs(second) > runs(first), f"{task!r} made no progress")
    command(b"kill 1", b"\r\nOK\r\n")
    command(b"kill 1", b"ESRCH")
    command(b"run blink", b"PID 1")
    for pid in (b"1", b"2"):
        command(b"kill " + pid, b"\r\nOK\r\n")
    empty = command(b"ps", b"0 shell RUNNING")
    require(b"blink" not in empty and b"sort" not in empty, "leaked task")
    command(b"info", b"LED=0x0000 SEG=0x0000")
    command(b"run rider", b"PID 1\r\n")
    command(b"run blink", b"EBUSY")
    command(b"run sort", b"EBUSY")
    command(b"led 0x1234", b"EBUSY")
    command(b"info", b"SEG=0xCAFE")
    command(b"run prime 30000", b"PID 2\r\n")
    command(b"bench switch", b"EBUSY")
    command(b"fib 30", b"832040\r\n")
    # Completion must wake a blocked reader and restore its unfinished line.
    send(b"fi")
    notice = expect(PROMPT + b"fi", timeout=10)
    require(b"fi\r\n[PID 2] prime 30000 = 3245\r\n" in notice, "completion or redraw")
    command(b"b 30", b"832040\r\n")
    command(b"kill 2", b"ESRCH")
    command(b"kill 1", b"\r\nOK\r\n")
    command(b"info", b"LED=0x0000 SEG=0x0000")
    for test in (b"sort", b"syscall", b"switch", b"memory"):
        k = 128 if test == b"switch" else 64
        out = command(b"bench " + test, f"N=64 K={k}".encode())
        rows = re.findall(rb"(\d+) (\d+) (\d+) OK\r\n", out)
        require(len(rows) == 5 and b"FAIL" not in out, "benchmark failed")
        require(all(int(c) > int(h) and int(i) > 0 for c, i, h in rows),
                "invalid counter deltas")
    send(b"reboot\r")
    expect(b"Rebooting\r\n")
    load()
    require(b"blink" not in command(b"ps", b"0 shell RUNNING"), "stale task after reboot")
    if demo:
        launch()
    else:
        send(b"reboot\r")
        expect(b"READY\r\n")
    log("PASS UART board acceptance")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--port", required=True)
    ap.add_argument("--demo", action="store_true", help="leave blink and sort running")
    ap.add_argument("elf", nargs="?", type=Path, default=Path("build/system/tinyos.elf"))
    args = ap.parse_args()
    import serial
    with serial.Serial(args.port, 115200, timeout=0.05, write_timeout=5, exclusive=True) as port:
        run(port, frame_from_elf(args.elf.read_bytes()), args.demo)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, OSError) as error:
        sys.exit(f"Board check failed: {error}")
