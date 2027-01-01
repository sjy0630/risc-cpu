"""Interactive program arguments, from the editor through the serial boundary."""
from contextlib import nullcontext
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, PropertyMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import download
import shell_terminal as st


class PromptTests(unittest.TestCase):
    def ask(self, name, command, keys, path=None):
        source = path or st.SOFTWARE / "programs" / (name + ".c")
        return st.read_program_command(MagicMock(), source, command, iter(keys).__next__)

    def test_bounds_retry_and_launch_modes(self):
        self.assertEqual(self.ask("fib", "time fib", "-1\r48\r2_1\r47\r"), "time fib 47")
        self.assertEqual(self.ask("prime", "prime &", "1000001\r0\r"), "prime 0 &")
        self.assertEqual(self.ask("sum", "run sum", "10001\r10000\r"), "run sum 10000")
        self.assertEqual(self.ask("arithmetic", "arithmetic", "65536\r17\r0\r4\r"),
                         "arithmetic 17 4")

    def test_variable_length_signed_list(self):
        keys = "1,,2\r" + "0 " * 12 + "\r2147483648\r-2147483648, 17 0,2147483647\r"
        self.assertEqual(self.ask("sort", "sort &", keys), "sort -2147483648 17 0 2147483647 &")
        self.assertEqual(self.ask("sort", "sort", "0 " * 11 + "\r"), "sort" + " 0" * 11)

    def test_matrix_command_includes_launch_options_in_budget(self):
        self.assertEqual(self.ask("matmul", "time matmul", "1 2 1\r1 -2\r3\r4\r"),
                         "time matmul 1 2 1 1,-2 34")
        self.assertEqual(self.ask("matmul", "matmul &", "1 1 1\r-7\r9\r"),
                         "matmul 1 1 1 -7 9 &")
        self.assertIsNone(self.ask("matmul", "time matmul", "1 8 29\r"))

    def test_no_input_on_explicit_arguments_or_custom_override(self):
        self.assertEqual(self.ask("sum", "sum 100", ""), "sum 100")
        self.assertEqual(self.ask("dice", "dice &", ""), "dice &")
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "sum.c"
            path.write_text("int main(void) { return 1; }\n")
            self.assertEqual(self.ask("sum", "sum", "", path), "sum")
            path.write_text("/* tinyos: input offset=-2..2 */\n")
            self.assertEqual(self.ask("sum", "sum", "-3\r-2\r", path), "sum -2")

    def test_no_silent_truncation_or_partial_submission(self):
        self.assertEqual(self.ask("sum", "sum", "0" * 256 + "\r123\r"), "sum 123")
        for cancel in ("\x03", "\r"):
            self.assertIsNone(self.ask("arithmetic", "arithmetic", "7\r" + cancel))

    def test_session_cancel_notice_retry_and_crlf_paste(self):
        term, wire, sent, screen = MagicMock(), bytearray(st.PROMPT), [], bytearray()
        port = term.serial
        term.console.write_bytes.side_effect = screen.extend
        type(port).in_waiting = PropertyMock(side_effect=lambda: len(wire))

        def read(n):
            data = bytes(wire[:n])
            del wire[:n]
            return data

        def send(_, data):
            sent.append(data)
            wire.extend(data + b"\nOK\r\n" + st.PROMPT)

        def keyboard():
            yield from "sum\r\n\x03arithmetic\r\n1"
            wire.extend(b"\r\n[PID 2] prime exit 0\r\n" + st.PROMPT)
            yield from "7\r\n0\r\n4\r\ntime fib\r\n30\r\nprime &\r\n1000\r\nexit\r\n"

        port.read.side_effect = read
        keys = download.AppKeys(term)
        with patch.object(keys, "prepare", side_effect=lambda path: path.stem) as prepare, \
                patch.object(st, "console_mode", return_value=nullcontext()), \
                patch.object(st, "read_key", side_effect=keyboard()):
            st.interact(term, keys, send)
        self.assertEqual(prepare.call_count, 3)
        self.assertEqual(sent, [b"arithmetic 17 4\r", b"time fib 30\r", b"prime 1000 &\r"])
        self.assertIn(b"[PID 2] prime exit 0", screen)
        self.assertIn(b"Enter an integer from 1 to 32767", screen)


if __name__ == "__main__":
    unittest.main()
