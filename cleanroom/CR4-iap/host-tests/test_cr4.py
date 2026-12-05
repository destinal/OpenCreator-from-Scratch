# SPDX-License-Identifier: MIT
"""CR4 tests against a simulated boot stage speaking XMODEM-1K with CRC-16.

UNVERIFIED wire format (cleanroom/QUESTIONS.md Q4): the simulator implements the dirty
room's expectation, not a recorded exchange. When the dirty room's vectors
(vectors/iap-*.json) arrive, replay them here instead. What is checked now is what CR4 fixes
for certain: the command line, the success line, the exit status, giving up in time, never
sending 'A', and refusing a bad HEX file.
Run: python3 -m unittest discover -s cleanroom/CR4-iap/host-tests
"""
import binascii
import os
import pty
import select
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import tty
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PART = os.path.dirname(HERE)
COMMON = os.path.join(os.path.dirname(PART), "common")
sys.path.insert(0, os.path.join(COMMON, "host-tests"))
from hexfile import hexfile  # noqa: E402

STX, EOT, ACK, NAK, CAN = 0x02, 0x04, 0x06, 0x15, 0x18
SUCCESS_STRINGS = ("STM32Write: success", "sendFileSuccessful", "finished successfully")


class BootStage(threading.Thread):
    """Receiver: 'Ready' banner, then 'C' once a second until a frame arrives."""

    def __init__(self, master, silent=False, nak_frames=(), cancel_at=None, mute_after=None):
        super().__init__(daemon=True)
        self.fd = master
        self.silent = silent
        self.nak_frames = set(nak_frames)   # NAK these frame numbers once
        self.cancel_at = cancel_at
        self.mute_after = mute_after
        self.received = bytearray()
        self.frames = 0
        self.rx = bytearray()               # everything the flasher sent
        self.done = False
        self.stop = False

    def read(self, n, timeout):
        out = b""
        end = time.monotonic() + timeout
        while len(out) < n and not self.stop:
            left = end - time.monotonic()
            if left <= 0:
                break
            r, _, _ = select.select([self.fd], [], [], min(left, 0.05))
            if r:
                try:
                    chunk = os.read(self.fd, n - len(out))
                except OSError:
                    break
                out += chunk
                self.rx += chunk
        return out

    def run(self):
        if self.silent:
            while not self.stop:
                self.read(1, 0.2)
            return
        os.write(self.fd, b"Ready\r\n")
        expect = 1
        nakked = set()
        os.write(self.fd, b"C")
        while not self.stop:
            h = self.read(1, 1.0)
            if not h:
                if not self.frames:
                    os.write(self.fd, b"C")  # still waiting for the first frame
                continue
            if h[0] == EOT:
                os.write(self.fd, bytes([ACK]))
                self.done = True
                return
            if h[0] != STX:
                continue
            rest = self.read(2 + 1024 + 2, 2.0)
            if len(rest) != 1028:
                os.write(self.fd, bytes([NAK]))
                continue
            blk, inv, data, crc = rest[0], rest[1], rest[2:1026], rest[1026:]
            if self.mute_after is not None and expect > self.mute_after:
                continue
            if self.cancel_at == expect:
                os.write(self.fd, bytes([CAN, CAN]))
                return
            ok = (blk ^ inv) == 0xFF and binascii.crc_hqx(data, 0) == int.from_bytes(crc, "big")
            if expect in self.nak_frames and expect not in nakked:
                nakked.add(expect)
                ok = False
            if not ok:
                os.write(self.fd, bytes([NAK]))
                continue
            if blk == expect & 0xFF:
                self.received += data
                self.frames += 1
                expect += 1
            os.write(self.fd, bytes([ACK]))


@unittest.skipUnless(shutil.which("cc"), "no C compiler")
class IAP(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build = tempfile.mkdtemp(prefix="cr4-build-")
        cls.exe = os.path.join(cls.build, "IAPCommand")
        if os.environ.get("OCFS_TEST_EXE"):  # e.g. the MIPS build run through qemu-user
            cls.exe = os.environ["OCFS_TEST_EXE"]
            return
        subprocess.run(["cc", "-O2", "-Wall", "-Wextra", "-Werror", "-I", COMMON, "-o", cls.exe,
                        os.path.join(PART, "iapcommand.c"), os.path.join(COMMON, "ihex.c"),
                        os.path.join(COMMON, "serial.c")], check=True)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.build, ignore_errors=True)

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="cr4-")
        self.master, self.slave = pty.openpty()
        tty.setraw(self.slave)
        self.tty = os.ttyname(self.slave)

    def tearDown(self):
        os.close(self.master)
        os.close(self.slave)
        shutil.rmtree(self.dir, ignore_errors=True)

    def flash(self, text, scale=None, **sim):
        path = os.path.join(self.dir, "eBoard.hex")
        with open(path, "w") as f:
            f.write(text)
        board = BootStage(self.master, **sim)
        board.start()
        env = dict(os.environ)
        if scale:
            env["OCFS_TIMEOUT_SCALE"] = str(scale)
        start = time.monotonic()
        r = subprocess.run([self.exe, path, self.tty], env=env, capture_output=True, text=True,
                           timeout=90)
        board.stop = True
        board.join(2)
        return r, board, time.monotonic() - start

    def image(self, n):
        return bytes((i * 13 + 5) & 0xFF for i in range(n))

    def assert_failed(self, r):
        self.assertNotEqual(r.returncode, 0)
        for s in SUCCESS_STRINGS:
            self.assertNotIn(s, r.stdout + r.stderr)

    def test_upload(self):
        img = self.image(5000)
        r, board, _ = self.flash(hexfile({0x08010000: img}))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn("STM32Write: success", r.stdout)
        self.assertTrue(board.done)
        self.assertEqual(board.frames, 5)
        self.assertEqual(bytes(board.received[:5000]), img)
        self.assertEqual(bytes(board.received[5000:]), b"\xff" * (5 * 1024 - 5000))
        self.assertEqual(board.rx[0], STX)          # the first byte sent is a frame, never 'A'
        self.assertNotIn(b"A", board.rx[:1])

    def test_levelboard_base(self):
        img = self.image(1024)
        r, board, _ = self.flash(hexfile({0x08004000: img}))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(board.frames, 1)
        self.assertEqual(bytes(board.received), img)

    def test_block_numbers_wrap(self):
        img = self.image(300 * 1024)
        r, board, _ = self.flash(hexfile({0x08010000: img}))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(bytes(board.received), img)

    def test_nak_is_retried(self):
        r, board, _ = self.flash(hexfile({0x08010000: self.image(4096)}), nak_frames=(1, 3))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(board.frames, 4)

    def test_board_cancels(self):
        r, _, _ = self.flash(hexfile({0x08010000: self.image(4096)}), cancel_at=2)
        self.assert_failed(r)
        self.assertIn("cancelled", r.stdout)

    def test_no_answer_gives_up_in_time(self):
        # the full 30 s wait, unscaled: within the specification's 60 s
        r, board, elapsed = self.flash(hexfile({0x08010000: self.image(64)}), silent=True)
        self.assert_failed(r)
        self.assertLess(elapsed, 60)
        self.assertNotIn(ord("A"), board.rx)

    def test_board_stops_answering(self):
        r, _, elapsed = self.flash(hexfile({0x08010000: self.image(8192)}), scale=10, mute_after=2)
        self.assert_failed(r)
        self.assertLess(elapsed, 10)

    def test_bad_hex_refused(self):
        text = hexfile({0x08010000: self.image(32)}).replace(":10", ":11", 1)
        r, board, _ = self.flash(text)
        self.assert_failed(r)
        self.assertIn("refused", r.stdout)
        self.assertEqual(bytes(board.rx), b"")


if __name__ == "__main__":
    unittest.main()
