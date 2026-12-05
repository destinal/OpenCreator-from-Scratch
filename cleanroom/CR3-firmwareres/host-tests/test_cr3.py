# SPDX-License-Identifier: MIT
"""CR3 test vectors (cleanroom/CR3-firmwareres.md) on the host, in a temporary root.

Vector 4 (Kalico loads with OpenCreator's config) is checked here by reading the files the
way the specification says Kalico does: one JSON object each, every key a finite number. The
full check is Klipper starting on the printer or in scribbler.
With OPENCREATOR_FS=<an opencreator-fs checkout>, the defaults are also compared with
OpenCreator's printer.creator5.cfg.
Run: python3 -m unittest discover -s cleanroom/CR3-firmwareres/host-tests
"""
import json
import math
import os
import re
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(os.path.dirname(HERE), "firmwareres-defaults.sh")

EXTRUDER = {
    "t0_offset_x": 15.800, "t0_offset_y": 215.280, "t0_offset_z": 1.460,
    "t1_offset_x": 15.820, "t1_offset_y": 215.280, "t1_offset_z": 1.467,
    "t2_offset_x": 15.550, "t2_offset_y": 216.085, "t2_offset_z": 1.406,
    "t3_offset_x": 15.864, "t3_offset_y": 215.340, "t3_offset_z": 1.437,
    "x_check_pos": 298.219, "y_check_pos": 56.472,
    "x_check_pos1": 298.605, "y_check_pos1": 107.100,
    "x_check_pos2": 298.200, "y_check_pos2": 156.920,
    "x_check_pos3": 298.238, "y_check_pos3": 207.140,
    "x_station_pos": 28.815, "y_station_pos": 215.097, "z_station_pos": -1.078,
}
ZOFFSET = {"z_offset_t1": 0.0, "z_offset_t2": 0.0, "z_offset_t3": 0.0, "z_offset_t4": 0.0}
TEST = {"cylinder_x": 28.815, "cylinder_y": 215.097, "tempOffset": 0.0}
EXPECTED = {"extruder.json": EXTRUDER, "zoffset.json": ZOFFSET, "test.json": TEST}


class Defaults(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="cr3-")
        self.dir = os.path.join(self.root, "usr/data/firmwareRes/config")

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def run_script(self, path=None):
        env = dict(os.environ, OCFS_ROOT=self.root)
        if path is not None:
            env["PATH"] = path
        return subprocess.run([shutil.which("sh"), SCRIPT], env=env, capture_output=True, text=True)

    def load(self, name):
        with open(os.path.join(self.dir, name)) as f:
            return f.read()

    def put(self, name, text):
        os.makedirs(self.dir, exist_ok=True)
        with open(os.path.join(self.dir, name), "w") as f:
            f.write(text)

    def test_v1_all_written(self):
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual(sorted(os.listdir(self.dir)), sorted(EXPECTED))
        for name, want in EXPECTED.items():
            text = self.load(name)
            data = json.loads(text)
            self.assertEqual(data, want, name)
            self.assertTrue(all(isinstance(v, float) for v in data.values()), name)
            # as Kalico writes them: sorted keys, indent 3
            self.assertEqual(text, json.dumps(want, indent=3, sort_keys=True) + "\n", name)
            self.assertEqual(os.stat(os.path.join(self.dir, name)).st_mode & 0o777, 0o644)

    def test_v2_existing_kept(self):
        original = '{\n   "z_offset_t1": 0.12\n}\n'
        self.put("zoffset.json", original)
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual(self.load("zoffset.json"), original)
        self.assertEqual(json.loads(self.load("extruder.json")), EXTRUDER)
        self.assertEqual(json.loads(self.load("test.json")), TEST)

    def test_v3_empty_rewritten(self):
        self.put("test.json", "")
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual(json.loads(self.load("test.json")), TEST)

    def test_invalid_kept_with_warning(self):
        self.put("extruder.json", "garbage")
        r = self.run_script()
        self.assertEqual(self.load("extruder.json"), "garbage")
        self.assertIn("warning", r.stderr)

    def test_invalid_kept_without_python(self):
        self.put("extruder.json", "[1, 2]")
        bindir = os.path.join(self.root, "bin")
        os.makedirs(bindir)
        for tool in ("cat", "chmod", "sync", "mv", "rm", "mkdir", "tr", "head"):
            os.symlink(shutil.which(tool), os.path.join(bindir, tool))
        r = self.run_script(path=bindir)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.load("extruder.json"), "[1, 2]")
        self.assertIn("warning", r.stderr)
        self.assertEqual(json.loads(self.load("zoffset.json")), ZOFFSET)

    def test_v4_readable_as_kalico_reads_them(self):
        self.run_script()
        for name in EXPECTED:
            data = json.loads(self.load(name))
            self.assertIsInstance(data, dict)
            for key, value in data.items():
                self.assertTrue(math.isfinite(float(value)), key)
        ex = json.loads(self.load("extruder.json"))
        for t in range(4):
            for axis in "xyz":
                self.assertIn("t%d_offset_%s" % (t, axis), ex)
            suffix = str(t) if t else ""
            self.assertIn("x_check_pos" + suffix, ex)
            self.assertIn("y_check_pos" + suffix, ex)
        self.assertIn("tempOffset", json.loads(self.load("test.json")))

    @unittest.skipUnless(os.environ.get("OPENCREATOR_FS"), "OPENCREATOR_FS not set")
    def test_matches_opencreator_config(self):
        cfg = os.path.join(os.environ["OPENCREATOR_FS"], "fs/usr/data/config/printer.creator5.cfg")
        with open(cfg) as f:
            values = dict(re.findall(r"^(\w+):\s*([-\d.]+)\s*$", f.read(), re.M))
        for t in range(4):
            suffix = str(t) if t else ""
            for axis in "xyz":
                self.assertEqual(EXTRUDER["t%d_offset_%s" % (t, axis)], float(values["t%d_measure_%s" % (t, axis)]))
            self.assertEqual(EXTRUDER["x_check_pos" + suffix], float(values["t%d_dock_x" % t]))
            self.assertEqual(EXTRUDER["y_check_pos" + suffix], float(values["t%d_dock_y" % t]))
        self.assertEqual(EXTRUDER["x_station_pos"], float(values["station_x"]))
        self.assertEqual(EXTRUDER["y_station_pos"], float(values["station_y"]))


if __name__ == "__main__":
    unittest.main()
