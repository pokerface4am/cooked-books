extends RefCounted
## Achievements（M6）：每个成就一正一反（直接摆终局 RunState）、already 过滤、未结束 / error 局、奖励表完整性。

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_achievements：GameData 加载失败：" + data.last_error)


## 终局状态：默认标准档、第 season 季结束；won = 通关（season 置为最后一季）。
func ended(season: int, won: bool, diff: String = "standard") -> RunState:
	var s := Run.new_run(data, 1, diff, {})
	s.phase = RunState.Phase.END
	s.season_idx = data.season_count() - 1 if won else season
	s.won = won
	s.end_reason = "win" if won else "quota"
	return s


func met(id: String, s: RunState, hist: Dictionary = {}) -> bool:
	return Achievements.is_met(s, hist, data.achievements[id])


func test_table_loaded(t) -> void:
	t.eq(data.achievement_ids.size(), 12, "成就 12 条")
	for id in ["reach_audit1", "pass_audit1", "runs_3", "first_bust", "cell_1e6", "cell_1e9", "first_win",
			"win_standard", "win_strict", "no_fake_win", "susp90_win", "macro4"]:
		t.ok(data.achievements.has(id), "有成就 " + id)
	t.eq(data.achievement_name("first_win", "en"), "Annual Report", "成就英文名")
	t.done()


func test_reach_and_pass(t) -> void:
	t.ok(met("reach_audit1", ended(3, false)), "死在审计季 1 也算走到")
	t.ok(not met("reach_audit1", ended(2, false)), "死在第 3 季：没走到")
	t.ok(met("pass_audit1", ended(4, false)), "死在第 4 季 = 通过了审计季 1")
	t.ok(not met("pass_audit1", ended(3, false)), "死在审计季 1：没通过")
	t.ok(met("pass_audit1", ended(0, true)), "通关当然通过")
	t.done()


func test_runs_started(t) -> void:
	var s := ended(0, false)
	t.ok(met("runs_3", s, {"runs_started": 3}), "开过 3 局（含本局）")
	t.ok(met("runs_3", s, {"runs_started": 10}), "更多也算")
	t.ok(not met("runs_3", s, {"runs_started": 2}), "2 局不够")
	t.ok(not met("runs_3", s, {}), "缺键按 0")
	t.done()


func test_first_bust(t) -> void:
	t.ok(met("first_bust", ended(3, false)), "审计季 1 没达标出局")
	var sus := ended(7, false)
	sus.end_reason = "suspicion"
	t.ok(met("first_bust", sus), "审计季 2 嫌疑出局")
	t.ok(not met("first_bust", ended(2, false)), "普通季出局不算")
	t.ok(not met("first_bust", ended(0, true)), "通关（最后一季是审计季）不算")
	t.done()


func test_max_cell(t) -> void:
	var s := ended(1, false)
	s.stats["max_cell"] = 3e5
	t.ok(met("cell_1e6", s), "恰好 3e5")
	t.ok(not met("cell_1e9", s), "3e5 不够 1e9")
	s.stats["max_cell"] = 299999.0
	t.ok(not met("cell_1e6", s), "299999 不够")
	s.stats["max_cell"] = 2e9
	t.ok(met("cell_1e9", s), "2e9 ≥ 1e9")
	t.done()


func test_wins_by_difficulty(t) -> void:
	t.ok(met("first_win", ended(0, true, "loose")), "宽松通关 → first_win")
	t.ok(not met("first_win", ended(7, false)), "最后一季出局不算通关")
	t.ok(met("win_standard", ended(0, true, "standard")), "标准通关")
	t.ok(met("win_standard", ended(0, true, "strict")), "严格通关也算「标准或更难」")
	t.ok(not met("win_standard", ended(0, true, "loose")), "宽松通关不算 win_standard")
	t.ok(met("win_strict", ended(0, true, "strict")), "严格通关")
	t.ok(not met("win_strict", ended(0, true, "standard")), "标准通关不算 win_strict")
	t.done()


func test_no_fake_win(t) -> void:
	var s := ended(0, true)
	s.stats["fakes_placed"] = 0
	t.ok(met("no_fake_win", s), "0 张假账通关")
	s.stats["fakes_placed"] = 1
	t.ok(not met("no_fake_win", s), "放过 1 张就不算")
	var lost := ended(5, false)
	lost.stats["fakes_placed"] = 0
	t.ok(not met("no_fake_win", lost), "没通关不算")
	t.done()


func test_susp90_win(t) -> void:
	var s := ended(0, true)
	s.stats["max_susp_ratio"] = 0.9
	t.ok(met("susp90_win", s), "恰好 90%")
	s.stats["max_susp_ratio"] = 0.89
	t.ok(not met("susp90_win", s), "89% 不够")
	var lost := ended(7, false)
	lost.stats["max_susp_ratio"] = 1.2
	t.ok(not met("susp90_win", lost), "嫌疑爆了出局不算")
	t.done()


func test_macro4(t) -> void:
	var s := ended(7, false)
	s.macros = PackedStringArray(["freeze", "overtime", "windows", "sprint"])
	t.ok(met("macro4", s), "4 个宏（出局局也算）")
	s.macros = PackedStringArray(["freeze", "overtime", "windows"])
	t.ok(not met("macro4", s), "3 个不够")
	t.done()


func test_evaluate_filter_and_guards(t) -> void:
	var s := ended(0, true, "strict")
	s.stats["fakes_placed"] = 0
	s.stats["max_cell"] = 5e6
	var got := Achievements.evaluate(s, {"runs_started": 1})
	t.eq(got, PackedStringArray(["reach_audit1", "pass_audit1", "cell_1e6", "first_win", "win_standard",
		"win_strict", "no_fake_win"]), "严格档诚实通关：成就表顺序返回这 7 个")
	var again := Achievements.evaluate(s, {"runs_started": 1}, got)
	t.eq(again.size(), 0, "already 全部过滤后不再返回")
	var part := Achievements.evaluate(s, {}, PackedStringArray(["first_win"]))
	t.ok(not part.has("first_win") and part.has("win_strict"), "只过滤 already 里的")
	var playing := Run.new_run(data, 1, "standard", {})
	t.eq(Achievements.evaluate(playing, {"runs_started": 99}).size(), 0, "未结束的局不判定")
	var err := ended(3, false)
	err.end_reason = "error"
	t.eq(Achievements.evaluate(err, {"runs_started": 99}).size(), 0, "error 局不判定")
	t.done()


func test_max_susp_ratio_tracked(t) -> void:
	var s := Run.new_run(data, 5, "standard", {})
	t.near(float(s.stats["max_susp_ratio"]), 0.0, 0.0, "开局 0")
	var k := -1
	for i in s.hand.size():
		if data.cards.role(int(s.hand[i]["card"])) == CardDB.Role.FAKE:
			k = i
	if k < 0:
		s.hand.append(s.new_card(data.cards.index_of("inflate")))
		k = s.hand.size() - 1
	s = Run.place(s, k, 0).state
	var thr := Run.threshold(s)
	s = Run.recalc(s).state
	t.ok(s.suspicion > 0, "放了假账有嫌疑")
	t.near(float(s.stats["max_susp_ratio"]), float(s.suspicion) / float(thr), 1e-12, "嫌疑 / 当季阈值")
	t.done()


func test_rewards_cover_all_locked(t) -> void:
	var all := Achievements.rewards(data, data.achievement_ids)
	t.eq((all["cards"] as PackedStringArray).size(), 18, "成就合计解锁 18 张牌（+ 规则扩展 6 张）")
	t.eq((all["macros"] as PackedStringArray).size(), 6, "成就合计解锁 6 个宏（+ 长期挂账）")
	var locked := 0
	for i in data.cards.count():
		if not data.cards.is_starter(i):
			locked += 1
	t.eq(locked, 18, "锁定牌 18 张")
	for id in data.achievement_ids:
		var r := Achievements.rewards(data, PackedStringArray([id]))
		t.ok((r["cards"] as PackedStringArray).size() + (r["macros"] as PackedStringArray).size() > 0,
			"成就 %s 至少解锁一样东西" % id)
	var fw := Achievements.rewards(data, PackedStringArray(["first_win"]))
	t.eq(fw["cards"], PackedStringArray(["cross", "related", "launder"]), "first_win → 交叉持股 + 关联交易 + 洗钱")
	t.eq(fw["macros"], PackedStringArray(["offshore"]), "first_win → 离岸账户")
	t.done()
