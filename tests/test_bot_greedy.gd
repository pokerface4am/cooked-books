extends RefCounted
## 贪心 bot 2026-10-17 收尾：长期挂账的宏偏好、跨季乘数、滚存增长项（Enumerator.bonus）与枚举一致性。

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_bot_greedy：GameData 加载失败：" + data.last_error)


func ci(id: String) -> int:
	return data.cards.index_of(id)


func _fake_enum(ticks: Array, susps: Array, bonus: Array) -> Enumerator:
	var e := Enumerator.new()
	for i in ticks.size():
		e.ticks[i] = float(ticks[i])
		e.susp_after[i] = int(susps[i])
		e.bonus[i] = float(bonus[i])
	e.count = ticks.size()
	return e


func test_choose_with_bonus(t) -> void:
	var e := _fake_enum([100, 90], [0, 0], [0, 50])
	t.eq(BotGreedy.choose(e, 2, 0.0, 1e9, 100, 10.0, 1), 1, "滚存增长 50：90 + 50 > 100")
	t.eq(BotGreedy.choose(e, 2, 0.0, 1e9, 100, 10.0, 1, -1, 1.0), 1, "跨季乘数 1：180 + 50 > 200")
	t.eq(BotGreedy.choose(e, 2, 0.0, 1e9, 100, 10.0, 1, -1, 10.0), 0, "跨季乘数 10：1100 > 990 + 50")
	e = _fake_enum([100, 600], [0, 0], [500, 0])
	t.eq(BotGreedy.choose(e, 2, 0.0, 500.0, 100, 10.0, 4), 1, "达标优先不看附加分")
	t.done()


func test_carry_next_recalcs(t) -> void:
	var s := Run.new_run(data, 4, "standard", {})
	s.audit_rule = "row1"
	t.eq(BotGreedy.carry_next_recalcs(s, Run.rules_for(s)), 0, "没有长期挂账：0")
	var pen: int = int(data.macros["carry"]["effect"].get("recalcs_add", 0))   # 长期挂账的重算代价
	s.macros = PackedStringArray(["carry"])
	t.eq(BotGreedy.carry_next_recalcs(s, Run.rules_for(s)), 4 + pen, "长期挂账、下季同年：下季 4 + 代价 次")
	s.macros = PackedStringArray(["carry", "overtime"])
	t.eq(BotGreedy.carry_next_recalcs(s, Run.rules_for(s)), 5 + pen, "加班文化：再 +1")
	s.season_idx = 3
	t.eq(BotGreedy.carry_next_recalcs(s, Run.rules_for(s)), 0, "审计季过后清表：0")
	t.done()


func test_macro_pref_carry(t) -> void:
	var s := Run.new_run(data, 5, "standard", {})
	s.phase = RunState.Phase.SHOP
	s.shop = {"cards": [ci("retail")], "card_taken": -1, "macros": ["sprint", "carry"], "macro_taken": "",
		"deleted_uid": -1, "deleted_card": -1}
	t.eq(BotGreedy.new().decide_shop(s)["macro_id"], "carry", "长期挂账排在期末冲刺前")
	s.shop["macros"] = ["carry", "offshore"]
	t.eq(BotGreedy.new().decide_shop(s)["macro_id"], "offshore", "离岸账户仍最优先")
	t.done()


## bonus = 盘面上滚存 k 之和 × accum_weight：放滚存的候选 +30w，覆盖掉已有滚存的候选 −30w；ticks 不受影响。
func test_enum_bonus(t) -> void:
	var s := Run.new_run(data, 6, "standard", {})
	s.set_cell(7, ci("rollover"), s.next_uid, -1, false)
	s.next_uid += 1
	s.hand = [s.new_card(ci("rollover")), s.new_card(ci("retail"))]
	var e := Enumerator.new()
	e.accum_weight = 2.0
	var n := e.run(s, Run.rules_for(s))
	var k: float = data.cards.ks[ci("rollover")]
	var bad := 0
	for i in n:
		var want := k   # 已有的那张
		for slot in [[e.hand_a[i], e.cell_a[i]], [e.hand_b[i], e.cell_b[i]]]:
			if slot[0] < 0:
				continue
			if int(s.hand[slot[0]]["card"]) == ci("rollover"):
				want += k
			if slot[1] == 7:
				want -= k
		if absf(e.bonus[i] - want * 2.0) > 1e-9:
			bad += 1
	t.eq(bad, 0, "%d 个候选的 bonus 与盘面滚存 k 之和 × 权重一致" % n)
	var e0 := Enumerator.new()
	e0.run(s, Run.rules_for(s))
	var same := true
	for i in n:
		same = same and e0.ticks[i] == e.ticks[i] and e0.bonus[i] == 0.0
	t.ok(same, "accum_weight 不影响 ticks；默认权重 0 时 bonus 全 0")
	t.done()
