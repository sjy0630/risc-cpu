"""DiffTest: compare this CPU's GPR writeback trace against Spike's commit log.

Run inside WSL/Linux with iverilog, RISC-V GCC and `spike` on PATH:

    python3 scripts/difftest.py                 # smoke + rv32ui + rv32um
    python3 scripts/difftest.py smoke rv32um-mul
    python3 scripts/difftest.py --list
"""

import argparse
import re
import subprocess
from pathlib import Path

from build_program import TESTS, build
from run_isa import SKIP, SUITES, simulator, upstream

OUT = Path(__file__).resolve().parents[1] / "build" / "diff"

# data.c writes MMIO (0x4000_0000), which Spike does not model.
# hazards.S uses data addresses 0/4/16, which collide with IMEM in Spike's
# unified address space (the CPU has separate IMEM and DMEM).
LOCAL = {
    "smoke": ("asm/smoke.S", 0x12345684, ["+smoke"]),
}

WB_RE = re.compile(r"^WB\s+([0-9a-fA-F]+)\s+([0-9a-fA-F]+)\s+([0-9a-fA-F]+)")
PC_RE = re.compile(r"^PC\s+([0-9a-fA-F]+)")
MEM_RE = re.compile(r"^MEM\s+([0-9a-fA-F]+)\s+([0-9a-fA-F]+)\s+([0-9a-fA-F]+)")
RETIRED_RE = re.compile(r"retired=\s*(\d+)")
SPIKE_RE = re.compile(
    r"^core\s+\d+:\s+\d+\s+(0x[0-9a-fA-F]+)\s+\(0x[0-9a-fA-F]+\)(.*)$")
SPIKE_REG_RE = re.compile(r"(?:^|\s)x(\d+)\s+(0x[0-9a-fA-F]+)")
SPIKE_STORE_RE = re.compile(r"\bmem\s+(0x[0-9a-fA-F]+)\s+(0x[0-9a-fA-F]+)")


def parse_cpu(text):
    """Lines: 'WB <pc> <rd> <wdata>' from tests/isa/isa_soc.v +trace_wb."""
    trace = []
    for line in text.splitlines():
        m = WB_RE.match(line.strip())
        if m:
            pc, rd, value = (int(v, 16) for v in m.groups())
            trace.append((pc & 0xFFFFFFFF, rd, value & 0xFFFFFFFF))
    return trace


def parse_spike(text):
    """Lines: 'core 0: 3 0x<pc> (0x<insn>) x<rd> 0x<val> [mem ...]'."""
    trace = []
    for line in text.splitlines():
        m = SPIKE_RE.match(line)
        if not m:
            continue
        reg = SPIKE_REG_RE.search(m.group(2))
        if reg is None:
            continue
        rd = int(reg.group(1))
        if rd == 0:
            continue
        trace.append((int(m.group(1), 16) & 0xFFFFFFFF, rd,
                      int(reg.group(2), 16) & 0xFFFFFFFF))
    return trace


def parse_cpu_pcs(text):
    """Lines: 'PC <pc>' for every retired instruction (isa_soc +trace_pc)."""
    trace = []
    for line in text.splitlines():
        m = PC_RE.match(line.strip())
        if m:
            trace.append(int(m.group(1), 16) & 0xFFFFFFFF)
    return trace


def parse_spike_pcs(text):
    trace = []
    for line in text.splitlines():
        m = SPIKE_RE.match(line)
        if m:
            trace.append(int(m.group(1), 16) & 0xFFFFFFFF)
    return trace


def parse_cpu_stores(text):
    """Lines: 'MEM <addr> <we> <wdata>' for every store (isa_soc +trace_mem).
    Convert the lane-aligned write data back to Spike's (address, value)
    form; Spike prints the stored value at the byte width of the access.
    """
    trace = []
    for line in text.splitlines():
        m = MEM_RE.match(line.strip())
        if not m:
            continue
        addr = int(m.group(1), 16) & 0xFFFFFFFF
        we = int(m.group(2), 16)
        wdata = int(m.group(3), 16) & 0xFFFFFFFF
        low = addr & 3
        value = 0
        for j in range(4):
            lane = low + j
            if lane >= 4:
                break
            if we & (1 << lane):
                value |= ((wdata >> (8 * lane)) & 0xFF) << (8 * j)
        trace.append((addr, value & 0xFFFFFFFF))
    return trace


def parse_spike_stores(text):
    """Spike prints 'mem <addr> <value>' for stores and 'mem <addr>' for loads."""
    trace = []
    for line in text.splitlines():
        if not line.startswith("core"):
            continue
        m = SPIKE_STORE_RE.search(line)
        if m:
            trace.append((int(m.group(1), 16) & 0xFFFFFFFF,
                          int(m.group(2), 16) & 0xFFFFFFFF))
    return trace


def check_prefix(name, kind, cpu_trace, spike_trace):
    if len(spike_trace) < len(cpu_trace):
        print(f"FAIL {name}: {kind}: cpu has {len(cpu_trace)}, "
              f"spike log has only {len(spike_trace)}")
        return False
    for index, (cpu, spike) in enumerate(zip(cpu_trace, spike_trace)):
        if cpu != spike:
            print(f"FAIL {name}: {kind} #{index} cpu={cpu} spike={spike}")
            return False
    return True


def all_names():
    names = list(LOCAL)
    for group in SUITES:
        names += [f"{group}-{n}" for n in SUITES[group]]
    return names


def select(args, parser):
    names = all_names()
    groups = {"local": list(LOCAL), "all": names}
    for group in SUITES:
        groups[group] = [f"{group}-{n}" for n in SUITES[group]]
    selected = []
    for key in args.tests or ["all"]:
        if key in groups:
            selected.extend(groups[key])
        elif key in names:
            selected.append(key)
        else:
            parser.error(f"unknown test or group: {key}")
    return list(dict.fromkeys(selected))


def compare(name, cpu_text, spike_text):
    cpu_pcs = parse_cpu_pcs(cpu_text)
    spike_pcs = parse_spike_pcs(spike_text)
    cpu_wb = parse_cpu(cpu_text)
    spike_wb = parse_spike(spike_text)
    cpu_st = parse_cpu_stores(cpu_text)
    spike_st = parse_spike_stores(spike_text)
    if not check_prefix(name, "retired PC", cpu_pcs, spike_pcs):
        return False
    if not check_prefix(name, "GPR writeback", cpu_wb, spike_wb):
        return False
    if not check_prefix(name, "store", cpu_st, spike_st):
        return False
    print(f"DIFF PASS {name} ({len(cpu_pcs)} retired, "
          f"{len(cpu_wb)} WBs, {len(cpu_st)} stores)")
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tests", nargs="*",
                        help="Test or group names (default: all)")
    parser.add_argument("--list", action="store_true",
                        help="List selected tests without running")
    parser.add_argument("--upstream", type=Path,
                        help="Existing riscv-tests checkout")
    args = parser.parse_args()

    selected = select(args, parser)
    if args.list:
        for name in selected:
            print(name)
        return 0

    OUT.mkdir(parents=True, exist_ok=True)
    isa = None
    sims = {}
    passed = failed = skipped = 0

    for name in selected:
        reason = SKIP.get(name.partition("-")[2]) if "-" in name else None
        if reason:
            print(f"SKIP {name} - {reason}")
            skipped += 1
            continue

        path = OUT / name
        path.mkdir(parents=True, exist_ok=True)
        try:
            if name in LOCAL:
                src, expected, extra = LOCAL[name]
                build(TESTS / src, path)
                m = False
            else:
                group, test = name.split("-", 1)
                if isa is None:
                    isa = (args.upstream.resolve() / "isa") if args.upstream \
                        else upstream()
                build(isa / group / (test + ".S"), path,
                      m=(group == "rv32um"), isa=isa)
                expected = 1
                m = (group == "rv32um")
                extra = []

            if m not in sims:
                sims[m] = simulator("iverilog", m)
            cpu = subprocess.run(
                sims[m] + ["+expected=%08x" % expected, "+trace_wb",
                           "+trace_pc", "+trace_mem"] + extra,
                cwd=path, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                text=True, timeout=120)
            (path / "cpu.log").write_text(cpu.stdout)
            if "TB PASS" not in cpu.stdout:
                print(f"FAIL {name}: cpu simulation failed "
                      f"(see {path / 'cpu.log'})")
                failed += 1
                continue

            found = RETIRED_RE.search(cpu.stdout)
            retired = int(found.group(1)) if found else 0
            limit = retired + 20 if retired else 100000
            spike = subprocess.run(
                ["spike", f"--isa={'rv32im' if m else 'rv32i'}",
                 "-m0x0:0x4000", "--pc=0", "--disable-dtb", "--no-dm",
                 "--log-commits", f"--instructions={limit}",
                 str(path / "program.elf")],
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                text=True, timeout=120)
            (path / "spike.log").write_text(spike.stdout)

            if compare(name, cpu.stdout, spike.stdout):
                passed += 1
            else:
                print(f"      logs: {path / 'cpu.log'} , {path / 'spike.log'}")
                failed += 1
        except subprocess.TimeoutExpired:
            print(f"FAIL {name}: timeout")
            failed += 1
        except (OSError, RuntimeError, ValueError, subprocess.CalledProcessError) as err:
            print(f"FAIL {name}: {err}")
            failed += 1

    print(f"\nSUMMARY: PASS={passed} FAIL={failed} SKIP={skipped}")
    return int(failed > 0)


if __name__ == "__main__":
    raise SystemExit(main())
