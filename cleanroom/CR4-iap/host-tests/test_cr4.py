# SPDX-License-Identifier: MIT
"""CR4 test vectors (cleanroom/CR4-iap.md, amendments A1 and A2) against a stand-in boot
stage on a pseudo-terminal: A1's frame vectors (iap-16, iap-1500, iap-2048) and exchanges A-E;
A2's images with gaps (F iap-gap-in-block, G iap-gap-across: the gap is sent as 0xFF), H
(iap-wrap) and I; and the refusals (bad checksum, no data, data below the first data record,
more than 512 KiB).
Exchange I uses OpenCreator's eBoard.hex, heaterBoard.hex and levelBoard.hex when
OPENCREATOR_FS points at a checkout of opencreator-fs; without it, images of our own with
the shape A2 gives for them (40, 32 and 30 frames, the eBoard's two-byte gap at 0x08019B5E,
a type 05 record).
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
IAP_GAP_HEAD = bytes((3 * i + 5) % 256 for i in range(1008))
IAP_GAP_TAIL = bytes((11 * j + 5) % 256 for j in range(490))
IAP_WRAP = bytes((29 * i + 5) % 256 for i in range(300 * 1024 + 100))
START_RECORD = ":0400000508010000EE\n"     # type 05 (start address), ignored


def with_start_record(text):
    """The HEX text with a type 05 record before its end record, as OpenCreator's builds."""
    lines = text.splitlines()
    return "\n".join(lines[:-1] + [START_RECORD.strip(), lines[-1]]) + "\n"


FRAME_VECTORS = {
    ("iap-16", 0): ("01 00 10 00", "8e 7e", "ff ff ff ff 8e 7e"),
    ("iap-1500", 0): ("01 00 00 04", "e2 7b", "e7 ee f5 fc e2 7b"),
    ("iap-1500", 1): ("01 01 dc 01", "61 46", "ff ff ff ff 61 46"),
    ("iap-2048", 0): ("01 00 00 04", "e0 c2", "fc fd fe ff e0 c2"),
    ("iap-2048", 1): ("01 01 00 04", "e0 c2", "fc fd fe ff e0 c2"),
    # A2 (bytes 0-3 and the CRC; the last 6 bytes follow from them)
    ("iap-gap-in-block", 0): ("01 00 00 04", "8f 0d", None),
    ("iap-gap-in-block", 1): ("01 01 dc 01", "c1 58", None),
    ("iap-gap-across", 0): ("01 00 00 04", "96 e0", None),
    ("iap-gap-across", 1): ("01 01 fa 01", "22 20", None),
    ("iap-wrap", 256): ("01 00 00 04", None, None),
    ("iap-wrap", 300): ("01 2c 64 00", "d9 5f", None),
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
                if want[1]:
                    self.assertEqual(frame[1028:], hx(want[1]), (name, n))
                if want[2]:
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

    def good(self, r, b, frames):
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn("sendFileSuccessful", r.stdout)
        self.assertIn("STM32Write: success", r.stdout)
        self.assertEqual(len(b.frames()), frames)
        self.assertEqual(b.events[-1], ("eot",))
        self.assertEqual(bytes(b.rx), b"C" + b"".join(b.frames()) + bytes([EOT]))

    def test_f_gap_in_block(self):
        r, b, _ = self.flash(hexfile({0x08010000: IAP_GAP_HEAD, 0x08010000 + 1010: IAP_GAP_TAIL}))
        self.good(r, b, 2)
        image = IAP_GAP_HEAD + b"\xff\xff" + IAP_GAP_TAIL
        self.assertEqual(len(image), 1500)
        self.check_frames("iap-gap-in-block", b.frames(), image)
        self.assertEqual(b.frames()[0][4 + 1008:4 + 1010], b"\xff\xff")

    def test_g_gap_across_blocks(self):
        r, b, _ = self.flash(hexfile({0x08010000: IAP_GAP_HEAD, 0x08010000 + 1040: IAP_GAP_TAIL}))
        self.good(r, b, 2)
        image = IAP_GAP_HEAD + b"\xff" * 32 + IAP_GAP_TAIL
        self.check_frames("iap-gap-across", b.frames(), image)
        self.assertEqual(b.frames()[0][4 + 1008:4 + 1024], b"\xff" * 16)
        self.assertEqual(b.frames()[1][4:4 + 16 + 490], b"\xff" * 16 + IAP_GAP_TAIL)

    def test_h_block_number_wraps(self):
        r, b, _ = self.flash(hexfile({0x08010000: IAP_WRAP}))
        self.good(r, b, 301)
        self.assertEqual([f[1] for f in b.frames()], list(range(256)) + list(range(45)))
        self.check_frames("iap-wrap", b.frames(), IAP_WRAP)

    def test_i_shaped_like_opencreators_builds(self):
        """Our own images with the shape A2 gives for OpenCreator's three builds."""
        gap = 0x08019B5E - 0x08010000
        ebody = bytes((5 * i + 1) % 256 for i in range(40 * 1024 - 300))
        cases = (
            ("eBoard", {0x08010000: ebody[:gap], 0x08010000 + gap + 2: ebody[gap + 2:]},
             ebody[:gap] + b"\xff\xff" + ebody[gap + 2:], 40),
            ("heaterBoard", {0x08010000: ebody[:32 * 1024 - 8]}, ebody[:32 * 1024 - 8], 32),
            ("levelBoard", {0x08004000: ebody[:29 * 1024 + 1]}, ebody[:29 * 1024 + 1], 30),
        )
        for name, segments, image, frames in cases:
            self.tearDown()
            self.setUp()
            r, b, _ = self.flash(with_start_record(hexfile(segments)))
            self.good(r, b, frames)
            self.check_frames(name, b.frames(), image)

    @unittest.skipUnless(os.environ.get("OPENCREATOR_FS"), "OPENCREATOR_FS not set")
    def test_i_opencreators_builds(self):
        root = os.environ["OPENCREATOR_FS"]
        for name, frames in (("eBoard", 40), ("heaterBoard", 32), ("levelBoard", 30)):
            for sub in ("mcu-firmware", "fs/usr/data/opencreator/mcu-firmware"):
                path = os.path.join(root, sub, name + ".hex")
                if os.path.exists(path):
                    break
            else:
                self.fail("no %s.hex under %s" % (name, root))
            with open(path) as f:
                text = f.read()
            self.tearDown()
            self.setUp()
            r, b, _ = self.flash(text)
            self.good(r, b, frames)
            for n, frame in enumerate(b.frames()):
                self.assertEqual(frame[:2], bytes([1, n]))
                self.assertEqual(frame[1028:], binascii.crc_hqx(frame[4:1028], 0).to_bytes(2, "little"))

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

    def refused(self, text):
        r, b, _ = self.flash(text)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("refused", r.stdout)
        self.no_success(r)
        self.assertEqual(bytes(b.rx), b"")                   # nothing sent to the board
        return r

    def test_no_data_refused(self):
        self.refused(":020000040801F1\n:00000001FF\n")

    def test_data_below_the_first_record_refused(self):
        high = hexfile({0x08010100: b"\x02" * 32}).splitlines()[:-1]
        low = hexfile({0x08010000: b"\x01" * 32}).splitlines()
        r = self.refused("\n".join(high + low) + "\n")
        self.assertIn("below", r.stdout)

    def test_records_out_of_order_above_the_first_are_taken(self):
        a, b_, c = b"\x01" * 32, b"\x02" * 32, b"\x03" * 32
        first = hexfile({0x08010000: a}).splitlines()[:-1]
        third = hexfile({0x08010040: c}).splitlines()[:-1]
        second = hexfile({0x08010020: b_}).splitlines()
        r, b, _ = self.flash("\n".join(first + third + second) + "\n")
        self.good(r, b, 1)
        self.check_frames("out-of-order", b.frames(), a + b_ + c)

    def test_longer_than_512k_refused(self):
        self.refused(hexfile({0x08010000: b"\x55" * (512 * 1024 + 1)}))

    def test_512k_is_taken_as_far_as_the_check_goes(self):
        # 512 KiB exactly is not refused (a silent board: it fails at the connect instead)
        r, b, _ = self.flash(hexfile({0x08010000: b"\x55" * 16, 0x08010000 + 512 * 1024 - 16: b"\x66" * 16}),
                             connect=DECLINE)
        self.assertEqual(r.returncode, 0)
        self.assertIn("declined", r.stdout)
        self.assertIn("512 frames", r.stdout)


if __name__ == "__main__":
    unittest.main()
