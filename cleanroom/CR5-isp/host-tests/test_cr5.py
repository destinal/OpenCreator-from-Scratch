# SPDX-License-Identifier: MIT
"""CR5 test vectors 2-4 (cleanroom/CR5-isp.md) against a simulated AN3155 bootloader.

The simulator is written from ST's AN3155 (public). It runs on a pseudo-terminal; the GPIOs
are plain files under a fake sysfs (OCFS_GPIO_SYSFS). Vector 1 (a real Kalico image on the
GD32H737, Klipper connecting afterwards) needs scribbler or a printer.
Run: python3 -m unittest discover -s cleanroom/CR5-isp/host-tests
"""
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
sys.path.insert(0, os.path.join(os.path.dirname(PART), "common", "host-tests"))
from hexfile import hexfile  # noqa: E402

ACK, NACK = 0x79, 0x1F


class Bootloader(threading.Thread):
    """AN3155 target: Get, Get Version, Get ID, Erase/Extended Erase, Write, Read, Go."""

    def __init__(self, master, erase=0x44, silent=False, corrupt_at=None):
        super().__init__(daemon=True)
        self.fd = master
        self.erase = erase
        self.silent = silent
        self.corrupt_at = corrupt_at
        self.flash = {}
        self.log = []      # (command name, details)
        self.synced = False
        self.stop = False

    def read(self, n, timeout=5.0):
        out = b""
        end = time.monotonic() + timeout
        while len(out) < n:
            left = end - time.monotonic()
            if left <= 0 or self.stop:
                raise TimeoutError
            r, _, _ = select.select([self.fd], [], [], min(left, 0.1))
            if r:
                try:
                    out += os.read(self.fd, n - len(out))
                except OSError:
                    raise TimeoutError
        return out

    def send(self, *b):
        os.write(self.fd, bytes(b))

    @staticmethod
    def xor(data):
        x = 0
        for b in data:
            x ^= b
        return x

    def address(self):
        a = self.read(5)
        if self.xor(a[:4]) != a[4]:
            self.send(NACK)
            return None
        self.send(ACK)
        return int.from_bytes(a[:4], "big")

    def run(self):
        try:
            self.serve()
        except TimeoutError:
            pass

    def serve(self):
        while not self.stop:
            try:
                c = self.read(1, timeout=0.2)[0]
            except TimeoutError:
                continue
            if self.silent:
                continue
            if not self.synced:
                if c == 0x7F:
                    self.synced = True
                    self.log.append(("sync",))
                    self.send(ACK)
                continue
            if c == 0x7F:
                self.send(NACK)
                continue
            if self.read(1)[0] != c ^ 0xFF:
                self.send(NACK)
                continue
            if c == 0x00:
                cmds = [0x00, 0x01, 0x02, 0x11, 0x21, 0x31, self.erase, 0x63, 0x73, 0x82, 0x92]
                self.log.append(("get",))
                self.send(ACK, len(cmds), 0x31, *cmds, ACK)
            elif c == 0x01:
                self.log.append(("get_version",))
                self.send(ACK, 0x31, 0x00, 0x00, ACK)
            elif c == 0x02:
                self.log.append(("get_id",))
                self.send(ACK, 0x01, 0x04, 0x30, ACK)
            elif c in (0x43, 0x44) and c == self.erase:
                self.send(ACK)
                if c == 0x44:
                    p = self.read(3)
                    ok = p == b"\xff\xff\x00"
                else:
                    p = self.read(2)
                    ok = p == b"\xff\x00"
                self.log.append(("erase", c, ok))
                if ok:
                    self.flash.clear()
                self.send(ACK if ok else NACK)
            elif c == 0x31:
                self.send(ACK)
                a = self.address()
                if a is None:
                    continue
                n = self.read(1)[0] + 1
                data = self.read(n)
                chk = self.read(1)[0]
                ok = self.xor(bytes([n - 1]) + data) == chk and n % 4 == 0 and n <= 256
                self.log.append(("write", a, n, ok))
                if ok:
                    for i, b in enumerate(data):
                        if self.corrupt_at == a + i:
                            b ^= 1
                        self.flash[a + i] = b
                self.send(ACK if ok else NACK)
            elif c == 0x11:
                self.send(ACK)
                a = self.address()
                if a is None:
                    continue
                nb = self.read(2)
                if nb[0] ^ nb[1] != 0xFF:
                    self.send(NACK)
                    continue
                n = nb[0] + 1
                self.log.append(("read", a, n))
                self.send(ACK, *[self.flash.get(a + i, 0xFF) for i in range(n)])
            elif c == 0x21:
                self.send(ACK)
                a = self.address()
                self.log.append(("go", a))
            else:
                self.send(NACK)


@unittest.skipUnless(shutil.which("cc"), "no C compiler")
class ISP(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build = tempfile.mkdtemp(prefix="cr5-build-")
        cls.exe = os.path.join(cls.build, "ISPCommand")
        if os.environ.get("OCFS_TEST_EXE"):  # e.g. the MIPS build run through qemu-user
            cls.exe = os.environ["OCFS_TEST_EXE"]
            return
        subprocess.run(["cc", "-O2", "-Wall", "-Wextra", "-Werror", "-I", COMMON, "-o", cls.exe,
                        os.path.join(PART, "ispcommand.c"), os.path.join(COMMON, "ihex.c"),
                        os.path.join(COMMON, "serial.c")], check=True)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.build, ignore_errors=True)

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="cr5-")
        self.gpio = os.path.join(self.dir, "gpio")
        os.makedirs(self.gpio)
        open(os.path.join(self.gpio, "export"), "w").close()
        for n in (49, 50):
            d = os.path.join(self.gpio, "gpio%d" % n)
            os.makedirs(d)
            for f, v in (("direction", "in"), ("value", "0")):
                with open(os.path.join(d, f), "w") as fh:
                    fh.write(v)
        self.master, slave = pty.openpty()
        tty.setraw(slave)
        self.tty = os.ttyname(slave)
        self.slave = slave

    def tearDown(self):
        os.close(self.master)
        os.close(self.slave)
        shutil.rmtree(self.dir, ignore_errors=True)

    def gpio_value(self, n):
        with open(os.path.join(self.gpio, "gpio%d" % n, "value")) as f:
            return f.read().strip()

    def flash(self, records, **sim):
        hexpath = os.path.join(self.dir, "mainBoardGD.hex")
        with open(hexpath, "w") as f:
            f.write(records)
        bl = Bootloader(self.master, **sim)
        bl.start()
        env = dict(os.environ, OCFS_GPIO_SYSFS=self.gpio)
        start = time.monotonic()
        r = subprocess.run([self.exe, hexpath, self.tty, "115200"], env=env,
                           capture_output=True, text=True, timeout=60)
        bl.stop = True
        bl.join(2)
        return r, bl, time.monotonic() - start

    def test_v4_byte_stream_16_bytes(self):
        data = bytes(range(16))
        r, bl, _ = self.flash(hexfile({0x08000000: data}))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("finished successfully", r.stdout)
        self.assertEqual(bl.log, [("sync",), ("get",), ("get_version",), ("get_id",),
                                  ("erase", 0x44, True), ("write", 0x08000000, 16, True),
                                  ("read", 0x08000000, 16)])
        self.assertEqual(bytes(bl.flash[0x08000000 + i] for i in range(16)), data)
        self.assertEqual((self.gpio_value(50), self.gpio_value(49)), ("0", "1"))

    def test_v1_like_larger_image(self):
        image = bytes((i * 7 + 3) & 0xFF for i in range(70000)) + b"\x01\x02"  # length not /4
        r, bl, _ = self.flash(hexfile({0x08000000: image}))
        self.assertEqual(r.returncode, 0, r.stdout)
        got = bytes(bl.flash.get(0x08000000 + i, 0xFF) for i in range(len(image)))
        self.assertEqual(got, image)
        writes = [e for e in bl.log if e[0] == "write"]
        self.assertTrue(all(e[2] <= 256 and e[2] % 4 == 0 for e in writes))
        self.assertEqual(writes[-1][2], (len(image) % 256 + 3) // 4 * 4)  # padded to 4

    def test_legacy_erase(self):
        r, bl, _ = self.flash(hexfile({0x08000000: b"\x11" * 32}), erase=0x43)
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn(("erase", 0x43, True), bl.log)

    def test_gaps_are_not_written(self):
        r, bl, _ = self.flash(hexfile({0x08000000: b"\x22" * 8, 0x08001000: b"\x33" * 8}))
        self.assertEqual(r.returncode, 0, r.stdout)
        writes = [(e[1], e[2]) for e in bl.log if e[0] == "write"]
        self.assertEqual(writes, [(0x08000000, 256), (0x08001000, 8)])

    def test_v2_no_answer(self):
        r, bl, elapsed = self.flash(hexfile({0x08000000: b"\x01" * 16}), silent=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertLess(elapsed, 30)
        for s in ("finished successfully", "STM32Write: success", "sendFileSuccessful"):
            self.assertNotIn(s, r.stdout + r.stderr)
        self.assertIn("no answer", r.stdout)
        self.assertEqual(self.gpio_value(50), "1")  # BOOT0 left high

    def test_v3_bad_checksum_refused(self):
        bad = hexfile({0x08000000: b"\x01" * 16})
        lines = bad.splitlines()
        lines[1] = lines[1][:-2] + ("%02X" % ((int(lines[1][-2:], 16) + 1) & 0xFF))
        r, bl, _ = self.flash("\n".join(lines) + "\n")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("checksum", r.stdout)
        self.assertEqual(bl.log, [])
        self.assertEqual((self.gpio_value(50), self.gpio_value(49)), ("0", "0"))  # untouched
        with open(os.path.join(self.gpio, "gpio50", "direction")) as f:
            self.assertEqual(f.read(), "in")

    def test_verify_failure(self):
        r, bl, _ = self.flash(hexfile({0x08000000: b"\x44" * 16}), corrupt_at=0x08000005)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("verify failed at 0x08000005", r.stdout)
        self.assertNotIn("finished successfully", r.stdout)
        self.assertEqual(self.gpio_value(50), "1")


if __name__ == "__main__":
    unittest.main()
