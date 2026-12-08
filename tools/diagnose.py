#!/usr/bin/env python3
"""「表格做账」数值诊断：读一个或多个 tools/sim.py 输出目录，输出 Markdown 诊断表。

用法：
    python tools/diagnose.py research/sim/diag_loose research/sim/diag_standard research/sim/diag_strict
    python tools/diagnose.py research/sim/diag_standard --out research/sim/diag_standard/diagnosis.md
    python tools/diagnose.py <目录...> --card-landmark 4 --macro-landmark 5 --min-n 30 --top 5

每个目录须含 runs.csv 与 placements.csv（sim.py 合并后的文件）。难度取自 runs.csv 的 difficulty 列；
多个目录同难度时合并（局的键为 目录序号 + seed + bot + profile，不会串局）。

口径（详见输出里的「口径说明」）：
  - tick 为该次重算的本次利润（含期末冲刺倍率）；同一回合放两张牌时两行 tick 相同，按 (季, 回合) 去重。
  - 「tick 增量」= 本次 tick − 同局同季上一条有记录的 tick（季初表格清空，季内第一次按 tick 本身）。
  - 「拥有某牌」只能从 placements 推断为「放置过」；买了但没抽到/没放的牌看不到。
  - 生存偏差：牌和宏都要活过若干季才拿得到，直接比较「有 vs 没有」会把「活得久」算成「牌强」。
    所以另给「地标」比较：只看活到第 L 季（季索引 0 起）的局，比较「在 L 之前拥有」与否的胜率。
  - 宏获取时间：greedy / honest 每个宏商店必拿一个（偏好表覆盖全部 12 个宏），所以 macros 列第 k 个
    就是在第 macro_after[k] 季之后拿到的；random 只有 50% 概率拿，不能这样推，宏 / 配额分析不含 random。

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
from dataclasses import dataclass, field
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
DIFF_ORDER = ("loose", "standard", "strict")
BOT_ORDER = ("greedy", "honest", "random")
FAKE_TURN_BUCKETS = 4  # 回合 0~3 单列，≥4 合并（加班文化宏可到 5 次重算）


# --------------------------------------------------------------------------- 统计工具

def wilson(k: int, n: int, z: float = 1.96) -> tuple[float, float]:
    """二项比例 Wilson 得分区间；n=0 返回 (0, 1)。"""
    if n <= 0:
        return 0.0, 1.0
    p = k / n
    denom = 1 + z * z / n
    center = (p + z * z / (2 * n)) / denom
    half = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / denom
    return max(0.0, center - half), min(1.0, center + half)


def newcombe(k1: int, n1: int, k2: int, n2: int) -> tuple[float, float, float] | None:
    """p1 − p2 及其 Newcombe（Wilson 混合）95% 区间；任一组为空返回 None。"""
    if n1 <= 0 or n2 <= 0:
        return None
    p1, p2 = k1 / n1, k2 / n2
    l1, u1 = wilson(k1, n1)
    l2, u2 = wilson(k2, n2)
    d = p1 - p2
    lo = d - math.sqrt((p1 - l1) ** 2 + (u2 - p2) ** 2)
    hi = d + math.sqrt((u1 - p1) ** 2 + (p2 - l2) ** 2)
    return d, lo, hi


def quantiles(xs: list[float]) -> tuple[float, float, float] | None:
    """25 / 50 / 75 分位（statistics.quantiles inclusive）；样本 < 2 时退化。"""
    if not xs:
        return None
    if len(xs) == 1:
        return xs[0], xs[0], xs[0]
    q = statistics.quantiles(xs, n=4, method="inclusive")
    return q[0], q[1], q[2]


def pct(x: float, d: int = 1) -> str:
    return f"{x * 100:.{d}f}%"


def pp(x: float) -> str:
    return f"{x * 100:+.1f}"


def fmt_num(x: float) -> str:
    if abs(x) >= 1e6:
        return f"{x:.3g}"
    return f"{x:,.0f}"


def fmt_diff(r) -> str:
    if r is None:
        return "—"
    d, lo, hi = r
    return f"{pp(d)}（{pp(lo)}~{pp(hi)}）"


# --------------------------------------------------------------------------- 数据

@dataclass
class Run:
    key: tuple
    bot: str
    difficulty: str
    won: bool
    end_season: int
    end_reason: str
    fakes: int
    macros: list[str]
    # 由 placements 填充
    rows: list[dict] = field(default_factory=list)


@dataclass
class GameInfo:
    quotas: list[int]
    audit_idx: list[int]
    macro_after: list[int]
    ext_mul: float
    quota_mul: dict[str, float]     # 难度 -> quotas.json 的 difficulty.<名>.quota_mul（缺省 1.0）
    start_deck: set[str]
    card_meta: dict[str, dict]      # id -> {role, rarity, name}
    card_order: list[str]
    macro_names: dict[str, str]
    macro_order: list[str]
    macro_quota_mul: dict[str, float] = field(default_factory=dict)   # 宏 id -> effect.quota_mul

    def season_count(self) -> int:
        return len(self.quotas)

    def macros_by(self, run: Run, season: int) -> list[str]:
        """greedy / honest：第 season 季生效的宏（macros[k] 在 macro_after[k] 季后拿到）。"""
        return [m for k, m in enumerate(run.macros) if k < len(self.macro_after) and self.macro_after[k] < season]

    def quota(self, run: Run, season: int) -> float:
        """与 RuleCompiler.quota_for 一致：基础目标 × 难度 quota_mul ×（外部审计师）倍率，最后四舍五入一次。"""
        q = float(self.quotas[season]) * self.quota_mul.get(run.difficulty, 1.0)
        if "extaudit" in self.macros_by(run, season):
            q *= self.ext_mul
        for m in self.macros_by(run, season):   # 宏 effect.quota_mul（2026-10-17：长期挂账）
            q *= self.macro_quota_mul.get(m, 1.0)
        return float(_round_half_away(q))

    def base_quota(self, difficulty: str, season: int) -> int:
        """不含宏的当季目标（表格展示用）。"""
        return _round_half_away(self.quotas[season] * self.quota_mul.get(difficulty, 1.0))


def _round_half_away(x: float) -> int:
    """Godot roundi 的舍入（.5 远离 0）；Python round 是银行家舍入，恰好 .5 时会差 1。"""
    return int(math.floor(abs(x) + 0.5)) * (1 if x >= 0 else -1)


def load_game_info() -> GameInfo:
    data = REPO / "data"
    q = json.loads((data / "quotas.json").read_text(encoding="utf-8"))
    cards = json.loads((data / "cards.json").read_text(encoding="utf-8"))["cards"]
    macros = json.loads((data / "macros.json").read_text(encoding="utf-8"))["macros"]
    meta = {c["id"]: {"role": c["role"], "rarity": c["rarity"], "name": c["name"]["zh"], "susp": c["susp"]}
            for c in cards}
    return GameInfo(
        quotas=[int(x) for x in q["quotas"]],
        audit_idx=[int(x) for x in q.get("audit_idx", [])],
        macro_after=[int(x) for x in q.get("macro_after", [])],
        ext_mul=float(q.get("ext_audit_quota_mul", 1.2)),
        quota_mul={k: float(v.get("quota_mul", 1.0)) for k, v in q.get("difficulty", {}).items()},
        start_deck=set(q.get("start_deck", [])),
        card_meta=meta,
        card_order=[c["id"] for c in cards],
        macro_names={m["id"]: m["name"]["zh"] for m in macros},
        macro_order=[m["id"] for m in macros],
        macro_quota_mul={m["id"]: float(m["effect"]["quota_mul"]) for m in macros if "quota_mul" in m.get("effect", {})},
    )


def _read_csv(path: Path) -> list[dict]:
    with path.open(encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def load_dirs(dirs: list[Path]) -> dict[tuple, Run]:
    runs: dict[tuple, Run] = {}
    for di, d in enumerate(dirs):
        rp, pp_ = d / "runs.csv", d / "placements.csv"
        if not rp.is_file() or not pp_.is_file():
            raise SystemExit(f"diagnose：{d} 下缺少 runs.csv 或 placements.csv")
        for r in _read_csv(rp):
            key = (di, r["seed"], r["bot"], r["profile"])
            if r["end_reason"] == "error":
                print(f"diagnose：跳过 error 局 {key}", file=sys.stderr)
                continue
            runs[key] = Run(key=key, bot=r["bot"], difficulty=r["difficulty"], won=r["won"] == "1",
                            end_season=int(r["end_season"]), end_reason=r["end_reason"],
                            fakes=int(r["fakes"] or 0),
                            macros=[m for m in (r["macros"] or "").split(";") if m])
        for p in _read_csv(pp_):
            key = (di, p["seed"], p["bot"], p["profile"])
            run = runs.get(key)
            if run is None:
                continue
            run.rows.append({"season": int(p["season"]), "turn": int(p["turn"]), "card": p["card_id"],
                             "role": p["role"], "tick": float(p["tick"]), "susp": int(p["susp_after"])})
    return runs


def recalcs_of(run: Run) -> dict[int, list[tuple[int, float]]]:
    """季 → [(回合, tick)]，按回合排序、同回合去重。"""
    out: dict[int, dict[int, float]] = defaultdict(dict)
    for r in run.rows:
        out[r["season"]][r["turn"]] = r["tick"]
    return {s: sorted(t.items()) for s, t in out.items()}


def first_seen(run: Run) -> dict[str, int]:
    """牌 id → 首次放置的季。"""
    seen: dict[str, int] = {}
    for r in run.rows:
        if r["card"] not in seen or r["season"] < seen[r["card"]]:
            seen[r["card"]] = r["season"]
    return seen


def group(runs: dict[tuple, Run]) -> dict[str, dict[str, list[Run]]]:
    g: dict[str, dict[str, list[Run]]] = defaultdict(lambda: defaultdict(list))
    for r in runs.values():
        g[r.difficulty][r.bot].append(r)
    return g


def ordered(keys, order) -> list[str]:
    return [k for k in order if k in keys] + sorted(k for k in keys if k not in order)


# --------------------------------------------------------------------------- 各节

def sec_winrate(out: list[str], g, diffs) -> None:
    out.append("## 1. 胜率（Wilson 95%）\n")
    out.append("| 难度 | bot | 局数 | 胜率 | 95% 区间 | 平均 end_season |")
    out.append("|---|---|---|---|---|---|")
    for d in diffs:
        for b in ordered(g[d].keys(), BOT_ORDER):
            rs = g[d][b]
            k = sum(r.won for r in rs)
            lo, hi = wilson(k, len(rs))
            avg = statistics.fmean(r.end_season for r in rs)
            out.append(f"| {d} | {b} | {len(rs)} | {pct(k / len(rs))} | {pct(lo)}~{pct(hi)} | {avg:.2f} |")
    out.append("")


def sec_deaths(out: list[str], g, diffs, info: GameInfo) -> None:
    out.append("## 2. 出局分布（end_season × end_reason，占该组局数的 %）\n")
    names = [f"S{s}{'(审)' if s in info.audit_idx else ''}" for s in range(info.season_count())]
    out.append("| 难度 | bot | 结局 | " + " | ".join(names) + " | 合计 |")
    out.append("|---|---|---|" + "---|" * info.season_count() + "---|")
    for d in diffs:
        for b in ordered(g[d].keys(), BOT_ORDER):
            rs = g[d][b]
            n = len(rs)
            by = Counter((r.end_reason, r.end_season) for r in rs)
            for reason in ("quota", "suspicion", "win"):
                tot = sum(v for (re_, _), v in by.items() if re_ == reason)
                if tot == 0 and reason != "win":
                    continue
                cells = []
                for s in range(info.season_count()):
                    c = by.get((reason, s), 0)
                    cells.append(pct(c / n) if c else "·")
                out.append(f"| {d} | {b} | {reason} | " + " | ".join(cells) + f" | {pct(tot / n)} |")
    out.append("")


def card_stats(rs: list[Run], info: GameInfo, landmark: int) -> dict[str, dict]:
    def blank() -> dict:
        return {"place": 0, "dsum": 0.0, "dnorm": [], "solo": [], "owners": 0, "own_win": 0,
                "lm_own": 0, "lm_own_win": 0}
    st: dict[str, dict] = {c: blank() for c in info.card_order}
    lm_runs = [r for r in rs if r.end_season >= landmark]
    for run in rs:
        delta: dict[tuple[int, int], float] = {}   # (季, 回合) → 相对同季上一条记录的 tick 增量
        for s, lst in recalcs_of(run).items():
            p = 0.0
            for t, tick in lst:
                delta[(s, t)] = tick - p
                p = tick
        per_turn = Counter((r["season"], r["turn"]) for r in run.rows)
        for r in run.rows:
            c = st.setdefault(r["card"], blank())
            k = (r["season"], r["turn"])
            dn = delta[k] / info.quota(run, r["season"])
            c["place"] += 1
            c["dsum"] += delta[k]
            c["dnorm"].append(dn)
            if per_turn[k] == 1:
                c["solo"].append(dn)
        for cid in first_seen(run):
            st[cid]["owners"] += 1
            st[cid]["own_win"] += run.won
    for run in lm_runs:
        for cid, s in first_seen(run).items():
            if s < landmark:
                st[cid]["lm_own"] += 1
                st[cid]["lm_own_win"] += run.won
    n, w = len(rs), sum(r.won for r in rs)
    ln, lw = len(lm_runs), sum(r.won for r in lm_runs)
    for c in st.values():
        c["naive"] = newcombe(c["own_win"], c["owners"], w - c["own_win"], n - c["owners"])
        c["lm"] = newcombe(c["lm_own_win"], c["lm_own"], lw - c["lm_own_win"], ln - c["lm_own"])
        c["lm_n"] = ln
    return st


def sec_cards(out: list[str], g, diffs, info: GameInfo, landmark: int, min_n: int, top: int) -> None:
    out.append("## 7. 牌（greedy / honest）\n")
    out.append(f"- 「拥有」= 本局放置过；「地标」= 只看活到 S{landmark} 的局，比较 S{landmark} 之前放置过 vs 没放置过的胜率差"
               f"（Newcombe 95% 区间）。起始牌组的牌每局都有，差值只反映「抽到并放下」，标 ★ 不可比。")
    out.append("- 增量/目标 = tick 增量 ÷ 当季目标（均值 / 中位数 / 单放中位数），消除季间量级差；同回合放两张时增量两张共享，"
               "「单放」只取该回合只放这一张的样本，最接近单牌边际价值；均含期末冲刺对最后一次重算的 ×2。"
               "均值受少数爆发值拉动，看中位数更稳。\n")
    for d in diffs:
        for b in ("greedy", "honest"):
            rs = g[d].get(b)
            if not rs:
                continue
            st = card_stats(rs, info, landmark)
            out.append(f"### {d} / {b}\n")
            out.append("| 牌 | 角色 | 稀有 | 放置次数 | 平均 tick 增量 | 增量/目标 均值 / 中位 / 单放中位 | 拥有局 | 朴素胜率差 | 地标拥有局 | 地标胜率差 |")
            out.append("|---|---|---|---|---|---|---|---|---|---|")
            rank = []
            for cid in info.card_order:
                c, m = st[cid], info.card_meta[cid]
                star = " ★" if cid in info.start_deck else ""
                avg = c["dsum"] / c["place"] if c["place"] else 0.0
                nrm = statistics.fmean(c["dnorm"]) if c["dnorm"] else 0.0
                med = statistics.median(c["dnorm"]) if c["dnorm"] else 0.0
                solo = f"{statistics.median(c['solo']):.2f}（n={len(c['solo'])}）" if c["solo"] else "—"
                out.append(f"| {m['name']}({cid}){star} | {m['role']} | {m['rarity']} | {c['place']} | "
                           f"{fmt_num(avg) if c['place'] else '—'} | {nrm:.2f} / {med:.2f} / {solo} | {c['owners']} | "
                           f"{fmt_diff(c['naive'])} | {c['lm_own']}/{c['lm_n']} | {fmt_diff(c['lm'])} |")
                ok = (cid not in info.start_deck and c["lm"] is not None and c["lm_own"] >= min_n
                      and c["lm_n"] - c["lm_own"] >= min_n)
                if ok:
                    rank.append((c["lm"][0], cid))
            rank.sort(reverse=True)
            never = [f"{info.card_meta[c]['name']}({c})" for c in info.card_order if st[c]["place"] == 0]
            label = lambda x: f"{info.card_meta[x[1]]['name']}({x[1]}) {pp(x[0])}"
            out.append("")
            out.append(f"- 地标胜率差最高 {top}（非起始牌、两组各 ≥ {min_n} 局）：" + "；".join(map(label, rank[:top])))
            out.append(f"- 地标胜率差最低 {top}：" + "；".join(map(label, list(reversed(rank))[:top])))
            out.append("- 从未被放置：" + ("、".join(never) if never else "无"))
            out.append("")


def sec_macros(out: list[str], g, diffs, info: GameInfo, landmark: int) -> None:
    out.append("## 6. 宏（greedy）\n")
    out.append(f"- 朴素：全部局里拥有 vs 未拥有；地标：只看活到 S{landmark} 的局，比较 S{landmark} 开始前已拿到 vs 没拿到。")
    out.append("- greedy 按固定偏好表取宏：offshore > sprint > windows > overtime > condfmt > mergecell > autofill > "
               "hiderow > taxadv > freeze > round10 > extaudit。低偏好宏只有在高偏好宏都没刷出时才会被拿，"
               "所以「拥有低偏好宏」≈「这局宏运差」，差值含选择偏差。\n")
    for d in diffs:
        rs = g[d].get("greedy")
        if not rs:
            continue
        n, w = len(rs), sum(r.won for r in rs)
        lm = [r for r in rs if r.end_season >= landmark]
        ln, lw = len(lm), sum(r.won for r in lm)
        def lm_diff(pool: list[Run], mid: str):
            own_ = [r for r in pool if mid in info.macros_by(r, landmark)]
            k_ = sum(r.won for r in own_)
            w_ = sum(r.won for r in pool)
            return newcombe(k_, len(own_), w_ - k_, len(pool) - len(own_))
        diffs_all = {m: lm_diff(lm, m) for m in info.macro_order}
        valid = [m for m in info.macro_order if diffs_all[m] is not None]
        top_m = max(valid, key=lambda m: diffs_all[m][0]) if valid else None
        pool_ex = [r for r in lm if top_m not in info.macros_by(r, landmark)] if top_m else lm
        out.append(f"### {d} / greedy（地标局 {ln}）\n")
        out.append(f"「排除后」列：去掉地标前已拥有最强宏 {top_m} 的局（剩 {len(pool_ex)} 局）再比较，"
                   "用来剔除「拿了 X 就意味着没拿最强宏」的替代效应。\n")
        out.append("| 宏 | 拥有局 | 拥有局胜率 | 未拥有局胜率 | 朴素差（95%） | 地标拥有局 | 地标拥有胜率 | 地标未拥有胜率 | 地标差（95%） | 排除最强宏后地标差 | 判定 |")
        out.append("|---|---|---|---|---|---|---|---|---|---|---|")
        for mid in info.macro_order:
            own = [r for r in rs if mid in r.macros]
            ko = sum(r.won for r in own)
            nd = newcombe(ko, len(own), w - ko, n - len(own))
            lown = [r for r in lm if mid in info.macros_by(r, landmark)]
            lk = sum(r.won for r in lown)
            ld = newcombe(lk, len(lown), lw - lk, ln - len(lown))
            ex = fmt_diff(lm_diff(pool_ex, mid)) if mid != top_m else "（本身）"
            verdict = "—"
            if ld is not None and ld[2] < 0:
                verdict = "拿了反而更差（区间 < 0）"
            elif ld is not None and ld[0] < 0:
                verdict = "点估计为负"
            elif ld is not None and ld[1] > 0:
                verdict = "显著正"
            r1 = pct(ko / len(own)) if own else "—"
            r0 = pct((w - ko) / (n - len(own))) if n > len(own) else "—"
            l1 = pct(lk / len(lown)) if lown else "—"
            l0 = pct((lw - lk) / (ln - len(lown))) if ln > len(lown) else "—"
            out.append(f"| {info.macro_names[mid]}({mid}) | {len(own)} | {r1} | {r0} | {fmt_diff(nd)} | "
                       f"{len(lown)} | {l1} | {l0} | {fmt_diff(ld)} | {ex} | {verdict} |")
        out.append("")


def _hist(values: list[int], edges: list[tuple[int, int]]) -> list[str]:
    n = len(values) or 1
    cells = []
    for lo, hi in edges:
        c = sum(1 for v in values if lo <= v <= hi)
        cells.append(pct(c / n))
    return cells


def sec_fakes(out: list[str], g, diffs, info: GameInfo) -> None:
    out.append("## 5. 假账使用（greedy）\n")
    edges = [(0, 0), (1, 2), (3, 5), (6, 10), (11, 20), (21, 10 ** 9)]
    head = ["0", "1~2", "3~5", "6~10", "11~20", "21+"]
    out.append("### 5.1 每局假账放置次数分布\n")
    out.append("| 难度 | 组 | 局数 | 均值 | 中位数 | " + " | ".join(head) + " |")
    out.append("|---|---|---|---|---|" + "---|" * len(head))
    for d in diffs:
        rs = g[d].get("greedy", [])
        for lab, sub in (("全部", rs), ("胜局", [r for r in rs if r.won]), ("负局", [r for r in rs if not r.won])):
            if not sub:
                continue
            v = [sum(1 for x in r.rows if x["role"] == "fake") for r in sub]
            out.append(f"| {d} | {lab} | {len(sub)} | {statistics.fmean(v):.1f} | {statistics.median(v):.0f} | "
                       + " | ".join(_hist(v, edges)) + " |")
    out.append("\n### 5.2 嫌疑出局的季分布（占该难度 greedy 嫌疑出局数）\n")
    sc = info.season_count()
    out.append("| 难度 | 嫌疑出局数 | 占全部局 | " + " | ".join(f"S{s}" for s in range(sc)) + " |")
    out.append("|---|---|---|" + "---|" * sc)
    for d in diffs:
        rs = g[d].get("greedy", [])
        sus = [r.end_season for r in rs if r.end_reason == "suspicion"]
        c = Counter(sus)
        cells = [pct(c[s] / len(sus)) if c[s] else "·" for s in range(sc)] if sus else ["·"] * sc
        out.append(f"| {d} | {len(sus)} | {pct(len(sus) / max(1, len(rs)))} | " + " | ".join(cells) + " |")
    out.append("\n### 5.2b 审计季嫌疑出局的来源（「断崖」= 带进审计季的嫌疑已接近 / 超过审计阈值）\n")
    out.append("| 难度 | 审计季 | 嫌疑出局 | 其中本季没放假账 | 其中第 1 次重算就出局 | 出局局带入嫌疑中位 | 全部到达局带入嫌疑 P50 / P90 |")
    out.append("|---|---|---|---|---|---|---|")
    for d in diffs:
        rs = g[d].get("greedy", [])
        for a in info.audit_idx:
            if a <= 0:
                continue
            reach = [r for r in rs if r.end_season >= a]
            dead = [r for r in reach if r.end_reason == "suspicion" and r.end_season == a]
            def carry(r: Run):
                prev = [x for x in r.rows if x["season"] == a - 1]
                return prev[-1]["susp"] if prev else None
            nofake = sum(1 for r in dead if not any(x["role"] == "fake" and x["season"] == a for x in r.rows))
            first = sum(1 for r in dead if max((x["turn"] for x in r.rows if x["season"] == a), default=0) == 0)
            dc = [c for c in map(carry, dead) if c is not None]
            ac = sorted(c for c in map(carry, reach) if c is not None)
            p90 = ac[min(len(ac) - 1, int(len(ac) * 0.9))] if ac else None
            out.append(f"| {d} | S{a} | {len(dead)} | {nofake} | {first} | "
                       f"{statistics.median(dc) if dc else '—'} | "
                       f"{(str(statistics.median(ac)) + ' / ' + str(p90)) if ac else '—'} |")
    out.append("\n### 5.3 假账放置回合分布 + 各假账牌用量\n")
    fake_ids = [c for c in info.card_order if info.card_meta[c]["role"] == "fake"]
    out.append("| 难度 | 假账放置数 | 回合0 | 回合1 | 回合2 | 回合3 | 回合4+ | " + " | ".join(fake_ids) + " |")
    out.append("|---|---|---|---|---|---|---|" + "---|" * len(fake_ids))
    for d in diffs:
        rows = [x for r in g[d].get("greedy", []) for x in r.rows if x["role"] == "fake"]
        n = len(rows) or 1
        tc = Counter(min(x["turn"], FAKE_TURN_BUCKETS) for x in rows)
        cc = Counter(x["card"] for x in rows)
        out.append(f"| {d} | {len(rows)} | " + " | ".join(pct(tc[t] / n) for t in range(FAKE_TURN_BUCKETS + 1))
                   + " | " + " | ".join(str(cc[c]) for c in fake_ids) + " |")
    out.append("")


def pressure_rows(rs: list[Run], info: GameInfo) -> list[dict]:
    sc = info.season_count()
    rec = {id(r): recalcs_of(r) for r in rs}
    rows = []
    for s in range(sc):
        reached = [r for r in rs if r.end_season >= s]
        passed = [r for r in reached if r.end_season > s or r.won]
        ratios, fail_ratios, used, anomalies = [], [], [], 0
        for r in reached:
            lst = rec[id(r)].get(s, [])
            prof = sum(t for _, t in lst)
            ratio = prof / info.quota(r, s)
            ratios.append(ratio)
            ok = r.end_season > s or r.won
            if ok:
                if lst:
                    used.append(lst[-1][0] + 1)
                if ratio < 1 - 1e-9:
                    anomalies += 1
            elif r.end_reason == "quota":
                fail_ratios.append(ratio)
        q_d = sum(1 for r in reached if r.end_season == s and r.end_reason == "quota")
        s_d = sum(1 for r in reached if r.end_season == s and r.end_reason == "suspicion")
        cf = {m: (len(passed) + sum(1 for x in fail_ratios if x >= m)) / len(reached) if reached else 0.0
              for m in (0.9, 0.8)}
        rows.append({"s": s, "n": len(reached), "pass": len(passed), "qd": q_d, "sd": s_d, "cf": cf,
                     "q": quantiles(ratios), "fq": statistics.median(fail_ratios) if fail_ratios else None,
                     "used": statistics.fmean(used) if used else None, "anom": anomalies})
    return rows


def sec_pressure(out: list[str], g, diffs, info: GameInfo) -> None:
    out.append("## 4. 配额压力（季利润 / 当季目标）\n")
    out.append("- 季利润 = 该季各次有放牌记录的重算 tick 之和；达标即过季，所以通过局的比值 ≥ 1（超额量）、"
               "失败局 < 1。压力看「条件通过率」与「失败局比值」，比值分位只是辅助。")
    out.append("- 「平均用重算」= 通过局在第几次重算达标（下界：最后一次重算若没放牌则看不到）。"
               "「缺记录」= 通过了但累加不到目标的局数（说明有不放牌的重算没被记录）。")
    out.append("- 「目标×0.9 / ×0.8」= 反事实条件通过率：配额失败局里季利润 ≥ 新目标的算作通过；"
               "嫌疑死仍算失败，也不考虑 bot 因目标变化而改变打法，只作量级参考。\n")
    for d in diffs:
        for b in ("greedy", "honest"):
            rs = g[d].get(b)
            if not rs:
                continue
            out.append(f"### {d} / {b}\n")
            out.append("| 季 | 目标 | 到达 | 条件通过率 | 配额死 | 嫌疑死 | 比值 P25 / P50 / P75 | 失败局比值中位 | 目标×0.9 / ×0.8 | 平均用重算 | 缺记录 |")
            out.append("|---|---|---|---|---|---|---|---|---|---|---|")
            rows = pressure_rows(rs, info)
            for x in rows:
                if x["n"] == 0:
                    continue
                q = x["q"]
                qs = f"{q[0]:.2f} / {q[1]:.2f} / {q[2]:.2f}" if q else "—"
                fq = f"{x['fq']:.2f}" if x["fq"] is not None else "—"
                us = f"{x['used']:.2f}" if x["used"] is not None else "—"
                tag = "(审)" if x["s"] in info.audit_idx else ""
                out.append(f"| S{x['s']}{tag} | {info.base_quota(d, x['s'])} | {x['n']} | {pct(x['pass'] / x['n'])} | "
                           f"{x['qd']} | {x['sd']} | {qs} | {fq} | {pct(x['cf'][0.9])} / {pct(x['cf'][0.8])} | {us} | {x['anom']} |")
            valid = [x for x in rows if x["n"] >= 30]
            if valid:
                worst = min(valid, key=lambda x: x["pass"] / x["n"])
                out.append(f"\n- 压力最大的季（到达 ≥ 30 局里条件通过率最低）：S{worst['s']}，"
                           f"通过率 {pct(worst['pass'] / worst['n'])}（{worst['pass']}/{worst['n']}）")
            out.append("")


def sec_difficulty(out: list[str], g, diffs) -> None:
    out.append("## 3. 难度对比\n")
    out.append("| 比较 | bot | 胜率 A | 胜率 B | A − B（Newcombe 95%） |")
    out.append("|---|---|---|---|---|")
    pairs = [("strict", "standard"), ("standard", "loose"), ("strict", "loose")]
    for a, bb in pairs:
        if a not in diffs or bb not in diffs:
            continue
        for bot in ordered(set(g[a].keys()) & set(g[bb].keys()), BOT_ORDER):
            ra, rb = g[a][bot], g[bb][bot]
            ka, kb = sum(r.won for r in ra), sum(r.won for r in rb)
            out.append(f"| {a} − {bb} | {bot} | {pct(ka / len(ra))} | {pct(kb / len(rb))} | "
                       f"{fmt_diff(newcombe(ka, len(ra), kb, len(rb)))} |")
    out.append("\n诚实 bot 相对贪心 bot 的差距（设计目标：贪心 − 诚实 ≥ 15 个百分点）：\n")
    out.append("| 难度 | 贪心 | 诚实 | 贪心 − 诚实（95%） |")
    out.append("|---|---|---|---|")
    for d in diffs:
        gr, hr = g[d].get("greedy"), g[d].get("honest")
        if not gr or not hr:
            continue
        kg, kh = sum(r.won for r in gr), sum(r.won for r in hr)
        out.append(f"| {d} | {pct(kg / len(gr))} | {pct(kh / len(hr))} | "
                   f"{fmt_diff(newcombe(kg, len(gr), kh, len(hr)))} |")
    if "strict" in diffs and "standard" in diffs and g["strict"].get("greedy") and g["standard"].get("greedy"):
        rs, rt = g["strict"]["greedy"], g["standard"]["greedy"]
        drop = sum(r.won for r in rt) / len(rt) - sum(r.won for r in rs) / len(rs)
        ok = 0.10 <= drop <= 0.20
        out.append(f"\n- 严格档贪心胜率比标准档低 {drop * 100:.1f} 个百分点；参考区间 10~20 [假设] → "
                   + ("在区间内" if ok else ("偏小" if drop < 0.10 else "偏大")))
    out.append("")


# --------------------------------------------------------------------------- 入口

def _unlocked_of(dirs: list[Path]) -> str:
    """各目录 manifest.json 的 unlocked（sim.py --unlocked；旧数据没有该键 = all）。"""
    vals = []
    for d in dirs:
        try:
            m = json.loads((d / "manifest.json").read_text(encoding="utf-8"))
            vals.append(str(m.get("unlocked", "all")))
        except (OSError, ValueError):
            vals.append("?")
    return "、".join(f"{d.name}={v}" for d, v in zip(dirs, vals))


def build(dirs: list[Path], card_lm: int, macro_lm: int, min_n: int, top: int) -> str:
    info = load_game_info()
    runs = load_dirs(dirs)
    if not runs:
        raise SystemExit("diagnose：没有可用的局")
    g = group(runs)
    diffs = ordered(g.keys(), DIFF_ORDER)
    out = ["# 表格做账 数值诊断（tools/diagnose.py 生成）\n",
           "- 输入：" + "、".join(f"`{d.as_posix()}`" for d in dirs),
           f"- 局数：{len(runs)}；难度：{', '.join(diffs)}；牌地标 S{card_lm}，宏地标 S{macro_lm}；"
           f"解锁池：{_unlocked_of(dirs)}",
           "- 目标 = 基础目标 × 难度 quota_mul（不含外部审计师；比值与反事实按含外部审计师的实际目标算）。",
           "- 选用率反映 bot 的固定策略（商店按稀有度 R>U>C、宏按偏好表、删牌只删公益捐赠/诚实先删虚增收入），"
           "不是牌的价值判断。\n"]
    sec_winrate(out, g, diffs)
    sec_deaths(out, g, diffs, info)
    sec_difficulty(out, g, diffs)
    sec_pressure(out, g, diffs, info)
    sec_fakes(out, g, diffs, info)
    sec_macros(out, g, diffs, info, macro_lm)
    sec_cards(out, g, diffs, info, card_lm, min_n, top)
    return "\n".join(out) + "\n"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="「表格做账」仿真数值诊断（Markdown 输出）")
    ap.add_argument("dirs", nargs="+", type=Path, help="tools/sim.py 的输出目录（含 runs.csv、placements.csv）")
    ap.add_argument("--out", type=Path, default=None, help="写入文件；缺省打印到 stdout")
    ap.add_argument("--card-landmark", type=int, default=4, help="牌地标季索引（默认 4 = 第 2 年第 1 季）")
    ap.add_argument("--macro-landmark", type=int, default=5, help="宏地标季索引（默认 5 = 前 3 个宏已到手）")
    ap.add_argument("--min-n", type=int, default=30, help="进入强弱排行的最少局数（两组各自）")
    ap.add_argument("--top", type=int, default=5, help="强 / 弱各列几张")
    a = ap.parse_args(argv)
    text = build(a.dirs, a.card_landmark, a.macro_landmark, a.min_n, a.top)
    if a.out:
        a.out.parent.mkdir(parents=True, exist_ok=True)
        a.out.write_text(text, encoding="utf-8")
        print(f"diagnose：已写入 {a.out}")
    else:
        sys.stdout.reconfigure(encoding="utf-8")
        sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
