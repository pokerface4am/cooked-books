"""analyze.py 的「流派」一节（2026-10-17 流派识别）：按 runs.csv 的 archetype / a_* 列统计。

口径见 src/core/archetype.gd：每局把每次重算的本次利润按机制拆成 基础 + 六类，archetype = 六类里累计利润最大的一类
（全 ≤ 0 时为 base），a_<类> = 该类占本局七类之和的比例。

判定（设计目标，[假设]）：赢局里单一流派 ≤ 60%，且至少 4 个流派各占赢局 ≥ 8%。随机 bot 不判定。
只依赖 Python 3.11 标准库。
"""
from __future__ import annotations

import csv
import math
import statistics
from collections import defaultdict
from pathlib import Path

ARCH_KEYS = ("mul", "cond", "rating", "susp", "carry", "neg")
ARCH_ZH = {"base": "基础", "mul": "乘数链", "cond": "条件", "rating": "评级", "susp": "嫌疑花费",
           "carry": "跨季累积", "neg": "负值"}
SINGLE_MAX = 0.60      # 赢局里单一流派占比上限
MIN_SHARE = 0.08       # 「一条流派成立」的赢局占比下限
MIN_ARCHES = 4         # 至少几条流派成立


def _wilson(k: int, n: int, z: float = 1.96) -> tuple[float, float]:
    if n <= 0:
        return 0.0, 1.0
    p = k / n
    d = 1 + z * z / n
    c = (p + z * z / (2 * n)) / d
    h = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / d
    return max(0.0, c - h), min(1.0, c + h)


def _pct(x: float) -> str:
    return f"{x * 100:.1f}%"


def load(runs_path: Path) -> dict | None:
    """{(bot, profile): [ {won, end, arch, shares{k: float}} ]}；没有 archetype 列（旧数据）返回 None。"""
    groups: dict = defaultdict(list)
    with open(runs_path, encoding="utf-8-sig", newline="") as f:
        rd = csv.DictReader(f)
        if "archetype" not in (rd.fieldnames or []):
            return None
        for row in rd:
            try:
                shares = {k: float(row[f"a_{k}"]) for k in ARCH_KEYS}
                won, end = int(float(row["won"])), int(float(row["end_season"]))
            except (KeyError, TypeError, ValueError):
                continue
            groups[(row["bot"], row["profile"])].append(
                {"won": won, "end": end, "arch": row["archetype"], "shares": shares})
    return dict(groups)


def _rows(runs: list[dict]) -> tuple[list[list], dict]:
    wins = [r for r in runs if r["won"]]
    labels = [*ARCH_KEYS, "base"]
    out, win_share = [], {}
    for a in labels:
        rs = [r for r in runs if r["arch"] == a]
        if not rs and a == "base":
            continue
        w = sum(r["won"] for r in rs)
        lo, hi = _wilson(w, len(rs))
        ws = w / len(wins) if wins else 0.0
        win_share[a] = ws
        mean_all = statistics.fmean(r["shares"][a] for r in runs) if a in ARCH_KEYS and runs else None
        mean_win = statistics.fmean(r["shares"][a] for r in wins) if a in ARCH_KEYS and wins else None
        out.append([f"{ARCH_ZH[a]}({a})", len(rs), _pct(len(rs) / len(runs)) if runs else "—",
                    f"{_pct(w / len(rs))}（{_pct(lo)}~{_pct(hi)}）" if rs else "—",
                    f"{statistics.fmean(r['end'] for r in rs):.2f}" if rs else "—",
                    w, _pct(ws),
                    _pct(mean_all) if mean_all is not None else "—",
                    _pct(mean_win) if mean_win is not None else "—"])
    return out, win_share


def section_archetype(rep, runs_path: Path, groups_order: list) -> None:
    """往 analyze.Report 里追加「流派」一节（含判定）。"""
    rep.add("## 6b. 流派（按机制的利润归因）", "")
    data = load(runs_path)
    if data is None:
        rep.add("runs.csv 没有 archetype 列（2026-10-17 之前的数据），跳过。", "")
        return
    rep.add("- 流派 = 本局六类机制（乘数链 / 条件 / 评级 / 嫌疑花费 / 跨季累积 / 负值）里累计利润最大的一类；"
            "「基础」（来源 / 加法 / 聚合 / 链接 / 假账原值）不参与选流派。口径见 `src/core/archetype.gd`。",
            "- 占赢局 = 赢局里该流派的局数占比；平均占比 = 该机制利润占本局总利润的均值（全部局 / 赢局）。", "")
    for g in groups_order:
        runs = data.get(g)
        if not runs:
            continue
        rows, win_share = _rows(runs)
        rep.add(f"**{g[0]} / {g[1]}**（{len(runs)} 局，赢 {sum(r['won'] for r in runs)}）", "")
        rep.table(["流派", "局数", "占全部", "胜率（Wilson 95%）", "平均 end_season", "赢局数", "占赢局",
                   "平均占比·全部", "平均占比·赢局"], rows)
        if g[0] == "random" or not any(r["won"] for r in runs):
            continue
        top_a = max(win_share, key=win_share.get)
        rep.add("- " + rep.verdict(win_share[top_a] <= SINGLE_MAX, f"{g[0]}/{g[1]}",
                                   f"赢局里最大流派 {ARCH_ZH[top_a]} 占 {_pct(win_share[top_a])}，目标 ≤ {_pct(SINGLE_MAX)}"))
        ok_n = sum(1 for a, v in win_share.items() if a != "base" and v >= MIN_SHARE)
        rep.add("- " + rep.verdict(ok_n >= MIN_ARCHES, f"{g[0]}/{g[1]}",
                                   f"赢局占比 ≥ {_pct(MIN_SHARE)} 的流派 {ok_n} 条，目标 ≥ {MIN_ARCHES}"), "")
