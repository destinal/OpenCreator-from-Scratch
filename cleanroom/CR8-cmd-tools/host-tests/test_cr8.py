# SPDX-License-Identifier: MIT
"""CR8 tests on the host: cmd_pwm against a fake PWM class directory, cmd_jpeg_display into a
plain file standing in for /dev/fb0.

cmd_pwm: Kalico's creator5_beeper sequence, then each tone's period and duty as the kernel
would get them (the pitch Kalico computes, assuming the 384 MHz / prescale clock of Q2);
a second config without disable fails; disable then config works.
cmd_jpeg_display: the frame buffer holds exactly the decoded picture (Pillow decodes the
reference; both use libjpeg's default IDCT and upsampling), alpha 0xFF; a missing or broken
file exits 1 and leaves the frame buffer as it was. With OPENCREATOR_FS set, OpenCreator's
firmware/bootlogo/stage-0.jpg is drawn too.
Run: python3 -m unittest discover -s cleanroom/CR8-cmd-tools/host-tests
"""
import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PART = os.path.dirname(HERE)

try:
    from PIL import Image
except ImportError:
    Image = None

NORMAL_CLOCK, LOW_CLOCK, MAX_COUNT = 64000000.0, 8000000.0, 65535


def kalico_wave_counts(frequency, level):
    """Kalico's arithmetic as CR8 describes it: the counts for a tone at a prescale."""
    prescale = 6
    period = max(2, int(round(NORMAL_CLOCK / frequency)))
    if period > MAX_COUNT:
        prescale = 48
        while frequency * MAX_COUNT < LOW_CLOCK:
            frequency *= 2
        period = max(2, int(round(LOW_CLOCK / frequency)))
    high = period * level // 200
    return prescale, high, period - high


def build():
    d = tempfile.mkdtemp(prefix="cr8-build-")
    subprocess.run(["make", "-s", "-C", PART, "CFLAGS=-O2 -Werror", "all"], check=True)
    for exe in ("cmd_pwm", "cmd_jpeg_display"):
        shutil.move(os.path.join(PART, exe), os.path.join(d, exe))
    return d


class FakePwm:
    """/sys/class/pwm with one 16-channel chip; export creates pwmN like the kernel."""

    def __init__(self, root):
        self.root = root
        self.chip = os.path.join(root, "pwmchip0")
        os.makedirs(os.path.join(self.chip, "device", "of_node"))
        with open(os.path.join(self.chip, "device", "of_node", "compatible"), "wb") as f:
            f.write(b"ingenic,x2600-pwm\0")
        for name, text in (("npwm", "16\n"), ("export", ""), ("unexport", "")):
            with open(os.path.join(self.chip, name), "w") as f:
                f.write(text)

    def sync(self):
        """Do what the kernel would on export/unexport writes."""
        for name, make in (("export", True), ("unexport", False)):
            path = os.path.join(self.chip, name)
            with open(path) as f:
                text = f.read().strip()
            open(path, "w").close()
            if not text:
                continue
            ch = os.path.join(self.chip, "pwm" + text)
            if make and not os.path.isdir(ch):
                os.makedirs(ch)
                for attr, v in (("period", "0"), ("duty_cycle", "0"), ("enable", "0"),
                                ("polarity", "normal")):
                    with open(os.path.join(ch, attr), "w") as f:
                        f.write(v + "\n")
            elif not make and os.path.isdir(ch):
                shutil.rmtree(ch)

    def attr(self, ch, name):
        with open(os.path.join(self.chip, "pwm%d" % ch, name)) as f:
            return f.read().strip()


@unittest.skipUnless(shutil.which("cc"), "no C compiler")
class Pwm(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bin = build()

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.bin, ignore_errors=True)

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="cr8-pwm-")
        self.pwm = FakePwm(os.path.join(self.dir, "sys"))
        # pre-export channel 13 the way the kernel would, since a plain file cannot react
        with open(os.path.join(self.pwm.chip, "export"), "w") as f:
            f.write("13")
        self.pwm.sync()

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def run_pwm(self, *args):
        env = dict(os.environ, OCFS_PWM_SYSFS=self.pwm.root, OCFS_PWM_STATE=os.path.join(self.dir, "run"))
        exe = os.environ.get("OCFS_TEST_PWM") or os.path.join(self.bin, "cmd_pwm")  # e.g. via qemu-user
        r = subprocess.run([exe] + list(args), env=env,
                           capture_output=True, text=True)
        return r

    def ok(self, *args):
        r = self.run_pwm(*args)
        self.assertEqual(r.returncode, 0, "%s: %s" % (args, r.stderr))
        return r

    def configure(self):
        self.ok("disable", "pc12")
        self.pwm.sync()
        with open(os.path.join(self.pwm.chip, "export"), "w") as f:
            f.write("13")
        self.pwm.sync()
        self.ok("config", "pc12", "freq=50000000", "max_level=300", "active_level=1",
                "accuracy_priority=freq")
        self.ok("set_level", "pc12", "100")
        self.ok("set_prescale", "pc12", "6")

    def tone(self, frequency, level=100):
        prescale, high, low = kalico_wave_counts(frequency, level)
        if prescale != 6:
            self.ok("set_prescale", "pc12", str(prescale))
        self.ok("set_wc", "pc12", str(high), str(low))
        self.ok("enable_channels", "pc12")
        period = int(self.pwm.attr(13, "period"))
        duty = int(self.pwm.attr(13, "duty_cycle"))
        enabled = self.pwm.attr(13, "enable")
        self.ok("set_wc", "pc12", "1", "0")
        self.ok("disable_channels", "pc12")
        if prescale != 6:
            self.ok("set_prescale", "pc12", "6")
        return period, duty, enabled

    def test_kalico_sequence_2500hz(self):
        self.configure()
        period, duty, enabled = self.tone(2500)
        self.assertEqual(enabled, "1")
        self.assertEqual(period, 400000)          # 400 us: 2.5 kHz
        self.assertEqual(duty, 200000)            # about 50 % at LEVEL=100
        self.assertEqual(self.pwm.attr(13, "enable"), "0")
        self.assertEqual(self.ok("get_level", "pc12").stdout, "42\n")  # 1 x 300 / 7 after set_wc 1 0

    def test_pitch_across_range(self):
        self.configure()
        for f in (20, 50, 440, 1000, 2500, 4186, 10000, 20000):
            period, duty, _ = self.tone(f)
            played = 1e9 / period
            want = f
            while want * MAX_COUNT < LOW_CLOCK and f < 1000:
                want *= 2                          # Kalico plays very low notes an octave up
            self.assertAlmostEqual(played / want, 1.0, delta=0.002, msg="%d Hz" % f)
            self.assertAlmostEqual(duty / period, 0.5, delta=0.01)

    def test_second_config_fails_while_on(self):
        self.configure()                                   # set_level switched the output on
        r = self.run_pwm("config", "pc12", "freq=50000000", "max_level=300")
        self.assertNotIn(r.returncode, (0, 1))
        self.assertIn("EPERM", r.stderr)
        self.ok("disable_channels", "pc12")                # claimed but off: may be configured again
        self.ok("config", "pc12", "freq=1000", "max_level=100")
        self.ok("disable", "pc12")
        self.pwm.sync()
        self.assertFalse(os.path.isdir(os.path.join(self.pwm.chip, "pwm13")))
        with open(os.path.join(self.pwm.chip, "export"), "w") as f:
            f.write("13")
        self.pwm.sync()
        self.ok("config", "pc12", "freq=50000000", "max_level=300")

    def ticks(self, prescale):
        """period and duty in ticks of 384 MHz / prescale, from the kernel's nanoseconds as a
        driver that truncates computes them"""
        per = int(self.pwm.attr(13, "period"))
        duty = int(self.pwm.attr(13, "duty_cycle"))
        tick = 384000000 // prescale
        return per * tick // 1000000000, duty * tick // 1000000000

    def test_a1_vectors_5_to_9(self):
        self.ok("disable", "pc12")
        self.pwm.sync()
        with open(os.path.join(self.pwm.chip, "export"), "w") as f:
            f.write("13")
        self.pwm.sync()
        # 5: period 7 ticks of 384 MHz, high 2, output on
        self.ok("config", "pc12", "freq=50000000", "max_level=300", "active_level=1",
                "accuracy_priority=freq")
        self.ok("set_level", "pc12", "100")
        self.assertEqual(self.ticks(1), (7, 2))
        self.assertEqual(self.pwm.attr(13, "enable"), "1")
        # 6: 2.5 kHz, 50 % at 64 MHz
        self.ok("set_prescale", "pc12", "6")
        self.ok("set_wc", "pc12", "12800", "12800")
        self.ok("enable_channels", "pc12")
        self.assertEqual(self.ticks(6), (25600, 12800))
        self.assertEqual(self.pwm.attr(13, "period"), "400000")
        # 7: 250 Hz, 50 % at 8 MHz
        self.ok("set_prescale", "pc12", "48")
        self.ok("set_wc", "pc12", "16000", "16000")
        self.assertEqual(self.ticks(48), (32000, 16000))
        self.assertEqual(self.pwm.attr(13, "period"), "4000000")
        # 8: config while the output is on fails
        r = self.run_pwm("config", "pc12", "freq=1000", "max_level=100")
        self.assertNotEqual(r.returncode, 0)
        # 9: off; get_level as stock computes it
        self.ok("disable_channels", "pc12")
        self.assertEqual(self.pwm.attr(13, "enable"), "0")
        self.assertEqual(self.ok("get_level", "pc12").stdout, "685714\n")

    def test_config_period_choice(self):
        # low frequencies: a prescale so the period fits 16 bits
        self.ok("config", "pc12", "freq=1000", "max_level=100")
        with open(os.path.join(self.dir, "run", "pc12")) as f:
            st = dict(l.strip().split("=", 1) for l in f if "=" in l)
        p = 384000 // 65535 + 1
        self.assertEqual((st["prescale"], st["config_period"]), (str(p), str(384000000 // p // 1000)))
        self.ok("disable", "pc12")
        self.pwm.sync()
        with open(os.path.join(self.pwm.chip, "export"), "w") as f:
            f.write("13")
        self.pwm.sync()
        self.ok("config", "pc12", "freq=1000000", "max_level=7", "accuracy_priority=levels")
        with open(os.path.join(self.dir, "run", "pc12")) as f:
            st = dict(l.strip().split("=", 1) for l in f if "=" in l)
        self.assertEqual((st["prescale"], st["config_period"]), ("1", str(384 - 384 % 7)))

    def test_levels_and_limits(self):
        self.ok("config", "pc12", "freq=50000000", "max_level=300")
        self.assertEqual(self.run_pwm("set_level", "pc12", "301").returncode, 1)
        self.ok("set_level", "pc12", "1")                  # at least one tick for L > 0
        self.assertEqual(self.ticks(1)[1], 1)
        self.ok("set_level", "pc12", "0")                  # steady idle: duty 0
        self.assertEqual(self.pwm.attr(13, "duty_cycle"), "0")
        self.ok("set_level", "pc12", "300")                # steady active: duty = period
        self.assertEqual(self.pwm.attr(13, "duty_cycle"), self.pwm.attr(13, "period"))
        self.ok("set_prescale", "pc12", "100000")          # clipped to 65535
        self.assertEqual(self.run_pwm("set_wc", "pc12", "65536", "1").returncode, 1)
        self.assertEqual(self.run_pwm("config", "pc12", "freq=1", "max_level=65535").returncode, 1)

    def test_usage_errors(self):
        for args in ((), ("bogus", "pc12"), ("config", "pc12"), ("config", "pc12", "freq=x", "max_level=3"),
                     ("set_wc", "pc12", "1"), ("set_level", "zz", "1"), ("set_prescale", "pc12", "0")):
            self.assertEqual(self.run_pwm(*args).returncode, 1, args)
        self.assertEqual(self.run_pwm("--help").returncode, 0)

    def test_not_configured_and_no_pwm_pin(self):
        self.assertEqual(self.run_pwm("set_level", "pc12", "1").returncode, 2)
        self.assertEqual(self.run_pwm("disable", "pa0").returncode, 2)

    def test_inverted(self):
        self.ok("config", "pc12", "freq=50000000", "max_level=300", "active_level=0")
        self.assertEqual(self.pwm.attr(13, "polarity"), "inversed")


@unittest.skipUnless(shutil.which("cc") and Image, "no C compiler or Pillow")
class Jpeg(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bin = build()

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.bin, ignore_errors=True)

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="cr8-jpeg-")
        self.fb = os.path.join(self.dir, "fb")
        with open(self.fb, "wb") as f:
            f.write(bytes([0x11, 0x22, 0x33, 0x44]) * 480 * 800)

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def show(self, path, geom="480x800"):
        env = dict(os.environ, OCFS_FB=self.fb, OCFS_FB_GEOM=geom)
        return subprocess.run([os.path.join(self.bin, "cmd_jpeg_display"), path], env=env,
                              capture_output=True, text=True)

    def fbdata(self):
        with open(self.fb, "rb") as f:
            return f.read()

    def picture(self, w, h, subsampling):
        im = Image.new("RGB", (w, h))
        px = im.load()
        for y in range(h):
            for x in range(w):
                px[x, y] = ((x * 255) // w, (y * 255) // h, ((x ^ y) * 7) & 0xFF)
        path = os.path.join(self.dir, "p%dx%d-%d.jpg" % (w, h, subsampling))
        im.save(path, quality=90, subsampling=subsampling)
        return path

    def expect(self, path):
        """BGRA bytes of the decoded picture as the frame buffer should hold it (480 wide)."""
        im = Image.open(path).convert("RGB")
        w, h = im.size
        before = bytearray(self.fbdata())
        for y in range(min(h, 800)):
            row = im.crop((0, y, min(w, 480), y + 1)).tobytes()
            for x in range(min(w, 480)):
                r, g, b = row[3 * x:3 * x + 3]
                o = (y * 480 + x) * 4
                before[o:o + 4] = bytes([b, g, r, 0xFF])
        return bytes(before)

    def test_full_frame(self):
        for sub in (0, 2):  # 4:4:4 and 4:2:0
            p = self.picture(480, 800, sub)
            want = self.expect(p)
            self.assertEqual(self.show(p).returncode, 0)
            self.assertTrue(self.fbdata() == want, "subsampling %d" % sub)

    def test_clipped_and_small(self):
        p = self.picture(600, 900, 2)
        want = self.expect(p)
        self.assertEqual(self.show(p).returncode, 0)
        self.assertTrue(self.fbdata() == want)
        p = self.picture(100, 50, 0)
        want = self.expect(p)
        self.assertEqual(self.show(p).returncode, 0)
        self.assertTrue(self.fbdata() == want)   # the rest of the screen untouched

    def test_missing_and_broken(self):
        before = self.fbdata()
        r = self.show(os.path.join(self.dir, "missing.jpg"))
        self.assertEqual(r.returncode, 1)
        self.assertTrue(r.stderr)
        bad = os.path.join(self.dir, "bad.jpg")
        with open(bad, "wb") as f:
            f.write(b"not a jpeg at all")
        self.assertEqual(self.show(bad).returncode, 1)
        good = self.picture(480, 800, 2)
        with open(good, "rb") as f:
            data = f.read()
        cut = os.path.join(self.dir, "cut.jpg")
        with open(cut, "wb") as f:
            f.write(data[:200])
        self.assertEqual(self.show(cut).returncode, 1)
        self.assertTrue(self.fbdata() == before)

    @unittest.skipUnless(os.environ.get("OPENCREATOR_FS"), "OPENCREATOR_FS not set")
    def test_opencreator_stage0(self):
        p = os.path.join(os.environ["OPENCREATOR_FS"], "fs/usr/data/opencreator/firmware/bootlogo/stage-0.jpg")
        want = self.expect(p)
        self.assertEqual(self.show(p).returncode, 0)
        self.assertTrue(self.fbdata() == want)


if __name__ == "__main__":
    unittest.main()
