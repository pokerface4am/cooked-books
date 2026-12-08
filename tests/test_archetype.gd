extends RefCounted
## 流派识别（Archetype）：构造盘面逐类验证归因、七类之和 = 本次利润、标签 / 占比、跨季掩码、整局累计 = total_profit、存档往返。

var data := GameData.new()
var db: CardDB


func _init() -> void:
	if not data.load_dir():
		push_error("test_archetype：GameData 加载失败：" + data.last_error)
	db = data.cards


func board_of(cells: Dictionary) -> PackedInt32Array:
	var b := PackedInt32Array()
	b.resize(20)
	b.fill(-1)
	for k in cells:
		b[int(k)] = db.index_of(cells[k])
	return b


func env_of(susp: float, thr: float, audit: bool) -> EvalEnv:
	var e := EvalEnv.new()
	e.susp = susp
	e.thr = thr
	e.audit = audit
	return e


## 求值 + 评级 + 拆分，返回 {parts, tick}（tick 与 Run.recalc 同一公式）。
func split_of(b: PackedInt32Array, env: EvalEnv = null, rules: RuleSet = null, kept := PackedByteArray(),
		tick_mul: float = 1.0) -> Dictionary:
	var r := rules if rules != null else RuleSet.new()
	var v := PackedFloat64Array()
	v.resize(20)
	var h := PackedByteArray()
	h.resize(20)
	Evaluator.evaluate(b, db, r, v, h, 0, env)
	var rating := Evaluator.rating(b, db, r)
	var tick := Evaluator.profit(v, h, r) * (1.0 + rating) * tick_mul
	return {"parts": Archetype.split(b, v, h, db, r, env, kept, rating, tick_mul), "tick": tick, "values": v}


func sum_of(p: PackedFloat64Array) -> float:
	var s := 0.0
	for x in p:
		s += x
	return s


func test_basic_kinds(t) -> void:
	# A1 零售 20（基础）→ B1 加价 40（乘数链）→ C1 阶梯价 40 < 100 → ×1 = 40（条件）；D1 公益捐赠 0（基础，评级 +0.1）
	var r := split_of(board_of({0: "retail", 1: "markup", 2: "tier", 3: "charity"}))
	var p: PackedFloat64Array = r["parts"]
	t.near(p[Archetype.BASE], 20.0, 1e-9, "基础 = 零售 20 + 公益 0")
	t.near(p[Archetype.MUL], 40.0, 1e-9, "乘数链 = 加价 40")
	t.near(p[Archetype.COND], 40.0, 1e-9, "条件 = 阶梯价 40")
	t.near(p[Archetype.RATING], 10.0, 1e-9, "评级 = 100 × 0.1")
	t.near(sum_of(p), r["tick"], 1e-9, "七类之和 = 本次利润 110")
	t.near(r["tick"], 110.0, 1e-9, "本次利润 110")
	t.done()


func test_susp_kinds(t) -> void:
	var b := board_of({0: "launder", 5: "subsidy", 6: "bold"})
	var kl: float = db.ks[db.index_of("launder")]
	var bv: float = 150.0 * (db.k2s[db.index_of("bold")] + db.ks[db.index_of("bold")] * 0.5)   # 嫌疑 50 / 100
	var r := split_of(b, env_of(50, 100, false))
	var p: PackedFloat64Array = r["parts"]
	t.near(p[Archetype.SUSP], 30.0 * kl + bv, 1e-9, "嫌疑花费 = 洗钱 min(30,50)×k + 胆大（连续版，半满）")
	t.near(p[Archetype.BASE], 150.0, 1e-9, "补贴归基础")
	t.near(p[Archetype.RATING], (30.0 * kl + bv + 150.0) * 0.1, 1e-9, "洗钱是合规牌：评级 +0.1")
	r = split_of(b, env_of(1, 100, false))
	p = r["parts"]
	t.near(p[Archetype.SUSP], 1.0 * kl + 150.0 * (db.k2s[db.index_of("bold")] + db.ks[db.index_of("bold")] * 0.01),
		1e-9, "嫌疑 1：比例 > 0，胆大整格归嫌疑花费")
	r = split_of(b, env_of(0, 100, false))
	p = r["parts"]
	t.near(p[Archetype.MUL], 150.0 * db.k2s[db.index_of("bold")], 1e-9, "嫌疑 0：胆大未触发，归乘数链")
	t.near(p[Archetype.SUSP], 0.0, 1e-9, "嫌疑 0：洗钱 0")
	t.near(sum_of(p), r["tick"], 1e-9, "七类之和 = 本次利润")
	t.done()


func test_carry_neg_cond_kinds(t) -> void:
	var e := env_of(0, 100, true)
	e.ticks.resize(20)
	e.ticks[0] = 4
	var b := board_of({0: "rollover", 5: "baddebt", 6: "losscarry", 10: "subsidy", 11: "retail", 12: "yearend"})
	var kept := PackedByteArray()
	kept.resize(20)
	kept[11] = 1   # 零售是上季留下的（整年保留）
	var r := split_of(b, e, null, kept)
	var p: PackedFloat64Array = r["parts"]
	t.near(p[Archetype.CARRY], 120.0 + 20.0, 1e-9, "跨季 = 滚存 30×4 + 留下的零售 20")
	t.near(p[Archetype.NEG], 150.0, 1e-9, "负值 = 亏损抵税 60×2.5")
	var ye := db.index_of("yearend")
	t.near(p[Archetype.COND], 170.0 * db.ks[ye], 1e-9, "年终盘点审计季：(150+20)×k 归条件")
	t.near(p[Archetype.BASE], -60.0 + 150.0, 1e-9, "坏账 −60 与补贴归基础")
	t.near(sum_of(p), r["tick"], 1e-9, "七类之和 = 本次利润（含负值）")
	r = split_of(b, env_of(0, 100, false))
	p = r["parts"]
	t.near(p[Archetype.BASE], -60.0 + 150.0 + 20.0, 1e-9, "无掩码时零售归基础")
	t.near(p[Archetype.COND], 170.0 * db.k2s[ye], 1e-9, "平时年终盘点 ×k2 也归条件")
	t.done()


func test_scope_and_tick_mul(t) -> void:
	var b := board_of({0: "retail", 1: "markup", 5: "subsidy"})
	var rules := RuleSet.new()
	rules.profit_exclude_row = 0   # 抽查首行：第 1 行不计
	var r := split_of(b, null, rules, PackedByteArray(), 2.0)
	var p: PackedFloat64Array = r["parts"]
	t.near(p[Archetype.MUL], 0.0, 1e-9, "不计入利润的格不归因")
	t.near(p[Archetype.BASE], 300.0, 1e-9, "期末冲刺 ×2 乘到各类")
	t.near(sum_of(p), r["tick"], 1e-9, "七类之和 = 本次利润")
	rules = RuleSet.new()
	rules.profit_scope = RuleSet.PROFIT_LAST_ROW_COL
	b = board_of({0: "retail", 4: "rowsum", 19: "subsidy"})
	r = split_of(b, null, rules)
	t.near(sum_of(r["parts"]), r["tick"], 1e-9, "只算末行 + E 列时七类之和 = 本次利润")
	t.done()


func test_label_and_shares(t) -> void:
	t.eq(Archetype.label([100.0, 10.0, 30.0, 5.0, 0.0, 0.0, 0.0]), "cond", "基础最大也不选基础：取六类最大")
	t.eq(Archetype.label([100.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]), "base", "六类全 0 → base")
	t.eq(Archetype.label([100.0, 20.0, 20.0, 0.0, 0.0, 0.0, 0.0]), "mul", "平手取下标小的")
	var sh := Archetype.shares([50.0, 25.0, 25.0, 0.0, 0.0, 0.0, 0.0])
	t.near(sh[Archetype.MUL], 0.25, 1e-12, "占比 = 该类 / 七类之和")
	t.eq(Archetype.shares([-5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])[0], 0.0, "总和 ≤ 0 时全 0")
	var acc := Archetype.accumulate(null, PackedFloat64Array([1, 2, 3, 4, 5, 6, 7]))
	t.eq(acc, [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0], "缺省累计从 0 起")
	t.eq(Archetype.accumulate(acc, PackedFloat64Array([1, 1, 1, 1, 1, 1, 1]))[6], 8.0, "累加")
	t.done()


func test_kept_mask(t) -> void:
	var s := Run.new_run(data, 11, "standard", {})
	s.set_cell(3, db.index_of("retail"), s.next_uid, -1, false)
	s.set_cell(4, db.index_of("retail"), s.next_uid + 1, s.turn, false)
	s.set_cell(5, db.index_of("retail"), s.next_uid + 2, -1, true)
	t.eq(Archetype.kept_mask(s, Run.rules_for(s))[3], 0, "季末清表模式：没有跨季牌")
	s.macros = PackedStringArray(["carry"])
	var m := Archetype.kept_mask(s, Run.rules_for(s))
	t.eq([m[3], m[4], m[5]], [1, 0, 0], "长期挂账：只标上季留下的真牌（本回合放的、幻影不算）")
	t.done()


## 整局：每次重算后 Σarch == total_profit（相对误差 1e-9）；标签合法；存档往返保留 arch。
func test_run_totals(t) -> void:
	var bad := 0
	for seed in [3, 17, 42]:
		var s := BotBase.play_run(BotGreedy.new(), data, seed, "standard", {}, [])
		var acc: Array = s.stats["arch"]
		var tot := float(s.stats["total_profit"])
		var sm := 0.0
		for x in acc:
			sm += float(x)
		if absf(sm - tot) > 1e-9 * maxf(1.0, absf(tot)):
			bad += 1
			t.ok(false, "种子 %d：Σarch %s ≠ total_profit %s" % [seed, sm, tot])
		t.ok(Archetype.KEYS.has(Archetype.label(acc)), "种子 %d 标签 %s" % [seed, Archetype.label(acc)])
	t.eq(bad, 0, "七类累计之和 = total_profit")
	var s2 := Run.new_run(data, 5, "standard", {})
	s2 = Run.recalc(s2).state
	s2.stats["arch"] = [1.5, 2.0, 0.1, 0.0, 0.0, 3.0, -1.0]
	var back := SaveCodec.from_json(SaveCodec.to_json(s2), data)
	t.ok(back != null, "读回：" + SaveCodec.last_error)
	if back != null:
		t.eq(back.stats["arch"], s2.stats["arch"], "arch 往返")
		t.eq(back.hash(), s2.hash(), "hash 一致")
	var raw: Dictionary = SaveCodec.encode(s2)
	(raw["stats"] as Dictionary).erase("arch")
	var old := SaveCodec.decode(raw, data)
	t.ok(old != null and old.stats["arch"] == [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], "旧档缺 arch：补全 0")
	t.done()
