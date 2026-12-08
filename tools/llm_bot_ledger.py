"""LLM 试玩 bot 的花费台账与预算守卫（只用标准库）。

台账文件（默认 research/sim/llm_spend.json）永久累计所有真实请求的花费；HARD_CAP_USD 是写死的硬上限，
任何参数都不能放宽：累计 ≥ 上限后 check() 一律抛 BudgetExceeded，调用方不得再发请求。
本次运行另有软预算（--budget-usd）。

并发：
- 进程内：threading.Lock；check() 时把本次请求的「最坏花费」记为在途预留，add() 时释放并记实际花费，
  所以同一进程内多个线程同时发请求也不会越过上限。
- 跨进程（同时开两个 llm_bot.py）：台账读改写用锁文件（O_CREAT|O_EXCL）互斥 + 临时文件 os.replace 原子替换；
  超过 STALE_LOCK_S 的锁视为残留并清掉。跨进程之间的在途预留不共享，最坏超出 = 另一进程在途请求的最坏花费之和（≈ 每请求 < $0.002）。
"""
from __future__ import annotations

import json
import os
import threading
import time
from contextlib import contextmanager
from pathlib import Path

HARD_CAP_USD = 6.0
STALE_LOCK_S = 30.0
LOCK_WAIT_S = 15.0


class BudgetExceeded(Exception):
    """预算用完（软预算或硬上限）。"""


class Ledger:
    def __init__(self, path: Path, session_budget: float, hard_cap: float = HARD_CAP_USD):
        self.path = Path(path)
        self.session_budget = float(session_budget)
        self.hard_cap = min(float(hard_cap), HARD_CAP_USD)   # 只能更严，不能放宽
        self.session_usd = 0.0
        self._pending = 0.0
        self._lock = threading.Lock()

    # ------------------------------------------------------------------ 公开接口

    def total(self) -> float:
        with self._file_lock():
            return float(self._read().get("total_usd", 0.0))

    def check(self, est_usd: float) -> None:
        """发请求前调用：累计 + 在途 + 本次最坏花费超过任一上限就抛 BudgetExceeded；否则预留 est_usd。"""
        with self._lock:
            total = self.total()
            if total + self._pending + est_usd > self.hard_cap:
                raise BudgetExceeded(f"累计花费 ${total:.4f} 已到硬上限 ${self.hard_cap:.2f}")
            if self.session_usd + self._pending + est_usd > self.session_budget:
                raise BudgetExceeded(f"本次花费 ${self.session_usd:.4f} 已到预算 ${self.session_budget:.2f}")
            self._pending += est_usd

    def release(self, est_usd: float) -> None:
        """请求失败（没有产生 usage）时释放预留。"""
        with self._lock:
            self._pending = max(0.0, self._pending - est_usd)

    def add(self, usd: float, usage: dict, est_usd: float = 0.0, model: str = "") -> float:
        """记一次真实请求的花费，返回新的累计值。"""
        with self._lock:
            self._pending = max(0.0, self._pending - est_usd)
            self.session_usd += usd
            with self._file_lock():
                d = self._read()
                d["total_usd"] = round(float(d.get("total_usd", 0.0)) + usd, 8)
                d["requests"] = int(d.get("requests", 0)) + 1
                for k in ("prompt_tokens", "completion_tokens", "cached_tokens"):
                    d[k] = int(d.get(k, 0)) + int(usage.get(k, 0))
                if model:
                    per = d.setdefault("by_model", {})
                    per[model] = round(float(per.get(model, 0.0)) + usd, 8)
                d["hard_cap_usd"] = HARD_CAP_USD
                d["updated"] = time.strftime("%Y-%m-%dT%H:%M:%S")
                self._write(d)
                return float(d["total_usd"])

    def note_session(self, info: dict) -> None:
        """运行结束时把本次摘要追加进台账（最多保留 200 条）。"""
        with self._lock, self._file_lock():
            d = self._read()
            sessions = d.setdefault("sessions", [])
            sessions.append(info)
            d["sessions"] = sessions[-200:]
            self._write(d)

    # ------------------------------------------------------------------ 内部

    def _read(self) -> dict:
        if not self.path.is_file():
            return {}
        for _ in range(20):   # Windows 上 os.replace 与读并发时可能短暂 PermissionError
            try:
                return json.loads(self.path.read_text(encoding="utf-8") or "{}")
            except PermissionError:
                time.sleep(0.05)
            except json.JSONDecodeError as e:
                # 台账损坏时宁可停也不清零重来（清零会让硬上限失效）
                raise BudgetExceeded(f"台账 {self.path} 损坏，拒绝继续：{e}") from e
        raise BudgetExceeded(f"台账 {self.path} 读不了（被占用）")

    def _write(self, d: dict) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_name(f"{self.path.name}.{os.getpid()}.{threading.get_ident()}.tmp")
        tmp.write_text(json.dumps(d, ensure_ascii=False, indent=1), encoding="utf-8")
        for _ in range(20):
            try:
                os.replace(tmp, self.path)
                return
            except PermissionError:
                time.sleep(0.05)
        raise BudgetExceeded(f"台账 {self.path} 写不了（被占用）")

    @contextmanager
    def _file_lock(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        lock = self.path.with_name(self.path.name + ".lock")
        t0 = time.monotonic()
        while True:
            try:
                fd = os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
                break
            except FileExistsError:
                try:
                    if time.time() - lock.stat().st_mtime > STALE_LOCK_S:
                        lock.unlink(missing_ok=True)
                        continue
                except OSError:
                    pass
                if time.monotonic() - t0 > LOCK_WAIT_S:
                    raise BudgetExceeded(f"台账锁 {lock} 等待超时")
                time.sleep(0.02)
        try:
            os.write(fd, str(os.getpid()).encode())
            os.close(fd)
            yield
        finally:
            try:
                lock.unlink()
            except OSError:
                pass
