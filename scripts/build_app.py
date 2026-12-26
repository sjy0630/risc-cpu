"""Compile a freestanding int main(void) into a TinyOS ELF and AP01 upload."""
import argparse
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zlib

if __package__:
    from .build_system import ROOT, SOFTWARE, compiler, _sections
else:
    from build_system import ROOT, SOFTWARE, compiler, _sections


APP_PC, CODE_SIZE = 0x4000, 4096
APP_DATA, DATA_SIZE = 0x1800, 2048
HEADER = struct.Struct("<4sIII")
ARCH = ["-march=rv32i", "-mabi=ilp32"]
FLAGS = [
    *ARCH, "-Os", "-ffreestanding", "-fno-builtin", "-nostdlib", "-nostartfiles",
    "-fno-pic", "-fno-pie", "-msmall-data-limit=0", "-mno-relax",
    "-ffunction-sections", "-fdata-sections", "-Wall", "-Wextra",
    "-Wl,--no-relax,--gc-sections,--build-id=none",
]


def pack_app(elf):
    """Pack the text and the nonzero prefix of the initial DMEM snapshot."""
    text = b""
    ram = bytearray(DATA_SIZE)
    for name, addr, length, data in _sections(elf, APP_PC):
        if name == ".text":
            if text or addr != APP_PC or length > CODE_SIZE or length % 4:
                raise ValueError("app needs 4-byte aligned .text at 0x4000, at most 4096 bytes")
            for i, (word,) in enumerate(struct.iter_unpack("<I", data)):
                if word & 3 != 3 or word & 0xfe00007f == 0x02000033:
                    raise ValueError(f"compressed or M instruction at {addr + 4*i:#x}")
            text = data
        else:
            offset = addr - APP_DATA
            if offset < 0 or offset + length > DATA_SIZE:
                raise ValueError(f"{name} outside app data area 0x1800..0x1fff")
            if data:  # .bss and alignment gaps stay zero.
                ram[offset:offset + length] = data
    if not text:
        raise ValueError("missing app code")
    data = bytes(ram).rstrip(b"\0")
    payload = text + data
    return HEADER.pack(b"AP01", len(text), len(data), zlib.crc32(payload)) + payload


def build(source, out):
    source, out = Path(source).absolute(), Path(out).absolute()
    if source.suffix != ".c" or out.suffix != ".app":
        raise ValueError("expected a .c input and a .app output")
    out.parent.mkdir(parents=True, exist_ok=True)
    # Avoid accidentally uploading yesterday's program after a failed rebuild.
    elf = out.with_suffix(".elf")
    out.unlink(missing_ok=True)
    elf.unlink(missing_ok=True)
    cc = compiler()
    lib = subprocess.check_output([cc, *ARCH, "-print-libgcc-file-name"],
                                  text=True, timeout=15).strip()
    libs = ["-lgcc"] if Path(lib).is_file() else []
    if not libs:
        print("Warning: missing RV32I/ILP32 libgcc. Integer multiply and divide may "
              "fail to link. Use a multilib RISC-V GCC via RISCV_GCC.", file=sys.stderr)
    with tempfile.TemporaryDirectory(dir=out.parent) as folder:
        tmp = Path(folder)
        cmd = [cc, *FLAGS, "-I", str(SOFTWARE / "include"),
               "-T", str(SOFTWARE / "live/app.ld"), "-o", elf.name, str(source), *libs]
        subprocess.run(cmd, cwd=tmp, check=True, timeout=90)
        packet = pack_app((tmp / elf.name).read_bytes())
        (tmp / out.name).write_bytes(packet)
        (tmp / elf.name).replace(elf)
        (tmp / out.name).replace(out)
    return packet


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="C file defining int main(void)")
    parser.add_argument("--out", type=Path, help="output path (default: build/<name>.app)")
    args = parser.parse_args()
    out = args.out or ROOT / "build" / (args.source.stem + ".app")
    try:
        packet = build(args.source, out)
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as exc:
        parser.exit(1, f"{exc}\n")
    _, code, data, crc = HEADER.unpack_from(packet)
    print(f"Built {out} and {out.with_suffix('.elf')} "
          f"(AP01 text={code} data={data} CRC32={crc:08X})")


if __name__ == "__main__":
    main()
