"""Verilator: test the production firmware through the UART pins at 115200."""
import argparse
import subprocess
import sys

from build_system import ROOT
from download import frame_from_elf, led_test_frame, parse_app


def build_live_app(out, name, *, legacy=False):
    path = out / ("legacy.app" if legacy else f"{name}.app")
    cmd = [sys.executable, "scripts/build_app.py", f"software/programs/{name}.c",
           "--out", str(path)]
    if legacy:
        cmd.append("--ap01")
    subprocess.run(cmd, cwd=ROOT, check=True, timeout=90)
    image = parse_app(path.read_bytes())
    if (image.magic != (b"AP01" if legacy else b"AP02") or
            image.name != ("app" if legacy else name) or
            image.devices != (3 if name == "dice" else 0)):
        raise SystemExit(f"unexpected live metadata in {path}")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--bad-crc", action="store_true", help="send a corrupt frame before retry")
    ap.add_argument("--wave", action="store_true", help="capture boot handoff and first two traps")
    ap.add_argument("--live-only", action="store_true", help="boot TinyOS and test live loading only")
    opts = ap.parse_args()
    out = ROOT / "build/uart-check"
    out.mkdir(parents=True, exist_ok=True)
    for path in ["boot/boot_rom.hex", "boot/boot_dmem.hex", "system/tinyos.elf"]:
        if not (ROOT / "build" / path).is_file():
            ap.error("run python3 scripts/build_system.py first")
    frame = frame_from_elf((ROOT / "build/system/tinyos.elf").read_bytes())
    (out / "system.bin").write_bytes(frame)
    (out / "led.bin").write_bytes(led_test_frame())
    for name in ("sum", "wait", "state", "dice"):
        build_live_app(out, name)
    build_live_app(out, "sum", legacy=True)
    for name, slot in (("matmul", 0), ("sort", 1), ("fib", 2), ("prime", 2),
                       ("probe", 0), ("hold", 1)):
        src = ("tests/system/probe.c" if name == "probe" else "software/programs/wait.c"
               if name == "hold" else f"software/programs/{name}.c")
        path = out / f"{name}.app"
        subprocess.run([sys.executable, "scripts/build_app.py", src, "--slot", str(slot),
                        "--name", name, "--out", str(path)], cwd=ROOT, check=True, timeout=90)
        packet = parse_app(path.read_bytes())
        if packet.slot != slot or packet.name != name or packet.magic != b"AP03":
            raise SystemExit(f"wrong bank in {path}")
    top = ROOT / "tests/system/uart_system.v"
    cmd = ["verilator", "--cc", "--exe", "--build", "-j", "4", "-O3",
           "-Wno-fatal", "--timescale", "1ps/1ps", "--top-module", "uart_system",
           "-Irtl/include", "--Mdir", str(out)]
    if opts.wave:
        cmd += ["--trace"]
    sources = [*sorted((ROOT / "rtl").rglob("*.v")), top, top.with_suffix(".cpp")]
    subprocess.run(cmd + list(map(str, sources)), cwd=ROOT, check=True, timeout=300)
    exe = [str(out / "Vuart_system")]
    if opts.bad_crc:
        exe.append("--bad-crc")
    if opts.live_only:
        exe.append("--live-only")
    result = subprocess.run(exe, cwd=ROOT, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=900)
    print(result.stdout, end="")
    (out / "system.log").write_text(result.stdout, encoding="utf-8")
    if result.returncode or "PASS UART system" not in result.stdout:
        raise SystemExit("UART system test failed")


if __name__ == "__main__":
    main()
