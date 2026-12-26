"""Compile a freestanding C program into a TinyOS ELF and AP01, AP02 or AP03 packet."""
import argparse
import hashlib
import shutil
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
from typing import NamedTuple, Optional
import zlib

if __package__:
    from .build_system import ROOT, SOFTWARE, compiler, _sections
else:
    from build_system import ROOT, SOFTWARE, compiler, _sections


APP_PC, CODE_SIZE = 0x4000, 4096
APP_DATA, DATA_SIZE = 0x1800, 2048
HEADER = struct.Struct("<4sIII")
HEADER2 = struct.Struct("<4sIII16s")
ABI_VERSION = 1
RESOURCES = ".tinyos.resources"
DEVICE_MASK = 3  # LED | SEG
RESERVED = set(("shell blink swsort bench rider app help info version uptime echo reboot ps "
                "apps run kill restart load ls appinfo slots gpio sw led time clear exit history mm top").split())
BANK_ABI = 2


class Layout(NamedTuple):
    pc: int
    code: int
    ram: int
    data: int


# AP01/AP02 occupy all of live memory. AP03 addresses are fixed at link time.
LAYOUTS = {
    None: Layout(APP_PC, CODE_SIZE, APP_DATA, DATA_SIZE),
    0: Layout(0x4000, 2048, 0x1800, 1024),
    1: Layout(0x4800, 1024, 0x1C00, 512),
    2: Layout(0x4C00, 1024, 0x1E00, 512),
}


def _layout(slot):
    if slot not in LAYOUTS:
        raise ValueError("invalid AP03 slot, expected 0, 1 or 2")
    return LAYOUTS[slot]


STACK_LIMIT = 1024 - 16 - 128  # task stack minus guard words and ECALL frame
ARCH = ["-march=rv32im", "-mabi=ilp32"]
FLAGS = [
    *ARCH, "-Os", "-ffreestanding", "-fno-builtin", "-nostdlib", "-nostartfiles",
    "-fno-pic", "-fno-pie", "-msmall-data-limit=0", "-mno-relax",
    "-ffunction-sections", "-fdata-sections", "-fstack-usage", "-Wall", "-Wextra",
    "-Wl,--no-relax,--gc-sections,--build-id=none",
]


class AppPacket(NamedTuple):
    magic: bytes
    name: str
    devices: int
    code: bytes
    data: bytes
    crc: int
    slot: Optional[int] = None


def source_name(stem):
    """Make a stable Shell identifier even for long, non-ASCII or reserved names."""
    if valid_name(stem):
        return stem
    name = re.sub("[^a-z0-9_]+", "_", stem.lower()).strip("_") or "live"
    if name[0].isdigit() or name in RESERVED:
        name = "user_" + name
    return name[:13]


def valid_name(name):
    return name not in RESERVED and re.fullmatch("[a-z][a-z0-9_]{0,12}", name) is not None


def _metadata(name, devices, slot=None):
    if not valid_name(name):
        raise ValueError("app name must be a non-reserved [a-z][a-z0-9_]{0,12}")
    if devices & ~DEVICE_MASK:
        raise ValueError("app supports only the LED and SEG device bits")
    abi = ABI_VERSION
    if slot is not None:
        abi = BANK_ABI
        devices |= slot << 2
    return struct.pack("<BB14s", abi, devices, name.encode("ascii"))


def parse_app(frame):
    """Validate the complete packet before entering the board's binary mode."""
    if len(frame) < HEADER.size:
        raise ValueError("truncated app header")
    magic, code, data, crc = HEADER.unpack_from(frame)
    start = HEADER.size if magic == b"AP01" else HEADER2.size
    if (magic not in (b"AP01", b"AP02", b"AP03") or not 4 <= code <= CODE_SIZE or code % 4
            or data > DATA_SIZE or len(frame) != start + code + data):
        raise ValueError("invalid app magic, section sizes or packet length")
    # Named images cover the metadata, including the AP03 slot, in the CRC.
    if zlib.crc32(frame[HEADER.size:]) != crc:
        raise ValueError("app payload CRC mismatch")
    name, devices, slot = "app", 0, None
    if magic != b"AP01":
        meta = frame[HEADER.size:start]
        devices = meta[1]
        if magic == b"AP03":
            slot, devices = devices >> 2, devices & DEVICE_MASK
            layout = _layout(slot)
            if code > layout.code or data > layout.data:
                raise ValueError("app sections exceed selected AP03 slot")
        name = meta[2:].split(b"\0", 1)[0].decode("ascii")
        if meta != _metadata(name, devices, slot):
            raise ValueError("unsupported app ABI version or invalid name padding")
    return AppPacket(magic, name, devices, frame[start:start + code], frame[start + code:], crc, slot)


def pack_app(elf, *, name="live", ap01=False, slot=None):
    """Pack the text and the nonzero prefix of the initial DMEM snapshot."""
    layout = _layout(slot)
    if ap01 and slot is not None:
        raise ValueError("AP01 cannot specify a slot")
    text = b""
    ram = bytearray(layout.data)
    devices = None
    for section, addr, length, data in _sections(elf, layout.pc, metadata=RESOURCES):
        if section == RESOURCES:
            if devices is not None or length != 1:
                raise ValueError("expected one byte in .tinyos.resources")
            devices = data[0]
        elif section == ".text":
            if text or addr != layout.pc or length > layout.code or length % 4:
                raise ValueError(f"app needs aligned .text at {layout.pc:#x}, at most {layout.code} bytes")
            for i, (word,) in enumerate(struct.iter_unpack("<I", data)):
                if word & 3 != 3:
                    raise ValueError(f"compressed instruction at {addr + 4*i:#x}")
            text = data
        else:
            offset = addr - layout.ram
            if offset < 0 or offset + length > layout.data:
                raise ValueError(f"{section} outside app data area at {layout.ram:#x} ({layout.data} B)")
            if data:  # .bss and alignment gaps stay zero.
                ram[offset:offset + length] = data
    if not text:
        raise ValueError("missing app code")
    data = bytes(ram).rstrip(b"\0")
    payload = text + data
    if ap01:
        if devices:
            raise ValueError("AP01 cannot declare devices, use AP02")
        return HEADER.pack(b"AP01", len(text), len(data), zlib.crc32(payload)) + payload
    meta = _metadata(name, devices or 0, slot)
    magic = b"AP02" if slot is None else b"AP03"
    return HEADER2.pack(magic, len(text), len(data), zlib.crc32(meta + payload), meta) + payload


def check_stack(folder, *, banked=False):
    """Reject oversize frames. GCC's .su files alone cannot prove call-chain bounds."""
    frames = []
    for report in folder.glob("*.su"):
        for line in report.read_text(encoding="utf-8", errors="replace").splitlines():
            location, size, kind = line.rsplit("\t", 2)
            size = int(size)
            func = location.rsplit(":", 1)[-1]
            if size > STACK_LIMIT:
                raise ValueError(f"{func}: stack frame {size} B exceeds {STACK_LIMIT} B task budget")
            if kind != "static":
                print(f"Stack warning: {func} uses {kind} stack ({size} B reported). "
                      f"Check the entire call chain against {STACK_LIMIT} B.", file=sys.stderr)
            frames.append(size)
    if not frames:
        raise ValueError("GCC emitted no stack-usage report (-fstack-usage)")
    # This sum may include mutually exclusive calls. It is only a warning and
    # does not cover recursion, hand-coded assembly, or external libraries.
    # Up to 256 bytes of strings plus 13 pointers, aligned to 16 bytes.
    budget = STACK_LIMIT - 320 if banked else STACK_LIMIT
    if sum(frames) > budget:
        print(f"Stack warning: all reported frames sum to {sum(frames)} B. "
              f"Check the call chain against {STACK_LIMIT} B minus aligned argv "
              f"({STACK_LIMIT - 320} B available with maximum arguments).", file=sys.stderr)


class ProgramTooLarge(RuntimeError):
    """Only capacity failures are eligible for automatic retry in a larger bank."""


def cached_packet(source, slot, cache=ROOT / "build/program-cache"):
    """Key on the preprocessed C translation unit so included headers participate."""
    layout = _layout(slot)
    source = Path(source).resolve(strict=True)
    if slot is None or source.suffix != ".c" or not valid_name(source.stem):
        raise ValueError("expected an AP03 program name and slot")
    cc = compiler()
    key = hashlib.sha256()
    key.update(str(shutil.which(cc)).encode())
    key.update(subprocess.check_output([cc, "-dumpfullversion"], timeout=15))
    key.update(Path(__file__).read_bytes())
    key.update((SOFTWARE / "programs/app.ld").read_bytes())
    key.update(bytes([slot]))
    key.update(subprocess.check_output([cc, *FLAGS, "-E", "-I", str(SOFTWARE / "include"),
                                        str(source)], timeout=60))
    cache.mkdir(parents=True, exist_ok=True)
    path = cache / f"{key.hexdigest()}.app"
    limit = f"{source.stem} exceeds bank {slot} ({layout.code} B code, {layout.data} B data)"
    if path.is_file():
        packet = path.read_bytes()
        if packet == b"oversize":
            raise ProgramTooLarge(limit)
        try:
            image = parse_app(packet)
            if image.name == source.stem and image.slot == slot:
                return packet
        except ValueError:
            pass  # Incomplete or corrupt cache entry. Rebuild in a private directory.
    with tempfile.TemporaryDirectory(dir=cache) as folder:
        out = Path(folder) / "compiled.app"
        try:
            packet = build(source, out, name=source.stem, slot=slot)
        except ProgramTooLarge:
            # Cache a definitive overflow too. A large program otherwise triggers
            # a failed small-bank link before every successful bank-0 lookup.
            out.write_bytes(b"oversize")
            out.replace(path)
            raise ProgramTooLarge(limit) from None
        out.replace(path)
        return packet


def build(source, out, *, name=None, ap01=False, slot=None):
    source, out = Path(source).absolute(), Path(out).absolute()
    if source.suffix != ".c" or out.suffix != ".app":
        raise ValueError("expected a .c input and a .app output")
    out.parent.mkdir(parents=True, exist_ok=True)
    # Avoid accidentally uploading yesterday's program after a failed rebuild.
    elf = out.with_suffix(".elf")
    out.unlink(missing_ok=True)
    elf.unlink(missing_ok=True)
    layout = _layout(slot)
    if ap01 and slot is not None:
        raise ValueError("AP01 cannot specify a slot")
    if name is not None and ap01:
        raise ValueError("AP01 has no name field")
    if name is None:
        name = source_name(source.stem)
    cc = compiler()
    lib = subprocess.check_output([cc, *ARCH, "-print-libgcc-file-name"],
                                  text=True, timeout=15).strip()
    libs = ["-lgcc"] if Path(lib).is_file() else []
    if not libs:
        print("Warning: missing RV32IM/ILP32 libgcc. Operations needing runtime helpers may "
              "fail to link. Use a multilib RISC-V GCC via RISCV_GCC.", file=sys.stderr)
    with tempfile.TemporaryDirectory(dir=out.parent) as folder:
        tmp = Path(folder)
        cmd = [cc, *FLAGS, "-I", str(SOFTWARE / "include"),
               f"-Wl,--defsym=app_pc={layout.pc},--defsym=app_code={layout.code}",
               f"-Wl,--defsym=app_ram={layout.ram},--defsym=app_data={layout.data}",
               "-T", str(SOFTWARE / "programs/app.ld"), "-o", elf.name, str(source), *libs]
        result = subprocess.run(cmd, cwd=tmp, stderr=subprocess.PIPE, timeout=90)
        diagnostics = result.stderr.decode("utf-8", "replace")
        if result.returncode and slot is not None and (
                "TinyOS code overflow" in diagnostics or "TinyOS data overflow" in diagnostics):
            raise ProgramTooLarge(f"program exceeds bank {slot} capacity")
        if diagnostics:
            print(diagnostics, file=sys.stderr, end="")
        result.check_returncode()
        check_stack(tmp, banked=slot is not None)
        packet = pack_app((tmp / elf.name).read_bytes(), name=name, ap01=ap01, slot=slot)
        (tmp / out.name).write_bytes(packet)
        (tmp / elf.name).replace(elf)
        (tmp / out.name).replace(out)
    return packet


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="C file defining main")
    parser.add_argument("--out", type=Path, help="output path (default: build/<name>.app)")
    parser.add_argument("--slot", type=int, choices=(0, 1, 2), help="link an AP03 image for this bank")
    parser.add_argument("--cache", action="store_true", help="reuse AP03 builds and write packet only")
    fmt = parser.add_mutually_exclusive_group()
    fmt.add_argument("--name", help="AP02/AP03 command name (default: normalized source stem)")
    fmt.add_argument("--ap01", action="store_true", help="legacy image without a name or devices")
    args = parser.parse_args()
    out = args.out or ROOT / "build" / (args.source.stem + ".app")
    try:
        if args.cache:
            if args.name or args.ap01 or args.slot is None or out.suffix != ".app":
                parser.error("--cache requires --slot and a .app destination, no name override")
            packet = cached_packet(args.source, args.slot)
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(packet)
            return
        packet = build(args.source, out, name=args.name, ap01=args.ap01, slot=args.slot)
    except ProgramTooLarge as exc:
        parser.exit(3, f"{exc}\n")
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as exc:
        parser.exit(1, f"{exc}\n")
    app = parse_app(packet)
    print(f"Built {out} and {out.with_suffix('.elf')} "
          f"({app.magic.decode()} name={app.name} devices={app.devices} slot={app.slot} "
          f"text={len(app.code)} data={len(app.data)} CRC32={app.crc:08X})")


if __name__ == "__main__":
    main()
