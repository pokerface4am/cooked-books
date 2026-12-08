extends RefCounted
## bot：候选枚举（数量、增量 = 全量 = Run 实际结果）、贪心选择规则、诚实 / 随机 bot 性质、play_run 整局无 error。

const SIM_MAIN := "res://src/bot/sim_main.gd"

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_bots：GameData 加载失败：" + data.last_error)


func ci(id: String) -> int:
	return data.cards.index_of(id)


func fresh(seed: int = 1, params: Dictionary = {}) -> RunState:
	return Run.new_run(data, seed, "standard", params)


## 把手牌换成指定牌（新 uid）。
func set_hand(s: RunState, ids: Array) -> void:
	s.hand = []
	for id in ids:
		s.hand.append(s.new_card(ci(id)))


## 随机摆一个「回合开始」的局面：随机盘面（含幻影）、随机 3~4 张手牌、随机嫌疑 / 已用重算 / 宏。
func random_state(rng: Rng, params: Dictionary) -> RunState:
	var s := fresh(1 + rng.next_int(1000), params)
	var n_cards := data.cards.count()
	for i in Evaluator.N:
		var r := rng.next_float()
		if r < 0.45:
			s.set_cell(i, rng.next_int(n_cards), s.next_uid, -1, false)
			s.next_uid += 1
		elif r < 0.5:
			s.set_cell(i, ci("retail"), s.next_uid, -1, true)
			s.next_uid += 1
	s.hand = []
	for _k in 3 + rng.next_int(2):
		s.hand.append(s.new_card(rng.next_int(n_cards)))
	s.suspicion = rng.next_int(60)
	s.recalcs_used = rng.next_int(4)
	s.season_idx = rng.next_int(data.season_count())
	var macros := PackedStringArray()
	for id in data.macro_ids:
		if rng.next_float() < 0.3:
			macros.append(id)
	s.macros = macros
	return s


# ---------------- 枚举 ----------------

func test_enum_count(t) -> void:
	var s := fresh(1)
	var e := Enumerator.new()
	var rules := Run.rules_for(s)
	set_hand(s, ["retail", "markup", "rowsum"])
	t.eq(e.run(s, rules), 1201, "3 张不同牌：1 + 60 + 3×20×19")
	set_hand(s, ["retail", "retail", "markup"])
	t.eq(e.run(s, rules), 1 + 40 + 190 + 380, "同 id 手牌去重：单放 2×20，双放 (retail,retail) 190 + (retail,markup) 380")
	set_hand(s, ["inflate", "retail", "markup"])
	t.eq(e.run(s, rules, true), 1 + 40 + 380, "跳过假账手牌")
	set_hand(s, ["retail", "markup", "rowsum", "compound"])
	t.eq(e.run(s, rules), 1 + 80 + 6 * 380, "4 张手牌（多开窗口）")
	set_hand(s, [])
	t.eq(e.run(s, rules), 1, "没有手牌：只有不放")
	# place_min = 1：没有「不放」；place_min = 2：只有双放
	var s1 := fresh(1, {"place_min": 1})
	set_hand(s1, ["retail", "markup", "rowsum"])
	t.eq(e.run(s1, Run.rules_for(s1)), 60 + 3 * 380, "place_min=1")
	var s2 := fresh(1, {"place_min": 2})
	set_hand(s2, ["retail", "markup", "rowsum"])
	t.eq(e.run(s2, Run.rules_for(s2)), 3 * 380, "place_min=2")
	# 候选描述：第 0 个是不放，第 1 个是第 0 张手牌放 0 格，双放的两格不同
	set_hand(s, ["retail", "markup", "rowsum"])
	var n := e.run(s, rules)
	t.eq([e.hand_a[0], e.hand_b[0]], [-1, -1], "第 0 个候选 = 不放")
	t.eq([e.hand_a[1], e.cell_a[1], e.hand_b[1]], [0, 0, -1], "第 1 个候选 = 手牌 0 放 A1")
	var distinct := true
	for i in n:
		if e.hand_b[i] >= 0 and (e.cell_a[i] == e.cell_b[i] or e.hand_a[i] == e.hand_b[i]):
			distinct = false
	t.ok(distinct, "双放：两格不同、两张手牌不同")
	t.done()


## 增量版与全量版逐候选完全一致（多种规则 / 宏 / 参数组合，远多于 500 个候选）。
func test_incremental_equals_full(t) -> void:
	var rng := Rng.new(20261015)
	var variants := [{}, {"clean_mode": "by_ref", "susp_value_div": 500},
		{"profit_scope": "last_row_col", "clean_mode": "by_ref", "noref_clean": "none"},
		{"board_keep": "year", "susp_value_div": 250}]
	var inc := Enumerator.new()
	var full := Enumerator.new()
	full.incremental = false
	var compared := 0
	var mismatches := 0
	for round in 12:
		var s := random_state(rng, variants[round % variants.size()])
		var rules := Run.rules_for(s)
		var n := inc.run(s, rules)
		var m := full.run(s, rules)
		t.eq(n, m, "第 %d 轮候选数相同" % round)
		for i in mini(n, m):
			compared += 1
			if inc.ticks[i] != full.ticks[i] or inc.susp_after[i] != full.susp_after[i] \
					or inc.hand_a[i] != full.hand_a[i] or inc.cell_a[i] != full.cell_a[i] \
					or inc.hand_b[i] != full.hand_b[i] or inc.cell_b[i] != full.cell_b[i]:
				if mismatches < 5:
					t.ok(false, "第 %d 轮候选 %d：增量 %s/%d vs 全量 %s/%d"
						% [round, i, inc.ticks[i], inc.susp_after[i], full.ticks[i], full.susp_after[i]])
				mismatches += 1
	t.eq(mismatches, 0, "增量与全量不一致的候选数")
	t.ok(compared >= 500, "比较了 %d 个候选（≥ 500）" % compared)
	t.done()


## 500 个随机候选：枚举器给出的 {tick, susp_after} 与真的 Run.place × n + Run.recalc 后的 last_tick / suspicion 完全一致。
func test_enum_matches_run(t) -> void:
	var rng := Rng.new(777)
	var variants := [{}, {"clean_mode": "by_ref", "susp_value_div": 500}, {"profit_scope": "last_row_col"}]
	var e := Enumerator.new()
	var checked := 0
	var bad := 0
	var round := 0
	while checked < 500:
		var s := random_state(rng, variants[round % variants.size()])
		round += 1
		var n := e.run(s, Run.rules_for(s))
		for _k in 25:
			var i := rng.next_int(n)
			var cur := s
			var ok := true
			for p in e.placements_of(i, s):
				var r := Run.place(cur, BotBase._hand_index(cur, p), int(p["cell"]))
				ok = ok and r.ok
				cur = r.state
			var r2 := Run.recalc(cur)
			ok = ok and r2.ok
			checked += 1
			# 审计季达标进商店时嫌疑清零（出局判定在清零之前，枚举给的是清零前的值）
			var want: int = e.susp_after[i]
			if r2.state.phase == RunState.Phase.SHOP and data.is_audit_season(s.season_idx):
				want = 0
			if not ok or r2.state.last_tick != e.ticks[i] or r2.state.suspicion != want:
				if bad < 5:
					t.ok(false, "候选 %d：Run %s/%d vs 枚举 %s/%d (ok=%s)"
						% [i, r2.state.last_tick, r2.state.suspicion, e.ticks[i], e.susp_after[i], ok])
				bad += 1
	t.eq(bad, 0, "与 Run 实际结果不一致的候选数（共 %d）" % checked)
	t.done()


# ---------------- 贪心选择规则 ----------------

func _fake_enum(ticks: Array, susps: Array) -> Enumerator:
	var e := Enumerator.new()
	for i in ticks.size():
		e.ticks[i] = float(ticks[i])
		e.susp_after[i] = int(susps[i])
	e.count = ticks.size()
	return e


func test_greedy_choose(t) -> void:
	var e := _fake_enum([10, 500, 600, 700], [0, 30, 20, 95])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 450.0, 100, 10.0, 4), 2, "有达标候选：选嫌疑最小的达标者")
	e = _fake_enum([10, 600, 600], [0, 20, 20])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 450.0, 100, 10.0, 4), 1, "达标者同嫌疑同 tick：取枚举靠前")
	e = _fake_enum([10, 500, 900], [0, 20, 20])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 450.0, 100, 10.0, 4), 2, "达标者同嫌疑：tick 大者")
	e = _fake_enum([10, 700], [0, 100])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 500.0, 100, 10.0, 4), 0, "达标但嫌疑 ≥ 阈值（会先出局）不算达标")
	e = _fake_enum([100, 900, 500], [0, 95, 80])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 1e9, 100, 10.0, 4), 2, "约束 susp ≤ 阈值 − 余量：不选超线的 900")
	e = _fake_enum([100, 900, 500], [0, 90, 80])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 1e9, 100, 10.0, 4), 1, "恰好等于阈值 − 余量算满足")
	e = _fake_enum([100, 900, 500], [0, 95, 80])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 1e9, 100, 0.0, 4), 1, "余量 0 时 95 < 100 可选")
	e = _fake_enum([100, 900, 50], [95, 99, 95])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 1e9, 100, 10.0, 4), 0, "全部超线：嫌疑最小，再 tick 最大")
	e = _fake_enum([300, 300], [0, 0])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 1e9, 100, 10.0, 1), 0, "完全平手取枚举靠前")
	e = _fake_enum([], [])
	t.eq(BotGreedy.choose(e, 0, 0.0, 1e9, 100, 10.0, 4), -1, "没有候选")
	# 计划阈值（审计感知）：约束用 plan_thr − 余量，达标判断仍用当季 threshold
	e = _fake_enum([100, 900, 500], [0, 85, 70])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 1e9, 100, 10.0, 4, 80), 2, "plan 80：85 > 70 超线，选 70")
	t.eq(BotGreedy.choose(e, e.count, 0.0, 1e9, 100, 10.0, 4, -1), 1, "plan < 0 时同 threshold：85 ≤ 90 可选")
	e = _fake_enum([10, 700], [0, 95])
	t.eq(BotGreedy.choose(e, e.count, 0.0, 500.0, 100, 10.0, 4, 80), 1, "达标判断只看当季阈值：95 < 100 仍算达标")
	t.done()


func test_plan_threshold(t) -> void:
	var s := fresh(2)   # 标准档：普通 100，审计季 80
	s.audit_rule = "row1"   # 不改阈值、不加嫌疑的审计规则，避免依赖种子抽到哪条
	for k in [0, 1, 2, 3]:
		s.season_idx = k
		t.eq(BotGreedy.plan_threshold(s, Run.rules_for(s)), 80, "第 1 年第 %d 季：看到审计季 1 的 80" % k)
	s.season_idx = 4
	t.eq(BotGreedy.plan_threshold(s, Run.rules_for(s)), 80, "第 2 年首季：看到审计季 2 的 80")
	s.macros = PackedStringArray(["offshore"])
	t.eq(BotGreedy.plan_threshold(s, Run.rules_for(s)), 100, "离岸账户：(100+25)×0.8")
	s.macros = PackedStringArray(["extaudit"])
	t.eq(BotGreedy.plan_threshold(s, Run.rules_for(s)), 100, "外部审计师：审计季不打折")
	var st := Run.new_run(data, 2, "strict", {})
	st.audit_rule = "row1"
	t.eq(BotGreedy.plan_threshold(st, Run.rules_for(st)), 56, "严格：80×0.7")
	var lo := Run.new_run(data, 2, "loose", {})
	lo.audit_rule = "row1"
	lo.season_idx = 6
	t.eq(BotGreedy.plan_threshold(lo, Run.rules_for(lo)), 104, "宽松第 6 季：130×0.8")
	t.done()


## 真实局面（标准档第 1 年：计划阈值 = 审计季 1 的 80，约束 ≤ 70）：
## 嫌疑 66 时放虚增收入会到 72 > 70，贪心不放它；嫌疑 0 时它是最大产值，贪心会放。
## 有公益捐赠对冲时（68 + 6 − 6 = 68 ≤ 70）则可以一起放。
func test_greedy_respects_margin(t) -> void:
	var s := fresh(3)
	set_hand(s, ["inflate", "retail", "charity"])
	s.suspicion = 68
	var g0 := BotGreedy.new()
	var plan0 := g0.decide_turn(s)
	t.eq(plan0.size(), 2, "有对冲时放两张")
	t.eq(g0.enumerator.susp_after[g0.last_choice], 68, "虚增 + 公益：68")
	set_hand(s, ["inflate", "retail", "markup"])
	s.season_idx = 2   # 目标 2000：本回合任何候选都达不到，走「约束内评分」分支
	s.suspicion = 66
	var g := BotGreedy.new()
	var plan := g.decide_turn(s)
	var cards := []
	for p in plan:
		cards.append(data.cards.id_of(int(s.hand[int(p["hand_index"])]["card"])))
	t.ok(not cards.has("inflate"), "嫌疑 66 + 6 > 80 − 10：普通季也按审计季阈值留余量，不放虚增收入（实际 %s）" % str(cards))
	t.ok(g.enumerator.susp_after[g.last_choice] <= 70, "选中候选满足计划约束")
	s.suspicion = 64
	plan = g.decide_turn(s)
	cards = []
	for p in plan:
		cards.append(data.cards.id_of(int(s.hand[int(p["hand_index"])]["card"])))
	t.ok(cards.has("inflate"), "嫌疑 64 + 6 = 70 恰好在线上：放虚增收入（实际 %s）" % str(cards))
	s.suspicion = 0
	plan = g.decide_turn(s)
	cards = []
	for p in plan:
		cards.append(data.cards.id_of(int(s.hand[int(p["hand_index"])]["card"])))
	t.ok(cards.has("inflate"), "嫌疑 0：放虚增收入（实际 %s）" % str(cards))
	# 达标时：已差 10 就达标，选嫌疑最小的达标候选（不放假账也能达标 → 不放假账）
	s.season_profit = float(Run.quota(s)) - 10.0
	plan = g.decide_turn(s)
	t.eq(g.enumerator.susp_after[g.last_choice], 0, "能清白达标时选嫌疑最小（0）")
	t.ok(s.season_profit + g.enumerator.ticks[g.last_choice] >= float(Run.quota(s)), "选中的候选达标")
	t.done()


func test_greedy_shop(t) -> void:
	var s := fresh(5)
	s.phase = RunState.Phase.SHOP
	s.discard.append_array(s.hand)
	s.hand = []
	s.shop = {"cards": [ci("retail"), ci("subsidy"), ci("annual")], "card_taken": -1,
		"macros": ["round10", "windows"], "macro_taken": "", "deleted_uid": -1, "deleted_card": -1}
	var g := BotGreedy.new()
	var d := g.decide_shop(s)
	t.eq(d["card_index"], 1, "稀有度 R > U > C")
	t.eq(d["macro_id"], "windows", "宏按偏好表")
	t.eq(d["delete_uid"], BotBase.owned_uid_of(s, "charity"), "删公益捐赠")
	t.ok(int(d["delete_uid"]) >= 0, "起始牌组有公益捐赠")
	# 全是合规牌、已拥有 ≥ 2 张合规牌：跳过
	s.deck.append(s.new_card(ci("auditfee")))
	s.shop["cards"] = [ci("charity"), ci("auditfee"), ci("shredder")]
	t.eq(g.decide_shop(s)["card_index"], -1, "全合规且已有 2 张合规：不拿")
	# 诚实：不拿假账、先删虚增收入
	var h := BotHonest.new()
	s.shop["cards"] = [ci("inflate"), ci("selfdeal"), ci("retail")]
	var dh := h.decide_shop(s)
	t.eq(dh["card_index"], 2, "诚实不拿假账牌")
	t.eq(dh["delete_uid"], BotBase.owned_uid_of(s, "inflate"), "诚实先删虚增收入")
	s.shop["cards"] = [ci("inflate"), ci("selfdeal")]
	t.eq(h.decide_shop(s)["card_index"], -1, "只有假账牌：诚实不拿")
	t.eq(g.decide_shop(s)["card_index"], 1, "贪心照拿（R）")
	t.done()


# ---------------- 整局 ----------------

func test_honest_never_fake(t) -> void:
	var h := BotHonest.new()
	var fakes := 0
	var errors := 0
	var rows := 0
	for seed in range(1, 21):
		var log: Array = []
		var s := BotBase.play_run(h, data, seed, "standard", {}, log)
		errors += int(s.end_reason == "error")
		fakes += int(s.stats["fakes_placed"])
		rows += log.size()
		for row in log:
			if row["role"] == "fake":
				fakes += 1
	t.eq(errors, 0, "20 局无 error")
	t.eq(fakes, 0, "诚实 bot 从不放假账牌")
	t.ok(rows > 0, "有放牌记录（%d 行）" % rows)
	t.done()


func test_random_reproducible(t) -> void:
	var a: Array = []
	var b: Array = []
	var s1 := BotBase.play_run(BotRandom.new(), data, 42, "standard", {}, a)
	var bot := BotRandom.new()
	BotBase.play_run(bot, data, 7, "standard", {}, [])   # 同一实例先跑别的种子，不应影响
	var s2 := BotBase.play_run(bot, data, 42, "standard", {}, b)
	t.eq(s1.hash(), s2.hash(), "同种子终局状态相同")
	t.eq(a, b, "同种子放牌记录相同")
	var c: Array = []
	BotBase.play_run(BotRandom.new(), data, 43, "standard", {}, c)
	t.ok(a != c, "不同种子不同")
	t.done()


func test_greedy_deterministic(t) -> void:
	var a: Array = []
	var b: Array = []
	var s1 := BotBase.play_run(BotGreedy.new(), data, 11, "standard", {}, a)
	var s2 := BotBase.play_run(BotGreedy.new(), data, 11, "standard", {}, b)
	t.eq(s1.hash(), s2.hash(), "贪心同种子终局相同")
	t.eq(a, b, "贪心同种子放牌记录相同")
	t.done()


## 三种 bot × 多种结构参数 × 难度：整局跑完无 error，结局合法，placements 行字段齐全。
func test_play_run_no_error(t) -> void:
	var variants := [{}, {"clean_mode": "by_ref", "susp_value_div": 500}, {"board_keep": "year"},
		{"profit_scope": "last_row_col"}, {"place_min": 1}, {"place_min": 2}]
	var bots := [BotGreedy.new(), BotHonest.new(), BotRandom.new()]
	var errors := 0
	var bad_reason := 0
	var bad_row := 0
	var games := 0
	for vi in variants.size():
		for bot in bots:
			for k in 2:
				var log: Array = []
				var diff: String = ["standard", "strict", "loose"][(vi + k) % 3]
				var s := BotBase.play_run(bot, data, 100 + vi * 10 + k, diff, variants[vi], log)
				games += 1
				errors += int(s.end_reason == "error")
				if not ["win", "suspicion", "quota"].has(s.end_reason) or s.phase != RunState.Phase.END:
					bad_reason += 1
				for row in log:
					if int(row["cell"]) < 0 or int(row["cell"]) >= 20 or not BotBase.ROLE_NAMES.has(row["role"]):
						bad_row += 1
	t.eq(errors, 0, "%d 局无 error" % games)
	t.eq(bad_reason, 0, "结局都是 win/suspicion/quota")
	t.eq(bad_row, 0, "placements 行字段合法")
	t.done()


## 出错的局：play_run 不崩，返回 end_reason=error。
func test_play_run_error_path(t) -> void:
	print("       [预期] 下面 2 条 ERROR（格 99 越界、未知难度 nightmare）是本测试故意触发的")
	var s :=BotBase.play_run(_BadBot.new(), data, 1, "standard", {}, [])
	t.eq(s.end_reason, "error", "非法放牌 → error")
	t.eq(s.phase, RunState.Phase.END, "END")
	t.ok(not s.won, "不算胜")
	var s2 := BotBase.play_run(BotGreedy.new(), data, 1, "nightmare", {}, [])
	t.eq(s2.end_reason, "error", "开局失败 → error")
	t.done()


class _BadBot:
	extends BotBase

	func decide_turn(_s: RunState) -> Array:
		return [{"hand_index": 0, "cell": 99}]


# ---------------- sim_main 辅助 ----------------

func test_sim_main_helpers(t) -> void:
	var sm = load(SIM_MAIN)
	t.ok(sm != null, "sim_main.gd 可加载")
	t.eq(sm._num(72320.0), "72320", "整数值不带小数")
	t.eq(sm._num(209328.24), "209328.24", "小数")
	t.eq(sm._num(2.5e20).to_float(), 2.5e20, "极大值可解析回原值")
	t.eq(sm._csv("a;b"), "a;b", "无逗号不加引号")
	t.eq(sm._csv("x,\"y\""), "\"x,\"\"y\"\"\"", "逗号 / 引号转义")
	var p: Dictionary = sm._load_params("res://data/params.json")
	t.eq(p.get("profile"), "season_all_0_global", "默认 profile")
	t.eq(p["params"]["greedy_margin"], 10.0, "greedy_margin")
	var a: Dictionary = sm._parse_args(PackedStringArray(["--bot=greedy", "--out-dir=D:\\x\\y", "--tag=a_b"]))
	t.eq(a, {"bot": "greedy", "out-dir": "D:\\x\\y", "tag": "a_b"}, "参数解析")
	t.ok(sm._safe_tag("greedy_p0_s01") and not sm._safe_tag("a b") and not sm._safe_tag(""), "tag 校验")
	t.done()
