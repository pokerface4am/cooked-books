extends RefCounted
## 道具系统（RunItems / Items / SaveCodec 的 items 字段）：每种道具的核心效果正反例、刷新抽样确定性、抽屉容量、
## 一季限一件、存档往返。测试里直接改 RunState 字段摆局面（同 test_run）。
## Item system: each item's effect (positive / negative), deterministic spawns, drawer cap, one pick per quarter, save round trip.

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_items：GameData 加载失败：" + data.last_error)


func fresh(seed: int = 1) -> RunState:
	return Run.new_run(data, seed, "standard", {})


## 直接把道具塞进抽屉（摆局面用）。
func with_items(s: RunState, ids: Array) -> RunState:
	var c := s.clone()
	c.items = PackedStringArray(ids)
	return c


## 在格上摆一张「早先回合」的真牌（新 uid）。
func put(s: RunState, cell: int, id: String) -> int:
	var uid := s.next_uid
	s.next_uid += 1
	s.set_cell(cell, data.cards.index_of(id), uid, -1, false)
	return uid


func as_shop(s: RunState) -> RunState:
	var c := s.clone()
	c.phase = RunState.Phase.SHOP
	ShopGen.gen(c, Rng.new(9))
	return c


# ======================== 数据 / 刷新 ========================

func test_table(t) -> void:
	var db := Items.shared()
	t.eq(db.last_error, "", "items.json 无错")
	t.eq(Array(db.ids), ["coffee", "calculator", "whiteout", "key", "seal", "radio", "shredder"], "7 种道具，文件顺序")
	for id in db.ids:
		t.ok(ItemProps.SPOTS.has(db.anchor(id)), "%s 的点位有坐标" % id)
		t.ok(db.item_name(id, "en") != "" and db.desc(id, "en") != "" and db.item_name(id, "zh") != db.item_name(id, "en"),
			"%s 中英文案" % id)
	var bad := Items.new()
	t.ok(not bad.load_text('{"items":[{"id":"a","anchor":"x","effect":"nope","name":{"zh":"a","en":"a"},"desc":{"zh":"a","en":"a"}}]}'),
		"未知效果被拒")
	t.done()


func test_spawn_deterministic(t) -> void:
	var counts := {1: 0, 2: 0}
	for seed in range(1, 60):
		var a := RunItems.roll(seed, 0)
		t.eq(a, RunItems.roll(seed, 0), "种子 %d 抽样确定" % seed)
		counts[a.size()] = int(counts.get(a.size(), 0)) + 1
		var uniq := {}
		for id in a:
			uniq[id] = true
		t.eq(uniq.size(), a.size(), "种子 %d 不重复（点位不重叠）" % seed)
	t.ok(int(counts[1]) > 0 and int(counts[2]) > 0 and counts.size() == 2, "1 件、2 件都会出现，不超过 2：%s" % str(counts))
	var s := fresh(4)
	t.eq(RunItems.spawned(s).size(), 0, "第 1 季出牌阶段：房间里没有道具")
	var shop := as_shop(s)
	t.eq(RunItems.spawned(shop), RunItems.roll(s.seed, 0), "第 1 季商店：刷第 0 轮")
	var next := s.clone()
	next.season_idx = 1
	t.eq(RunItems.spawned(next), RunItems.roll(s.seed, 0), "第 2 季出牌：上季末刷的还在")
	var off := RunItems.set_enabled(shop, false).state
	t.eq(RunItems.spawned(off).size(), 0, "关掉道具：不刷")
	var end := shop.clone()
	end.phase = RunState.Phase.END
	end.end_reason = "quota"
	t.eq(RunItems.spawned(end).size(), 0, "局终：没有")
	t.done()


func test_pick_rules(t) -> void:
	var shop := as_shop(fresh(4))
	var here := RunItems.spawned(shop)
	var id := here[0]
	var h := shop.hash()
	var r := RunItems.pick(shop, id)
	t.ok(r.ok, "拾取成功：" + r.error)
	t.eq(shop.hash(), h, "入参不变")
	t.eq(Array(r.state.items), [id], "进抽屉")
	t.eq(int(r.state.item_flags["picked_season"]), 0, "记本轮")
	t.eq(RunItems.spawned(r.state).size(), 0, "拿了一件，这轮其余的都消失")
	if here.size() > 1:
		var r2 := RunItems.pick(r.state, here[1])
		t.ok(not r2.ok and r2.error == RunItems.ERR["picked"], "一季最多拿 1 件")
	var absent := ""
	for x in Items.shared().ids:
		if not here.has(x):
			absent = x
	t.eq(RunItems.pick(shop, absent).error, RunItems.ERR["not_here"], "没刷出来的拿不到")
	var full := with_items(shop, ["coffee", "key"])
	t.eq(RunItems.pick(full, id).error, RunItems.ERR["full"], "抽屉满了")
	var nxt := r.state.clone()
	nxt.phase = RunState.Phase.PLAY
	nxt.season_idx = 1
	t.eq(RunItems.spawned(nxt).size(), 0, "下季出牌阶段：本轮拿过，仍不再刷")
	nxt.phase = RunState.Phase.SHOP
	t.eq(RunItems.spawned(nxt), RunItems.roll(nxt.seed, 1), "下季末：新一轮")
	t.done()


# ======================== 各道具 ========================

func test_coffee(t) -> void:
	var s := with_items(fresh(2), ["coffee"])
	var r := RunItems.use(s, "coffee")
	t.ok(not r.ok and r.error == RunItems.ERR["no_recalc"], "还没重算过：不能用")
	t.eq(r.state.items.size(), 1, "……不消耗")
	var a := Run.recalc(s).state
	if a.phase != RunState.Phase.PLAY:
		t.done()
		return
	t.eq(a.recalcs_used, 1, "重算一次")
	var b := RunItems.use(a, "coffee")
	t.ok(b.ok and b.state.recalcs_used == 0 and b.state.items.is_empty(), "咖啡：已用次数 −1、用掉")
	t.eq(Run.recalcs_per_season(b.state) - b.state.recalcs_used, Run.recalcs_per_season(a) - a.recalcs_used + 1, "剩余 +1")
	t.ok(Run.recalc(b.state).ok, "之后照常重算")
	t.done()


func test_calculator(t) -> void:
	var s := with_items(fresh(3), ["calculator"])
	s = Run.place(s, 0, 0).state
	var p := RunItems.preview(s)
	var real := Run.recalc(s).state
	t.near(float(p["tick"]), real.last_tick, 1e-9, "预览本次利润 == 真重算")
	t.eq(p["values"], real.values, "预览格值 == 真重算")
	t.eq(int(p["susp"]), Run.suspicion_preview(s), "预览嫌疑 == 回车后")
	var r := RunItems.use(s, "calculator")
	t.ok(r.ok and r.state.items.is_empty(), "计算器用掉")
	var back := r.state.clone()
	back.items = s.items
	t.eq(back.hash(), s.hash(), "除了抽屉，状态不变（不耗重算、不改账）")
	t.done()


func test_whiteout(t) -> void:
	var s := with_items(fresh(5), ["whiteout"])
	var old_uid := put(s, 0, "retail")
	var covered_uid := put(s, 1, "wholesale")
	s = Run.place(s, 0, 1).state   # 本回合把手牌 0 盖到 B1 上：wholesale 进弃牌堆
	var placed_uid := s.board_uid[1]
	t.eq(RunItems.use(s, "whiteout", 1).error, RunItems.ERR["this_turn"], "本回合的牌：不用修正液")
	t.eq(RunItems.use(s, "whiteout", 7).error, RunItems.ERR["bad_cell"], "空格：拒绝")
	var a := Run.recalc(s).state
	if a.phase != RunState.Phase.PLAY:
		t.done()
		return
	var r := RunItems.use(a, "whiteout", 1)
	t.ok(r.ok, "上回合的牌能拿回：" + r.error)
	var hand_uids: Array = r.state.hand.map(func(c: Dictionary) -> int: return int(c["uid"]))
	t.ok(hand_uids.has(placed_uid) and r.state.board[1] == -1, "回手、格清空")
	t.ok(not Array(r.state.board_uid).has(covered_uid) and covered_uid > 0, "被覆盖的牌不复原")
	t.ok(RunItems.old_cells(a).has(0) and old_uid > 0, "A1 上季遗留的牌也算旧牌")
	t.eq(r.state.items.size(), 0, "用掉")
	t.done()


func test_key(t) -> void:
	var s := with_items(fresh(6), ["key"])
	t.eq(RunItems.use(s, "key", 99999).error, RunItems.ERR["no_discard"], "弃牌堆里没有：拒绝")
	s.discard.append({"uid": s.next_uid, "card": data.cards.index_of("retail")})
	s.next_uid += 1
	var uid := int(s.discard.back()["uid"])
	var r := RunItems.use(s, "key", uid)
	t.ok(r.ok and r.state.discard.is_empty() == (s.discard.size() == 1), "从弃牌堆移走")
	t.ok(r.state.hand.any(func(c: Dictionary) -> bool: return int(c["uid"]) == uid), "回手")
	t.done()


func test_seal(t) -> void:
	var s := with_items(fresh(7), ["seal", "seal"])
	t.eq(RunItems.use(s, "seal").error, RunItems.ERR["not_audit"], "非审计季：无效")
	var au := s.clone()
	au.season_idx = data.audit_idx[0]
	au.audit_rule = "tight"
	au.audit_rules[0] = "tight"
	t.eq(Run.recalcs_per_season(au), 3, "「时间紧迫」只有 3 次")
	var r := RunItems.use(au, "seal")
	t.ok(r.ok and r.state.audit_rule == "", "盖章：本季规则置空")
	t.eq(String(r.state.item_flags["suppressed_rule"]), "tight", "暂存原规则")
	t.eq(Run.recalcs_per_season(r.state), 4, "规则不再生效（回到 4 次）")
	t.eq(RunItems.use(r.state, "seal").error, RunItems.ERR["sealed"], "同季第二次：拒绝")
	var back := SaveCodec.from_json(SaveCodec.to_json(r.state), data)
	t.ok(back != null and back.hash() == r.state.hash(), "盖章状态存档往返：" + SaveCodec.last_error)
	var bad := r.state.clone()
	bad.item_flags["suppressed_season"] = -1
	t.ok(SaveCodec.from_json(SaveCodec.to_json(bad), data) == null, "没有盖章记录的空规则：存档拒绝")
	var shop := as_shop(r.state)
	var nxt := Run.shop_next(shop)
	t.ok(nxt.ok and nxt.state.audit_rule == nxt.state.audit_rules[1], "下一季（年初）规则自动换成第 2 年的")
	t.done()


func test_radio(t) -> void:
	var s := with_items(fresh(8), ["radio", "radio"])
	var r := RunItems.use(s, "radio")
	t.ok(r.ok and bool(r.state.item_flags["reroll_shop"]), "出牌阶段：调台")
	t.eq(RunItems.use(r.state, "radio").error, RunItems.ERR["radio_set"], "已经调过：拒绝")
	var shop := as_shop(r.state)
	shop = Run.shop_delete(shop, int(shop.deck[0]["uid"])).state
	t.ok(RunItems.can_reroll(shop), "商店：可以换一批")
	var rr := RunItems.reroll_shop(shop)
	t.ok(rr.ok and rr.state.rng_state != shop.rng_state, "换一批：用局内 rng 重发")
	t.eq(int(rr.state.shop["deleted_uid"]), int(shop.shop["deleted_uid"]), "已删的牌保留（每店一次）")
	t.ok(not RunItems.can_reroll(rr.state) and not RunItems.reroll_shop(rr.state).ok, "只能一次")
	var direct := RunItems.use(as_shop(s), "radio")
	t.ok(direct.ok and not bool(direct.state.item_flags["reroll_shop"]), "商店里用：当场换一批")
	t.done()


func test_shredder(t) -> void:
	var s := with_items(fresh(9), ["shredder"])
	s.suspicion = 20
	t.eq(RunItems.use(s, "shredder", -1, []).error, RunItems.ERR["no_evidence"], "没有证据：不能用")
	var r := RunItems.use(s, "shredder", -1, [1, 3])
	t.ok(r.ok and r.state.suspicion == 0, "嫌疑 −30（下限 0）")
	t.eq(RunItems.shred_target([1, 3]), 3, "销毁编号最大的一份")
	t.eq(RunItems.shred_target([]), 0, "没有证据 = 0")
	t.done()


# ======================== 存档 / 剧情 ========================

func test_save_roundtrip(t) -> void:
	var s := with_items(fresh(10), ["coffee", "shredder"])
	s.item_flags["picked_season"] = 2
	s.item_flags["reroll_shop"] = true
	var back := SaveCodec.from_json(SaveCodec.to_json(s), data)
	t.ok(back != null, "往返成功：" + SaveCodec.last_error)
	if back != null:
		t.eq(Array(back.items), ["coffee", "shredder"], "items")
		t.eq(back.item_flags, s.item_flags, "item_flags")
		t.eq(back.hash(), s.hash(), "hash 一致")
	var d := SaveCodec.encode(fresh(10))
	d.erase("items")
	d.erase("item_flags")
	var legacy := SaveCodec.decode(d, data)
	t.ok(legacy != null and legacy.items.is_empty() and legacy.item_flags == RunState.ITEM_FLAGS_DEFAULT, "旧存档补默认值")
	var three := SaveCodec.encode(fresh(10))
	three["items"] = ["coffee", "key", "seal"]
	t.ok(SaveCodec.decode(three, data) == null, "超过抽屉容量：拒绝")
	var unknown := SaveCodec.encode(fresh(10))
	unknown["items"] = ["laptop"]
	t.ok(SaveCodec.decode(unknown, data) == null, "未知道具：拒绝")
	var extra := SaveCodec.encode(fresh(10))
	(extra["item_flags"] as Dictionary)["cheat"] = true
	t.ok(SaveCodec.decode(extra, data) == null, "item_flags 多键：拒绝")
	t.done()


func test_story_event(t) -> void:
	var sd := StoryDirector.new()
	sd.load()
	var s := fresh(11)
	var ids := []
	for e in sd.tick(s, s, {"events": ["item_used", "item_used:shredder"]}, PackedStringArray(), 0.9):
		ids.append(e["id"])
	t.ok(ids.has("aud_item_shredder"), "碎纸机：周有一句（%s）" % str(ids))
	ids = []
	for e in sd.tick(s, s, {"events": ["item_used", "item_used:seal"]}, PackedStringArray(), 0.9):
		ids.append(e["id"])
	t.ok(ids.has("aud_item_seal"), "印章：周有一句（%s）" % str(ids))
	t.done()
