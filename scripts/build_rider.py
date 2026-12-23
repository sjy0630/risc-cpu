"""Build the standalone Rider demo. Preserve the TinyOS and Boot images."""
import subprocess
import sys

if __package__:
    from .build_system import ROOT, FLAGS, compiler
    from .download import frame_from_elf
else:
    from build_system import ROOT, FLAGS, compiler
    from download import frame_from_elf


def main():
    out = ROOT / "build/rider"
    out.mkdir(parents=True, exist_ok=True)
    elf = out / "rider.elf"
    elf.unlink(missing_ok=True)
    try:
        subprocess.run([compiler(), *FLAGS, "-T", "tests/ld/link.ld", "tests/asm/start.S",
                        "tests/c/rider.c", "-o", str(elf)], cwd=ROOT, check=True, timeout=60)
        frame = frame_from_elf(elf.read_bytes())
    except (RuntimeError, ValueError, OSError, subprocess.SubprocessError) as error:
        elf.unlink(missing_ok=True)
        sys.exit(str(error))
    print(f"{elf}: RV01 {len(frame)} B CRC32={int.from_bytes(frame[-4:], 'little'):08X}")


if __name__ == "__main__":
    main()
