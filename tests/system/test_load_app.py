"""Host AP01/AP02/AP03 tests. No compiler, pySerial or FPGA is required."""
from pathlib import Path
import struct
import sys
import unittest
from unittest.mock import MagicMock, patch
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import download as dl
if __package__:
    from .test_download import FakePort
else:
    from test_download import FakePort


def packet(code=4, data=0):
    payload = b"\x13" * code + b"\x7f" * data
    return struct.pack("<4sIII", b"AP01", code, data, zlib.crc32(payload)) + payload


def packet2(code=4, data=0, name=b"dice", abi=1, devices=3):
    payload = struct.pack("<BB14s", abi, devices, name) + b"\x13" * code + b"\x7f" * data
    return struct.pack("<4sIII", b"AP02", code, data, zlib.crc32(payload)) + payload


def packet3(slot, name=b"prime"):
    body = struct.pack("<BB14sI", 2, slot << 2, name, 0x13)
    return struct.pack("<4sIII", b"AP03", 4, 0, zlib.crc32(body)) + body


class ProgramTests(unittest.TestCase):
    def setUp(self):
        self.compiler = MagicMock()
        self.compiler.ProgramTooLarge = type("ProgramTooLarge", (RuntimeError,), {})
        self.compiler.compile_cached.side_effect = lambda path, slot: packet3(slot)
        modules = patch.dict(sys.modules, {"compile_local": self.compiler})
        modules.start()
        self.addCleanup(modules.stop)

    def test_manual_load_follows_moved_examples(self):
        root = Path(__file__).resolve().parents[2]
        self.compiler.compile_source.return_value = packet2()
        old = root / "software" / "live" / "dice.c"
        self.assertEqual(dl.read_app(old), packet2())
        self.compiler.compile_source.assert_called_once_with(root / "software" / "programs" / "dice.c")

    def replies(self, mask, slot):
        return (f"slots prime\r\nBANKS {mask} {mask} 0 0\r\ntinyos > load {slot} prime\r\n".encode() +
                dl.APP_READY + dl.APP_OK + dl.PROMPT)

    def test_smallest_bank_and_command_echo(self):
        for mask, slot in [(7, 2), (5, 2), (3, 1), (2, 1), (1, 0)]:
            with self.subTest(mask=mask):
                port = FakePort(self.replies(mask, slot) + b"next", chunk=2)
                self.assertEqual(dl.prepare_program(port, "prime.c"), "prime")
                self.compiler.compile_cached.assert_called_with(Path("prime.c"), slot)
                self.assertEqual(port.outgoing, f"slots prime\rload {slot} prime\r".encode() + packet3(slot))
                self.assertEqual(port.incoming, b"next")

    def test_oversized_program_uses_large_bank_only_when_available(self):
        large = self.compiler.ProgramTooLarge("too big")
        self.compiler.compile_cached.side_effect = [large, packet3(0), large, large]
        port = FakePort(self.replies(7, 0))
        self.assertEqual(dl.prepare_program(port, "prime.c"), "prime")
        self.assertEqual(port.outgoing, b"slots prime\rload 0 prime\r" + packet3(0))
        for mask, why in [(6, "bank 0"), (1, "--full"), (0, "ENOSPC")]:
            port = FakePort(self.replies(mask, 1))
            with self.assertRaisesRegex(RuntimeError, why):
                dl.prepare_program(port, "prime.c")
            self.assertEqual(port.outgoing, b"slots prime\r")

    def test_background_redraw_during_echo_and_compilation(self):
        notices = []
        event = b"[PID 1] other: hello\r\n"
        done = b"[PID 1] other exit 0\r\n"
        port = FakePort(b"slo\r\n" + event + dl.PROMPT + b"slots prime\r\nBANKS 7 7 0 0\r\n" + dl.PROMPT +
                        b"\r\n" + done + dl.PROMPT + b"load 2 prime\r\n" +
                        dl.APP_READY + dl.APP_OK + dl.PROMPT)
        self.assertEqual(dl.prepare_program(port, "prime.c", notify=notices.append), "prime")
        self.assertEqual(notices, [event, done])
        self.assertFalse(port.incoming)

    def test_rejected_slot_name_or_busy_never_starts_program(self):
        for frame in (packet3(1), packet3(2, b"other"), packet2()):
            self.compiler.compile_cached.side_effect = [frame]
            port = FakePort(self.replies(7, 2))
            with self.assertRaises(ValueError):
                dl.prepare_program(port, "prime.c")
            self.assertEqual(port.outgoing, b"slots prime\r")
        for response in (b"slots prime\r\nEINVAL\r\n", b"slots prime\r\nBANKS 8 7 0 0\r\n", b"READY\r\n"):
            port = FakePort(response + dl.PROMPT)
            with self.assertRaises(OSError):
                dl.prepare_program(port, "prime.c")
            self.assertEqual(port.outgoing, b"slots prime\r")
        port = FakePort(b"load 1 prime\r\nEBUSY\r\n" + dl.PROMPT)
        with self.assertRaisesRegex(OSError, "EBUSY"):
            dl.load_app(port, packet3(1))
        self.assertEqual(port.outgoing, b"load 1 prime\r")
        self.assertEqual(port.incoming, dl.PROMPT)

    def test_manual_banks_preserve_three_images_and_refuse_a_fourth(self):
        self.compiler.compile_cached.side_effect = lambda path, bank: packet3(bank, path.stem.encode())
        for name, mask, bank in [("sum", 7, 2), ("dice", 3, 1), ("wait", 1, 0)]:
            data = (f"slots {name}\r\nBANKS {mask} {mask} 0 {7-mask}\r\ntinyos > "
                    f"load {bank} {name} keep\r\n").encode()
            port = FakePort(data + dl.APP_READY + dl.APP_OK + dl.PROMPT, chunk=1)
            item = dl.manual_input(name + ".c", False)
            self.assertEqual(dl.manual_upload(port, item), name)
            self.assertEqual(port.outgoing, f"slots {name}\rload {bank} {name} keep\r".encode()
                             + packet3(bank, name.encode()))
        port = FakePort(b"slots next\r\nBANKS 0 0 0 7\r\n" + dl.PROMPT)
        with self.assertRaisesRegex(RuntimeError, "ENOSPC"):
            dl.prepare_program(port, "next.c", keep=True)
        self.assertEqual(port.outgoing, b"slots next\r")
        self.assertEqual(self.compiler.compile_cached.call_count, 3)

    def test_manual_has_priority_even_after_reconnect(self):
        for status in (b"BANKS 3 3 4 4", b"BANKS 0 0 1 7"):
            for manual in (False, True):
                port = FakePort(b"slots prime\r\n" + status + b"\r\n" + dl.PROMPT)
                if manual:
                    with self.assertRaisesRegex(RuntimeError, "unload prime"):
                        dl.prepare_program(port, "prime.c", keep=True)
                else:
                    self.assertEqual(dl.prepare_program(port, "prime.c"), "prime")
                self.assertEqual(port.outgoing, b"slots prime\r")
                self.assertFalse(port.incoming)
        self.compiler.compile_cached.assert_not_called()

    def test_fresh_bank_then_reuse_then_running_rejection(self):
        for mask, slot in [(b"7 3 0 0", 1), (b"7 1 0 0", 0), (b"7 4 2 0", 1), (b"6 0 0 1", 2)]:
            port = FakePort(b"slots prime\r\nBANKS " + mask + b"\r\n" + dl.PROMPT +
                            dl.APP_READY + dl.APP_OK + dl.PROMPT)
            self.assertEqual(dl.prepare_program(port, "prime.c"), "prime")
            self.compiler.compile_cached.assert_called_with(Path("prime.c"), slot)
        port = FakePort(b"slots prime\r\nBANKS 3 3 4 0\r\n" + dl.PROMPT)
        with self.assertRaisesRegex(RuntimeError, "EBUSY"):
            dl.prepare_program(port, "prime.c", keep=True)
        self.assertEqual(port.outgoing, b"slots prime\r")

    def test_v14_fallback_never_clobbers_on_bank_load(self):
        old = b"slots prime\r\nEINVAL slots\r\n" + dl.PROMPT
        port = FakePort(old)
        with self.assertRaisesRegex(RuntimeError, "v1.5"):
            dl.prepare_program(port, "prime.c", keep=True)
        self.assertEqual(port.outgoing, b"slots prime\r")
        port = FakePort(old + b"slots\r\nSLOTS 7\r\n" + dl.PROMPT + dl.APP_READY + dl.APP_OK + dl.PROMPT)
        self.assertEqual(dl.prepare_program(port, "prime.c"), "prime")

    def test_preserve_prelinked_format_and_require_explicit_full(self):
        with patch.object(dl, "read_app", return_value=packet2()):
            with self.assertRaisesRegex(ValueError, "--full"):
                dl.manual_input("dice.app", False)
            self.assertEqual(dl.manual_input("dice.app", True), packet2())
        with patch.object(dl, "read_app", return_value=packet3(1)):
            with self.assertRaisesRegex(ValueError, "AP03"):
                dl.manual_input("a.app", True)
            port = FakePort(dl.APP_READY + dl.APP_OK + dl.PROMPT)
            dl.manual_upload(port, dl.manual_input("a.app", False))
            self.assertEqual(port.outgoing, b"load 1 prime keep\r" + packet3(1))

    def test_cli_uses_same_banked_loader(self):
        serial = MagicMock()
        port = FakePort(b"slots prime\r\nBANKS 7 7 0 0\r\n" + dl.PROMPT +
                        dl.APP_READY + dl.APP_OK + dl.PROMPT)
        serial.Serial.return_value.__enter__.return_value = port
        with patch.dict(sys.modules, {"serial": serial}), patch("builtins.print"), \
                patch.object(sys, "argv", ["download.py", "--port", "COM99", "--load", "prime.c"]):
            dl.main()
        self.assertEqual(port.outgoing, b"slots prime\rload 2 prime keep\r" + packet3(2))


class LoadTests(unittest.TestCase):
    def test_load_only_and_preserve_subsequent_output(self):
        for echo in (b"", b"load\r\n"):
            for frame in (packet(), packet(8, 3), packet(4096, 2048),
                          packet2(), packet2(8, 3), packet2(4096, 2048)):
                port = FakePort(echo + b"APP READY\r\nAPP OK\r\ntinyos > next", chunk=3)
                name = dl.load_app(port, frame)
                self.assertEqual(name, "dice" if frame[:4] == b"AP02" else "app")
                self.assertEqual(port.outgoing, b"load\r" + frame)
                self.assertEqual(port.incoming, b"next")
                self.assertEqual(port.flushes, 2)

    def test_invalid_packets_never_enter_binary_mode(self):
        valid = packet(4, 3)
        for frame in (b"", b"RV01" + valid[4:], packet(0), packet(7), packet(4100),
                      packet(4, 2049), valid[:-1], valid + b"\0", valid[:-1] + b"\0"):
            port = FakePort(b"")
            with self.assertRaises(ValueError):
                dl.load_app(port, frame)
            self.assertFalse(port.outgoing)

    def test_bad_ap02_metadata_never_reaches_board(self):
        frame = packet2()
        for bad in (frame[:16], frame[:-1], frame + b"x", packet2(0), packet2(7),
                    packet2(4100), packet2(4, 2049), packet2(abi=0), packet2(devices=4),
                    packet2(name=b""), packet2(name=b"shell"), packet2(name=b"a" * 14),
                    packet2(name=b"a\x00b"), packet2(name=b"\xff"), packet2(name=b"3name"),
                    frame[:17] + b"\x00" + frame[18:], frame[:-1] + b"x"):
            with self.subTest(frame=bad[:32]):
                port = FakePort(b"")
                with self.assertRaises(ValueError):
                    dl.load_app(port, bad)
                self.assertFalse(port.outgoing)

    def test_read_full_ap02_packet(self):
        with patch.object(Path, "open") as opened:
            src = opened.return_value.__enter__.return_value
            full = packet2(4096, 2048)
            src.read.side_effect = lambda size: full[:size]
            self.assertEqual(dl.read_app("full.app"), full)
            full += b"x"
            with self.assertRaises(ValueError):
                dl.read_app("full.app")

    def test_no_binary_on_boot_prompt_unsupported_busy_or_timeout(self):
        for reply in (b"READY\r\n", b"load\r\nEBUSY\r\n", b"load\r\nEINVAL\r\n",
                      b"bad\r\nAPP READY\r\n", b"APP READY", b"tinyos > ", b""):
            port = FakePort(reply)
            with self.assertRaises(OSError):
                dl.load_app(port, packet(), timeout=0.025)
            self.assertEqual(port.outgoing, b"load\r")

    def test_loader_error_keeps_prompt_for_editor(self):
        for detail in ("previous app kept", "reload app"):
            port = FakePort(dl.APP_READY + f"EIO: {detail}\r\n".encode() + dl.PROMPT)
            with self.assertRaisesRegex(OSError, detail):
                dl.load_app(port, packet2())
            self.assertEqual(port.incoming, dl.PROMPT)

    def test_rejection_or_missing_final_prompt_no_retry(self):
        for reply in (b"EIO\r\ntinyos > ", b"APP OK\r\n", b"tinyos > ", b""):
            port = FakePort(dl.APP_READY + reply)
            with self.assertRaises(OSError):
                dl.load_app(port, packet(), timeout=0.025)
            self.assertEqual(port.outgoing, b"load\r" + packet())

    def test_source_and_packaged_input_both_validated(self):
        compiler = MagicMock()
        compiler.compile_source.return_value = packet()
        with patch.dict(sys.modules, {"compile_local": compiler}):
            self.assertEqual(dl.read_app("demo.c"), packet())
            compiler.compile_source.assert_called_once_with(Path("demo.c"))
            compiler.compile_source.return_value = b"invalid"
            with self.assertRaises(ValueError):
                dl.read_app("demo.c")
        with patch.object(Path, "open") as opened:
            src = opened.return_value.__enter__.return_value
            src.read.return_value = packet()
            self.assertEqual(dl.read_app("demo.app"), packet())
            src.read.return_value = b"bad"
            with self.assertRaises(ValueError):
                dl.read_app("demo.app")
        with self.assertRaises(ValueError):
            dl.read_app("tinyos.elf")

    def test_command_line_load_does_not_boot_run_or_start_a_terminal(self):
        serial = MagicMock()
        port = FakePort(dl.APP_READY + dl.APP_OK + dl.PROMPT)
        serial.Serial.return_value.__enter__.return_value = port
        with patch.dict(sys.modules, {"serial": serial}), \
                patch.object(sys, "argv", ["download.py", "--port", "COM99", "--load", "a.c", "--full"]), \
                patch.object(dl, "read_app", return_value=packet()) as read, \
                patch.object(dl, "terminal") as terminal, patch("builtins.print"):
            dl.main()
            read.assert_called_once_with(Path("a.c"))
            terminal.assert_not_called()
        self.assertEqual(port.outgoing, b"load\r" + packet())


class TerminalTests(unittest.TestCase):
    def setUp(self):
        self.term = MagicMock()
        self.term.serial = FakePort(dl.APP_READY + dl.APP_OK + dl.PROMPT)
        self.term.console.getkey.side_effect = ["\x0c", "x"]
        self.keys = dl.AppKeys(self.term)

    def test_ctrl_l_is_passed_through_not_upload(self):
        self.keys.receive(b"banner\r\ntin")
        self.keys.receive(b"yos > ")
        self.term.console.getkey.side_effect = ["\x0c", "x"]
        with patch.object(dl, "read_app") as read:
            self.assertEqual(self.keys.getkey(), "\x0c")
            self.assertEqual(self.keys.getkey(), "x")
            read.assert_not_called()
        self.assertFalse(self.term.serial.outgoing)

    def test_upload_prompt_succeeds_at_prompt(self):
        self.keys.receive(dl.PROMPT)
        with patch("builtins.input", return_value='"my app.c"'), \
                patch.object(dl, "read_app", return_value=packet()) as read:
            self.assertEqual(self.keys.upload(full=True), "app")
            read.assert_called_once_with(Path("my app.c"))
        self.assertEqual(self.term.serial.outgoing, b"load\r" + packet())
        self.term._stop_reader.assert_called_once()
        self.term._start_reader.assert_called_once()

    def test_upload_returns_current_app_name(self):
        self.keys.receive(dl.PROMPT)
        with patch.object(dl, "read_app", return_value=packet2(name=b"roll")):
            self.assertEqual(self.keys.upload(path="other.app", full=True), "roll")
        self.assertIn("run roll", self.term.console.write.call_args[0][0])
        self.assertEqual(self.keys.tail, dl.PROMPT)

    def test_local_compiler_failure_keeps_terminal_alive(self):
        self.keys.receive(dl.PROMPT)
        with patch("builtins.input", return_value="demo.c"), \
                patch.object(dl, "read_app", side_effect=RuntimeError("compile failed")):
            self.keys.upload(full=True)
        self.term._stop_reader.assert_not_called()
        self.assertFalse(self.term.serial.outgoing)

    def test_busy_leaves_prompt_for_receiver(self):
        self.term.serial = FakePort(b"load\r\nEBUSY\r\ntinyos > ")
        self.keys.receive(dl.PROMPT)
        with patch("builtins.input", return_value="demo.app"), \
                patch.object(dl, "read_app", return_value=packet()):
            self.keys.upload(full=True)
        self.assertEqual(self.term.serial.outgoing, b"load\r")
        self.assertEqual(self.term.serial.incoming, dl.PROMPT)
        self.term._start_reader.assert_called_once()


if __name__ == "__main__":
    unittest.main()
