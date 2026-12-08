extends RefCounted
## 2026-10-17 规则扩展 A（评级）/ B（嫌疑可花）/ C（跨季重算次数）/ F（负值）：新 op 正反例、评级三种来源与上限、
## board_ticks 的覆盖 / 拿回 / 清表 / 长期挂账跨季、负值与亏损抵税、存档往返。

var data := GameData.new()
var db: CardDB


func _init() -> void:
	if not data.load_dir():
		push_error("test_rules_abcf：GameData 加载失败：" + data.last_error)
	db = data.cards


func ci(id: String) -> int:
	return db.index_of(id)


func board_of(cells: Dictionary) -> PackedInt32Array:
	var b := PackedInt32Array()
	b.resize(20)
	b.fill(-1)
	for k in cells:
		b[int(k)] = ci(cells[k])
	return b


func eval(b: PackedInt32Array, env: EvalEnv = null) -> PackedFloat64Array:
	var v := PackedFloat64Array()
	v.resize(20)
	var h := PackedByteArray()
	h.resize(20)
	Evaluator.evaluate(b, db, RuleSet.new(), v, h, 0, env)
	return v


func env_of(susp: float, thr: float, audit: bool) -> EvalEnv:
	var e := EvalEnv.new()
	e.susp = susp
	e.thr = thr
	e.audit = audit
	return e


func test_susp_ops(t) -> void:
	var b := board_of({0: "launder"})
	var kl: float = db.ks[ci("launder")]
	t.eq(eval(b, env_of(50, 100, false))[0], 30.0 * kl, "洗钱：嫌疑 50 → 只洗 30 → 30×k")
	t.eq(eval(b, env_of(12, 100, false))[0], 12.0 * kl, "洗钱：嫌疑 12 → 洗 12 → 12×k")
	t.eq(eval(b, env_of(0, 100, false))[0], 0.0, "洗钱：嫌疑 0 → 0")
	t.eq(eval(b)[0], 0.0, "洗钱：无环境 → 0")
	b = board_of({0: "subsidy", 1: "bold"})
	# 连续版（第 3 轮）：左格 × (k2 + k × min(1, 嫌疑 / 阈值))
	var bk: float = db.ks[ci("bold")]
	var bk2: float = db.k2s[ci("bold")]
	t.eq(eval(b, env_of(50, 100, false))[1], 150.0 * (bk2 + bk * 0.5), "胆大：嫌疑半满 → ×(k2 + k/2)")
	t.eq(eval(b, env_of(0, 100, false))[1], 150.0 * bk2, "胆大：嫌疑 0 → ×k2")
	t.eq(eval(b, env_of(99, 100, false))[1], 150.0 * (bk2 + bk * 0.99), "胆大：嫌疑 99（出局前最高）")
	t.eq(eval(b, env_of(150, 100, false))[1], 150.0 * (bk2 + bk), "胆大：比例封顶 1")
	t.eq(eval(b, env_of(40, 80, false))[1], 150.0 * (bk2 + bk * 0.5), "胆大：按当季阈值算比例（80 里 40 = 半满）")
	t.eq(eval(b)[1], 150.0 * bk2, "胆大：无环境 → ×k2")
	b = board_of({0: "subsidy", 1: "retail", 2: "yearend"})
	var ye := ci("yearend")
	t.eq(eval(b, env_of(0, 100, true))[2], 170.0 * db.ks[ye], "年终盘点：审计季 本行左侧和 170 ×k")
	t.eq(eval(b, env_of(0, 100, false))[2], 170.0 * db.k2s[ye], "年终盘点：平时 ×k2")
	t.done()


## 洗钱的嫌疑减少量 = min(30, 当前嫌疑)，多张洗钱按阅读顺序共享嫌疑池；产值 = 减少量 × k。
func test_launder_capped(t) -> void:
	var r := RuleSet.new()
	var kl: float = db.ks[ci("launder")]
	var b := board_of({0: "launder", 1: "inflate"})
	var v := eval(b, env_of(0, 100, false))
	t.eq(Suspicion.gain(b, v, db, r, 0), 6, "嫌疑 0：洗钱不减，虚增 +6 照算（改前 −24）")
	t.eq(Suspicion.gain(b, v, db, r, -1), 6 - 30, "不传当前嫌疑 = 旧口径（不封顶）")
	v = eval(b, env_of(10, 100, false))
	t.eq(Suspicion.gain(b, v, db, r, 10), 6 - 10, "嫌疑 10：只洗 10")
	var two := board_of({0: "launder", 7: "launder"})
	v = eval(two, env_of(40, 100, false))
	t.eq([v[0], v[7]], [30.0 * kl, 10.0 * kl], "两张洗钱共享池：先 30 后 10")
	t.eq(Suspicion.gain(two, v, db, r, 40), -40, "合计只洗掉 40")
	var tax := RuleSet.new()
	tax.clean_bonus_mul = 2.0   # 税务顾问：名义 60
	t.eq(eval(two, env_of(40, 100, false))[0], 30.0 * kl, "评估用默认规则：30")
	var vv := PackedFloat64Array()
	vv.resize(20)
	var hh := PackedByteArray()
	hh.resize(20)
	Evaluator.evaluate(two, db, tax, vv, hh, 0, env_of(40, 100, false))
	t.eq([vv[0], vv[7]], [40.0 * kl, 0.0], "税务顾问：第一张洗 min(60,40)=40，第二张 0")
	t.eq(Suspicion.gain(two, vv, db, tax, 40), -40, "税务顾问下合计仍只洗 40")
	# 整局命令：嫌疑 0 时洗钱 + 虚增 → 嫌疑 6，洗钱格值 0
	var s := fresh()
	s.hand = []
	var hl := give(s, "launder")
	s = Run.place(s, hl, 0).state
	s = Run.place(s, give(s, "inflate"), 1).state
	t.eq(Run.suspicion_preview(s), 6, "预览：嫌疑 0 + 6")
	s = Run.recalc(s).state
	t.eq(s.suspicion, 6, "回车后嫌疑 6")
	t.eq(s.values[0], 0.0, "洗钱格值 0")
	t.done()


func test_accum_and_negative(t) -> void:
	var e := EvalEnv.new()
	e.ticks.resize(20)
	e.ticks[0] = 3
	var b := board_of({0: "rollover"})
	t.eq(eval(b, e)[0], 90.0, "滚存：30 × 3")
	t.eq(eval(b)[0], 0.0, "滚存：无次数 → 0")
	b = board_of({0: "baddebt", 1: "losscarry", 5: "retail", 6: "losscarry", 2: "markup"})
	var v := eval(b)
	t.eq(v[0], -60.0, "坏账 = -60（不再钳到 0）")
	t.eq(v[1], 150.0, "亏损抵税：左 -60 → 60 × 2.5")
	t.eq(v[6], 0.0, "亏损抵税：左为正 → 0")
	t.eq(v[2], 300.0, "加价照常放大")
	var h := PackedByteArray()
	h.resize(20)
	for i in 20:
		h[i] = 1 if b[i] >= 0 else 0
	t.eq(Evaluator.profit(v, h, RuleSet.new()), -60.0 + 150.0 + 20.0 + 0.0 + 300.0, "负值参与求和")
	var only := board_of({0: "baddebt"})
	t.eq(Evaluator.profit(eval(only), h, RuleSet.new()), -60.0, "利润可以为负")
	# 负值喂给 IF_GE（阶梯价）：走 else 分支 ×1，负值原样传下去
	b = board_of({0: "baddebt", 1: "tier"})
	t.eq(eval(b)[1], -60.0, "阶梯价吃负值 → ×k2 = -60")
	t.eq(NumberFormat.fmt(-1234.0), "-1,234", "负值显示用 ASCII 减号")
	t.done()


func test_rating(t) -> void:
	var r := RuleSet.new()
	t.eq(Evaluator.rating(board_of({}), db, r), 0.0, "空表评级 0")
	t.near(Evaluator.rating(board_of({0: "charity", 7: "auditfee"}), db, r), 0.2, 1e-12, "合规 2 张 +0.2")
	t.near(Evaluator.rating(board_of({0: "retail", 1: "retail", 2: "markup", 3: "markup", 4: "rowsum"}), db, r),
		0.15, 1e-12, "满行 +0.15（同名 2 张不算）")
	t.near(Evaluator.rating(board_of({0: "retail", 5: "retail", 10: "retail"}), db, r), 0.2, 1e-12, "同名 3 张 +0.2")
	var many := {}
	for i in 20:
		many[i] = ["retail", "markup", "charity", "compound"][i % 4]
	t.eq(Evaluator.rating(board_of(many), db, r), r.rating_cap, "满表 + 成套 + 合规 → 封顶 rating_cap")
	t.done()


func fresh() -> RunState:
	return Run.new_run(data, 11, "standard", {})


func give(s: RunState, id: String) -> int:
	s.hand.append(s.new_card(ci(id)))
	return s.hand.size() - 1


func test_board_ticks_flow(t) -> void:
	var s := fresh()
	s = Run.place(s, give(s, "rollover"), 7).state
	s = Run.recalc(s).state
	t.eq(s.board_ticks[7], 1, "第 1 次重算后次数 1")
	t.eq(s.values[7], 30.0, "滚存首算 30")
	if s.phase == RunState.Phase.PLAY:
		s = Run.recalc(s).state
		t.eq(s.board_ticks[7], 2, "第 2 次重算后次数 2")
		var before := s.board_ticks[7]
		var s2 := Run.place(s, give(s, "retail"), 7).state
		t.eq(s2.board_ticks[7], 0, "覆盖归零")
		s2 = Run.take_back(s2, 7).state
		t.eq(s2.board_ticks[7], before, "拿回时被覆盖的牌连次数复原")
	t.done()


func test_carry_keeps_ticks(t) -> void:
	var s := fresh()
	s.macros = PackedStringArray(["carry"])
	t.ok(Run.rules_for(s).board_keep_year, "长期挂账 = 整年保留")
	s = Run.place(s, give(s, "rollover"), 12).state
	var r := Run.recalc(s)
	s = r.state
	# 季末：普通季 → 表格保留，次数接着累加
	s.season_profit = 1e9
	s = Run.recalc(s).state
	t.eq(s.phase, RunState.Phase.SHOP, "达标进商店")
	var ticks_end := s.board_ticks[12]
	s = Run.shop_next(s).state
	t.eq(s.board[12], ci("rollover"), "长期挂账：下季牌还在")
	t.eq(s.board_ticks[12], ticks_end, "次数跨季保留")
	s = Run.recalc(s).state
	t.eq(s.board_ticks[12], ticks_end + 1, "跨季继续累加")
	t.eq(s.values[12], 30.0 * (ticks_end + 1), "滚存按累计次数")
	# 审计季过后清表：次数归零
	var a := s.clone()
	a.season_idx = 3
	a.phase = RunState.Phase.SHOP
	a.shop = {"cards": [], "card_taken": -1, "macros": [], "macro_taken": "", "deleted_uid": -1, "deleted_card": -1}
	a = Run.shop_next(a).state
	t.eq(a.board[12], -1, "审计季后清表")
	t.eq(a.board_ticks[12], 0, "清表后次数归零")
	t.done()


func test_carry_macro_converts_originals(t) -> void:
	var s := fresh()
	s = Run.place(s, give(s, "retail"), 0).state
	var owned := Run.owned_count(s)
	s.season_profit = 1e9
	s = Run.recalc(s).state
	s.shop["macros"] = ["carry"]
	s = Run.shop_take_macro(s, "carry").state
	s = Run.shop_next(s).state
	t.eq(s.board[0], ci("retail"), "拿到长期挂账的那一季末表格保留")
	t.eq(Run.owned_count(s), owned, "原牌回到牌堆，拥有数不变（表上是复制品）")
	t.done()


func test_save_roundtrip_new_fields(t) -> void:
	var s := fresh()
	s = Run.place(s, give(s, "charity"), 3).state
	s = Run.recalc(s).state
	t.ok(s.last_rating > 0.0, "有合规牌时评级 > 0")
	if s.phase == RunState.Phase.PLAY:
		s = Run.place(s, give(s, "retail"), 3).state   # 覆盖 → cov.ticks
	var back := SaveCodec.from_json(SaveCodec.to_json(s), data)
	t.ok(back != null, "读回：" + SaveCodec.last_error)
	if back != null:
		t.eq(back.board_ticks, s.board_ticks, "board_ticks 往返")
		t.eq(back.last_rating, s.last_rating, "last_rating 往返")
		t.eq(back.hash(), s.hash(), "hash 一致")
	t.done()
