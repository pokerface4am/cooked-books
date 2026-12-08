extends RefCounted
## 解锁池（M6）：全开与旧行为逐位一致、起始池商店不出锁定物、池校验、数据校验、存档往返。

## 基准：BotGreedy 走 30 步后 _core_hash 的值（全开池 = 解锁池改动前的行为）。
## _core_hash 只取 M6 之前就有的字段（stats 只取老三项），M6 新增的 card_pool / macro_pool /
## stats.max_susp_ratio 不计入——它们不影响玩法，只是让 RunState.hash() 本身变了。
## M5 接线时审计规则改为开局用同一 rng 连抽两年（Run.start），RNG 消耗顺序变了，基准重录；
## 之前的值是 {7: 2902395481, 42: 2623802813, 2026: 3013926358}。audit_rules 也不计入 _core_hash。
## 2026-10-17 规则扩展（6 张新牌 + 长期挂账宏进池 → 商店抽样变；评级乘到本次利润上）基准重录；
## 之前的值是 {7: 420510871, 42: 809417023, 2026: 1189344732}。board_ticks / last_rating 不计入 _core_hash。
## 2026-10-17 收尾（贪心宏偏好把长期挂账提到离岸账户之后 → 种子 42 拿到长期挂账；洗钱封顶 / 长期挂账少 2 次重算等）
## 基准重录；之前的值是 {7: 4098396015, 42: 1955889188, 2026: 2249623663}。stats.arch 不计入 _core_hash。
const BASELINE := {7: 3258550522, 42: 4274327718, 2026: 2249623663}   # 7 于 2026-10-17 第 3 轮重录（连续版胆大）
const STEPS := 30
const SHOP_SEEDS := 50

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_unlock：GameData 加载失败：" + data.last_error)


static func _core_hash(s: RunState) -> int:
	return [s.seed, s.rng_state, s.difficulty, s.params, s.season_idx, s.turn, s.recalcs_used,
		s.season_profit, s.suspicion, s.phase, s.won, s.end_reason, s.deck, s.discard, s.hand, s.board,
		s.board_uid, s.board_turn, s.board_phantom, s.values, s.has, s.revealed, s.last_tick, s.macros,
		s.audit_rule, s.shop, s.turn_placements, s.stats["total_profit"], s.stats["max_cell"],
		s.stats["fakes_placed"], s.next_uid].hash()


## 用 BotGreedy 走至多 max_steps 步（一次重算或一次商店 = 一步）；shops 收集每次商店的 [牌索引], [宏 id]。
func drive(s: RunState, max_steps: int, shops: Array) -> RunState:
	var bot := BotGreedy.new()
	bot.begin_run(s)
	var steps := 0
	while s.phase != RunState.Phase.END and steps < max_steps:
		steps += 1
		if s.phase == RunState.Phase.PLAY:
			for p in bot.decide_turn(s):
				s = Run.place(s, BotBase._hand_index(s, p), int(p["cell"])).state
			s = Run.recalc(s).state
			continue
		shops.append({"cards": (s.shop["cards"] as Array).duplicate(), "macros": (s.shop["macros"] as Array).duplicate()})
		var d: Dictionary = bot.decide_shop(s)
		if int(d["card_index"]) >= 0:
			s = Run.shop_take_card(s, int(d["card_index"])).state
		if String(d["macro_id"]) != "":
			s = Run.shop_take_macro(s, String(d["macro_id"])).state
		if int(d["delete_uid"]) >= 0:
			s = Run.shop_delete(s, int(d["delete_uid"])).state
		s = Run.shop_next(s).state
	return s


func test_full_open_bit_identical(t) -> void:
	for seed in BASELINE:
		var a: RunState = drive(Run.start(data, seed, "standard", {}).state, STEPS, [])
		t.eq(_core_hash(a), int(BASELINE[seed]), "种子 %d：空池 == 改动前" % seed)
		var r := Run.start(data, seed, "standard", {}, data.cards.ids, data.macro_ids)
		t.ok(r.ok, "显式全部 id 的池可开局")
		t.ok(r.state.card_pool.is_empty() and r.state.macro_pool.is_empty(), "全量池规范化为空（= 全开）")
		var b := drive(r.state, STEPS, [])
		t.eq(b.hash(), a.hash(), "种子 %d：显式全量池与空池 RunState.hash() 相同" % seed)
	t.done()


func test_start_pool_shop_never_locked(t) -> void:
	var cp := data.pool_cards(PackedStringArray())
	var mp := data.pool_macros(PackedStringArray())
	t.eq(cp.size(), 18, "初始可用牌 18 张")
	t.eq(mp.size(), 7, "初始可用宏 7 个")
	var n_shop := 0
	var n_macro_shop := 0
	var bad := PackedStringArray()
	for seed in range(1, SHOP_SEEDS + 1):
		var shops: Array = []
		var s := drive(Run.start(data, seed, "standard", {}, cp, mp).state, 400, shops)
		t.ok(s.phase == RunState.Phase.END, "种子 %d 打完" % seed)
		for sh in shops:
			n_shop += 1
			if (sh["cards"] as Array).size() != data.shop_cards:
				bad.append("种子 %d 商店牌数 %d" % [seed, (sh["cards"] as Array).size()])
			for c in sh["cards"]:
				if not data.cards.is_starter(int(c)):
					bad.append("种子 %d 出现锁定牌 %s" % [seed, data.cards.id_of(int(c))])
			if not (sh["macros"] as Array).is_empty():
				n_macro_shop += 1
			for m in sh["macros"]:
				if not mp.has(String(m)):
					bad.append("种子 %d 出现锁定宏 %s" % [seed, m])
	t.eq(bad, PackedStringArray(), "起始池：商店从不出现锁定牌 / 锁定宏，三选一总是 3 张")
	t.ok(n_shop > 100 and n_macro_shop > 50, "确实进过足够多商店（%d 次，宏商店 %d 次）" % [n_shop, n_macro_shop])
	t.done()


func test_pool_validation(t) -> void:
	var r := Run.start(data, 1, "standard", {}, PackedStringArray(["retail", "nope"]))
	t.ok(not r.ok and r.error.contains("nope"), "未知牌 id 被拒：" + r.error)
	r = Run.start(data, 1, "standard", {}, PackedStringArray(), PackedStringArray(["zzz"]))
	t.ok(not r.ok and r.error.contains("zzz"), "未知宏 id 被拒：" + r.error)
	var no_compound := data.pool_cards(PackedStringArray())
	no_compound.remove_at(no_compound.find("compound"))
	r = Run.start(data, 1, "standard", {}, no_compound)
	t.ok(not r.ok and r.error.contains("compound"), "池缺起始牌组的牌被拒：" + r.error)
	var cp := data.pool_cards(PackedStringArray(["cross", "hiderow", "nope"]))
	t.ok(cp.has("cross") and cp.size() == 19, "pool_cards = 初始 + 已解锁（认识的牌）")
	t.eq(data.pool_macros(PackedStringArray(["hiderow"])).size(), 8, "pool_macros = 初始 + 已解锁")
	var rev := data.pool_cards(PackedStringArray())
	rev.reverse()
	var s := Run.start(data, 1, "standard", {}, rev).state
	t.eq(s.card_pool, data.pool_cards(PackedStringArray()), "池规范化为牌表顺序")
	t.done()


func test_small_pool_shop(t) -> void:
	var s := Run.new_run(data, 3, "standard", {})
	s.card_pool = PackedStringArray(["retail", "markup"])
	s.macro_pool = PackedStringArray(["freeze"])
	s.season_idx = 1   # 宏季
	s.macros = PackedStringArray(["freeze"])
	var rng := Rng.new(9)
	ShopGen.gen(s, rng)
	var ids := PackedStringArray()
	for c in s.shop["cards"]:
		ids.append(data.cards.id_of(int(c)))
	ids.sort()
	t.eq(ids, PackedStringArray(["markup", "retail"]), "池只有 2 张：商店只给 2 张，不重复")
	t.eq((s.shop["macros"] as Array).size(), 0, "池里的宏都已拥有：宏二选一为空")
	t.eq(s.shop["card_taken"], -1, "商店字段完整")
	t.done()


func _texts() -> Dictionary:
	var out := {}
	for f in ["cards", "macros", "audits", "quotas", "params", "achievements"]:
		out[f] = FileAccess.get_file_as_string("res://data/%s.json" % f)
	return out


func _load(x: Dictionary) -> GameData:
	var g := GameData.new()
	g.load_texts(x["cards"], x["macros"], x["audits"], x["quotas"], x["params"], x["achievements"])
	return g


func test_data_validation(t) -> void:
	var x := _texts()
	var ok := _load(x)
	t.eq(ok.last_error, "", "原数据通过校验")
	var y := x.duplicate()
	y["quotas"] = (x["quotas"] as String).replace('"start_deck": ["retail"', '"start_deck": ["cross", "retail"')
	var g := _load(y)
	t.ok(g.last_error.contains("start_deck 含锁定牌 cross"), "起始牌组含锁定牌报错：" + g.last_error)
	t.eq(g.achievement_ids.size(), 0, "失败不半加载")
	y = x.duplicate()
	y["cards"] = (x["cards"] as String).replace('"unlock":"reach_audit1"', '"unlock":"no_such_ach"')
	g = _load(y)
	t.ok(g.last_error.contains("champ") and g.last_error.contains("no_such_ach"), "牌 unlock 指向不存在的成就：" + g.last_error)
	y = x.duplicate()
	y["macros"] = (x["macros"] as String).replace('"unlock":"macro4"', '"unlock":"ghost_ach"')
	g = _load(y)
	t.ok(g.last_error.contains("extaudit") and g.last_error.contains("ghost_ach"), "宏 unlock 指向不存在的成就：" + g.last_error)
	y = x.duplicate()
	y["macros"] = (x["macros"] as String).replace('"autofill_card_id":"retail"', '"autofill_card_id":"champ"')
	g = _load(y)
	t.ok(g.last_error.contains("autofill_card_id"), "自动填充放锁定牌报错：" + g.last_error)
	y = x.duplicate()
	y["achievements"] = (x["achievements"] as String).replace('"kind":"macros_taken"', '"kind":"dance"')
	g = _load(y)
	t.ok(g.last_error.contains("dance"), "未知成就种类报错：" + g.last_error)
	y = x.duplicate()
	y["achievements"] = (x["achievements"] as String).replace('"arg":0.9', '"arg":1.5')
	g = _load(y)
	t.ok(g.last_error.contains("susp90_win"), "比例参数 > 1 报错：" + g.last_error)
	t.done()


func test_save_roundtrip_pool(t) -> void:
	var cp := data.pool_cards(PackedStringArray(["cross"]))
	var mp := data.pool_macros(PackedStringArray())
	var s := drive(Run.start(data, 11, "standard", {}, cp, mp).state, 12, [])
	var back := SaveCodec.from_json(SaveCodec.to_json(s), data)
	t.ok(back != null, "带池的存档可读：" + SaveCodec.last_error)
	if back != null:
		t.eq(back.hash(), s.hash(), "往返 hash 一致")
		t.eq(back.card_pool, cp, "牌池保留")
		t.eq(back.macro_pool, mp, "宏池保留")
		t.eq(back.audit_rules, s.audit_rules, "两年审计规则保留（audit_rules 往返）")
		t.eq(back.audit_rules.size(), 2, "……两条")
	# M6 之前的存档：没有 card_pool / macro_pool / stats.max_susp_ratio
	var d := SaveCodec.encode(Run.new_run(data, 4, "standard", {}))
	d.erase("card_pool")
	d.erase("macro_pool")
	(d["stats"] as Dictionary).erase("max_susp_ratio")
	var old := SaveCodec.decode(JSON.parse_string(JSON.stringify(d)), data)
	t.ok(old != null, "M6 之前的存档可读：" + SaveCodec.last_error)
	if old != null:
		t.ok(old.card_pool.is_empty() and old.macro_pool.is_empty(), "旧档按全开")
		t.near(float(old.stats["max_susp_ratio"]), 0.0, 0.0, "旧档 max_susp_ratio = 0")
	var bad := SaveCodec.encode(s)
	bad["card_pool"] = ["retail", "nope"]
	t.ok(SaveCodec.decode(JSON.parse_string(JSON.stringify(bad)), data) == null, "池里有未知牌的存档被拒")
	t.done()
