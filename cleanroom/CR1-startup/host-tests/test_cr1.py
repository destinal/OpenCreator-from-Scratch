# SPDX-License-Identifier: MIT
"""CR1 test vectors (cleanroom/CR1-startup.md) on the host.

app_startup.sh runs under OCFS_ROOT=<a temporary tree> with stub insmod, mount, sync, reboot,
killall and sleep on PATH; a fake /proc (mounts, cmdline) stands in for the kernel's.
Run: python3 -m unittest discover -s cleanroom/CR1-startup/host-tests
"""
import os
import shutil
import struct
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PART = os.path.dirname(HERE)
TEMPLATE = os.path.join(PART, "app_startup.sh.in")
INSTALL = os.path.join(PART, "install-app-startup.sh")
ASK_SRC = os.path.join(PART, "ask-model", "ocfs-ask-model.c")
OPENCREATOR_SED = r"s/^[[:space:]]*MACHINE=\([A-Za-z0-9]*\).*/\1/p"
REAL_SLEEP = shutil.which("sleep")

STUBS = {
    "insmod": 'echo "insmod $*" >> "$OCFS_ROOT/log"\n',
    "mount": 'echo "mount $*" >> "$OCFS_ROOT/log"\n'
             'for a; do src=$dst; dst=$a; done\n'
             'echo "ocfs ${dst#$OCFS_ROOT} ext4 rw 0 0" >> "$OCFS_ROOT/proc/mounts"\n',
    "sync": 'echo sync >> "$OCFS_ROOT/log"\n',
    "reboot": 'echo reboot >> "$OCFS_ROOT/log"\n',
    "killall": 'echo "killall $*" >> "$OCFS_ROOT/log"\nexit 1\n',
    # record the requested time, wait a little so background jobs can run
    "sleep": 'echo "sleep $1" >> "$OCFS_ROOT/log"\nexec %s 0.3\n' % REAL_SLEEP,
}

FWEXE = """#!/bin/sh
echo started >> "$OCFS_ROOT/fwexe.log"
if [ "${FWEXE_REGISTER:-0}" = 1 ]; then
    mkdir -p "$OCFS_ROOT/proc/$$"
    printf '/bin/sh\\000/usr/prog/PROGRAM/software/firmwareExe\\000' > "$OCFS_ROOT/proc/$$/cmdline"
fi
"""


def render(model, dest):
    with open(TEMPLATE) as f:
        text = f.read().replace("@MACHINE@", model)
    with open(dest, "w") as f:
        f.write(text)
    os.chmod(dest, 0o755)


class Root:
    def __init__(self):
        self.dir = tempfile.mkdtemp(prefix="cr1-")
        self.bin = os.path.join(self.dir, ".stubs")
        os.makedirs(self.bin)
        for name, body in STUBS.items():
            p = os.path.join(self.bin, name)
            with open(p, "w") as f:
                f.write("#!/bin/sh\n" + body)
            os.chmod(p, 0o755)
        for d in ("etc/init.d", "proc/1", "usr/prog/modules", "usr/data",
                  "usr/prog/PROGRAM/software"):
            os.makedirs(self.p(d), exist_ok=True)
        self.write("etc/hostname", "ocfs\n")
        self.write("etc/init.d/S99app", "#!/bin/sh\n", 0o755)
        os.symlink("hostname", self.p("etc/hostlink"))
        self.write("proc/mounts", "/dev/root / squashfs ro 0 0\nproc /proc proc rw 0 0\n")
        self.write("proc/1/cmdline", "init\0")
        render("Creator5Pro", self.p("usr/prog/app_startup.sh"))

    def p(self, rel):
        return os.path.join(self.dir, rel)

    def write(self, rel, text, mode=0o644):
        os.makedirs(os.path.dirname(self.p(rel)), exist_ok=True)
        with open(self.p(rel), "w") as f:
            f.write(text)
        os.chmod(self.p(rel), mode)

    def read(self, rel):
        try:
            with open(self.p(rel)) as f:
                return f.read()
        except FileNotFoundError:
            return ""

    def firmware(self):
        self.write("usr/prog/PROGRAM/software/firmwareExe", FWEXE, 0o755)

    def run(self, register=False, timeout=20):
        env = dict(os.environ, OCFS_ROOT=self.dir, PATH=self.bin + ":" + os.environ["PATH"],
                   FWEXE_REGISTER="1" if register else "0")
        start = time.monotonic()
        r = subprocess.run(["sh", self.p("usr/prog/app_startup.sh")], env=env,
                           capture_output=True, text=True, timeout=timeout)
        time.sleep(0.5)  # background firmwareExe copies finish
        self.elapsed = time.monotonic() - start
        return r

    def log(self):
        return self.read("log").splitlines()

    def mounts_of(self, mnt):
        return [l for l in self.read("proc/mounts").splitlines() if l.split()[1] == mnt]

    def cleanup(self):
        shutil.rmtree(self.dir, ignore_errors=True)


class AppStartup(unittest.TestCase):
    def setUp(self):
        self.root = Root()

    def tearDown(self):
        self.root.cleanup()

    def test_v1_copy_and_bind(self):
        r = self.root
        r.firmware()
        self.assertEqual(r.run(register=True).returncode, 0)
        self.assertEqual(r.read("usr/prog/etc/hostname"), "ocfs\n")
        self.assertTrue(os.path.islink(r.p("usr/prog/etc/hostlink")))
        self.assertEqual(os.stat(r.p("usr/prog/etc/init.d/S99app")).st_mode & 0o777, 0o755)
        self.assertFalse(os.path.exists(r.p("usr/prog/etc.new")))
        self.assertIn("mount -o bind %s %s" % (r.p("usr/prog/etc"), r.p("etc")), r.log())
        self.assertEqual(len(r.mounts_of("/etc")), 1)

    def test_v2_present_no_copy(self):
        r = self.root
        r.write("usr/prog/etc/marker", "kept\n")
        r.run()
        self.assertFalse(os.path.exists(r.p("usr/prog/etc/hostname")))
        self.assertEqual(r.read("usr/prog/etc/marker"), "kept\n")
        self.assertEqual(len(r.mounts_of("/etc")), 1)

    def test_v3_already_mounted(self):
        r = self.root
        r.write("usr/prog/etc/marker", "kept\n")
        with open(r.p("proc/mounts"), "a") as f:
            f.write("/dev/mmcblk0p9 /etc ext4 rw 0 0\n")
        r.run()
        self.assertEqual(len(r.mounts_of("/etc")), 1)
        self.assertFalse([l for l in r.log() if l.startswith("mount")])

    def test_v4_already_running(self):
        r = self.root
        r.firmware()
        r.write("proc/321/cmdline", "/bin/sh\0/usr/prog/PROGRAM/software/firmwareExe\0")
        r.run()
        self.assertEqual(r.read("fwexe.log").count("started"), 1)  # one more, then nothing

    def test_v4b_started_once_when_it_keeps_running(self):
        r = self.root
        r.firmware()
        r.run(register=True)
        self.assertEqual(r.read("fwexe.log").count("started"), 1)

    def test_v4c_restarted_when_it_died(self):
        r = self.root
        r.firmware()
        r.run(register=False)
        self.assertEqual(r.read("fwexe.log").count("started"), 2)

    def test_v5_no_firmwareexe(self):
        r = self.root
        res = r.run()
        self.assertEqual(res.returncode, 0)
        log = r.log()
        mods = [l for l in log if l.startswith("insmod")]
        self.assertEqual(len(mods), 3)
        self.assertIn("insmod %s enable_jtag_debug=1" % r.p("usr/prog/modules/soc_mcu.ko"), mods)
        self.assertIn("insmod %s power_on=PB07" % r.p("usr/prog/modules/8821cu.ko"), mods)
        self.assertIn("gtp_irq_gpio=PC07 gtp_max_touch_number=2", mods[2])
        self.assertIn("killall dhcpcd adbserver.sh adbd", log)
        slept = sum(float(l.split()[1]) for l in log if l.startswith("sleep"))
        self.assertLessEqual(slept, 10)
        self.assertNotIn("reboot", log)

    def test_order(self):
        r = self.root
        r.firmware()
        r.run(register=True)
        log = [l.split()[0] + (" " + os.path.basename(l.split()[1]) if l.startswith("insmod") else "")
               for l in r.log() if not l.startswith("sync")]
        self.assertEqual(log, ["insmod soc_mcu.ko", "sleep", "mount", "insmod 8821cu.ko",
                               "killall", "insmod gt9xx_touch.ko", "sleep"])

    def control(self, version, update=True):
        d = "usr/prog/PROGRAM/control/%s/" % version
        self.root.write(d + "run.sh", 'echo "ran %s in $(pwd)" >> "$OCFS_ROOT/ran"\necho output-%s\n'
                        % (version, version), 0o755)
        if update:
            self.root.write(d + "Update", "")

    def test_v6_board_update(self):
        r = self.root
        r.firmware()
        self.control("2.0.1")
        r.write("usr/data/logs/control_run.log", "earlier\n")
        self.assertEqual(r.run().returncode, 0)
        self.assertEqual(r.read("ran"), "ran 2.0.1 in %s\n" % r.p("usr/prog/PROGRAM/control/2.0.1"))
        self.assertEqual(r.read("usr/data/logs/control_run.log"), "earlier\noutput-2.0.1\n")
        log = r.log()
        self.assertIn("reboot", log)
        self.assertEqual(log[log.index("reboot") - 1], "sync")
        self.assertEqual(r.read("fwexe.log"), "")

    def test_v6b_newest_by_version_order(self):
        r = self.root
        self.control("9.0.0", update=False)
        self.control("10.0.0")
        r.run()
        self.assertTrue(r.read("ran").startswith("ran 10.0.0"))

    def test_v6c_newest_without_update_wins(self):
        r = self.root
        self.control("2.0.1")
        self.control("2.0.10", update=False)
        r.run()
        self.assertEqual(r.read("ran"), "")
        self.assertNotIn("reboot", r.log())

    def test_v7_no_update_flag(self):
        r = self.root
        self.control("2.0.1", update=False)
        r.run()
        self.assertEqual(r.read("ran"), "")
        self.assertNotIn("reboot", r.log())

    def test_v8_machine_line(self):
        for model in ("Creator5", "Creator5Pro"):
            path = self.root.p("app_%s.sh" % model)
            render(model, path)
            out = subprocess.run(["sed", "-n", OPENCREATOR_SED, path], capture_output=True, text=True)
            self.assertEqual(out.stdout, model + "\n")

    def test_untouched(self):
        r = self.root
        r.firmware()
        r.write("usr/prog/module/driver.sh", "#!/bin/sh\n", 0o755)
        r.write("usr/data/keep", "x")
        before = {p: r.read(p) for p in ("usr/prog/module/driver.sh",
                                         "usr/prog/PROGRAM/software/firmwareExe", "usr/data/keep")}
        r.run(register=True)
        for p, text in before.items():
            self.assertEqual(r.read(p), text)
        self.assertEqual(sorted(os.listdir(r.p("usr/data"))), ["keep"])


class InstallAppStartup(unittest.TestCase):
    def setUp(self):
        self.root = Root()
        os.remove(self.root.p("usr/prog/app_startup.sh"))
        self.ask = self.root.p(".stubs/ask")

    def tearDown(self):
        self.root.cleanup()

    def install(self, answer="Creator5Pro"):
        with open(self.ask, "w") as f:
            f.write('#!/bin/sh\necho asked >> "$OCFS_ROOT/asked"\necho %s\n' % answer)
        os.chmod(self.ask, 0o755)
        env = dict(os.environ, OCFS_ROOT=self.root.dir)
        return subprocess.run(["sh", INSTALL, TEMPLATE, self.ask], env=env, capture_output=True, text=True)

    def machine(self):
        out = subprocess.run(["sed", "-n", OPENCREATOR_SED, self.root.p("usr/prog/app_startup.sh")],
                             capture_output=True, text=True)
        return out.stdout

    def test_keep_existing(self):
        self.root.write("usr/prog/app_startup.sh", "#!/bin/sh\n  MACHINE=Creator5\nold stuff\n")
        self.assertEqual(self.install().returncode, 0)
        self.assertEqual(self.machine(), "Creator5\n")
        self.assertEqual(self.root.read("asked"), "")
        self.assertIn("insmod", self.root.read("usr/prog/app_startup.sh"))  # replaced by ours
        self.assertEqual(os.stat(self.root.p("usr/prog/app_startup.sh")).st_mode & 0o777, 0o755)

    def test_saved_file(self):
        self.root.write("usr/data/ocfs-machine", "Creator5\n")
        self.assertEqual(self.install().returncode, 0)
        self.assertEqual(self.machine(), "Creator5\n")
        self.assertEqual(self.root.read("asked"), "")

    def test_invalid_existing_then_ask(self):
        self.root.write("usr/prog/app_startup.sh", "MACHINE=Creator6\n")
        self.root.write("usr/data/ocfs-machine", "nonsense\n")
        self.assertEqual(self.install("Creator5Pro").returncode, 0)
        self.assertEqual(self.machine(), "Creator5Pro\n")
        self.assertEqual(self.root.read("usr/data/ocfs-machine"), "Creator5Pro\n")

    def test_ask_and_save(self):
        self.assertEqual(self.install("Creator5").returncode, 0)
        self.assertEqual(self.root.read("asked"), "asked\n")
        self.assertEqual(self.machine(), "Creator5\n")
        self.assertEqual(self.root.read("usr/data/ocfs-machine"), "Creator5\n")

    def test_bad_answer(self):
        r = self.install("")
        self.assertNotEqual(r.returncode, 0)
        self.assertFalse(os.path.exists(self.root.p("usr/prog/app_startup.sh")))
        self.assertFalse(os.path.exists(self.root.p("usr/data/ocfs-machine")))


EV = struct.Struct("qqHHi")  # struct input_event on a 64-bit host


@unittest.skipUnless(shutil.which("cc"), "no C compiler")
class AskModel(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dir = tempfile.mkdtemp(prefix="cr1-ask-")
        cls.exe = os.path.join(cls.dir, "ocfs-ask-model")
        subprocess.run(["cc", "-O2", "-Wall", "-Werror", "-o", cls.exe, ASK_SRC], check=True)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.dir, ignore_errors=True)

    def tap(self, f, x, y):
        for t, c, v in ((3, 57, 1), (3, 53, x), (3, 54, y), (1, 330, 1), (0, 0, 0),
                        (3, 57, -1), (1, 330, 0), (0, 0, 0)):
            f.write(EV.pack(0, 0, t, c, v))
            f.flush()
            if t == 0 and v == 0 and c == 0:
                time.sleep(0.05)

    def ask(self, taps):
        fb = os.path.join(self.dir, "fb")
        touch = os.path.join(self.dir, "touch")
        with open(fb, "wb") as f:
            f.write(b"\0" * 480 * 800 * 4)
        open(touch, "wb").close()
        env = dict(os.environ, OCFS_FB=fb, OCFS_FB_GEOM="480x800", OCFS_TOUCH=touch)
        p = subprocess.Popen([self.exe], env=env, stdout=subprocess.PIPE, text=True)
        try:
            with open(touch, "ab") as f:
                for x, y in taps:
                    time.sleep(0.6)
                    self.tap(f, x, y)
            out, _ = p.communicate(timeout=10)
        finally:
            p.kill()
        with open(fb, "rb") as f:
            pixels = f.read()
        return p.returncode, out, pixels

    def test_pro(self):
        code, out, pixels = self.ask([(600, 300), (100, 100)])
        self.assertEqual((code, out), (0, "Creator5Pro\n"))
        self.assertTrue(all(pixels[i + 3] == 0xFF for i in range(0, len(pixels), 4 * 997)))

    def test_plain(self):
        code, out, _ = self.ask([(30, 60), (200, 300), (700, 400)])  # the title is not a button
        self.assertEqual((code, out), (0, "Creator5\n"))


if __name__ == "__main__":
    unittest.main()
