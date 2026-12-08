extends RefCounted
## SaveCodec：RunState ⇄ Dictionary ⇄ JSON 往返无损（hash 逐位一致、续玩一致）与坏输入拒绝。
##
## 「一步」= 一条 Run 原子命令（place / recalc / shop_take_card / shop_take_macro / shop_delete / shop_next），
## 这样回合中途（turn_placements 非空、带覆盖记录）的状态也会被存档 / 读档。
## bot 每回合 / 每次商店的决策由 Driver 拆成原子命令排队执行；Driver 可复制（含 bot 的内部 Rng），
## 用来证明「读档后继续玩」与「不存档直接玩」逐步一致。

## 种子是扫描挑出来的：随机链合起来覆盖 PLAY / SHOP / END、覆盖旧牌、领宏、商店领牌与删牌；
## 贪心链（种子 5）在 40 步内领到「自动填充」，覆盖幻影牌。改牌表 / 数值后若覆盖断言失败，重新挑种子即可。
## M5（审计规则改为开局连抽两条，RNG 顺序变了）重挑：随机 bot 领宏很少见（1500 个种子里 3 个），
## 种子 1214 在 34 步内覆盖全部；原来的 [21, 60] 换成它，贪心链由种子 10 换成 5。
const RANDOM_CHAINS := [[11, 5], [1, 23], [1214, 34]]   # [种子, 步数]
const KEEP_YEAR_SEED := 3
const GREEDY_SEED := 3   # 2026-10-17 新牌 / 新宏进池后商店抽样变了，5 不再拿自动填充，换 3
const GREEDY_STEPS := 40
const CONTINUE_STEPS := 10
## 续玩对照每隔这么多步做一次（往返 hash 每步都做）；整套实测 1 秒内，每步都做
const GREEDY_CONTINUE_EVERY := 1

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_save_codec：GameData 加载失败：" + data.last_error)


func fresh(seed: int, params: Dictionary = {}) -> RunState:
	return Run.new_run(data, seed, "standard", params)


# ======================== 驱动器 ========================

class Driver:
	extends RefCounted
	var bot: BotBase
	## 待执行的原子命令：{op:"place", uid, hand_index, cell} | {op:"recalc"} | {op:"take_card", index}
	##  | {op:"take_macro", id} | {op:"delete", uid} | {op:"next"}
	var pending: Array = []
	var error: String = ""

	func _init(p_bot: BotBase) -> void:
		bot = p_bot

	## 复制（含 bot 内部随机状态与待执行队列）。
	func copy() -> Driver:
		var b: BotBase
		if bot is BotRandom:
			var br := BotRandom.new()
			br._rng = Rng.new()
			br._rng.set_state((bot as BotRandom)._rng.get_state())
			b = br
		else:
			b = BotGreedy.new()
		var d := Driver.new(b)
		d.pending = pending.duplicate(true)
		return d

	## 执行一条原子命令。END 阶段原样返回；命令失败记 error 并返回 null。
	func step(s: RunState) -> RunState:
		if s.phase == RunState.Phase.END:
			return s
		if pending.is_empty():
			_plan(s)
		var a: Dictionary = pending.pop_front()
		var r: Run.RunResult
		match String(a["op"]):
			"place":
				r = Run.place(s, BotBase._hand_index(s, a), int(a["cell"]))
			"recalc":
				r = Run.recalc(s)
			"take_card":
				r = Run.shop_take_card(s, int(a["index"]))
			"take_macro":
				r = Run.shop_take_macro(s, String(a["id"]))
			"delete":
				r = Run.shop_delete(s, int(a["uid"]))
			"next":
				r = Run.shop_next(s)
		if not r.ok:
			error = "%s：%s" % [str(a), r.error]
			return null
		return r.state

	func _plan(s: RunState) -> void:
		if s.phase == RunState.Phase.PLAY:
			for p in bot.decide_turn(s):
				var a: Dictionary = (p as Dictionary).duplicate()
				a["op"] = "place"
				pending.append(a)
			pending.append({"op": "recalc"})
			return
		var d: Dictionary = bot.decide_shop(s)
		if int(d.get("card_index", -1)) >= 0:
			pending.append({"op": "take_card", "index": int(d["card_index"])})
		if String(d.get("macro_id", "")) != "":
			pending.append({"op": "take_macro", "id": String(d["macro_id"])})
		if int(d.get("delete_uid", -1)) >= 0:
			pending.append({"op": "delete", "uid": int(d["delete_uid"])})
		pending.append({"op": "next"})


## 覆盖面统计
class Cover:
	extends RefCounted
	var phases := {}
	var phantom := false
	var cov := false
	var placements := false
	var macro := false
	var src_uid := false
	var shop_card := false
	var shop_delete := false
	var recalc := false

	func see(s: RunState) -> void:
		phases[s.phase] = true
		phantom = phantom or s.board_phantom.has(1)
		macro = macro or not s.macros.is_empty()
		recalc = recalc or s.recalcs_used > 0
		for e in s.turn_placements:
			placements = true
			cov = cov or not (e["cov"] as Dictionary).is_empty()
			src_uid = src_uid or int(e["src_uid"]) >= 0
		if not s.shop.is_empty():
			shop_card = shop_card or int(s.shop["card_taken"]) >= 0
			shop_delete = shop_delete or int(s.shop["deleted_uid"]) >= 0


# ======================== 工具 ========================

func _roundtrip(s: RunState) -> RunState:
	return SaveCodec.from_json(SaveCodec.to_json(s), data)


## 逐字段比较两份状态（PackedFloat64 逐元素 near 1e-9），并比较 hash。
func _assert_same_state(t, a: RunState, b: RunState, label: String) -> void:
	t.ok(b != null, label + " 解码成功（%s）" % SaveCodec.last_error)
	if b == null:
		return
	t.ok(a.data == b.data, label + " data 是同一个 GameData")
	for f in ["seed", "rng_state", "difficulty", "params", "season_idx", "turn", "recalcs_used",
			"season_profit", "suspicion", "phase", "won", "end_reason", "deck", "discard", "hand",
			"board", "board_uid", "board_turn", "board_phantom", "has", "revealed", "last_tick", "macros",
			"audit_rule", "audit_rules", "shop", "turn_placements", "stats", "next_uid"]:
		t.eq(b.get(f), a.get(f), "%s 字段 %s" % [label, f])
	t.eq(b.values.size(), a.values.size(), label + " values 长度")
	for i in mini(a.values.size(), b.values.size()):
		t.near(b.values[i], a.values[i], 1e-9, "%s values[%d]" % [label, i])
	t.eq(b.hash(), a.hash(), label + " hash")


## 跑一条链：每步后 JSON 往返并比较 hash；每 continue_every 步再做续玩对照。返回覆盖统计。
func _run_chain(t, s0: RunState, drv: Driver, steps: int, continue_every: int, label: String) -> Cover:
	var cover := Cover.new()
	var s := s0
	_check_step(t, s, drv, label + " 开局", true)
	cover.see(s)
	for k in steps:
		var nxt := drv.step(s)
		t.ok(nxt != null, "%s 第 %d 步命令失败：%s" % [label, k, drv.error])
		if nxt == null:
			return cover
		s = nxt
		cover.see(s)
		_check_step(t, s, drv, "%s 第 %d 步" % [label, k], (k + 1) % continue_every == 0)
	return cover


func _check_step(t, s: RunState, drv: Driver, label: String, do_continue: bool) -> void:
	var back := _roundtrip(s)
	t.ok(back != null, label + " 往返失败：" + SaveCodec.last_error)
	if back == null:
		return
	t.eq(back.hash(), s.hash(), label + " 往返 hash")
	if do_continue:
		_assert_continue(t, s, back, drv, label)


## 原态与解码态各用一份相同的 Driver 继续走 CONTINUE_STEPS 步，逐步 hash 相同。
func _assert_continue(t, a0: RunState, b0: RunState, drv: Driver, label: String) -> void:
	var da := drv.copy()
	var db := drv.copy()
	var a := a0
	var b := b0
	for k in CONTINUE_STEPS:
		a = da.step(a)
		b = db.step(b)
		if a == null or b == null:
			t.ok(a == null and b == null, "%s 续玩第 %d 步：一边失败一边成功（%s / %s）" % [label, k, da.error, db.error])
			return
		if a.hash() != b.hash():
			t.eq(b.hash(), a.hash(), "%s 续玩第 %d 步 hash" % [label, k])
			return
	t.eq(b.hash(), a.hash(), label + " 续玩 %d 步后 hash" % CONTINUE_STEPS)


# ======================== 往返 ========================

func test_fresh_roundtrip(t) -> void:
	var s := fresh(1)
	var d := SaveCodec.encode(s)
	t.eq(d["v"], SaveCodec.VERSION, "版本号")
	t.ok(not d.has("data"), "不存 data")
	t.eq(typeof(d["board"]), TYPE_ARRAY, "Packed 存成 Array")
	t.eq(typeof(d["phase"]), TYPE_INT, "enum 存 int")
	t.eq(typeof(d["cards_fp"]), TYPE_STRING, "带牌表指纹")
	t.eq(String(d["cards_fp"]).length(), 64, "指纹是 sha256 十六进制")
	t.eq(d["deck"][0]["card"], data.cards.id_of(int(s.deck[0]["card"])), "牌实例存牌 id")
	var board_ok := true
	for k in RunState.N:
		var want := "" if s.board[k] < 0 else data.cards.id_of(s.board[k])
		board_ok = board_ok and typeof(d["board"][k]) == TYPE_STRING and d["board"][k] == want
	t.ok(board_ok, "board 存牌 id（空格 \"\"）")
	_assert_same_state(t, s, SaveCodec.decode(d, data), "直接 decode")
	_assert_same_state(t, s, _roundtrip(s), "JSON 往返")
	t.eq(SaveCodec.last_error, "", "成功时 last_error 为空")
	# decode 产物与原态互不共享容器
	var back := SaveCodec.decode(d, data)
	back.deck[0]["uid"] = 999
	back.board[0] = 5
	t.ok(int(s.deck[0]["uid"]) != 999 and s.board[0] != 5, "解码态与原态不共享容器")
	t.done()


func test_random_bot_chains(t) -> void:
	var all := Cover.new()
	for chain in RANDOM_CHAINS:
		var seed: int = chain[0]
		var s := fresh(seed)
		var bot := BotRandom.new()
		bot.begin_run(s)
		var c := _run_chain(t, s, Driver.new(bot), int(chain[1]), 1, "random seed=%d" % seed)
		for p in c.phases:
			all.phases[p] = true
		all.phantom = all.phantom or c.phantom
		all.cov = all.cov or c.cov
		all.placements = all.placements or c.placements
		all.macro = all.macro or c.macro
		all.shop_card = all.shop_card or c.shop_card
		all.shop_delete = all.shop_delete or c.shop_delete
	t.ok(all.phases.has(RunState.Phase.PLAY), "覆盖 PLAY")
	t.ok(all.phases.has(RunState.Phase.SHOP), "覆盖 SHOP")
	t.ok(all.phases.has(RunState.Phase.END), "覆盖 END")
	t.ok(all.cov, "覆盖「覆盖旧牌」记录（turn_placements.cov 非空）")
	t.ok(all.placements, "覆盖 turn_placements 非空")
	t.ok(all.macro, "覆盖已领宏")
	t.ok(all.shop_card and all.shop_delete, "覆盖商店领牌与删牌")
	t.done()


## 整年保留模式：表上是复制品，turn_placements.src_uid ≥ 0。
func test_random_bot_keep_year(t) -> void:
	var s := fresh(KEEP_YEAR_SEED, {"board_keep": "year"})
	var bot := BotRandom.new()
	bot.begin_run(s)
	var c := _run_chain(t, s, Driver.new(bot), 30, 1, "keep_year")
	t.ok(c.src_uid, "覆盖 src_uid ≥ 0")
	t.done()


func test_greedy_bot_chain(t) -> void:
	var s := fresh(GREEDY_SEED)
	var c := _run_chain(t, s, Driver.new(BotGreedy.new()), GREEDY_STEPS, GREEDY_CONTINUE_EVERY, "greedy")
	t.ok(c.recalc, "贪心链用过重算")
	t.ok(c.phases.has(RunState.Phase.SHOP), "贪心链进过商店")
	t.ok(c.macro, "贪心链领过宏")
	t.ok(c.phantom, "贪心链出现幻影牌（自动填充）")
	t.done()


# ======================== 数值 ========================

func test_float_precision(t) -> void:
	var s := fresh(1)
	s.values[3] = 123456789012345.0
	s.values[4] = 0.1 + 0.2
	s.values[5] = 1.0 / 3.0
	s.season_profit = 0.1 + 0.2
	s.last_tick = 999999999999999.9
	s.stats["total_profit"] = 123456789012345.67
	s.stats["max_cell"] = 1e300
	var text := SaveCodec.to_json(s)
	var back := SaveCodec.from_json(text, data)
	t.ok(back != null, "解码成功：" + SaveCodec.last_error)
	if back == null:
		t.done()
		return
	t.near(back.values[3], 123456789012345.0, 1e-9, "1.2e14 整数值")
	t.near(back.values[4], 0.1 + 0.2, 1e-9, "0.1+0.2")
	t.near(back.season_profit, 0.1 + 0.2, 1e-9, "season_profit")
	t.near(back.last_tick, 999999999999999.9, 1e-9, "last_tick")
	t.near(float(back.stats["total_profit"]), 123456789012345.67, 1e-9, "total_profit")
	t.near(float(back.stats["max_cell"]) / 1e300, 1.0, 1e-15, "1e300 相对误差")
	t.eq(back.hash(), s.hash(), "逐位一致（hash）")
	t.ok(text.contains("123456789012345.0"), "整数值存成可读数字")
	t.done()


## 大量随机 double（含 Godot JSON 解析不正确舍入的那些）逐位往返；整数 1e15 以内必须存成数字。
func test_float_bits_exact(t) -> void:
	var rng := Rng.new(20261016)
	var s := fresh(1)
	var n_f64 := 0
	var n_bad := 0
	for _r in 100:
		for i in RunState.N:
			var mag := pow(10.0, float(rng.next_int(31) - 10))
			s.values[i] = rng.next_float() * mag
		var d := SaveCodec.encode(s)
		for x in d["values"]:
			if typeof(x) == TYPE_STRING:
				n_f64 += 1
		var back := SaveCodec.from_json(SaveCodec.to_json(s), data)
		if back == null or back.hash() != s.hash():
			n_bad += 1
	t.eq(n_bad, 0, "2000 个随机 double 全部逐位往返")
	print("       [信息] 2000 个随机 double 中 %d 个因 JSON 解析不精确改存 f64 位模式" % n_f64)
	var n_int_f64 := 0
	for k in 1000:
		var v := floorf(rng.next_float() * 1e15)
		if typeof(SaveCodec._encode_float(v)) != TYPE_FLOAT:
			n_int_f64 += 1
	t.eq(n_int_f64, 0, "1e15 以内的整数值全部存成可读数字")
	t.done()


# ======================== audit_rules（各年审计规则） ========================

## 往返保留两年规则；旧存档（没有 audit_rules）按季补齐；未知 id / 与 audit_rule 不一致 / 比年数多的被拒。
func test_audit_rules(t) -> void:
	var s := fresh(3)
	var back := _roundtrip(s)
	t.ok(back != null and back.audit_rules == s.audit_rules and back.audit_rules.size() == 2, "audit_rules 往返")
	var d: Dictionary = JSON.parse_string(SaveCodec.to_json(s))
	d.erase("audit_rules")
	var old := SaveCodec.decode(d, data)
	t.ok(old != null, "没有 audit_rules 的旧存档可读：" + SaveCodec.last_error)
	if old != null:
		t.eq(old.audit_rules, PackedStringArray([s.audit_rule]), "第 1 年的旧存档：audit_rules = [audit_rule]")
	var y2 := s.clone()
	y2.season_idx = 5
	y2.audit_rule = s.audit_rules[1]
	d = JSON.parse_string(SaveCodec.to_json(y2))
	d.erase("audit_rules")
	old = SaveCodec.decode(d, data)
	t.ok(old != null and old.audit_rules.is_empty(), "第 2 年的旧存档：audit_rules 为空（第 1 年那条已不可知）")
	var x: Dictionary = JSON.parse_string(SaveCodec.to_json(s))
	x["audit_rules"] = [s.audit_rules[0], "nope"]
	_bad(t, x, "audit_rules 有未知 id")
	x["audit_rules"] = [_other_rule(s.audit_rule), s.audit_rules[1]]
	_bad(t, x, "audit_rule 与 audit_rules[本年] 不一致")
	x["audit_rules"] = [s.audit_rule, s.audit_rule, s.audit_rule]
	_bad(t, x, "audit_rules 比年数多")
	x["audit_rules"] = "坏"
	_bad(t, x, "audit_rules 不是数组")
	t.done()


func _other_rule(id: String) -> String:
	for a in data.audit_ids:
		if a != id:
			return a
	return id


# ======================== 坏输入 ========================

func _bad(t, d: Dictionary, label: String) -> void:
	var r := SaveCodec.decode(d, data)
	t.ok(r == null, label + " → null")
	t.ok(SaveCodec.last_error != "", label + " last_error 非空")


func _good_dict() -> Dictionary:
	# 本回合已放 1 张牌（turn_placements 非空）的局面，经 JSON 往返（数字全是 float），模拟真实存档
	var s := Run.place(fresh(1), 0, 7).state
	return JSON.parse_string(SaveCodec.to_json(s))


func test_bad_inputs(t) -> void:
	var d := _good_dict()
	t.ok(SaveCodec.decode(d, data) != null, "基准存档可读")
	var x := d.duplicate(true)
	x["v"] = 2
	_bad(t, x, "版本 2")
	t.ok(SaveCodec.last_error.contains("版本"), "错误信息提到版本：" + SaveCodec.last_error)
	x = d.duplicate(true)
	x.erase("v")
	_bad(t, x, "缺 v")
	x = d.duplicate(true)
	x.erase("board")
	_bad(t, x, "缺 board")
	x = d.duplicate(true)
	(x["board"] as Array).pop_back()
	_bad(t, x, "board 长度 19")
	x = d.duplicate(true)
	x["deck"][0]["card"] = 999
	_bad(t, x, "牌引用是数字（旧的下标格式）")
	x = d.duplicate(true)
	x["deck"][0]["card"] = "no_such_card"
	_bad(t, x, "未知牌 id")
	t.ok(SaveCodec.last_error.contains("no_such_card"), "错误信息带出 id：" + SaveCodec.last_error)
	x = d.duplicate(true)
	x["board"][3] = "no_such_card"
	_bad(t, x, "board 未知牌 id")
	x = d.duplicate(true)
	x["deck"][0]["card"] = ""
	_bad(t, x, "牌实例的牌 id 为空")
	x = d.duplicate(true)
	x["turn_placements"][0]["card"] = "no_such_card"
	_bad(t, x, "turn_placements 未知牌 id")
	x = d.duplicate(true)
	x["cards_fp"] = "0".repeat(64)
	_bad(t, x, "篡改牌表指纹")
	t.ok(SaveCodec.last_error.contains("牌表已变化"), "错误信息：" + SaveCodec.last_error)
	x = d.duplicate(true)
	x["cards_fp"] = 1
	_bad(t, x, "牌表指纹不是字符串")
	x = d.duplicate(true)
	x["phase"] = "PLAY"
	_bad(t, x, "phase 是字符串")
	x = d.duplicate(true)
	x["phase"] = 1.5
	_bad(t, x, "phase 非整数")
	x = d.duplicate(true)
	x["deck"][1]["uid"] = x["deck"][0]["uid"]
	_bad(t, x, "uid 冲突")
	x = d.duplicate(true)
	x["next_uid"] = 2
	_bad(t, x, "uid ≥ next_uid")
	x = d.duplicate(true)
	x["macros"] = ["no_such_macro"]
	_bad(t, x, "未知宏")
	x = d.duplicate(true)
	x["difficulty"] = "nightmare"
	_bad(t, x, "未知难度")
	x = d.duplicate(true)
	x["extra"] = 1
	_bad(t, x, "多余字段")
	x = d.duplicate(true)
	x["deck"][0]["foo"] = 1
	_bad(t, x, "牌实例多余键")
	x = d.duplicate(true)
	x["values"][0] = "f64:7FF8000000000000"
	_bad(t, x, "NaN")
	x = d.duplicate(true)
	x["values"][0] = "f64:zz"
	_bad(t, x, "坏的 f64 串")
	x = d.duplicate(true)
	x["rng_state"] = 4294967296.0
	_bad(t, x, "rng_state 超 32 位")
	x = d.duplicate(true)
	x["won"] = 1
	_bad(t, x, "won 不是 bool")
	x = d.duplicate(true)
	x["won"] = true
	_bad(t, x, "won 与 end_reason 不一致")
	x = d.duplicate(true)
	x["params"]["board_keep"] = "decade"
	_bad(t, x, "params 非法值")
	x = d.duplicate(true)
	x["params"]["zzz"] = 1
	_bad(t, x, "params 未知键")
	x = d.duplicate(true)
	x["board_uid"][0] = 5
	_bad(t, x, "空格却有 uid")
	x = d.duplicate(true)
	x["phase"] = RunState.Phase.SHOP
	_bad(t, x, "商店阶段缺 shop")
	x = d.duplicate(true)
	x["turn_placements"][0]["cell"] = 8
	_bad(t, x, "turn_placements 与表格不一致")
	x = d.duplicate(true)
	x["turn_placements"][0]["covered"] = true
	_bad(t, x, "covered 与 cov 不一致")
	t.done()


func test_bad_json_text(t) -> void:
	t.ok(SaveCodec.from_json("{bad", data) == null, "坏 JSON → null")
	t.ok(SaveCodec.last_error.contains("JSON"), "last_error 说明 JSON 解析失败：" + SaveCodec.last_error)
	t.ok(SaveCodec.from_json("[1, 2]", data) == null, "根不是对象 → null")
	t.ok(SaveCodec.from_json("", data) == null, "空文本 → null")
	t.ok(SaveCodec.from_json(SaveCodec.to_json(fresh(2)), data) != null, "随后正常存档仍可读")
	t.eq(SaveCodec.last_error, "", "成功后 last_error 清空")
	t.done()


# ======================== 牌表指纹 ========================

## 用 res://data 的六个 JSON 构造 GameData；mutate_cards(cards: Array) 先改牌表（cards.json 的 "cards" 数组）。
func _data_with(mutate_cards: Callable) -> GameData:
	var texts := PackedStringArray()
	for f in ["cards.json", "macros.json", "audits.json", "quotas.json", "params.json", "achievements.json"]:
		texts.append(FileAccess.get_file_as_string("res://data/" + f))
	var cj: Dictionary = JSON.parse_string(texts[0])
	mutate_cards.call(cj["cards"])
	var g := GameData.new()
	if not g.load_texts(JSON.stringify(cj), texts[1], texts[2], texts[3], texts[4], texts[5]):
		push_error("test_save_codec：构造 GameData 失败：" + g.last_error)
		return null
	return g


func test_cards_fingerprint(t) -> void:
	var s := Run.place(fresh(1), 0, 7).state
	var text := SaveCodec.to_json(s)
	# 同内容的另一份 GameData：指纹按内容算，可读
	var same := _data_with(func(_c: Array) -> void: pass)
	t.ok(same != null, "构造同内容 GameData")
	t.eq(SaveCodec.cards_fingerprint(same.cards), SaveCodec.cards_fingerprint(data.cards), "同内容指纹相同")
	var back := SaveCodec.from_json(text, same)
	t.ok(back != null, "同内容牌表可读：" + SaveCodec.last_error)
	if back != null:
		t.eq(back.hash(), s.hash(), "同内容牌表读回 hash 一致")
	# 改一张牌的 susp
	var susp := _data_with(func(c: Array) -> void: c[0]["susp"] = int(c[0]["susp"]) + 1)
	t.ok(susp != null, "构造改了 susp 的 GameData")
	t.ok(SaveCodec.from_json(text, susp) == null, "改 susp 后旧档读不进")
	t.ok(SaveCodec.last_error.contains("牌表已变化"), "错误信息：" + SaveCodec.last_error)
	# 只改牌表顺序（内容不变）
	var rev := _data_with(func(c: Array) -> void: c.reverse())
	t.ok(rev != null, "构造倒序牌表的 GameData")
	t.ok(rev.cards.index_of("retail") != data.cards.index_of("retail"), "倒序后下标确实变了")
	t.ok(SaveCodec.from_json(text, rev) == null, "牌表改顺序后旧档读不进")
	t.ok(SaveCodec.last_error.contains("牌表已变化"), "错误信息：" + SaveCodec.last_error)
	t.done()
