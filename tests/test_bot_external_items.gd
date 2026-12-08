extends RefCounted
## 外部 bot 的道具协议（ExternalItems）、错误英译（ExternalErrors）、决策帮助（out_cells / can_place）。
## 道具开：state.items 字段齐、pickup / use_item 走通；道具关：items = {enabled:false}、没有道具动作、伪造 pickup 被拒。
## 英译表：grep run.gd / unlock_data.gd 里的错误字面量与 RunItems.ERR，逐条必须命中（新增错误忘了补表就红）。

const SRC_FILES := ["res://src/core/run.gd", "res://src/core/unlock_data.gd"]

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_bot_external_items：GameData 加载失败：" + data.last_error)


func _line(d: Dictionary) -> String:
	return JSON.stringify(d)


## 第 1 季开局放 hand[0] 到 A1、回车 → 第 2 回合（A1 是上回合的旧牌，弃牌堆非空，recalcs_used = 1）。
func _turn2(items: PackedStringArray) -> RunState:
	var s := Run.new_run(data, 5, "standard", {})
	s = Run.place(s, 0, 0).state
	s = Run.recalc(s).state
	s = s.clone()
	s.items = items
	return s


func _greedy_to_shop() -> RunState:
	var g := BotGreedy.new()
	for seed in range(1, 30):
		var s := Run.new_run(data, seed, "standard", {})
		while s.phase == RunState.Phase.PLAY:
			for p in g.decide_turn(s):
				var hi := -1
				for k in s.hand.size():
					if int(s.hand[k]["uid"]) == int(p["uid"]):
						hi = k
				s = Run.place(s, hi, int(p["cell"])).state
			s = Run.recalc(s).state
		if s.phase == RunState.Phase.SHOP and not RunItems.spawned(s).is_empty():
			return s
	return null


func test_items_on_fields_and_pickup(t) -> void:
	var s := _greedy_to_shop()
	t.ok(s != null, "能推到有道具的商店")
	if s == null:
		t.done()
		return
	var id := RunItems.spawned(s)[0]
	var bot := BotExternal.new(ExternalIO.scripted(PackedStringArray()), true, false)
	var st := ExternalView.state(s, true, {}, "x", [])
	var it: Dictionary = st["items"]
	for k in ["enabled", "drawer", "spawned", "picked_this_season", "evidence"]:
		t.ok(it.has(k), "items.%s" % k)
	t.eq(it["enabled"], true, "items.enabled")
	t.ok((it["spawned"] as Array)[0].has("desc"), "spawned 项带 desc")
	t.ok((st["legal"] as Array).has("pickup"), "能拾取时 legal 含 pickup")
	var r: Dictionary = bot._apply(s, _line({"action": "pickup", "item": id}), [])
	t.ok(r["ok"], "pickup 成功：%s" % r["error"])
	t.ok((r["state"] as RunState).items.has(id), "进了抽屉")
	var st2 := ExternalView.state(r["state"], true, {}, "x", [])
	t.eq(st2["items"]["picked_this_season"], true, "picked_this_season")
	t.ok(not (st2["legal"] as Array).has("pickup"), "拿过之后没有 pickup")
	var again: Dictionary = bot._apply(r["state"], _line({"action": "pickup", "item": id}), [])
	t.ok(not again["ok"], "一季只能拿一件")
	t.eq(bot.items_picked, [id], "items_picked 统计")
	t.done()


func test_use_items(t) -> void:
	var bot := BotExternal.new(ExternalIO.scripted(PackedStringArray()), true, false)
	var s := _turn2(PackedStringArray(["calculator", "whiteout"]))
	var r: Dictionary = bot._apply(s, _line({"action": "use_item", "item": "calculator"}), [])
	t.ok(r["ok"] and String(r["note"]).begins_with("calculator preview"), "计算器预览回给 last：%s" % r["note"])
	t.ok(not (r["state"] as RunState).items.has("calculator"), "计算器用掉")
	# 修正液：指向本回合刚放的格 → 拒绝（英译提示用 take_back）；指向上回合的 A1 → 回手
	var s2: RunState = Run.place(r["state"], 0, 1).state
	var bad: Dictionary = bot._apply(s2, _line({"action": "use_item", "item": "whiteout", "cell": "B1"}), [])
	t.ok(not bad["ok"], "修正液不能拿本回合的牌")
	t.ok(ExternalErrors.translate(bad["error"]).contains("take_back"), "英译：%s" % ExternalErrors.translate(bad["error"]))
	var miss: Dictionary = bot._apply(s2, _line({"action": "use_item", "item": "whiteout"}), [])
	t.ok(not miss["ok"] and String(miss["error"]).contains("needs cell"), "修正液缺 cell")
	var ok2: Dictionary = bot._apply(s2, _line({"action": "use_item", "item": "whiteout", "cell": "A1"}), [])
	t.ok(ok2["ok"], "修正液拿回 A1：%s" % ok2["error"])
	t.ok(ok2["ok"] and (ok2["state"] as RunState).board[0] < 0, "A1 清空")
	t.eq(bot.items_used, 2, "items_used = 2")
	t.eq(bot.items_used_ids, ["calculator", "whiteout"], "items_used_ids")
	t.done()


func test_use_coffee_key_shredder_unknown(t) -> void:
	var bot := BotExternal.new(ExternalIO.scripted(PackedStringArray()), true, false)
	var s := _turn2(PackedStringArray(["coffee", "key"]))
	var left := Run.rules_for(s).recalcs_per_season - s.recalcs_used
	var c: Dictionary = bot._apply(s, _line({"action": "use_item", "item": "coffee"}), [])
	t.ok(c["ok"], "咖啡：%s" % c["error"])
	var s2: RunState = c["state"]
	t.eq(Run.rules_for(s2).recalcs_per_season - s2.recalcs_used, left + 1, "重算 +1")
	var st := ExternalView.state(s2, true, {}, "x", [])
	var key_e: Dictionary = (st["items"]["drawer"] as Array)[0]
	t.ok(key_e.has("discard") and not (key_e["discard"] as Array).is_empty(), "钥匙给出弃牌列表")
	var k: Dictionary = bot._apply(s2, _line({"action": "use_item", "item": "key", "discard_idx": 0}), [])
	t.ok(k["ok"] and (k["state"] as RunState).hand.size() == s2.hand.size() + 1, "钥匙拿回一张：%s" % k["error"])
	var kb: Dictionary = bot._apply(s2, _line({"action": "use_item", "item": "key", "discard_idx": 99}), [])
	t.ok(not kb["ok"], "钥匙下标越界被拒")
	var u: Dictionary = bot._apply(s2, _line({"action": "use_item", "item": "banana"}), [])
	t.ok(not u["ok"] and ExternalErrors.translate(u["error"]).begins_with("no such item"), "不存在的道具：%s" % u["error"])
	var s3 := s2.clone()
	s3.items = PackedStringArray(["shredder"])
	s3.suspicion = 50
	var sh0: Dictionary = bot._apply(s3, _line({"action": "use_item", "item": "shredder"}), [])
	t.ok(not sh0["ok"], "没有证据时碎纸机被拒")
	bot._evidence = [1, 2]
	var sh: Dictionary = bot._apply(s3, _line({"action": "use_item", "item": "shredder"}), [])
	t.ok(sh["ok"] and (sh["state"] as RunState).suspicion == 50 - RunItems.SHRED_SUSP, "碎纸机 -30：%s" % sh["error"])
	t.eq(bot._evidence, [1], "销毁编号最大的证据")
	t.done()


func test_evidence_counter(t) -> void:
	var bot := BotExternal.new(ExternalIO.scripted(PackedStringArray()), true, false)
	var s := Run.new_run(data, 1, "standard", {})
	bot._ev_season = 0
	for season in [1, 2, 3, 4, 5]:
		var x := s.clone()
		x.season_idx = season
		bot._sync_evidence(x)
	t.eq(bot._evidence, [1, 2, 3], "每过一季 +1，到 3 为止")
	t.done()


func test_items_off(t) -> void:
	var s := _greedy_to_shop()
	if s == null:
		t.ok(false, "能推到有道具的商店")
		t.done()
		return
	var id := RunItems.spawned(s)[0]
	var io := ExternalIO.scripted(PackedStringArray([_line({"action": "pickup", "item": id}),
		_line({"action": "use_item", "item": "coffee"})]))
	var bot := BotExternal.new(io, false, false)
	bot.play_from(s, [])
	var states: Array = []
	var errors: Array = []
	for l in io.out_lines:
		var m: Dictionary = JSON.parse_string(l)
		if m.get("type") == "state":
			states.append(m)
		elif m.get("type") == "error":
			errors.append(m)
	t.eq(states[0]["items"], {"enabled": false}, "关：items = {enabled:false}")
	for a in ["pickup", "use_item", "shop_reroll"]:
		t.ok(not (states[0]["legal"] as Array).has(a), "关：legal 无 %s" % a)
	t.eq(errors.size(), 2, "关：伪造 pickup / use_item 都是 error")
	t.ok(errors.size() == 2 and String(errors[0]["message"]).contains("disabled"), "error 说明道具关")
	t.eq(bot.items_picked.size() + bot.items_used, 0, "没有道具被拿 / 用")
	t.done()


## grep 源码里的 Run 错误字面量 + RunItems.ERR：每条（占位符代入样例值）都必须被英译表命中。
func test_error_table_covers_all(t) -> void:
	var msgs := PackedStringArray()
	var re := RegEx.new()
	re.compile("(?:_fail\\(s0?, |RunResult\\.new\\(false, |\"error\": )\"([^\"]+)\"")
	for path in SRC_FILES:
		var src := FileAccess.get_file_as_string(path)
		t.ok(src != "", "读到 %s" % path)
		for m in re.search_all(src):
			msgs.append(m.get_string(1))
	for k in RunItems.ERR:
		msgs.append(String(RunItems.ERR[k]))
	t.ok(msgs.size() >= 35, "grep 到的错误条数 %d" % msgs.size())
	for zh in msgs:
		var sample := zh.replace("%d", "7").replace("%s", "x")
		if sample.ends_with("："):
			sample += "细节"
		var en := ExternalErrors.translate(sample)
		t.ok(not en.begins_with("error: ") and not ExternalErrors.has_cjk(en.replace("细节", "")),
			"英译命中：%s → %s" % [zh, en])
	t.eq(ExternalErrors.translate("本回合最多放 2 张").begins_with("you already placed the max 2"), true, "占位符代入")
	t.eq(ExternalErrors.translate("解锁池含未知牌 foo"), "unlock pool has an unknown card foo", "中文捕获词也译")
	t.eq(ExternalErrors.translate("某个新错误"), "error: 某个新错误", "未命中加前缀")
	t.eq(ExternalErrors.translate("plain english"), "plain english", "英文原样")
	t.done()


## 决策帮助：out_cells（放哪些空格有产出）与 board[].can_place（本回合可放）。
func test_hand_hints(t) -> void:
	var s := Run.new_run(data, 2, "standard", {})
	var st := ExternalView.state(s, false, {}, "x", [])
	for h in st["hand"]:
		t.ok((h as Dictionary).has("out_cells"), "hand 项有 out_cells")
		if h["role"] == "mul":
			t.eq(h["out_cells"], [], "空表上乘数牌哪里都没产出")
	for e in st["board"]:
		t.eq(e["can_place"], true, "开局每格可放")
	var rules := Run.rules_for(s)
	var cur := s
	for k in rules.place_max:
		cur = Run.place(cur, 0, k).state
	var st2 := ExternalView.state(cur, false, {}, "x", [])
	t.eq(st2["board"][0]["can_place"], true, "放满后本回合的格仍可换")
	t.eq(st2["board"][19]["can_place"], false, "放满后别的格不可放")
	t.ok(st2["hand"].is_empty() or (st2["hand"][0]["out_cells"] as Array).is_empty(), "放满后 out_cells 为空")
	t.done()
