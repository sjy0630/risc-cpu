"""Editor and serial transcripts. No real console, FPGA or pySerial required."""
from contextlib import nullcontext
import os
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, PropertyMock, patch
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import download
import shell_terminal as st


class EditorTests(unittest.TestCase):
    def setUp(self):
        self.e = st.Editor()
        self.e.history = ["run blink", "prime 100", "run prime 100000", "ps"]

    def type(self, text):
        for ch in text:
            self.e.edit(ch)

    def test_history_prefix_draft_cursor_and_bounds(self):
        self.type("runX")
        self.e.edit("\x1b[D")
        self.e.edit("\x1b[A")
        self.assertEqual(self.e.line, "run prime 100000")
        self.e.edit("\x1b[A")
        self.e.edit("\x1b[A")
        self.assertEqual(self.e.line, "run blink")
        self.e.edit("\x1b[B")
        self.e.edit("\x1b[B")
        self.assertEqual((self.e.line, self.e.cursor), ("runX", 3))
        self.e.edit("\x15")
        self.e.edit("\x1b[A")
        self.assertEqual(self.e.line, "ps")
        self.e.submit()
        self.assertEqual(len(self.e.history), 4)
        for n in range(110):
            self.type(f"fib {n}")
            self.e.submit()
        self.assertEqual(len(self.e.history), 100)
        self.assertEqual(self.e.history[0], "fib 10")

    def test_edit_keys(self):
        self.type("zro 30")
        self.e.edit("\x1b[H")
        self.e.edit("\x1b[3~")
        self.e.edit("\x1b[C")
        self.e.edit("\x1b[C")
        self.e.edit("\x08")
        self.e.edit("\x7f")
        self.type("fib")
        self.assertEqual((self.e.line, self.e.cursor), ("fib 30", 3))
        self.e.edit("\x1b[F")
        self.e.edit("\x17")
        self.assertEqual(self.e.line, "fib ")
        self.e.edit("\x03")
        self.assertEqual(self.e.line, "")

    def test_context_tab_and_ambiguous_list(self):
        self.type("ru\t")
        self.assertEqual(self.e.line, "run ")
        self.assertIsNone(self.e.edit("\t"))
        self.assertEqual(self.e.edit("\t").split(), st.APPS)
        self.type("pr\t")
        self.assertEqual(self.e.line, "run prime ")
        for cmd, expected in [("p", ["prime", "ps"]), ("bench s", ["sort", "switch", "syscall"])]:
            self.e.reset()
            self.type(cmd + "\t")
            self.assertEqual(self.e.edit("\t").split(), expected)
        self.e.reset()
        self.type("time ma\t")
        self.assertEqual(self.e.line, "time matmul ")
        self.e.edit("\x1b[H")
        self.e.edit("\t")
        self.assertEqual(self.e.line, "time matmul ")
        self.assertIn("time", self.e.edit("\t"))

    def test_reverse_search_recall_cancel(self):
        self.type("fi\x12rim")
        self.assertEqual(self.e.match, 2)
        self.e.edit("\x12")
        self.assertEqual(self.e.match, 1)
        self.e.edit("\x1b")
        self.assertEqual((self.e.line, self.e.cursor), ("fi", 2))
        self.type("\x12oops\x03")
        self.assertEqual(self.e.line, "fi")
        self.type("\x12blink\n")
        self.assertEqual(self.e.line, "run blink")

    def test_long_line_limit_is_relaxed_for_matmul(self):
        e = st.Editor()
        e.line = "matmul " + "1" * 56        # 63 characters
        e.cursor = len(e.line)
        self.assertIsNone(e.edit("2"))
        self.assertEqual(len(e.line), 64)
        self.assertFalse(e.overflow)
        e.reset()
        e.line = "time matmul ".ljust(254, "1")
        e.cursor = len(e.line)
        self.assertIsNone(e.edit("2"))
        self.assertIn("255 characters", e.edit("3"))
        e.reset()
        e.line = "help " + "a" * 58          # 63 characters
        e.cursor = len(e.line)
        self.assertIn("63 characters", e.edit("b"))
        self.assertTrue(e.overflow)


class PathCompletionTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        for name in ("alpha.c", "alpine.c", "beta.app", "other.txt"):
            (self.dir / name).write_text("")
        (self.dir / "sub").mkdir()
        self.prefix = str(self.dir) + os.sep

    def tearDown(self):
        self.tmp.cleanup()

    def test_path_match_filters_types_and_marks_directories(self):
        self.assertEqual(st._path_match(self.prefix + "al"),
                         [self.prefix + "alpha.c", self.prefix + "alpine.c"])
        self.assertEqual(st._path_match(self.prefix + "b"),
                         [self.prefix + "beta.app"])
        self.assertEqual(st._path_match(self.prefix + "o"), [])
        self.assertEqual(st._path_match(self.prefix + "su"),
                         [self.prefix + "sub" + os.sep])
        self.assertEqual(st._path_match(self.prefix + "zz"), [])

    def test_editor_tab_completes_load_path(self):
        e = st.Editor()
        e.line = "load " + self.prefix + "be"
        e.cursor = len(e.line)
        e.edit("\t")
        self.assertEqual(e.line, "load " + self.prefix + "beta.app ")
        self.assertEqual(e.cursor, len(e.line))

        e.reset()
        e.line = "load " + self.prefix + "al"
        e.cursor = len(e.line)
        e.edit("\t")
        self.assertEqual(e.line, "load " + self.prefix + "alp")
        self.assertEqual(e.edit("\t").split(),
                         [self.prefix + "alpha.c", self.prefix + "alpine.c"])

    def test_load_path_with_spaces_is_not_split(self):
        d = self.dir / "two words"
        d.mkdir()
        target = d / "prog.c"
        target.write_text("")
        e = st.Editor()
        e.line = "load " + str(d) + os.sep + "pr"
        e.cursor = len(e.line)
        e.edit("\t")
        self.assertEqual(e.line, "load " + str(target) + " ")

    def test_path_prompt_tab_completes(self):
        console = MagicMock()
        written = []
        console.write_bytes.side_effect = written.append
        term = MagicMock()
        term.console = console
        target = self.dir / "beta.app"
        keys = iter(list(self.prefix + "be") + ["\t", "\r"])
        with patch.object(st, "read_key", side_effect=lambda c: next(keys)):
            result = st.read_local_path(term)
        self.assertEqual(result, str(target))
        self.assertIn(str(target).encode(), b"".join(written))

    def test_typed_load_path_returns_local_upload_action(self):
        screen = []
        sent = []
        t = st.ShellTerminal(screen.append, sent.append)
        t.editor.line = "load demo.c"
        t.editor.cursor = len(t.editor.line)
        self.assertEqual(t.submit(), ("upload", "demo.c"))
        self.assertEqual(sent, [])
        t.editor.line = "load"
        t.editor.cursor = len(t.editor.line)
        self.assertIsNone(t.submit())
        self.assertIn(b"load <path>", b"".join(screen))


class MatrixInputTests(unittest.TestCase):
    def _term(self):
        console = MagicMock()
        written = []
        console.write_bytes.side_effect = written.append
        term = MagicMock()
        term.console = console
        return term, written

    def test_interactive_prompts_build_rectangular_command(self):
        term, written = self._term()
        keys = iter(list("2 3 2\r") +
                    list("1 -2 3\r") + list("4 5 6\r") +
                    list("7 8\r") + list("9 10\r") + list("11 12\r"))
        with patch.object(st, "read_key", side_effect=lambda c: next(keys)):
            command = st.read_matrix_command(term)
        self.assertEqual(command, "matmul 2 3 2 1,-2,3,4,5,6 7,8,9,10,11,12")
        self.assertIn(command.encode(), b"".join(written))

    def test_interactive_cancel_returns_none(self):
        term, _ = self._term()
        keys = iter(["\x03"])
        with patch.object(st, "read_key", side_effect=lambda c: next(keys)):
            self.assertIsNone(st.read_matrix_command(term))

    def test_mm_submit_returns_local_action(self):
        screen, sent = [], []
        t = st.ShellTerminal(screen.append, sent.append)
        t.editor.line = "mm"
        t.editor.cursor = 2
        self.assertEqual(t.submit(), ("mm", None))
        self.assertEqual(sent, [])
        t.editor.line = "mm 2"
        t.editor.cursor = 4
        self.assertIsNone(t.submit())
        self.assertIn(b"interactive matrix", b"".join(screen))

    def test_exit_submit_returns_local_action(self):
        screen, sent = [], []
        t = st.ShellTerminal(screen.append, sent.append)
        t.editor.line = "exit"
        t.editor.cursor = 4
        self.assertEqual(t.submit(), ("exit", None))
        self.assertEqual(sent, [])


class TranscriptTests(unittest.TestCase):
    def setUp(self):
        self.screen = bytearray()
        self.tx = []
        self.t = st.ShellTerminal(self.screen.extend, self.tx.append)
        self.t.color = False

    def receive(self, data):
        # FTDI and USB packet boundaries are unrelated to firmware lines.
        for byte in data:
            self.t.receive(bytes([byte]))

    def type(self, text):
        for ch in text:
            self.t.key(ch)

    def test_boot_rider_attach_and_reboot(self):
        self.receive(b"READY\r\nRider\r\n")
        self.type("?\n")
        self.assertEqual(self.tx, [b"?", b"\r"])
        self.assertEqual(self.screen, b"READY\r\nRider\r\n")
        self.receive(b"\r\ntinyos > ")
        self.assertTrue(self.t.enhanced)
        self.type("reboot\r")
        self.receive(b"reboot\r\nRebooting\r\nREADY\r\n")
        self.assertFalse(self.t.enhanced)
        self.type("?")
        self.assertEqual(self.tx[-1], b"?")

    def test_color_split_boot_errors_and_no_color(self):
        self.t.color = True
        self.receive(b"TinyOS Live v1.2\r\n[ OK ] UART\r\ntinyos > ")
        self.assertEqual(self.screen.count(b"TinyOS Live"), 1)
        for code in (b"\x1b[36mTinyOS", b"\x1b[32m[ OK ]", b"\x1b[32mtinyos > "):
            self.assertIn(code, self.screen)
        for line, code in [(b"EINVAL", 31), (b"EBUSY", 33), (b"OK", 32)]:
            self.t.show(line.decode())
            self.assertIn(f"\x1b[{code}m".encode() + line, self.screen)
        with patch.dict(st.os.environ, NO_COLOR="1"):
            other = st.ShellTerminal(self.screen.extend, self.tx.append)
            self.assertFalse(other.color)

    def test_async_draft_cursor_and_single_echo(self):
        self.receive(st.PROMPT)
        self.type("fi 30")
        for _ in range(3):
            self.t.key("\x1b[D")
        self.receive(b"\r\n[PID 3] prime 100000 = 9592\r\ntinyos > ")
        self.assertTrue(self.screen.endswith(b"tinyos > fi 30\x1b[3D"))
        self.type("b")
        self.receive(b"\r\n[PID 1] app = -42\r\ntinyos > ")
        self.assertTrue(self.screen.endswith(b"tinyos > fib 30\x1b[3D"))
        self.assertFalse(self.tx)
        self.type("\n")
        self.assertEqual(self.tx, [b"fib 30\r"])
        self.screen.clear()
        self.receive(b"fib 30\r\n832040\r\ntinyos > ")
        self.assertIn(b"832040", self.screen)
        self.assertNotIn(b"fib 30", self.screen)

    def test_async_notification_inside_wire_echo_and_lookalike_payload(self):
        self.receive(st.PROMPT)
        self.type("echo tinyos > \n")
        self.receive(b"ech\r\n[PID 2] app = 3\r\ntinyos > echo tinyos > \r\ntinyos > ")
        self.assertIsNotNone(self.t.pending)
        self.receive(b"\r\ntinyos > ")
        self.assertIsNone(self.t.pending)
        self.type("echo READY\n")
        self.receive(b"echo READY\r\nREADY\r\ntinyos > ")
        self.assertTrue(self.t.enhanced)

    def test_multi_command_paste_fragmentation_and_cancel(self):
        self.t.receive(st.PROMPT)
        self.type("run app\rps\rhelp prime\ruptime\r")
        self.assertEqual(self.tx, [b"run app\r"])
        self.screen.clear()
        self.t.receive(b"run app\r\nPID 3\r\ntinyos > \r\n[PID 3] app = 55\r\ntinyos > ")
        self.assertNotIn(b"tinyos > \r\n", self.screen)
        self.assertIn(b"[PID 3] app = 55", self.screen)
        self.assertEqual(self.tx, [b"run app\r", b"ps\r"])
        self.receive(b"ps\r\n1/4 used\r\ntinyos > ")
        self.assertEqual(self.tx[-1], b"help prime\r")
        self.type("\x03")
        self.receive(b"help prime\r\nprime 0..10000\r\ntinyos > ")
        self.assertEqual(len(self.tx), 3)
        self.type("echo a long command\rreboot\r")
        self.receive(b"echo a lo\r\nEIO\r\ntinyos > ")
        self.assertIsNone(self.t.pending)
        self.assertIn(b"EIO", self.screen)
        self.assertNotIn(b"reboot\r", self.tx)

    def test_top_never_queues_ps_and_exits_locally(self):
        self.receive(st.PROMPT)
        self.type("top\n")
        self.t.tick(0)
        self.t.tick(1.1)
        self.assertEqual(self.tx, [b"ps\r"])
        self.receive(b"ps\r\nPID NAME STATE RUNS YIELDS\r\n1/4 used\r\ntinyos > ")
        self.receive(b"\r\n[PID 2] app = 3\r\ntinyos > ")
        self.assertIn(b"[PID 2] app = 3", self.screen)
        self.t.tick(.9)
        self.assertEqual(len(self.tx), 1)
        self.t.tick(1.2)
        self.type("q")
        self.receive(b"ps\r\nPID NAME STATE RUNS YIELDS\r\ntinyos > ")
        self.t.tick(3)
        self.assertEqual(self.tx, [b"ps\r"] * 2)
        self.assertTrue(self.screen.endswith(st.PROMPT))
        self.type("top\n\x03")
        self.assertFalse(self.t.top)

    def test_local_actions_never_send_keys_or_truncated_commands(self):
        self.receive(st.PROMPT)
        self.type("clear\nhistory\nhelp keys\n")
        self.assertIn(b"\x1b[2J", self.screen)
        self.assertIn(b"1  clear", self.screen)
        self.type("run blink")
        self.assertIsNone(self.t.key("\x0c"))   # Ctrl+L only clears locally
        self.assertIn(b"\x1b[2J", self.screen)
        self.type("\x03")                       # Ctrl+C cancels the line
        self.assertEqual(self.t.editor.line, "")
        self.type("x" * 64 + "\r")
        self.assertFalse(self.tx)
        self.type("\x15\x12clear\r")
        self.assertEqual(self.t.editor.line, "clear")
        self.assertFalse(self.tx)


class SessionTest(unittest.TestCase):
    def test_windows_extended_keys_and_ctrl_c(self):
        console = MagicMock()
        console.navcodes = {"H": "\x1b[A", "S": "\x1b[3~"}
        win = MagicMock()
        win.getwch.side_effect = list("\xe0H\0S\x03")
        with patch.dict(sys.modules, msvcrt=win), patch.object(st.os, "name", "nt"):
            self.assertEqual(st.read_key(console), "\x1b[A")
            self.assertEqual(st.read_key(console), "\x1b[3~")
            self.assertEqual(st.read_key(console), "\x03")

    def test_end_to_end_attach_ctrl_l_clears_screen(self):
        """Exercise the same event loop as uart.cmd with a responding fake FPGA."""
        term = MagicMock()
        port = term.serial
        responses = bytearray()
        type(port).in_waiting = PropertyMock(side_effect=lambda: len(responses))
        sent = []

        def read(count):
            result = bytes(responses[:count])
            del responses[:count]
            return result

        def write(data):
            sent.append(data)
            responses.extend({
                b"\r": b"\r\ntinyos > ",
                b"run app\r": b"run app\r\nPID 1\r\ntinyos > ",
            }[data])
            return len(data)

        port.write.side_effect, port.read.side_effect = write, read
        keys = download.AppKeys(term)
        with patch.object(st, "console_mode", return_value=nullcontext()), \
                patch.object(st, "read_key", side_effect=list("\n\x0crun app\n\x1d")):
            st.interact(term, keys, download._write_all)
        self.assertEqual(sent, [b"\r", b"run app\r"])
        term._start_reader.assert_not_called()
        term._stop_reader.assert_not_called()

    def test_end_to_end_exit_command_disconnects(self):
        term = MagicMock()
        port = term.serial
        responses = bytearray()
        type(port).in_waiting = PropertyMock(side_effect=lambda: len(responses))
        sent = []

        def read(count):
            result = bytes(responses[:count])
            del responses[:count]
            return result

        def write(data):
            sent.append(data)
            if data == b"\r":
                responses.extend(b"\r\ntinyos > ")
            return len(data)

        port.write.side_effect, port.read.side_effect = write, read
        keys = download.AppKeys(term)
        with patch.object(st, "console_mode", return_value=nullcontext()), \
                patch.object(st, "read_key", side_effect=list("\nexit\n")):
            st.interact(term, keys, download._write_all)
        self.assertEqual(sent, [b"\r"])   # exit is local; never sent to the board

    def test_end_to_end_typed_load_without_ctrl_l(self):
        term = MagicMock()
        port = term.serial
        responses = bytearray()
        type(port).in_waiting = PropertyMock(side_effect=lambda: len(responses))
        sent = []
        frame = struct.pack("<4sIII", b"AP01", 4, 0, zlib.crc32(b"abcd")) + b"abcd"

        def read(count):
            result = bytes(responses[:count])
            del responses[:count]
            return result

        def write(data):
            sent.append(data)
            responses.extend({
                b"\r": b"\r\ntinyos > ",
                b"load\r": b"load\r\nAPP READY\r\n",
                frame: b"APP OK\r\ntinyos > ",
            }[data])
            return len(data)

        port.write.side_effect, port.read.side_effect = write, read
        keys = download.AppKeys(term)
        with patch.object(download, "read_app", return_value=frame) as read_app, \
                patch.object(st, "console_mode", return_value=nullcontext()), \
                patch.object(st, "read_key", side_effect=list("\nload test.app\n\x1d")):
            st.interact(term, keys, download._write_all)
        self.assertEqual(sent, [b"\r", b"load\r", frame])
        read_app.assert_called_once_with(Path("test.app"))


if __name__ == "__main__":
    unittest.main()
