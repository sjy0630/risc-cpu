"""Basys3 test from Boot READY. Leave the OS, blink, sort and a runnable sum."""
import argparse
import re
import struct
import sys
import time
import zlib

from build_program import ROOT
from download import APP_HEADER, APP_READY, PROMPT, download, frame_from_elf, load_app, read_app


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

    def upload(name, frame):
        load_app(port, frame)
        print(f"{name}: APP OK, {len(frame)} bytes, CRC32={APP_HEADER.unpack_from(frame)[3]:08X}",
              flush=True)

    def result(value):
        command("run app", b"PID 3\r\n")
        require(f"[PID 3] app = {value}\r\n".encode() in expect(), "wrong result")

    def runs(data, name):
        row = re.search(rb"\d " + name + rb" \w+ (\d+) ", data)
        require(row, f"missing {name!r}")
        return int(row[1])

    require(firmware.startswith(b"RV02"), "need the Live OS")
    print(f"RV02 ACK after {download(port, firmware)} attempt(s), "
          f"CRC32={int.from_bytes(firmware[-4:], 'little'):08X}", flush=True)
    require(b"TinyOS Live" in expect(), "wrong OS")
    command("run blink", b"PID 1")
    command("run sort", b"PID 2")
    start = command("ps", b"2 sort ")
    command("run app", b"EINVAL")
    # This is the same host-side compilation path used by Ctrl+L.
    examples = ROOT / "software/live"
    total = read_app(examples / "sum.c")
    upload("sum.c", total)
    result(55)
    result(55)
    upload("state.c", read_app(examples / "state.c"))
    result(42)
    result(42)

    # Deliberately bypass the normal sender's CRC check to test the FPGA.
    bad = bytearray(total)
    bad[12] ^= 1
    write(b"load\r")
    expect(APP_READY)
    write(bad)
    require(b"EIO" in expect(), "bad CRC accepted")
    command("run app", b"EINVAL")
    # No payload: the loader must time out and return to a working shell.
    write(b"load\r")
    expect(APP_READY)
    require(b"EIO" in expect(), "no timeout")
    command("fib 30", b"832040")
    upload("wait.c", read_app(examples / "wait.c"))
    command("run app", b"PID 3")
    first = command("ps", b"3 app ")
    command("load", b"EBUSY")
    command("run app", b"EBUSY")
    command("matmul", b"19 22\r\n43 50")
    time.sleep(0.57)
    second = command("ps", b"3 app ")
    for name in (b"blink", b"sort", b"app"):
        require(runs(second, name) > runs(first, name), f"{name!r} stalled")
    command("kill 3", b"\r\nOK\r\n")
    require(b"3 app " not in command("ps", b"2 sort "), "app survived kill")
    # Max-sized, valid image stresses continuous RX with two periodic tasks.
    size = APP_HEADER.unpack_from(total)[1]
    payload = total[16:16+size] + struct.pack("<I", 0x00100073) * ((4096-size)//4) + bytes(2048)
    upload("full slot", APP_HEADER.pack(b"AP01", 4096, 2048, zlib.crc32(payload)) + payload)
    result(55)
    upload("triangular.c", read_app(examples / "triangular.c"))
    sw = re.search(rb"0x([0-9A-F]{4})", command("sw", b"0x"))
    require(sw, "missing switches")
    n = int(sw[1], 16) & 255
    result(n * (n + 1) // 2)
    upload("sum.c", total)
    result(55)
    final = command("ps", b"2 sort ")
    require(b"3 app " not in final, "finished app still present")
    for name in (b"blink", b"sort"):
        require(runs(final, name) > runs(start, name), "background task restarted")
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
