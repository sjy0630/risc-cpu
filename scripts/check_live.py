"""Basys3 test from Boot READY. Leave the OS, blink, swsort and a runnable sum."""
import argparse
import re
import struct
import sys
import time
import zlib

from build_program import ROOT
from check_board import read_tasks
from download import (APP_HEADER, APP_HEADER2, APP_READY, PROMPT, download, frame_from_elf,
                      load_app, parse_app, read_app)


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def run(port, firmware):
    def write(data):
        require(port.write(data) == len(data), "short write")
        port.flush()

    def expect(marker=PROMPT):
        data = bytearray()
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            data.extend(port.read(1))
            if data.endswith(marker):
                print(data.decode("ascii", "backslashreplace").replace("\r", "").rstrip(), flush=True)
                return bytes(data)
        raise TimeoutError(f"missing {marker!r}, received {data[-200:]!r}")

    def command(line, match):
        write(line.encode() + b"\r")
        response = expect()
        require(match in response, f"expected {match!r}")
        return response

    def compile_example(stem):
        frame = read_app(examples / (stem + ".c"))
        image = parse_app(frame)
        require(image.name == stem and image.magic == b"AP02", "wrong app name or version")
        if current:
            return frame
        # Older Live firmware only understands AP01. Its samples need no devices.
        require(not image.devices, "AP01 has no device declaration")
        payload = image.code + image.data
        return APP_HEADER.pack(b"AP01", len(image.code), len(image.data), zlib.crc32(payload)) + payload

    def upload(name, frame):
        nonlocal loaded
        image = parse_app(frame)
        load_app(port, frame)
        loaded = image.name
        print(f"{name}: APP OK, {len(frame)} bytes, CRC32={image.crc:08X}", flush=True)
        if modern:
            info = f"app code={len(image.code)} data={len(image.data)} CRC32=0x{image.crc:08X} ready"
            command("appinfo", (info + (f" name={loaded}" if current else "")).encode())

    def result(value, *, alias=False):
        command("run " + ("app" if alias else loaded), b"PID 3\r\n")
        require(f"[PID 3] {loaded} exit {value}\r\n".encode() in expect(), "wrong result")

    def reject(frame):
        # Bypass host-side validation to exercise the loader's failure paths.
        write(b"load\r")
        expect(APP_READY)
        if frame:
            write(frame)
        require(b"EIO" in expect(), "missing loader error")

    def tasks(*extra):
        names = (b"shell", b"blink", display, *extra)
        return read_tasks(command("ps", b"PID"), names, modern)

    require(firmware.startswith(b"RV02"), "need the Live OS")
    print(f"RV02 ACK after {download(port, firmware)} attempt(s), "
          f"CRC32={int.from_bytes(firmware[-4:], 'little'):08X}", flush=True)
    banner = expect()
    require(b"TinyOS Live" in banner, "wrong OS")
    modern = b"TinyOS Live v1." in banner
    retained = b"TinyOS Live v1.5" in banner
    banked = retained or b"TinyOS Live v1.4" in banner
    current = banked or b"TinyOS Live v1.3" in banner
    display = b"swsort" if current else b"sort"
    loaded = "app"
    command("run blink", b"PID 1")
    command("run sort", b"PID 2")
    start = tasks()
    missing = command("run app", b"EINVAL")
    if modern:
        require(b"load" in missing, "missing upload hint")
        command("appinfo", b"No app")
        apps = command("apps", b"blink")
        require(display in apps and b"rider" in apps and ((b"prime" in apps) != banked),
                "built-ins")
    # This is the same host-side compilation path used by 'load <path>'.
    examples = ROOT / "software/programs"
    total = compile_example("sum")
    upload("sum.c", total)
    result(55)
    result(55, alias=True)
    if b"RV32IM+Zicsr" in banner:
        upload("arithmetic.c", compile_example("arithmetic"))
        result(457122)
    state = compile_example("state")
    upload("state.c", state)
    result(42)
    result(42)

    if current:
        # Even three incoming text bytes are safe: no IMEM word was written.
        reject(b"")
        result(42)
        reject(total[:APP_HEADER2.size + 3])
        result(42)
        wrong_abi = bytearray(total)
        wrong_abi[16] = 2
        reject(wrong_abi)
        result(42)
        # A timeout after code writes must invalidate the overwritten image.
        reject(total[:-4])
        command("appinfo", b"No app")
        upload("state.c", state)
    bad = bytearray(total)
    bad[12] ^= 1
    reject(bad)
    command("run app", b"EINVAL")
    if modern:
        command("appinfo", b"No app")
    if not current:
        reject(b"")
    if banked:
        from download import prepare_program
        prepare_program(port, ROOT / "software/programs/fib.c")
    command("fib 30", b"832040")
    upload("wait.c", compile_example("wait"))
    command("run app", b"PID 3")
    first = tasks(loaded.encode())
    command("load", b"EBUSY")
    command("run app", b"EBUSY")
    if modern:
        command("appinfo", b" PID 3 name=wait\r\n" if current else b" PID 3\r\n")
        if banked:
            command("slots", b"SLOTS 0")
        else:
            require(b"ps" in command("run prime", b"ENOSPC"), "missing full table hint")
    if not banked:
        command("matmul", b"19 22\r\n43 50")
    time.sleep(0.57)
    second = tasks(loaded.encode())
    for name in (b"blink", display, loaded.encode()):
        require(second[name] > first[name], f"{name!r} stalled")
    if current:
        command("restart wait", b"PID 3")
    command("kill wait" if current else "kill 3", b"\r\nOK\r\n")
    tasks()
    if modern:
        command("appinfo", b" ready name=wait\r\n" if current else b" ready\r\n")
    # Max-sized, valid images stress continuous RX with two periodic tasks.
    text = parse_app(total).code
    payload = text + struct.pack("<I", 0x00100073) * ((4096-len(text))//4) + bytes(2048)
    upload("full AP01", APP_HEADER.pack(b"AP01", 4096, 2048, zlib.crc32(payload)) + payload)
    result(55)
    if current:
        # Exercise both the maximum payload and the 13-character name limit.
        meta = struct.pack("<BB14s", 1, 0, b"sum0123456789")
        crc = zlib.crc32(meta + payload)
        upload("full AP02", APP_HEADER2.pack(b"AP02", 4096, 2048, crc, meta) + payload)
        result(55)
    upload("triangular.c", compile_example("triangular"))
    sw = re.search(rb"0x([0-9A-F]{4})", command("sw", b"0x"))
    require(sw, "missing switches")
    n = int(sw[1], 16) & 255
    result(n * (n + 1) // 2)
    final = tasks()
    for name in (b"blink", display):
        require(final[name] > start[name], "background task restarted")
    if current:
        upload("dice.c", compile_example("dice"))
        command("run dice", b"EBUSY")
        command("kill blink", b"\r\nOK\r\n")
        command("run dice", b"EBUSY")
        command("led 0xAAAA", b"\r\nOK\r\n")  # No partial acquisition.
        command("kill swsort", b"\r\nOK\r\n")
        command("run dice", b"PID 1")
        owners = command("gpio", b"LED: dice (PID 1)")
        require(b"SEG: dice (PID 1)" in owners, "missing dice owner")
        command("run blink", b"EBUSY")
        command("run swsort", b"EBUSY")
        command("kill dice", b"\r\nOK\r\n")
        command("gpio", b"LED=0x0000 SEG=0x0000")
        if retained:
            command("unload dice", b"OK")
            for name in ("fib", "wait", "sum"):
                prepare_program(port, examples / (name + ".c"), keep=True)
            command("slots sum", b"BANKS 0 0 1 7")
            command("run wait", b"PID 1")
            command("unload wait", b"EBUSY")
            command("kill wait", b"OK")
            command("unload wait", b"OK")
            command("fib 10", b"55")
            command("sum", b"exit 55")
            command("unload fib", b"OK")
            command("unload sum", b"OK")
            command("slots", b"SLOTS 7")
        if banked:
            prepare_program(port, ROOT / "software/programs/prime.c")
            command("prime 1000000 &", b"PID 1")
            prepare_program(port, ROOT / "software/programs/matmul.c")
            command("time matmul", b"19 22\r\n43 50")
            command("ps", b"prime")
            command("kill prime", b"OK")
        command("run blink", b"PID 1")
        command("run swsort", b"PID 2")
        tasks()
    upload("sum.c", total)
    result(55)
    print("PASS live loading, state, CRC, timeout, four tasks, busy, kill, full slot and switches")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--port", required=True)
    ap.add_argument("--serial-number", help="require a matching USB serial number")
    args = ap.parse_args()
    import serial
    from serial.tools.list_ports import comports
    if args.serial_number:
        devices = [p for p in comports() if p.device == args.port]
        require(len(devices) == 1 and devices[0].serial_number == args.serial_number
                and (devices[0].vid, devices[0].pid) == (0x0403, 0x6010), "wrong board")
    firmware = frame_from_elf((ROOT / "build/system/tinyos.elf").read_bytes())
    with serial.Serial(args.port, 115200, timeout=0.05, write_timeout=5, exclusive=True) as port:
        run(port, firmware)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, ValueError) as exc:
        sys.exit(f"Live board check failed: {exc}")
