# SPDX-License-Identifier: MIT
"""CR1 amendment A1: ocfs-ask-model, vectors M1-M17 (cleanroom/CR1-startup.md), on the host.

The program runs with OCFS_FB a plain file and OCFS_TOUCH a file this test appends
`struct input_event` records to. Real time is used. The vectors run side by side, each with
its own files and its own thread, started together in setUpClass; each test method waits for
its vector and checks what was seen. To run some alone: CR1_VECTORS=M7,M9 (others skip).

Times: P1, P2, C are the moments the test reads the line of page 1, page 2 or page 3 on
stderr. Page lines must come within TOL of the time the vector states.
Run: python3 -m unittest discover -s cleanroom/CR1-startup/host-tests
"""
import concurrent.futures
import os
import shutil
import struct
import subprocess
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PART = os.path.dirname(HERE)
ASK_SRC = os.path.join(PART, "ask-model", "ocfs-ask-model.c")

EV = struct.Struct("@llHHi")  # struct input_event on this host (two longs of time)
EV_SYN, EV_KEY, EV_ABS = 0, 1, 3
BTN_TOUCH = 330
ABS_X, ABS_Y, ABS_MT_POSITION_X, ABS_MT_POSITION_Y, ABS_MT_TRACKING_ID = 0, 1, 53, 54, 57

T_OFFER, T_CONFIRM, SETTLE = 8.0, 10.0, 0.2
TOL = 0.3     # a page line within 0.3 s of the time stated (A1)
TAP = 0.2     # a tap: press at t, release at t + 0.2 s
PRO, PLAIN = "Creator5Pro", "Creator5"
PREFIX = "ocfs-ask-model: "

VECTORS = {}


def vector(name):
    def reg(fn):
        VECTORS[name] = fn
        return fn
    return reg


class Failed(AssertionError):
    pass


def check(cond, msg):
    if not cond:
        raise Failed(msg)


class Run:
    """One ocfs-ask-model process with its own frame buffer file and touch file."""

    def __init__(self, exe, name, geom="480x800", touch=True, before=b"", args=(), fb=True,
                 env_extra=None):
        self.dir = tempfile.mkdtemp(prefix="cr1-%s-" % name)
        self.fb = os.path.join(self.dir, "fb")
        self.touch = os.path.join(self.dir, "touch")
        w, h = (int(v) for v in geom.split("x")) if "x" in geom else (480, 800)
        if fb:
            with open(self.fb, "wb") as f:
                f.write(b"\0" * w * h * 4)
        if touch:
            with open(self.touch, "wb") as f:
                f.write(before)
        env = dict(os.environ, OCFS_FB=self.fb, OCFS_FB_GEOM=geom, OCFS_TOUCH=self.touch)
        env.update(env_extra or {})
        self.lines = []      # (time, text) of stderr
        self.out = []        # (time, bytes) of stdout
        self.cond = threading.Condition()
        self.t0 = time.monotonic()
        self.p = subprocess.Popen([exe] + list(args), env=env, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE)
        self.readers = [threading.Thread(target=self._read_err, daemon=True),
                        threading.Thread(target=self._read_out, daemon=True)]
        for t in self.readers:
            t.start()

    def _read_err(self):
        for raw in iter(self.p.stderr.readline, b""):
            t = time.monotonic()
            with self.cond:
                self.lines.append((t, raw.decode(errors="replace").rstrip("\n")))
                self.cond.notify_all()

    def _read_out(self):
        while True:
            data = os.read(self.p.stdout.fileno(), 4096)
            if not data:
                return
            with self.cond:
                self.out.append((time.monotonic(), data))

    # -- stderr --
    def wait_line(self, text, timeout, after=0.0):
        """The time of the first stderr line equal to PREFIX+TEXT read after AFTER."""
        end = time.monotonic() + timeout
        want = PREFIX + text
        with self.cond:
            while True:
                for t, l in self.lines:
                    if t >= after and l == want:
                        return t
                left = end - time.monotonic()
                check(left > 0, "no line %r within %.1f s; lines: %s" % (want, timeout, self.show()))
                self.cond.wait(left)

    def page_lines(self):
        with self.cond:
            return [(t, l[len(PREFIX):]) for t, l in self.lines
                    if l.startswith(PREFIX) and l[len(PREFIX):].split(" ")[0] in
                    ("offering", "confirm", "chosen")]

    def no_line_between(self, a, b):
        bad = [(t, l) for t, l in self.page_lines() if a < t < b]
        check(not bad, "page line(s) between %+.2f and %+.2f: %s"
              % (a - self.t0, b - self.t0, self.show()))

    def show(self):
        return ["%+.2f %s" % (t - self.t0, l) for t, l in self.lines]

    # -- touch --
    def write(self, events):
        data = b"".join(EV.pack(0, 0, t, c, v) for t, c, v in events)
        with open(self.touch, "ab") as f:
            f.write(data)

    def press(self, how="both", pos=None):
        ev = []
        if how in ("both", "mt"):
            ev.append((EV_ABS, ABS_MT_TRACKING_ID, 0))
        if pos:
            ev += [(EV_ABS, ABS_MT_POSITION_X, pos[0]), (EV_ABS, ABS_MT_POSITION_Y, pos[1]),
                   (EV_ABS, ABS_X, pos[0]), (EV_ABS, ABS_Y, pos[1])]
        if how in ("both", "key"):
            ev.append((EV_KEY, BTN_TOUCH, 1))
        self.write(ev + [(EV_SYN, 0, 0)])

    def release(self, how="both"):
        ev = []
        if how in ("both", "mt"):
            ev.append((EV_ABS, ABS_MT_TRACKING_ID, -1))
        if how in ("both", "key"):
            ev.append((EV_KEY, BTN_TOUCH, 0))
        self.write(ev + [(EV_SYN, 0, 0)])

    def tap_at(self, t, how="both", pos=None):
        sleep_until(t)
        self.press(how, pos)
        sleep_until(t + TAP)
        self.release(how)

    # -- end --
    def wait_exit(self, timeout):
        try:
            self.p.wait(timeout)
        except subprocess.TimeoutExpired:
            raise Failed("did not exit within %.1f s; lines: %s" % (timeout, self.show()))
        for t in self.readers:
            t.join(5)
        return self.p.returncode

    def stop(self):
        if self.p.poll() is None:
            self.p.kill()
        self.p.wait()
        for t in self.readers:
            t.join(5)

    def stdout(self):
        with self.cond:
            return b"".join(d for _, d in self.out)

    def stdout_first(self):
        with self.cond:
            return self.out[0][0] if self.out else None

    def snapshot(self):
        with open(self.fb, "rb") as f:
            return f.read()

    def cleanup(self):
        self.stop()
        self.p.stdout.close()
        self.p.stderr.close()
        shutil.rmtree(self.dir, ignore_errors=True)


def sleep_until(t):
    d = t - time.monotonic()
    if d > 0:
        time.sleep(d)


def near(r, t, expected, what):
    check(abs(t - expected) <= TOL, "%s at %+.2f, expected %+.2f (within %.1f s); lines: %s"
          % (what, t - r.t0, expected - r.t0, TOL, r.show()))


def no_stdout_before(r, t):
    first = r.stdout_first()
    check(first is None or first >= t - 0.05,
          "stdout before the chosen line: %r; lines: %s" % (r.stdout(), r.show()))


def answered(r, model, after):
    """The program says chosen MODEL after AFTER, prints MODEL and exits 0."""
    t = r.wait_line("chosen " + model, 3, after)
    check(r.wait_exit(3) == 0, "exit status %s" % r.p.returncode)
    check(r.stdout() == (model + "\n").encode(), "stdout %r" % r.stdout())
    no_stdout_before(r, t)
    return t


def sequence(r):
    return [l for _, l in r.page_lines()]


def start_p1(r):
    p1 = r.wait_line("offering " + PRO, 3)
    check(p1 - r.t0 < 2, "page 1 only after %.2f s" % (p1 - r.t0))
    return p1


def pro_then_confirm(r, how="both", pos1=None, pos2=None):
    """M1's events: tap at P1+1; tap at C+1."""
    p1 = start_p1(r)
    r.tap_at(p1 + 1, how, pos1)
    c = r.wait_line("confirm " + PRO, 2, p1)
    near(r, c, p1 + 1 + TAP, "confirm " + PRO)
    r.tap_at(c + 1, how, pos2)
    t = answered(r, PRO, c)
    near(r, t, c + 1 + TAP, "chosen " + PRO)
    check(sequence(r) == ["offering " + PRO, "confirm " + PRO, "chosen " + PRO],
          "lines %s" % r.show())


def plain_then_confirm(r, pos1=None, pos2=None):
    """M3's events: tap at P2+1; tap at C+1."""
    p1 = start_p1(r)
    p2 = r.wait_line("offering " + PLAIN, T_OFFER + 2, p1)
    near(r, p2, p1 + T_OFFER, "offering " + PLAIN)
    r.tap_at(p2 + 1, pos=pos1)
    c = r.wait_line("confirm " + PLAIN, 2, p2)
    near(r, c, p2 + 1 + TAP, "confirm " + PLAIN)
    r.tap_at(c + 1, pos=pos2)
    t = answered(r, PLAIN, c)
    near(r, t, c + 1 + TAP, "chosen " + PLAIN)
    check(sequence(r) == ["offering " + PRO, "offering " + PLAIN, "confirm " + PLAIN,
                          "chosen " + PLAIN], "lines %s" % r.show())


@vector("M1")
def m1(exe):
    r = Run(exe, "m1")
    try:
        pro_then_confirm(r)
    finally:
        r.cleanup()


@vector("M2")
def m2(exe):
    r = Run(exe, "m2")
    try:
        p1 = start_p1(r)
        a = r.wait_line("offering " + PLAIN, T_OFFER + 2, p1)
        near(r, a, p1 + T_OFFER, "offering " + PLAIN)
        b = r.wait_line("offering " + PRO, T_OFFER + 2, a)
        near(r, b, p1 + 2 * T_OFFER, "offering " + PRO + " again")
        sleep_until(p1 + 17)
        check(r.p.poll() is None, "exited with %s" % r.p.returncode)
        check(sequence(r) == ["offering " + PRO, "offering " + PLAIN, "offering " + PRO],
              "lines %s" % r.show())
        r.stop()
        check(r.stdout() == b"", "stdout %r" % r.stdout())
    finally:
        r.cleanup()


@vector("M3")
def m3(exe):
    r = Run(exe, "m3")
    try:
        plain_then_confirm(r)
    finally:
        r.cleanup()


@vector("M4")
def m4(exe):
    r = Run(exe, "m4")
    try:
        p1 = start_p1(r)
        r.tap_at(p1 + 1)
        c1 = r.wait_line("confirm " + PRO, 2, p1)
        p1b = r.wait_line("offering " + PRO, T_CONFIRM + 2, c1)
        near(r, p1b, c1 + T_CONFIRM, "offering %s after page 3" % PRO)
        p2 = r.wait_line("offering " + PLAIN, T_OFFER + 2, p1b)
        near(r, p2, p1b + T_OFFER, "offering " + PLAIN)
        r.tap_at(p2 + 1)
        c2 = r.wait_line("confirm " + PLAIN, 2, p2)
        r.tap_at(c2 + 1)
        answered(r, PLAIN, c2)
        check(sequence(r) == ["offering " + PRO, "confirm " + PRO, "offering " + PRO,
                              "offering " + PLAIN, "confirm " + PLAIN, "chosen " + PLAIN],
              "lines %s" % r.show())
    finally:
        r.cleanup()


@vector("M5")
def m5(exe):
    held = b"".join(EV.pack(0, 0, t, c, v) for t, c, v in
                    ((EV_ABS, ABS_MT_TRACKING_ID, 0), (EV_KEY, BTN_TOUCH, 1), (EV_SYN, 0, 0)))
    r = Run(exe, "m5", before=held)
    try:
        p1 = start_p1(r)
        sleep_until(p1 + 1)
        r.release()
        r.tap_at(p1 + 2)
        c = r.wait_line("confirm " + PRO, 2, p1)
        r.no_line_between(p1, p1 + 2)
        r.tap_at(c + 1)
        answered(r, PRO, c)
    finally:
        r.cleanup()


@vector("M6")
def m6(exe):
    r = Run(exe, "m6")
    try:
        p1 = start_p1(r)
        r.press()
        check(time.monotonic() - p1 < SETTLE / 2, "the press was written late")
        sleep_until(p1 + 1)
        r.release()
        r.tap_at(p1 + 2)
        c = r.wait_line("confirm " + PRO, 2, p1)
        r.no_line_between(p1, p1 + 2)
        r.tap_at(c + 1)
        answered(r, PRO, c)
    finally:
        r.cleanup()


@vector("M7")
def m7(exe):
    r = Run(exe, "m7")
    try:
        p1 = start_p1(r)
        sleep_until(p1 + 7)
        r.press()
        sleep_until(p1 + 9.5)
        r.release()
        c = r.wait_line("confirm " + PRO, 2, p1)
        near(r, c, p1 + 9.5, "confirm " + PRO)
        r.no_line_between(p1, p1 + 9.5)
        r.tap_at(c + 1)
        answered(r, PRO, c)
    finally:
        r.cleanup()


@vector("M8")
def m8(exe):
    r = Run(exe, "m8")
    try:
        p1 = start_p1(r)
        r.tap_at(p1 + 1)
        c = r.wait_line("confirm " + PRO, 2, p1)
        r.press()
        check(time.monotonic() - c < SETTLE / 2, "the press was written late")
        sleep_until(c + 1)
        r.release()
        b = r.wait_line("offering " + PRO, T_CONFIRM + 2, c)
        near(r, b, c + T_CONFIRM, "offering %s after page 3" % PRO)
        check(sequence(r) == ["offering " + PRO, "confirm " + PRO, "offering " + PRO],
              "lines %s" % r.show())
        r.stop()
        check(r.stdout() == b"", "stdout %r" % r.stdout())
    finally:
        r.cleanup()


@vector("M9")
def m9(exe):
    r = Run(exe, "m9")
    try:
        p1 = start_p1(r)
        r.tap_at(p1 + 1)
        c = r.wait_line("confirm " + PRO, 2, p1)
        sleep_until(c + 9)
        r.press()
        sleep_until(c + 11)
        r.release()
        t = answered(r, PRO, c)
        near(r, t, c + 11, "chosen " + PRO)
        r.no_line_between(c, c + 11)
    finally:
        r.cleanup()


@vector("M10")
def m10(exe):
    r = Run(exe, "m10")
    try:
        p1 = start_p1(r)
        r.press()
        check(time.monotonic() - p1 < SETTLE / 2, "the press was written late")
        p2 = r.wait_line("offering " + PLAIN, T_OFFER + 2, p1)
        near(r, p2, p1 + T_OFFER, "offering " + PLAIN)
        sleep_until(p1 + 9)
        r.release()
        r.tap_at(p2 + 2)
        c = r.wait_line("confirm " + PLAIN, 2, p2)
        r.no_line_between(p2, p2 + 2)
        r.tap_at(c + 1)
        answered(r, PLAIN, c)
        check(sequence(r) == ["offering " + PRO, "offering " + PLAIN, "confirm " + PLAIN,
                              "chosen " + PLAIN], "lines %s" % r.show())
    finally:
        r.cleanup()


@vector("M11")
def m11(exe):
    r = Run(exe, "m11")
    try:
        pro_then_confirm(r, how="mt")
    finally:
        r.cleanup()


@vector("M12a")
def m12a(exe):
    r = Run(exe, "m12a")
    try:
        pro_then_confirm(r, pos1=(10, 10), pos2=(5000, 5000))
    finally:
        r.cleanup()


@vector("M12b")
def m12b(exe):
    r = Run(exe, "m12b")
    try:
        plain_then_confirm(r, pos1=(790, 470), pos2=(0, 0))
    finally:
        r.cleanup()


@vector("M13")
def m13(exe):
    r = Run(exe, "m13")
    try:
        p1 = start_p1(r)
        sleep_until(p1 + 1)
        r.press()
        sleep_until(p1 + 1.1)
        r.press()
        sleep_until(p1 + 1.2)
        r.release()
        c = r.wait_line("confirm " + PRO, 2, p1)
        sleep_until(c + 3)
        r.tap_at(c + 4)
        t = answered(r, PRO, c)
        check(t >= c + 4, "chosen before C+4; lines %s" % r.show())
        check(sequence(r) == ["offering " + PRO, "confirm " + PRO, "chosen " + PRO],
              "lines %s" % r.show())
    finally:
        r.cleanup()


@vector("M14")
def m14(exe):
    r = Run(exe, "m14", touch=False)
    try:
        p1 = start_p1(r)
        with r.cond:
            check(any(l == PREFIX + "no touch device yet; waiting" for _, l in r.lines),
                  "no waiting line; lines %s" % r.show())
        sleep_until(p1 + 3)
        open(r.touch, "wb").close()
        r.tap_at(p1 + 5)
        c = r.wait_line("confirm " + PRO, 2, p1)
        r.tap_at(c + 1)
        answered(r, PRO, c)
        with r.cond:
            check(sum(1 for _, l in r.lines if "waiting" in l) == 1, "lines %s" % r.show())
    finally:
        r.cleanup()


def fails_with(r, status):
    code = r.wait_exit(5)
    check(code == status, "exit status %s, expected %s" % (code, status))
    check(r.stdout() == b"", "stdout %r" % r.stdout())
    with r.cond:
        lines = [l for _, l in r.lines]
    check(len(lines) == 1 and lines[0].startswith(PREFIX), "stderr %r" % lines)


@vector("M15a")
def m15a(exe):
    r = Run(exe, "m15a", fb=False)
    try:
        fails_with(r, 2)
    finally:
        r.cleanup()


@vector("M15b")
def m15b(exe):
    r = Run(exe, "m15b", geom="bad")
    try:
        fails_with(r, 2)
    finally:
        r.cleanup()


@vector("M16")
def m16(exe):
    r = Run(exe, "m16", args=["--help"])
    try:
        fails_with(r, 1)
        with r.cond:
            check("usage" in r.lines[0][1], "stderr %r" % r.lines)
    finally:
        r.cleanup()


def m17_run(exe, geom):
    """Frames after offering Creator5Pro, offering Creator5 and confirm Creator5."""
    r = Run(exe, "m17-" + geom, geom=geom)
    try:
        p1 = start_p1(r)
        f1 = r.snapshot()
        p2 = r.wait_line("offering " + PLAIN, T_OFFER + 2, p1)
        f2 = r.snapshot()
        check(time.monotonic() - p2 < 0.5, "frame of page 2 read late")
        r.tap_at(p2 + 1)
        c = r.wait_line("confirm " + PLAIN, 2, p2)
        f3 = r.snapshot()
        check(time.monotonic() - c < 0.5, "frame of page 3 read late")
        return f1, f2, f3
    finally:
        r.cleanup()


@vector("M17a")
def m17a(exe):
    return m17_run(exe, "480x800")


@vector("M17b")
def m17b(exe):
    return m17_run(exe, "800x480")


@unittest.skipUnless(shutil.which("cc"), "no C compiler")
class AskModelA1(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dir = tempfile.mkdtemp(prefix="cr1-ask-")
        cls.exe = os.path.join(cls.dir, "ocfs-ask-model")
        subprocess.run(["cc", "-O2", "-Wall", "-Wextra", "-Werror", "-o", cls.exe, ASK_SRC],
                       check=True)
        only = os.environ.get("CR1_VECTORS")
        names = [n for n in VECTORS if not only or n.rstrip("ab") in only.split(",")
                 or n in only.split(",")]
        cls.pool = concurrent.futures.ThreadPoolExecutor(max_workers=max(1, len(names)))
        cls.started = time.monotonic()
        cls.futures = {n: cls.pool.submit(VECTORS[n], cls.exe) for n in names}

    @classmethod
    def tearDownClass(cls):
        cls.pool.shutdown(wait=True)
        shutil.rmtree(cls.dir, ignore_errors=True)

    def result(self, name):
        if name not in self.futures:
            self.skipTest("not in CR1_VECTORS")
        try:
            return self.futures[name].result(timeout=120)
        except Failed as e:
            self.fail("%s: %s" % (name, e))

    def test_m01_pro(self): self.result("M1")
    def test_m02_offers_in_turn(self): self.result("M2")
    def test_m03_plain(self): self.result("M3")
    def test_m04_back_to_the_question(self): self.result("M4")
    def test_m05_press_before_start(self): self.result("M5")
    def test_m06_press_within_settle(self): self.result("M6")
    def test_m07_counting_press_holds_offer(self): self.result("M7")
    def test_m08_unconfirmed_returns(self): self.result("M8")
    def test_m09_counting_press_holds_confirm(self): self.result("M9")
    def test_m10_early_press_held_over_page(self): self.result("M10")
    def test_m11_tracking_id_only(self): self.result("M11")
    def test_m12_positions_ignored(self):
        self.result("M12a")
        self.result("M12b")
    def test_m13_repeated_press(self): self.result("M13")
    def test_m14_touch_device_later(self): self.result("M14")
    def test_m15_frame_buffer_unusable(self):
        self.result("M15a")
        self.result("M15b")
    def test_m16_argument(self): self.result("M16")

    def test_m17_pictures(self):
        port = self.result("M17a")
        land = self.result("M17b")
        if port is None or land is None:
            return
        n = 480 * 800
        for frames, what in ((port, "480x800"), (land, "800x480")):
            for i, f in enumerate(frames):
                self.assertEqual(len(f), n * 4)
                self.assertEqual(f[3::4], b"\xff" * n, "%s page %d: a fourth byte not 0xFF"
                                 % (what, i + 1))
            for a, b in ((0, 1), (0, 2), (1, 2)):
                self.assertNotEqual(frames[a], frames[b], "%s: pages %d and %d look the same"
                                    % (what, a + 1, b + 1))

        def land_px(f, x, y):
            return f[(y * 800 + x) * 4:(y * 800 + x) * 4 + 4]

        # background, away from the text: the corners
        for x, y in ((3, 3), (796, 3), (3, 476), (796, 476)):
            self.assertNotEqual(land_px(land[0], x, y), land_px(land[2], x, y),
                                "page 3's background is page 1's at (%d, %d)" % (x, y))
        # landscape (x, y) of the 800x480 run is pixel (y, 799 - x) of the 480x800 run
        for page in range(3):
            lf, pf = land[page], port[page]
            for y in range(480):
                # column y of the portrait frame, from its bottom row up
                col = b"".join(pf[((799 - x) * 480 + y) * 4:((799 - x) * 480 + y) * 4 + 4]
                               for x in range(800))
                if col != lf[y * 3200:(y + 1) * 3200]:
                    self.fail("page %d: landscape row %d differs from the turned portrait frame"
                              % (page + 1, y))


if __name__ == "__main__":
    unittest.main()
