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
        self.assertEqual(self.e.edit("\t").split(), sorted(set(st.APPS) | st.programs().keys()))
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

    def test_named_application_is_local_to_one_session(self):
        self.e.loaded_app = "sum"
        for verb in ("run", "kill", "restart"):
            self.e.reset()
            self.type(verb + " su\t")
            self.assertEqual(self.e.line, verb + " sum ")
        self.e.reset()
        self.type("run sws\t")
        self.assertEqual(self.e.line, "run swsort ")
        self.assertNotIn("sum", st.APPS)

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

    def test_commands_follow_directory_changes_without_restarting(self):
        with patch.dict(os.environ, TINYOS_PROGRAMS=str(self.dir)):
            for name in ("blink.c", "help.c", "ls.c", "too_long_for_a_name.c", "bad-name.c"):
                (self.dir / name).touch()
            found = st.programs()
            self.assertTrue({"alpha", "alpine", "fib", "matmul", "sort", "prime"} <= found.keys())
            self.assertFalse({"beta", "other", "blink", "help", "ls", "too_long_for_a_name", "bad-name"}
                             & found.keys())
            screen, sent = bytearray(), []
            t = st.ShellTerminal(screen.extend, sent.append)
            t.receive(st.PROMPT)
            custom = self.dir / "demo123.c"
            custom.touch()
            for prefix in ("", "run ", "kill ", "restart ", "time ", "help "):
                t.editor.reset()
                for c in prefix + "demo1\t":
                    t.key(c)
                self.assertEqual(t.editor.line, prefix + "demo123 ")
            for command in ("demo123", "demo123 a b &", "run demo123 a", "time demo123 b"):
                t.editor.line = command
                self.assertEqual(t.submit(), ("program", (custom, command)))
            t.editor.line = "run demo123" + " a" * 12
            self.assertIsNone(t.submit())
            self.assertIn(b"at most 11 arguments", screen)
            t.editor.line = "help demo123"
            t.submit()
            self.assertIn(b"demo123 [args]", screen)
            t.editor.line = "apps"
            t.submit()
            self.assertIn(b"PC       ", screen)
            self.assertEqual(sent, [b"apps\r"])
            self.assertNotIn("myfile", found)
            (self.dir / "myfile.c").touch()
            self.assertIn("myfile", st.programs())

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

    def test_compact_eight_by_eight_and_mixed_formats(self):
        term, _ = self._term()
        rows = ["1 " * 8] * 16
        with patch.object(st, "read_input_line", side_effect=["8 8 8"] + rows):
            command = st.read_matrix_command(term)
        self.assertEqual(command, "matmul 8 8 8 " + "1" * 64 + " " + "1" * 64)
        self.assertEqual(len(command), 142)
        with patch.object(st, "read_input_line", side_effect=["1 2 1", "0 1", "-4", "12"]):
            self.assertEqual(st.read_matrix_command(term), "matmul 1 2 1 01 -4,12")

    def test_reject_impossible_dimensions_before_rows_and_recheck_after_each_row(self):
        term, written = self._term()
        for lines in (["16 8 16"], ["8 8 8", "-2147483648 " * 8]):
            with patch.object(st, "read_input_line", side_effect=lines) as reader:
                self.assertIsNone(st.read_matrix_command(term))
            self.assertEqual(reader.call_count, len(lines))
            self.assertIn(b"255-character", written[-1])

    def test_exact_board_line_capacity(self):
        term, _ = self._term()
        lines = ["1 8 29", "1 " * 8] + ["0 " * 29] * 8
        with patch.object(st, "read_input_line", side_effect=lines):
            self.assertEqual(len(st.read_matrix_command(term)), 255)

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
        self.receive(b"TinyOS Live v1.3\r\n" + st.PROMPT)
        self.type("fi 30")
        for _ in range(3):
            self.t.key("\x1b[D")
        self.receive(b"\r\n[PID 3] prime 100000 exit 9592\r\ntinyos > ")
        self.assertTrue(self.screen.endswith(b"tinyos > fi 30\x1b[3D"))
        self.type("b")
        self.receive(b"\r\n[PID 1] app exit -42\r\ntinyos > ")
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
        self.receive(b"ech\r\n[PID 2] app exit 3\r\ntinyos > echo tinyos > \r\ntinyos > ")
        self.assertIsNotNone(self.t.pending)
        self.receive(b"\r\ntinyos > ")
        self.assertIsNone(self.t.pending)
        self.type("echo READY\n")
        self.receive(b"echo READY\r\nREADY\r\ntinyos > ")
        self.assertTrue(self.t.enhanced)

    def test_multi_command_paste_fragmentation_and_cancel(self):
        self.t.receive(st.PROMPT)
        self.type("run app\rps\rhelp uptime\ruptime\r")
        self.assertEqual(self.tx, [b"run app\r"])
        self.screen.clear()
        self.t.receive(b"run app\r\nPID 3\r\ntinyos > \r\n[PID 3] app exit 55\r\ntinyos > ")
        self.assertNotIn(b"tinyos > \r\n", self.screen)
        self.assertIn(b"[PID 3] app exit 55", self.screen)
        self.assertEqual(self.tx, [b"run app\r", b"ps\r"])
        self.receive(b"ps\r\n1/4 used\r\ntinyos > ")
        self.assertEqual(self.tx[-1], b"help uptime\r")
        self.type("\x03")
        self.receive(b"help uptime\r\nuptime\r\ntinyos > ")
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
        self.receive(b"\r\n[PID 2] app exit 3\r\ntinyos > ")
        self.assertIn(b"[PID 2] app exit 3", self.screen)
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

    def test_top_keeps_background_result_and_exit_code_in_one_uart_chunk(self):
        self.receive(st.PROMPT)
        self.type("top\n")
        self.t.tick(0)
        self.t.receive(b"ps\r\n1/4 used\r\ntinyos > \r\n[PID 2] prime: 78498\r\ntinyos > "
                       b"\r\n[PID 2] prime exit 0\r\ntinyos > ")
        self.assertIn(b"[PID 2] prime: 78498", self.screen)
        self.assertIn(b"[PID 2] prime exit 0", self.screen)

    def test_detailed_host_help_and_legacy_sort_alias(self):
        self.receive(st.PROMPT)
        self.type("help\rhelp run\rhelp sort\rhelp matmul\rhelp mm\r")
        for word in (b"swsort", b"cooperative", b"Compute", b"255 characters"):
            self.assertIn(word, self.screen)
        self.assertFalse(self.tx)
        self.type("run sort\r")
        self.assertEqual(self.tx, [b"run sort\r"])
        self.t.editor.loaded_app = "sum"
        self.receive(b"run sort\r\nPID 1\r\nREADY\r\n")
        self.assertIsNone(self.t.editor.loaded_app)

    def test_ls_merges_names_without_consuming_events_or_pasted_commands(self):
        self.receive(st.PROMPT)
        self.type("ls\rps\r")
        self.assertEqual(self.tx, [b"apps\r"])
        self.screen.clear()
        self.receive(b"ap\r\n[PID 3] sum exit 55\r\ntinyos > apps\r\n"
                     b"blink (PID 1)\r\nswsort stopped\r\nrider stopped\r\n"
                     b"bank 0 app code=600 data=0 CRC32=0xABCDEF12 ready name=fib\r\n"
                     b"bank 1 app code=80 data=0 CRC32=0x12345678 ready name=extra\r\ntinyos > ")
        self.assertEqual(self.tx, [b"apps\r", b"ps\r"])
        self.assertIn(b"[PID 3] sum exit 55", self.screen)
        names = self.screen.split(b"exit 55\r\n")[1].split(b"\r\x1b[K")[0].decode().split()
        self.assertEqual(names, sorted(st.programs().keys() | set(st.BUILTINS) | {"bench", "extra"}))
        self.assertEqual(self.t.editor.resident, {"extra", "fib"})
        self.assertNotIn(b"CRC32", self.screen)
        self.receive(b"ps\r\n2/4 used\r\ntinyos > ")
        self.assertEqual(self.t.editor.history, ["ls", "ps"])

    def test_detailed_listing_and_raw_apps(self):
        self.receive(st.PROMPT)
        self.type("ls -\t")
        self.assertEqual(self.t.editor.line, "ls -l ")
        self.type("\r")
        reply = (b"apps\r\nblink (PID 1)\r\nswsort stopped\r\nrider stopped\r\n"
                 b"bank 0 app code=600 data=0 CRC32=0xABCDEF12 ready name=matmul\r\n"
                 b"bank 1 app code=80 data=0 CRC32=0x12345678 PID 2 name=prime\r\n"
                 b"bank 2 app code=64 data=4 CRC32=0x12345678 ready name=remote\r\ntinyos > ")
        self.screen.clear()
        self.t.receive(reply)
        rows = [line.split() for line in self.screen.decode().splitlines()]
        for row in ("NAME SOURCE STATUS PID", "blink builtin running 1", "swsort builtin available -",
                    "matmul PC loaded -", "prime PC running 2", "remote board loaded -",
                    "fib PC available -"):
            self.assertIn(row.split(), rows)
        self.assertNotIn(b"CRC32", self.screen)
        self.screen.clear()
        self.type("apps\r")
        self.t.receive(reply)
        self.assertEqual(self.tx, [b"apps\r", b"apps\r"])
        self.assertIn(b"PC       ", self.screen)
        self.assertIn(b"bank 1 app code=80 data=0 CRC32=0x12345678 PID 2 name=prime", self.screen)
        self.assertNotIn(b"SOURCE", self.screen)

    def test_load_full_and_unload_kept_completion(self):
        self.receive(st.PROMPT)
        self.type("load --f\t")
        self.assertEqual(self.t.editor.line, "load --full ")
        self.type('"D:\\my programs\\demo.c"')
        self.assertEqual(self.t.key("\r"), ("upload_full", r"D:\my programs\demo.c"))
        self.type("load --full\rload --bad x.c\rhelp unload\r")
        self.assertFalse(self.tx)
        self.type("ls -l\r")
        self.receive(b"apps\r\nbank 2 app code=64 data=4 CRC32=0x12345678 keep ready name=external\r\n"
                     b"bank 1 app code=16 data=0 CRC32=0x12345678 keep PID 1 name=another\r\ntinyos > ")
        self.assertIn(b"board    loaded", self.screen)
        self.assertIn(b"board    running", self.screen)
        self.type("unload ext\t\r")
        self.assertEqual(self.tx[-1], b"unload external \r")
        self.receive(b"unload external \r\nOK\r\ntinyos > ")
        self.assertEqual(self.t.editor.resident, {"another"})
        self.type("unload another\r")
        self.receive(b"unload another\r\nEBUSY\r\ntinyos > ")
        self.assertEqual(self.t.editor.resident, {"another"})

    def test_listing_refresh_invalid_flag_no_images_and_errors(self):
        self.receive(st.PROMPT)
        self.type("ls -x\rhelp ls\r")
        self.assertFalse(self.tx)
        self.assertIn(b"Usage: ls [-l]", self.screen)
        self.type("ls -l\r")
        self.receive(b"apps\r\napp code=64 data=0 CRC32=0x12345678 ready name=onlyboard\r\ntinyos > ")
        self.assertIn(b"onlyboard", self.screen)
        self.screen.clear()
        self.type("ls\r")
        self.receive(b"apps\r\nblink stopped\r\nNo app - use load <path>\r\ntinyos > ")
        self.assertNotIn(b"onlyboard", self.screen)
        self.assertNotIn(b"No app", self.screen)
        self.assertIn(b"blink", self.screen)
        self.assertFalse(self.t.editor.resident)
        self.screen.clear()
        self.type("ls -l\r")
        self.receive(b"apps\r\nEIO\r\ntinyos > ")
        self.assertIn(b"EIO", self.screen)
        self.assertNotIn(b"SOURCE", self.screen)
        self.assertTrue(self.screen.endswith(st.PROMPT))

    def test_all_examples_launch_by_name_and_daemons_keep_the_prompt(self):
        self.receive(st.PROMPT)
        with patch.dict(os.environ, TINYOS_PROGRAMS=""):
            programs = st.programs()
            expected = "arithmetic dice fib matmul prime sort state sum switches triangular wait"
            for name in expected.split():
                with self.subTest(name=name):
                    command = name + " &" if name in ("dice", "wait") else name
                    self.assertEqual(self.t.dispatch(name), ("program", (programs[name], command)))
            for name in ("dice", "wait"):
                for cmd in (name + " &", "run " + name):
                    self.assertEqual(self.t.dispatch(cmd), ("program", (programs[name], cmd)))
                self.type(f"time {name}\r")
                self.assertIn(b"Omit time", self.screen)
            self.assertFalse(self.tx)
            self.assertEqual(self.t.dispatch("sum"), ("program", (programs["sum"], "sum")))
            self.assertEqual(self.t.dispatch("run sum"), ("program", (programs["sum"], "run sum")))
            for name in st.BUILTINS:
                self.type(name + "\r")
                self.assertEqual(self.tx[-1], f"run {name}\r".encode())
                self.receive(f"run {name}\r\nPID 1\r\ntinyos > ".encode())

    def test_custom_override_uses_its_own_launch_policy(self):
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, TINYOS_PROGRAMS=folder):
            path = Path(folder) / "wait.c"
            path.write_text("int main(void) { return 1; }\n")
            self.assertEqual(self.t.dispatch("wait"), ("program", (path, "wait")))
            path.write_text("/* tinyos: background */\nint main(void) { return 2; }\n")
            self.assertEqual(self.t.dispatch("wait 2"), ("program", (path, "wait 2 &")))

    def test_appinfo_restores_completion_after_reattach(self):
        self.receive(st.PROMPT)
        self.type("appinfo\r")
        self.receive(b"appinfo\r\napp code=64 data=0 CRC32=0x12345678 ready name=sum\r\ntinyos > ")
        self.type("run su\t")
        self.assertEqual(self.t.editor.line, "run sum ")
        self.type("\x15apps\r")
        self.receive(b"apps\r\nNo app - use load <path>\r\ntinyos > ")
        self.assertIsNone(self.t.editor.loaded_app)
        self.type("appinfo\r")
        self.receive(b"appinfo\r\nbank 0 app code=64 data=0 PID 1 name=baseprog\r\n"
                     b"bank 2 app code=32 data=0 ready name=otherprog\r\ntinyos > ")
        self.type("run base\t")
        self.assertEqual(self.t.editor.line, "run baseprog ")
        self.type("\x15time otherp\t")
        self.assertEqual(self.t.editor.line, "time otherprog ")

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
    def test_background_then_matrix_then_foreground_and_failed_launch(self):
        term, sent = MagicMock(), []
        port = term.serial
        wire = bytearray(b"TinyOS Live v1.5\r\ntinyos > ")
        screen = bytearray()
        term.console.write_bytes.side_effect = screen.extend
        type(port).in_waiting = PropertyMock(side_effect=lambda: len(wire))
        slots = iter([7, 3, 3, 0])
        compiler = MagicMock()
        compiler.ProgramTooLarge = type("ProgramTooLarge", (RuntimeError,), {})

        def packet(name, slot):
            body = struct.pack("<BB14sI", 2, slot << 2, name.encode(), 0x13)
            return struct.pack("<4sIII", b"AP03", 4, 0, zlib.crc32(body)) + body

        def compile_cached(path, slot):
            if path.stem == "matmul" and slot:
                raise compiler.ProgramTooLarge("too large")
            return packet(path.stem, slot)

        def read(n):
            result = bytes(wire[:n])
            del wire[:n]
            return result

        def write(data):
            sent.append(data)
            if data.startswith(b"slots "):
                mask = next(slots)
                wire.extend(data + f"\nBANKS {mask} {mask} 0 0\r\ntinyos > ".encode())
            elif data.startswith(b"load "):
                wire.extend(data + b"\nAPP READY\r\n")
            elif data.startswith(b"AP03"):
                wire.extend(b"APP OK\r\ntinyos > ")
            else:
                wire.extend(data + b"\n" + {
                    b"prime 1000000 &\r": b"PID 1\r\n",
                    b"matmul 1 2 1 12 -3,4\r": b"5\r\n",
                    b"time fib 10\r": b"55\r\nTime 123 cycles (2 us)\r\n",
                    b"ps\r": b"4/4 used\r\n",
                }[data] + st.PROMPT)
            return len(data)

        compiler.compile_cached.side_effect = compile_cached
        port.write.side_effect, port.read.side_effect = write, read
        commands = "prime 1000000 &\rmm\r1 2 1\r1 2\r-3\r4\rtime fib 10\rsort 3 1 4 2\rps\rexit\r"
        with patch.dict(sys.modules, compile_local=compiler), \
                patch.object(st, "console_mode", return_value=nullcontext()), \
                patch.object(st, "read_key", side_effect=commands):
            st.interact(term, download.AppKeys(term), download._write_all)
        self.assertEqual(sent, [
            b"slots prime\r", b"load 2 prime\r", packet("prime", 2), b"prime 1000000 &\r",
            b"slots matmul\r", b"load 0 matmul\r", packet("matmul", 0), b"matmul 1 2 1 12 -3,4\r",
            b"slots fib\r", b"load 1 fib\r", packet("fib", 1), b"time fib 10\r",
            b"slots sort\r", b"ps\r",
        ])
        self.assertIn(b"Time 123 cycles", screen)
        self.assertNotIn(b"APP READY", screen)
        self.assertTrue(any("ENOSPC" in c.args[0] for c in term.console.write.call_args_list))

    def _paste_while_busy(self, pasted, replies, *, frame=None, after="", during_compile=b""):
        """Hold fib's response until all pasted keys have reached the editor queue."""
        term = MagicMock()
        port = term.serial
        wire = bytearray(b"TinyOS Live v1.3\r\n" + st.PROMPT)
        sent, screen = [], bytearray()
        term.console.write_bytes.side_effect = screen.extend
        type(port).in_waiting = PropertyMock(side_effect=lambda: len(wire))

        def read(count):
            result = bytes(wire[:count])
            del wire[:count]
            return result

        def write(data):
            sent.append(data)
            if data != b"fib 10\r":
                wire.extend(replies[data])
            return len(data)

        def compile_app(path):
            self.assertEqual(path, Path("demo.app"))
            wire.extend(during_compile)
            return frame

        def keyboard():
            yield from "fib 10\r" + pasted
            self.assertEqual(sent, [b"fib 10\r"])
            wire.extend(b"fib 10\r\n55\r\ntinyos > ")
            yield None
            yield from after
            # A replayed command can enqueue a new reply during receive().
            # Give the event loop another iteration to consume it.
            for _ in range(len(replies)):
                if not wire:
                    break
                yield None
            self.fail("exit was lost or needed another keyboard event")

        port.read.side_effect, port.write.side_effect = read, write
        with patch.object(download, "read_app", side_effect=compile_app), \
                patch.object(st, "console_mode", return_value=nullcontext()), \
                patch.object(st, "read_key", side_effect=keyboard()):
            st.interact(term, download.AppKeys(term), download._write_all)
        self.assertFalse(wire)
        return sent, screen

    def test_queued_mm_rows_then_ps_then_exit(self):
        command = b"matmul 1 2 1 12 -3,4\r"
        replies = {command: command + b"\n5\r\ntinyos > ", b"ps\r": b"ps\r\n1/4 used\r\ntinyos > "}
        for eol in ("\r", "\r\n", "\n"):
            pasted = eol.join(["mm", "1 2 1", "1 2", "-3", "4", "ps", "exit", ""])
            sent, _ = self._paste_while_busy(pasted, replies)
            self.assertEqual(sent, [b"fib 10\r", command, b"ps\r"])

    def test_queued_mm_cancel_then_exit(self):
        sent, _ = self._paste_while_busy("mm\r\rexit\r", {})
        self.assertEqual(sent, [b"fib 10\r"])

    def test_queued_upload_name_completion_and_no_reentry_on_nested_prompt(self):
        body = struct.pack("<BB14s", 1, 0, b"sum") + b"1234"
        frame = struct.pack("<4sIII", b"AP02", 4, 0, zlib.crc32(body)) + body
        replies = {b"load\r": b"load\r\nAPP READY\r\n", frame: b"APP OK\r\ntinyos > ",
                   b"run sum \r": b"run sum \r\nPID 1\r\ntinyos > "}
        sent, screen = self._paste_while_busy(
            "load --full demo.app\rrun su\t\rexit\r", replies, frame=frame,
            during_compile=b"\r\n[PID 1] prime 10 exit 4\r\ntinyos > ")
        self.assertIn(b"[PID 1] prime 10 exit 4", screen)
        self.assertEqual(sent, [b"fib 10\r", b"load\r", frame, b"run sum \r"])

    def test_rejected_upload_never_starts_old_program_and_recovers_at_prompt(self):
        frame = struct.pack("<4sIII", b"AP01", 4, 0, zlib.crc32(b"abcd")) + b"abcd"
        sent, screen = self._paste_while_busy(
            "load --full demo.app\rrun app\r",
            {b"load\r": b"load\r\nEBUSY\r\ntinyos > ", b"ps\r": b"ps\r\ntinyos > "},
            frame=frame, after="ps\rexit\r")
        self.assertIn(b"Cleared queued input", screen)
        self.assertEqual(sent, [b"fib 10\r", b"load\r", b"ps\r"])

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
                patch.object(st, "read_key", side_effect=list("\nload --full test.app\n\x1d")):
            st.interact(term, keys, download._write_all)
        self.assertEqual(sent, [b"\r", b"load\r", frame])
        read_app.assert_called_once_with(Path("test.app"))


if __name__ == "__main__":
    unittest.main()
