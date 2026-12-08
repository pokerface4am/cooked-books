"""LLM 试玩 bot 的 OpenAI 兼容客户端（只用标准库 urllib）。

- 读仓库根 .env（KEY=VALUE，忽略注释与空行），按 provider 选 base_url / model / key。key 只存在 Provider.key 里，
  repr=False，且所有错误信息都经 _scrub 把 key 替换掉——任何输出、日志、transcript 都不得出现 key。
- 关思考：probe() 依次试 THINKING_MODES，第一个返回 200 且没有推理内容的方式即采用；都不行退回 max_tokens=600
  并从回复里取最后一个 JSON 对象。
- 每次请求前 ledger.check(最坏花费) 预留，成功后按返回的 usage 记账；HTTP 429/5xx/网络错误指数退避重试 3 次。
"""
from __future__ import annotations

import json
import socket
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path

from llm_bot_ledger import BudgetExceeded, Ledger

USER_AGENT = "cooked-books-playtest/0.1"
# 每百万 token 美元单价：in = 未命中缓存的输入，cache = 缓存命中的输入，out = 输出
PRICES = {
    "deepseek-v4.1-flash": {"in": 0.30, "out": 1.20, "cache": 0.006,
                            "src": "OpenCode Go 单价（brief 给定，2026-10-16）"},
    "deepseek-flash": {"in": 0.30, "out": 1.20, "cache": 0.006,
                       "src": "api-docs.deepseek.com/quick_start/pricing 高峰价（非高峰 0.15/0.60/0.003），2026-10-17 查"},
}


@dataclass(frozen=True)
class Mode:
    name: str
    extra: dict
    max_tokens: int
    prefer_last: bool   # True = 回复里可能先有推理文字，取最后一个 JSON


THINKING_MODES = [
    Mode("thinking_disabled", {"thinking": {"type": "disabled"}}, 160, False),
    Mode("reasoning_effort_none", {"reasoning_effort": "none"}, 160, False),
    Mode("plain_max600", {}, 600, True),
]


@dataclass
class Provider:
    name: str
    base_url: str
    model: str
    key: str = field(repr=False)


class LLMError(Exception):
    def __init__(self, msg: str, fatal: bool = False):
        super().__init__(msg)
        self.fatal = fatal


@dataclass
class Reply:
    text: str
    usage: dict
    usd: float
    finish: str
    reasoning: bool
    seconds: float


def load_env(path: Path) -> dict:
    out = {}
    if not path.is_file():
        return out
    for raw in path.read_text(encoding="utf-8-sig").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        if line.startswith("export "):
            line = line[7:]
        k, v = line.split("=", 1)
        v = v.strip()
        if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
            v = v[1:-1]
        out[k.strip()] = v
    return out


def provider_config(env: dict, name: str | None, environ: dict) -> Provider:
    def get(k, default=""):
        return env.get(k) or environ.get(k) or default
    name = name or get("LLM_PROVIDER", "opencode-go")
    if name == "deepseek":
        p = Provider("deepseek", "https://api.deepseek.com", get("DEEPSEEK_MODEL", "deepseek-flash"),
                     get("DEEPSEEK_API_KEY"))
    else:
        p = Provider(name, get("LLM_BASE_URL", "https://opencode.ai/zen/go/v1"),
                     get("LLM_MODEL", "deepseek-v4.1-flash"), get("LLM_API_KEY"))
    if not p.key:
        raise LLMError(f"provider {p.name} 没有配置 key（.env 或环境变量）", fatal=True)
    if p.model not in PRICES:
        raise LLMError(f"模型 {p.model} 不在单价表里，无法做预算守卫", fatal=True)
    return p


def cost_usd(model: str, usage: dict) -> float:
    pr = PRICES[model]
    cached = int(usage.get("cached_tokens", 0))
    miss = max(0, int(usage.get("prompt_tokens", 0)) - cached)
    return (miss * pr["in"] + cached * pr["cache"] + int(usage.get("completion_tokens", 0)) * pr["out"]) / 1e6


def norm_usage(u: dict | None, prompt_chars: int, text: str) -> dict:
    """统一 usage 字段；缺失时按 字符/3 保守估算并标 estimated。"""
    if not u:
        return {"prompt_tokens": prompt_chars // 3 + 1, "completion_tokens": len(text) // 3 + 1,
                "cached_tokens": 0, "estimated": True}
    cached = (u.get("prompt_tokens_details") or {}).get("cached_tokens") or u.get("prompt_cache_hit_tokens") or 0
    rt = (u.get("completion_tokens_details") or {}).get("reasoning_tokens") or 0
    return {"prompt_tokens": int(u.get("prompt_tokens", 0)), "completion_tokens": int(u.get("completion_tokens", 0)),
            "cached_tokens": int(cached), "reasoning_tokens": int(rt)}


def extract_action(text: str, prefer_last: bool = False) -> dict | None:
    """从回复里找含字符串 "action" 的 JSON 对象；多个时取第一个（prefer_last 时取最后一个）。截断 / 无 JSON 返回 None。"""
    dec = json.JSONDecoder()
    found = []
    i = text.find("{")
    while i >= 0:
        try:
            obj, end = dec.raw_decode(text, i)
        except json.JSONDecodeError:
            i = text.find("{", i + 1)
            continue
        if isinstance(obj, dict) and isinstance(obj.get("action"), str):
            found.append(obj)
        i = text.find("{", end)
    if not found:
        return None
    return found[-1] if prefer_last else found[0]


class Client:
    def __init__(self, prov: Provider, ledger: Ledger, timeout: float = 60.0, sleep=time.sleep):
        self.prov = prov
        self.ledger = ledger
        self.timeout = timeout
        self.sleep = sleep
        self.mode = THINKING_MODES[0]

    def _scrub(self, s: str) -> str:
        return s.replace(self.prov.key, "***") if self.prov.key else s

    def chat(self, messages: list, session_id: str, mode: Mode | None = None, temperature: float = 0.3) -> Reply:
        mode = mode or self.mode
        body = {"model": self.prov.model, "messages": messages, "temperature": temperature,
                "max_tokens": mode.max_tokens, "stream": False, **mode.extra}
        data = json.dumps(body).encode("utf-8")
        prompt_chars = sum(len(m.get("content", "")) for m in messages)
        est = cost_usd(self.prov.model, {"prompt_tokens": prompt_chars // 2 + 50, "completion_tokens": mode.max_tokens})
        self.ledger.check(est)   # 超预算抛 BudgetExceeded，不发请求
        try:
            t0 = time.monotonic()
            resp = self._post_retry(data, session_id)
        except BaseException:
            self.ledger.release(est)
            raise
        choice = (resp.get("choices") or [{}])[0]
        msg = choice.get("message") or {}
        text = msg.get("content") or ""
        usage = norm_usage(resp.get("usage"), prompt_chars, text)
        usd = cost_usd(self.prov.model, usage)
        self.ledger.add(usd, usage, est, self.prov.model)
        reasoning = bool(msg.get("reasoning_content") or msg.get("reasoning") or usage.get("reasoning_tokens"))
        return Reply(text, usage, usd, str(choice.get("finish_reason", "")), reasoning, time.monotonic() - t0)

    def _post_retry(self, data: bytes, session_id: str) -> dict:
        last = ""
        for attempt in range(4):   # 1 次 + 重试 3 次
            if attempt:
                self.sleep(2 ** attempt)   # 2 / 4 / 8 秒
            req = urllib.request.Request(self.prov.base_url.rstrip("/") + "/chat/completions", data=data, method="POST")
            req.add_header("Authorization", "Bearer " + self.prov.key)
            req.add_header("Content-Type", "application/json")
            req.add_header("x-opencode-session", session_id)
            req.add_header("User-Agent", USER_AGENT)
            try:
                with urllib.request.urlopen(req, timeout=self.timeout) as r:
                    return json.loads(r.read().decode("utf-8"))
            except urllib.error.HTTPError as e:
                detail = self._scrub(e.read().decode("utf-8", "replace")[:300])
                last = f"HTTP {e.code}: {detail}"
                if e.code in (401, 403):
                    raise LLMError(last, fatal=True) from None
                if e.code != 429 and e.code < 500:
                    raise LLMError(last) from None
            except (urllib.error.URLError, socket.timeout, TimeoutError, ConnectionError, json.JSONDecodeError) as e:
                last = self._scrub(f"{type(e).__name__}: {e}")
        raise LLMError("重试 3 次仍失败：" + last)

    def probe(self, session_id: str) -> tuple[Mode, list]:
        """依次试关思考方式，返回 (采用的方式, 试探记录)。试探本身也记账。"""
        log = []
        msgs = [{"role": "system", "content": "Reply with exactly one JSON object and nothing else."},
                {"role": "user", "content": 'Reply {"action":"recalc"}'}]
        for mode in THINKING_MODES:
            try:
                r = self.chat(msgs, session_id, mode)
            except LLMError as e:
                if e.fatal:
                    raise
                log.append({"mode": mode.name, "ok": False, "error": str(e)[:200]})
                continue
            ok = not r.reasoning and extract_action(r.text, mode.prefer_last) is not None
            log.append({"mode": mode.name, "ok": ok, "reasoning": r.reasoning, "usage": r.usage,
                        "finish": r.finish, "seconds": round(r.seconds, 2)})
            if ok or mode is THINKING_MODES[-1]:
                self.mode = mode
                return mode, log
        self.mode = THINKING_MODES[-1]
        return self.mode, log


__all__ = ["BudgetExceeded", "Client", "LLMError", "Mode", "Provider", "Reply", "THINKING_MODES", "cost_usd",
           "extract_action", "load_env", "provider_config"]
