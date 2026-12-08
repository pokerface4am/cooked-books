extends RefCounted
## Run / RunState：一局的状态机。测试里直接改 RunState 字段来摆局面（只在测试里这样做）。

const COL_LETTERS := "ABCDE"

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_run：GameData 加载失败：" + data.last_error)


static func cell(name: String) -> int:
	return (int(name.substr(1)) - 1) * Evaluator.COLS + COL_LETTERS.find(name[0])


func ci(id: String) -> int:
	return data.cards.index_of(id)


func fresh(seed: int = 1, params: Dictionary = {}, diff: String = "standard") -> RunState:
	return Run.new_run(data, seed, diff, params)


## 直接在格上摆一张「早先回合」的真牌（新 uid，不来自牌库）。
func put(s: RunState, name: String, id: String) -> int:
	var uid := s.next_uid
	s.next_uid += 1
	s.set_cell(cell(name), ci(id), uid, -1, false)
	return uid


func uids_of(pile: Array) -> Array:
	var out := []
	for c in pile:
		out.append(c["uid"])
	return out


## 所有牌实例 uid（牌库 + 弃牌 + 手牌 + 表上非幻影）。
func all_uids(s: RunState) -> Array:
	var out := uids_of(s.deck) + uids_of(s.discard) + uids_of(s.hand)
	for i in Evaluator.N:
		if s.board[i] >= 0 and s.board_phantom[i] == 0:
			out.append(s.board_uid[i])
	return out


## 摆到「本季利润差一点达标」然后重算，进商店。
func to_shop(s: RunState) -> RunState:
	var c := s.clone()
	c.season_profit = float(Run.quota(c)) - 1.0
	if c.board[cell("A3")] < 0:
		put(c, "A3", "retail")
	var r := Run.recalc(c)
	return r.state


# ---------------- 开局 ----------------

func test_new_run(t) -> void:
	var s := fresh(1)
	t.ok(s != null, "开局成功")
	t.eq(s.hand.size(), 3, "手牌 3")
	t.eq(s.deck.size(), 7, "牌库 7")
	t.eq(s.discard.size(), 0, "弃牌 0")
	t.eq(s.phase, RunState.Phase.PLAY, "PLAY")
	t.eq(s.season_idx, 0, "第 1 季")
	t.eq(s.turn, 0, "turn 0")
	t.ok(data.audit_ids.has(s.audit_rule), "已选本年审计规则")
	var u := all_uids(s)
	u.sort()
	t.eq(u, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], "10 张牌 uid 唯一")
	t.eq(s.params["place_min"], 0, "params 补全默认值")
	t.eq(Run.quota(s), 300, "季 1 目标")
	t.eq(Run.threshold(s), 100, "阈值")
	t.eq(Run.season_name(s), "第 1 季", "季名")
	var bad := Run.start(data, 1, "nightmare", {})
	t.ok(not bad.ok and bad.state == null, "未知难度被拒")
	var badp := Run.start(data, 1, "standard", {"place_min": 5})
	t.ok(not badp.ok and badp.error.find("place_min") >= 0, "非法 params 被拒")
	t.eq(fresh(1, {"board_keep": "year"}).params["board_keep"], "year", "合法 params 生效")
	t.done()


# ---------------- 放牌 / 换牌 / 拿回 ----------------

func test_place_swap_takeback_limit(t) -> void:
	var s := fresh(2)
	var h0: Dictionary = s.hand[0]
	var r1 := Run.place(s, 0, 0)
	t.ok(r1.ok, "放第 1 张")
	t.eq(r1.state.hand.size(), 2, "手牌剩 2")
	t.eq(r1.state.board[0], h0["card"], "A1 是这张牌")
	t.eq(r1.state.board_uid[0], h0["uid"], "uid 跟着上表")
	t.eq(s.hand.size(), 3, "入参不变：手牌")
	t.eq(s.board[0], -1, "入参不变：表格")
	var r2 := Run.place(r1.state, 0, 1)
	t.ok(r2.ok, "放第 2 张")
	var r3 := Run.place(r2.state, 0, 2)
	t.ok(not r3.ok, "第 3 张被拒")
	t.ok(r3.state == r2.state, "失败返回入参本身")
	var h_new: Dictionary = r2.state.hand[0]
	var r4 := Run.place(r2.state, 0, 0)
	t.ok(r4.ok, "放到本回合刚放的格 = 换牌，不计数")
	t.eq(r4.state.board_uid[0], h_new["uid"], "A1 换成新牌")
	t.eq(r4.state.hand.size(), 1, "旧牌回手牌")
	t.ok(uids_of(r4.state.hand).has(h0["uid"]), "回来的是 h0")
	t.eq(r4.state.turn_placements.size(), 2, "放置记录仍为 2")
	t.ok(not r4.state.turn_placements[1]["covered"], "换牌不算覆盖")
	var r5 := Run.take_back(r4.state, 1)
	t.ok(r5.ok, "拿回 B1")
	t.eq(r5.state.hand.size(), 2, "手牌 2")
	t.eq(r5.state.board[1], -1, "B1 空")
	t.eq(r5.state.turn_placements.size(), 1, "放置记录 1")
	t.ok(not Run.take_back(r5.state, 1).ok, "空格拿不回")
	t.ok(not Run.place(r5.state, 5, 3).ok, "手牌下标越界")
	t.ok(not Run.place(r5.state, 0, 20).ok, "格越界")
	t.ok(not Run.place(r5.state, 0, -1).ok, "格越界（负）")
	t.done()


func test_cover_to_discard_and_take_back_restores(t) -> void:
	var s := fresh(3)
	var r := Run.place(s, 0, 0)
	var u: int = r.state.board_uid[0]
	r = Run.recalc(r.state)
	t.eq(r.state.phase, RunState.Phase.PLAY, "仍在本季")
	t.eq(r.state.turn, 1, "下一回合")
	t.eq(r.state.board_turn[0], 0, "A1 是上一回合放的")
	var d0: int = r.state.discard.size()
	var r2 := Run.place(r.state, 0, 0)
	t.ok(r2.ok, "覆盖早先回合的牌")
	t.ok(uids_of(r2.state.discard).has(u), "被覆盖的牌进弃牌堆")
	t.eq(r2.state.discard.size(), d0 + 1, "弃牌 +1")
	t.ok(r2.state.turn_placements[0]["covered"], "记录 covered")
	t.ok(not Run.take_back(r.state, 0).ok, "早先回合的牌不能拿回")
	var r3 := Run.take_back(r2.state, 0)
	t.ok(r3.ok, "拿回覆盖者")
	t.eq(r3.state.board_uid[0], u, "被覆盖的牌复原（防止「覆盖再拿回」白拆假账牌）")
	t.eq(r3.state.board_turn[0], 0, "复原原来的 turn")
	t.ok(not uids_of(r3.state.discard).has(u), "复原后不在弃牌堆")
	t.eq(r3.state.discard.size(), d0, "弃牌数复原")
	t.done()


func test_place_min_rejects_empty_turn(t) -> void:
	var s := fresh(4, {"place_min": 1})
	var r := Run.recalc(s)
	t.ok(not r.ok, "place_min=1 时空回合重算被拒")
	t.ok(r.state == s, "返回入参")
	r = Run.recalc(Run.place(s, 0, 0).state)
	t.ok(r.ok, "放 1 张后可以重算")
	t.ok(Run.recalc(fresh(4)).ok, "place_min=0 时空回合可以重算")
	t.done()


# ---------------- 重算 ----------------

func test_recalc_matches_evaluator(t) -> void:
	var s := fresh(5)
	s.season_idx = 2   # 目标 2000，这张表 485 不会提前过季
	put(s, "A1", "retail")
	put(s, "B1", "markup")
	put(s, "C1", "overtime")
	put(s, "D1", "rowsum")
	put(s, "A2", "inflate")
	put(s, "B2", "auditfee")
	var rules := Run.rules_for(s)
	var vals := PackedFloat64Array()
	vals.resize(20)
	var hs := PackedByteArray()
	hs.resize(20)
	Evaluator.evaluate(s.board, data.cards, rules, vals, hs)
	# 2026-10-17 起本次利润 = Σ产值 × (1 + 评级)
	var p := Evaluator.profit(vals, hs, rules) * (1.0 + Evaluator.rating(s.board, data.cards, rules))
	var g := Suspicion.gain(s.board, vals, data.cards, rules)
	t.eq(Run.suspicion_preview(s), maxi(0, g), "嫌疑预览")
	var r := Run.recalc(s)
	t.ok(r.ok, "重算")
	var n := r.state
	t.near(n.season_profit, p, 1e-9, "季利润 = Evaluator.profit")
	t.near(n.last_tick, p, 1e-9, "本次利润")
	t.eq(n.suspicion, maxi(0, g), "嫌疑 = max(0, gain)")
	t.eq(n.values, vals, "格值一致")
	t.ok(n.revealed, "revealed")
	t.eq(n.recalcs_used, 1, "重算 1 次")
	t.eq(n.turn, 1, "turn 1")
	t.eq(n.hand.size(), 3, "抽新手牌 3")
	t.eq(n.discard.size(), 3, "旧手牌进弃牌堆")
	t.near(float(n.stats["total_profit"]), p, 1e-9, "统计总利润")
	t.near(float(n.stats["max_cell"]), 150.0, 0.0, "最大单格（虚增收入 150）")
	t.eq(n.turn_placements.size(), 0, "新回合放置记录清空")
	t.done()


func test_quota_reached_goes_to_shop(t) -> void:
	var s := fresh(6)
	s.season_profit = 290.0
	put(s, "A1", "retail")
	var hand_uids := uids_of(s.hand)
	var r := Run.recalc(s)
	t.eq(r.state.phase, RunState.Phase.SHOP, "达标进商店")
	t.eq(r.state.recalcs_used, 1, "第 1 次重算就提前过季")
	t.eq(r.state.hand.size(), 0, "手牌清空")
	for u in hand_uids:
		t.ok(uids_of(r.state.discard).has(u), "手牌进弃牌堆 uid=%d" % u)
	var cards: Array = r.state.shop["cards"]
	t.eq(cards.size(), 3, "三选一")
	t.ok(cards[0] != cards[1] and cards[1] != cards[2] and cards[0] != cards[2], "不重复")
	t.eq((r.state.shop["macros"] as Array).size(), 0, "第 1 季后不供应宏")
	t.done()


func test_four_misses_end_quota(t) -> void:
	var s := fresh(7)
	for k in 3:
		s = Run.recalc(s).state
		t.eq(s.phase, RunState.Phase.PLAY, "第 %d 次后仍在本季" % (k + 1))
	s = Run.recalc(s).state
	t.eq(s.phase, RunState.Phase.END, "第 4 次不达标出局")
	t.eq(s.end_reason, "quota", "原因 quota")
	t.ok(not s.won, "未胜")
	t.ok(not Run.recalc(s).ok, "结束后不能再重算")
	t.ok(not Run.place(s, 0, 0).ok, "结束后不能放牌")
	t.done()


func test_suspicion_end(t) -> void:
	var s := fresh(8)
	s.suspicion = 94
	put(s, "A1", "inflate")
	t.eq(Run.suspicion_preview(s), 100, "预览 94+6")
	var r := Run.recalc(s)
	t.eq(r.state.phase, RunState.Phase.END, "到阈值即出局（≥）")
	t.eq(r.state.end_reason, "suspicion", "原因 suspicion")
	# 嫌疑出局优先于达标
	var s2 := fresh(8)
	s2.suspicion = 99
	s2.season_profit = 299.0
	put(s2, "A1", "inflate")
	t.eq(Run.recalc(s2).state.end_reason, "suspicion", "先判出局再判达标")
	var s3 := fresh(8)
	s3.suspicion = 3
	put(s3, "A1", "charity")
	t.eq(Run.recalc(s3).state.suspicion, 0, "嫌疑钳 0")
	t.done()


# ---------------- 审计季 ----------------

func test_audit_pass_clears_suspicion(t) -> void:
	var s := fresh(9)
	s.season_idx = 3
	s.audit_rule = "rush"
	s.suspicion = 50
	s.season_profit = 3990.0
	put(s, "A3", "retail")
	t.eq(Run.threshold(s), 80, "审计季阈值 80")
	t.eq(Run.suspicion_preview(s), 55, "加急审计 +5")
	var r := Run.recalc(s)
	t.eq(r.state.phase, RunState.Phase.SHOP, "审计季达标进商店")
	t.eq(r.state.suspicion, 0, "通过审计嫌疑清零")
	t.eq((r.state.shop["macros"] as Array).size(), 2, "审计季 1 后供应 2 个宏")
	# 普通季达标不清零
	var n := fresh(9)
	n.suspicion = 30
	n.season_profit = 299.0
	put(n, "A1", "retail")
	t.eq(Run.recalc(n).state.suspicion, 30, "普通季达标嫌疑不清零")
	t.done()


## 两年的审计规则开局用同一 rng 连抽好：audit_rule = 第 1 年那条；第 2 年年初公示的就是 audit_rules[1]、不再耗 RNG。
## 旧存档（只有当年那条）到第 2 年年初才补抽一条（与改动前的 RNG 顺序一致）。
func test_audit_rules_drawn_at_start(t) -> void:
	t.eq(data.year_of(0), 0, "季 1 属第 1 年")
	t.eq(data.year_of(3), 0, "审计季 1 属第 1 年")
	t.eq(data.year_of(4), 1, "季 5 属第 2 年")
	t.eq(data.year_of(7), 1, "审计季 2 属第 2 年")
	for seed in [1, 7, 42, 2026]:
		var s := fresh(seed)
		t.eq(s.audit_rules.size(), 2, "种子 %d：开局定两年规则" % seed)
		t.ok(data.audit_ids.has(s.audit_rules[0]) and data.audit_ids.has(s.audit_rules[1]), "种子 %d：规则 id 合法" % seed)
		t.eq(s.audit_rule, s.audit_rules[0], "种子 %d：本年规则 = 第 1 年那条" % seed)
		var y2 := s.clone()
		y2.season_idx = 4
		var rng := Rng.new(99)
		var before := rng.get_state()
		Run._draw_rules(y2, rng, 2)
		t.eq(rng.get_state(), before, "种子 %d：已抽齐时不再耗 RNG" % seed)
		var started := y2.clone()
		Run._start_season(started, Rng.new(5))
		t.eq(started.audit_rule, s.audit_rules[1], "种子 %d：第 2 年年初公示 = 开局抽的第 2 条" % seed)
		t.eq(started.audit_rules, s.audit_rules, "种子 %d：audit_rules 不变" % seed)
		var legacy := y2.clone()
		legacy.audit_rules = PackedStringArray([s.audit_rule])
		Run._start_season(legacy, Rng.new(5))
		t.eq(legacy.audit_rules.size(), 2, "种子 %d：旧存档到第 2 年年初补抽一条" % seed)
		t.eq(legacy.audit_rule, legacy.audit_rules[1], "种子 %d：……并公示它" % seed)
	t.done()


func test_audit_rule_only_in_audit_season(t) -> void:
	var s := fresh(10)
	s.audit_rule = "tight"
	s.season_idx = 2
	t.eq(Run.recalcs_per_season(s), 4, "普通季 4 次")
	t.ok(not Run.is_audit(s), "季 3 不是审计季")
	s.season_idx = 3
	t.eq(Run.recalcs_per_season(s), 3, "审计季时间紧迫 3 次")
	t.ok(Run.is_audit(s), "审计季")
	var a := fresh(10)
	a.audit_rule = "row1"
	put(a, "A1", "retail")
	put(a, "A2", "retail")
	a.season_idx = 2
	t.near(Run.recalc(a).state.last_tick, 40.0, 0.0, "普通季第 1 行计入")
	a.season_idx = 3
	t.near(Run.recalc(a).state.last_tick, 20.0, 0.0, "审计季抽查首行：第 1 行不计")
	t.done()


func test_last_season_win(t) -> void:
	var s := fresh(11)
	s.season_idx = 7
	s.audit_rule = "rush"
	s.season_profit = 79990.0
	put(s, "A2", "retail")
	var r := Run.recalc(s)
	t.eq(r.state.phase, RunState.Phase.END, "最后一季达标结束")
	t.eq(r.state.end_reason, "win", "原因 win")
	t.ok(r.state.won, "won")
	t.done()


# ---------------- 商店 ----------------

func test_shop_flow(t) -> void:
	var s := fresh(12)
	s.season_idx = 1
	var owned_before := Run.owned_count(s)
	var sh := to_shop(s)
	t.eq(sh.phase, RunState.Phase.SHOP, "进商店")
	t.eq(Run.owned_count(sh), owned_before + 1, "摆上去的牌也算拥有")
	var offer: Array = sh.shop["macros"]
	t.eq(offer.size(), 2, "第 2 季后二选一宏")
	t.ok(not Run.shop_take_card(sh, 3).ok, "牌下标越界")
	t.ok(not Run.place(sh, 0, 0).ok, "商店阶段不能放牌")
	var r := Run.shop_take_card(sh, 0)
	r = Run.shop_take_card(r.state, 2)
	t.eq(r.state.shop["card_taken"], 2, "改选第 3 张")
	t.eq(Run.shop_untake_card(r.state).state.shop["card_taken"], -1, "取消")
	t.ok(not Run.shop_take_macro(r.state, "nope").ok, "不在供应里的宏被拒")
	r = Run.shop_take_macro(r.state, offer[1])
	t.eq(r.state.shop["macro_taken"], offer[1], "选宏")
	t.eq(Run.shop_untake_macro(r.state).state.shop["macro_taken"], "", "取消宏")
	var victim: int = r.state.deck[0]["uid"] if not r.state.deck.is_empty() else r.state.discard[0]["uid"]
	var rd := Run.shop_delete(r.state, victim)
	t.ok(rd.ok, "删牌")
	t.ok(not all_uids(rd.state).has(victim), "删掉了")
	t.ok(not Run.shop_delete(rd.state, all_uids(rd.state)[0]).ok, "每次商店只能删 1 张")
	t.ok(not Run.shop_delete(r.state, 99999).ok, "不存在的 uid 被拒")
	var taken_card: int = sh.shop["cards"][2]
	var nx := Run.shop_next(rd.state)
	t.ok(nx.ok, "进入下一季")
	var n := nx.state
	t.eq(n.season_idx, 2, "season_idx++")
	t.eq(n.phase, RunState.Phase.PLAY, "PLAY")
	t.ok(n.macros.has(offer[1]), "宏已加入")
	t.eq(Run.owned_count(n), owned_before + 1 - 1 + 1, "拥有牌数：+摆牌 −删 +领")
	var new_uid: int = n.next_uid - 1
	var found := false
	for c in n.deck + n.hand:
		if c["uid"] == new_uid and c["card"] == taken_card:
			found = true
	t.ok(found, "领的牌进了牌库（季初洗回）")
	t.eq(n.hand.size(), Run.rules_for(n).draw_count, "新季按规则抽牌（宏可能是多开窗口）")
	t.eq(n.shop, {}, "商店清空")
	t.ok(not n.revealed, "未重算")
	t.near(n.season_profit, 0.0, 0.0, "季利润清零")
	t.done()


func test_shop_deck_min(t) -> void:
	var sh := to_shop(fresh(13))
	# 只留 5 张：牌库截短
	var c := sh.clone()
	var extra := Run.owned_count(c) - 5
	c.deck = c.deck.slice(extra)
	t.eq(Run.owned_count(c), 5, "拥有 5 张")
	t.ok(not Run.can_delete(c), "不能删")
	t.ok(not Run.shop_delete(c, c.deck[0]["uid"]).ok, "等于下限时删牌被拒")
	var c6 := sh.clone()
	c6.deck = c6.deck.slice(extra - 1)
	t.eq(Run.owned_count(c6), 6, "拥有 6 张")
	t.ok(Run.shop_delete(c6, c6.deck[0]["uid"]).ok, "6 张可以删到 5")
	t.done()


func test_shop_macros_not_owned(t) -> void:
	var s := fresh(14)
	s.season_idx = 1
	var owned := data.macro_ids.duplicate()
	owned.remove_at(owned.find("sprint"))
	s.macros = owned
	var sh := to_shop(s)
	t.eq(sh.shop["macros"], ["sprint"], "只剩未拥有的那个")
	var s2 := fresh(14)
	s2.season_idx = 2
	t.eq((to_shop(s2).shop["macros"] as Array).size(), 0, "第 3 季后不供应宏")
	t.done()


# ---------------- 宏对季流程的影响 ----------------

func test_freeze_keeps_a1(t) -> void:
	var s := fresh(15)
	s.macros = PackedStringArray(["freeze"])
	var u_a1 := put(s, "A1", "retail")
	var u_b1 := put(s, "B1", "markup")
	var u_c1 := put(s, "C1", "overtime")
	var u_a2 := put(s, "A2", "compound")
	var n := Run.shop_next(to_shop(s)).state
	t.eq(n.board_uid[cell("A1")], u_a1, "A1 保留")
	t.eq(n.board[cell("B1")], -1, "B1 清空（batch1 前整行保留）")
	t.eq(n.board_turn[cell("A1")], -1, "保留的牌 turn = -1")
	t.eq(n.board[cell("C1")], -1, "C1 清空")
	t.eq(n.board[cell("A2")], -1, "第 2 行清空")
	t.eq(n.board[cell("A3")], -1, "第 3 行清空")
	t.ok(uids_of(n.deck + n.hand).has(u_a2), "清下来的牌回牌库")
	t.ok(uids_of(n.deck + n.hand).has(u_c1), "C1 清下来回牌库")
	t.ok(uids_of(n.deck + n.hand).has(u_b1), "B1 清下来回牌库")
	t.ok(not Run.take_back(n, cell("A1")).ok, "保留的牌不能拿回")
	# 没有冻结窗格：全清
	var m := Run.shop_next(to_shop(fresh(15))).state
	var empty := true
	for i in 20:
		if m.board[i] >= 0:
			empty = false
	t.ok(empty, "无宏时季初全表清空")
	t.done()


func test_autofill_phantom(t) -> void:
	var sh := to_shop(fresh(16))
	sh.macros = PackedStringArray(["autofill"])
	var owned := Run.owned_count(sh)
	var n := Run.shop_next(sh).state
	t.eq(n.board[0], ci("retail"), "A1 自动放零售收入")
	t.eq(n.board_phantom[0], 1, "幻影")
	t.eq(n.board_turn[0], -1, "turn -1")
	t.eq(Run.owned_count(n), owned, "幻影不算拥有的牌")
	var pu: int = n.board_uid[0]
	t.ok(not Run.take_back(n, 0).ok, "幻影不能拿回")
	var d0 := n.discard.size()
	var cv := Run.place(n, 0, 0)
	t.ok(cv.ok, "可以覆盖幻影")
	t.eq(cv.state.discard.size(), d0, "幻影被覆盖后不进弃牌堆")
	t.ok(not all_uids(cv.state).has(pu), "幻影消失")
	var back := Run.take_back(cv.state, 0)
	t.eq(back.state.board_uid[0], pu, "拿回覆盖者后幻影复原")
	t.eq(back.state.board_phantom[0], 1, "仍是幻影")
	# 季末：幻影消失，下季重新放一张新的
	var n2 := Run.shop_next(to_shop(n)).state
	t.eq(n2.board_phantom[0], 1, "下季 A1 又是幻影")
	t.ok(n2.board_uid[0] != pu, "是新放的那张")
	t.ok(not all_uids(n2).has(pu), "旧幻影没进任何牌堆")
	t.eq(Run.owned_count(n2), owned + 1, "拥有牌数只多了 to_shop 摆的 1 张")
	t.done()


func test_windows_draws_four(t) -> void:
	var sh := to_shop(fresh(17))
	sh.macros = PackedStringArray(["windows"])
	var n := Run.shop_next(sh).state
	t.eq(n.hand.size(), 4, "季初抽 4")
	t.eq(Run.recalc(n).state.hand.size(), 4, "回合抽 4")
	t.done()


func test_sprint_only_last_recalc(t) -> void:
	var s := fresh(18)
	s.macros = PackedStringArray(["sprint"])
	put(s, "A1", "retail")
	var ticks := []
	for k in 4:
		s = Run.recalc(s).state
		ticks.append(s.last_tick)
	t.eq(ticks, [20.0, 20.0, 20.0, 40.0], "只有最后一次 ×2")
	t.near(s.season_profit, 100.0, 0.0, "季利润 100")
	t.eq(s.end_reason, "quota", "仍未达标出局")
	t.done()


func test_overtime_gives_five_recalcs(t) -> void:
	var s := fresh(19)
	s.macros = PackedStringArray(["overtime"])
	for k in 4:
		s = Run.recalc(s).state
	t.eq(s.phase, RunState.Phase.PLAY, "4 次后仍在本季")
	s = Run.recalc(s).state
	t.eq(s.end_reason, "quota", "第 5 次后出局")
	t.done()


func test_draw_reshuffles_discard(t) -> void:
	var s := fresh(20)
	s.discard = s.deck.slice(1)
	s.deck = s.deck.slice(0, 1)
	var n := Run.recalc(s).state
	t.eq(n.hand.size(), 3, "牌库不够时洗回弃牌堆后抽满")
	t.eq(n.deck.size() + n.discard.size() + n.hand.size(), 10, "牌数守恒")
	t.eq(n.discard.size(), 0, "弃牌堆洗回")
	t.done()


# ---------------- 整年保留（board_keep_year） ----------------

func test_keep_year_copy_semantics(t) -> void:
	var s := fresh(21, {"board_keep": "year"})
	var h: Dictionary = s.hand[0]
	var r := Run.place(s, 0, 0)
	t.ok(r.state.board_uid[0] != h["uid"], "表上是复制品（新 uid）")
	t.ok(uids_of(r.state.discard).has(h["uid"]), "原牌进弃牌堆")
	t.eq(Run.owned_count(r.state), 10, "复制品不算拥有")
	var b := Run.take_back(r.state, 0)
	t.ok(uids_of(b.state.hand).has(h["uid"]), "拿回：原牌回手牌")
	t.eq(b.state.discard.size(), 0, "弃牌堆清空")
	t.eq(b.state.board[0], -1, "复制品消失")
	# 换牌：原牌回手牌
	var sw := Run.place(Run.place(s, 0, 0).state, 0, 0)
	t.ok(uids_of(sw.state.hand).has(h["uid"]), "换牌：原牌回手牌")
	t.eq(sw.state.discard.size(), 1, "只有新放那张的原牌在弃牌堆")
	# 季末（非审计季）不清表
	var copy_uid: int = r.state.board_uid[0]
	var sh := to_shop(r.state)
	var n := Run.shop_next(sh).state
	t.eq(n.board_uid[0], copy_uid, "整年保留：普通季末不清表")
	t.eq(n.board_turn[0], -1, "遗留牌 turn = -1")
	t.ok(not Run.take_back(n, 0).ok, "遗留牌不能拿回")
	var d0 := n.discard.size()
	var cv := Run.place(n, 0, 0)
	t.eq(cv.state.discard.size(), d0 + 1, "覆盖复制品：复制品消失，只有新放牌的原牌进弃牌堆")
	t.ok(not all_uids(cv.state).has(copy_uid), "复制品不在任何牌堆或表上")
	t.ok(not uids_of(cv.state.discard).has(copy_uid), "复制品 uid 不在弃牌堆")
	# 审计季之后清表
	var sh2 := to_shop(n)
	sh2.season_idx = 3
	var y2 := Run.shop_next(sh2).state
	t.eq(y2.season_idx, 4, "进入第 2 年")
	var empty := true
	for i in 20:
		if y2.board[i] >= 0:
			empty = false
	t.ok(empty, "审计季之后清表")
	t.eq(Run.owned_count(y2), Run.owned_count(sh2), "清掉的复制品不进牌堆")
	t.done()


# ---------------- 预览 ----------------

func test_preview_cell(t) -> void:
	var s := fresh(22)
	put(s, "A1", "retail")
	put(s, "B1", "markup")
	put(s, "C1", "rowsum")
	put(s, "A2", "compound")
	put(s, "B2", "related")   # 左格+上格+左上格
	var p := Run.preview_cell(s, 0)
	t.near(p["value"], 20.0, 0.0, "A1 = 20")
	t.ok(p["has"], "A1 非空")
	t.eq(p["dependents"], PackedInt32Array([1, 2, 5, 6]), "A1 喂给 B1、C1（行）、A2（上）、B2（左上）")
	t.near(Run.preview_cell(s, 1)["value"], 40.0, 0.0, "B1 = 40")
	t.eq(Run.preview_cell(s, 1)["dependents"], PackedInt32Array([2, 6]), "B1 喂给 C1、B2")
	var e := Run.preview_cell(s, 19)
	t.ok(not e["has"], "空格 has=false")
	t.eq(Run.preview_cell(s, 20), {}, "越界返回 {}")
	t.ok(not s.revealed, "预览不改状态")
	t.done()


# ---------------- 确定性 / clone ----------------

## 一个确定性的小贪心策略：每回合最多放 2 张，选让当前全表利润最高且不会超阈值的（手牌, 格）；
## 商店领第 1 张牌、第 1 个宏，删牌库第 1 张。返回每一步后的 hash。
func play(seed: int, max_steps: int = 400) -> Dictionary:
	var s := fresh(seed)
	var hashes := PackedInt64Array([s.hash()])
	var uid_ok := true
	var steps := 0
	while s.phase != RunState.Phase.END and steps < max_steps:
		steps += 1
		if s.phase == RunState.Phase.SHOP:
			s = Run.shop_take_card(s, 0).state
			if not (s.shop["macros"] as Array).is_empty():
				s = Run.shop_take_macro(s, s.shop["macros"][0]).state
			if Run.can_delete(s) and not s.deck.is_empty():
				s = Run.shop_delete(s, s.deck[0]["uid"]).state
			s = Run.shop_next(s).state
		else:
			var best := _best_place(s)
			s = best if best != null else Run.recalc(s).state
		hashes.append(s.hash())
		var u := all_uids(s)
		var seen := {}
		for x in u:
			if seen.has(x):
				uid_ok = false
			seen[x] = true
	return {"hashes": hashes, "state": s, "uid_ok": uid_ok}


func _best_place(s: RunState) -> RunState:
	var rules := Run.rules_for(s)
	if s.turn_placements.size() >= rules.place_max:
		return null
	var vals := PackedFloat64Array()
	vals.resize(20)
	var hs := PackedByteArray()
	hs.resize(20)
	Evaluator.evaluate(s.board, data.cards, rules, vals, hs)
	var best_p := Evaluator.profit(vals, hs, rules) + 1e-9
	var best: RunState = null
	var thr := rules.susp_threshold
	for hi in s.hand.size():
		for c in 20:
			if s.placed_this_turn(c):
				continue
			var r := Run.place(s, hi, c)
			if not r.ok:
				continue
			if Run.suspicion_preview(r.state) >= thr:
				continue
			Evaluator.evaluate(r.state.board, data.cards, rules, vals, hs)
			var p := Evaluator.profit(vals, hs, rules)
			if p > best_p:
				best_p = p
				best = r.state
	return best


func test_determinism(t) -> void:
	var a := play(42)
	var b := play(42)
	var c := play(43)
	t.eq(a["hashes"], b["hashes"], "同种子同命令序列：逐步 hash 相同")
	t.ok(a["hashes"][0] != c["hashes"][0], "不同种子：开局 hash 不同")
	t.ok(a["hashes"] != c["hashes"], "不同种子：序列不同")
	t.ok(a["uid_ok"] and c["uid_ok"], "全程 uid 无重复")
	var end: RunState = a["state"]
	t.eq(end.phase, RunState.Phase.END, "跑到结束（%s，季 %d）" % [end.end_reason, end.season_idx])
	t.ok(end.season_idx >= 1, "小贪心至少过了第 1 季（覆盖商店路径），实际季 %d" % end.season_idx)
	t.done()


func test_clone_independent(t) -> void:
	var s := fresh(23)
	var h := s.hash()
	var c := s.clone()
	t.eq(c.hash(), h, "clone 的 hash 相同")
	t.ok(c.data == s.data, "data 共享")
	c.hand[0]["card"] = 29
	c.deck.append({"uid": 999, "card": 0})
	c.board[0] = 5
	c.board_uid[0] = 999
	c.board_turn[0] = 3
	c.board_phantom[0] = 1
	c.values[0] = 1.0
	c.has[0] = 1
	c.macros.append("sprint")
	c.params["place_min"] = 2
	c.stats["total_profit"] = 5.0
	c.shop["x"] = 1
	c.turn_placements.append({"cell": 0})
	c.suspicion = 50
	t.eq(s.hash(), h, "改副本后原件 hash 不变")
	t.ok(c.hash() != h, "副本 hash 变了")
	t.ok(s.hand[0]["card"] != 29, "手牌字典独立（起始牌组没有碎纸机）")
	t.eq(s.deck.size(), 7, "牌库独立")
	t.eq(s.board[0], -1, "board 独立")
	t.eq(s.board_uid[0], -1, "board_uid 独立")
	t.eq(s.board_phantom[0], 0, "board_phantom 独立")
	t.near(s.values[0], 0.0, 0.0, "values 独立")
	t.eq(s.macros.size(), 0, "macros 独立")
	t.eq(s.params["place_min"], 0, "params 独立")
	t.near(float(s.stats["total_profit"]), 0.0, 0.0, "stats 独立")
	t.eq(s.shop, {}, "shop 独立")
	t.eq(s.turn_placements.size(), 0, "turn_placements 独立")
	t.done()
