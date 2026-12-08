class_name BotExternal
extends BotBase
## 外部 bot（sim_main --bot=external）：每个决策点把状态（ExternalView）写成一行 JSON，读一行 JSON 动作执行。
## 决策方是 tools/llm_bot.py（LLM）或测试里的脚本化 I/O（ExternalIO.scripted）。协议见 docs/dev/llm_bot.md。
##
## 动作：place{card,cell} / take_back{cell} / recalc / shop_pick_card{idx} / shop_pick_macro{idx} /
##       shop_delete{deck_idx} / shop_next；道具开时另有 pickup{item} / use_item{item,cell?,discard_idx?} / shop_reroll
##       （ExternalItems）。只通过 Run / RunItems 的公开命令改状态。道具关：开局 RunItems.set_enabled(false)。
## 每个 BotExternal 第一次出 state 前先发一条 {"type":"reference"}（全部牌 / 宏 / 审计 / 道具说明，见 ExternalView.reference_info）。
## 碎纸机的证据：_evidence 模拟（每过一季 +1 份，编号 1~3，到 3 为止；销毁的不回来）。
## error 消息：中文经 ExternalErrors 英译，并附 legal / place_max / recalcs_left 等约束。
## 非法动作：回 {"type":"error","message"} 并重发 state；连续 MAX_ILLEGAL 次非法 → 自动 recalc（出牌阶段，
##   不够 place_min 先补放手牌）或 shop_next（商店）并记一次 fallback。
## 防失控：同一回合 / 同一次商店收到 MAX_PHASE_ACTIONS 个动作仍未推进 → 同样 fallback；整局 MAX_DECISIONS 步封顶。
## 对端 EOF：本局记 error、aborted = true，调用方应停止后续种子。
## 局终写 {"type":"end", seed, won, end_reason, season_idx, total_profit, fallbacks, illegal, decisions,
##   items_enabled, items_used, items_used_ids, items_picked}。

const MAX_ILLEGAL := 3
const MAX_PHASE_ACTIONS := 12
const MAX_DECISIONS := 1500

var io: ExternalIO = null
var items_enabled: bool = false
var hint_enabled: bool = true
## 本局统计（play_one 开头清零）
var fallbacks: int = 0
var illegal_total: int = 0
var decisions: int = 0
## 本局道具统计
var items_used: int = 0
var items_used_ids: Array = []
var items_picked: Array = []
## 对端已关闭（EOF）：调用方应停止
var aborted: bool = false

var _greedy := BotGreedy.new()
var _plan: Array = []
var _plan_key: String = ""
var _last: String = ""
var _evidence: Array = []
var _ev_season: int = 0
var _ref_sent: bool = false
var _ev_found: int = 0


func _init(p_io: ExternalIO = null, p_items: bool = false, p_hint: bool = true) -> void:
	io = p_io if p_io != null else ExternalIO.new()
	items_enabled = p_items
	hint_enabled = p_hint


func bot_name() -> String:
	return "llm"


## 打完一局（log 追加 placements 行，口径同 BotBase.play_run）。返回终局状态；出错时 end_reason = "error"。
func play_one(data: GameData, seed: int, difficulty: String, params: Dictionary, log: Array,
		card_pool: PackedStringArray = PackedStringArray(),
		macro_pool: PackedStringArray = PackedStringArray()) -> RunState:
	_reset()
	var r := Run.start(data, seed, difficulty, params, card_pool, macro_pool)
	if not r.ok:
		push_error("BotExternal seed=%d：开局失败：%s" % [seed, r.error])
		var e := RunState.new()
		e.data = data
		e.seed = seed
		e.difficulty = difficulty
		return _finish(_as_error(e))
	return _finish(_loop(_items_mode(r.state), seed, log))


## 从给定状态接着打到局终（测试用：先用 Run 命令推到某个局面再交给外部决策）。
func play_from(s: RunState, log: Array) -> RunState:
	_reset()
	return _finish(_loop(_items_mode(s), s.seed, log))


## 道具关：RunItems.set_enabled(false)（不再刷；抽屉本来就空）。开：原样。
func _items_mode(s: RunState) -> RunState:
	return s if items_enabled else RunItems.set_enabled(s, false).state


func _reset() -> void:
	fallbacks = 0
	illegal_total = 0
	decisions = 0
	_plan = []
	_plan_key = ""
	_last = "new run"
	items_used = 0
	items_used_ids = []
	items_picked = []
	_evidence = []
	_ev_found = 0


func _loop(s: RunState, seed: int, log: Array) -> RunState:
	var illegal := 0
	var phase_actions := 0
	var phase_key := _key(s)
	_ev_season = s.season_idx
	if not _ref_sent:
		_ref_sent = true
		io.write_json(ExternalView.reference_info(s.data))
	while s.phase != RunState.Phase.END:
		_sync_evidence(s)
		decisions += 1
		if decisions > MAX_DECISIONS:
			return _fail(s, seed, "超过 %d 步仍未结束" % MAX_DECISIONS)
		if _key(s) != phase_key:
			phase_key = _key(s)
			phase_actions = 0
		if phase_actions >= MAX_PHASE_ACTIONS:
			var fb := _fallback(s, log)
			if not fb.ok:
				return _fail(s, seed, "fallback 失败：" + fb.error)
			s = fb.state
			_last = "AUTO: too many actions without progress; the game advanced for you"
			continue
		io.write_json(ExternalView.state(s, items_enabled, _hint(s), _last, _evidence))
		var line := io.read_line()
		if io.eof:
			aborted = true   # 正常的「对端退出」（预算用完 / 中断），不当 bug 报 push_error
			printerr("BotExternal seed=%d：对端关闭（stdin EOF），本局中止" % seed)
			return _as_error(s.clone())
		phase_actions += 1
		var res := _apply(s, line, log)
		if res["ok"]:
			_advance_plan(res["action"])
			s = res["state"]
			illegal = 0
			_last = res["note"]
			continue
		illegal += 1
		illegal_total += 1
		_send_error(s, String(res["error"]))
		if illegal >= MAX_ILLEGAL:
			var fb2 := _fallback(s, log)
			if not fb2.ok:
				return _fail(s, seed, "fallback 失败：" + fb2.error)
			s = fb2.state
			illegal = 0
			_last = "AUTO: %d illegal actions in a row; the game did a default action" % MAX_ILLEGAL
	return s


## 非法动作的 error 行：英译 + 关键约束（legal / place_max / recalcs_left …）；同时写进下一条 state 的 last。
func _send_error(s: RunState, msg: String) -> void:
	var en := ExternalErrors.translate(msg)
	var err := ExternalErrors.context(s, _legal(s))
	err.merge({"type": "error", "message": en})
	io.write_json(err)
	_last = "ERROR: " + en


func _finish(s: RunState) -> RunState:
	io.write_json({"type": "end", "seed": s.seed, "won": s.won, "end_reason": s.end_reason,
		"season_idx": s.season_idx, "total_profit": ExternalView.rnd(float(s.stats.get("total_profit", 0.0))),
		"fallbacks": fallbacks, "illegal": illegal_total, "decisions": decisions, "items_enabled": items_enabled,
		"items_used": items_used, "items_used_ids": items_used_ids.duplicate(), "items_picked": items_picked.duplicate()})
	return s


## 证据模拟：季号每前进一季 +1 份（编号 = 已发现份数 + 1，最多 3 份；销毁的不再回来）。
func _sync_evidence(s: RunState) -> void:
	while _ev_season < s.season_idx:
		_ev_season += 1
		if _ev_found < 3:
			_ev_found += 1
			_evidence.append(_ev_found)


func _legal(s: RunState) -> PackedStringArray:
	return ExternalView.legal(s, Run.rules_for(s)) + ExternalItems.legal(s, items_enabled, _evidence)


static func _key(s: RunState) -> String:
	return "%d/%d/%d" % [s.season_idx, s.turn, s.phase]


# ---------------- 动作执行 ----------------

## 返回 {ok, error, state, note, action}。
func _apply(s: RunState, line: String, log: Array) -> Dictionary:
	var json := JSON.new()
	if json.parse(line) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return _bad("not a JSON object")
	var a: Dictionary = json.data
	var act := String(a.get("action", ""))
	var r: Run.RunResult = null
	var note := ""
	match act:
		"place":
			var hi := _int_of(a.get("card"))
			var cell := ExternalView.parse_cell(a.get("cell"))
			if hi < 0 or cell < 0:
				return _bad("place needs card (hand idx) and cell (A1..E4)")
			r = Run.place(s, hi, cell)
			note = "placed hand[%d] at %s" % [hi, ExternalView.cell_name(cell)]
		"take_back":
			var cell2 := ExternalView.parse_cell(a.get("cell"))
			if cell2 < 0:
				return _bad("take_back needs cell (A1..E4)")
			r = Run.take_back(s, cell2)
			note = "took back %s" % ExternalView.cell_name(cell2)
		"recalc":
			r = _do_recalc(s, log)
			if r.ok:
				note = _recalc_note(s, r.state)
		"shop_pick_card", "shop_pick_macro", "shop_delete", "shop_next":
			return _apply_shop(s, act, a)
		"pickup", "use_item", "shop_reroll":
			return _apply_item(s, act, a)
		_:
			return _bad("unknown action '%s'" % act)
	if not r.ok:
		return _bad(r.error)
	return {"ok": true, "error": "", "state": r.state, "note": note, "action": a}


func _apply_shop(s: RunState, act: String, a: Dictionary) -> Dictionary:
	if s.phase != RunState.Phase.SHOP:
		return _bad("not in shop phase")
	var r: Run.RunResult = null
	var note := ""
	match act:
		"shop_pick_card":
			var k := _int_of(a.get("idx"))
			r = Run.shop_take_card(s, k)
			note = "picked shop card %d" % k
		"shop_pick_macro":
			var k2 := _int_of(a.get("idx"))
			var mo: Array = s.shop.get("macros", [])
			if k2 < 0 or k2 >= mo.size():
				return _bad("macro idx %d out of range" % k2)
			r = Run.shop_take_macro(s, String(mo[k2]))
			note = "picked macro %s" % String(mo[k2])
		"shop_delete":
			var k3 := _int_of(a.get("deck_idx"))
			var owned := owned_cards(s)
			if k3 < 0 or k3 >= owned.size():
				return _bad("deck_idx %d out of range" % k3)
			r = Run.shop_delete(s, int(owned[k3]["uid"]))
			note = "deleted %s" % s.data.cards.id_of(int(owned[k3]["card"]))
		_:
			r = Run.shop_next(s)
			if r.ok:
				note = "left shop; now %s" % r.state.data.season_name(r.state.season_idx, ExternalView.LANG)
	if not r.ok:
		return _bad(r.error)
	return {"ok": true, "error": "", "state": r.state, "note": note, "action": a}


## 道具动作（ExternalItems.apply）；成功时更新证据列表与本局道具统计。
func _apply_item(s: RunState, act: String, a: Dictionary) -> Dictionary:
	var ri := ExternalItems.apply(s, act, a, items_enabled, _evidence)
	if ri["ok"]:
		_evidence = ri["evidence"]
		if String(ri["used"]) != "":
			items_used += 1
			items_used_ids.append(ri["used"])
		if act == "pickup":
			items_picked.append(String(a.get("item", "")))
	return ri


## recalc 并按 BotBase.play_run 的口径记 placements 行。
static func _do_recalc(s: RunState, log: Array) -> Run.RunResult:
	var r := Run.recalc(s)
	if not r.ok:
		return r
	var db: CardDB = s.data.cards
	for tp in s.turn_placements:
		var card: int = tp["card"]
		log.append({"season": s.season_idx, "turn": s.turn, "card_id": db.id_of(card),
			"role": ROLE_NAMES[db.role(card)], "cell": int(tp["cell"]),
			"covered": 1 if tp["covered"] else 0, "tick": r.state.last_tick, "susp_after": r.state.suspicion})
	return r


static func _recalc_note(pre: RunState, s: RunState) -> String:
	var t := "recalc: profit %s, quarter %s/%d, suspicion %d" % [str(ExternalView.rnd(s.last_tick)),
		str(ExternalView.rnd(s.season_profit)), Run.quota(pre), s.suspicion]
	match s.phase:
		RunState.Phase.SHOP:
			t += "; QUARTER CLEARED -> shop"
		RunState.Phase.END:
			t += "; RUN OVER (%s)" % s.end_reason
	return t


## 默认动作：商店 → shop_next；出牌 → 不够 place_min 先把手牌依次补放到本回合没放过的格，再 recalc。
func _fallback(s: RunState, log: Array) -> Run.RunResult:
	fallbacks += 1
	if s.phase == RunState.Phase.SHOP:
		return Run.shop_next(s)
	var rules := Run.rules_for(s)
	var cur := s
	while cur.turn_placements.size() < rules.place_min and not cur.hand.is_empty():
		var cell := 0
		while cell < Evaluator.N and cur.placed_this_turn(cell):
			cell += 1
		var r := Run.place(cur, 0, cell)
		if not r.ok:
			return r
		cur = r.state
	return _do_recalc(cur, log)


static func _bad(msg: String) -> Dictionary:
	return {"ok": false, "error": msg, "state": null, "note": "", "action": {}}


## JSON 数字 → 非负整数；非整数 / 缺失返回 -1。
static func _int_of(v) -> int:
	if typeof(v) == TYPE_INT:
		return v
	if typeof(v) == TYPE_FLOAT and v == floorf(v) and absf(v) < 1e9:
		return int(v)
	return -1


# ---------------- 贪心建议（greedy_hint） ----------------

## 回合开始 / 进商店时算一次贪心计划，按动作序列给出；对端照做一步就弹掉一步，偏离则本回合不再给。
func _hint(s: RunState) -> Dictionary:
	if not hint_enabled:
		return {}
	var k := _key(s)
	if k != _plan_key:
		_plan_key = k
		_plan = _make_plan(s)
	if _plan.is_empty():
		return {}
	return {"actions": _plan.duplicate(true)}


func _make_plan(s: RunState) -> Array:
	if s.phase == RunState.Phase.PLAY:
		if not s.turn_placements.is_empty():
			return []
		var uids: Array = []
		for c in s.hand:
			uids.append(int(c["uid"]))
		var out: Array = []
		for p in _greedy.decide_turn(s):
			var hi := uids.find(int(p.get("uid", -1)))
			if hi < 0:
				hi = int(p.get("hand_index", 0))
			out.append({"action": "place", "card": hi, "cell": ExternalView.cell_name(int(p["cell"]))})
			if hi < uids.size():
				uids.remove_at(hi)
		out.append({"action": "recalc"})
		return out
	if s.phase == RunState.Phase.SHOP:
		return _shop_plan(s)
	return []


func _shop_plan(s: RunState) -> Array:
	if int(s.shop.get("card_taken", -1)) >= 0 or String(s.shop.get("macro_taken", "")) != "":
		return []
	var d := _greedy.decide_shop(s)
	var out: Array = []
	if int(d.get("card_index", -1)) >= 0:
		out.append({"action": "shop_pick_card", "idx": int(d["card_index"])})
	var mi := (s.shop.get("macros", []) as Array).find(String(d.get("macro_id", "")))
	if mi >= 0:
		out.append({"action": "shop_pick_macro", "idx": mi})
	var du := int(d.get("delete_uid", -1))
	var owned := owned_cards(s)
	for k in owned.size():
		if du >= 0 and int(owned[k]["uid"]) == du:
			out.append({"action": "shop_delete", "deck_idx": k})
	out.append({"action": "shop_next"})
	return out


func _advance_plan(a: Dictionary) -> void:
	if _plan.is_empty():
		return
	if _same(_plan[0], a):
		_plan.pop_front()
	else:
		_plan = []


static func _same(p: Dictionary, a: Dictionary) -> bool:
	if String(p.get("action", "")) != String(a.get("action", "")):
		return false
	for f in ["card", "idx", "deck_idx"]:
		if p.has(f) and _int_of(a.get(f)) != int(p[f]):
			return false
	if p.has("cell") and ExternalView.parse_cell(a.get("cell")) != ExternalView.parse_cell(p["cell"]):
		return false
	return true
