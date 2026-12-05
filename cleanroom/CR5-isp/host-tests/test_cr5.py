# SPDX-License-Identifier: MIT
"""CR5 test vectors 2-11 (cleanroom/CR5-isp.md with amendment A1) against a simulated AN3155
bootloader.

The simulator is written from ST's AN3155 (public). It runs on a pseudo-terminal. The GPIOs
are a fake sysfs (OCFS_GPIO_SYSFS, class FakeGpio): `export` and `unexport` are named pipes
a thread serves as the kernel would (making and removing gpioN with `direction` and `value`),
and it notes every change of a pin's level with its time, so the tests see the pin steps,
their 500 ms holds, the levels the pins are left at, and that both GPIOs are unexported
(vector 11). Vector 1 (a real Kalico image on the GD32H737, Klipper connecting afterwards)
needs scribbler or a printer.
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


class FakeGpio(threading.Thread):
    """/sys/class/gpio for GPIO 49 (reset, reads 1 until driven) and 50 (BOOT0, reads 0)."""

    START = {49: "1", 50: "0"}

    def __init__(self, root, exported=()):
        super().__init__(daemon=True)
        self.root = root
        os.makedirs(root)
        self.pipes = {}
        for name in ("export", "unexport"):
            path = os.path.join(root, name)
            os.mkfifo(path)
            self.pipes[name] = os.open(path, os.O_RDWR | os.O_NONBLOCK)
        self.level = {}          # pin -> last level seen
        self.changes = []        # (time, pin, level)
        self.exports = []        # ("export" / "unexport", pin)
        self.left = {}           # pin -> level when it was unexported
        self.stop = False
        for n in exported:
            self.make(n)

    def dir(self, n):
        return os.path.join(self.root, "gpio%d" % n)

    def make(self, n):
        if os.path.isdir(self.dir(n)):
            return
        os.makedirs(self.dir(n))
        for f, v in (("direction", "in"), ("value", self.START[n])):
            with open(os.path.join(self.dir(n), f), "w") as fh:
                fh.write(v)
        self.level[n] = self.START[n]

    def exists(self, n):
        return os.path.isdir(self.dir(n))

    def poll(self):
        for name, fd in self.pipes.items():
            try:
                text = os.read(fd, 256).decode()
            except BlockingIOError:
                continue
            for word in text.split():
                n = int(word)
                self.exports.append((name, n))
                if name == "export":
                    self.make(n)
                elif self.exists(n):
                    self.sample()
                    self.left[n] = self.level.pop(n)
                    shutil.rmtree(self.dir(n))
        self.sample()

    def sample(self):
        for n in list(self.level):
            try:
                with open(os.path.join(self.dir(n), "value")) as f:
                    v = f.read().strip()
            except OSError:
                continue
            if v in ("0", "1") and v != self.level[n]:
                self.level[n] = v
                self.changes.append((time.monotonic(), n, v))

    def run(self):
        while not self.stop:
            self.poll()
            time.sleep(0.002)
        self.poll()

    def close(self):
        self.stop = True
        self.join(2)
        for fd in self.pipes.values():
            os.close(fd)


class Bootloader(threading.Thread):
    """AN3155 target: Get, Get Version, Get ID, Erase/Extended Erase, Write, Read, Go."""

    def __init__(self, master, erase=0x44, silent=False, corrupt_at=None, bad_read_once=False,
                 nack_write_once=False):
        super().__init__(daemon=True)
        self.fd = master
        self.erase = erase
        self.silent = silent
        self.corrupt_at = corrupt_at
        self.bad_read_once = bad_read_once        # vector 9
        self.nack_write_once = nack_write_once    # vector 10
        self.raw = bytearray()                    # every byte received
        self.sync_times = []                      # when each 0x7F came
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
                    chunk = os.read(self.fd, n - len(out))
                except OSError:
                    raise TimeoutError
                out += chunk
                self.raw += chunk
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
            if c == 0x7F:
                self.sync_times.append(time.monotonic())
            if self.silent:
                continue
            if not self.synced:
                if c == 0x7F:
                    self.synced = True
                    self.log.append(("sync",))
                    self.send(ACK)
                continue
            if c == 0x7F:
                self.log.append(("sync again",))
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
                if ok and self.nack_write_once:
                    self.nack_write_once = False
                    ok = False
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
                data = [self.flash.get(a + i, 0xFF) for i in range(n)]
                if self.bad_read_once:
                    self.bad_read_once = False
                    data[0] ^= 0x80
                self.send(ACK, *data)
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
        self.gpio = None
        self.master, slave = pty.openpty()
        tty.setraw(slave)
        self.tty = os.ttyname(slave)
        self.slave = slave

    def tearDown(self):
        os.close(self.master)
        os.close(self.slave)
        shutil.rmtree(self.dir, ignore_errors=True)

    def flash(self, records, exported=(), **sim):
        hexpath = os.path.join(self.dir, "mainBoardGD.hex")
        with open(hexpath, "w") as f:
            f.write(records)
        self.gpio = FakeGpio(os.path.join(self.dir, "gpio"), exported)
        self.gpio.start()
        bl = Bootloader(self.master, **sim)
        bl.start()
        env = dict(os.environ, OCFS_GPIO_SYSFS=self.gpio.root)
        self.started = time.monotonic()
        r = subprocess.run([self.exe, hexpath, self.tty, "115200"], env=env,
                           capture_output=True, text=True, timeout=90)
        elapsed = time.monotonic() - self.started
        self.ended = time.monotonic()
        bl.stop = True
        bl.join(2)
        time.sleep(0.05)
        self.gpio.close()
        return r, bl, elapsed

    def released(self, boot0, reset):
        """Vector 11: neither GPIO is exported any more; the levels they were left at."""
        self.assertFalse(self.gpio.exists(49))
        self.assertFalse(self.gpio.exists(50))
        self.assertEqual((self.gpio.left.get(50), self.gpio.left.get(49)), (boot0, reset))

    def levels(self):
        """The pin changes as (pin, level), in order."""
        return [(n, v) for _, n, v in self.gpio.changes]

    ENTRY = [(50, "1"), (49, "0"), (49, "1")]
    EXIT = [(50, "0"), (49, "0"), (49, "1")]

    def stream(self, bl, erase, with_ids=True):
        """Vector 5/6: the bytes of a 16-byte flash."""
        data = bytes(range(16))
        chk = 0x0F
        for b in data:
            chk ^= b
        ids = bytes.fromhex("01FE02FD") if with_ids else b""
        return (bytes.fromhex("7F00FF") + ids + erase + bytes.fromhex("31CE0800000008") +
                bytes([0x0F]) + data + bytes([chk]) + bytes.fromhex("11EE08000000080FF0"))

    def test_v5_stream_extended_erase(self):
        r, bl, _ = self.flash(hexfile({0x08000000: bytes(range(16))}))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("finished successfully", r.stdout)
        self.assertEqual(bytes(bl.raw), self.stream(bl, bytes.fromhex("44BBFFFF00")))
        self.released("0", "1")

    def test_v6_stream_erase(self):
        r, bl, _ = self.flash(hexfile({0x08000000: bytes(range(16))}), erase=0x43)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(bytes(bl.raw), self.stream(bl, bytes.fromhex("43BCFF00")))
        self.released("0", "1")

    def test_v7_isp_1501(self):
        image = bytes((7 * i + 3) % 256 for i in range(1501))
        r, bl, _ = self.flash(hexfile({0x08000000: image}))
        self.assertEqual(r.returncode, 0, r.stdout)
        writes = [(e[1], e[2]) for e in bl.log if e[0] == "write"]
        self.assertEqual(writes, [(0x08000000 + 256 * i, 256) for i in range(5)] + [(0x08000500, 224)])
        got = bytes(bl.flash.get(0x08000000 + i, 0xFF) for i in range(1504))
        self.assertEqual(got, image + b"\xff\xff\xff")
        self.assertEqual(max(bl.flash), 0x08000000 + 1503)

    def test_v8_isp_5000(self):
        image = bytes((13 * i + 1) % 256 for i in range(5000))
        r, bl, _ = self.flash(hexfile({0x08000000: image}))
        self.assertEqual(r.returncode, 0, r.stdout)
        writes = [e[2] for e in bl.log if e[0] == "write"]
        self.assertEqual(writes, [256] * 19 + [136])
        self.assertEqual(bytes(bl.flash[0x08000000 + i] for i in range(5000)), image)

    def second_attempt(self, r, bl):
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn("finished successfully", r.stdout)
        names = [e[0] for e in bl.log]
        again = names.index("sync again")              # the second 0x7F is answered 0x1F
        self.assertEqual(names.count("sync again"), 1)
        self.assertEqual([n for n in names[again + 1:] if n not in ("get_version", "get_id")],
                         ["get", "erase", "write", "read"])
        self.assertEqual(bytes(bl.flash[0x08000000 + i] for i in range(16)), bytes(range(16)))
        self.assertEqual(self.levels(), self.ENTRY + self.ENTRY[1:] + self.EXIT)
        self.released("0", "1")

    def test_v9_wrong_byte_read_back_once(self):
        r, bl, _ = self.flash(hexfile({0x08000000: bytes(range(16))}), bad_read_once=True)
        self.assertIn("verify failed at 0x08000000", r.stdout)
        self.second_attempt(r, bl)

    def test_v10_write_data_nacked_once(self):
        r, bl, _ = self.flash(hexfile({0x08000000: bytes(range(16))}), nack_write_once=True)
        self.assertIn("write failed at 0x08000000", r.stdout)
        self.second_attempt(r, bl)

    def test_v11_pins_and_their_timing(self):
        """A1 and the owner's decision: each step of the entry and exit sequences is held
        500 ms; after the run neither GPIO is exported, BOOT0 is low and reset high."""
        r, bl, _ = self.flash(hexfile({0x08000000: bytes(range(16))}))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.levels(), self.ENTRY + self.EXIT)
        t = [c[0] for c in self.gpio.changes]
        self.assertAlmostEqual(t[1] - t[0], 0.5, delta=0.08)       # BOOT0 high -> reset low
        self.assertAlmostEqual(t[2] - t[1], 0.5, delta=0.08)       # reset low -> reset high
        self.assertEqual(len(bl.sync_times), 1)
        self.assertAlmostEqual(bl.sync_times[0] - t[2], 0.5, delta=0.08)   # -> the first 0x7F
        self.assertAlmostEqual(t[4] - t[3], 0.5, delta=0.08)       # BOOT0 low -> reset low
        self.assertAlmostEqual(t[5] - t[4], 0.5, delta=0.08)       # reset low -> reset high
        self.assertGreater(self.ended - t[5], 0.45)                # held before the run ends
        self.assertEqual(self.gpio.exports, [("export", 50), ("export", 49),
                                             ("unexport", 49), ("unexport", 50)])
        self.released("0", "1")

    def test_v11_gpios_exported_before_the_run(self):
        r, bl, _ = self.flash(hexfile({0x08000000: bytes(range(16))}), exported=(49, 50))
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.gpio.exports, [("unexport", 49), ("unexport", 50)])
        self.released("0", "1")

    def test_v4_byte_stream_16_bytes(self):
        data = bytes(range(16))
        r, bl, _ = self.flash(hexfile({0x08000000: data}))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("finished successfully", r.stdout)
        self.assertEqual(bl.log, [("sync",), ("get",), ("get_version",), ("get_id",),
                                  ("erase", 0x44, True), ("write", 0x08000000, 16, True),
                                  ("read", 0x08000000, 16)])
        self.assertEqual(bytes(bl.flash[0x08000000 + i] for i in range(16)), data)
        self.released("0", "1")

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
        # three attempts, then out of the bootloader as after a success (the owner's
        # decision, QUESTIONS.md Q7): BOOT0 low, the chip reset, the GPIOs given back
        self.assertEqual(len(bl.sync_times), 6)
        self.assertEqual(self.levels(), self.ENTRY + self.ENTRY[1:] * 2 + self.EXIT)
        self.released("0", "1")

    def test_v3_bad_checksum_refused(self):
        bad = hexfile({0x08000000: b"\x01" * 16})
        lines = bad.splitlines()
        lines[1] = lines[1][:-2] + ("%02X" % ((int(lines[1][-2:], 16) + 1) & 0xFF))
        r, bl, _ = self.flash("\n".join(lines) + "\n")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("checksum", r.stdout)
        self.assertEqual(bl.log, [])
        self.assertEqual(bytes(bl.raw), b"")
        self.assertEqual((self.gpio.exports, self.gpio.changes), ([], []))  # no pin touched

    def test_verify_failure(self):
        r, bl, _ = self.flash(hexfile({0x08000000: b"\x44" * 16}), corrupt_at=0x08000005)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("verify failed at 0x08000005", r.stdout)
        self.assertNotIn("finished successfully", r.stdout)
        self.assertNotIn("STM32Write: success", r.stdout)
        self.assertEqual(len([e for e in bl.log if e[0] == "erase"]), 3)   # three attempts
        self.assertEqual(self.levels(), self.ENTRY + self.ENTRY[1:] * 2 + self.EXIT)
        self.assertIn("BOOT0 low", r.stdout)
        self.released("0", "1")                     # BOOT0 low, the chip reset


if __name__ == "__main__":
    unittest.main()
