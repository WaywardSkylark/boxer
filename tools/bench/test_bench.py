# SPDX-License-Identifier: GPL-2.0-or-later
import contextlib
import io
import unittest

import bench


class Reports(unittest.TestCase):
    def scene(self, step=10):
        status = "map: q3dm8\n" + "".join(
            f"{i} -1 0 player  ^7bot  25000\n" for i in range(8))
        return (status + " 8 0 0 player ^7loopback 25000\nBENCH GPU 3 test\n"
                f"BENCH META 1600 900 0 {step} 9000000 123\n" +
                f"BENCH FRAME 1000000 0 0 0 0 0 0 1000000 17 {step} 8\n"*2400 +
                ("BENCH FRAME 2000000 0 0 0 0 0 0 2000000 18 10 8\n"*600 if step else ""))

    def test_traffic_tail_excluded_from_interval(self):
        m = bench.parse("fixed-q3dm8", self.scene(), 1)["metrics"]
        self.assertEqual(m["interval_ms"], dict(median=1, p99=1, n=2400))
        self.assertEqual(m["bytes_per_s"], dict(median=1700, p99=1800, n=30))
        wall = bench.parse("wall-q3dm8", self.scene(0), 1)
        self.assertNotIn("bytes_per_s", wall["metrics"])

    def test_reject_wrong_workload(self):
        for a,b in (("10 8\n","10 7\n"), ("^7bot","^7connecting"), ("1600","640"),
                    ("17 10 8","17 9 8"), ("1000000 0","2000000 0")):
            with self.assertRaises(ValueError):
                bench.parse("fixed-q3dm8", self.scene().replace(a,b,1), 1)

    def test_tick_normalization(self):
        text = "map: q3dm17\nBENCH SERVER 1234 0 23 42\n"+"BENCH CPU 10000000\n"*30
        self.assertEqual(bench.parse("server-0",text,1)["metrics"]["tick_ms"]["median"],0.5)
        with self.assertRaises(ValueError):
            bench.parse("server-8",text,1)

    def test_noise_floor_and_old_spread(self):
        v = bench.verdict
        self.assertEqual(v([100]*3,[97]*3),"within noise")
        self.assertEqual(v([100,100,94],[95,96,96]),"within noise")
        self.assertEqual(v([100,100,127],[120]*3),"within noise")
        self.assertEqual(v([100,100,127],[132]*3),"slower")
        self.assertIn("no verdict",v([0]*5,[1]*5))
        self.assertEqual(v([100]*3,[90]*3),"faster")
        self.assertEqual(v([100]*3,[110]*3),"slower")

    def test_compare_requires_independent_matching_pairs(self):
        row = bench.parse("fixed-q3dm8", self.scene(), 1)
        rows = [dict(row, start=i, machine=["test"], build={}) for i in range(10)]
        def compare(a,b):
            with contextlib.redirect_stdout(io.StringIO()):
                bench.compare_case(row["case"],a,b)
        a,b = rows[::2], rows[1::2]
        compare(a,b)
        with self.assertRaisesRegex(ValueError,"alternate"):
            compare(rows[:5],rows[5:])
        with self.assertRaisesRegex(ValueError,"five pairs"):
            compare(a[:4],b[:4])
        for key in ("machine","seed","settings","gpu","checksum","build"):
            with self.assertRaises(ValueError):
                compare(a,[dict(b[0],**{key: None}),*b[1:]])


if __name__ == "__main__":
    unittest.main()
