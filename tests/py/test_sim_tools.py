"""tools/sim.py 与 tools/analyze.py 的自测。运行：python -m unittest discover -s tests/py"""
from __future__ import annotations

import csv
import io
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
TOOLS = REPO / "tools"
sys.path.insert(0, str(TOOLS))

import analyze  # noqa: E402
import sim  # noqa: E402

RUNS = 37
SHARDS = 4


def run_sim(out: Path, *extra: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(TOOLS / "sim.py"), "--dry-run", "--runs", str(RUNS), "--shards", str(SHARDS),
         "--out", str(out), *extra],
        capture_output=True, cwd=str(REPO), timeout=300,
    )


def read_csv(path: Path) -> tuple[list[str], list[list[str]]]:
    with open(path, encoding="utf-8", newline="") as f:
        rows = list(csv.reader(f))
    return rows[0], rows[1:]


class DryRunTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="simtest_"))
        cls.out = cls.tmp / "out with space"
        cls.proc = run_sim(cls.out)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_exit_code(self):
        self.assertEqual(self.proc.returncode, 0, self.proc.stderr.decode("utf-8", "replace"))

    def test_runs_csv_header_and_rows(self):
        header, rows = read_csv(self.out / "runs.csv")
        self.assertEqual(header, sim.RUNS_HEADER)
        self.assertEqual(len(rows), len(sim.ALL_BOTS) * RUNS)
        for bot in sim.ALL_BOTS:
            seeds = sorted(int(r[0]) for r in rows if r[1] == bot)
            self.assertEqual(seeds, list(range(1, RUNS + 1)), f"{bot} 种子应恰好覆盖 1..{RUNS} 各一次")

    def test_placements_csv_header(self):
        header, rows = read_csv(self.out / "placements.csv")
        self.assertEqual(header, sim.PLACEMENTS_HEADER)
        self.assertGreater(len(rows), 0)
        self.assertNotIn(sim.PLACEMENTS_HEADER, rows, "表头只应出现一次")
        for r in rows[:200]:
            self.assertIn(r[6], sim.ROLES)
            self.assertTrue(0 <= int(r[7]) < 20)
            self.assertTrue(0 <= int(r[4]) <= 3)
            self.assertTrue(0 <= int(r[3]) <= 7)

    def test_manifest(self):
        m = json.loads((self.out / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(len(m["tasks"]), len(sim.ALL_BOTS) * SHARDS)
        self.assertTrue(all(t["exit_code"] == 0 and t["status"] == "ok" for t in m["tasks"]))
        self.assertEqual(m["merged"]["runs_rows"], len(sim.ALL_BOTS) * RUNS)
        self.assertEqual(m["failed_tasks"], 0)
        self.assertFalse((self.out / "errors.log").exists())

    def test_deterministic(self):
        out2 = self.tmp / "again"
        self.assertEqual(run_sim(out2).returncode, 0)
        for name in ("runs.csv", "placements.csv"):   # 假数据全部由种子决定（含 seconds 列）
            self.assertEqual(read_csv(self.out / name)[1], read_csv(out2 / name)[1], name)

    def test_refuses_nonempty_out(self):
        p = run_sim(self.out)
        self.assertEqual(p.returncode, 2)

    def test_analyze_all_sections(self):
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = analyze.main([str(self.out), "--md"])
        self.assertEqual(rc, 0)
        md = (self.out / "report.md").read_text(encoding="utf-8")
        for i in range(1, 8):
            self.assertIn(f"## {i}.", md)
        self.assertIn("✓", md)
        self.assertIn("```", md)               # 热力图
        self.assertIn("## 7. 判定汇总", buf.getvalue())

    def test_analyze_cli_on_runs_csv_path(self):
        # 子进程跑一遍，确认在本机控制台编码下不会因 ✓/✗ 崩溃
        p = subprocess.run([sys.executable, str(TOOLS / "analyze.py"), str(self.out / "runs.csv")],
                           capture_output=True, cwd=str(REPO), timeout=120)
        self.assertEqual(p.returncode, 0, p.stderr.decode("utf-8", "replace"))


class FailureTest(unittest.TestCase):
    def test_failed_shard_is_logged_and_others_merged(self):
        with tempfile.TemporaryDirectory(prefix="simfail_") as d:
            out = Path(d) / "o"
            p = run_sim(out, "--dry-run-fail", "honest_p0_s01")
            self.assertEqual(p.returncode, 1)
            log = (out / "errors.log").read_text(encoding="utf-8")
            self.assertIn("honest_p0_s01", log)
            self.assertIn("故意失败", log)
            _, rows = read_csv(out / "runs.csv")
            shard_size = sim.split_seeds(1, RUNS, SHARDS)[1][1]
            self.assertEqual(len(rows), len(sim.ALL_BOTS) * RUNS - shard_size)
            m = json.loads((out / "manifest.json").read_text(encoding="utf-8"))
            bad = [t for t in m["tasks"] if t["status"] != "ok"]
            self.assertEqual([(t["tag"], t["exit_code"]) for t in bad], [("honest_p0_s01", 3)])

    def test_analyze_without_placements(self):
        with tempfile.TemporaryDirectory(prefix="simnopl_") as d:
            out = Path(d) / "o"
            self.assertEqual(run_sim(out, "--bots", "greedy,random").returncode, 0)
            (out / "placements.csv").unlink()
            text = analyze.build_report(*analyze.resolve_inputs(str(out)))
            self.assertIn("缺少 placements.csv", text)
            self.assertIn("缺少 greedy 或 honest 数据", text)


class SeedSplitTest(unittest.TestCase):
    def test_contiguous_non_overlapping(self):
        for runs, shards in [(1000, 8), (37, 4), (5, 8), (1, 1), (10, 3)]:
            parts = sim.split_seeds(100, runs, shards)
            self.assertLessEqual(len(parts), min(runs, shards))
            nxt = 100
            for s0, n in parts:
                self.assertEqual(s0, nxt)
                self.assertGreater(n, 0)
                nxt = s0 + n
            self.assertEqual(nxt, 100 + runs)

    def test_bad_runs(self):
        with self.assertRaises(sim.SimError):
            sim.split_seeds(1, 0, 4)


class CmdQuoteTest(unittest.TestCase):
    def test_plain_and_spaces(self):
        self.assertEqual(sim.quote_cmd_arg("--bot=greedy"), "--bot=greedy")
        self.assertEqual(sim.quote_cmd_arg(r"--out-dir=C:\a b\c"), r'"--out-dir=C:\a b\c"')

    def test_trailing_backslash_doubled(self):
        self.assertEqual(sim.quote_cmd_arg("C:\\a b\\"), '"C:\\a b\\\\"')

    def test_forbidden(self):
        for bad in ('a"b', "50%", "x&y", "a|b", "a^b", "a!b"):
            with self.assertRaises(sim.SimError):
                sim.quote_cmd_arg(bad)

    def test_build_command_for_cmd(self):
        c = sim.build_command(Path(r"C:\x\godot.cmd"), ["--headless", r"--out-dir=C:\a b"])
        self.assertIsInstance(c, str)
        self.assertTrue(c.endswith(' /d /s /c "C:\\x\\godot.cmd --headless "--out-dir=C:\\a b""'), c)
        c2 = sim.build_command(Path(r"C:\my dir\godot.cmd"), ["-a"])
        self.assertTrue(c2.endswith(' /d /s /c ""C:\\my dir\\godot.cmd" -a"'), c2)
        self.assertEqual(sim.build_command(Path(r"C:\x\godot.exe"), ["-a"]), [r"C:\x\godot.exe", "-a"])


class StatsTest(unittest.TestCase):
    def test_wilson_known_values(self):
        lo, hi = analyze.wilson(5, 10)
        self.assertAlmostEqual(lo, 0.2366, places=4)
        self.assertAlmostEqual(hi, 0.7634, places=4)
        lo, hi = analyze.wilson(0, 10)
        self.assertEqual(lo, 0.0)
        self.assertAlmostEqual(hi, 0.2775, places=4)
        lo, hi = analyze.wilson(81, 263)       # Wilson (1927)/维基示例常用值 p≈0.308
        self.assertAlmostEqual(lo, 0.2553, places=3)
        self.assertAlmostEqual(hi, 0.3662, places=3)
        self.assertEqual(analyze.wilson(0, 0), (0.0, 1.0))

    def test_entropy_known_values(self):
        self.assertAlmostEqual(analyze.shannon_entropy([1, 1, 1, 1]), 2.0)
        self.assertAlmostEqual(analyze.shannon_entropy([5, 5, 5, 5]), 2.0)
        self.assertAlmostEqual(analyze.shannon_entropy([3]), 0.0)
        self.assertAlmostEqual(analyze.shannon_entropy([1, 1]), 1.0)
        self.assertAlmostEqual(analyze.shannon_entropy([]), 0.0)
        from collections import Counter
        self.assertAlmostEqual(analyze.shannon_entropy(Counter("abcd")), 2.0)

    def test_slope(self):
        self.assertAlmostEqual(analyze.linear_slope([0, 1, 2, 3], [2, 1.9, 1.8, 1.7]), -0.1)
        self.assertIsNone(analyze.linear_slope([1], [1]))
        self.assertIsNone(analyze.linear_slope([2, 2], [1, 3]))


if __name__ == "__main__":
    unittest.main()
