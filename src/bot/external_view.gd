class_name ExternalView
extends RefCounted
## 外部 bot 协议的「状态视图」：把 RunState 序列化成发给外部决策方的 Dictionary（英文文本，数字四舍五入）。
## 只读 Run 的公开查询与 RunState 的公开字段，不改状态。协议说明见 docs/dev/llm_bot.md。
##
## 信息口径对齐真人界面：格值 = 当前表格的求值结果（真人悬停格子能看到「当前值」）；
## susp_preview = 「按回车后将到」的嫌疑（真人嫌疑条一直显示）；本次利润合计不直接给（真人要按回车才揭晓）。

const LANG := "en"
const COL_LETTERS := "ABCDE"
const ROLE_HELP := {
	"source": "constant income, references nothing",
	"mul": "multiplies the referenced cell",
	"add": "adds a constant to the referenced cell",
	"agg": "aggregates a range to the left / above",
	"cond": "conditional on referenced cell(s)",
	"link": "combines several referenced cells",
	"fake": "COOKED: big output, adds suspicion every recalc while on the sheet",
	"clean": "CLEAN: lowers suspicion every recalc while on the sheet",
}


## 格下标 0~19 → "A1"~"E4"（列字母 + 行号，阅读顺序 A1 B1 … E1 A2 …）。
static func cell_name(i: int) -> String:
	return "%s%d" % [COL_LETTERS[Evaluator.col_of(i)], Evaluator.row_of(i) + 1]


## "B2" / "b2" → 下标；整数 0~19 原样接受；非法返回 -1。
static func parse_cell(v) -> int:
	if typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and v == floorf(v)):
		var n := int(v)
		return n if n >= 0 and n < Evaluator.N else -1
	if typeof(v) != TYPE_STRING:
		return -1
	var t := String(v).strip_edges().to_upper()
	if t.length() != 2:
		return -1
	var c := COL_LETTERS.find(t[0])
	if c < 0 or not t[1].is_valid_int():
		return -1
	var r := t[1].to_int() - 1
	if r < 0 or r >= Evaluator.ROWS:
		return -1
	return r * Evaluator.COLS + c


## 数字四舍五入：|x| ≥ 100 取整，否则保留 2 位小数；整数值输出为 int。
static func rnd(x: float):
	if is_nan(x) or is_inf(x):
		return 0
	if absf(x) >= 100.0 or x == floorf(x):
		return int(roundf(x)) if absf(x) < 9.0e15 else x
	return snappedf(x, 0.01)


static func card_info(db: CardDB, ci: int) -> Dictionary:
	return {"id": db.id_of(ci), "name": db.name(ci, LANG), "role": BotBase.ROLE_NAMES[db.role(ci)],
		"formula": FormulaText.render(db, ci, LANG), "susp": db.susp(ci)}


## 完整状态行（type = state）。hint：贪心建议（{} = 不带）；last：上一个动作的结果说明；
## evidence：BotExternal 模拟的证据列表（碎纸机用）。道具关时 items = {enabled:false}，legal 里没有道具动作。
static func state(s: RunState, items_enabled: bool, hint: Dictionary, last: String, evidence: Array = []) -> Dictionary:
	var rules := Run.rules_for(s)
	var d := _season_part(s, rules)
	d["phase"] = "shop" if s.phase == RunState.Phase.SHOP else "play"
	d["hand"] = _hand(s, rules)
	d["board"] = _board(s, rules)
	d["placed_this_turn"] = s.turn_placements.size()
	d["shop"] = _shop(s) if s.phase == RunState.Phase.SHOP else null
	d["legal"] = Array(legal(s, rules) + ExternalItems.legal(s, items_enabled, evidence))
	if not hint.is_empty():
		d["greedy_hint"] = hint
	d["last"] = last
	d["items_enabled"] = items_enabled
	d["items"] = ExternalItems.view(s, items_enabled, evidence)
	return d


## 静态参考（type = reference）：全部牌 / 宏 / 审计规则 / 道具的说明。每个进程开头发一次，
## 对端把它放进固定的第二条消息（逐字不变，命中提示缓存），state 里就只需要 id。
static func reference_info(data: GameData) -> Dictionary:
	var db: CardDB = data.cards
	var cards: Array = []
	for ci in db.count():
		var d := card_info(db, ci)
		d["rarity"] = db.rarity_letter(ci)
		d["help"] = ROLE_HELP.get(d["role"], "")
		cards.append(d)
	var macros: Array = []
	for m in data.macro_ids:
		macros.append({"id": m, "name": data.macro_name(m, LANG), "desc": data.macro_desc(m, LANG)})
	var audits: Array = []
	for a in data.audit_ids:
		audits.append({"id": a, "name": data.audit_name(a, LANG), "desc": data.audit_desc(a, LANG)})
	var items: Array = []
	var it := Items.shared()
	for id in it.ids:
		items.append({"id": id, "name": it.item_name(id, LANG), "desc": it.desc(id, LANG), "arg": RunItems.arg_kind(id)})
	return {"type": "reference", "cards": cards, "macros": macros, "audits": audits, "items": items}


static func _season_part(s: RunState, rules: RuleSet) -> Dictionary:
	var macros: Array = []
	for m in s.macros:
		macros.append({"id": m, "name": s.data.macro_name(m, LANG), "desc": s.data.macro_desc(m, LANG)})
	return {"type": "state", "seed": s.seed, "season_idx": s.season_idx,
		"season_name": s.data.season_name(s.season_idx, LANG), "seasons_total": s.data.season_count(),
		"is_audit": s.data.is_audit_season(s.season_idx), "turn": s.turn, "quota": Run.quota(s),
		"season_profit": rnd(s.season_profit), "last_tick": rnd(s.last_tick), "suspicion": s.suspicion,
		"threshold": rules.susp_threshold, "susp_preview": Run.suspicion_preview(s),
		"recalcs_left": rules.recalcs_per_season - s.recalcs_used, "recalcs_per_season": rules.recalcs_per_season,
		"last_recalc_mul": rules.tick_mul_last, "place_min": rules.place_min, "place_max": rules.place_max,
		"audit_rule": {"id": s.audit_rule, "name": s.data.audit_name(s.audit_rule, LANG),
			"desc": s.data.audit_desc(s.audit_rule, LANG)},
		"macros": macros, "deck_n": s.deck.size(), "discard_n": s.discard.size()}


static func _hand(s: RunState, rules: RuleSet) -> Array:
	var db: CardDB = s.data.cards
	var out: Array = []
	for k in s.hand.size():
		var ci := int(s.hand[k]["card"])
		var d := card_info(db, ci)
		d["idx"] = k
		d["help"] = ROLE_HELP.get(d["role"], "")
		d["out_cells"] = out_cells(s, rules, ci)
		out.append(d)
	return out


## 决策帮助（不是建议）：这张牌放在哪些空格时它自己有非零产出（引用的左 / 上格有值；来源牌处处有）。
## 只算本回合能放的空格（放满 place_max 后为空）；按阅读顺序。
static func out_cells(s: RunState, rules: RuleSet, ci: int) -> Array:
	var out: Array = []
	if s.phase != RunState.Phase.PLAY or s.turn_placements.size() >= rules.place_max:
		return out
	var db: CardDB = s.data.cards
	var vals := PackedFloat64Array()
	vals.resize(Evaluator.N)
	var hs := PackedByteArray()
	hs.resize(Evaluator.N)
	for i in Evaluator.N:
		if s.board[i] >= 0:
			continue
		var b := s.board.duplicate()
		b[i] = ci
		Evaluator.evaluate(b, db, rules, vals, hs)
		if hs[i] != 0 and vals[i] != 0.0:
			out.append(cell_name(i))
	return out


static func _board(s: RunState, rules: RuleSet) -> Array:
	var db: CardDB = s.data.cards
	var vals := PackedFloat64Array()
	vals.resize(Evaluator.N)
	var hs := PackedByteArray()
	hs.resize(Evaluator.N)
	Evaluator.evaluate(s.board, db, rules, vals, hs)
	var out: Array = []
	var room := s.phase == RunState.Phase.PLAY and s.turn_placements.size() < rules.place_max
	for i in Evaluator.N:
		var e := {"cell": cell_name(i), "card": null,
			"can_place": s.phase == RunState.Phase.PLAY and (room or s.placed_this_turn(i))}
		var ci: int = s.board[i]
		if ci >= 0:
			e["card"] = db.id_of(ci)
			e["name"] = db.name(ci, LANG)
			e["formula"] = FormulaText.render(db, ci, LANG)
			e["value"] = rnd(vals[i]) if hs[i] != 0 else null
			e["turn_placed"] = s.board_turn[i]
			e["phantom"] = s.board_phantom[i] != 0
			e["this_turn"] = s.placed_this_turn(i)
		out.append(e)
	return out


static func _shop(s: RunState) -> Dictionary:
	var db: CardDB = s.data.cards
	var cards: Array = []
	var offered: Array = s.shop.get("cards", [])
	for k in offered.size():
		var d := card_info(db, int(offered[k]))
		d["idx"] = k
		d["rarity"] = db.rarity_letter(int(offered[k]))
		cards.append(d)
	var macros: Array = []
	var mo: Array = s.shop.get("macros", [])
	for k in mo.size():
		var id := String(mo[k])
		macros.append({"idx": k, "id": id, "name": s.data.macro_name(id, LANG), "desc": s.data.macro_desc(id, LANG)})
	var deck: Array = []
	var owned := BotBase.owned_cards(s)
	for k in owned.size():
		var ci: int = owned[k]["card"]
		deck.append({"deck_idx": k, "id": db.id_of(ci), "name": db.name(ci, LANG)})
	return {"cards": cards, "macros": macros, "deck": deck, "card_taken": int(s.shop.get("card_taken", -1)),
		"macro_taken": String(s.shop.get("macro_taken", "")), "deleted": int(s.shop.get("deleted_uid", -1)) >= 0,
		"can_delete": Run.can_delete(s)}


## 当前合法的动作名（粗判：参数仍可能非法，以 Run 命令的结果为准）。
static func legal(s: RunState, rules: RuleSet) -> PackedStringArray:
	var out := PackedStringArray()
	if s.phase == RunState.Phase.PLAY:
		var placed := s.turn_placements.size()
		if not s.hand.is_empty() and (placed < rules.place_max or placed > 0):
			out.append("place")
		if placed > 0:
			out.append("take_back")
		if placed >= rules.place_min:
			out.append("recalc")
	elif s.phase == RunState.Phase.SHOP:
		if not (s.shop.get("cards", []) as Array).is_empty():
			out.append("shop_pick_card")
		if not (s.shop.get("macros", []) as Array).is_empty():
			out.append("shop_pick_macro")
		if Run.can_delete(s):
			out.append("shop_delete")
		out.append("shop_next")
	return out
