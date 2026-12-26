"""Build the independent UART boot ROM and TinyOS image for Basys3."""
import argparse
from pathlib import Path
import struct
import subprocess
import tempfile

if __package__:
    from .build_program import ROOT, compiler, write_hex
else:
    from build_program import ROOT, compiler, write_hex


SOFTWARE = ROOT / "software"
ROM_BASE = 0x10000
COMMON_FLAGS = [
    "-march=rv32im_zicsr", "-mabi=ilp32", "-Os", "-flto", "-ffreestanding",
    "-fno-builtin", "-nostdlib", "-nostartfiles", "-fno-pic", "-fno-pie",
    "-msmall-data-limit=0", "-ffunction-sections", "-fdata-sections",
    "-fstack-usage", "-Wall", "-Wextra", "-Wl,--gc-sections,--build-id=none",
]
# Only the OS uses short JAL calls in place of AUIPC/JALR pairs.
FLAGS = [*COMMON_FLAGS, "-mno-relax", "-Wl,--no-relax"]
# Harvard VMAs intersect above 8 KiB. The linker script caps each bank,
# and _images checks ranges and overlaps independently for IMEM and DMEM.
OS_FLAGS = [*COMMON_FLAGS, "-mrelax", "-Wl,--relax,--no-check-sections"]


def _sections(elf, entry, *, metadata=None):
    """Walk ELF32 sections, optionally including one non-loaded metadata section."""
    if len(elf) < 52 or elf[:7] != b"\x7fELF\x01\x01\x01":
        raise ValueError("expected a little-endian ELF32 file")
    kind, cpu, version, pc, _, shoff, flags, _, _, _, stride, count, strings = \
        struct.unpack_from("<HHIIIIIHHHHHH", elf, 16)
    if (kind, cpu, version, pc, flags) != (2, 243, 1, entry, 0):
        raise ValueError(f"expected RV32 ILP32 executable at PC={entry:#x} without RVC")
    if stride != 40 or not 0 < strings < count or shoff + count * stride > len(elf):
        raise ValueError("invalid section header table")
    table = [struct.unpack_from("<6I", elf, shoff + i * stride) for i in range(count)]
    _, kind, _, _, start, size = table[strings]
    if kind != 3 or start + size > len(elf):
        raise ValueError("invalid ELF section name table")
    names = elf[start:start + size]
    # Instruction and data VMAs can overlap across the two physical memories.
    used = {True: [], False: []}
    for index, kind, flags, addr, off, length in table:
        if not length or (not flags & 2 and metadata is None):
            continue
        end = names.find(b"\0", index)
        if end < 0:
            raise ValueError("invalid section name")
        name = names[index:end].decode("ascii")
        if not flags & 2:
            # Non-ALLOC metadata does not occupy instruction or data memory.
            if name == metadata:
                if kind != 1 or off + length > len(elf):
                    raise ValueError(f"invalid metadata section: {name}")
                yield name, addr, length, elf[off:off + length]
            continue
        expected = {".text": (1, 6), ".rodata": (1, 2), ".data": (1, 3), ".bss": (8, 3)}
        if expected.get(name) != (kind, flags & 7):
            raise ValueError(f"unexpected allocated section or attributes: {name}")
        if kind != 8 and off + length > len(elf):
            raise ValueError(f"truncated {name}")
        regions = used[name == ".text"]
        if any(addr < hi and addr + length > lo for lo, hi in regions):
            raise ValueError(f"overlapping section: {name}")
        regions.append((addr, addr + length))
        yield name, addr, length, elf[off:off + length] if kind != 8 else b""


def _images(elf, *, boot, report=False):
    base = ROM_BASE if boot else 0
    ram = bytearray(16384)
    sizes = {}
    for name, addr, length, data in _sections(elf, base):
        if name in sizes:
            raise ValueError(f"duplicate section: {name}")
        sizes[name] = length
        if name == ".text":
            if addr != base or length > (4096 if boot else 16384) or length % 4:
                raise ValueError("invalid .text base, alignment or size")
            # Preserve RV01 for legacy programs that fit the original IMEM.
            capacity = 4096 if boot else (8192 if length <= 8192 else 16384)
            rom = bytearray(b"\x13\0\0\0" * (capacity // 4))
            for i, (word,) in enumerate(struct.iter_unpack("<I", data)):
                if word & 3 != 3:
                    raise ValueError(f"compressed instruction at {base + 4*i:#x}")
            rom[:length] = data
            continue
        if boot:
            if name == ".data":
                raise ValueError("Boot requires zero-initialized writable data")
            lo, hi = (0x1000, 0x1e00) if name == ".bss" else (0, 0x1000)
        else:
            lo, hi = 0x2000, 0x2c00
        if addr < lo or addr + length > hi:
            raise ValueError(f"{name} outside {lo:#x}..{hi-1:#x} or overlaps stacks")
        if name == ".bss" and (addr | length) & 3:
            raise ValueError(".bss requires word-aligned bounds")
        if data:
            ram[addr:addr + length] = data
    if ".text" not in sizes:
        raise ValueError("missing executable entry")
    if report:
        print("  " + ", ".join(f"{k}={v} B" for k, v in sizes.items()))
    return rom, ram


def system_images(elf):
    return _images(elf, boot=False)


def build(boot, root=ROOT / "build", boot_clock_hz=50_000_000, *, kernel_test=False):
    root = Path(root).resolve()
    if kernel_test and boot:
        raise ValueError("kernel_test is only valid for the system target")
    if (kernel_test or boot_clock_hz != 50_000_000) and root == (ROOT / "build").resolve():
        raise ValueError("simulation images require a separate output directory")
    if boot:
        name, out = "boot", root / "boot"
        linker = SOFTWARE / "boot/boot.ld"
        sources = [linker.parent / src for src in ("boot_start.S", "bootloader.c")]
        imem, dmem = "boot_rom.hex", "boot_dmem.hex"
    else:
        name, out = "tinyos", root / "system"
        linker = SOFTWARE / "link.ld"
        parts = ("kernel",) if kernel_test else ("kernel", "apps")
        sources = sorted(src for part in parts
                         for src in (SOFTWARE / part).rglob("*") if src.suffix in (".c", ".S"))
        if kernel_test:
            sources.append(ROOT / "tests/system/kernel_test.c")
        imem, dmem = "imem.hex", "dmem.hex"
    out.mkdir(parents=True, exist_ok=True)
    # Failed rebuilds must not silently select an old ELF or a mismatched memory pair.
    for filename in (name + ".elf", imem, dmem, name + ".map", name + ".dis", name + ".su"):
        (out / filename).unlink(missing_ok=True)
    cc = compiler()
    objdump = subprocess.check_output([cc, "-print-prog-name=objdump"], text=True).strip()
    with tempfile.TemporaryDirectory(dir=out) as folder:
        tmp = Path(folder)
        elf = tmp / (name + ".elf")
        flags = FLAGS if boot else OS_FLAGS
        cmd = [cc, *flags, "-I", str(SOFTWARE / "include"), "-T", str(linker),
               "-Wl,-Map=" + name + ".map", "-o", elf.name]
        if boot:
            cmd.append(f"-DBOOT_CLOCK_HZ={boot_clock_hz}u")
        if kernel_test:
            cmd.append("-DKERNEL_TEST")
        subprocess.run([*cmd, *map(str, sources)], cwd=tmp, check=True, timeout=90)
        print("Built", out / elf.name)
        rom, ram = _images(elf.read_bytes(), boot=boot, report=True)
        with (tmp / (name + ".dis")).open("wb") as fd:
            subprocess.run([objdump, "-d", elf.name], cwd=tmp, stdout=fd, check=True)
        stack = "".join(p.read_text() for p in sorted(tmp.glob("*.su")))
        (tmp / (name + ".su")).write_text(stack)
        write_hex(tmp / imem, rom)
        write_hex(tmp / dmem, ram)
        for filename in (name + ".map", name + ".dis", name + ".su", imem, dmem, elf.name):
            (tmp / filename).replace(out / filename)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--boot-only", action="store_true")
    group.add_argument("--system-only", action="store_true")
    parser.add_argument("--out", type=Path, default=ROOT / "build", help="output root")
    parser.add_argument("--boot-clock-hz", type=int, default=50_000_000,
                        help="Boot timeout clock (use a separate --out for simulation)")
    args = parser.parse_args()
    root = args.out.resolve()
    if not 4 <= args.boot_clock_hz <= 0xffffffff:
        parser.error("invalid Boot timer frequency")
    try:
        if not args.system_only:
            build(True, root, args.boot_clock_hz)
        if not args.boot_only:
            build(False, root)
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as e:
        parser.exit(1, f"{e}\n")


if __name__ == "__main__":
    main()
