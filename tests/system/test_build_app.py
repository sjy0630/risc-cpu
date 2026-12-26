"""AP01 packer and optional RISC-V GCC integration tests."""
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zlib

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import build_app


RET = struct.pack("<I", 0x00008067)
ENTRY = (".text", 0x4000, 4, RET)


def pack(*sections):
    with patch.object(build_app, "_sections", return_value=sections):
        return build_app.pack_app(b"")


class PacketTests(unittest.TestCase):
    def test_layout_gaps_zero_fill_and_crc(self):
        packet = pack(ENTRY, (".rodata", 0x1800, 2, b"X\0"),
                      (".data", 0x1804, 4, b"\x29\0\0\0"),
                      (".bss", 0x1808, 2040, b""))
        payload = RET + b"X\0\0\0\x29"
        self.assertEqual(packet, struct.pack("<4sIII", b"AP01", 4, 5,
                                             zlib.crc32(payload)) + payload)

    def test_minimum_and_maximum(self):
        self.assertEqual(len(pack(ENTRY)), 20)
        self.assertEqual(pack(ENTRY, (".bss", 0x1800, 2048, b"")), pack(ENTRY))
        packet = pack((".text", 0x4000, 4096, RET * 1024), (".data", 0x1fff, 1, b"Z"))
        self.assertEqual(len(packet), 16 + 4096 + 2048)
        self.assertEqual(packet[-2048:], bytes(2047) + b"Z")

    def test_reject_invalid_code_or_data(self):
        for sections in [(), ((".text", 0, 4, RET),), ((".text", 0x4000, 2, RET[:2]),),
                         ((".text", 0x4000, 4100, RET * 1025),),
                         ((".text", 0x4000, 4, bytes(4)),),
                         (ENTRY, (".rodata", 0x17ff, 1, b"X")),
                         (ENTRY, (".bss", 0x1800, 2049, b"")),
                         (ENTRY, (".data", 0x1fff, 2, b"XX"))]:
            with self.subTest(sections=str(sections)[:80]), self.assertRaises(ValueError):
                pack(*sections)
        with self.assertRaises(ValueError):
            build_app.pack_app(b"not an ELF")


class CompilerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        try:
            cls.cc = build_app.compiler()
        except RuntimeError as exc:
            raise unittest.SkipTest(str(exc))

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        self.out = self.folder / "demo.app"

    def test_examples(self):
        for name in ("sum", "wait", "state", "switches"):
            with self.subTest(name=name):
                src = ROOT / "software/live" / (name + ".c")
                build_app.build(src, self.out)
                elf = self.out.with_suffix(".elf").read_bytes()
                self.assertEqual(struct.unpack_from("<I", elf, 24)[0], 0x4000)
                packet = self.out.read_bytes()
                magic, code, data, crc = struct.unpack_from("<4sIII", packet)
                self.assertEqual(magic, b"AP01")
                self.assertEqual(len(packet), 16 + code + data)
                self.assertEqual(zlib.crc32(packet[16:]), crc)
                if name == "state":
                    self.assertEqual(packet[16 + code:], b"\x29")
                else:
                    self.assertEqual(data, 0)
                    self.assertIn(struct.pack("<I", 0x73), packet[16:])  # ECALL

    def test_multiply_divide_uses_m(self):
        src = self.folder / "arithmetic.c"
        src.write_text("volatile int x=12, y=3; int main(void){return x*y+x/y;}")
        build_app.build(src, self.out)
        elf = self.out.with_suffix(".elf")
        objdump = subprocess.check_output(
            [self.cc, "-print-prog-name=objdump"], text=True).strip()
        disassembly = subprocess.check_output(
            [objdump, "-d", str(elf)], text=True)
        self.assertRegex(disassembly, r"\bmul\b")
        self.assertRegex(disassembly, r"\bdiv\b")
        raw = elf.read_bytes()
        self.assertNotIn(b"__mulsi3", raw)
        self.assertNotIn(b"__divsi3", raw)

    def test_invalid_rebuild_does_not_leave_stale_upload(self):
        src = self.folder / "too_big.c"
        src.write_text("volatile char a[2049]; int main(void){return a[0];}")
        elf = self.out.with_suffix(".elf")
        elf.touch()
        self.out.touch()
        result = subprocess.run([sys.executable, "-B", str(ROOT / "scripts/build_app.py"),
                                 str(src), "--out", str(self.out)], capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"2048", result.stderr)
        self.assertFalse(elf.exists() or self.out.exists())


if __name__ == "__main__":
    unittest.main()
