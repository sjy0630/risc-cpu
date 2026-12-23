"""Host-only AP01 tests. No compiler, pySerial or FPGA is required."""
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


class LoadTests(unittest.TestCase):
    def test_load_only_and_preserve_subsequent_output(self):
        for echo in (b"", b"load\r\n"):
            for frame in (packet(), packet(8, 3), packet(4096, 2048)):
                port = FakePort(echo + b"APP READY\r\nAPP OK\r\ntinyos > next", chunk=3)
                dl.load_app(port, frame)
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

    def test_no_binary_on_boot_prompt_unsupported_busy_or_timeout(self):
        for reply in (b"READY\r\n", b"load\r\nEBUSY\r\n", b"load\r\nEINVAL\r\n",
                      b"bad\r\nAPP READY\r\n", b"APP READY", b"tinyos > ", b""):
            port = FakePort(reply)
            with self.assertRaises(OSError):
                dl.load_app(port, packet(), timeout=0.025)
            self.assertEqual(port.outgoing, b"load\r")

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
                patch.object(sys, "argv", ["download.py", "--port", "COM99", "--load", "a.c"]), \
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

    def test_ctrl_l_loads_at_a_split_prompt_then_resumes(self):
        self.keys.receive(b"banner\r\ntin")
        self.keys.receive(b"yos > ")
        with patch("builtins.input", return_value='"my app.c"'), \
                patch.object(dl, "read_app", return_value=packet()) as read:
            self.assertEqual(self.keys.getkey(), "x")
            read.assert_called_once_with(Path("my app.c"))
        self.assertEqual(self.term.serial.outgoing, b"load\r" + packet())
        self.term._stop_reader.assert_called_once()
        self.term._start_reader.assert_called_once()

    def test_partial_command_disables_shortcut(self):
        self.term.console.getkey.side_effect = ["f", "\x0c", "i"]
        self.keys.receive(dl.PROMPT)
        self.assertEqual(self.keys.getkey(), "f")
        with patch("builtins.input") as question:
            self.assertEqual(self.keys.getkey(), "i")
            question.assert_not_called()
        self.assertFalse(self.term.serial.outgoing)

    def test_local_compiler_failure_keeps_terminal_alive(self):
        self.keys.receive(dl.PROMPT)
        with patch("builtins.input", return_value="demo.c"), \
                patch.object(dl, "read_app", side_effect=RuntimeError("compile failed")):
            self.assertEqual(self.keys.getkey(), "x")
        self.term._stop_reader.assert_not_called()
        self.assertFalse(self.term.serial.outgoing)

    def test_busy_leaves_prompt_for_receiver(self):
        self.term.serial = FakePort(b"load\r\nEBUSY\r\ntinyos > ")
        self.keys.receive(dl.PROMPT)
        with patch("builtins.input", return_value="demo.app"), \
                patch.object(dl, "read_app", return_value=packet()):
            self.assertEqual(self.keys.getkey(), "x")
        self.assertEqual(self.term.serial.outgoing, b"load\r")
        self.assertEqual(self.term.serial.incoming, dl.PROMPT)
        self.term._start_reader.assert_called_once()


if __name__ == "__main__":
    unittest.main()
