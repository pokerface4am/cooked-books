"""LLM 试玩 bot 的提示词：系统提示（规则说明）+ 固定参考消息（牌表 / 宏 / 审计 / 道具）+ 每步只发变化部分 + dry-run 策略。

缓存（2026-10-17 实测 OpenCode Go 的 deepseek-v4.1-flash）：前缀 ≥ 约 1.5k token 且逐字不变时，同一会话的后续请求
几乎整段命中（1536/1617）；旧版前缀只有系统提示约 640 token，命中率 7%。所以消息固定为
  [system: SYSTEM_PROMPT] [user: reference_text(ref)] [assistant: ACK] [user: 本步变化部分]
前三条对所有局、所有分片、道具开关两种模式都逐字相同（reference 来自 Godot 的 type=reference，按数据文件顺序）。
"""
from __future__ import annotations

import json
import random

SYSTEM_PROMPT = """You are playtesting "Cooked Books", a spreadsheet roguelike. Goal: survive 8 quarters (2 years).
SHEET: 4 rows x 5 columns, cells A1..E4 (letter=column A-E, number=row 1-4). Each card is a formula.
Formulas only reference cells to the LEFT / UP (left, up, up-left, row-to-the-left, column-above). Empty = 0.
RULE OF THUMB: a multiplier (mul) card MUST go where the cell it references (LEFT / UP) already has a value;
in column A or row 1, or next to empty cells, it produces 0. Each hand card lists out@<cells>: the empty cells
where it would produce something right now ("any" = everywhere, "none" = nowhere yet).
Recalc evaluates the sheet in reading order (A1,B1..E1,A2..). PROFIT of one recalc = sum of all 20 cell values
(times the sheet rating bonus). Quarter profit accumulates over recalcs.
TURN: you get 3 cards; place place_min..place_max cards, then "recalc" (press Enter). Placing on a filled cell
overwrites it. Cards placed this turn (NEW) can be taken back or swapped. After recalc the unplayed hand is
discarded and 3 new cards are drawn. Max recalcs_left recalcs per quarter; the last one is multiplied by
last_recalc_mul. Reach quota with quarter profit to clear the quarter; running out of recalcs below quota =
game over. The sheet is wiped at quarter end (unless a macro says otherwise).
SUSPICION: COOKED (fake) cards give big numbers but add suspicion every recalc while on the sheet; CLEAN cards
lower it. If suspicion reaches threshold you are busted (game over). susp_preview = suspicion after your next
recalc with the current sheet. Each year: 3 normal quarters + 1 AUDIT quarter with a lower threshold and the
year's audit rule. Suspicion carries over until you pass the audit quarter, then resets to 0.
SHOP after each cleared quarter: optionally pick 1 of 3 cards (shop_pick_card idx), maybe 1 macro (permanent
rule change, shop_pick_macro idx), optionally delete 1 owned card (shop_delete deck_idx), then shop_next.
ITEMS (only when the state has "items"; otherwise items are off and item actions are illegal): when a quarter
ends 1-2 items appear in the office ("room"); you may pick up ONE per quarter into a 2-slot drawer, in the shop
or during the next quarter. Use an item from the drawer with use_item. Correction fluid needs "cell" (one of its
listed cells), cabinet key needs "discard_idx" (from its listed discard pile); other items take no argument.
The calculator's preview comes back as the result text. Item ids and effects are in the REFERENCE message.
ACTIONS (reply with EXACTLY ONE JSON object, no other text):
{"action":"place","card":<hand idx>,"cell":"B2"} {"action":"take_back","cell":"B2"} {"action":"recalc"}
{"action":"shop_pick_card","idx":0} {"action":"shop_pick_macro","idx":0} {"action":"shop_delete","deck_idx":3}
{"action":"shop_next"} {"action":"pickup","item":"coffee"} {"action":"use_item","item":"whiteout","cell":"B2"}
{"action":"use_item","item":"key","discard_idx":0} {"action":"shop_reroll"}
Only use actions listed in "legal". You may add "why":"<=12 words".
Hand indexes shift after you place a card: always use the CURRENT state."""

ACK = "Understood. I will reply with exactly one JSON action per state."


def _susp(n) -> str:
    return f" susp{int(n):+d}" if n else ""


def reference_text(ref: dict) -> str:
    """Godot 的 type=reference → 固定第二条消息（逐字不变：只依赖数据文件）。"""
    roles = {}
    for c in ref.get("cards", []):
        roles.setdefault(c["role"], c.get("help", ""))
    lines = ["REFERENCE (fixed for the whole game; states below refer to these ids).",
             "ROLES: " + "; ".join(f"{k} = {v}" for k, v in roles.items()),
             "CARDS (id: name [role] formula, suspicion per recalc, rarity):"]
    lines += [f"{c['id']}: {c['name']} [{c['role']}] {c['formula']}{_susp(c.get('susp'))} ({c.get('rarity')})"
              for c in ref.get("cards", [])]
    lines.append("MACROS (permanent rule changes; id: name - effect):")
    lines += [f"{m['id']}: {m['name']} - {m['desc']}" for m in ref.get("macros", [])]
    lines.append("AUDIT RULES (apply in the audit quarter; id: name - effect):")
    lines += [f"{a['id']}: {a['name']} - {a['desc']}" for a in ref.get("audits", [])]
    lines.append("ITEMS (id: name - effect; argument):")
    lines += [f"{i['id']}: {i['name']} - {i['desc']}" + (f" (needs {_ARG[i['arg']]})" if i.get("arg") else "")
              for i in ref.get("items", [])]
    return "\n".join(lines)


_ARG = {"cell": '"cell"', "discard": '"discard_idx"'}


def _hand_entry(c: dict, empty: list) -> str:
    out = c.get("out_cells") or []
    if not empty:
        where = ""
    elif not out:
        where = " out@none"
    elif len(out) == len(empty):
        where = " out@any"
    else:
        where = " out@" + ",".join(out)
    return f"{c['id']}: {c['formula']}{where}"


def _play_view(st: dict) -> dict:
    out = {"placed": f"{st['placed_this_turn']} this turn (min {st['place_min']}, max {st['place_max']})"}
    empty = [e["cell"] for e in st["board"] if e.get("card") is None and e.get("can_place")]
    out["hand"] = {str(c["idx"]): _hand_entry(c, empty) for c in st["hand"]}
    sheet = {}
    for e in st["board"]:
        if e.get("card") is None:
            continue
        v = e.get("value")
        tag = " NEW" if e.get("this_turn") else (" phantom" if e.get("phantom") else "")
        sheet[e["cell"]] = f"{e['card']}={'-' if v is None else v}{tag}"
    out["sheet"] = sheet or "empty"
    can = [e for e in st["board"] if e.get("can_place")]
    out["can_place"] = ("any cell (empty, or overwrite)" if len(can) == len(st["board"])
                        else ("only NEW cells (swap)" if can else "none"))
    return out


def _shop_view(sh: dict) -> dict:
    return {"shop_cards": {str(c["idx"]): f"{c['id']} ({c.get('rarity')})" for c in sh["cards"]},
            "shop_macros": {str(m["idx"]): m["id"] for m in sh["macros"]},
            "owned_cards": ({str(d["deck_idx"]): d["id"] for d in sh["deck"]} if sh.get("can_delete")
                            else "cannot delete now"),
            "chosen": {"card": sh["card_taken"], "macro": sh["macro_taken"] or None, "deleted": sh["deleted"]}}


def _items_view(it: dict) -> dict:
    drawer = []
    for d in it.get("drawer", []):
        s = d["id"] + (" usable" if d.get("usable") else f" not usable now ({d.get('why', '')})")
        if "cells" in d:
            s += " cells=" + (",".join(d["cells"]) or "none")
        if "discard" in d:
            s += " discard=" + (",".join(f"{x['discard_idx']}:{x['id']}" for x in d["discard"]) or "empty")
        drawer.append(s)
    out = {"drawer": drawer or "empty", "room": [x["id"] for x in it.get("spawned", [])] or "nothing",
           "picked_this_quarter": it.get("picked_this_season"), "evidence": it.get("evidence", 0)}
    if it.get("can_reroll_shop"):
        out["shop_reroll"] = "available"
    return out


def compact(st: dict, show_hint: bool = False) -> dict:
    """state → 紧凑视图：只留变化部分，牌 / 宏 / 审计 / 道具的说明都在固定参考消息里，这里只给 id。"""
    out = {
        "quarter": f"{st['season_name']} ({st['season_idx'] + 1}/{st.get('seasons_total', 8)})"
                   + (" AUDIT" if st.get("is_audit") else ""),
        "phase": st["phase"], "turn": st["turn"],
        "quarter_profit": f"{st['season_profit']}/{st['quota']}", "last_recalc_profit": st["last_tick"],
        "suspicion": f"{st['suspicion']} -> after next recalc {st['susp_preview']} (threshold {st['threshold']})",
        "recalcs_left": st["recalcs_left"], "audit_rule": st["audit_rule"].get("id") or "none",
        "deck": f"draw {st.get('deck_n')}, discard {st.get('discard_n')}",
    }
    if st.get("last_recalc_mul", 1) != 1:
        out["last_recalc_mul"] = st["last_recalc_mul"]
    if st.get("macros"):
        out["macros"] = [m["id"] for m in st["macros"]]
    if st["phase"] == "play":
        out.update(_play_view(st))
    elif st.get("shop"):
        out.update(_shop_view(st["shop"]))
    if (st.get("items") or {}).get("enabled"):
        out["items"] = _items_view(st["items"])
    out["legal"] = st["legal"]
    if show_hint and st.get("greedy_hint"):
        out["greedy_suggestion"] = st["greedy_hint"]["actions"]
    return out


def messages(ref_text: str, st: dict, recent: list, show_hint: bool) -> list:
    """一次请求的完整消息：前三条固定（缓存），最后一条是本步变化部分。"""
    return [{"role": "system", "content": SYSTEM_PROMPT}, {"role": "user", "content": ref_text},
            {"role": "assistant", "content": ACK}, {"role": "user", "content": user_message(st, recent, show_hint)}]


def user_message(st: dict, recent: list, show_hint: bool) -> str:
    view = json.dumps(compact(st, show_hint), ensure_ascii=False, separators=(",", ":"))
    hist = "\n".join(recent[-4:]) or "(none)"
    return f"Your recent actions -> results:\n{hist}\nSTATE:{view}\nReply with one JSON action."


def _dry_item(st: dict, rng: random.Random) -> dict | None:
    """dry-run 的道具动作：能拾取时一半概率拾取；有可用道具时 40% 概率用（带上需要的参数）。"""
    it = st.get("items") or {}
    legal = st.get("legal", [])
    if not it.get("enabled"):
        return None
    if "pickup" in legal and it.get("spawned") and rng.random() < 0.5:
        return {"action": "pickup", "item": it["spawned"][0]["id"], "why": "dry-run pickup"}
    if "use_item" in legal and rng.random() < 0.4:
        for d in it.get("drawer", []):
            if not d.get("usable"):
                continue
            act = {"action": "use_item", "item": d["id"], "why": "dry-run use"}
            if d.get("cells"):
                act["cell"] = d["cells"][0]
            if d.get("discard"):
                act["discard_idx"] = d["discard"][0]["discard_idx"]
            return act
    if "shop_reroll" in legal:
        return {"action": "shop_reroll", "why": "dry-run reroll"}
    return None


def dry_action(st: dict, rng: random.Random) -> dict:
    """dry-run：偶尔试道具 / 故意发非法动作（走通 error 路径），否则照贪心建议走；没有建议就 recalc / shop_next。"""
    if rng.random() < 0.03:
        return {"action": "place", "card": 99, "cell": "Z9", "why": "dry-run illegal probe"}
    item = _dry_item(st, rng)
    if item:
        return item
    hint = (st.get("greedy_hint") or {}).get("actions") or []
    if hint:
        return dict(hint[0], why="greedy hint")
    legal = st.get("legal", [])
    if st["phase"] == "shop":
        return {"action": "shop_next"}
    if "recalc" in legal:
        return {"action": "recalc"}
    return {"action": "place", "card": 0, "cell": "A1"}
