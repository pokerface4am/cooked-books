extends RefCounted
## 剧情系统（设计文档 11.0~11.5）：数据 / 双语 / 字体；DSL 校验；每条台词可触发；不重复；排序；结局与生涯选项；闲话；周期门槛。

const FONT_PATH := "res://fonts/fusion-pixel-12px-monospaced-zh_hans.ttf"
const BOSS_IDS := ["intro", "intro_again", "intro_debt", "pre_audit1", "year2", "year2_fax", "pre_audit2",
	"bust_suspicion", "bust_quota", "win"]

var data := GameData.new()
var sd := StoryDirector.new()
var base: RunState


func _init() -> void:
	if not data.load_dir():
		push_error("test_story：GameData 加载失败：" + data.last_error)
	sd.load()
	OfficeText.load_file()
	base = Run.new_run(data, 7, "standard", {})

# ======================== 构造状态 ========================

func _st(season: int, turn := 0, phase := RunState.Phase.PLAY) -> RunState:
	var s := base.clone()
	s.season_idx = season
	s.turn = turn
	s.phase = phase
	s.audit_rule = s.audit_rules[data.year_of(season)]
	return s


func _end(reason: String, season := 7) -> RunState:
	var s := _st(season, 1, RunState.Phase.END)
	s.end_reason = reason
	s.won = reason == "win"
	return s


## 结算（PLAY → SHOP）的一对状态。
func _season_end(season: int, susp := 0) -> Array:
	var p := _st(season, 1)
	p.suspicion = susp
	var n := p.clone()
	n.phase = RunState.Phase.SHOP
	n.recalcs_used += 1
	if data.is_audit_season(season):
		n.suspicion = 0
	return [p, n]


func _placement(card_id: String, cov_id := "") -> Dictionary:
	var cov := {}
	if cov_id != "":
		cov = {"uid": 900, "card": data.cards.index_of(cov_id), "turn": 0, "phantom": false, "discarded": false}
	return {"card": data.cards.index_of(card_id), "cell": 5, "covered": cov_id != "", "uid": 901, "src_uid": -1, "cov": cov}


## 每个审计员组的触发场景：[prev, next, ctx, fired 里必须有的 id]。
func _scenario(g: String) -> Array:
	var edge := _edge_scenario(g)
	if not edge.is_empty():
		return edge
	var ctx := {"cycle": 1}
	var n: RunState
	match g:
		"arrive", "arrive_again", "aud_daily", "after_win":
			n = _st(0, 1)
			n.recalcs_used = 1
			ctx = {"cycle": 1 if g == "arrive" else 2, "daily": g == "aud_daily",
				"last_end": "win" if g == "after_win" else ""}
		"aud_rule_1":
			n = _st(0, 0)
		"aud_rule_2", "aud_debt_3":
			n = _st(4, 0)
			ctx = {"debt": 2}
		"susp50", "susp80", "susp_back", "early_heat":
			n = _st(0 if g == "early_heat" else 1, 1)
			n.suspicion = {"susp50": 60, "susp80": 85, "susp_back": 10, "early_heat": 60}[g]
			if g == "susp_back":
				return [n.clone(), n, ctx, ["aud_susp50_1"]]
		"fake_first":
			n = _st(1, 1)
			n.stats["fakes_placed"] = 1
		"cell_1e6", "cell_1e9":
			n = _st(1, 1)
			n.stats["max_cell"] = 2e6 if g == "cell_1e6" else 2e9
		"aud_clean2", "aud_clean4", "aud_hint_desk":
			n = _st({"aud_clean2": 1, "aud_clean4": 4}.get(g, 0), 1, RunState.Phase.SHOP)
		"audit_start_1", "audit_start_2", "aud_debt_2", "aud_cover_audit", "aud_ev_3", "aud_cycle3":
			n = _st(3 if g in ["audit_start_1", "aud_debt_2"] else 7, 0)
			ctx = {"cycle": 3 if g == "aud_cycle3" else 1, "debt": 1, "evidence": [1, 2, 3.0]}
			return [n.clone(), n, ctx, ["aud_cover"] if g == "aud_cover_audit" else []]
		"last_recalc":
			n = _st(1, 3)
			n.recalcs_used = Run.recalcs_per_season(n) - 1
		"macro4":
			n = _st(5, 0)
			n.macros = PackedStringArray(["freeze", "overtime", "windows", "sprint"])
		"aud_hand_over":
			n = _st(7, 0)
			ctx = {"events": ["hand_over"], "evidence": [1, 2, 3]}
		"aud_item_seal", "aud_item_shredder":   # 道具系统：用了印章 / 碎纸机（StoryRunner.on_item_used 带的事件）
			n = _st(3, 1)
			ctx = {"events": ["item_used", "item_used:" + g.trim_prefix("aud_item_")]}
		"aud_debt_1", "aud_loose", "aud_strict", "aud_ev_1", "aud_ev_2":
			n = _st(1, 0)
			ctx = {"debt": 1, "difficulty": {"aud_loose": "loose", "aud_strict": "strict"}.get(g, "standard"),
				"evidence": [1, 2] if g == "aud_ev_2" else [1]}
		_:
			return []
	return [n.clone(), n, ctx, []]


## 由 prev → next 的变化触发的组（放牌 / 结算 / 重算 / 局终）。
func _edge_scenario(g: String) -> Array:
	var ctx := {"cycle": 1}
	match g:
		"cover_fake", "aud_clean_card":
			var p := _st(1, 0)
			var n := p.clone()
			n.turn_placements = [_placement("retail", "inflate") if g == "cover_fake" else _placement("charity")]
			return [p, n, ctx, []]
		"pass_lo", "pass_hi", "aud_streak3", "aud_tightrope":
			var pr := _season_end({"pass_lo": 3, "pass_hi": 3, "aud_streak3": 2, "aud_tightrope": 1}[g],
				{"pass_lo": 20, "pass_hi": 50, "aud_streak3": 0, "aud_tightrope": 95}[g])
			return [pr[0], pr[1], ctx, []]
		"aud_hiderow":
			var p2 := _st(1, 0)
			p2.macros = PackedStringArray(["hiderow"])
			var n2 := p2.clone()
			n2.recalcs_used += 1
			n2.turn = 1
			return [p2, n2, ctx, []]
		"near_miss", "bust_quota", "bust_susp", "win":
			var p3 := _st(7 if g == "win" else 1, 1)
			var n3 := _end({"near_miss": "quota", "bust_quota": "quota", "bust_susp": "suspicion", "win": "win"}[g], p3.season_idx)
			n3.season_profit = Run.quota(n3) * (0.95 if g == "near_miss" else 0.0)
			return [p3, n3, ctx, []]
	return []


# ======================== 数据 ========================

func test_load_and_keys(t) -> void:
	t.ok(sd.load(), "剧情数据全部通过校验：" + sd.last_error)
	t.eq(sd.last_error, "", "last_error 为空")
	t.eq(sd.data.boss_nodes.size(), BOSS_IDS.size(), "老板节点数")
	t.eq(sd.data.boss_nodes.map(func(n): return n["id"]), BOSS_IDS, "老板节点 id 集合与顺序")
	t.eq(sd.data.chatter.size(), 6, "闲话 6 条")
	t.eq(sd.data.auditor.size(), 63, "审计员 63 条（60 + 第一局引导 aud_hint_desk + 道具 2 条）")
	t.eq(str(sd.data.endings.map(func(e): return e["id"])),
		str(StoryDirector.RUN_ENDINGS + StoryDirector.CAREER_ENDINGS), "结局 4 + 2")
	t.eq(sd.data.clue_count, 8, "clues.json 8 条都过 ClueBook 校验")
	var fr := StoryFragments.load_file(data.achievement_ids)
	t.eq((fr["errors"] as PackedStringArray).size(), 0, "fragments.json 无错：%s" % str(fr["errors"]))
	t.eq((fr["items"] as Array).size(), 10, "碎片 10 条")
	var wins := 0
	for f in sd.data.fragments:
		wins += 1 if f["unlock"] == "first_win" else 0
		var n := String(f["body"]["zh"]).replace("\n", "").replace(" ", "").length()
		t.ok(n >= 60 and n <= 120, "碎片 %s 中文 60~120 字（%d）" % [f["id"], n])
	t.eq(wins, 2, "first_win 解锁 2 条碎片")
	t.done()


func test_texts(t) -> void:
	var texts: Array = []
	for n in sd.data.boss_nodes + sd.data.chatter:
		texts.append_array(n["lines"])
	for e in sd.data.auditor:
		texts.append(e["text"])
	for e in sd.data.endings:
		texts.append_array([e["title"], e["body"]])
	for e in sd.data.fragments:
		texts.append_array([e["title"], e["body"]])
	var bad := 0
	for x in texts:
		bad += 0 if StoryData.check_text(x) == "" else 1
	t.eq(bad, 0, "全部文案 zh / en 非空、占位符一致")
	t.ok(StoryData.check_text({"zh": "规则 {rule}", "en": "rule"}) != "", "占位符中英不一致能查出")
	t.ok(StoryData.check_text({"zh": "{foo}", "en": "{foo}"}) != "" and StoryData.check_text({"zh": "甲", "en": " "}) != "", "未知占位符 / 空英文能查出")
	var font := load(FONT_PATH) as FontFile
	var missing := {}
	var forbidden := 0
	for x in texts + [OfficeText._data.get("safe_empty", {"zh": "缺", "en": ""})]:
		for lang in ["zh", "en"]:
			var s: String = x[lang] if x is Dictionary else x
			for k in s.length():
				var c := s.unicode_at(k)
				forbidden += 1 if c in [0x2265, 0x2264, 0x2212] else 0
				if c >= 32 and not font.has_char(c):
					missing[String.chr(c)] = true
	t.eq(missing.keys(), [], "剧情文案的字符都在像素字体里")
	t.eq(forbidden, 0, "文案里没有字体缺的 ≥ ≤ −")
	t.done()


func test_dsl_validate(t) -> void:
	t.eq(StoryDsl.validate({"event": "run_start", "cycle_ge": 2}), "", "合法条件")
	t.ok(StoryDsl.validate({}) != "", "空条件")
	t.ok(StoryDsl.validate({"evnt": "win"}) != "", "未知键")
	t.ok(StoryDsl.validate({"event": "boom"}) != "", "未知事件")
	t.ok(StoryDsl.validate({"season": 3}) != "", "season 须是数组")
	t.ok(StoryDsl.validate({"foo_ge": 1}) != "", "未知指标")
	t.ok(StoryDsl.validate({"after": ["nope"]}, {"x": true}) != "", "after 引用不存在的组")
	t.ok(StoryDsl.validate({"phase": "lunch"}) != "", "未知阶段")
	t.ok(not StoryDirector.new().load("res://no_such_dir"), "目录不存在 → false")
	t.done()


# ======================== 触发 ========================

func _kind(evs: Array, kind: String) -> Array:
	return evs.filter(func(e): return e["kind"] == kind)


func test_boss_nodes(t) -> void:
	var fired := PackedStringArray()
	var cases := {
		"intro": [null, _st(0), {"cycle": 1}], "intro_again": [null, _st(0), {"cycle": 2}],
		"intro_debt": [null, _st(0), {"cycle": 2, "debt": 1}],
		"pre_audit1": _season_end(2) + [{}], "year2": _season_end(3) + [{"cycle": 1}],
		"year2_fax": _season_end(3) + [{"cycle": 2}], "pre_audit2": _season_end(6) + [{}],
		"bust_suspicion": [_st(1, 1), _end("suspicion", 1), {}], "bust_quota": [_st(1, 1), _end("quota", 1), {}],
		"win": [_st(7, 1), _end("win"), {}]}
	for id in BOSS_IDS:
		var c: Array = cases[id]
		var b := _kind(sd.tick(c[0], c[1], c[2], fired, 0.1), "boss")
		t.eq(b.size(), 1, "%s：恰好一个老板事件" % id)
		t.eq(String(b[0]["id"]) if b.size() == 1 else "", id, "老板节点 %s 能触发" % id)
	t.eq(_kind(sd.tick(null, _st(0), {}, PackedStringArray(["intro"]), 0.1), "boss").size(), 0, "开局节点 fired 后不再出")
	t.done()


func test_every_auditor_line(t) -> void:
	var prio := {}
	for e in sd.data.auditor:
		prio[String(e.get("group", e["id"]))] = float(e["priority"])
	for e in sd.data.auditor:
		var g := String(e.get("group", e["id"]))
		var sc := _scenario(g)
		if sc.is_empty():
			t.ok(false, "组 %s 没有测试场景" % g)
			continue
		var fired := PackedStringArray(sc[3])
		var unless: Array = Array(StoryDsl._names(e["trigger"].get("unless", [])))
		for o in sd.data.auditor:
			var og := String(o.get("group", o["id"]))
			if og != g and prio[og] >= prio[g] and not unless.has(og):
				fired.append(o["id"])
		var slot: Array = []
		for o in sd.data.auditor:
			if String(o.get("group", o["id"])) == g and o["id"] != e["id"]:
				slot.append(o["id"])
		var ctx: Dictionary = (sc[2] as Dictionary).duplicate()
		ctx["fired_slot"] = slot
		var a := _kind(sd.tick(sc[0], sc[1], ctx, fired, 0.9), "auditor")
		t.eq(String(a[0]["id"]) if a.size() == 1 else "（无）", e["id"], "审计员台词 %s 能触发" % e["id"])
	t.done()


func test_placeholder_filled(t) -> void:
	var a := _kind(sd.tick(null, _st(0), {}, PackedStringArray(), 0.9), "auditor")
	t.eq(a.size(), 1, "开局公示规则")
	var rule := data.audit_name(base.audit_rules[0], "en")
	t.ok(String(a[0]["text"]["en"]).contains(rule) and not String(a[0]["text"]["zh"]).contains("{"), "{rule} 已替换（%s）" % rule)
	t.done()


## 一局内不重复、每 tick 审计员 / 老板各至多一条：简单 bot 打几局，显示过的都记进 fired / fired_slot。
func test_no_repeat_in_run(t) -> void:
	var slot := PackedStringArray()
	for seed in [1, 2, 3]:
		var fired := PackedStringArray()
		var s := Run.new_run(data, seed, "standard", {})
		var shown := _show(sd.tick(null, s, {"fired_slot": slot}, fired, 0.1), fired, slot, t)
		for step in 400:
			if s.phase == RunState.Phase.END:
				break
			var n := _step(s)
			shown += _show(sd.tick(s, n, {"fired_slot": slot}, fired, 0.1 * (step % 10)), fired, slot, t)
			s = n
		t.ok(s.phase == RunState.Phase.END, "种子 %d 打到局终" % seed)
		t.ok(fired.has(sd.run_ending(s, {})), "种子 %d 局终出了结局 %s" % [seed, sd.run_ending(s, {})])
		t.ok(shown >= 3, "种子 %d 显示了 %d 个事件" % [seed, shown])
	t.done()


func _show(evs: Array, fired: PackedStringArray, slot: PackedStringArray, t) -> int:
	t.ok(_kind(evs, "auditor").size() <= 1 and _kind(evs, "boss").size() <= 1, "每 tick 审计员 / 老板各至多一条")
	for e in evs:
		var once: String = e.get("once", "run")
		t.ok(not fired.has(e["id"]) and not (once == "slot" and slot.has(e["id"])), "事件 %s 不重复" % e["id"])
		fired.append(e["id"])
		if once == "slot":
			slot.append(e["id"])
	return evs.size()


## bot 一步：能重算就重算，否则放第一张手牌到第一个能放的格；商店直接下一季。
func _step(s: RunState) -> RunState:
	if s.phase == RunState.Phase.SHOP:
		return Run.shop_next(s).state
	var r := Run.recalc(s)
	if r.ok:
		return r.state
	for cell in RunState.N:
		var p := Run.place(s, 0, cell)
		if p.ok:
			return p.state
	return s


func test_idempotent_and_sorted(t) -> void:
	var p := _st(7, 1)
	var n := _end("win")
	var a := sd.tick(p, n, {}, PackedStringArray(), 0.5)
	t.eq(str(a), str(sd.tick(p, n, {}, PackedStringArray(), 0.5)), "同样输入同样输出（幂等）")
	t.eq(a.map(func(e): return e["kind"]), ["ending", "option", "boss", "auditor"], "按优先级：结局 > 选项 > 老板 > 审计员")
	t.eq(a[0]["id"], "run_clean", "零假账通关 → 清白退休")
	# 同一 tick 两组审计员台词同时满足：只出高的，低的下一 tick 再出
	var s := _st(1, 1)
	s.suspicion = 85
	s.stats["fakes_placed"] = 1
	var first := _kind(sd.tick(s.clone(), s, {}, PackedStringArray(), 0.9), "auditor")
	t.eq(String(first[0]["group"]), "susp80", "同 tick 竞争：priority 高的 susp80 先出")
	var second := _kind(sd.tick(s.clone(), s, {}, PackedStringArray([first[0]["id"]]), 0.9), "auditor")
	t.eq(String(second[0]["group"]), "susp50", "下一 tick 轮到 susp50")
	t.done()


func test_run_endings(t) -> void:
	var clean := _end("win")
	t.eq(sd.run_ending(clean, {}), "run_clean", "零假账通关 → run_clean")
	var dirty := _end("win")
	dirty.stats["fakes_placed"] = 3
	t.eq(sd.run_ending(dirty, {}), "run_landing", "放过假账通关 → run_landing")
	t.eq(sd.run_ending(_end("suspicion", 3), {}), "run_hearing", "嫌疑出局 → run_hearing")
	t.eq(sd.run_ending(_end("quota", 2), {}), "run_layoff", "目标出局 → run_layoff")
	t.eq(sd.run_ending(_st(2), {}), "", "没结束 → 空")
	t.eq(sd.ending("run_layoff").get("collect"), false, "裁员不进结局收集")
	t.done()


func test_career_options(t) -> void:
	var s := _st(7, 0)
	t.eq(str(sd.career_options(s, {"evidence": [1, 2, 3]})), str(["hand_over"]), "审计季 2 第 1 回合 + 证据 3/3")
	t.eq(sd.career_options(s, {"evidence": [1, 2]}).size(), 0, "证据不齐没有")
	t.eq(str(sd.career_options(_st(7, 2), {"evidence": [1, 2, 3]})), str(["hand_over"]), "审计季 2 第 3 回合也有（整季）")
	t.eq(sd.career_options(_st(3, 0), {"evidence": [1, 2, 3]}).size() + sd.career_options(_st(6, 1), {"evidence": [1, 2, 3]})
		.size() + sd.career_options(_st(7, 1, RunState.Phase.SHOP), {"evidence": [1, 2, 3]}).size(), 0, "审计季 1 / 季 6 / 商店没有")
	t.eq(sd.career_options(s, {"evidence": [1, 2, 3], "daily": true}).size(), 0, "每日挑战没有")
	t.eq(sd.career_options(_end("win"), {"career_done": true}).size(), 0, "档案位已完结没有")
	t.eq(str(sd.career_options(_end("win"), {})), str(["resign"]), "清白通关 → resign")
	var dirty := _end("win")
	dirty.stats["fakes_placed"] = 1
	t.eq(sd.career_options(dirty, {}).size(), 0, "非清白通关没有 resign")
	var ho := sd.tick(s, s, {"evidence": [1, 2, 3], "events": ["hand_over"]}, PackedStringArray(["hand_over"]), 0.9)
	t.eq(_kind(ho, "ending").map(func(e): return e["id"]), ["career_boss_gone"], "点交账 → 送走老板")
	t.eq(_kind(ho, "auditor")[0]["id"], "aud_hand_over", "……审计员接话")
	var fake := sd.tick(s, s, {"evidence": [1, 2], "events": ["hand_over"]}, PackedStringArray(), 0.9)
	t.eq(_kind(fake, "ending").size(), 0, "证据不齐时伪造的 hand_over 事件不出结局")
	var rs := sd.tick(_end("win"), _end("win"), {"events": ["resign"]}, PackedStringArray(["resign"]), 0.9)
	t.eq(_kind(rs, "ending").map(func(e): return e["id"]), ["career_resign"], "递辞呈 → 离职证明")
	t.done()


func test_chatter(t) -> void:
	var pr := _season_end(1)
	var hit := _kind(sd.tick(pr[0], pr[1], {}, PackedStringArray(), 0.1), "boss")
	t.ok(hit.size() == 1 and hit[0]["chatter"] and hit[0]["once"] == "slot", "普通季结算 roll 0.1 → 闲话")
	t.eq(_kind(sd.tick(pr[0], pr[1], {}, PackedStringArray(), 0.9), "boss").size(), 0, "roll 0.9 → 没有")
	var au := _season_end(3)
	t.eq(_kind(sd.tick(au[0], au[1], {}, PackedStringArray(["year2"]), 0.1), "boss").size(), 0, "审计季结算不抽闲话")
	var node := _season_end(2)
	var b := _kind(sd.tick(node[0], node[1], {}, PackedStringArray(), 0.1), "boss")
	t.ok(b.size() == 1 and b[0]["id"] == "pre_audit1", "同季有节点：只出节点不出闲话")
	var all_ids: Array = sd.data.chatter.map(func(c): return c["id"])
	t.eq(_kind(sd.tick(pr[0], pr[1], {"fired_slot": all_ids}, PackedStringArray(), 0.1), "boss").size(), 0, "闲话档案位内用完就没了")
	var rest: Array = all_ids.slice(1)
	var last := _kind(sd.tick(pr[0], pr[1], {"fired_slot": rest}, PackedStringArray(), 0.1), "boss")
	t.eq(last[0]["id"] if last.size() == 1 else "", all_ids[0], "只剩一条时抽到它")
	t.done()


func test_cycle_gate(t) -> void:
	var cl := ClueDirector.new()
	cl.book.load_file()
	cl.season = 7
	cl.cycle = 1
	t.eq(Array(cl.active_clues()), ["boss_note", "radio_news"], "周期 1：只有便签和收音机（看不到转账单）")
	cl.cycle = 2
	t.ok(cl.active_clues().has("transfer_slip") and cl.active_clues().has("audit_fax")
		and not cl.active_clues().has("related_contract"), "周期 2：转账单 / 传真 / 辞职信，没有合同")
	cl.cycle = 3
	t.ok(cl.active_clues().has("related_contract") and cl._active(cl.book.get_clue("safe_usb")), "周期 3：合同、保险柜可输入")
	t.ok(not cl.usb_here(), "周期 3：柜里没有 U 盘")
	cl.cycle = 4
	t.ok(cl.usb_here(), "周期 4：U 盘在")
	cl.season = 0
	t.eq(Array(cl.active_clues()), ["boss_note"], "周期 4 第 0 季：仍按季门槛")
	cl.free()
	t.ok(OfficeText.text("safe_empty") != "safe_empty", "office_text.json 有 safe_empty")
	t.done()
