"""Run one or more Verilog testbenches with the Vivado command-line tools."""

import argparse
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build" / "sim"  # BATCH_SIM 的镜像路径相对这里解析


def run(tool, args, log_name):
    exe = shutil.which(tool)
    if not exe:
        raise SystemExit(f"Missing {tool}. Run in a Vivado command shell.")
    log = BUILD / log_name
    with log.open("wb") as out:
        result = subprocess.run([exe, *args], cwd=BUILD, stdout=out,
                                stderr=subprocess.STDOUT, timeout=180)
    if result.returncode:
        raise SystemExit(f"{tool} failed. See {log}")
    return log.read_text(encoding="utf-8", errors="replace")


def main():
    tests = sorted((ROOT / "tb").glob("tb_*.v"))
    names = [path.stem for path in tests]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tests", nargs="*", help="Default: all tb_*.v")
    selected = parser.parse_args().tests or names
    for name in selected:
        if name not in names:
            parser.error(f"Unknown test {name}. Choose from {', '.join(names)}")

    BUILD.mkdir(parents=True, exist_ok=True)
    sources = sorted((ROOT / "rtl").rglob("*.v")) + tests
    run("xvlog", ["-d", "BATCH_SIM", "-i", str(ROOT / "rtl" / "include"),
                  *map(str, sources)], "compile.log")
    failed = []
    for name in selected:
        snapshot = "sim_" + name
        run("xelab", [name, "-mt", "off", "-debug", "typical", "-s", snapshot], name + ".elab.log")
        output = run("xsim", [snapshot, "-R"], name + ".run.log")
        # 部分 TB 在 $finish 前仅打印错误，不能只检查进程退出码。
        passed = "TB PASS" in output and not any(
            word in output for word in ("FAIL", "TIMEOUT", "FATAL", "ERROR:")
        )
        print(name, "PASS" if passed else "FAIL", flush=True)
        if not passed:
            failed.append(name)
    if failed:
        sys.exit(f"Failed: {', '.join(failed)}. See {BUILD}")


if __name__ == "__main__":
    main()
