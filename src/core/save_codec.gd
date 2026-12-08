class_name SaveCodec
extends RefCounted
## 存档编解码（纯逻辑层，不碰文件 / UI）：RunState ⇄ 只含 JSON 原生类型的 Dictionary ⇄ JSON 文本。
##
## 格式（VERSION 1）：顶层 {"v": 1, <RunState 属性名>: 值, ...}，字段名与 RunState 一一对应，data 不存。
## - Packed 数组存成 Array；enum（phase）存 int。
## - 所有牌引用一律存牌 id 字符串（不存 CardDB 下标）：牌实例 {"uid", "card": id}、board（空格 ""）、
##   turn_placements.card / cov.card、shop.cards、shop.deleted_card（未删 ""）。读入时按 id 反查下标。
## - cards_fp：牌表指纹 = 按牌表顺序拼接每张牌「id:role:susp」后的 sha256。读入时与当前牌表不一致即拒绝
##   （「牌表已变化」）：牌表增删 / 改顺序 / 改角色或嫌疑值时旧档读不进来，而不是静默错位或带着旧平衡继续。
## - float 字段：若该值经 JSON 文本往返后逐位不变，就存 JSON 数字（整数值、0.5 之类都满足，便于人读）；
##   否则存字符串 "f64:" + 16 位大端十六进制（IEEE-754 位模式）。原因：Godot 4.7.2 的 JSON / String.to_float
##   解析不是正确舍入的（实测随机 double 用 17 位有效数字写出再读回约 19% 末位不同），而 RunState.hash()
##   与后续计算都要求逐位一致。
## - int 字段：JSON 读回后是 float，按字段 int() 回来；只接受有限、整数值、|x| ≤ 2^53 的数。
## - M6 新增 card_pool / macro_pool（解锁池）与 stats.max_susp_ratio：M6 之前的存档没有这几个键，
##   decode 时按「全部可用 / 0.0」补齐（那时的局本来就是全开的），所以 VERSION 不变。
## - audit_rules（各年审计规则，开局抽好）：之前的存档没有，按「第 1 年时 = [audit_rule]，否则 []」补齐，
##   缺的年份由 Run 在年初补抽（与旧版 RNG 顺序一致），所以 VERSION 也不变。
## - story_fired（本局已显示的剧情事件 id）：之前的存档没有，按 [] 补齐；end_reason 新增 "hand_over"。VERSION 不变。
## - pending_difficulty（下一季起生效的难度，"" = 没有）：之前的存档没有，按 "" 补齐，VERSION 不变。
## - items / item_flags（道具系统，2026-10-17）：之前的存档没有，按 [] / RunState.ITEM_FLAGS_DEFAULT 补齐，VERSION 不变。
##   印章本季把 audit_rule 置空（暂存在 item_flags.suppressed_rule），一致性检查认这一季的空规则。
## - stats.arch（按机制归因的累计利润，7 个 float，2026-10-17）：之前的存档没有，按全 0 补齐，VERSION 不变。
##   pending_difficulty (difficulty from next season on): older saves lack it and get "", VERSION unchanged.
##
## decode 不信任输入：版本、字段齐全（不多不少）、类型、取值范围、数组长度、牌 id / 宏 id / 审计规则 id、牌表指纹、
## uid 唯一、各字段之间的一致性都检查；任何一处不合法返回 null，原因写进 last_error（只记第一处）。
## decode 不 push_error / push_warning，由调用方决定怎么提示。

const VERSION := 1
const N := RunState.N
const F64_PREFIX := "f64:"
const MAX_SAFE_INT := 9007199254740992   # 2^53
const MAX_I32 := 2147483647
const MASK32 := 0xFFFFFFFF
const END_REASONS := ["", "win", "suspicion", "quota", "error", "hand_over"]

## 各层字典的键集合（顺序即 RunState / Run 里建字典的插入顺序：RunState.hash() 对字典键顺序敏感，
## decode 一律按这个顺序新建字典）。
const TOP_KEYS := ["v", "cards_fp", "seed", "rng_state", "difficulty", "params", "season_idx", "turn", "recalcs_used",
	"season_profit", "suspicion", "phase", "won", "end_reason", "deck", "discard", "hand", "board",
	"board_uid", "board_turn", "board_phantom", "values", "has", "revealed", "last_tick", "macros",
	"audit_rule", "audit_rules", "shop", "turn_placements", "stats", "next_uid", "card_pool", "macro_pool",
	"pending_difficulty", "story_fired", "board_ticks", "last_rating", "items", "item_flags"]
const CARD_KEYS := ["uid", "card"]
const PLACEMENT_KEYS := ["card", "cell", "covered", "uid", "src_uid", "cov"]
const COV_KEYS := ["uid", "card", "turn", "phantom", "discarded", "ticks"]
const SHOP_KEYS := ["cards", "card_taken", "macros", "macro_taken", "deleted_uid", "deleted_card"]
const STATS_KEYS := ["total_profit", "max_cell", "fakes_placed", "max_susp_ratio", "arch"]
const HEX := "0123456789abcdefABCDEF"

## 最近一次 decode / from_json 失败的原因；成功时为 ""。
static var last_error: String = ""


# ======================== 对外接口 ========================

## s.data 必须已设置（牌 id 与指纹都从它来）。
static func encode(s: RunState) -> Dictionary:
	var db: CardDB = s.data.cards
	return {
		"v": VERSION,
		"cards_fp": cards_fingerprint(db),
		"seed": s.seed,
		"rng_state": s.rng_state,
		"difficulty": s.difficulty,
		"params": _encode_params(s.params),
		"season_idx": s.season_idx,
		"turn": s.turn,
		"recalcs_used": s.recalcs_used,
		"season_profit": _encode_float(s.season_profit),
		"suspicion": s.suspicion,
		"phase": s.phase,
		"won": s.won,
		"end_reason": s.end_reason,
		"deck": _encode_pile(s.deck, db),
		"discard": _encode_pile(s.discard, db),
		"hand": _encode_pile(s.hand, db),
		"board": _encode_board(s.board, db),
		"board_uid": Array(s.board_uid),
		"board_turn": Array(s.board_turn),
		"board_phantom": Array(s.board_phantom),
		"values": _encode_floats(s.values),
		"has": Array(s.has),
		"revealed": s.revealed,
		"last_tick": _encode_float(s.last_tick),
		"macros": Array(s.macros),
		"audit_rule": s.audit_rule,
		"audit_rules": Array(s.audit_rules),
		"shop": _encode_shop(s.shop, db),
		"turn_placements": _encode_placements(s.turn_placements, db),
		"stats": _encode_stats(s.stats),
		"next_uid": s.next_uid,
		"card_pool": Array(s.card_pool),
		"macro_pool": Array(s.macro_pool),
		"pending_difficulty": s.pending_difficulty,
		"story_fired": Array(s.story_fired),
		"board_ticks": Array(s.board_ticks),
		"last_rating": _encode_float(s.last_rating),
		"items": Array(s.items),
		"item_flags": s.item_flags.duplicate(true),
	}


## 失败返回 null，原因见 last_error。
static func decode(d: Dictionary, data: GameData) -> RunState:
	last_error = ""
	if data == null or data.cards == null:
		return _fail("GameData 未加载")
	var r := _Reader.new(data)
	if not d.has("v"):
		return _fail("缺字段 v（不是存档？）")
	var v := r.as_int(d["v"], "v", 0, MAX_I32)
	if r.err != "":
		return _fail(r.err)
	if v != VERSION:
		return _fail("存档版本 %d 不支持（当前 %d）" % [v, VERSION])
	var legacy_rules := not d.has("audit_rules")
	d = _upgrade_m6(d)
	r.keys_exact(d, TOP_KEYS, "存档")
	if r.err != "":
		return _fail(r.err)
	var fp := r.as_str(d["cards_fp"], "cards_fp")
	if r.err != "":
		return _fail(r.err)
	var cur := cards_fingerprint(data.cards)
	if fp != cur:
		return _fail("牌表已变化：存档牌表指纹 %s…，当前 %s…（牌增删 / 改顺序 / 改角色或嫌疑值后旧档不可读）"
			% [fp.left(12), cur.left(12)])
	var s := _decode_fields(r, d, data)
	if r.err != "":
		return _fail(r.err)
	if legacy_rules and s.audit_rule != "" and data.year_of(s.season_idx) == 0:
		s.audit_rules = PackedStringArray([s.audit_rule])
	var why := _check_consistency(s)
	if why != "":
		return _fail(why)
	return s


static func to_json(s: RunState) -> String:
	return JSON.stringify(encode(s), "", false, true)


## 失败返回 null，原因见 last_error。
static func from_json(text: String, data: GameData) -> RunState:
	last_error = ""
	var j := JSON.new()
	if j.parse(text) != OK:
		return _fail("JSON 解析失败，第 %d 行：%s" % [j.get_error_line(), j.get_error_message()])
	if typeof(j.data) != TYPE_DICTIONARY:
		return _fail("存档根节点必须是对象")
	return decode(j.data, data)


## 牌表指纹：按牌表顺序拼接「id:role:susp」（分号分隔）后的 sha256 十六进制串。
static func cards_fingerprint(db: CardDB) -> String:
	var parts := PackedStringArray()
	for i in db.count():
		parts.append("%s:%d:%d" % [db.id_of(i), db.role(i), db.susp(i)])
	return ";".join(parts).sha256_text()


# ======================== encode 细节 ========================

## 牌下标 → id；-1（空）→ ""。
static func _card_id(db: CardDB, card: int) -> String:
	return "" if card < 0 else db.id_of(card)


static func _encode_card(c: Dictionary, db: CardDB) -> Dictionary:
	return {"uid": int(c["uid"]), "card": _card_id(db, int(c["card"]))}


static func _encode_pile(pile: Array, db: CardDB) -> Array:
	var out: Array = []
	for c in pile:
		out.append(_encode_card(c, db))
	return out


static func _encode_board(board: PackedInt32Array, db: CardDB) -> Array:
	var out: Array = []
	for c in board:
		out.append(_card_id(db, c))
	return out


static func _encode_params(p: Dictionary) -> Dictionary:
	var out := {}
	for k in p:
		var v = p[k]
		out[str(k)] = _encode_float(v) if typeof(v) == TYPE_FLOAT else v
	return out


static func _encode_shop(shop: Dictionary, db: CardDB) -> Dictionary:
	if shop.is_empty():
		return {}
	var cards: Array = []
	for c in shop["cards"]:
		cards.append(_card_id(db, int(c)))
	var macros: Array = []
	for m in shop["macros"]:
		macros.append(String(m))
	return {"cards": cards, "card_taken": int(shop["card_taken"]), "macros": macros,
		"macro_taken": String(shop["macro_taken"]), "deleted_uid": int(shop["deleted_uid"]),
		"deleted_card": _card_id(db, int(shop["deleted_card"]))}


static func _encode_placements(tps: Array, db: CardDB) -> Array:
	var out: Array = []
	for e in tps:
		var cov: Dictionary = e["cov"]
		var cov_out := {}
		if not cov.is_empty():
			cov_out = {"uid": int(cov["uid"]), "card": _card_id(db, int(cov["card"])), "turn": int(cov["turn"]),
				"phantom": bool(cov["phantom"]), "discarded": bool(cov["discarded"]), "ticks": int(cov.get("ticks", 0))}
		out.append({"card": _card_id(db, int(e["card"])), "cell": int(e["cell"]), "covered": bool(e["covered"]),
			"uid": int(e["uid"]), "src_uid": int(e["src_uid"]), "cov": cov_out})
	return out


static func _encode_stats(st: Dictionary) -> Dictionary:
	return {"total_profit": _encode_float(float(st["total_profit"])),
		"max_cell": _encode_float(float(st["max_cell"])),
		"fakes_placed": int(st["fakes_placed"]),
		"max_susp_ratio": _encode_float(float(st["max_susp_ratio"])),
		"arch": _encode_floats(PackedFloat64Array(st.get("arch", [])))}


static func _encode_floats(a: PackedFloat64Array) -> Array:
	var out: Array = []
	for x in a:
		out.append(_encode_float(x))
	return out


## JSON 文本往返逐位不变就存数字，否则存 "f64:<16 位十六进制>"。
static func _encode_float(x: float):
	if is_finite(x):
		var back = JSON.parse_string(JSON.stringify(x, "", false, true))
		if typeof(back) == TYPE_FLOAT and _bits_hex(back) == _bits_hex(x):
			return x
	return F64_PREFIX + _bits_hex(x)


## double 的 IEEE-754 位模式，大端十六进制（符号与指数在前，便于人读）。
static func _bits_hex(x: float) -> String:
	var b := PackedByteArray()
	b.resize(8)
	b.encode_double(0, x)
	b.reverse()
	return b.hex_encode()


# ======================== decode 细节 ========================

static func _fail(msg: String) -> RunState:
	last_error = msg
	return null


## 旧存档补齐新键（浅拷贝，不改入参）：card_pool / macro_pool = []（全开），stats.max_susp_ratio = 0，audit_rules = []，
## pending_difficulty = ""。
static func _upgrade_m6(d: Dictionary) -> Dictionary:
	var o := d.duplicate()
	if not o.has("card_pool"):
		o["card_pool"] = []
	if not o.has("macro_pool"):
		o["macro_pool"] = []
	if not o.has("audit_rules"):
		o["audit_rules"] = []   # 真正的补齐在 decode 里（要看季号）
	if not o.has("pending_difficulty"):
		o["pending_difficulty"] = ""
	if not o.has("story_fired"):
		o["story_fired"] = []
	if not o.has("board_ticks"):   # 2026-10-17 规则扩展：重算次数 / 评级（旧档牌表指纹也会不符，这里只防缺键）
		var z: Array = []
		z.resize(N)
		z.fill(0)
		o["board_ticks"] = z
	if not o.has("last_rating"):
		o["last_rating"] = 0.0
	if not o.has("items"):   # 2026-10-17 道具系统：之前的存档没有道具 / items added later
		o["items"] = []
	if not o.has("item_flags"):
		o["item_flags"] = RunState.ITEM_FLAGS_DEFAULT.duplicate()
	var st = o.get("stats")
	if st is Dictionary and not ((st as Dictionary).has("max_susp_ratio") and (st as Dictionary).has("arch")):
		var st2: Dictionary = (st as Dictionary).duplicate()
		if not st2.has("max_susp_ratio"):
			st2["max_susp_ratio"] = 0.0
		if not st2.has("arch"):   # 2026-10-17 流派归因：旧档按全 0 补
			st2["arch"] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
		o["stats"] = st2
	return o


## 逐字段读（类型 / 范围）。出错只在 r.err 记第一处，返回的状态此时不可用。
static func _decode_fields(r: _Reader, d: Dictionary, data: GameData) -> RunState:
	var s := RunState.new()
	s.data = data
	s.seed = r.as_int(d["seed"], "seed", -MAX_SAFE_INT, MAX_SAFE_INT)
	s.rng_state = r.as_int(d["rng_state"], "rng_state", 0, MASK32)
	s.difficulty = r.as_str(d["difficulty"], "difficulty")
	if r.err == "" and not data.difficulty.has(s.difficulty):
		r.fail("未知难度 %s" % s.difficulty)
	s.params = _decode_params(r, d["params"])
	s.season_idx = r.as_int(d["season_idx"], "season_idx", 0, data.season_count() - 1)
	s.turn = r.as_int(d["turn"], "turn", 0, MAX_I32)
	s.recalcs_used = r.as_int(d["recalcs_used"], "recalcs_used", 0, MAX_I32)
	s.season_profit = r.as_float(d["season_profit"], "season_profit")
	s.suspicion = r.as_int(d["suspicion"], "suspicion", 0, MAX_I32)
	s.phase = r.as_int(d["phase"], "phase", RunState.Phase.PLAY, RunState.Phase.END)
	s.won = r.as_bool(d["won"], "won")
	s.end_reason = r.as_str(d["end_reason"], "end_reason")
	if r.err == "" and not END_REASONS.has(s.end_reason):
		r.fail("end_reason 非法：%s" % s.end_reason)
	s.deck = _decode_pile(r, d["deck"], "deck")
	s.discard = _decode_pile(r, d["discard"], "discard")
	s.hand = _decode_pile(r, d["hand"], "hand")
	s.board = r.card_packed(d["board"], "board")
	s.board_uid = r.int_packed(d["board_uid"], "board_uid", -1, MAX_I32)
	s.board_turn = r.int_packed(d["board_turn"], "board_turn", -1, MAX_I32)
	s.board_phantom = r.byte_packed(d["board_phantom"], "board_phantom")
	s.values = r.float_packed(d["values"], "values")
	s.has = r.byte_packed(d["has"], "has")
	s.revealed = r.as_bool(d["revealed"], "revealed")
	s.last_tick = r.as_float(d["last_tick"], "last_tick")
	s.macros = PackedStringArray(r.id_list(d["macros"], "macros", data.macro_ids))
	s.audit_rule = r.as_str(d["audit_rule"], "audit_rule")
	if r.err == "" and s.audit_rule != "" and not data.audit_ids.has(s.audit_rule):
		r.fail("未知审计规则 %s" % s.audit_rule)
	s.audit_rules = PackedStringArray(r.id_list(d["audit_rules"], "audit_rules", data.audit_ids))
	s.shop = _decode_shop(r, d["shop"])
	s.turn_placements = _decode_placements(r, d["turn_placements"])
	s.stats = _decode_stats(r, d["stats"])
	s.next_uid = r.as_int(d["next_uid"], "next_uid", 1, MAX_I32)
	s.card_pool = PackedStringArray(r.id_list(d["card_pool"], "card_pool", data.cards.ids))
	s.macro_pool = PackedStringArray(r.id_list(d["macro_pool"], "macro_pool", data.macro_ids))
	s.pending_difficulty = r.as_str(d["pending_difficulty"], "pending_difficulty")
	if r.err == "" and s.pending_difficulty != "" and not data.difficulty.has(s.pending_difficulty):
		r.fail("未知难度 %s（pending_difficulty）" % s.pending_difficulty)
	s.story_fired = _decode_ids(r, d["story_fired"])
	s.board_ticks = r.int_packed(d["board_ticks"], "board_ticks", 0, MAX_I32)
	s.last_rating = r.as_float(d["last_rating"], "last_rating")
	s.items = PackedStringArray(r.id_list(d["items"], "items", Items.shared().ids))
	if r.err == "" and s.items.size() > RunItems.DRAWER_CAP:
		r.fail("items 超过抽屉容量 %d" % RunItems.DRAWER_CAP)
	s.item_flags = _decode_item_flags(r, d["item_flags"])
	return s


## 道具记账：键与 RunState.ITEM_FLAGS_DEFAULT 完全相同，按它的顺序新建（hash 对键顺序敏感），类型逐个对上。
## Item flags: exactly the default keys, rebuilt in default order, each with the default's type.
static func _decode_item_flags(r: _Reader, v) -> Dictionary:
	var d := r.as_dict(v, "item_flags")
	var out: Dictionary = RunState.ITEM_FLAGS_DEFAULT.duplicate()
	if not r.keys_exact(d, out.keys(), "item_flags"):
		return out
	for k in out:
		var path := "item_flags." + String(k)
		match typeof(out[k]):
			TYPE_INT:
				out[k] = r.as_int(d[k], path, -1, MAX_I32)
			TYPE_BOOL:
				out[k] = r.as_bool(d[k], path)
			_:
				out[k] = r.as_str(d[k], path)
	var rule := String(out["suppressed_rule"])
	if r.err == "" and rule != "" and not r.data.audit_ids.has(rule):
		r.fail("item_flags.suppressed_rule 未知审计规则 %s" % rule)
	return out


## 剧情事件 id 列表：字符串数组（id 是否存在不查，剧情数据改名后旧 id 只是失效）；去重保序。
static func _decode_ids(r: _Reader, v) -> PackedStringArray:
	var out := PackedStringArray()
	for x in r.as_arr(v, "story_fired"):
		if not (x is String):
			r.fail("story_fired 须是字符串数组")
			return PackedStringArray()
		if not out.has(x):
			out.append(x)
	return out


static func _decode_card(r: _Reader, v, path: String) -> Dictionary:
	var c := r.as_dict(v, path)
	if not r.keys_exact(c, CARD_KEYS, path):
		return {}
	return {"uid": r.as_int(c["uid"], path + ".uid", 1, MAX_I32),
		"card": r.card_index(c["card"], path + ".card")}


static func _decode_pile(r: _Reader, v, path: String) -> Array:
	var out: Array = []
	var a := r.as_arr(v, path)
	for k in a.size():
		out.append(_decode_card(r, a[k], "%s[%d]" % [path, k]))
	return out


## params：键必须都是 Params 认识的，值再交给 Params.parse_text 统一校验并按 DEFAULTS 顺序补全。
static func _decode_params(r: _Reader, v) -> Dictionary:
	var src := r.as_dict(v, "params")
	if r.err != "":
		return {}
	var plain := {}
	for k in src:
		if not Params.known(k):
			r.fail("params 含未知键 %s" % str(k))
			return {}
		var x = src[k]
		plain[k] = r.as_float(x, "params." + str(k)) if typeof(x) == TYPE_STRING \
			and String(x).begins_with(F64_PREFIX) else x
	var errs := PackedStringArray()
	var p := Params.parse_text(JSON.stringify(plain, "", false, true), errs)
	if not errs.is_empty():
		r.fail("params 不合法：" + "；".join(errs))
		return {}
	# float 参数可能被 JSON 文本往返改了末位：以 plain 里精确的值为准
	for k in plain:
		if p.has(k) and typeof(p[k]) == TYPE_FLOAT:   # 可选键等于默认值时 p 里没有 / optional keys may be absent
			p[k] = float(plain[k])
	return p


static func _decode_shop(r: _Reader, v) -> Dictionary:
	var d := r.as_dict(v, "shop")
	if r.err != "" or d.is_empty():
		return {}
	if not r.keys_exact(d, SHOP_KEYS, "shop"):
		return {}
	var cards: Array = []
	var ca := r.as_arr(d["cards"], "shop.cards")
	for k in ca.size():
		cards.append(r.card_index(ca[k], "shop.cards[%d]" % k))
	var macros: Array = r.id_list(d["macros"], "shop.macros", r.data.macro_ids)
	var out := {"cards": cards,
		"card_taken": r.as_int(d["card_taken"], "shop.card_taken", -1, cards.size() - 1),
		"macros": macros,
		"macro_taken": r.as_str(d["macro_taken"], "shop.macro_taken"),
		"deleted_uid": r.as_int(d["deleted_uid"], "shop.deleted_uid", -1, MAX_I32),
		"deleted_card": r.card_or_empty(d["deleted_card"], "shop.deleted_card")}
	if r.err == "" and out["macro_taken"] != "" and not macros.has(out["macro_taken"]):
		r.fail("shop.macro_taken 不在本次商店的宏里：%s" % out["macro_taken"])
	if r.err == "" and (int(out["deleted_uid"]) < 0) != (int(out["deleted_card"]) < 0):
		r.fail("shop.deleted_uid 与 deleted_card 必须同时为 -1 或同时有效")
	return out


static func _decode_placements(r: _Reader, v) -> Array:
	var out: Array = []
	var a := r.as_arr(v, "turn_placements")
	for k in a.size():
		var path := "turn_placements[%d]" % k
		var e := r.as_dict(a[k], path)
		if not r.keys_exact(e, PLACEMENT_KEYS, path):
			return out
		out.append({"card": r.card_index(e["card"], path + ".card"),
			"cell": r.as_int(e["cell"], path + ".cell", 0, N - 1),
			"covered": r.as_bool(e["covered"], path + ".covered"),
			"uid": r.as_int(e["uid"], path + ".uid", 1, MAX_I32),
			"src_uid": r.as_int(e["src_uid"], path + ".src_uid", -1, MAX_I32),
			"cov": _decode_cov(r, e["cov"], path + ".cov")})
	return out


static func _decode_cov(r: _Reader, v, path: String) -> Dictionary:
	var c := r.as_dict(v, path)
	if r.err != "" or c.is_empty():
		return {}
	if not c.has("ticks"):
		c = c.duplicate()
		c["ticks"] = 0
	if not r.keys_exact(c, COV_KEYS, path):
		return {}
	return {"uid": r.as_int(c["uid"], path + ".uid", 1, MAX_I32),
		"card": r.card_index(c["card"], path + ".card"),
		"turn": r.as_int(c["turn"], path + ".turn", -1, MAX_I32),
		"phantom": r.as_bool(c["phantom"], path + ".phantom"),
		"discarded": r.as_bool(c["discarded"], path + ".discarded"),
		"ticks": r.as_int(c["ticks"], path + ".ticks", 0, MAX_I32)}


static func _decode_stats(r: _Reader, v) -> Dictionary:
	var d := r.as_dict(v, "stats")
	if not r.keys_exact(d, STATS_KEYS, "stats"):
		return {}
	return {"total_profit": r.as_float(d["total_profit"], "stats.total_profit"),
		"max_cell": r.as_float(d["max_cell"], "stats.max_cell"),
		"fakes_placed": r.as_int(d["fakes_placed"], "stats.fakes_placed", -MAX_I32, MAX_I32),
		"max_susp_ratio": r.as_float(d["max_susp_ratio"], "stats.max_susp_ratio"),
		"arch": _decode_arch(r, d["arch"])}


## stats.arch：恰好 Archetype.COUNT 个 float。
static func _decode_arch(r: _Reader, v) -> Array:
	var a := r.as_arr(v, "stats.arch")
	var out: Array = []
	if r.err == "" and a.size() != Archetype.COUNT:
		r.fail("stats.arch 长度必须为 %d" % Archetype.COUNT)
		return out
	for k in a.size():
		out.append(r.as_float(a[k], "stats.arch[%d]" % k))
	return out


# ======================== 一致性 ========================

## 字段之间的约束（逐字段类型 / 范围已在读取时查过）。返回 "" 表示通过。
static func _check_consistency(s: RunState) -> String:
	if s.won != (s.end_reason == "win"):
		return "won 与 end_reason 不一致"
	if (s.phase == RunState.Phase.END) != (s.end_reason != ""):
		return "phase 与 end_reason 不一致"
	if s.phase == RunState.Phase.SHOP and s.shop.is_empty():
		return "商店阶段缺少 shop"
	var y := s.data.year_of(s.season_idx)
	if s.audit_rules.size() > s.data.year_of(s.data.season_count() - 1) + 1:
		return "audit_rules 比年数多"
	if s.audit_rules.size() > y and s.audit_rules[y] != s.audit_rule and not _sealed(s, y):
		return "audit_rule 与 audit_rules[%d] 不一致" % y
	var why := _check_board(s)
	if why == "":
		why = _check_uids(s)
	if why == "" and s.phase == RunState.Phase.PLAY:
		why = _check_placements(s)
	return why


## 印章（RunItems）本季把 audit_rule 暂存进 item_flags 并置空：这一季 audit_rule 为空是合法的。
## The seal (RunItems) parks this season's rule in item_flags and clears audit_rule: allowed for that season only.
static func _sealed(s: RunState, y: int) -> bool:
	return s.audit_rule == "" and int(s.item_flags["suppressed_season"]) == s.season_idx 		and String(s.item_flags["suppressed_rule"]) == s.audit_rules[y]


static func _check_board(s: RunState) -> String:
	for i in N:
		if s.board[i] < 0:
			if s.board_uid[i] != -1 or s.board_turn[i] != -1 or s.board_phantom[i] != 0 or s.board_ticks[i] != 0:
				return "空格 %d 的 uid / turn / phantom 不是空值" % i
		elif s.board_uid[i] < 1:
			return "格 %d 有牌但 uid 非法" % i
	return ""


## 牌库 / 弃牌 / 手牌 / 表上（含幻影）的 uid 两两不同，且都 < next_uid。
static func _check_uids(s: RunState) -> String:
	var seen := {}
	var all: Array = []
	for pile in [s.deck, s.discard, s.hand]:
		for c in pile:
			all.append(int(c["uid"]))
	for i in N:
		if s.board[i] >= 0:
			all.append(s.board_uid[i])
	for u in all:
		if seen.has(u):
			return "uid 冲突：%d 出现多次" % u
		if u >= s.next_uid:
			return "uid %d 不小于 next_uid %d" % [u, s.next_uid]
		seen[u] = true
	if s.macros.size() != _unique_count(Array(s.macros)):
		return "macros 有重复"
	return ""


## 出牌阶段：本回合放置记录必须与表格对得上（take_back / 换牌依赖它，不一致会在 Run 里 push_error）。
static func _check_placements(s: RunState) -> String:
	var cells := {}
	for e in s.turn_placements:
		var c: int = e["cell"]
		if cells.has(c):
			return "turn_placements 里格 %d 重复" % c
		cells[c] = true
		if s.board[c] != int(e["card"]) or s.board_uid[c] != int(e["uid"]) \
				or s.board_turn[c] != s.turn or s.board_phantom[c] != 0:
			return "turn_placements 与表格不一致（格 %d）" % c
		if int(e["src_uid"]) >= 0 and _find_uid(s.discard, int(e["src_uid"])) < 0:
			return "turn_placements 的原牌 uid=%d 不在弃牌堆" % int(e["src_uid"])
		var cov: Dictionary = e["cov"]
		if bool(e["covered"]) == cov.is_empty():
			return "turn_placements 的 covered 与 cov 不一致（格 %d）" % c
		if not cov.is_empty() and bool(cov["discarded"]) and _find_uid(s.discard, int(cov["uid"])) < 0:
			return "被覆盖的牌 uid=%d 不在弃牌堆" % int(cov["uid"])
	return ""


static func _find_uid(pile: Array, uid: int) -> int:
	for k in pile.size():
		if int(pile[k]["uid"]) == uid:
			return k
	return -1


static func _unique_count(a: Array) -> int:
	var seen := {}
	for x in a:
		seen[x] = true
	return seen.size()


# ======================== 读取器 ========================

## 带路径的类型 / 范围检查。出错只记第一处（err），之后的读取照常返回默认值，由调用方最后统一检查。
class _Reader:
	extends RefCounted
	var err: String = ""
	var data: GameData

	func _init(p_data: GameData) -> void:
		data = p_data

	func fail(msg: String) -> void:
		if err == "":
			err = msg

	func as_int(v, path: String, lo: int, hi: int) -> int:
		var x := 0
		match typeof(v):
			TYPE_INT:
				x = v
			TYPE_FLOAT:
				var f: float = v
				if not is_finite(f) or f != floorf(f) or absf(f) > float(SaveCodec.MAX_SAFE_INT):
					fail("%s 必须是整数，实际 %s" % [path, str(v)])
					return lo
				x = int(f)
			_:
				fail("%s 类型不对：要整数，实际 %s" % [path, type_string(typeof(v))])
				return lo
		if x < lo or x > hi:
			fail("%s 超出范围 [%d, %d]：%d" % [path, lo, hi, x])
			return lo
		return x

	## 数字，或 "f64:<16 位十六进制>"；必须有限。
	func as_float(v, path: String) -> float:
		var f := 0.0
		match typeof(v):
			TYPE_INT, TYPE_FLOAT:
				f = float(v)
			TYPE_STRING:
				f = _f64_of(v, path)
			_:
				fail("%s 类型不对：要数字，实际 %s" % [path, type_string(typeof(v))])
				return 0.0
		if not is_finite(f):
			fail("%s 不是有限数" % path)
			return 0.0
		return f

	func _f64_of(t: String, path: String) -> float:
		var h := t.substr(SaveCodec.F64_PREFIX.length())
		var ok := t.begins_with(SaveCodec.F64_PREFIX) and h.length() == 16
		for ch in h:
			ok = ok and SaveCodec.HEX.contains(ch)
		if not ok:
			fail("%s 不是合法的数字或 f64 位模式：%s" % [path, t.left(40)])
			return 0.0
		var b := h.hex_decode()
		b.reverse()
		return b.decode_double(0)

	func as_bool(v, path: String) -> bool:
		if typeof(v) != TYPE_BOOL:
			fail("%s 类型不对：要 bool，实际 %s" % [path, type_string(typeof(v))])
			return false
		return v

	func as_str(v, path: String) -> String:
		if typeof(v) != TYPE_STRING:
			fail("%s 类型不对：要字符串，实际 %s" % [path, type_string(typeof(v))])
			return ""
		return v

	func as_arr(v, path: String) -> Array:
		if typeof(v) != TYPE_ARRAY:
			fail("%s 类型不对：要数组，实际 %s" % [path, type_string(typeof(v))])
			return []
		return v

	func as_dict(v, path: String) -> Dictionary:
		if typeof(v) != TYPE_DICTIONARY:
			fail("%s 类型不对：要对象，实际 %s" % [path, type_string(typeof(v))])
			return {}
		return v

	## 键集合必须恰好等于 keys（不多不少）。
	func keys_exact(d: Dictionary, keys: Array, path: String) -> bool:
		if err != "":
			return false
		for k in keys:
			if not d.has(k):
				fail("%s 缺字段 %s" % [path, k])
				return false
		for k in d:
			if not keys.has(k):
				fail("%s 含未知字段 %s" % [path, str(k)])
				return false
		return true

	## 牌 id → CardDB 下标；不是字符串或查不到 → 失败。
	func card_index(v, path: String) -> int:
		var id := as_str(v, path)
		if err != "":
			return -1
		var i := data.cards.index_of(id)
		if i < 0:
			fail("%s 未知牌 id：%s" % [path, id.left(40)])
		return i

	## 同 card_index，但 "" 表示「没有牌」，返回 -1。
	func card_or_empty(v, path: String) -> int:
		if typeof(v) == TYPE_STRING and v == "":
			return -1
		return card_index(v, path)

	## 盘面：长度恰为 N 的牌 id 数组（空格 ""）。
	func card_packed(v, path: String) -> PackedInt32Array:
		var a := _board_arr(v, path)
		var out := PackedInt32Array()
		out.resize(SaveCodec.N)
		out.fill(-1)
		for k in a.size():
			out[k] = card_or_empty(a[k], "%s[%d]" % [path, k])
		return out

	## 长度恰为 N 的数组。
	func _board_arr(v, path: String) -> Array:
		var a := as_arr(v, path)
		if err == "" and a.size() != SaveCodec.N:
			fail("%s 长度必须是 %d，实际 %d" % [path, SaveCodec.N, a.size()])
		return a if err == "" else []

	func int_packed(v, path: String, lo: int, hi: int) -> PackedInt32Array:
		var a := _board_arr(v, path)
		var out := PackedInt32Array()
		out.resize(SaveCodec.N)
		out.fill(-1)
		for k in a.size():
			out[k] = as_int(a[k], "%s[%d]" % [path, k], lo, hi)
		return out

	func byte_packed(v, path: String) -> PackedByteArray:
		var a := _board_arr(v, path)
		var out := PackedByteArray()
		out.resize(SaveCodec.N)
		for k in a.size():
			out[k] = as_int(a[k], "%s[%d]" % [path, k], 0, 1)
		return out

	func float_packed(v, path: String) -> PackedFloat64Array:
		var a := _board_arr(v, path)
		var out := PackedFloat64Array()
		out.resize(SaveCodec.N)
		for k in a.size():
			out[k] = as_float(a[k], "%s[%d]" % [path, k])
		return out

	## 字符串 id 列表，每个都必须在 known 里。
	func id_list(v, path: String, known: PackedStringArray) -> Array:
		var out: Array = []
		var a := as_arr(v, path)
		for k in a.size():
			var id := as_str(a[k], "%s[%d]" % [path, k])
			if err == "" and not known.has(id):
				fail("%s[%d] 未知 id：%s" % [path, k, id])
			out.append(id)
		return out
