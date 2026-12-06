# SPDX-License-Identifier: GPL-2.0-or-later
"""CR9 tests on the host: the four SPL files against stand-in headers (stubs/).

The checks themselves are C programs (test_gpt.c, test_mem.c, test_pll.c, test_socid.c),
since the files under test are C for U-Boot's SPL: they are linked against the stand-ins,
the register models (stubs/regmodel.c: every read and write recorded) and a settable
get_ddr_size. This module builds them with the part's Makefile, runs each and wants
"0 failed"; it also compiles each of the four files alone with -Wall -Wextra -Werror -Os.
Run: python3 -m unittest discover -s cleanroom/CR9-spl/host-tests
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
class Cr9(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        r = make("tests")
        if r.returncode:
            raise AssertionError("building the C tests failed:\n" + r.stdout)

    def run_c(self, name, title):
        r = subprocess.run([os.path.join(BUILD, name)], stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True, timeout=120)
        m = re.search(r"^%s: (\d+) checks, (\d+) failed$" % re.escape(title), r.stdout, re.M)
        self.assertIsNotNone(m, r.stdout)
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(m.group(2), "0", r.stdout)
        self.assertGreater(int(m.group(1)), 0)

    def test_spl_1_gpt_partition(self):
        self.run_c("test_gpt", "CR-SPL-1 spl_gpt_partition")

    def test_spl_1_gpt_partition_table_with_end_record(self):
        self.run_c("test_gpt_term", "CR-SPL-1 spl_gpt_partition")

    def test_spl_2_auto_args_mem(self):
        self.run_c("test_mem", "CR-SPL-2 spl_auto_args_mem")

    def test_spl_3_pllsetting(self):
        self.run_c("test_pll", "CR-SPL-3 pllsetting")

    def test_spl_4_check_socid(self):
        self.run_c("test_socid", "CR-SPL-4 check_socid")

    def test_each_file_compiles_cleanly(self):
        r = make("check")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(r.stdout.strip(), "", r.stdout)


if __name__ == "__main__":
    unittest.main()
