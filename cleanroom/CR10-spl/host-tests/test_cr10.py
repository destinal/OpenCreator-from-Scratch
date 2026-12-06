# SPDX-License-Identifier: GPL-2.0-or-later
"""CR10 tests on the host: spl_ota_slot.c against stand-in headers (stubs/).

The checks themselves are a C program (test_ota.c), since the file under test is C for
U-Boot's SPL: it is linked against a recording fake block device, a settable partition
table, a fake spl_parse_image_header() and fakes of puts, hang and flush_cache_all, and
built twice (the command lines as addresses, and as texts). This module builds both with
the part's Makefile, runs each and wants "0 failed"; it also compiles the file alone with
-Wall -Wextra -Werror -Os and, when a MIPS cross compiler is on PATH, checks its size
against the specification's budget (450 bytes of code, strings and data).
Run: python3 -m unittest discover -s cleanroom/CR10-spl/host-tests
"""
import os
import re
import shutil
import subprocess
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PART = os.path.dirname(HERE)
BUILD = os.path.join(HERE, "build")


def make(*targets):
    return subprocess.run(["make", "-s", "-B", "-C", PART] + list(targets),
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)


@unittest.skipUnless(shutil.which("cc") and shutil.which("make"), "no C compiler or make")
class Cr10(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        r = make("tests")
        if r.returncode:
            raise AssertionError("building the C tests failed:\n" + r.stdout)

    def run_c(self, name):
        r = subprocess.run([os.path.join(BUILD, name)], stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True, timeout=120)
        m = re.search(r"^CR10 spl_ota_slot: (\d+) checks, (\d+) failed$", r.stdout, re.M)
        self.assertIsNotNone(m, r.stdout)
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(m.group(2), "0", r.stdout)
        self.assertGreater(int(m.group(1)), 0)

    def test_slot_choice_and_load_args_as_addresses(self):
        self.run_c("test_ota")

    def test_slot_choice_and_load_args_as_texts(self):
        self.run_c("test_ota_text")

    def test_file_compiles_cleanly(self):
        r = make("check")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(r.stdout.strip(), "", r.stdout)

    def test_size_budget(self):
        r = make("size")
        if "no MIPS cross compiler" in r.stdout:
            self.skipTest("no MIPS cross compiler on PATH")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertRegex(r.stdout, r"non-PIC: \d+ bytes \(budget 450\)")


if __name__ == "__main__":
    unittest.main()
