# SPDX-License-Identifier: MIT
"""The printer's model from the package (firstboot/steps/model.sh, ingenic/pack.py), on the host.

The packer writes "ocfs-model=<model>" into ota.bin's second sector; model.sh reads it from
the ota partition (here a file, OCFS_OTA) and makes it the printer's. A package for the
other model than FlashForge's firmware on the printer named is refused, and first boot
(firstboot.sh, run under OCFS_ROOT up to that point) sets nothing up.
Run: python3 -m unittest discover -s firstboot/host-tests
"""
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.dirname(os.path.dirname(HERE))
MODEL_SH = os.path.join(TOP, "firstboot", "steps", "model.sh")
FIRSTBOOT = os.path.join(TOP, "firstboot", "firstboot.sh")
PACK = os.path.join(TOP, "ingenic", "pack.py")
TEMPLATE = os.path.join(TOP, "cleanroom", "CR1-startup", "app_startup.sh.in")

FF_SCRIPT = "#!/bin/sh\nMACHINE=%s\nPID=0000\n# the printer's own start-up\n"


def ota_of_package(model, tmp):
    """ota.bin of a package pack.py writes for MODEL (None: no --model)."""
    k = os.path.join(tmp, "k")
    r = os.path.join(tmp, "r")
    with open(k, "wb") as f:
        f.write(b"\1" * 100)
    with open(r, "wb") as f:
        f.write(b"\2" * 100)
    out = os.path.join(tmp, "p.ingenic")
    cmd = [sys.executable, "-I", PACK, "pack", "--out", out, "--keep-boot",
           "--image", "xImage=" + k, "--image", "rootfs.squashfs=" + r]
    if model:
        cmd += ["--model", model]
    subprocess.run(cmd, check=True, capture_output=True)
    show = subprocess.run([sys.executable, "-I", PACK, "show", out], check=True, capture_output=True, text=True).stdout
    with zipfile.ZipFile(out) as z:
        return z.read("images/ota.bin"), show


class Printer:
    """A root folder for OCFS_ROOT, and an ota partition file."""

    def __init__(self):
        self.dir = tempfile.mkdtemp(prefix="ocfs-model-")
        self.root = os.path.join(self.dir, "root")
        for d in ("usr/prog", "usr/data", "etc", "proc"):
            os.makedirs(self.p(d))
        self.write("etc/ocfs-version", "1.2.3\n")
        self.write("proc/mounts", "/dev/root / squashfs ro 0 0\n")
        self.ota = os.path.join(self.dir, "ota")

    def p(self, rel):
        return os.path.join(self.root, rel)

    def write(self, rel, text):
        os.makedirs(os.path.dirname(self.p(rel)), exist_ok=True)
        with open(self.p(rel), "w") as f:
            f.write(text)

    def read(self, rel):
        try:
            with open(self.p(rel)) as f:
                return f.read()
        except FileNotFoundError:
            return None

    def set_ota(self, data):
        with open(self.ota, "wb") as f:
            f.write(data + bytes(1 << 12))

    def model_sh(self, *args):
        env = dict(os.environ, OCFS_ROOT=self.root, OCFS_OTA=self.ota)
        return subprocess.run(["sh", MODEL_SH] + list(args), env=env, capture_output=True, text=True)

    def cleanup(self):
        shutil.rmtree(self.dir)


class Package(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="ocfs-pack-")
        self.pr = Printer()

    def tearDown(self):
        shutil.rmtree(self.tmp)
        self.pr.cleanup()

    def test_each_model_round_trip(self):
        for model in ("Creator5", "Creator5Pro"):
            ota, show = ota_of_package(model, self.tmp)
            self.assertEqual(ota[:10], b"ota:kernel")
            self.assertEqual(ota[10:512], bytes(502))       # the flag's sector is as before
            self.assertIn("model: %s\n" % model, show)
            self.pr.set_ota(ota)
            r = self.pr.model_sh("package")
            self.assertEqual((r.returncode, r.stdout), (0, model + "\n"))

    def test_no_model(self):
        ota, show = ota_of_package(None, self.tmp)
        self.assertEqual(len(ota), 512)
        self.assertIn("model: none named", show)
        self.pr.set_ota(ota)
        r = self.pr.model_sh("package")
        self.assertEqual((r.returncode, r.stdout), (0, ""))

    def test_other_text_is_no_model(self):
        for junk in (b"ocfs-model=Creator6\n", b"ocfs-model=creator5\n", b"xocfs-model=Creator5\n", b"\xff" * 512):
            self.pr.set_ota(b"ota:kernel".ljust(512, b"\0") + junk.ljust(512, b"\0")[:512])
            self.assertEqual(self.pr.model_sh("package").stdout, "", junk)

    def test_missing_partition(self):
        r = self.pr.model_sh("package")             # OCFS_OTA names no file
        self.assertEqual((r.returncode, r.stdout), (0, ""))


def ota_for(model):
    return b"ota:kernel".ljust(512, b"\0") + ("ocfs-model=%s\n" % model).encode().ljust(512, b"\0")


class SetModel(unittest.TestCase):
    def setUp(self):
        self.pr = Printer()

    def tearDown(self):
        self.pr.cleanup()

    def test_erased_printer(self):
        self.pr.set_ota(ota_for("Creator5Pro"))
        r = self.pr.model_sh("set")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(r.stdout, "model Creator5Pro, from the package\n")
        self.assertEqual(self.pr.read("usr/data/ocfs-machine"), "Creator5Pro\n")

    def test_package_replaces_ocfs_record(self):
        # set up by OCFS before as the other model (or asked on an older OCFS): the package wins
        self.pr.write("usr/data/ocfs-machine", "Creator5Pro\n")
        with open(TEMPLATE) as f:
            self.pr.write("usr/prog/app_startup.sh", f.read().replace("@MACHINE@", "Creator5Pro"))
        self.pr.set_ota(ota_for("Creator5"))
        r = self.pr.model_sh("set")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(r.stdout, "model Creator5, from the package (it was Creator5Pro)\n")
        self.assertEqual(self.pr.read("usr/data/ocfs-machine"), "Creator5\n")
        self.assertEqual(self.pr.model_sh("stock").stdout, "")   # OCFS's own script is no FlashForge record

    def test_stock_printer_same_model(self):
        self.pr.write("usr/prog/app_startup.sh", FF_SCRIPT % "Creator5")
        self.pr.set_ota(ota_for("Creator5"))
        self.assertEqual(self.pr.model_sh("stock").stdout, "Creator5\n")
        r = self.pr.model_sh("set")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(self.pr.read("usr/data/ocfs-machine"), "Creator5\n")

    def test_stock_printer_wrong_package(self):
        for printer, package, want in (("Creator5", "Creator5Pro", "OCFS-creator5-1.2.3.ingenic"),
                                       ("Creator5Pro", "Creator5", "OCFS-creator5pro-1.2.3.ingenic")):
            self.pr.write("usr/prog/app_startup.sh", FF_SCRIPT % printer)
            self.pr.set_ota(ota_for(package))
            r = self.pr.model_sh("set")
            self.assertEqual(r.returncode, 3)
            self.assertIn("WRONG PACKAGE", r.stdout)
            self.assertIn("write %s onto this printer" % want, r.stdout)
            self.assertIsNone(self.pr.read("usr/data/ocfs-machine"))

    def test_stock_copy_kept_aside(self):
        # first boot moved FlashForge's script aside earlier; its copy still counts
        self.pr.write("usr/prog/before-ocfs/app_startup.sh", FF_SCRIPT % "Creator5Pro")
        self.pr.set_ota(ota_for("Creator5"))
        self.assertEqual(self.pr.model_sh("set").returncode, 3)
        self.pr.set_ota(ota_for("Creator5Pro"))
        self.assertEqual(self.pr.model_sh("set").returncode, 0)

    def test_no_model_in_package(self):
        self.pr.write("usr/data/ocfs-machine", "Creator5\n")
        self.pr.set_ota(b"ota:kernel".ljust(512, b"\0"))
        r = self.pr.model_sh("set")
        self.assertEqual(r.returncode, 0)
        self.assertIn("names no model", r.stdout)
        self.assertEqual(self.pr.read("usr/data/ocfs-machine"), "Creator5\n")


class FirstBootRefuses(unittest.TestCase):
    """firstboot.sh under OCFS_ROOT on a printer from FlashForge's firmware: guard, then the
    model step refuses a package for the other model, and nothing more happens."""

    def setUp(self):
        self.pr = Printer()
        self.share = os.path.join(self.pr.dir, "share")
        os.makedirs(os.path.join(self.share, "firstboot", "steps"))
        shutil.copy(MODEL_SH, os.path.join(self.share, "firstboot", "steps", "model.sh"))
        # nothing of the host is mounted: first boot's mount and umount are stubs
        self.stubs = os.path.join(self.pr.dir, "stubs")
        os.makedirs(self.stubs)
        for name in ("mount", "umount"):
            with open(os.path.join(self.stubs, name), "w") as f:
                f.write("#!/bin/sh\necho \"%s $*\" >> \"$OCFS_ROOT/stub.log\"\n" % name)
            os.chmod(os.path.join(self.stubs, name), 0o755)

    def tearDown(self):
        self.pr.cleanup()

    def run_firstboot(self):
        env = dict(os.environ, OCFS_ROOT=self.pr.root, OCFS_OTA=self.pr.ota, OCFS_SHARE=self.share,
                   PATH=self.stubs + os.pathsep + os.environ["PATH"])
        return subprocess.run(["sh", FIRSTBOOT], env=env, capture_output=True, text=True)

    def test_wrong_package(self):
        self.pr.write("usr/prog/app_startup.sh", FF_SCRIPT % "Creator5")
        self.pr.write("usr/prog/PROGRAM/software/x", "x")
        self.pr.set_ota(ota_for("Creator5Pro"))
        r = self.run_firstboot()
        self.assertEqual(r.returncode, 0)
        self.assertIn("ocfs first boot: WRONG PACKAGE: this package is for the Creator 5 Pro, "
                      "but this printer's FlashForge firmware says it is a Creator 5\n", r.stdout)
        self.assertIn("ocfs first boot: nothing was set up: write OCFS-creator5-1.2.3.ingenic onto this printer instead\n",
                      r.stdout)
        self.assertIn("ocfs first boot: not set up: the package is for the other model\n", r.stdout)
        # FlashForge's start-up script no longer runs at boot; its copy is kept aside
        self.assertIsNone(self.pr.read("usr/prog/app_startup.sh"))
        self.assertEqual(self.pr.read("usr/prog/before-ocfs/app_startup.sh"), FF_SCRIPT % "Creator5")
        self.assertIsNotNone(self.pr.read("usr/prog/before-ocfs/PROGRAM/software/x"))   # guard ran
        self.assertIsNone(self.pr.read("usr/prog/.ocfs-firstboot"))
        self.assertIsNone(self.pr.read("usr/prog/etc/ocfs-version"))
        self.assertIsNone(self.pr.read("usr/data/ocfs-machine"))
        self.assertIn("WRONG PACKAGE", self.pr.read("usr/data/ocfs/firstboot.log"))
        # the next boot says it again, and the right package then goes on
        r = self.run_firstboot()
        self.assertIn("WRONG PACKAGE", r.stdout)
        self.pr.set_ota(ota_for("Creator5"))
        r = self.run_firstboot()
        self.assertIn("ocfs first boot: model Creator5, from the package\n", r.stdout)
        self.assertEqual(self.pr.read("usr/data/ocfs-machine"), "Creator5\n")


if __name__ == "__main__":
    unittest.main()
