"""Self-checking SoC regression. No generated images under tests/mem."""
import argparse
from collections import Counter
from contextlib import redirect_stderr, redirect_stdout
import json
from pathlib import Path
import random
import shutil
import subprocess
import sys
import traceback

from build_program import BOARD, ROOT, TESTS, build, write_hex, IMEM_SIZE, DMEM_SIZE

REV = "61d7d4863db26c864aeeb84c8381b614b762085e"
OUT = ROOT / "build/isa"
SKIP = {"fence_i": "Zifencei and writable instruction memory required",
        "ma_data": "misaligned accesses stop this CPU; no trap emulation"}
SUITES = {
    "rv32ui": "simple add addi and andi auipc beq bge bgeu blt bltu bne fence fence_i jal jalr lb lbu lh lhu lw ld_st lui ma_data or ori sb sh sw st_ld sll slli slt slti sltiu sltu sra srai srl srli sub xor xori".split(),
    "rv32um": "div divu mul mulh mulhsu mulhu rem remu".split(),
}


def upstream():
    path = OUT / "riscv-tests"
    if not (path / ".git").exists():
        subprocess.run(["git", "init", "-q", str(path)], check=True)
    if subprocess.run(["git", "-C", str(path), "cat-file", "-e", REV],
                      stderr=subprocess.DEVNULL).returncode:
        subprocess.run(["git", "-C", str(path), "fetch", "--depth=1",
                        "https://github.com/riscv-software-src/riscv-tests.git", REV],
                       check=True, timeout=120)
    subprocess.run(["git", "-C", str(path), "checkout", "-q", "--detach", REV], check=True)
    return path / "isa"


def simulator(engine, m, bpu=0):
    rtl = sorted(map(str, (ROOT / "rtl").rglob("*.v")))
    sources = rtl + [str(TESTS / "isa/isa_soc.v")]
    if engine == "xsim":
        dest = OUT / ("xsim_m" if m else "xsim_i")
        if dest.exists():
            shutil.rmtree(dest)
        dest.mkdir(parents=True, exist_ok=True)
        wrapper = dest / "isa_top.v"
        wrapper.write_text(
            "`default_nettype none\n"
            "module isa_top;\n"
            "    isa_soc #(.BPU(%d), .ENABLE_M(%d)) u_isa_soc();\n"
            "endmodule\n"
            "`default_nettype wire\n" % (bpu, 1 if m else 0),
            encoding="ascii")
        for tool in ("xvlog", "xelab", "xsim"):
            if shutil.which(tool) is None:
                raise RuntimeError("Missing %s; run from Vivado's command shell" % tool)
        subprocess.run([shutil.which("xvlog"), "-i", str(ROOT / "rtl" / "include"),
                        str(wrapper)] + sources, cwd=dest, check=True, timeout=600)
        subprocess.run([shutil.which("xelab"), "isa_top", "-debug", "typical", "-s", "isa_top"],
                       cwd=dest, check=True, timeout=900)
        return [shutil.which("xsim"), "isa_top", "-R"], dest
    flags = ["-I" + str(ROOT / "rtl/include"), "-DISA_BPU=%d" % bpu] + (["-DISA_M=1"] if m else [])
    dest = OUT / ("sim_m" if m else "sim_i")
    dest.mkdir(exist_ok=True)
    if engine == "iverilog":
        exe = str(dest / "core.vvp")
        cmd = ["iverilog", "-g2005", "-s", "isa_soc", "-o", exe]
        launch = ["vvp", exe]
    else:
        cmd = ["verilator", "--binary", "--timing", "--trace", "-Wno-fatal",
               "-j", "3", "--top-module", "isa_soc", "--Mdir", str(dest)]
        launch = [str(dest / "Visa_soc")]
    subprocess.run(cmd + flags + sources, check=True, timeout=300)
    return launch, None


def random_program(seed, path):
    """Small register set creates RAW/WAW chains. Compare the complete WB trace."""
    rng = random.Random(seed)
    regs, words, trace = [0] * 8, [], []
    for i in range(256):
        rd, a, b = (rng.randrange(8) for _ in range(3))
        x, y = regs[a], regs[b]
        op = rng.randrange(6)
        if op == 0 or i < 8:
            imm = rng.randrange(-2048, 2048)
            insn = ((imm & 4095) << 20) | (a << 15) | (rd << 7) | 0x13
            result = x + imm
        else:
            f3 = [0, 0, 4, 6, 7, 0][op]
            insn = ((op == 5) << 30) | (b << 20) | (a << 15) | (f3 << 12) | (rd << 7) | 0x33
            result = [0, x + y, x ^ y, x | y, x & y, x - y][op]
        if rd:
            regs[rd] = result & 0xffffffff
            trace.append((4 * i, rd, regs[rd]))
        words.append(insn)
    words += [0x00100513, 0x00100073]  # a0 = 1; ebreak
    trace.append((1024, 10, 1))
    words += [19] * (IMEM_SIZE // 4 - len(words))
    write_hex(path / "imem.hex", b"".join(w.to_bytes(4, "little") for w in words))
    write_hex(path / "dmem.hex", bytes(DMEM_SIZE))
    return trace


def run_case(name, path, launch, isa, wave, program_expected, xsim_dir=None):
    extra, expected, trace = [], 1, None
    if name == "program":
        for image in ("imem.hex", "dmem.hex"):
            shutil.copyfile(BOARD / image, path / image)
        expected = program_expected & 0xffffffff
    elif name.startswith("random-"):
        trace = random_program(int(name.split("-")[1]), path)
        extra.append("+trace_wb")
    elif name in ("smoke", "data", "hazards"):
        src = "c/data.c" if name == "data" else "asm/" + name + ".S"
        build(TESTS / src, path)
        expected = {"smoke": 0x12345684, "data": 42, "hazards": 48}[name]
        if name == "data":
            extra.append("+check_io")
        if name == "smoke":
            extra.append("+smoke")
    else:
        group, test = name.split("-")
        build(isa / group / (test + ".S"), path, m=group == "rv32um", isa=isa)
    (path / "trace.vcd").unlink(missing_ok=True)
    if wave:
        extra.append("+wave")
    if xsim_dir is not None:
        # XSim 的命令行 plusarg 在 2019.1 下不可靠；改由同名文件触发。
        for image in ("imem.hex", "dmem.hex"):
            shutil.copyfile(path / image, xsim_dir / image)
        (xsim_dir / "expected.hex").write_text("%08x\n" % expected, encoding="ascii")
        for flag in ("smoke.flag", "check_io.flag", "wave.flag", "trace_wb.flag"):
            (xsim_dir / flag).unlink(missing_ok=True)
        for marker in extra:
            if marker in ("+smoke", "+check_io", "+wave", "+trace_wb"):
                (xsim_dir / (marker[1:] + ".flag")).write_text("1\n", encoding="ascii")
        (xsim_dir / "trace.vcd").unlink(missing_ok=True)
        proc = subprocess.run(launch, cwd=xsim_dir, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, timeout=30)
        if wave and (xsim_dir / "trace.vcd").exists():
            shutil.copyfile(xsim_dir / "trace.vcd", path / "trace.vcd")
    else:
        proc = subprocess.run(launch + ["+expected=%08x" % expected] + extra,
                              cwd=path, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, timeout=30)
    print(proc.stdout)
    if "TB TIMEOUT" in proc.stdout:
        return "TIMEOUT"
    if proc.returncode or "TB PASS" not in proc.stdout or any(
            marker in proc.stdout for marker in ("FAIL", "ERROR:", "FATAL:", "%Error")):
        return "FAIL"
    if trace is not None:
        actual = [tuple(int(x, 16) for x in line.split()[1:])
                  for line in proc.stdout.splitlines() if line.startswith("WB ")]
        if trace != actual:
            print("expected WB", trace)
            return "FAIL"
    return "PASS"


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--sim", choices=("iverilog", "verilator", "xsim"), default="iverilog")
    group = p.add_mutually_exclusive_group()
    group.add_argument("--program-expected", type=lambda v: int(v, 0),
                       help="run build/program and check a0 at EBREAK")
    group.add_argument("--suite", choices=["all", "local", "random", *SUITES], default="all")
    p.add_argument("--upstream", type=Path, help="existing riscv-tests checkout")
    p.add_argument("--wave", action="store_true")
    p.add_argument("--bpu", type=int, choices=(0, 1, 2), default=0,
                   help="branch predictor: 0 static, 1 BTB+1-bit BHT, 2 BTB+2-bit BHT")
    args = p.parse_args()
    if args.sim == "xsim":
        missing = [t for t in ("xvlog", "xelab", "xsim") if shutil.which(t) is None]
        if missing:
            raise SystemExit("Missing %s. Start Vivado 2019.1's command shell or add its "
                             "bin directory to PATH." % ", ".join(missing))
    if args.program_expected is not None:
        args.suite = "program"
    OUT.mkdir(parents=True, exist_ok=True)
    report = OUT / "results.json"
    report.write_text("[]\n")
    names = ["program"] if args.suite == "program" else []
    if args.suite in ("all", "local"):
        names.extend(["smoke", "data", "hazards"])
    if args.suite in ("all", "local", "random"):
        names.extend("random-%d" % i for i in range(8))
    isa = None
    for group in SUITES:
        if args.suite in ("all", group):
            if isa is None:
                isa = args.upstream.resolve() / "isa" if args.upstream else upstream()
                print("ISA source:", args.upstream or REV)
            names.extend(group + "-" + n for n in SUITES[group])
    sims, results = {}, []
    for name in names:
        reason = SKIP.get(name.partition("-")[2])
        path = OUT / name
        path.mkdir(exist_ok=True)
        status = "SKIP"
        if not reason:
            m = name.startswith("rv32um-")
            if m not in sims:
                sims[m] = simulator(args.sim, m, args.bpu)
            launch, xsim_dir = sims[m]
            with (path / "run.log").open("w") as log, redirect_stdout(log), redirect_stderr(log):
                try:
                    status = run_case(name, path, launch, isa, args.wave, args.program_expected,
                                      xsim_dir=xsim_dir)
                except subprocess.TimeoutExpired:
                    traceback.print_exc()
                    status = "TIMEOUT"
                except subprocess.CalledProcessError as err:
                    print(err.stderr)
                    traceback.print_exc()
                    status = "FAIL"
                except (OSError, RuntimeError, ValueError):
                    traceback.print_exc()
                    status = "FAIL"
            if status != "PASS":
                print((path / "run.log").read_text()[-1200:])
        print(status, name, reason or "", flush=True)
        results.append(dict(test=name, status=status, reason=reason))
        report.write_text(json.dumps(results, indent=2) + "\n")
    counts = Counter(row["status"] for row in results)
    print(dict(counts))
    return int(bool(counts["FAIL"] or counts["TIMEOUT"] or not counts["PASS"]))


if __name__ == "__main__":
    sys.exit(main())
