#!/usr/bin/env python3
"""并行分片跑「表格做账」无头仿真，并合并各分片 CSV。

真实模式：对每个 bot × params × shard 起一个 Godot 无头进程
    godot --headless --path <repo> -s res://src/bot/sim_main.gd -- --bot=.. --seed-start=.. ...
dry-run 模式：不起 Godot，改为起本脚本的 --fake-worker 子进程，用内置假数据生成器
写出格式与 sim_main.gd 约定一致的 CSV（用于自测和给 analyze.py 喂数据）。

用法示例：
    python tools/sim.py --runs 2000 --shards 8
    python tools/sim.py --dry-run --runs 500 --params data/params.json,data/params_b.json
    python tools/sim.py --bots greedy,honest --runs 3000 --unlocked start   # 只用初始可用的牌/宏（M6 解锁池）

只依赖 Python 3.11 标准库。
"""
from __future__ import annotations

import argparse
import csv
import datetime as _dt
import json
import math
import os
import random
import subprocess
import sys
import time
import zlib
from collections import deque
from dataclasses import dataclass, field
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
DEFAULT_GODOT = REPO / "tools" / "godot.cmd"
DEFAULT_SCRIPT = "res://src/bot/sim_main.gd"
ALL_BOTS = ("greedy", "honest", "random")

RUNS_HEADER = ["seed", "bot", "profile", "difficulty", "won", "end_season", "end_reason",
               "total_profit", "max_cell", "fakes", "macros", "seconds",
               # 流派识别（2026-10-17）：六类机制里累计利润最大的一类 + 六类占比，见 src/core/archetype.gd
               "archetype", "a_mul", "a_cond", "a_rating", "a_susp", "a_carry", "a_neg"]
ARCH_KEYS = ("mul", "cond", "rating", "susp", "carry", "neg")
PLACEMENTS_HEADER = ["seed", "bot", "profile", "season", "turn", "card_id", "role", "cell",
                     "covered", "tick", "susp_after"]

# 经 cmd.exe 传参时禁止的字符：% ! ^ 会被展开/转义，" 会破坏引号配对，& | < > 有管道语义
_CMD_FORBIDDEN = set('"%!^&|<>\r\n')
_CMD_SAFE = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-=.:/\\,+@")
FAKE_FAIL_ENV = "SIMPY_FAKE_FAIL"


class SimError(Exception):
    """参数或环境错误（以退出码 2 结束）。"""


# --------------------------------------------------------------------------- 任务规划

@dataclass
class Task:
    bot: str
    params: str          # 传给 Godot 的路径（res:// 或绝对路径）
    params_index: int
    shard: int
    seed_start: int
    seed_count: int
    tag: str
    exit_code: int | None = None
    status: str = "pending"   # pending/running/ok/failed/timeout/missing_output/bad_header/interrupted/not_started
    seconds: float = 0.0
    runs_rows: int = 0
    placements_rows: int = 0
    proc: subprocess.Popen | None = field(default=None, repr=False)
    started: float = 0.0
    files: list = field(default_factory=list, repr=False)

    def user_args(self, difficulty: str, out_dir: Path, unlocked: str = "all") -> list[str]:
        return [
            f"--bot={self.bot}",
            f"--seed-start={self.seed_start}",
            f"--seed-count={self.seed_count}",
            f"--params={self.params}",
            f"--difficulty={difficulty}",
            f"--out-dir={out_dir}",
            f"--tag={self.tag}",
            f"--unlocked={unlocked}",
        ]


def split_seeds(seed_start: int, runs: int, shards: int) -> list[tuple[int, int]]:
    """把 [seed_start, seed_start+runs) 切成至多 shards 段连续不重叠区间，返回 [(起点, 数量)]。"""
    if runs <= 0:
        raise SimError("--runs 必须为正整数")
    shards = max(1, min(shards, runs))
    base, rem = divmod(runs, shards)
    out, s = [], seed_start
    for i in range(shards):
        n = base + (1 if i < rem else 0)
        out.append((s, n))
        s += n
    return out


def to_godot_path(p: str) -> str:
    """仓库内路径转 res://；仓库外给绝对路径（正斜杠）。"""
    if p.startswith("res://"):
        return p
    path = Path(p)
    if not path.is_absolute():
        path = REPO / path
    path = path.resolve()
    try:
        return "res://" + path.relative_to(REPO).as_posix()
    except ValueError:
        return path.as_posix()


def res_to_local(p: str) -> Path:
    if p.startswith("res://"):
        return REPO / p[len("res://"):]
    return Path(p)


def plan_tasks(bots, params_list, runs, shards, seed_start) -> list[Task]:
    # 所有 bot 与 params 共用同一组种子（配对比较，方差更小）；同一 bot×params 内分片区间连续不重叠
    ranges = split_seeds(seed_start, runs, shards)
    tasks = []
    for bot in bots:
        for pi, params in enumerate(params_list):
            for si, (s0, n) in enumerate(ranges):
                tasks.append(Task(bot, params, pi, si, s0, n, f"{bot}_p{pi}_s{si:02d}"))
    return tasks


# --------------------------------------------------------------------------- 命令构造

def quote_cmd_arg(a: str) -> str:
    bad = _CMD_FORBIDDEN.intersection(a)
    if bad:
        raise SimError(f"参数含 cmd.exe 无法安全传递的字符 {sorted(bad)}：{a!r}")
    if a and all(ch in _CMD_SAFE for ch in a):
        return a
    # 闭合引号前的结尾反斜杠要加倍，否则 CRT 会把 \" 当成转义引号
    tail = len(a) - len(a.rstrip("\\"))
    return '"' + a + "\\" * tail + '"'


def build_command(godot: Path, args: list[str]) -> str | list[str]:
    """.cmd/.bat：返回 `cmd.exe /d /s /c "<整行>"` 字符串（/s 只剥最外层一对引号，内部引号原样保留），
    交给 Popen(shell=False) 直接作为 CreateProcess 命令行；其他可执行文件直接给参数列表。"""
    if godot.suffix.lower() in (".cmd", ".bat"):
        comspec = os.environ.get("ComSpec", r"C:\Windows\System32\cmd.exe")
        inner = " ".join(quote_cmd_arg(a) for a in [str(godot), *args])
        return f'"{comspec}" /d /s /c "{inner}"'
    return [str(godot), *args]


def task_command(task: Task, opts, shard_dir: Path) -> str | list[str]:
    uargs = task.user_args(opts.difficulty, shard_dir, getattr(opts, "unlocked", "all"))
    if opts.dry_run:
        return [sys.executable, str(Path(__file__).resolve()), "--fake-worker", *uargs]
    return build_command(opts.godot, ["--headless", "--path", str(REPO), "-s", opts.script, "--", *uargs])


def _kill_tree(proc: subprocess.Popen) -> None:
    """结束进程树（.cmd 包装下真正的 Godot 是 cmd.exe 的子进程，必须 /T）。"""
    if proc.poll() is not None:
        return
    if os.name == "nt":
        subprocess.run(["taskkill", "/T", "/F", "/PID", str(proc.pid)],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        proc.kill()
    try:
        proc.wait(timeout=10)
    except subprocess.TimeoutExpired:
        pass


# --------------------------------------------------------------------------- 执行

def _tail(path: Path, n: int) -> str:
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return ""
    return "\n".join(lines[-n:])


def _start(task: Task, opts, shard_dir: Path, log_dir: Path) -> None:
    cmd = task_command(task, opts, shard_dir)
    # stdout/stderr 写文件而非 PIPE：几十个进程同时输出时，不读的 PIPE 会写满导致死锁
    out_f = open(log_dir / f"{task.tag}.out.log", "wb")
    err_f = open(log_dir / f"{task.tag}.err.log", "wb")
    env = os.environ.copy()
    if opts.dry_run and opts.dry_run_fail and opts.dry_run_fail in task.tag:
        env[FAKE_FAIL_ENV] = "1"
    flags = subprocess.CREATE_NEW_PROCESS_GROUP if os.name == "nt" else 0
    pre = None
    if getattr(opts, "nice", False):
        # 低优先级（2026-10-17：仿真占满 CPU 时用户无法工作）。Windows 的优先级类会被 cmd → godot 子进程继承
        if os.name == "nt":
            flags |= subprocess.BELOW_NORMAL_PRIORITY_CLASS
        else:
            pre = lambda: os.nice(10)  # noqa: E731
    task.files = [out_f, err_f]
    task.started = time.monotonic()
    task.status = "running"
    try:
        task.proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=out_f, stderr=err_f,
                                     cwd=str(REPO), env=env, shell=False, creationflags=flags, preexec_fn=pre)
    except OSError as e:
        err_f.write(f"启动失败：{e}\n".encode("utf-8"))
        task.proc = None


def _finish(task: Task, rc: int | None, status_override: str | None, shard_dir: Path,
            log_dir: Path, errors_log: Path) -> None:
    for f in task.files:
        f.close()
    task.files = []
    task.seconds = round(time.monotonic() - task.started, 3)
    task.exit_code = rc
    if status_override:
        task.status = status_override
    elif rc != 0:
        task.status = "failed"
    else:
        missing = [k for k in ("runs", "placements") if not (shard_dir / f"{k}_{task.tag}.csv").is_file()]
        task.status = "missing_output" if missing else "ok"
    if task.status != "ok":
        with open(errors_log, "a", encoding="utf-8") as f:
            f.write(f"===== {task.tag}  status={task.status}  exit={rc}  "
                    f"bot={task.bot} params={task.params} seeds={task.seed_start}+{task.seed_count}\n")
            f.write("--- stderr ---\n" + _tail(log_dir / f"{task.tag}.err.log", 400) + "\n")
            f.write("--- stdout (末 40 行) ---\n" + _tail(log_dir / f"{task.tag}.out.log", 40) + "\n\n")


def run_tasks(tasks: list[Task], opts, shard_dir: Path, log_dir: Path, errors_log: Path) -> None:
    pending = deque(tasks)
    running: list[Task] = []
    total, done, failed = len(tasks), 0, 0
    t0 = time.monotonic()
    try:
        while pending or running:
            while pending and len(running) < opts.jobs:
                t = pending.popleft()
                _start(t, opts, shard_dir, log_dir)
                running.append(t)
            still = []
            for t in running:
                override = None
                if t.proc is None:
                    rc, override = None, "failed"
                else:
                    rc = t.proc.poll()
                    if rc is None:
                        if opts.timeout > 0 and time.monotonic() - t.started > opts.timeout:
                            _kill_tree(t.proc)
                            rc, override = t.proc.returncode, "timeout"
                        else:
                            still.append(t)
                            continue
                _finish(t, rc, override, shard_dir, log_dir, errors_log)
                done += 1
                failed += t.status != "ok"
                mark = "" if t.status == "ok" else f"  <- {t.tag} {t.status} (exit {rc})"
                print(f"[{done}/{total}] 失败 {failed}  已用 {time.monotonic() - t0:.1f}s{mark}", flush=True)
            running = still
            if running:
                time.sleep(0.1)
    except KeyboardInterrupt:
        print("\n收到中断，正在结束所有子进程……", flush=True)
        for t in running:
            if t.proc is not None:
                _kill_tree(t.proc)
            _finish(t, t.proc.returncode if t.proc else None, "interrupted", shard_dir, log_dir, errors_log)
        for t in pending:
            t.status = "not_started"
        raise


# --------------------------------------------------------------------------- 合并

def merge_csv(tasks: list[Task], kind: str, header: list[str], shard_dir: Path, out_path: Path,
              errors_log: Path) -> int:
    """按任务顺序把各分片 CSV 拼成一个，只写一次表头；表头不符的分片标为 bad_header 并跳过。"""
    rows = 0
    with open(out_path, "w", encoding="utf-8", newline="") as fo:
        w = csv.writer(fo, lineterminator="\n")
        w.writerow(header)
        for t in tasks:
            if t.status != "ok":
                continue
            src = shard_dir / f"{kind}_{t.tag}.csv"
            with open(src, encoding="utf-8-sig", newline="") as fi:
                r = csv.reader(fi)
                got = next(r, None)
                if got != header:
                    t.status = "bad_header"
                    with open(errors_log, "a", encoding="utf-8") as f:
                        f.write(f"===== {t.tag}  {src.name} 表头不符\n  期望 {header}\n  实际 {got}\n\n")
                    continue
                n = 0
                for row in r:
                    if row:
                        w.writerow(row)
                        n += 1
            rows += n
            setattr(t, f"{kind}_rows", n)
    return rows


def merge_all(tasks: list[Task], out: Path, shard_dir: Path, errors_log: Path) -> tuple[int, int]:
    # 先做一遍表头检查，保证 runs 与 placements 采用同一批分片（避免一边合并一边跳过）
    for t in tasks:
        if t.status != "ok":
            continue
        for kind, header in (("runs", RUNS_HEADER), ("placements", PLACEMENTS_HEADER)):
            with open(shard_dir / f"{kind}_{t.tag}.csv", encoding="utf-8-sig", newline="") as fi:
                got = next(csv.reader(fi), None)
            if got != header:
                t.status = "bad_header"
                with open(errors_log, "a", encoding="utf-8") as f:
                    f.write(f"===== {t.tag}  {kind}_{t.tag}.csv 表头不符\n  期望 {header}\n  实际 {got}\n\n")
                break
    runs_rows = merge_csv(tasks, "runs", RUNS_HEADER, shard_dir, out / "runs.csv", errors_log)
    pl_rows = merge_csv(tasks, "placements", PLACEMENTS_HEADER, shard_dir, out / "placements.csv", errors_log)
    return runs_rows, pl_rows


# --------------------------------------------------------------------------- 主流程

def _git_head() -> str | None:
    try:
        r = subprocess.run(["git", "rev-parse", "HEAD"], cwd=str(REPO), capture_output=True,
                           text=True, timeout=10)
        return r.stdout.strip() or None
    except (OSError, subprocess.SubprocessError):
        return None


def _godot_import(opts) -> dict:
    """开跑前跑一次 --import 刷新 class_name 缓存（同 tools/test.cmd），避免几十个进程同时导入。"""
    cmd = build_command(opts.godot, ["--headless", "--path", str(REPO), "--import"])
    t0 = time.monotonic()
    try:
        r = subprocess.run(cmd, cwd=str(REPO), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=600, shell=False)
        rc = r.returncode
    except subprocess.TimeoutExpired:
        rc = None
    return {"exit_code": rc, "seconds": round(time.monotonic() - t0, 2)}


def parse_args(argv: list[str]) -> argparse.Namespace:
    ap = argparse.ArgumentParser(description="并行分片跑「表格做账」无头仿真并合并 CSV")
    ap.add_argument("--bots", default=",".join(ALL_BOTS), help="逗号分隔：greedy,honest,random")
    ap.add_argument("--runs", type=int, default=1000, help="每个 bot（每组 params）的局数")
    ap.add_argument("--shards", type=int, default=8, help="每个 bot × params 切成几个分片")
    ap.add_argument("--seed-start", type=int, default=1)
    ap.add_argument("--params", default="data/params.json", help="逗号分隔，多个即参数矩阵")
    ap.add_argument("--difficulty", default="standard")
    ap.add_argument("--unlocked", default="all", choices=("all", "start"),
                    help="解锁池：all = 全部牌/宏可用（默认，平衡数据口径）；start = 只用初始可用（无 unlock 字段）的牌/宏")
    ap.add_argument("--out", default=None, help="输出目录，默认 research/sim/<时间戳>/")
    ap.add_argument("--godot", default=str(DEFAULT_GODOT), help="Godot 可执行文件或 .cmd 包装")
    ap.add_argument("--script", default=DEFAULT_SCRIPT, help="仿真入口脚本（res:// 或绝对路径）")
    ap.add_argument("--jobs", type=int, default=min(24, os.cpu_count() or 1), help="最大并发进程数")
    ap.add_argument("--timeout", type=float, default=3600, help="单任务超时秒数，0 = 不限")
    ap.add_argument("--no-import", action="store_true", help="跳过开跑前的 godot --import")
    ap.add_argument("--nice", action=argparse.BooleanOptionalAction, default=True,
                    help="子进程用低优先级（Windows BELOW_NORMAL，其他 nice 10；默认开，--no-nice 关）")
    ap.add_argument("--dry-run", action="store_true", help="不起 Godot，用内置假数据生成器")
    ap.add_argument("--dry-run-fail", default=None, metavar="SUBSTR",
                    help="(自测用) dry-run 下 tag 含该子串的任务故意失败")
    o = ap.parse_args(argv)

    o.bots = [b.strip() for b in o.bots.split(",") if b.strip()]
    bad = [b for b in o.bots if b not in ALL_BOTS]
    if not o.bots or bad:
        raise SimError(f"--bots 非法：{bad or '空'}；可选 {','.join(ALL_BOTS)}")
    if len(set(o.bots)) != len(o.bots):
        raise SimError("--bots 有重复")
    if o.runs <= 0 or o.shards <= 0 or o.jobs <= 0:
        raise SimError("--runs/--shards/--jobs 必须为正整数")
    raw_params = [p.strip() for p in o.params.split(",") if p.strip()]
    if not raw_params:
        raise SimError("--params 为空")
    o.params_list = [to_godot_path(p) for p in raw_params]
    if len(set(o.params_list)) != len(o.params_list):
        raise SimError("--params 有重复")
    o.godot = Path(o.godot).resolve()
    if not o.dry_run:
        missing = [p for p in o.params_list if not res_to_local(p).is_file()]
        if missing:
            raise SimError(f"params 文件不存在：{missing}")
        if not o.godot.is_file():
            raise SimError(f"找不到 Godot：{o.godot}")
    out = Path(o.out) if o.out else REPO / "research" / "sim" / _dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    o.out = (out if out.is_absolute() else Path.cwd() / out).resolve()
    if o.out.exists() and any(o.out.iterdir()):
        raise SimError(f"输出目录非空，拒绝覆盖：{o.out}")
    return o


def _write_manifest(opts, argv, tasks, imp, interrupted, elapsed, runs_rows, pl_rows) -> None:
    n_shards = len(tasks) // (len(opts.bots) * len(opts.params_list))
    manifest = {
        "created": _dt.datetime.now().isoformat(timespec="seconds"),
        "argv": argv,
        "mode": "dry-run" if opts.dry_run else "godot",
        "repo": str(REPO),
        "git_head": _git_head(),
        "godot": None if opts.dry_run else str(opts.godot),
        "script": None if opts.dry_run else opts.script,
        "bots": opts.bots,
        "runs_per_bot": opts.runs,
        "shards": n_shards,
        "seed_start": opts.seed_start,
        "seed_end_inclusive": opts.seed_start + opts.runs - 1,
        "seed_note": "所有 bot 与 params 共用同一组种子（配对比较）；同一 bot×params 内分片区间连续不重叠",
        "params": opts.params_list,
        "difficulty": opts.difficulty,
        "unlocked": opts.unlocked,
        "jobs": opts.jobs,
        "timeout": opts.timeout,
        "import": imp,
        "interrupted": interrupted,
        "elapsed_seconds": elapsed,
        "merged": {"runs_rows": runs_rows, "placements_rows": pl_rows},
        "failed_tasks": sum(t.status != "ok" for t in tasks),
        "tasks": [
            {"tag": t.tag, "bot": t.bot, "params": t.params, "shard": t.shard,
             "seed_start": t.seed_start, "seed_count": t.seed_count, "exit_code": t.exit_code,
             "status": t.status, "seconds": t.seconds, "runs_rows": t.runs_rows,
             "placements_rows": t.placements_rows}
            for t in tasks
        ],
    }
    (opts.out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")


def main(argv: list[str] | None = None) -> int:
    argv = sys.argv[1:] if argv is None else argv
    if argv and argv[0] == "--fake-worker":
        return fake_worker(argv[1:])
    if "--bots" in argv[:-1] and argv[argv.index("--bots") + 1] == "external":
        # 外部（LLM）bot 交给 tools/llm_bot.py；其余参数原样透传（它只认 --runs/--seed-start/--difficulty/--out/--dry-run 等）
        i = argv.index("--bots")
        return subprocess.call([sys.executable, str(Path(__file__).with_name("llm_bot.py")), *argv[:i], *argv[i + 2:]])
    try:
        opts = parse_args(argv)
    except SimError as e:
        print(f"错误：{e}", file=sys.stderr)
        return 2

    shard_dir, log_dir = opts.out / "shards", opts.out / "logs"
    tasks = plan_tasks(opts.bots, opts.params_list, opts.runs, opts.shards, opts.seed_start)
    try:  # 先把所有命令行构造一遍：非法字符尽早报错，而不是跑到一半
        for t in tasks:
            task_command(t, opts, shard_dir)
    except SimError as e:
        print(f"错误：{e}", file=sys.stderr)
        return 2
    shard_dir.mkdir(parents=True, exist_ok=True)
    log_dir.mkdir(parents=True, exist_ok=True)
    errors_log = opts.out / "errors.log"

    mode = "dry-run" if opts.dry_run else "godot"
    n_shards = len(tasks) // (len(opts.bots) * len(opts.params_list))
    print(f"模式 {mode}：{len(opts.bots)} bot × {len(opts.params_list)} params × {n_shards} 分片 = "
          f"{len(tasks)} 任务，并发 {opts.jobs}，输出 {opts.out}", flush=True)
    t0 = time.monotonic()
    imp = None
    if not opts.dry_run and not opts.no_import:
        print("godot --import 中……", flush=True)
        imp = _godot_import(opts)
        if imp["exit_code"] != 0:
            print(f"警告：--import 退出码 {imp['exit_code']}（继续执行）", flush=True)

    interrupted = False
    try:
        run_tasks(tasks, opts, shard_dir, log_dir, errors_log)
    except KeyboardInterrupt:
        interrupted = True
    runs_rows, pl_rows = merge_all(tasks, opts.out, shard_dir, errors_log)
    for t in tasks:
        if t.status == "ok" and t.runs_rows != t.seed_count:
            with open(errors_log, "a", encoding="utf-8") as f:
                f.write(f"===== {t.tag}  警告：runs 行数 {t.runs_rows} != 种子数 {t.seed_count}\n\n")
    elapsed = round(time.monotonic() - t0, 2)
    _write_manifest(opts, argv, tasks, imp, interrupted, elapsed, runs_rows, pl_rows)

    failed = [t for t in tasks if t.status != "ok"]
    print(f"完成：{len(tasks) - len(failed)}/{len(tasks)} 成功，用时 {elapsed}s；"
          f"runs.csv {runs_rows} 行，placements.csv {pl_rows} 行", flush=True)
    if failed:
        print(f"有 {len(failed)} 个任务失败，详见 {errors_log}", flush=True)
    print(f"输出目录：{opts.out}", flush=True)
    if interrupted:
        return 130
    return 1 if failed else 0


# --------------------------------------------------------------------------- 假数据生成器

ROLES = ("source", "mul", "add", "agg", "cond", "link", "fake", "clean")
FALLBACK_CARDS = [
    ("retail", "source"), ("wholesale", "source"), ("subsidy", "source"),
    ("markup", "mul"), ("compound", "mul"), ("diag", "mul"), ("best2", "mul"),
    ("overtime", "add"), ("annual", "add"), ("tip", "add"),
    ("rowsum", "agg"), ("colsum", "agg"), ("bestitem", "agg"), ("headcount", "agg"),
    ("tier", "cond"), ("fullrow", "cond"), ("champ", "cond"), ("fullcol", "cond"),
    ("merge", "link"), ("cross", "link"), ("related", "link"),
    ("inflate", "fake"), ("phantom", "fake"), ("overreport", "fake"), ("ghost", "fake"), ("selfdeal", "fake"),
    ("charity", "clean"), ("auditfee", "clean"), ("compliance", "clean"), ("shredder", "clean"),
]
MACROS = ("overtime_culture", "tax_cut", "audit_relief", "inflation", "crackdown", "bull_market")
AUDIT_SEASONS = (3, 7)
SUSP_LIMIT = 80
# 每个 bot：季利润/配额 的对数均值 mu、出假账倾向、每季重算次数(1..4)分布、落点权重锐化指数、偏爱单牌倾向
BOT_MODEL = {
    "greedy": {"mu": 0.40, "fake_p": 0.22, "turns": (0.0, 0.05, 0.25, 0.70), "sharp": 2.2, "focus": 0.35},
    "honest": {"mu": 0.27, "fake_p": 0.0, "turns": (0.0, 0.05, 0.30, 0.65), "sharp": 1.6, "focus": 0.15},
    "random": {"mu": 0.10, "fake_p": None, "turns": (0.25, 0.25, 0.25, 0.25), "sharp": 0.0, "focus": 0.0},
}


def _load_cards() -> list[tuple[str, str]]:
    try:
        d = json.loads((REPO / "data" / "cards.json").read_text(encoding="utf-8"))
        cards = [(c["id"], c["role"]) for c in d["cards"]]
        if cards and all(r in ROLES for _, r in cards):
            return cards
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return list(FALLBACK_CARDS)


def _cell_weight(role: str, cell: int) -> float:
    r, c = divmod(cell, 5)
    w = 1.0
    if role == "source":
        w += 3.0 * (c == 0) + 1.0 * (c == 1)
    elif role == "mul":
        w += 2.0 * (c in (1, 2)) + 1.0 * (r in (1, 2))
    elif role == "add":
        w += 1.5 * (c in (1, 2, 3))
    elif role == "agg":
        w += 4.0 * (c == 4) + 2.0 * (r == 3)
    elif role == "cond":
        w += 1.5 * (r in (1, 2) and c in (1, 2, 3))
    elif role == "link":
        w += 0.5 * (r + c) / 7
    elif role == "fake":
        w += 2.5 * (cell in (4, 19)) + 1.0 * (c == 3)
    elif role == "clean":
        w += 1.5 * (r == 0)
    return w


def _profile_of(params: str) -> str:
    """profile 标签（仅 dry-run 用；真实值由 sim_main.gd 决定）：
    params JSON 有 "profile" 字段就用它；有结构开关字段则拼成 <board_keep>_<profit_scope>_<place_min>_<clean_mode>
    （如 season_all_0_global）；否则用文件名主干。"""
    try:
        d = json.loads(res_to_local(params).read_text(encoding="utf-8"))
        if isinstance(d, dict):
            if isinstance(d.get("profile"), str) and d["profile"]:
                return d["profile"]
            keys = ("board_keep", "profit_scope", "place_min", "clean_mode")
            if all(k in d for k in keys):
                return "_".join(str(d[k]) for k in keys)
    except (OSError, ValueError):
        pass
    return Path(params.replace("res://", "")).stem or "default"


def _weighted(rng: random.Random, items, weights):
    return rng.choices(list(items), weights=weights, k=1)[0]


def _pick_card(rng, m, deck, role_of, power, favorite, susp, season) -> str:
    if m["fake_p"] is None:
        return rng.choice(deck)
    fakes_in_deck = [c for c in deck if role_of[c] == "fake"]
    if fakes_in_deck and rng.random() < m["fake_p"] * (1.4 if susp < 30 else 0.4):
        return rng.choice(fakes_in_deck)
    if rng.random() < m["focus"] * (1 + season / 8):
        return favorite                       # 越往后越偏好同一张强牌 -> 熵随季数略降
    cands = [c for c in deck if role_of[c] != "fake"]
    return _weighted(rng, cands, [power[c] ** 2 for c in cands])


def fake_game(seed: int, bot: str, profile: str, difficulty: str, cards) -> tuple[list, list]:
    """按 (seed, bot, profile, difficulty) 确定性地生成一局「像真的」数据：(runs 行, placements 行列表)。"""
    rng = random.Random(f"{seed}|{bot}|{profile}|{difficulty}")   # str 种子与 PYTHONHASHSEED 无关
    m = BOT_MODEL[bot]
    mu = m["mu"] + ((zlib.crc32(profile.encode()) % 7) - 3) * 0.012
    if difficulty != "standard":
        mu -= 0.04
    power = {cid: 0.5 + (zlib.crc32(cid.encode()) % 100) / 100 for cid, _ in cards}
    role_of = dict(cards)
    pool = [c for c, r in cards if not (bot == "honest" and r == "fake")]
    deck = rng.sample(pool, 6)
    favorite = max((c for c in deck if role_of[c] != "fake"), key=lambda c: power[c], default=deck[0])
    grid: set[int] = set()
    susp, total, max_cell, fakes = 0, 0, 0, 0
    macros: list[str] = []
    placements = []
    won, end_season, end_reason = 0, 7, "win"
    for s in range(8):
        quota = 120 * 1.55 ** s
        n_turns = _weighted(rng, (1, 2, 3, 4), m["turns"])
        season_fakes, ticks = 0, []
        x = math.exp(rng.gauss(mu, 0.30))
        for t in range(n_turns):
            cid = _pick_card(rng, m, deck, role_of, power, favorite, susp, s)
            role = role_of[cid]
            if m["sharp"] == 0:
                cell = rng.randrange(20)
            else:
                cell = _weighted(rng, range(20), [_cell_weight(role, i) ** m["sharp"] for i in range(20)])
            covered = int(cell in grid)
            grid.add(cell)
            if role == "fake":
                season_fakes += 1
                fakes += 1
                susp += rng.randint(9, 20)
            elif role == "clean":
                susp = max(0, susp - rng.randint(6, 14))
            elif bot != "honest":
                susp += rng.randint(0, 2)
            ticks.append((t, cid, role, cell, covered, susp))
        season_profit = quota * x * 1.12 ** season_fakes
        shares = [1 + i * 0.6 + rng.random() * 0.4 for i in range(n_turns)]
        ssum = sum(shares)
        for (t, cid, role, cell, covered, sa), sh in zip(ticks, shares):
            tick = int(round(season_profit * sh / ssum))
            max_cell = max(max_cell, int(tick * rng.uniform(0.3, 0.7)))
            placements.append([seed, bot, profile, s, t, cid, role, cell, covered, tick, sa])
        total += int(round(season_profit))
        if s in (1, 3, 5):
            macros.append(rng.choice(MACROS))
        if s in AUDIT_SEASONS and susp >= SUSP_LIMIT:
            won, end_season, end_reason = 0, s, "suspicion"
            break
        if season_profit < quota:
            won, end_season, end_reason = 0, s, "quota"
            break
        new_card = rng.choice(pool)
        if new_card not in deck:
            deck.append(new_card)
    else:
        won = 1
    seconds = round(rng.uniform(0.01, 0.04) * (end_season + 1), 4)
    run = [seed, bot, profile, difficulty, won, end_season, end_reason, total, max_cell, fakes,
           ";".join(macros), seconds, *_fake_arch(seed, bot, profile, difficulty)]
    return run, placements


def _fake_arch(seed: int, bot: str, profile: str, difficulty: str) -> list:
    """假流派列：独立的随机源（不动上面各列的随机序列）。返回 [archetype, 六类占比...]。"""
    rng = random.Random(f"arch|{seed}|{bot}|{profile}|{difficulty}")
    w = [rng.random() ** 2 for _ in ARCH_KEYS]
    scale = rng.uniform(0.3, 0.9) / sum(w)
    shares = [round(x * scale, 4) for x in w]
    return [ARCH_KEYS[shares.index(max(shares))], *(f"{x:.4f}" for x in shares)]


def fake_worker(argv: list[str]) -> int:
    """模拟 sim_main.gd：同样的 --key=value 用户参数，写 runs_<tag>.csv 与 placements_<tag>.csv。"""
    ap = argparse.ArgumentParser(prog="sim.py --fake-worker")
    for k in ("bot", "seed-start", "seed-count", "params", "difficulty", "out-dir", "tag"):
        ap.add_argument(f"--{k}", required=True)
    ap.add_argument("--unlocked", default="all", choices=("all", "start"))  # 假数据不区分解锁池
    a = ap.parse_args(argv)
    if os.environ.get(FAKE_FAIL_ENV):
        print(f"fake worker: 按 {FAKE_FAIL_ENV} 要求故意失败 (tag={a.tag})", file=sys.stderr)
        return 3
    if a.bot not in BOT_MODEL:
        print(f"未知 bot：{a.bot}", file=sys.stderr)
        return 2
    out = Path(a.out_dir)
    if not out.is_absolute():
        print(f"--out-dir 必须是绝对路径：{a.out_dir}", file=sys.stderr)
        return 2
    cards = _load_cards()
    profile = _profile_of(a.params)
    s0, n = int(a.seed_start), int(a.seed_count)
    with open(out / f"runs_{a.tag}.csv", "w", encoding="utf-8", newline="") as fr, \
         open(out / f"placements_{a.tag}.csv", "w", encoding="utf-8", newline="") as fp:
        wr, wp = csv.writer(fr, lineterminator="\n"), csv.writer(fp, lineterminator="\n")
        wr.writerow(RUNS_HEADER)
        wp.writerow(PLACEMENTS_HEADER)
        for seed in range(s0, s0 + n):
            run, pls = fake_game(seed, a.bot, profile, a.difficulty, cards)
            wr.writerow(run)
            wp.writerows(pls)
    return 0


if __name__ == "__main__":
    sys.exit(main())
