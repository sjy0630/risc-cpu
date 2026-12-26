"""Build the finite S3-S5 kernel image and run it on the system RTL."""
import argparse
from pathlib import Path
import subprocess

if __package__:
    from .build_system import ROOT, build
else:
    from build_system import ROOT, build


def run(out: Path, cases: list[str]) -> None:
    build(False, out, kernel_test=True)
    cwd = out / "system"
    # This bench preloads the full 16 KiB bank directly, even for RV01.
    path = cwd / "imem.hex"
    words = path.read_text(encoding="ascii").splitlines()
    if len(words) == 2048:
        path.write_text("\n".join(words) + "\n" + "00000013\n" * 2048, encoding="ascii")
    rtl = ROOT / "rtl"
    sources = [*sorted(rtl.rglob("*.v")), ROOT / "tests/system/tb_kernel.v"]
    binary = cwd / "kernel.vvp"
    subprocess.run(["iverilog", "-g2012", "-I", str(rtl / "include"),
                    "-s", "tb_kernel", "-o", str(binary), *map(str, sources)],
                   cwd=cwd, check=True, timeout=90)
    for case in cases:
        result = subprocess.run(["vvp", str(binary), "+" + case], cwd=cwd,
                                text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=180)
        (cwd / (case + ".log")).write_text(result.stdout, encoding="utf-8")
        print(result.stdout, end="")
        if (result.returncode or f"TB PASS {case} " not in result.stdout
                or any(k in result.stdout for k in ("FAIL", "FATAL", "ERROR:", "TIMEOUT"))):
            raise RuntimeError(f"kernel/{case} failed in {cwd}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "build/kernel-check")
    cases = ["tasks", "guard", "frame", "serial"]
    parser.add_argument("--case", action="append", choices=cases, help="default: all cases")
    args = parser.parse_args()
    try:
        run(args.out.resolve(), args.case or cases)
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
