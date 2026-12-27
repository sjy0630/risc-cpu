"""AP01/AP02/AP03 packing, stack checks, and optional RISC-V GCC tests."""
from contextlib import redirect_stderr
from io import StringIO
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


def pack(*sections, **kw):
    with patch.object(build_app, "_sections", return_value=sections):
        return build_app.pack_app(b"", **kw)


class PacketTests(unittest.TestCase):
    def test_layout_gaps_zero_fill_and_crc(self):
        packet = pack(ENTRY, (".rodata", 0x1800, 2, b"X\0"),
                      (".data", 0x1804, 4, b"\x29\0\0\0"),
                      (".bss", 0x1808, 2040, b""), ap01=True)
        payload = RET + b"X\0\0\0\x29"
        self.assertEqual(packet, struct.pack("<4sIII", b"AP01", 4, 5,
                                             zlib.crc32(payload)) + payload)

    def test_minimum_and_maximum(self):
        self.assertEqual(len(pack(ENTRY)), 36)
        self.assertEqual(len(pack(ENTRY, ap01=True)), 20)
        self.assertEqual(pack(ENTRY, (".bss", 0x1800, 2048, b"")), pack(ENTRY))
        packet = pack((".text", 0x4000, 4096, RET * 1024), (".data", 0x1fff, 1, b"Z"))
        self.assertEqual(len(packet), 32 + 4096 + 2048)
        self.assertEqual(packet[-2048:], bytes(2047) + b"Z")

    def test_ap02_name_and_devices_outside_app_data(self):
        packet = pack(ENTRY, (".tinyos.resources", 0, 1, b"\x03"),
                      (".data", 0x1800, 3, b"\x01\x00\x00"), name="dice")
        meta = b"\x01\x03dice" + bytes(10)
        crc = zlib.crc32(meta + RET + b"\x01")
        self.assertEqual(packet, struct.pack("<4sIII16s", b"AP02", 4, 1, crc, meta)
                         + RET + b"\x01")
        app = build_app.parse_app(packet)
        self.assertEqual((app.name, app.devices, app.data), ("dice", 3, b"\x01"))
        self.assertEqual(build_app.parse_app(pack(ENTRY, name="a" * 13)).name, "a" * 13)

    def test_ap03_layout_and_boundaries(self):
        for slot, bank in build_app.LAYOUTS.items():
            if slot is None:
                continue
            entry = (".text", bank.pc, bank.code, RET * (bank.code // 4))
            end = bank.ram + bank.data
            packet = pack(entry, (".tinyos.resources", 0, 1, b"\x03"),
                          (".data", end-1, 1, b"x"), slot=slot, name="prime")
            app = build_app.parse_app(packet)
            self.assertEqual((app.magic, app.slot, app.devices), (b"AP03", slot, 3))
            self.assertEqual(packet[16:18], bytes([2, (slot << 2) | 3]))
            self.assertEqual(len(app.data), bank.data)
            with self.assertRaises(ValueError):
                pack(entry, (".bss", end, 1, b""), slot=slot)
            with self.assertRaises(ValueError):
                pack((".text", bank.pc, bank.code+4, RET*(bank.code//4+1)), slot=slot)
            if slot:
                with self.assertRaises(ValueError):
                    pack(ENTRY, slot=slot)

    def test_ap03_rejects_bad_bank_and_version_with_recomputed_crc(self):
        packet = pack((".text", 0x4000, 2048, RET * 512), name="sort", slot=0)
        for offset, value in ((16, 1), (17, 4), (17, 12), (17, 255)):
            bad = bytearray(packet)
            bad[offset] = value
            struct.pack_into("<I", bad, 12, zlib.crc32(bad[16:]))
            with self.assertRaises(ValueError):
                build_app.parse_app(bytes(bad))
        with self.assertRaises(ValueError):
            pack(ENTRY, slot=0, ap01=True)
        with self.assertRaises(ValueError):
            pack(ENTRY, slot=3)

    def test_invalid_resources_and_names(self):
        led = (".tinyos.resources", 0, 1, b"\x01")
        with self.assertRaisesRegex(ValueError, "AP01"):
            pack(ENTRY, led, ap01=True)
        for sections in [(led, led), ((".tinyos.resources", 0, 2, b"\x00\x01"),),
                         ((".tinyos.resources", 0, 1, b"\x04"),)]:
            with self.assertRaises(ValueError):
                pack(ENTRY, *sections)
        for name in ["", "Dice", "7up", "a" * 14, "a-b", "a\n", *build_app.RESERVED]:
            with self.assertRaises(ValueError):
                pack(ENTRY, name=name)

    def test_source_names_are_normalized(self):
        for stem, expected in [("my demo", "my_demo"), ("1", "user_1"),
                               ("ls", "user_ls"), ("demo_", "demo_"),
                               ("Blink", "user_blink"), ("\u77e9\u9635", "live"),
                               ("a" * 14, "a" * 13)]:
            self.assertEqual(build_app.source_name(stem), expected)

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


class StackTests(unittest.TestCase):
    def test_budget_and_diagnostics(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            with self.assertRaisesRegex(ValueError, "no stack-usage"):
                build_app.check_stack(folder)
            report = folder / "app-main.su"
            report.write_text("foo.c:1:4:main\t880\tstatic\n")
            with redirect_stderr(StringIO()) as err:
                build_app.check_stack(folder)
            self.assertEqual(err.getvalue(), "")
            report.write_text("foo.c:1:4:main\t896\tstatic\n")
            with self.assertRaisesRegex(ValueError, "main.*896.*880"):
                build_app.check_stack(folder)
            report.write_text("foo.c:1:4:main\t864\tstatic\nfoo.c:2:4:f\t32\tdynamic\n")
            with redirect_stderr(StringIO()) as err:
                build_app.check_stack(folder)
            self.assertIn("dynamic", err.getvalue())
            self.assertIn("call chain", err.getvalue())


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

    def test_banked_programs(self):
        for name, slot in (("fib", 2), ("sort", 1), ("matmul", 0), ("prime", 2),
                           ("arithmetic", 1), ("dice", 2), ("state", 1), ("sum", 2),
                           ("switches", 1), ("triangular", 2), ("wait", 1)):
            src = ROOT / "software/programs" / (name + ".c")
            packet = build_app.build(src, self.out, slot=slot)
            app = build_app.parse_app(packet)
            self.assertEqual((app.name, app.slot), (name, slot))
            self.assertEqual(app.devices, 3 if name == "dice" else 0)
            entry = struct.unpack_from("<I", self.out.with_suffix(".elf").read_bytes(), 24)[0]
            self.assertEqual(entry, build_app.LAYOUTS[slot].pc)

    def test_manual_source_with_spaces_uses_stable_packet_name(self):
        src = self.folder / "My Demo.c"
        src.write_text("int main(void) { return 7; }")
        self.assertEqual(build_app.parse_app(build_app.cached_packet(src, 1, self.folder / "cache")).name,
                         "my_demo")

    def test_cache_reuses_only_matching_source_headers_and_bank(self):
        src, inc = self.folder / "demo.c", self.folder / "local.h"
        src.write_text('#include "local.h"\nint main(void){return K;}\n')
        inc.write_text("#define K 7\n")
        cache = self.folder / "cache"
        with patch.object(build_app, "build", wraps=build_app.build) as link:
            first = build_app.cached_packet(src, 1, cache)
            self.assertEqual(build_app.cached_packet(src, 1, cache), first)
            self.assertEqual(link.call_count, 1)
            next(cache.glob("*.app")).write_bytes(b"incomplete")
            self.assertEqual(build_app.cached_packet(src, 1, cache), first)
            self.assertNotEqual(build_app.cached_packet(src, 2, cache), first)
            inc.write_text("#define K 8\n")
            new = build_app.cached_packet(src, 1, cache)
            self.assertNotEqual(first, new)
            src.write_text("int main(void){return 9;}\n")
            self.assertNotEqual(new, build_app.cached_packet(src, 1, cache))
            self.assertEqual(link.call_count, 5)

    def test_cache_remembers_small_bank_overflow_only(self):
        src = ROOT / "software/programs/matmul.c"
        with patch.object(build_app, "build", wraps=build_app.build) as link:
            for _ in range(2):
                with self.assertRaises(build_app.ProgramTooLarge):
                    build_app.cached_packet(src, 2, self.folder)
            self.assertEqual(link.call_count, 1)
            packet = build_app.cached_packet(src, 0, self.folder)
            self.assertEqual(build_app.parse_app(packet).slot, 0)

    def test_examples(self):
        for name in ("sum", "wait", "state", "switches"):
            with self.subTest(name=name):
                src = ROOT / "software/programs" / (name + ".c")
                build_app.build(src, self.out)
                elf = self.out.with_suffix(".elf").read_bytes()
                self.assertEqual(struct.unpack_from("<I", elf, 24)[0], 0x4000)
                packet = self.out.read_bytes()
                magic, code, data, crc = struct.unpack_from("<4sIII", packet)
                self.assertEqual(magic, b"AP02")
                self.assertEqual(len(packet), 32 + code + data)
                self.assertEqual(zlib.crc32(packet[16:]), crc)
                app = build_app.parse_app(packet)
                self.assertEqual((app.name, app.devices), (name, 0))
                if name == "state":
                    self.assertEqual(app.data, b"\x29")
                else:
                    self.assertEqual(data, 0)
                    self.assertIn(struct.pack("<I", 0x73), app.code)  # ECALL

    def test_dice_devices_and_legacy_build(self):
        dice = ROOT / "software/programs/dice.c"
        image = build_app.parse_app(build_app.build(dice, self.out, name="roll"))
        self.assertEqual((image.name, image.devices), ("roll", 3))
        with self.assertRaisesRegex(ValueError, "AP01"):
            build_app.build(dice, self.out, ap01=True)
        self.assertFalse(self.out.exists())
        packet = build_app.build(ROOT / "software/programs/sum.c", self.out, ap01=True)
        self.assertEqual(packet[:4], b"AP01")
        self.assertEqual(build_app.parse_app(packet).name, "app")

    def test_stack_rejection_removes_stale_upload(self):
        src = self.folder / "large.c"
        src.write_text("int main(void){volatile char a[900]; a[0]=1; return a[0];}")
        self.out.touch()
        with self.assertRaisesRegex(ValueError, "main.*880"):
            build_app.build(src, self.out)
        self.assertFalse(self.out.exists() or self.out.with_suffix(".elf").exists())

    def test_multiply_divide_uses_m(self):
        src = ROOT / "software/programs/arithmetic.c"
        build_app.build(src, self.out)
        elf = self.out.with_suffix(".elf")
        objdump = subprocess.check_output(
            [self.cc, "-print-prog-name=objdump"], text=True).strip()
        disassembly = subprocess.check_output(
            [objdump, "-d", str(elf)], text=True)
        self.assertRegex(disassembly, r"\bmul\b")
        self.assertRegex(disassembly, r"\bdiv\b")
        self.assertRegex(disassembly, r"\brem\b")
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
