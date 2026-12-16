"""Build freestanding RV32 code and emit word-addressed $readmemh images."""
import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[1]
TESTS = ROOT / "tests"
BOARD = ROOT / "build/program"
IMEM_SIZE, DMEM_SIZE = 8192, 16384


def images(elf):
    """Read allocated ELF32 sections at their byte VMAs. DMEM starts at zero."""
    if len(elf) < 52 or elf[:6] != b"\x7fELF\x01\x01":
        raise ValueError("expected a little-endian ELF32 file")
    kind, machine, _, entry, _, shoff, flags, _, _, _, size, count, _ = \
        struct.unpack_from("<HHIIIIIHHHHHH", elf, 16)
    if (kind, machine, entry) != (2, 243, 0) or flags & 1:
        raise ValueError("expected RV32 executable at PC=0 without RVC")
    if size != 40 or count < 2 or shoff + size * count > len(elf):
        raise ValueError("invalid ELF section table")
    rom = bytearray(b"\x13\0\0\0" * (IMEM_SIZE // 4))
    ram = bytearray(DMEM_SIZE)
    used = []
    for i in range(count):
        _, typ, attrs, addr, off, length = struct.unpack_from("<6I", elf, shoff + i * size)
        if not attrs & 2 or not length:
            continue
        end = addr + length
        if attrs & 4:
            if typ != 1 or (addr | length) & 3 or end > IMEM_SIZE:
                raise ValueError("invalid or oversized IMEM section")
            dest = rom
        else:
            if typ not in (1, 8) or addr < IMEM_SIZE or end > DMEM_SIZE - 256:
                raise ValueError("data outside linker region or stack collision")
            dest = ram
        if any(addr < hi and lo < end for lo, hi in used):
            raise ValueError("overlapping ELF sections")
        used.append((addr, end))
        if typ != 8:  # SHT_NOBITS (.bss) stays zero
            if off + length > len(elf):
                raise ValueError("truncated ELF section")
            dest[addr:end] = elf[off:off + length]
    if not any(lo == 0 for lo, _ in used):
        raise ValueError("missing reset instruction")
    return rom, ram


def write_hex(path, data):
    path.write_text("".join("%08X\n" % w for (w,) in struct.iter_unpack("<I", data)),
                    encoding="ascii")


def compiler():
    if os.getenv("RISCV_GCC"):
        return os.environ["RISCV_GCC"]
    for prefix in ("riscv64-unknown-elf-", "riscv32-unknown-elf-", "riscv-none-elf-",
                   "riscv64-elf-"):
        if shutil.which(prefix + "gcc"):
            return prefix + "gcc"
    raise RuntimeError("set RISCV_GCC to a bare-metal RISC-V GCC executable")


def build(source, out, *, standalone=False, m=False, isa=None):
    out.mkdir(parents=True, exist_ok=True)
    # Never leave a stale board image selectable after a failed rebuild.
    for filename in ("imem.hex", "dmem.hex", "program.elf"):
        (out / filename).unlink(missing_ok=True)
    elf = out / "program.elf"
    cmd = [compiler(), "-march=rv32im" if m else "-march=rv32i", "-mabi=ilp32",
           "-nostdlib", "-nostartfiles", "-ffreestanding", "-fno-pic", "-fno-pie",
           "-msmall-data-limit=0", "-mno-relax", "-O2", "-Wl,--no-relax,--build-id=none",
           "-T", str(TESTS / "ld/link.ld"), "-o", str(elf)]
    if isa:
        cmd.extend(["-I", str(TESTS / "isa"), "-I", str(isa / "macros/scalar")])
    elif not standalone:
        cmd.append(str(TESTS / "asm/start.S"))
    subprocess.run(cmd + [str(source)], check=True, timeout=60,
                   stderr=subprocess.PIPE, text=True)
    rom, ram = images(elf.read_bytes())
    write_hex(out / "imem.hex", rom)
    write_hex(out / "dmem.hex", ram)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("source", help="demo, smoke, data, or a .c/.S path")
    p.add_argument("--standalone", action="store_true", help="source defines _start")
    args = p.parse_args()
    examples = {"demo": "asm/demo.S", "smoke": "asm/smoke.S", "data": "c/data.c"}
    src = TESTS / examples[args.source] if args.source in examples else Path(args.source)
    try:
        build(src, BOARD, standalone=args.standalone or src.resolve() == TESTS / "asm/demo.S")
    except subprocess.CalledProcessError as err:
        p.error(err.stderr or str(err))
    print("Built", src, "->", BOARD)


if __name__ == "__main__":
    main()
