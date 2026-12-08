#!/usr/bin/env python3
"""对 tools/sim.py 产出的 runs.csv / placements.csv 做统计，按设计文档第 4 节的调参目标给出判定。

用法示例：
    python tools/analyze.py research/sim/20261015-120000 --md
    python tools/analyze.py path/to/runs.csv

输入：输出目录（内含 runs.csv、placements.csv）或 runs.csv 路径（placements.csv 取同目录）。
输出：报告打印到 stdout；--md 时另写 <目录>/report.md（UTF-8）。
只依赖 Python 3.11 标准库。
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

from analyze_archetype import section_archetype   # 流派一节（2026-10-17）

BOT_ORDER = ("greedy", "honest", "random")
ROLES = ("source", "mul", "add", "agg", "cond", "link", "fake", "clean")
END_REASONS = ("win", "suspicion", "quota")
N_SEASONS, N_TURNS, ROWS, COLS = 8, 4, 4, 5

# 设计文档第 4 节的调参目标
GREEDY_RANGE = (0.25, 0.40)
RANDOM_MAX = 0.05
HONEST_GAP_PP = 15.0
TOP_CELL_MAX = 0.60
ENTROPY_COLLAPSE_SLOPE = -0.05
MIN_ROLE_SAMPLES = 30      # 某角色落点少于此数不判定
MIN_SEASON_RUNS = 10       # 某季进入熵斜率拟合的最少局数

OK, NG, NA = "✓", "✗", "—"


# --------------------------------------------------------------------------- 统计函数

def wilson(k: int, n: int, z: float = 1.96) -> tuple[float, float]:
    """二项比例 k/n 的 Wilson 得分区间（默认 95%）。n=0 返回 (0, 1)。"""
    if n <= 0:
        return 0.0, 1.0
    p = k / n
    denom = 1 + z * z / n
    center = (p + z * z / (2 * n)) / denom
    half = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / denom
    return max(0.0, center - half), min(1.0, center + half)


def shannon_entropy(counts) -> float:
    """以 bit 为单位的 Shannon 熵；counts 为计数序列或 Counter。"""
    vals = [c for c in (counts.values() if hasattr(counts, "values") else counts) if c > 0]
    total = sum(vals)
    if total <= 0:
        return 0.0
    return -sum(c / total * math.log2(c / total) for c in vals) + 0.0


def linear_slope(xs, ys) -> float | None:
    """最小二乘斜率；点数 < 2 或 x 无变化返回 None。"""
    if len(xs) < 2:
        return None
    mx, my = statistics.fmean(xs), statistics.fmean(ys)
    sxx = sum((x - mx) ** 2 for x in xs)
    if sxx == 0:
        return None
    return sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sxx


def diff_ci(k1, n1, k2, n2, z=1.96) -> tuple[float, float]:
    """两比例之差 p1-p2 的 Wald 95% 区间（用于胜率差的粗略不确定度）。"""
    p1, p2 = k1 / n1, k2 / n2
    se = math.sqrt(p1 * (1 - p1) / n1 + p2 * (1 - p2) / n2)
    d = p1 - p2
    return d - z * se, d + z * se


# --------------------------------------------------------------------------- 读数据

def resolve_inputs(arg: str) -> tuple[Path, Path, Path | None]:
    p = Path(arg).resolve()
    if p.is_dir():
        runs = p / "runs.csv"
    else:
        runs, p = p, p.parent
    if not runs.is_file():
        raise SystemExit(f"错误：找不到 {runs}")
    pl = p / "placements.csv"
    return p, runs, (pl if pl.is_file() else None)


def _int(row, k, default=0):
    try:
        return int(float(row[k]))
    except (KeyError, TypeError, ValueError):
        return default


def bot_sort_key(bot: str):
    return (BOT_ORDER.index(bot) if bot in BOT_ORDER else len(BOT_ORDER), bot)


def load_runs(path: Path) -> tuple[dict, list[str]]:
    groups: dict[tuple[str, str], list[dict]] = defaultdict(list)
    warnings, seen, diffs = [], set(), set()
    with open(path, encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            key = (row["bot"], row["profile"])
            rk = (row["bot"], row["profile"], row["seed"])
            if rk in seen:
                warnings.append(f"重复局：bot={rk[0]} profile={rk[1]} seed={rk[2]}")
            seen.add(rk)
            diffs.add(row.get("difficulty", ""))
            groups[key].append({
                "won": _int(row, "won"), "end_season": _int(row, "end_season"),
                "end_reason": row.get("end_reason", ""), "fakes": _int(row, "fakes"),
            })
    if len(diffs) > 1:
        warnings.append(f"数据含多个难度 {sorted(diffs)}，本报告未按难度拆分")
    if len(warnings) > 10:
        warnings = warnings[:10] + [f"……共 {len(warnings)} 条警告"]
    return dict(groups), warnings


def load_placements(path: Path) -> dict:
    """流式聚合：角色落点、每局每季的牌 id 计数、假账牌回合分布。"""
    role_cells: dict = defaultdict(lambda: defaultdict(Counter))
    season_cards: dict = defaultdict(Counter)
    fake_turns: dict = defaultdict(Counter)
    with open(path, encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            g = (row["bot"], row["profile"])
            cell, turn, season = _int(row, "cell", -1), _int(row, "turn", -1), _int(row, "season", -1)
            role = row["role"]
            if 0 <= cell < ROWS * COLS:
                role_cells[g][role][cell] += 1
            season_cards[(g, row["seed"], season)][row["card_id"]] += 1
            if role == "fake":
                fake_turns[g][turn] += 1
    entropy: dict = defaultdict(lambda: defaultdict(list))
    for (g, _seed, season), cnt in season_cards.items():
        entropy[g][season].append(shannon_entropy(cnt))
    return {"role_cells": role_cells, "entropy": entropy, "fake_turns": fake_turns}


# --------------------------------------------------------------------------- 指标计算

def win_stats(runs: list[dict]) -> dict:
    n = len(runs)
    k = sum(r["won"] for r in runs)
    lo, hi = wilson(k, n)
    reasons = Counter(r["end_reason"] for r in runs)
    return {"n": n, "k": k, "p": k / n if n else 0.0, "lo": lo, "hi": hi, "reasons": reasons,
            "avg_end": statistics.fmean(r["end_season"] for r in runs) if n else 0.0}


def role_top(cells: Counter) -> tuple[int, float, int]:
    n = sum(cells.values())
    if n == 0:
        return -1, 0.0, 0
    cell, c = max(cells.items(), key=lambda kv: (kv[1], -kv[0]))
    return cell, c / n, n


def entropy_curve(by_season: dict) -> tuple[list, float | None]:
    curve = []
    for s in range(N_SEASONS):
        vals = by_season.get(s, [])
        curve.append((s, statistics.fmean(vals) if vals else None, len(vals)))
    pts = [(s, h) for s, h, n in curve if h is not None and n >= MIN_SEASON_RUNS]
    slope = linear_slope([s for s, _ in pts], [h for _, h in pts]) if len(pts) >= 3 else None
    return curve, slope


# --------------------------------------------------------------------------- 报告

def pct(x: float, d: int = 1) -> str:
    return f"{x * 100:.{d}f}%"


def cell_name(cell: int) -> str:
    return f"#{cell}(r{cell // COLS},c{cell % COLS})"


class Report:
    def __init__(self):
        self.lines: list[str] = []
        self.verdicts: list[str] = []

    def add(self, *lines: str) -> None:
        self.lines.extend(lines)

    def table(self, header: list[str], rows: list[list]) -> None:
        self.add("| " + " | ".join(header) + " |", "|" + "|".join("---" for _ in header) + "|")
        for r in rows:
            self.add("| " + " | ".join(str(c) for c in r) + " |")
        self.add("")

    def verdict(self, ok: bool | None, scope: str, text: str) -> str:
        mark = NA if ok is None else (OK if ok else NG)
        line = f"{mark} [{scope}] {text}"
        self.verdicts.append(line)
        return line

    def text(self) -> str:
        return "\n".join(self.lines) + "\n"


def judge_greedy(ws) -> tuple[bool, str]:
    lo, hi = GREEDY_RANGE
    ok = lo <= ws["p"] <= hi
    ci = f"95% 区间 {pct(ws['lo'])}~{pct(ws['hi'])}"
    if ok and not (lo <= ws["lo"] and ws["hi"] <= hi):
        tail = "，但区间越出目标带，样本还不足以确认"
    elif not ok and ws["lo"] <= hi and ws["hi"] >= lo:
        tail = "，区间与目标带有重叠，可能是样本波动"
    else:
        tail = ""
    return ok, f"贪心胜率 {pct(ws['p'])}（{ci}），目标 {pct(lo, 0)}~{pct(hi, 0)}{tail}"


def section_winrate(rep: Report, groups: dict, profiles: list[str]) -> dict:
    rep.add("## 1. 胜率与结局", "")
    stats = {}
    rows = []
    for (bot, prof) in sorted(groups, key=lambda g: (g[1], bot_sort_key(g[0]))):
        ws = win_stats(groups[(bot, prof)])
        stats[(bot, prof)] = ws
        rs = ws["reasons"]
        reason_txt = " / ".join(f"{r} {pct(rs.get(r, 0) / ws['n'])}" for r in END_REASONS)
        other = sum(c for r, c in rs.items() if r not in END_REASONS)
        if other:
            reason_txt += f" / 其他 {pct(other / ws['n'])}"
        rows.append([bot, prof, ws["n"], pct(ws["p"]), f"{pct(ws['lo'])}~{pct(ws['hi'])}", reason_txt,
                     f"{ws['avg_end']:.2f}"])
    rep.table(["bot", "profile", "局数", "胜率", "Wilson 95%", "结局 win/suspicion/quota",
               "平均 end_season(0~7)"], rows)
    return stats


def section_targets(rep: Report, stats: dict, profiles: list[str]) -> dict:
    rep.add("## 2. 胜率目标判定", "")
    summary = {}
    for prof in profiles:
        g, h, r = (stats.get((b, prof)) for b in BOT_ORDER)
        rep.add(f"**profile = {prof}**", "")
        s = {}
        if g:
            ok, txt = judge_greedy(g)
            s["greedy_ok"] = ok
            rep.add("- " + rep.verdict(ok, prof, txt))
        else:
            rep.add("- " + rep.verdict(None, prof, "缺少 greedy 数据，无法判定贪心胜率"))
        if r:
            ok = r["p"] < RANDOM_MAX
            s["random_ok"] = ok
            rep.add("- " + rep.verdict(ok, prof, f"随机胜率 {pct(r['p'])}（95% 上界 {pct(r['hi'])}），"
                                                  f"目标 < {pct(RANDOM_MAX, 0)}"
                                       + ("" if ok or r["lo"] >= RANDOM_MAX else "，区间跨过阈值")))
        else:
            rep.add("- " + rep.verdict(None, prof, "缺少 random 数据，无法判定随机胜率"))
        if g and h:
            gap = (g["p"] - h["p"]) * 100
            dlo, dhi = diff_ci(g["k"], g["n"], h["k"], h["n"])
            ok = gap >= HONEST_GAP_PP
            s["gap"], s["gap_ok"] = gap, ok
            rep.add("- " + rep.verdict(ok, prof, f"诚实比贪心低 {gap:.1f} 个百分点（差值 95% 区间 "
                                                  f"{dlo * 100:.1f}~{dhi * 100:.1f}），目标 ≥ {HONEST_GAP_PP:.0f}"))
        else:
            rep.add("- " + rep.verdict(None, prof, "缺少 greedy 或 honest 数据，无法判定胜率差"))
        rep.add("")
        summary[prof] = s
    return summary


def heatmap_block(role_cells: dict) -> list[str]:
    """8 个角色的 4×5 百分比热力图，每行并排 4 个。"""
    out = []
    for chunk in (ROLES[:4], ROLES[4:]):
        title = "".join(f"{(r + ' (n=' + str(sum(role_cells.get(r, {}).values())) + ')'):<24}" for r in chunk)
        out.append(title.rstrip())
        for row in range(ROWS):
            parts = []
            for r in chunk:
                cnt = role_cells.get(r, Counter())
                n = sum(cnt.values())
                cells = [f"{(cnt.get(row * COLS + c, 0) / n * 100):3.0f}" if n else "  ." for c in range(COLS)]
                parts.append(f"{' '.join(cells):<24}")
            out.append("".join(parts).rstrip())
        out.append("")
    return out


def section_placements(rep: Report, pl: dict | None, groups: list) -> dict:
    rep.add("## 3. 角色落点分布", "")
    summary = {}
    if pl is None:
        rep.add("缺少 placements.csv，跳过。", "")
        return summary
    rows = []
    for g in groups:
        bot, prof = g
        rc = pl["role_cells"].get(g, {})
        worst = None
        for role in ROLES:
            cell, share, n = role_top(rc.get(role, Counter()))
            if n == 0:
                rows.append([bot, prof, role, 0, NA, NA, f"{NA} 无落点"])
                continue
            if bot == "random":
                mark, note = NA, "随机 bot 不判定"
            elif n < MIN_ROLE_SAMPLES:
                mark, note = NA, f"样本 < {MIN_ROLE_SAMPLES}"
            else:
                ok = share < TOP_CELL_MAX
                mark = OK if ok else NG
                note = "分散" if ok else f"集中在 {cell_name(cell)}"
                rep.verdict(ok, f"{bot}/{prof}",
                            f"{role} 最高频格 {cell_name(cell)} 占 {pct(share)}，目标 < {pct(TOP_CELL_MAX, 0)}")
                if worst is None or share > worst[1]:
                    worst = (role, share)
            rows.append([bot, prof, role, n, cell_name(cell), pct(share), f"{mark} {note}"])
        summary[g] = worst
    rep.table(["bot", "profile", "role", "落点数", "最高频单格", "占比", "判定"], rows)
    rep.add("热力图（每格为该角色落在该格的百分比；行 = cell//5，列 = cell%5）", "")
    for g in groups:
        rep.add(f"**{g[0]} / {g[1]}**", "", "```")
        rep.add(*heatmap_block(pl["role_cells"].get(g, {})))
        rep.add("```", "")
    return summary


def section_entropy(rep: Report, pl: dict | None, groups: list) -> dict:
    rep.add("## 4. 每季用牌多样性（本季放过的牌 id 的 Shannon 熵，bit，按局平均）", "")
    summary = {}
    if pl is None:
        rep.add("缺少 placements.csv，跳过。", "")
        return summary
    rows = []
    for g in groups:
        curve, slope = entropy_curve(pl["entropy"].get(g, {}))
        cells = [f"{h:.2f} (n={n})" if h is not None else NA for _, h, n in curve]
        if slope is None:
            mark = rep.verdict(None, f"{g[0]}/{g[1]}", f"可拟合的季数不足 3（每季至少 {MIN_SEASON_RUNS} 局），无法判定熵趋势")
            st = NA
        else:
            ok = slope >= ENTROPY_COLLAPSE_SLOPE
            mark = rep.verdict(ok, f"{g[0]}/{g[1]}",
                               f"熵斜率 {slope:+.3f} bit/季，" + ("未塌缩" if ok else "随季数塌缩")
                               + f"（阈值 {ENTROPY_COLLAPSE_SLOPE}）")
            st = f"{slope:+.3f}"
        summary[g] = slope
        rows.append([g[0], g[1], *cells, st, mark.split(" ")[0]])
    rep.table(["bot", "profile", *[f"S{s}" for s in range(N_SEASONS)], "斜率/季", "判定"], rows)
    rep.add("注：后期季只包含活到该季的局（幸存者偏差）；每季最多 4 次放牌，熵上限 2 bit，"
            "放牌次数少的季熵天然偏低。", "")
    return summary


def section_fakes(rep: Report, pl: dict | None, groups: list) -> None:
    rep.add("## 5. 假账牌（role=fake）落在第几回合", "")
    if pl is None:
        rep.add("缺少 placements.csv，跳过。", "")
        return
    rows = []
    for g in groups:
        ft = pl["fake_turns"].get(g, Counter())
        n = sum(ft.values())
        cells = [f"{pct(ft.get(t, 0) / n)}" if n else NA for t in range(N_TURNS)]
        rows.append([g[0], g[1], n, *cells])
    rep.table(["bot", "profile", "假账落点数", *[f"turn {t}（第 {t + 1} 回合）" for t in range(N_TURNS)]], rows)
    rep.add("观察项，不做判定。", "")


def section_matrix(rep: Report, profiles: list[str], stats: dict, targets: dict, top: dict, slopes: dict) -> None:
    rep.add("## 6. 参数矩阵对照", "")
    if len(profiles) < 2:
        rep.add("只有 1 个 profile，跳过。", "")
        return

    def mark(v):
        return NA if v is None else (OK if v else NG)

    rows = []
    for prof in profiles:
        g, h, r = (stats.get((b, prof)) for b in BOT_ORDER)
        t = targets.get(prof, {})
        worst = top.get(("greedy", prof))
        slope = slopes.get(("greedy", prof))
        rows.append([
            prof,
            f"{mark(t.get('greedy_ok'))} {pct(g['p'])}" if g else NA,
            pct(h["p"]) if h else NA,
            f"{mark(t.get('random_ok'))} {pct(r['p'])}" if r else NA,
            f"{mark(t.get('gap_ok'))} {t['gap']:.1f}pp" if "gap" in t else NA,
            f"{mark(worst[1] < TOP_CELL_MAX)} {worst[0]} {pct(worst[1])}" if worst else NA,
            f"{mark(slope >= ENTROPY_COLLAPSE_SLOPE)} {slope:+.3f}" if slope is not None else NA,
            f"{g['avg_end']:.2f}" if g else NA,
        ])
    rep.table(["profile", "贪心胜率", "诚实胜率", "随机胜率", "贪心−诚实", "贪心最集中角色",
               "贪心熵斜率", "贪心平均 end_season"], rows)


def build_report(out_dir: Path, runs_path: Path, pl_path: Path | None) -> str:
    groups, warnings = load_runs(runs_path)
    if not groups:
        raise SystemExit(f"错误：{runs_path} 没有数据行")
    pl = load_placements(pl_path) if pl_path else None
    profiles = sorted({p for _, p in groups})
    order = sorted(groups, key=lambda g: (g[1], bot_sort_key(g[0])))

    rep = Report()
    rep.add("# 表格做账 仿真统计报告", "")
    manifest = out_dir / "manifest.json"
    meta = ""
    if manifest.is_file():
        try:
            m = json.loads(manifest.read_text(encoding="utf-8"))
            meta = (f"，模式 {m.get('mode')}，种子 {m.get('seed_start')}~{m.get('seed_end_inclusive')}，"
                    f"git {str(m.get('git_head'))[:8]}，失败任务 {m.get('failed_tasks')}，"
                    f"难度 {m.get('difficulty')}，解锁池 {m.get('unlocked', 'all')}")
        except (OSError, ValueError):
            pass
    rep.add(f"- 数据：`{runs_path}`" + (f" + `{pl_path.name}`" if pl_path else "（无 placements.csv）"),
            f"- 共 {sum(len(v) for v in groups.values())} 局，{len(order)} 组（bot × profile）{meta}", "")
    for w in warnings:
        rep.add(f"- 警告：{w}")
    if warnings:
        rep.add("")

    stats = section_winrate(rep, groups, profiles)
    targets = section_targets(rep, stats, profiles)
    top = section_placements(rep, pl, order)
    slopes = section_entropy(rep, pl, order)
    section_fakes(rep, pl, order)
    section_matrix(rep, profiles, stats, targets, top, slopes)
    section_archetype(rep, runs_path, order)

    rep.add("## 7. 判定汇总", "")
    n_ok = sum(v.startswith(OK) for v in rep.verdicts)
    n_ng = sum(v.startswith(NG) for v in rep.verdicts)
    rep.add(f"通过 {n_ok}，未通过 {n_ng}，无法判定 {len(rep.verdicts) - n_ok - n_ng}。", "")
    failed = [v for v in rep.verdicts if not v.startswith(OK)]
    rep.add(*(f"- {v}" for v in failed + [v for v in rep.verdicts if v.startswith(OK)]))
    rep.add("")
    return rep.text()


def _console_safe(text: str) -> str:
    enc = sys.stdout.encoding or "utf-8"
    try:
        text.encode(enc)
        return text
    except UnicodeEncodeError:
        # GBK 控制台没有 ✓ ✗ −，换成能编码的近似符号
        return text.translate(str.maketrans({"✓": "√", "✗": "×", "−": "-"}))


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="统计 sim.py 的仿真结果并按调参目标判定")
    ap.add_argument("path", help="sim 输出目录，或 runs.csv 路径")
    ap.add_argument("--md", action="store_true", help="另写 <目录>/report.md")
    a = ap.parse_args(argv)
    out_dir, runs_path, pl_path = resolve_inputs(a.path)
    text = build_report(out_dir, runs_path, pl_path)
    try:
        sys.stdout.reconfigure(errors="replace")
    except (AttributeError, ValueError):
        pass
    print(_console_safe(text))
    if a.md:
        md = out_dir / "report.md"
        md.write_text(text, encoding="utf-8")
        print(f"已写入 {md}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
