"""Live Basys3 acceptance test. Use only with this project's UART Boot bitstream."""
import argparse
from pathlib import Path
import re
import sys
import time

from download import download, load_app, read_reply, wait_ready, NAK, frame_from_elf

PROMPT = b"tinyos > "


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def read_tasks(output, names, modern):
    """Read a ps snapshot. Column widths may change as the counters grow."""
    require(re.search(rb"(?m)^ *PID +NAME +STATE +RUNS +YIELDS *\r?$", output),
            "bad ps header")
    rows = re.findall(rb"(?m)^ *([0-3]) +(\w+) +(\w+) +(\d+) +(\d+) *\r?$", output)
    require([(int(pid), name) for pid, name, *_ in rows] == list(enumerate(names)),
            f"unexpected task rows: {rows!r}")
    require(rows[0][2] == b"RUNNING", "shell not running")
    if modern:
        require(f"{len(names)}/4 used".encode() in output, "wrong slot count")
    return {name: int(runs) for _, name, _, runs, _ in rows}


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

    def stage(name, slot):
        from compile_local import compile_cached
        load_app(port, compile_cached(Path(__file__).resolve().parents[1] /
                                      "software/programs" / f"{name}.c", slot))

    def load():
        attempts = download(port, frame)
        log(f"ACK attempts={attempts} crc32={int.from_bytes(frame[-4:], 'little'):08X}")
        banner = expect()
        require(b"TinyOS" in banner, "missing system banner")
        return b"TinyOS Live v1." in banner

    def tasks(*names):
        return read_tasks(command(b"ps", b"PID"), (b"shell", *names), modern)

    def launch():
        command(b"run blink", b"PID 1\r\n")
        command(b"run " + display, b"PID 2\r\n")
        return tasks(b"blink", display)

    # Raw writes are intentional here. The production sender rejects corrupt frames.
    bad = bytearray(frame)
    bad[8204] ^= 1
    for name, payload in (("bad magic", b"X"), ("bad length", b"RV01\x01"),
                          ("partial frame", frame[:32]), ("bad CRC", bad)):
        wait_ready(port, 6)
        send(payload)
        require(read_reply(port, 4) == NAK, name + ": missing NAK")
        log(f"NAK {name}")
    # Keep the original course image testable via the optional ELF argument.
    modern = load()
    banked = False
    display = b"sort"
    if modern:
        version = command(b"version", b"TinyOS Live v1.")
        banked = b"Live v1.4" in version or b"Live v1.5" in version
        current = banked or b"Live v1.3" in version
        if banked:
            command(b"slots", b"SLOTS 7")
            command(b"fib 30", b"EINVAL")
            stage("matmul", 0)
            stage("fib", 1)
            stage("prime", 2)
        if current:
            display = b"swsort"
            for line in (b"time matmul", b"time matmul 1234 5678", b"time matmul 2 1234 5678"):
                out = command(line, b"\r\n19 22\r\n43 50\r\n")
                times = re.search(rb"Compute: (\d+) cycles\r\nTime (\d+) cycles \((\d+) us\)", out)
                require(times and 0 < int(times[1]) < int(times[2])
                        and int(times[2]) // 50 == int(times[3]), "invalid matrix timing")
        if current or b"Live v1.2" in version:
            label = b"Compute: " if current else b"Cycles: "
            command(b"matmul 2 3 2 1,-2,3,4,5,6 7,8,9,10,11,12",
                    b"\r\n22 24\r\n139 154\r\n" + label)
            command(b"time matmul 1 2 1 1,-2 3,4", b"\r\n-5\r\n" + label)
            command(b"matmul 1 2 1 1,-2 3,4", b"\r\n-5\r\n")
            command(b"matmul 1 -2147483648 -1", b"\r\n-2147483648\r\n")
            command(b"matmul 1 2 1 2147483647,1 1,1", b"\r\n-2147483648\r\n")
            command(b"matmul 2 3 2 1234 5678", b"EINVAL")
            command(b"fib 30".ljust(255), b"\r\n832040\r\n")
        command(b"help", b"appinfo")
        if banked:
            command(b"help slots", b"slots")
            require(b"restart" in command(b"restatr", b"EINVAL"), "missing spelling hint")
        else:
            require(b"1000000" in command(b"help prime", b"run prime"), "prime limits")
            require(b"matmul" in command(b"matmull", b"EINVAL").split(b"EINVAL", 1)[1],
                    "missing spelling suggestion")
            require(b"run prime 1000000" in command(b"prime 1000000", b"EINVAL"),
                    "missing background suggestion")
        command(b"echo hello TinyOS", b"\r\nhello TinyOS\r\n")
        timed = command(b"time fib 30", b"\r\n832040\r\n")
        elapsed = re.search(rb"Time (\d+) cycles \((\d+) us\)\r\n", timed)
        require(elapsed and int(elapsed[1]) > 0 and int(elapsed[1]) // 50 == int(elapsed[2]),
                "wrong 50 MHz time conversion")
        require(re.search(rb"Uptime \d+ s\r\n", command(b"uptime", b"Uptime ")), "uptime")
        command(b"kill shell", b"EPERM")
    else:
        command(b"help", b"run blink|sort")
    require(re.search(rb"50 *MHz", command(b"infz\x08o", b"MHz")), "CPU frequency")
    command(b"sw", b"0x")
    command(b"led 0x1234", b"\r\nOK\r\n")
    command(b"info", b"LED=0x1234")
    command(b"led 0x10000", b"EINVAL")
    command(b"run blink extra", b"EINVAL")
    command(b"run blink".ljust(256), b"EINVAL")
    command(b"unknown", b"EINVAL")
    for expr, answer in (
        (b"fib 0", b"0"), (b"fib 30", b"832040"), (b"fib 47", b"2971215073"),
        (b"prime 1", b"0"), (b"prime 2", b"1"), (b"prime 1000", b"168"),
        (b"prime 10000", b"1229"), (b"sort 9 3 7 1", b"1 3 7 9"),
        (b"matmul", b"19 22\r\n43 50"), (b"matmul 1001 9876", b"9 8\r\n7 6"),
    ):
        if banked and expr.startswith(b"sort "):
            stage("sort", 1)
            command(b"sort 17 -3 0", b"\r\n-3 0 17\r\n")
        command(expr, b"\r\n" + answer + b"\r\n")
    if banked:
        stage("sum", 1)
        command(b"sum 100", b"\r\n5050\r\n")
        stage("arithmetic", 1)
        command(b"arithmetic 17 4", b"product = 68\r\nquotient = 4\r\nremainder = 1\r\ntotal = 73\r\n")
        command(b"arithmetic 17 0", b"EINVAL")
        stage("fib", 1)
    for expr in (b"fib 48", b"fib -1", b"prime 10001", b"run prime 1000001",
                 b"run prime 1 2", b"run prime 99999999999999999", b"sort 1 2 3",
                 b"matmul 1234 56x8", b"matmul 0 1234"):
        if banked:
            if expr == b"prime 10001":
                command(expr, b"1229")
                continue
            if expr.startswith(b"sort "):
                stage("sort", 1)
                expr = b"sort 1 2 x"
            expr = expr.removeprefix(b"run ")
        command(expr, b"EINVAL")
    if banked:
        stage("fib", 1)
    first = launch()
    command(b"run rider", b"EBUSY")
    command(b"run prime 1000000", b"PID 3\r\n")
    tasks(b"blink", display, b"prime")
    command(b"run prime", b"EBUSY")
    command(b"kill 3", b"\r\nOK\r\n")
    command(b"kill 3", b"ESRCH")
    command(b"run blink", b"EBUSY")
    busy = command(b"led 0x1234", b"EBUSY")
    if modern:
        require(b"blink" in busy and b"kill 1" in busy, "missing LED recovery hint")
        gpio = command(b"gpio", b"LED: blink (PID 1)")
        require(b"SEG: " + display + b" (PID 2)" in gpio, "missing SEG owner")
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
    second = tasks(b"blink", display)
    for task in (b"blink", display):
        require(second[task] > first[task], f"{task!r} made no progress")
    if modern:
        command(b"restart blink", b"PID 1\r\n")
        tasks(b"blink", display)
        command(b"kill blink", b"\r\nOK\r\n")
        command(b"kill 1", b"ESRCH")
        command(b"gpio", b"SEG: " + display + b" (PID 2)")
        command(b"run blink", b"PID 1\r\n")
    command(b"kill 1", b"\r\nOK\r\n")
    command(b"kill 1", b"ESRCH")
    command(b"run blink", b"PID 1")
    for pid in (b"1", b"2"):
        command(b"kill " + pid, b"\r\nOK\r\n")
    tasks()
    command(b"info", b"LED=0x0000 SEG=0x0000")
    command(b"run rider", b"PID 1\r\n")
    command(b"run blink", b"EBUSY")
    command(b"run sort", b"EBUSY")
    command(b"led 0x1234", b"EBUSY")
    command(b"info", b"SEG=0xCAFE")
    command(b"prime 30000 &" if banked else b"run prime 30000", b"PID 2\r\n")
    command(b"bench switch", b"EBUSY")
    command(b"fib 30", b"832040\r\n")
    # Completion must wake a blocked reader and restore its unfinished line.
    send(b"fi")
    notice = expect(PROMPT + b"fi", timeout=10)
    if banked:
        require(b"fi\r\n[PID 2] prime: 3245\r\n" in notice, "result or redraw")
        require(b"[PID 2] prime exit 0\r\n" in expect(PROMPT + b"fi"), "completion or redraw")
    else:
        require(b"fi\r\n[PID 2] prime 30000 exit 3245\r\n" in notice, "completion or redraw")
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
    require(load() == modern, "unexpected OS version after reboot")
    tasks()
    if demo:
        launch()
    else:
        send(b"reboot\r")
        expect(b"READY\r\n")
    log("PASS UART board acceptance")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--port", required=True)
    ap.add_argument("--demo", action="store_true", help="leave blink and the switch sorter running")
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
