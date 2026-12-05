# SPDX-License-Identifier: MIT
"""CR2 test vectors 1-3 (cleanroom/CR2-usershare.md) on the host, in a temporary root.

Vectors 4 (insmod on OCFS's kernel) and 5 (/etc bound after first boot) need the printer or
scribbler. With OPENCREATOR_FS=<an opencreator-fs checkout> the test also installs
OpenCreator's real driver.sh and firmwareExe.
Run: python3 -m unittest discover -s cleanroom/CR2-usershare/host-tests
"""
import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
CLEANROOM = os.path.dirname(os.path.dirname(HERE))
SETUP = os.path.join(CLEANROOM, "CR2-usershare", "usershare-setup.sh")
CR1 = os.path.join(CLEANROOM, "CR1-startup")


class Usershare(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="cr2-")
        self.seed = os.path.join(self.dir, "seed")
        self.root = os.path.join(self.dir, "root")
        os.makedirs(os.path.join(self.root, "usr/data"))
        for rel, text in (("usershare/modules/soc_mcu.ko", "k1"), ("usershare/modules/8821cu.ko", "k2"),
                          ("usershare/modules/gt9xx_touch.ko", "k3"),
                          ("usershare/PROGRAM/control/0.0.1/IAPCommand", "iap"),
                          ("usershare/PROGRAM/control/0.0.1/ISPCommand", "isp"),
                          ("usershare/logo.jpeg", "\xff\xd8")):
            self.write(os.path.join(self.seed, rel), text)
        shutil.copy(os.path.join(CR1, "app_startup.sh.in"), self.seed)
        shutil.copy(os.path.join(CR1, "install-app-startup.sh"), self.seed)
        self.oc = os.path.join(self.dir, "opencreator")
        real = os.environ.get("OPENCREATOR_FS")
        if real:
            src = os.path.join(real, "fs/usr/data/opencreator/firmware")
            os.makedirs(os.path.join(self.oc, "firmware"))
            for f in ("driver.sh", "firmwareExe"):
                shutil.copy(os.path.join(src, f), os.path.join(self.oc, "firmware", f))
        else:
            self.write(os.path.join(self.oc, "firmware/driver.sh"), "#!/bin/sh\n")
            self.write(os.path.join(self.oc, "firmware/firmwareExe"),
                       "#!/bin/sh\nmkdir /tmp/opencreator.boot\n")
        self.write(os.path.join(self.root, "usr/data/ocfs-machine"), "Creator5Pro\n")

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    @staticmethod
    def write(path, text):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="latin-1") as f:
            f.write(text)

    def p(self, rel):
        return os.path.join(self.root, "usr/prog", rel)

    def setup_run(self):
        return subprocess.run(["sh", SETUP, self.seed, self.oc], capture_output=True, text=True,
                              env=dict(os.environ, OCFS_ROOT=self.root))

    def sh(self, cmd):
        return subprocess.run(["sh", "-c", cmd], capture_output=True, text=True, cwd=self.root)

    def test_vectors(self):
        r = self.setup_run()
        self.assertEqual(r.returncode, 0, r.stderr)
        fw = self.p("PROGRAM/software/firmwareExe")
        # 1: not an ELF
        self.assertNotEqual(self.sh("head -c 4 '%s' | tail -c 3" % fw).stdout, "ELF")
        # 2: the boot lock
        self.assertEqual(self.sh("grep -q opencreator.boot '%s'" % fw).returncode, 0)
        # 3: the newest control folder holds both flashers, executable
        newest = self.sh("ls -d '%s'/[0-9]* | sort -V | tail -n 1" % self.p("PROGRAM/control")).stdout.strip()
        for t in ("IAPCommand", "ISPCommand"):
            self.assertTrue(os.access(os.path.join(newest, t), os.X_OK))

    def test_layout_and_modes(self):
        self.assertEqual(self.setup_run().returncode, 0)
        modes = {
            "modules/soc_mcu.ko": 0o644, "modules/8821cu.ko": 0o644, "modules/gt9xx_touch.ko": 0o644,
            "PROGRAM/control/0.0.1/IAPCommand": 0o755, "PROGRAM/control/0.0.1/ISPCommand": 0o755,
            "module/driver.sh": 0o755, "PROGRAM/software/firmwareExe": 0o755,
            "wifi/wpa_supplicant.conf": 0o644, "logo.jpeg": 0o644, "app_startup.sh": 0o755,
        }
        for rel, mode in modes.items():
            self.assertEqual(os.stat(self.p(rel)).st_mode & 0o777, mode, rel)
        with open(self.p("wifi/wpa_supplicant.conf")) as f:
            self.assertEqual(f.read(), "ctrl_interface=/var/run/wpa_supplicant\nupdate_config=1\n")
        with open(self.p("app_startup.sh")) as f:
            self.assertIn("\nMACHINE=Creator5Pro\n", f.read())
        leftovers = [n for _, _, fs in os.walk(self.root) for n in fs if ".tmp." in n]
        self.assertEqual(leftovers, [])

    def test_rerun_keeps_user_data(self):
        self.assertEqual(self.setup_run().returncode, 0)
        with open(self.p("wifi/wpa_supplicant.conf"), "a") as f:
            f.write('network={\n\tssid="home"\n}\n')
        os.remove(os.path.join(self.root, "usr/data/ocfs-machine"))
        with open(self.p("app_startup.sh")) as f:
            text = f.read().replace("MACHINE=Creator5Pro", "MACHINE=Creator5")
        with open(self.p("app_startup.sh"), "w") as f:
            f.write(text)
        self.assertEqual(self.setup_run().returncode, 0)
        with open(self.p("wifi/wpa_supplicant.conf")) as f:
            self.assertIn('ssid="home"', f.read())
        with open(self.p("app_startup.sh")) as f:
            self.assertIn("\nMACHINE=Creator5\n", f.read())

    def test_kept_wifi_file_keeps_its_mode(self):
        """A kept file is the user's: a wpa_supplicant.conf written with mode 600 (it holds a
        Wi-Fi password) is neither rewritten nor given another mode by a later run."""
        self.assertEqual(self.setup_run().returncode, 0)
        wpa = self.p("wifi/wpa_supplicant.conf")
        text = 'ctrl_interface=/var/run/wpa_supplicant\nupdate_config=1\nnetwork={\n\tssid="home"\n\tpsk="secret"\n}\n'
        os.remove(wpa)
        fd = os.open(wpa, os.O_WRONLY | os.O_CREAT, 0o600)
        os.write(fd, text.encode())
        os.close(fd)
        os.chmod(wpa, 0o600)
        self.assertEqual(self.setup_run().returncode, 0)
        self.assertEqual(os.stat(wpa).st_mode & 0o777, 0o600)
        with open(wpa) as f:
            self.assertEqual(f.read(), text)
        # the files the set-up itself writes have its modes again
        self.assertEqual(os.stat(self.p("module/driver.sh")).st_mode & 0o777, 0o755)
        self.assertEqual(os.stat(self.p("modules/soc_mcu.ko")).st_mode & 0o777, 0o644)

    def test_refuses_elf_firmwareexe(self):
        with open(os.path.join(self.oc, "firmware/firmwareExe"), "wb") as f:
            f.write(b"\x7fELF\x01\x01opencreator.boot")
        r = self.setup_run()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("ELF", r.stderr)

    def test_missing_seed_part(self):
        os.remove(os.path.join(self.seed, "usershare/PROGRAM/control/0.0.1/ISPCommand"))
        self.assertNotEqual(self.setup_run().returncode, 0)


if __name__ == "__main__":
    unittest.main()
