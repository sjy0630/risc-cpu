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


def select_tests(tests):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tests", nargs="*", help="Test or group names (default: all)")
    parser.add_argument("--list", action="store_true", help="List selected tests without running")
    args = parser.parse_args()

    if not tests:
        parser.error("No tb_*.v files found under tb/")
    by_name = {}
    groups = {}
    for path in tests:
        name = path.stem
        if name in by_name:
            parser.error(f"Duplicate test name: {by_name[name]} and {path}")
        by_name[name] = path
        group = path.parent.relative_to(ROOT / "tb").as_posix()
        groups.setdefault(group, []).append(name)

    # 同一测试台可能同时被目录名和模块名选中，只运行一次。
    selected = []
    for key in args.tests or by_name:
        if key in by_name:
            selected.append(key)
        elif key in groups:
            selected.extend(groups[key])
        else:
            parser.error(f"Unknown test or group: {key}. Use --list to see available tests.")
    selected = list(dict.fromkeys(selected))
    if args.list:
        for name in selected:
            print(by_name[name].relative_to(ROOT).as_posix())
        sys.exit(0)
    return selected


def main():
    tests = sorted((ROOT / "tb").rglob("tb_*.v"))
    selected = select_tests(tests)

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
