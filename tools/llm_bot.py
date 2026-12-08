#!/usr/bin/env python3
"""LLM 试玩 bot：起 Godot 无头 sim_main --bot=external，逐行读 state → 问 LLM → 回一行动作。

用法：
    python tools/llm_bot.py --dry-run --runs 2                 # 不花钱，用贪心提示走通协议
    python tools/llm_bot.py --runs 3 --budget-usd 0.3          # 真实小样
输出：<out>/runs.csv（sim.py 的列 + items_used、items_enabled，bot 列 = llm，analyze.py 直接可用）、placements.csv、
      <out>/llm_runs.json（每局花费 / token / 缓存命中 / fallback / 道具）、<out>/manifest.json、<out>/transcripts/<seed>.jsonl。
消息结构见 llm_bot_prompt：前三条固定（命中提示缓存），每步只发变化部分；会话 id 每个分片一个（同会话才命中缓存）。
台账：research/sim/llm_spend.json（永久累计，硬上限见 llm_bot_ledger.HARD_CAP_USD）。协议与限制见 docs/dev/llm_bot.md。
绝不打印 key：key 只在请求头里，错误信息经过 scrub。
"""
from __future__ import annotations

import argparse
import datetime as _dt
import json
import os
import queue
import random
import subprocess
import sys
import threading
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sim  # noqa: E402  复用 Godot 命令构造 / 分片 / 杀进程树
from llm_bot_client import BudgetExceeded, Client, LLMError, extract_action, load_env, provider_config  # noqa: E402
from llm_bot_ledger import Ledger  # noqa: E402
from llm_bot_prompt import dry_action, messages, reference_text  # noqa: E402

REPO = sim.REPO
LEDGER = REPO / "research" / "sim" / "llm_spend.json"
PASS_KEYS = ("action", "card", "cell", "idx", "deck_idx", "item", "discard_idx")
RUNS_HEADER = sim.RUNS_HEADER + ["items_used", "items_enabled"]   # 与 sim_main.gd 的 EXTERNAL_COLS 一致
MAX_FAILS = 10
LINE_TIMEOUT = 180.0


class Shared:
    """所有分片线程共享：停止标志、连续失败计数、结果。"""
    def __init__(self):
        self.lock = threading.Lock()
        self.stop_reason = ""
        self.fails = 0
        self.runs: list[dict] = []

    def stop(self, why: str) -> None:
        with self.lock:
            if not self.stop_reason:
                self.stop_reason = why
                print(f"!! 停止：{why}", flush=True)

    def fail(self, why: str) -> None:
        with self.lock:
            self.fails += 1
            n = self.fails
        if n >= MAX_FAILS:
            self.stop(f"连续 {n} 次请求失败，最后一次：{why}")

    def ok(self) -> None:
        with self.lock:
            self.fails = 0


class Shard:
    """一个 Godot 子进程 + 它的若干局。"""
    def __init__(self, opts, idx: int, seed0: int, n: int, client, ledger: Ledger, shared: Shared):
        self.o, self.idx, self.seed0, self.n = opts, idx, seed0, n
        self.client, self.ledger, self.sh = client, ledger, shared
        self.tag = f"llm_s{idx:02d}"
        self.q: queue.Queue = queue.Queue()
        self.proc = None
        self.crashed = ""
        self.ref_text = ""
        self.session = str(uuid.uuid4())   # 分片内所有局共用一个会话 id：OpenCode 按会话路由，同会话才命中缓存

    def _reader(self) -> None:
        for raw in self.proc.stdout:
            line = raw.decode("utf-8", "replace").rstrip("\r\n")
            if line.startswith("{"):
                try:
                    self.q.put(json.loads(line))
                except json.JSONDecodeError:
                    pass
        self.q.put(None)   # EOF：子进程结束 / 崩溃

    def start(self) -> None:
        o = self.o
        args = ["--headless", "--path", str(REPO), "-s", "res://src/bot/sim_main.gd", "--", "--bot=external",
                f"--seed-start={self.seed0}", f"--seed-count={self.n}", f"--params={o.params}",
                f"--difficulty={o.difficulty}", f"--out-dir={o.shard_dir}", f"--tag={self.tag}",
                f"--unlocked={o.unlocked}", f"--items={o.items}", "--hint=on"]
        err = open(o.shard_dir / f"{self.tag}.err.log", "wb")
        flags = subprocess.CREATE_NEW_PROCESS_GROUP if os.name == "nt" else 0
        self.proc = subprocess.Popen(sim.build_command(o.godot, args), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=err, cwd=str(REPO), shell=False, creationflags=flags)
        threading.Thread(target=self._reader, daemon=True).start()

    def send(self, d: dict) -> bool:
        try:
            self.proc.stdin.write((json.dumps(d, separators=(",", ":")) + "\n").encode("utf-8"))
            self.proc.stdin.flush()
            return True
        except OSError:
            return False

    def close(self) -> None:
        if self.proc is None:
            return
        try:
            self.proc.stdin.close()   # Godot 读到 EOF 会中止当前局并以 3 退出
        except OSError:
            pass
        try:
            self.proc.wait(timeout=15)
        except subprocess.TimeoutExpired:
            sim._kill_tree(self.proc)

    def run(self) -> None:
        try:
            self.start()
            self._loop()
        except Exception as e:   # 线程里任何异常都要落到停止原因里，不能静默
            self.sh.stop(f"分片 {self.tag} 异常：{type(e).__name__}: {e}")
        finally:
            self.close()

    def _loop(self) -> None:
        run = None
        while True:
            if self.sh.stop_reason:
                return
            try:
                msg = self.q.get(timeout=LINE_TIMEOUT)
            except queue.Empty:
                self.crashed = f"Godot {LINE_TIMEOUT:.0f}s 无输出"
                self.sh.stop(f"分片 {self.tag}：{self.crashed}")
                return
            if msg is None:
                if run is not None or not getattr(self, "done", False):
                    self.crashed = f"Godot 提前退出（exit={self.proc.poll()}）"
                    self.sh.stop(f"分片 {self.tag}：{self.crashed}，看 {self.tag}.err.log")
                return
            ty = msg.get("type")
            if ty == "reference":
                self.ref_text = reference_text(msg)
                continue
            if ty == "done":
                self.done = True
                continue
            if ty == "end":
                if run is not None:
                    self._end_run(run, msg)
                run = None
                continue
            if ty == "error":
                if run is not None:
                    run["recent"].append(f"{run['last_action']} -> ILLEGAL: {msg.get('message')}")
                    run["tx"].write(json.dumps({"error": msg.get("message"), "legal": msg.get("legal")},
                                               ensure_ascii=False) + "\n")
                continue
            if ty != "state":
                continue
            if run is None or run["seed"] != msg["seed"]:
                run = self._new_run(msg["seed"])
            act = self._decide(run, msg)
            if act is None:
                return
            if not self.send(act):
                self.sh.stop(f"分片 {self.tag}：写 stdin 失败（Godot 已退出？）")
                return

    def _new_run(self, seed: int) -> dict:
        tdir = self.o.out / "transcripts"
        tdir.mkdir(parents=True, exist_ok=True)
        return {"seed": seed, "session": self.session, "t0": time.monotonic(), "calls": 0, "usd": 0.0,
                "prompt_tokens": 0, "completion_tokens": 0, "cached_tokens": 0, "recent": [], "last_action": "",
                "rng": random.Random(seed * 7919 + 17), "unparsed": 0,
                "tx": open(tdir / f"{seed}.jsonl", "w", encoding="utf-8")}

    def _decide(self, run: dict, st: dict) -> dict | None:
        rec = {"season": st["season_idx"], "turn": st["turn"], "phase": st["phase"],
               "profit": f"{st['season_profit']}/{st['quota']}", "susp": f"{st['suspicion']}/{st['threshold']}",
               "hand": [h["id"] for h in st["hand"]], "last": st.get("last")}
        if self.o.dry_run:
            act = dry_action(st, run["rng"])
        else:
            act = self._ask(run, st, rec)
            if act is None:
                return None
        run["last_action"] = json.dumps({k: act[k] for k in PASS_KEYS if k in act}, separators=(",", ":"))
        run["recent"].append(run["last_action"] + " -> sent")
        rec["action"] = act
        run["tx"].write(json.dumps(rec, ensure_ascii=False) + "\n")
        return {k: act[k] for k in PASS_KEYS if k in act}

    def _ask(self, run: dict, st: dict, rec: dict) -> dict | None:
        if run["recent"] and run["recent"][-1].endswith("-> sent"):
            run["recent"][-1] = run["recent"][-1][:-7] + " -> ok: " + str(st.get("last"))
        if not self.ref_text:
            self.sh.stop(f"分片 {self.tag}：没收到 reference（Godot 版本不对？）")
            return None
        msgs = messages(self.ref_text, st, run["recent"], self.o.show_hint)
        rec["prompt_chars"] = len(msgs[-1]["content"])
        while not self.sh.stop_reason:
            try:
                r = self.client.chat(msgs, run["session"])
            except BudgetExceeded as e:
                self.sh.stop(str(e))
                return None
            except LLMError as e:
                if e.fatal:
                    self.sh.stop(str(e))
                    return None
                self.sh.fail(str(e))
                continue
            self.sh.ok()
            run["calls"] += 1
            run["usd"] += r.usd
            for k in ("prompt_tokens", "completion_tokens", "cached_tokens"):
                run[k] += int(r.usage.get(k, 0))
            rec.update(reply=r.text[:400], finish=r.finish, usage=r.usage, usd=round(r.usd, 6))
            act = extract_action(r.text, self.client.mode.prefer_last)
            if act is None:   # 截断 / 没有 JSON：发一个必然非法的动作，让 Godot 记非法并在 3 次后兜底
                run["unparsed"] += 1
                return {"action": "unparseable_reply"}
            return act
        return None

    def _end_run(self, run: dict, msg: dict) -> None:
        run["tx"].close()
        secs = time.monotonic() - run["t0"]
        row = {k: msg.get(k) for k in ("seed", "won", "end_reason", "season_idx", "total_profit", "fallbacks",
                                        "illegal", "decisions")}
        row.update({k: run[k] for k in ("calls", "prompt_tokens", "completion_tokens", "cached_tokens", "unparsed")})
        row.update({k: msg.get(k) for k in ("items_enabled", "items_used", "items_used_ids", "items_picked")})
        row.update(usd=round(run["usd"], 6), seconds=round(secs, 1),
                   cache_hit=round(run["cached_tokens"] / run["prompt_tokens"], 4) if run["prompt_tokens"] else 0.0)
        with self.sh.lock:
            self.sh.runs.append(row)
        total = self.ledger.total() if not self.o.dry_run else 0.0
        print(f"seed {row['seed']}: {'WIN ' if row['won'] else 'lose'} {row['end_reason']:<10} 季 {row['season_idx'] + 1} "
              f"利润 {row['total_profit']} fallback {row['fallbacks']} 非法 {row['illegal']} 调用 {row['calls']} "
              f"token {row['prompt_tokens']}/{row['completion_tokens']}(缓存 {row['cached_tokens']}，"
              f"命中 {row['cache_hit']:.0%}) 道具 拿{row['items_picked']} 用{row['items_used_ids']} "
              f"${row['usd']:.4f} {secs:.0f}s | 累计 ${total:.4f}", flush=True)


def merge(out: Path, shard_dir: Path, tags: list[str]) -> tuple[int, int]:
    counts = []
    for kind, header in (("runs", RUNS_HEADER), ("placements", sim.PLACEMENTS_HEADER)):
        n = 0
        with open(out / f"{kind}.csv", "w", encoding="utf-8", newline="\n") as f:
            f.write(",".join(header) + "\n")
            for tag in tags:
                p = shard_dir / f"{kind}_{tag}.csv"
                if not p.is_file():
                    continue
                lines = p.read_text(encoding="utf-8").splitlines()[1:]
                f.writelines(line + "\n" for line in lines if line.strip())
                n += len([x for x in lines if x.strip()])
        counts.append(n)
    return counts[0], counts[1]


def parse_args(argv):
    ap = argparse.ArgumentParser(description="LLM 试玩 bot（Godot --bot=external 驱动）")
    ap.add_argument("--runs", type=int, default=30)
    ap.add_argument("--seed-start", type=int, default=1)
    ap.add_argument("--difficulty", default="standard")
    ap.add_argument("--concurrency", type=int, default=2)
    ap.add_argument("--out", default=None, help="默认 research/sim/llm_<时间戳>")
    ap.add_argument("--items", default="off", choices=("on", "off"))
    ap.add_argument("--dry-run", action="store_true", help="不调 LLM：照贪心提示走，不花钱")
    ap.add_argument("--provider", default=None, help="opencode-go（默认，取 .env 的 LLM_PROVIDER）或 deepseek")
    ap.add_argument("--budget-usd", type=float, default=2.0, help="本次运行的软预算")
    ap.add_argument("--show-hint", action="store_true", help="把贪心建议也给 LLM（默认不给：测它自己的打法）")
    ap.add_argument("--params", default="data/params.json")
    ap.add_argument("--unlocked", default="all", choices=("all", "start"))
    ap.add_argument("--godot", default=str(sim.DEFAULT_GODOT))
    o = ap.parse_args(argv)
    if o.runs <= 0 or o.concurrency <= 0 or o.budget_usd <= 0:
        ap.error("--runs / --concurrency / --budget-usd 必须为正")
    o.params = sim.to_godot_path(o.params)
    o.godot = Path(o.godot).resolve()
    out = Path(o.out) if o.out else REPO / "research" / "sim" / ("llm_" + _dt.datetime.now().strftime("%Y%m%d-%H%M%S"))
    o.out = (out if out.is_absolute() else Path.cwd() / out).resolve()
    if o.out.exists() and any(o.out.iterdir()):
        ap.error(f"输出目录非空，拒绝覆盖：{o.out}")
    o.shard_dir = o.out / "shards"
    return o


def _start_client(o, ledger: Ledger):
    """读 .env 建客户端并试探关思考方式；返回 (client, 试探记录, 方式名)。失败抛 LLMError / BudgetExceeded。"""
    prov = provider_config(load_env(REPO / ".env"), o.provider, os.environ)
    client = Client(prov, ledger)
    ledger.check(0.0)
    m, probe_log = client.probe(str(uuid.uuid4()))
    print(f"provider={prov.name} model={prov.model} 关思考方式={m.name} 台账累计 ${ledger.total():.4f}", flush=True)
    return client, probe_log, m.name


def _run_shards(shards: list, shared: Shared) -> None:
    """每个分片一个线程跑完；Ctrl+C 时置停止标志并关掉所有 Godot 子进程。"""
    threads = [threading.Thread(target=s.run, daemon=True) for s in shards]
    for t in threads:
        t.start()
    try:
        for t in threads:
            while t.is_alive():
                t.join(0.5)
    except KeyboardInterrupt:
        shared.stop("用户中断（Ctrl+C）")
        for s in shards:
            s.close()


def main(argv=None) -> int:
    o = parse_args(sys.argv[1:] if argv is None else argv)
    o.shard_dir.mkdir(parents=True, exist_ok=True)
    ledger = Ledger(LEDGER, o.budget_usd)
    ledger_before = ledger.total()
    client, probe_log, mode = None, [], "dry-run"
    if not o.dry_run:
        try:
            client, probe_log, mode = _start_client(o, ledger)
        except (LLMError, BudgetExceeded) as e:
            print(f"无法开始：{e}")
            return 2
    sim._godot_import(o)
    shared = Shared()
    shards = [Shard(o, i, s0, n, client, ledger, shared)
              for i, (s0, n) in enumerate(sim.split_seeds(o.seed_start, o.runs, o.concurrency))]
    t0 = time.monotonic()
    _run_shards(shards, shared)
    n_runs, n_pl = merge(o.out, o.shard_dir, [s.tag for s in shards])
    runs = sorted(shared.runs, key=lambda r: r["seed"])
    (o.out / "llm_runs.json").write_text(json.dumps(runs, ensure_ascii=False, indent=1), encoding="utf-8")
    usd = sum(r["usd"] for r in runs)
    ptok = sum(r["prompt_tokens"] for r in runs)
    cache_hit = round(sum(r["cached_tokens"] for r in runs) / ptok, 4) if ptok else 0.0
    manifest = {"args": {k: str(v) for k, v in vars(o).items()}, "mode": mode, "probe": probe_log,
                "stop_reason": shared.stop_reason, "runs_csv_rows": n_runs, "placements_csv_rows": n_pl,
                "session_usd": round(ledger.session_usd, 6), "seconds": round(time.monotonic() - t0, 1),
                "cache_hit": cache_hit, "ledger_before": round(ledger_before, 6), "ledger_after": round(ledger.total(), 6),
                "items_used": sum(int(r.get("items_used") or 0) for r in runs),
                "model": client.prov.model if client else None, "provider": client.prov.name if client else None}
    (o.out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=1), encoding="utf-8")
    if not o.dry_run:
        ledger.note_session({"out": str(o.out), "usd": round(ledger.session_usd, 6), "runs": len(runs),
                             "mode": mode, "at": _dt.datetime.now().isoformat(timespec="seconds")})
    wins = sum(1 for r in runs if r["won"])
    print(f"完成 {len(runs)}/{o.runs} 局，胜 {wins}，本次花费 ${ledger.session_usd:.4f}（各局合计 ${usd:.4f}），"
          f"缓存命中 {cache_hit:.0%}，"
          f"runs.csv {n_runs} 行，输出 {o.out}" + (f"；停止原因：{shared.stop_reason}" if shared.stop_reason else ""))
    return 1 if shared.stop_reason or len(runs) < o.runs else 0


if __name__ == "__main__":
    sys.exit(main())
