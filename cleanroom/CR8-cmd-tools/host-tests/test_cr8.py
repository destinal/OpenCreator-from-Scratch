# SPDX-License-Identifier: MIT
"""CR8 tests on the host: cmd_pwm against a fake PWM class directory, cmd_jpeg_display into a
plain file standing in for /dev/fb0.

cmd_pwm: Kalico's creator5_beeper sequence, then each tone's period and duty as the kernel
would get them (the pitch Kalico computes, assuming the 384 MHz / prescale clock of Q2);
a second config without disable fails; disable then config works. Amendment A2's vectors
10-13: every write cmd_pwm makes to the PWM class is traced (OCFS_PWM_TRACE) and replayed
through SdkDriver, a model of the kernel's PWM core and Ingenic's driver written from their
public sources (drivers/pwm/core.c and sysfs.c of Linux 5.10; pwm-ingenic-v3.c of the X2600
SDK v5.0), which gives the channel's enable bit and hold level: the pin's level when off.
cmd_jpeg_display: the frame buffer holds exactly the decoded picture, centred (A2; Pillow
decodes the reference; both use libjpeg's default IDCT and upsampling), alpha 0xFF; pixels
outside the picture stay; a missing or broken file exits 1 and leaves the frame buffer as it
was; a JPEG cut off in its data draws the rows that decode and exits 0. With OPENCREATOR_FS
set, OpenCreator's firmware/bootlogo/stage-0.jpg is drawn too.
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


class SdkDriver:
    """One channel of the X2600's PWM block behind Linux 5.10's PWM class, as the public
    sources have it. The class refuses a duty or an enable while the period is 0 and a duty
    above the period, and calls the driver only for a change. The driver (ingenic_pwm_config)
    takes the period as an int of nanoseconds; it does not run a duty of 0 % or 100 %: it
    stops the channel and sets the hold ("finish") level, which then stays as it is through
    real waveforms. Its start level is 0 unless the polarity call is used (which writes
    channel 0's, whichever channel is asked: the model refuses it)."""

    CLOCK = 384000000

    def __init__(self):
        self.period = self.duty = 0      # the class's state, ns
        self.enabled = False
        self.flag = False                # the driver's "enable asked for"
        self.full = False                # the driver's "duty is 0 % or 100 %"
        self.init_level = 0
        self.hold = 0                    # PWM block + 0x28, this channel's bit
        self.running = False             # PWM block + 0x08, this channel's bit
        self.high = self.low = 0         # the waveform's counts
        self.divider = 0
        self.exported = True
        self.rejected = []               # writes the kernel would have refused

    def write(self, attr, text):
        if attr == "export":
            self.exported = True
        elif attr == "unexport":
            self.exported = False
            self.period = self.duty = 0  # ingenic_pwm_free; the rest of the state stays
        elif attr == "period":
            self.apply(int(text), self.duty, self.enabled, attr, text)
        elif attr == "duty_cycle":
            self.apply(self.period, int(text), self.enabled, attr, text)
        elif attr == "enable":
            self.apply(self.period, self.duty, text.strip() == "1", attr, text)
        else:
            self.rejected.append((attr, text))   # polarity and anything else: not to be used

    def apply(self, period, duty, enabled, attr, text):
        if not period or duty > period or period > 0x7FFFFFFF:
            self.rejected.append((attr, text))
            return
        if (period, duty) != (self.period, self.duty):
            self.config(duty, period)
            self.period, self.duty = period, duty
        if enabled != self.enabled:
            if enabled:
                self.flag = True
                if not self.full:
                    self.running = True
            else:
                self.running = False
                self.flag = False
            self.enabled = enabled

    def config(self, duty_ns, period_ns):
        whole = ticks = self.CLOCK * period_ns // 1000000000
        prescale = 0
        while ticks > 0xFFFF and prescale < 0xFFFF:
            prescale += 1
            ticks = whole // prescale
        if prescale >= 1:
            prescale -= 1
        high = ticks * duty_ns // period_ns
        if duty_ns == period_ns:
            self.hold = 0 if self.init_level else 1
            self.full = True
        elif duty_ns == 0:
            self.hold = self.init_level
            self.full = True
        else:
            self.full = False
        self.divider = prescale
        self.high, self.low = high, ticks - high
        if self.running and self.full:
            self.running = False
        if self.flag and not self.full:
            self.running = True

    def pin(self):
        """'low' or 'high' when the pin is steady, else (frequency in Hz, high share)."""
        if not self.running:
            return "high" if self.hold else "low"
        tick = self.CLOCK / (self.divider + 1)
        return tick / (self.high + self.low), self.high / (self.high + self.low)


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
        env = dict(os.environ, OCFS_PWM_SYSFS=self.pwm.root, OCFS_PWM_STATE=os.path.join(self.dir, "run"),
                   OCFS_PWM_TRACE=os.path.join(self.dir, "trace"))
        exe = os.environ.get("OCFS_TEST_PWM") or os.path.join(self.bin, "cmd_pwm")  # e.g. via qemu-user
        r = subprocess.run([exe] + list(args), env=env,
                           capture_output=True, text=True)
        return r

    def ok(self, *args):
        r = self.run_pwm(*args)
        self.assertEqual(r.returncode, 0, "%s: %s" % (args, r.stderr))
        return r

    def driver(self):
        """The traced writes so far, replayed through the model of the kernel's side."""
        d = SdkDriver()
        try:
            with open(os.path.join(self.dir, "trace")) as f:
                lines = f.read().splitlines()
        except FileNotFoundError:
            lines = []
        for line in lines:
            where, text = line.split(" ", 1)
            folder, attr = where.split("/")
            if folder == "pwm13" or (folder == "pwmchip0" and text.strip() == "13"):
                d.write(attr, text)
        self.assertEqual(d.rejected, [], "writes the kernel refuses")
        return d

    def fresh(self):
        self.ok("disable", "pc12")
        self.pwm.sync()
        with open(os.path.join(self.pwm.chip, "export"), "w") as f:
            f.write("13")
        self.pwm.sync()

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

    def off_and_low(self):
        d = self.driver()
        self.assertFalse(d.running)
        self.assertEqual(d.hold, 0)
        self.assertEqual(d.pin(), "low")

    def test_a2_vector_10_pin_low_between_tones(self):
        self.fresh()
        self.ok("config", "pc12", "freq=50000000", "max_level=300", "active_level=1",
                "accuracy_priority=freq")
        self.off_and_low()                                 # hold level 0 from config on
        self.ok("set_level", "pc12", "100")
        self.ok("set_prescale", "pc12", "6")
        self.ok("set_wc", "pc12", "12800", "12800")
        self.ok("enable_channels", "pc12")
        f, share = self.driver().pin()
        self.assertAlmostEqual(f, 2500, delta=1)
        self.assertAlmostEqual(share, 0.5, delta=0.001)
        self.ok("set_wc", "pc12", "1", "0")                # Kalico's end of a tone
        self.ok("disable_channels", "pc12")
        self.off_and_low()
        self.ok("set_wc", "pc12", "6400", "19200")         # the next tone's counts: still off, low
        self.off_and_low()
        self.ok("enable_channels", "pc12")
        f, share = self.driver().pin()
        self.assertAlmostEqual(f, 2500, delta=1)
        self.assertAlmostEqual(share, 0.25, delta=0.001)
        self.ok("disable_channels", "pc12")
        self.off_and_low()

    def test_a2_pin_low_after_any_counts(self):
        """Item 1: low whenever the channel is off, whatever came before."""
        self.fresh()
        self.ok("config", "pc12", "freq=50000000", "max_level=300")
        for before in (("set_level", "pc12", "300"), ("set_level", "pc12", "0"),
                       ("set_wc", "pc12", "1", "0"), ("set_wc", "pc12", "0", "1"),
                       ("set_wc", "pc12", "65535", "65535"), ("set_prescale", "pc12", "65535")):
            self.ok("set_level", "pc12", "100")            # on
            self.ok(*before)
            self.ok("disable_channels", "pc12")
            self.off_and_low()
            if before[0] != "set_level":                   # (set_level switches the output on)
                self.ok(*before)                           # the same while off: stays low
                self.off_and_low()
        # steady active while on is the active level (as stock, through the pin)
        self.ok("enable_channels", "pc12")
        self.ok("set_wc", "pc12", "1", "0")
        self.assertEqual(self.driver().pin(), "high")
        # a claimed channel that is configured again, and one that is released
        self.ok("disable_channels", "pc12")
        self.ok("config", "pc12", "freq=1000", "max_level=100")
        self.off_and_low()
        self.ok("set_level", "pc12", "100")
        self.assertEqual(self.driver().pin(), "high")
        self.ok("disable", "pc12")
        self.off_and_low()

    def test_kalico_tones_leave_the_pin_low(self):
        self.configure()
        self.ok("set_wc", "pc12", "1", "0")
        self.ok("disable_channels", "pc12")
        self.off_and_low()
        for f in (20, 440, 2500, 20000):
            self.tone(f)
            self.off_and_low()

    def test_a2_vector_11_prescale_clipped(self):
        self.fresh()
        self.ok("config", "pc12", "freq=50000000", "max_level=300", "active_level=1",
                "accuracy_priority=freq")
        self.ok("set_level", "pc12", "100")
        self.ok("set_prescale", "pc12", "70000")           # 7 ticks of 384 MHz / 65535
        with open(os.path.join(self.dir, "run", "pc12")) as f:
            self.assertIn("prescale=65535\n", f.read())
        f, share = self.driver().pin()
        self.assertAlmostEqual(f, 384000000 / 65535 / 7, delta=0.5)
        # counts whose period the kernel cannot give: the longest it can, the same share
        self.ok("set_wc", "pc12", "16000", "48000")        # 10.9 s asked for
        self.assertEqual(self.pwm.attr(13, "period"), "2147483647")
        d = self.driver()
        f, share = d.pin()
        self.assertTrue(d.running)
        self.assertAlmostEqual(1 / f, 2.147, delta=0.01)
        self.assertAlmostEqual(share, 0.25, delta=0.001)
        self.ok("set_prescale", "pc12", "6")               # and back
        f, share = self.driver().pin()
        self.assertAlmostEqual(f, 1000, delta=0.5)
        self.ok("disable_channels", "pc12")
        self.off_and_low()

    def test_a2_vector_12_active_level_0(self):
        self.fresh()
        self.ok("config", "pc12", "freq=100", "max_level=255", "active_level=0")
        d = self.driver()
        self.assertEqual((d.running, d.pin()), (False, "high"))    # idles high from config on
        self.ok("set_level", "pc12", "64")
        f, share = self.driver().pin()
        self.assertAlmostEqual(f, 100, delta=0.1)
        self.assertAlmostEqual(1 - share, 64 / 255, delta=0.001)   # low for a quarter
        self.ok("set_wc", "pc12", "100", "300")                    # 100 ticks active (low)
        f, share = self.driver().pin()
        self.assertAlmostEqual(share, 0.75, delta=0.001)
        self.ok("set_level", "pc12", "255")                        # steadily active: low
        self.assertEqual(self.driver().pin(), "low")
        self.ok("set_level", "pc12", "0")                          # steadily idle: high
        self.assertEqual(self.driver().pin(), "high")
        self.ok("set_level", "pc12", "64")
        self.ok("disable_channels", "pc12")
        d = self.driver()
        self.assertEqual((d.running, d.pin()), (False, "high"))
        self.ok("set_wc", "pc12", "1", "0")
        self.assertEqual(self.driver().pin(), "high")
        self.ok("disable", "pc12")
        self.assertEqual(self.driver().pin(), "high")
        # the kernel's polarity is never written (the driver would store it for channel 0)
        with open(os.path.join(self.dir, "trace")) as f:
            self.assertNotIn("polarity", f.read())
        # configured again the usual way round, the pin idles low
        self.pwm.sync()
        with open(os.path.join(self.pwm.chip, "export"), "w") as f:
            f.write("13")
        self.pwm.sync()
        self.ok("config", "pc12", "freq=1000", "max_level=10")
        self.off_and_low()

    def test_a2_vector_13_upper_case_pin(self):
        self.fresh()
        self.ok("config", "PC12", "freq=1000", "max_level=10")
        self.assertTrue(os.path.exists(os.path.join(self.dir, "run", "pc12")))
        self.ok("set_level", "Pc12", "5")
        self.assertEqual(self.pwm.attr(13, "enable"), "1")
        self.ok("disable", "PC12")
        self.assertFalse(os.path.exists(os.path.join(self.dir, "run", "pc12")))
        self.assertEqual(self.run_pwm("disable", "PA01").returncode, 2)
        self.assertEqual(self.run_pwm("disable", "PZ1").returncode, 1)

    def test_first_disable_of_an_unclaimed_pin(self):
        """Kalico starts with `disable pc12`: exit 0 whether or not the channel exists."""
        self.ok("disable", "pc12")
        self.pwm.sync()
        self.assertFalse(os.path.isdir(os.path.join(self.pwm.chip, "pwm13")))
        self.ok("disable", "pc12")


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
        """The frame buffer as it should be after drawing: the decoded picture as B,G,R,A,
        centred (corner at ((480 - W) / 2, (800 - H) / 2), each rounded toward zero; a larger
        picture cropped evenly), every other pixel as it is now."""
        im = Image.open(path).convert("RGB")
        w, h = im.size
        ox, oy = int((480 - w) / 2), int((800 - h) / 2)
        sx, sy, dx, dy = max(-ox, 0), max(-oy, 0), max(ox, 0), max(oy, 0)
        cw, ch = min(w, 480), min(h, 800)
        before = bytearray(self.fbdata())
        for y in range(ch):
            row = im.crop((sx, sy + y, sx + cw, sy + y + 1)).tobytes()
            out = bytearray()
            for x in range(cw):
                r, g, b = row[3 * x:3 * x + 3]
                out += bytes([b, g, r, 0xFF])
            o = ((dy + y) * 480 + dx) * 4
            before[o:o + len(out)] = out
        return bytes(before)

    def region(self, data, x0, y0, x1, y1):
        return b"".join(data[(y * 480 + x0) * 4:(y * 480 + x1) * 4] for y in range(y0, y1))

    def draw(self, w, h, sub):
        p = self.picture(w, h, sub)
        before = self.fbdata()
        want = self.expect(p)
        r = self.show(p)
        self.assertEqual(r.returncode, 0, r.stderr)
        got = self.fbdata()
        self.assertTrue(got == want, "%dx%d subsampling %d" % (w, h, sub))
        return before, got, Image.open(p).convert("RGB")

    def bgra(self, im, box):
        raw = im.crop(box).tobytes()
        return b"".join(bytes([raw[i + 2], raw[i + 1], raw[i], 0xFF]) for i in range(0, len(raw), 3))

    def test_j1_j2_full_frame(self):
        for sub in (0, 2):  # J1 4:4:4 and J2 4:2:0: libjpeg's decoding
            self.draw(480, 800, sub)

    def test_fourth_byte_ff_without_an_alpha_field(self):
        """OCFS's kernel reports the frame buffer as rgba 8/16,8/8,8/0,0/0 (no alpha field);
        the fourth byte of every pixel drawn is 0xFF all the same."""
        for w, h, sub in ((480, 800, 2), (200, 100, 0)):
            p = self.picture(w, h, sub)
            want = self.expect(p)
            r = self.show(p, geom="480x800,noalpha")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertTrue(self.fbdata() == want, "%dx%d" % (w, h))
        got = self.fbdata()
        self.assertEqual(set(got[3::4]), {0xFF})            # the full frame, then the small one
        self.assertEqual(set(self.region(got, 140, 350, 340, 450)[3::4]), {0xFF})

    def test_j3_small_picture_centred(self):
        before, got, im = self.draw(200, 100, 2)
        self.assertTrue(self.region(got, 140, 350, 340, 450) == self.bgra(im, (0, 0, 200, 100)))
        # all other pixels unchanged
        self.assertTrue(self.region(got, 0, 0, 480, 350) == self.region(before, 0, 0, 480, 350))
        self.assertTrue(self.region(got, 0, 450, 480, 800) == self.region(before, 0, 450, 480, 800))
        self.assertTrue(self.region(got, 0, 350, 140, 450) == self.region(before, 0, 350, 140, 450))
        self.assertTrue(self.region(got, 340, 350, 480, 450) == self.region(before, 340, 350, 480, 450))

    def test_j4_larger_picture_cropped_evenly(self):
        before, got, im = self.draw(640, 900, 2)
        self.assertTrue(got == self.bgra(im, (80, 50, 560, 850)))

    def test_j5_landscape_picture(self):
        before, got, im = self.draw(800, 480, 0)
        self.assertTrue(self.region(got, 0, 160, 480, 640) == self.bgra(im, (160, 0, 640, 480)))
        self.assertTrue(self.region(got, 0, 0, 480, 160) == self.region(before, 0, 0, 480, 160))
        self.assertTrue(self.region(got, 0, 640, 480, 800) == self.region(before, 0, 640, 480, 800))

    def test_j6_one_pixel_larger(self):
        before, got, im = self.draw(481, 801, 2)
        self.assertTrue(got == self.bgra(im, (0, 0, 480, 800)))

    def test_odd_sizes_round_toward_zero(self):
        before, got, im = self.draw(101, 51, 0)       # corner at (189, 374)
        self.assertTrue(self.region(got, 189, 374, 290, 425) == self.bgra(im, (0, 0, 101, 51)))
        before, got, im = self.draw(483, 803, 0)      # (480 - 483) / 2 = -1: starts at 1, 1
        self.assertTrue(got == self.bgra(im, (1, 1, 481, 801)))

    def test_j8_cut_off_in_the_middle(self):
        good = self.picture(480, 800, 2)
        with open(good, "rb") as f:
            data = f.read()
        cut = os.path.join(self.dir, "cut-middle.jpg")
        with open(cut, "wb") as f:
            f.write(data[:len(data) // 2])
        before = self.fbdata()
        r = self.show(cut)
        self.assertEqual(r.returncode, 0, r.stderr)
        got = self.fbdata()
        full = self.bgra(Image.open(good).convert("RGB"), (0, 0, 480, 800))
        rows = 0                                       # the rows that decoded, from the top
        while rows < 800 and got[rows * 1920:(rows + 1) * 1920] == full[rows * 1920:(rows + 1) * 1920]:
            rows += 1
        self.assertGreater(rows, 100)
        self.assertLess(rows, 800)

    def test_j7_missing_and_broken(self):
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
