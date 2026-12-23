"""Verilator: test the production firmware through the UART pins at 115200."""
import argparse
import subprocess

from build_system import ROOT
from download import frame_from_elf, led_test_frame


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--bad-crc", action="store_true", help="send a corrupt frame before retry")
    ap.add_argument("--wave", action="store_true", help="capture boot handoff and first two traps")
    opts = ap.parse_args()
    out = ROOT / "build/uart-check"
    out.mkdir(parents=True, exist_ok=True)
    for path in ["boot/boot_rom.hex", "boot/boot_dmem.hex", "system/tinyos.elf"]:
        if not (ROOT / "build" / path).is_file():
            ap.error("run python3 scripts/build_system.py first")
    frame = frame_from_elf((ROOT / "build/system/tinyos.elf").read_bytes())
    (out / "system.bin").write_bytes(frame)
    (out / "led.bin").write_bytes(led_test_frame())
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
    result = subprocess.run(exe, cwd=ROOT, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=600)
    print(result.stdout, end="")
    (out / "system.log").write_text(result.stdout, encoding="utf-8")
    if result.returncode or "PASS UART system" not in result.stdout:
        raise SystemExit("UART system test failed")


if __name__ == "__main__":
    main()
