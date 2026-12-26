"""Host-only tests. Run with python3 tests/system/test_download.py -v."""
import importlib.util
import os
from pathlib import Path
import struct
import sys
import unittest
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
import build_system
from download import ACK, NAK, READY, download, frame_from_elf, frame_from_images, led_test_frame


def minimal_elf(*, entry=0, data_addr=0x2000, data_name=b".data", flags=0,
                code=0x0000006F, ram_flags=3, ram_type=1, text_size=4):
    """An executable with repeated instructions and one initialized data word."""
    ident = b"\x7fELF\x01\x01\x01" + bytes(9)
    names = b"\0.text\0" + data_name + b"\0.shstrtab\0"
    header = ident + struct.pack("<HHIIIIIHHHHHH", 2, 243, 1, entry, 0, 52, flags,
                                 52, 0, 0, 40, 4, 3)
    offset = len(header) + 4 * 40
    text = struct.pack("<10I", 1, 1, 6, entry, offset, text_size, 0, 0, 4, 0)
    offset += text_size
    data = struct.pack("<10I", 7, ram_type, ram_flags, data_addr, offset, 4, 0, 0, 4, 0)
    tab = struct.pack("<10I", names.index(b".shstrtab"), 3, 0, 0, offset + 4, len(names),
                      0, 0, 1, 0)
    sequence = struct.pack("<I", code) * (text_size // 4)
    return header + bytes(40) + text + data + tab + sequence + struct.pack("<I", 0x12345678) + names


class FakePort:
    """Short writes and byte-at-a-time input expose frame and ACK boundary bugs."""
    def __init__(self, incoming, chunk=251):
        self.incoming = bytearray(incoming)
        self.outgoing = bytearray()
        self.chunk = chunk
        self.flushes = 0

    def read(self, n):
        data = bytes(self.incoming[:n])
        del self.incoming[:n]
        return data

    def write(self, data):
        self.outgoing.extend(data[:self.chunk])
        return min(self.chunk, len(data))

    def flush(self):
        self.flushes += 1


class ImageTests(unittest.TestCase):
    def test_imem_limits_and_harvard_overlap(self):
        self.assertEqual(frame_from_elf(minimal_elf(text_size=8192))[:4], b"RV01")
        for size in (8196, 16384):
            frame = frame_from_elf(minimal_elf(text_size=size))
            self.assertEqual(len(frame), 24592)
            self.assertEqual(frame[:12], struct.pack("<4sII", b"RV02", 16384, 8192))
            # Both physical memories use address 0x2000, with different values.
            self.assertEqual(frame[8204:8208], struct.pack("<I", 0x6f))
            self.assertEqual(frame[16396:16400], struct.pack("<I", 0x12345678))
            self.assertEqual(frame[16400:-4], bytes(8188))
            self.assertEqual(frame[-4:], struct.pack("<I", zlib.crc32(frame[:-4])))
        with self.assertRaises(ValueError):
            frame_from_elf(minimal_elf(text_size=16388))
        with self.assertRaises(ValueError):
            build_system._images(minimal_elf(entry=0x10000, text_size=4100), boot=True)

    def test_elf_addressing_and_padding(self):
        frame = frame_from_elf(minimal_elf())
        self.assertEqual(frame[:12], bytes.fromhex("52 56 30 31 00 20 00 00 00 20 00 00"))
        self.assertEqual(frame[12:20], bytes.fromhex("6f 00 00 00 13 00 00 00"))
        self.assertEqual(frame[8204:8212], bytes.fromhex("78 56 34 12 00 00 00 00"))
        self.assertEqual(frame[8212:-4], bytes(8184))
        self.assertEqual(frame[-4:], struct.pack("<I", zlib.crc32(frame[:-4])))

    def test_m_extension_instruction_accepted(self):
        frame = frame_from_elf(minimal_elf(code=0x02000033))
        self.assertEqual(frame[:4], b"RV01")

    def test_boot_constants_and_runtime_data(self):
        rom, ram = build_system._images(minimal_elf(entry=0x10000, data_addr=0,
                                                    data_name=b".rodata", ram_flags=2), boot=True)
        self.assertEqual(len(rom), 4096)
        self.assertEqual(ram[:4], bytes.fromhex("78 56 34 12"))
        self.assertEqual(ram[4:], bytes(16380))
        with self.assertRaises(ValueError):
            build_system._images(minimal_elf(entry=0x10000, data_addr=0x1000), boot=True)

    def test_bad_elf(self):
        for elf in [b"", minimal_elf()[:-1], minimal_elf(entry=0x10000),
                    minimal_elf(flags=1), minimal_elf(data_addr=0x1ffc),
                    minimal_elf(data_addr=0x2c00), minimal_elf(data_name=b".orphan"),
                    minimal_elf(data_addr=0x2c00, data_name=b".bss", ram_type=8),
                    minimal_elf(code=0x00010001)]:
            with self.subTest(elf=elf[:52]), self.assertRaises(ValueError):
                frame_from_elf(elf)
        self.assertEqual(frame_from_elf(minimal_elf(data_addr=0x2bfc))[11272:11276],
                         bytes.fromhex("78 56 34 12"))

    def test_led_vector_and_crc_error(self):
        frame = bytearray(led_test_frame())
        self.assertEqual(len(frame), 16400)
        self.assertEqual(frame[-4:], bytes.fromhex("8e f5 bf cc"))
        frame[8204] ^= 1
        self.assertEqual(zlib.crc32(frame[:-4]), 0x79D9036C)
        port = FakePort(READY)
        with self.assertRaises(ValueError):
            download(port, frame)
        self.assertEqual(port.outgoing, b"")

    def test_low_ram_is_never_sent(self):
        ram = b"x" * 8192 + bytes(8192)
        self.assertEqual(frame_from_images(bytes(8192), ram)[8204:-4], bytes(8192))
        with self.assertRaises(ValueError):
            frame_from_images(bytes(8192), ram[:8192])


class ProtocolTests(unittest.TestCase):
    frame = led_test_frame()

    def test_rv02_download_and_version_length_mismatches(self):
        extended = frame_from_elf(minimal_elf(text_size=16384))
        port = FakePort(READY + ACK + b"next")
        self.assertEqual(download(port, extended), 1)
        self.assertEqual(port.outgoing, extended)
        self.assertEqual(port.incoming, b"next")
        for src, other in ((extended, self.frame), (self.frame, extended)):
            for left, right in ((0, 4), (4, 8), (0, 12)):
                body = bytearray(src[:-4])
                body[left:right] = other[left:right]
                # Valid CRC must not mask a wrong version, length or payload size.
                port = FakePort(READY + ACK)
                with self.assertRaises(ValueError):
                    download(port, body + struct.pack("<I", zlib.crc32(body)))
                self.assertEqual(port.outgoing, b"")

    def test_repeated_prompt_short_writes_and_console_boundary(self):
        prompt = b"TinyOS\r\n> "
        port = FakePort(b"earlier console output\n" + READY * 2 + ACK + prompt)
        self.assertEqual(download(port, self.frame), 1)
        self.assertEqual(port.incoming, prompt)
        self.assertEqual(port.outgoing, self.frame)
        self.assertEqual(port.flushes, 1)

    def test_retry_twice_after_nak(self):
        port = FakePort((READY + NAK) * 2 + READY + ACK)
        self.assertEqual(download(port, self.frame), 3)
        self.assertEqual(port.outgoing, self.frame * 3)

    def test_retry_limit(self):
        port = FakePort((READY + NAK) * 3 + READY + ACK)
        with self.assertRaisesRegex(OSError, "three attempts"):
            download(port, self.frame)
        self.assertEqual(port.outgoing, self.frame * 3)

    def test_no_blind_retry_or_writes_without_ready(self):
        for stream, sends in [(b"NOTREADY\r\n", 0), (b"READY\n", 0),
                              (READY, 1), (READY + NAK, 1), (READY + b"bad" + READY, 1)]:
            with self.subTest(stream=stream):
                port = FakePort(stream)
                with self.assertRaises(OSError):
                    download(port, self.frame, ready_timeout=0.01, reply_timeout=0.01)
                self.assertEqual(port.outgoing, self.frame * sends)

    def test_write_stall(self):
        port = FakePort(READY, chunk=0)
        with self.assertRaisesRegex(TimeoutError, "write stalled"):
            download(port, self.frame)

    @unittest.skipUnless(os.name == "posix" and importlib.util.find_spec("serial"),
                         "needs a POSIX pseudo-terminal and pySerial")
    def test_pyserial_link(self):
        import pty
        import select
        import serial
        from concurrent.futures import ThreadPoolExecutor

        master, slave = pty.openpty()
        try:
            with serial.Serial(os.ttyname(slave), 115200, timeout=0.05, write_timeout=3,
                               exclusive=True) as port, ThreadPoolExecutor(1) as pool:
                result = pool.submit(download, port, self.frame, ready_timeout=1)
                os.write(master, READY)
                received = bytearray()
                while len(received) < len(self.frame):
                    self.assertTrue(select.select([master], [], [], 2)[0])
                    received.extend(os.read(master, 4096))
                self.assertEqual(received, self.frame)
                os.write(master, ACK + b"ps> ")
                self.assertEqual(result.result(timeout=2), 1)
                self.assertEqual(port.read(4), b"ps> ")
        finally:
            os.close(master)
            os.close(slave)


if __name__ == "__main__":
    unittest.main()
