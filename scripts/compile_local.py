"""Compile a local C file for the UART terminal, using native GCC or WSL."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

if __package__:
    from .build_program import ROOT, compiler
else:
    from build_program import ROOT, compiler


def _run(argv):
    try:
        result = subprocess.run(argv, cwd=ROOT, stdin=subprocess.DEVNULL,
                                capture_output=True, timeout=110)
    except subprocess.TimeoutExpired as exc:
        raise RuntimeError("local compiler timed out") from exc
    if result.returncode:
        message = (result.stderr or result.stdout).decode("utf-8", "replace")
        raise RuntimeError("Local compilation failed\n" + message.strip()[-1800:])
    return result.stdout.decode("utf-8").strip()


def compile_source(path):
    """Build before asking the board to enter binary mode. Do not reuse stale files."""
    source = Path(path).resolve(strict=True)
    if source.suffix != ".c" or not source.is_file():
        raise ValueError("Select a .c file defining int main(void)")
    try:
        compiler()
        native = True
    except RuntimeError:
        if sys.platform != "win32" or not shutil.which("wsl.exe"):
            raise
        native = False
    build = ROOT / "build"
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=build, prefix="terminal-") as tmp:
        output = Path(tmp) / "live.app"
        if native:
            argv = [sys.executable, "-B", "scripts/build_app.py", str(source),
                    "--out", str(output)]
        else:
            # Use argument lists, never embed user paths in shell code. Start in
            # the project root and keep neighboring #include files accessible.
            wsl = ["wsl.exe", "--exec"]
            src = _run(wsl + ["wslpath", "-a", "-u", str(source)])
            argv = wsl + ["env"]
            cc = Path("build/host/toolchain/usr/bin/riscv64-unknown-elf-gcc")
            if (ROOT / cc).is_file():
                root = _run(wsl + ["pwd"])
                argv.append("RISCV_GCC=" + root + "/" + cc.as_posix())
            argv += ["python3", "-B", "scripts/build_app.py", src,
                     "--out", output.relative_to(ROOT).as_posix()]
        _run(argv)
        return output.read_bytes()
