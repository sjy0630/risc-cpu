"""Replay the supplementary ISA trace from the lab report in XSim 2019.1."""
from pathlib import Path
import re
import shutil
import subprocess
import sys


HERE = Path(__file__).resolve().parent
EXPECTED = set("""
addi slti sltiu xori ori andi slli srli srai
add sub sll slt sltu xor srl sra or and lui auipc
lb lh lw lbu lhu sb sh sw beq bne blt bge bltu bgeu jal jalr fence ebreak
mul mulh mulhsu mulhu div divu rem remu
csrrw csrrs csrrc csrrwi csrrsi csrrci ecall mret
""".split())


def run(work, tool, *args):
    exe = shutil.which(tool)
    if not exe:
        raise SystemExit(f"{tool} not on PATH. Use the Vivado command shell.")
    proc = subprocess.run(
        [exe, *map(str, args)], cwd=work, stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, timeout=240, check=False,
    )
    log = proc.stdout.decode("utf-8", errors="replace").replace("\r\n", "\n")
    (work / f"{tool}.txt").write_text(log, encoding="utf-8")
    if proc.returncode or any(s in log for s in ("FAIL", "TIMEOUT", "FATAL", "ERROR:")):
        raise SystemExit(log[-2500:])
    return log


def check_program():
    # Match every instruction word and name to independent GNU disassembly.
    source = (HERE / "tb_report_isa.v").read_text(encoding="ascii")
    dis = (HERE / "witness.dis").read_text(encoding="ascii")
    words = {int(pc, 16): (word, op) for pc, word, op in re.findall(
        r"^\s*([0-9a-f]+):\s+([0-9a-f]{8})\s+(\w+)", dis, re.MULTILINE
    )}
    steps = re.findall(
        r"""step\('h(\w+), 32'h(\w+), [^"]+"(\w+)""", source
    )
    for pc, word, op in steps:
        if words.pop(int(pc, 16), None) != (word, op):
            raise SystemExit(f"Program mismatch at PC 0x{pc}")
    for index, word in re.findall(r"rom\[(\d+)\]=32'h(\w+);", source):
        if words.pop(4 * int(index), None) != (word, "sw"):
            raise SystemExit(f"Wrong-path store mismatch at word {index}")
    if words or len(steps) != 66:
        raise SystemExit("Assembly and testbench cover different addresses.")


def main():
    root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else HERE.parents[1]
    rtl = root / "rtl"
    if not (rtl / "include" / "riscv_defines.vh").is_file():
        raise SystemExit("Supply the path to the risc-cpu checkout as argument 1.")
    check_program()
    work = root / "build" / "report-isa"
    work.mkdir(exist_ok=True, parents=True)
    run(work, "xvlog", "-d", "BATCH_SIM", "-i", rtl / "include",
        *sorted(rtl.rglob("*.v")), HERE / "tb_report_isa.v")
    run(work, "xelab", "tb_report_isa", "-mt", "off", "-debug", "typical",
        "-s", "report_isa")
    log = run(work, "xsim", "report_isa", "-R")
    if "TB PASS (directed ISA trace)" not in log:
        raise SystemExit(log[-2000:])
    trace = re.findall(r"^(?:WB|TRAP|STOP)\s+[a-f0-9]+\s+\S+\s+(\w+)", log, re.M)
    if len(trace) != 66 or set(trace) != EXPECTED:
        raise SystemExit(f"Unexpected trace length or instruction set: {trace}")
    for line in log.splitlines():
        if line.startswith(("events=", "TB PASS")):
            print(line)
    print(f"{len(set(trace))} distinct mnemonics. Log: {work / 'xsim.txt'}")


if __name__ == "__main__":
    main()
