# SPDX-License-Identifier: MIT
"""CR4 test vectors (cleanroom/CR4-iap.md, amendment A1) against a stand-in boot stage on a
pseudo-terminal: the frame vectors (iap-16, iap-1500, iap-2048) and exchanges A-E, plus the
replacement's own refusals (bad checksum, gap in the image).
Run: python3 -m unittest discover -s cleanroom/CR4-iap/host-tests
OCFS_TEST_EXE=<program> runs another build (e.g. the MIPS one through qemu-user).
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

ACK, NAK, DECLINE, EOT = 0x06, 0x15, 0x07, 0x04
SUCCESS_STRINGS = ("STM32Write: success", "sendFileSuccessful", "finished successfully")

IAP_16_HEX = ":020000040801F1\n:10000000000102030405060708090A0B0C0D0E0F78\n:00000001FF\n"
IAP_1500 = bytes((7 * i + 3) % 256 for i in range(1500))
IAP_2048 = bytes(i % 256 for i in range(2048))

# (image, frame) -> (bytes 0-3, CRC bytes, last 6 bytes), from A1's table
FRAME_VECTORS = {
    ("iap-16", 0): ("01 00 10 00", "8e 7e", "ff ff ff ff 8e 7e"),
    ("iap-1500", 0): ("01 00 00 04", "e2 7b", "e7 ee f5 fc e2 7b"),
    ("iap-1500", 1): ("01 01 dc 01", "61 46", "ff ff ff ff 61 46"),
    ("iap-2048", 0): ("01 00 00 04", "e0 c2", "fc fd fe ff e0 c2"),
    ("iap-2048", 1): ("01 01 00 04", "e0 c2", "fc fd fe ff e0 c2"),
}


def hx(s):
    return bytes.fromhex(s.replace(" ", ""))


class Board(threading.Thread):
    """Stand-in boot stage: banner, then answers as the case says; records everything."""

    def __init__(self, master, connect=ACK, silent=False, nak_once=(), eot_answer=True):
        super().__init__(daemon=True)
        self.fd = master
        self.connect = connect
        self.silent = silent
        self.nak_once = set(nak_once)
        self.eot_answer = eot_answer
        self.rx = bytearray()
        self.events = []        # ("C", t) / ("frame", bytes) / ("eot",)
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
        if not self.silent:
            time.sleep(0.5)          # the banner comes while the flasher waits its first second
            os.write(self.fd, b"Ready\r\n")
        nakked = set()
        while not self.stop:
            b = self.read(1, 0.2)
            if not b:
                continue
            c = b[0]
            if c == ord("C"):
                self.events.append(("C", time.monotonic()))
                if not self.silent:
                    os.write(self.fd, bytes([self.connect]))
            elif c == 0x01:
                rest = self.read(1029, 3.0)
                frame = b + rest
                self.events.append(("frame", frame))
                blk = frame[1]
                if blk in self.nak_once and blk not in nakked:
                    nakked.add(blk)
                    os.write(self.fd, bytes([NAK]))
                else:
                    os.write(self.fd, bytes([ACK]))
            elif c == EOT:
                self.events.append(("eot",))
                if self.eot_answer:
                    os.write(self.fd, bytes([ACK]))

    def frames(self):
        return [e[1] for e in self.events if e[0] == "frame"]


@unittest.skipUnless(shutil.which("cc") or os.environ.get("OCFS_TEST_EXE"), "no C compiler")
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

    def flash(self, text, **board):
        path = os.path.join(self.dir, "board.hex")
        with open(path, "w") as f:
            f.write(text)
        b = Board(self.master, **board)
        b.start()
        start = time.monotonic()
        r = subprocess.run([self.exe, path, self.tty], capture_output=True, text=True, timeout=90)
        elapsed = time.monotonic() - start
        time.sleep(0.2)
        b.stop = True
        b.join(2)
        return r, b, elapsed

    def no_success(self, r):
        for s in SUCCESS_STRINGS:
            self.assertNotIn(s, r.stdout + r.stderr)

    def check_frames(self, name, frames, image):
        for n, frame in enumerate(frames):
            self.assertEqual(len(frame), 1030)
            want = FRAME_VECTORS.get((name, n))
            if want:
                self.assertEqual(frame[:4], hx(want[0]), (name, n))
                self.assertEqual(frame[1028:], hx(want[1]), (name, n))
                self.assertEqual(frame[-6:], hx(want[2]), (name, n))
            # the payload is the image's block, padded with 0xFF
            block = image[n * 1024:(n + 1) * 1024]
            self.assertEqual(frame[4:4 + len(block)], block)
            self.assertEqual(frame[4 + len(block):1028], b"\xff" * (1024 - len(block)))
            crc = binascii.crc_hqx(frame[4:1028], 0)
            self.assertEqual(frame[1028:], crc.to_bytes(2, "little"))

    def test_crc_check_value(self):
        self.assertEqual(binascii.crc_hqx(b"123456789", 0), 0x31C3)

    def test_a_iap16(self):
        r, b, _ = self.flash(IAP_16_HEX)
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn("sendFileSuccessful", r.stdout)
        self.assertIn("STM32Write: success", r.stdout)
        self.assertIn("Ready", r.stdout)                     # the banner is shown
        self.assertEqual(b.rx[:1], b"C")                     # nothing before the connect
        self.assertEqual(len(b.frames()), 1)
        self.check_frames("iap-16", b.frames(), bytes(range(16)))
        self.assertEqual(b.events[-1], ("eot",))
        self.assertEqual(bytes(b.rx), b"C" + b.frames()[0] + bytes([EOT]))  # nothing else sent

    def test_a_iap1500(self):
        r, b, _ = self.flash(hexfile({0x08010000: IAP_1500}))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(len(b.frames()), 2)
        self.check_frames("iap-1500", b.frames(), IAP_1500)

    def test_a_iap2048(self):
        r, b, _ = self.flash(hexfile({0x08004000: IAP_2048}))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(len(b.frames()), 2)
        self.check_frames("iap-2048", b.frames(), IAP_2048)
        self.assertNotIn(ord("A"), b.rx[:1])

    def test_block_number_wraps(self):
        image = bytes((i * 13) & 0xFF for i in range(300 * 1024))
        r, b, _ = self.flash(hexfile({0x08010000: image}))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual([f[1] for f in b.frames()], [n & 0xFF for n in range(300)])
        self.check_frames("big", b.frames(), image)

    def test_b_nak_once(self):
        r, b, _ = self.flash(hexfile({0x08010000: IAP_1500}), nak_once=(0,))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual([f[1] for f in b.frames()], [0, 0, 1])
        self.assertEqual(b.frames()[0], b.frames()[1])
        self.assertIn("STM32Write: success", r.stdout)

    def test_c_declined(self):
        r, b, _ = self.flash(IAP_16_HEX, connect=DECLINE)
        self.assertEqual(r.returncode, 0)
        self.assertIn("declined", r.stdout)
        self.assertEqual(b.frames(), [])
        self.no_success(r)

    def test_d_no_answer(self):
        r, b, elapsed = self.flash(IAP_16_HEX, silent=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("did not answer", r.stdout)
        self.no_success(r)
        cs = [e[1] for e in b.events if e[0] == "C"]
        self.assertEqual(len(cs), 4)
        for a, c in zip(cs, cs[1:]):
            self.assertAlmostEqual(c - a, 5.0, delta=0.6)
        self.assertLess(elapsed, 30)
        self.assertEqual(b.frames(), [])

    def test_e_no_eot_answer(self):
        r, b, _ = self.flash(IAP_16_HEX, eot_answer=False)
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn("sendFileSuccessful", r.stdout)
        self.assertNotIn("STM32Write: success", r.stdout)

    def test_bad_checksum_refused(self):
        r, b, _ = self.flash(IAP_16_HEX.replace("0F78", "0F79"))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("refused", r.stdout)
        self.no_success(r)
        self.assertEqual(bytes(b.rx), b"")

    def test_gap_refused(self):
        r, b, _ = self.flash(hexfile({0x08010000: b"\x01" * 32, 0x08010100: b"\x02" * 32}))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("gap", r.stdout)
        self.assertEqual(bytes(b.rx), b"")


if __name__ == "__main__":
    unittest.main()
