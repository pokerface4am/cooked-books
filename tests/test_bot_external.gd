extends RefCounted
## 外部 bot（BotExternal / ExternalView / ExternalIO）：协议字段、非法动作 → error + fallback、商店动作、
## 贪心建议的消费、placements 行数，以及 sim_main --bot=external --actions-file 子进程写出的 CSV 行数。
## 道具 / 英译 / 决策帮助的测试在 test_bot_external_items.gd。

const SIM_MAIN := "res://src/bot/sim_main.gd"
const STATE_KEYS := ["type", "seed", "season_idx", "season_name", "turn", "phase", "quota", "season_profit",
	"last_tick", "suspicion", "threshold", "susp_preview", "recalcs_left", "audit_rule", "macros", "hand",
	"board", "placed_this_turn", "shop", "legal", "items_enabled", "items", "last"]
const HAND_KEYS := ["idx", "id", "name", "role", "formula", "susp", "help"]
const BOARD_KEYS := ["cell", "card", "name", "formula", "value", "turn_placed", "phantom"]
const BAD3 := ["not json", "{\"action\":\"fly\"}", "{\"action\":\"place\",\"card\":99,\"cell\":\"Z9\"}"]
const BLOCK := ["{\"action\":\"place\",\"card\":0,\"cell\":\"A1\"}", "{\"action\":\"recalc\"}"]

var data := GameData.new()


func _init() -> void:
	if not data.load_dir():
		push_error("test_bot_external：GameData 加载失败：" + data.last_error)


## 3 条非法 + 重复「放 hand[0] 到 A1 → 回车」。商店里这两条都非法，第 3 条非法触发 shop_next 兜底。
func script_lines(blocks: int) -> PackedStringArray:
	var out := PackedStringArray(BAD3)
	for _k in blocks:
		out.append_array(PackedStringArray(BLOCK))
	return out


## 解析输出行；开头那条 reference（静态参考）单独测，这里跳过，下标与旧协议一致。
func parse(lines: PackedStringArray) -> Array:
	var out: Array = []
	for l in lines:
		var m = JSON.parse_string(l)
		if typeof(m) == TYPE_DICTIONARY and m.get("type") == "reference":
			continue
		out.append(m)
	return out


func of_type(msgs: Array, ty: String) -> Array:
	return msgs.filter(func(m): return typeof(m) == TYPE_DICTIONARY and m.get("type") == ty)


func test_parse_cell(t) -> void:
	t.eq(ExternalView.parse_cell("A1"), 0, "A1")
	t.eq(ExternalView.parse_cell("e4"), 19, "e4")
	t.eq(ExternalView.parse_cell("B2"), 6, "B2")
	t.eq(ExternalView.parse_cell(19.0), 19, "数字下标")
	for bad in ["F1", "A5", "A0", "", "AA", 20, -1, 1.5, null]:
		t.eq(ExternalView.parse_cell(bad), -1, "非法格 %s" % str(bad))
	t.eq(ExternalView.cell_name(7), "C2", "cell_name")
	t.done()


func test_protocol_fields_and_fallback(t) -> void:
	var io := ExternalIO.scripted(script_lines(400))
	var bot := BotExternal.new(io, true, false)
	var log: Array = []
	var s := bot.play_one(data, 1, "standard", {}, log)
	t.ok(s.phase == RunState.Phase.END and s.end_reason != "error", "打完一局且不是 error：%s" % s.end_reason)
	var first = JSON.parse_string(io.out_lines[0])
	t.eq(first.get("type"), "reference", "第一条是 reference")
	t.eq((first["cards"] as Array).size(), data.cards.count(), "reference 含全部牌")
	t.eq((first["items"] as Array).size(), Items.shared().ids.size(), "reference 含全部道具")
	var msgs := parse(io.out_lines)
	var states := of_type(msgs, "state")
	t.ok(states.size() > 5, "有多条 state")
	var st: Dictionary = states[0]
	for k in STATE_KEYS:
		t.ok(st.has(k), "state 有字段 %s" % k)
	t.eq(st["items_enabled"], true, "--items 透传")
	t.ok(not st.has("greedy_hint"), "hint 关时不带 greedy_hint")
	t.eq((st["board"] as Array).size(), 20, "board 20 格")
	t.eq((st["board"] as Array)[0].get("cell"), "A1", "board[0] 是 A1")
	var filled: Array = []
	for m in states:
		filled.append_array((m["board"] as Array).filter(func(e): return e["card"] != null))
	t.ok(not filled.is_empty(), "某条 state 的表上有牌")
	for k in BOARD_KEYS:
		t.ok(filled.is_empty() or (filled[0] as Dictionary).has(k), "有牌的 board 项有字段 %s" % k)
	for k in HAND_KEYS:
		t.ok((st["hand"][0] as Dictionary).has(k), "hand 项有字段 %s" % k)
	for k in ["id", "name", "desc"]:
		t.ok((st["audit_rule"] as Dictionary).has(k), "audit_rule.%s" % k)
	t.ok((st["legal"] as Array).has("place") and (st["legal"] as Array).has("recalc"), "legal")
	# 开头 3 条非法：3 条 error，随后自动 recalc 记一次 fallback
	t.eq(msgs[1].get("type"), "error", "非法 1 → error")
	t.eq(msgs[3].get("type"), "error", "非法 2 → error（中间重发 state）")
	t.eq(msgs[5].get("type"), "error", "非法 3 → error")
	for k in ["legal", "place_max", "recalcs_left", "placed_this_turn"]:
		t.ok((msgs[5] as Dictionary).has(k), "error 附带 %s" % k)
	t.ok(not ExternalErrors.has_cjk(String(msgs[5]["message"])), "error 是英文：%s" % msgs[5]["message"])
	t.ok(String(msgs[6].get("last", "")).begins_with("AUTO"), "第 3 次非法后自动推进")
	var ends := of_type(msgs, "end")
	t.eq(ends.size(), 1, "一条 end")
	var e: Dictionary = ends[0]
	for k in ["seed", "won", "end_reason", "season_idx", "total_profit", "fallbacks"]:
		t.ok(e.has(k), "end 有字段 %s" % k)
	t.ok(int(e["fallbacks"]) >= 1 and int(e["fallbacks"]) == bot.fallbacks, "fallback 计数")
	t.ok(int(e["illegal"]) >= 3, "非法计数")
	var n_placed := states.filter(func(m): return String(m["last"]).begins_with("placed hand")).size()
	t.eq(log.size(), n_placed, "placements 行数 = 被重算的放牌次数")
	t.done()


func test_eof_aborts(t) -> void:
	var io := ExternalIO.scripted(PackedStringArray(["{\"action\":\"place\",\"card\":0,\"cell\":\"B1\"}"]))
	var bot := BotExternal.new(io, false, false)
	var s := bot.play_one(data, 2, "standard", {}, [])
	t.ok(bot.aborted, "EOF → aborted")
	t.eq(s.end_reason, "error", "EOF 这局记 error")
	t.eq(of_type(parse(io.out_lines), "state").size(), 2, "读完 1 条后再发 1 条 state 才遇到 EOF")
	t.done()


func test_hint_consumed(t) -> void:
	var io := ExternalIO.scripted(PackedStringArray())
	var bot := BotExternal.new(io, false, true)
	var s := Run.new_run(data, 3, "standard", {})
	var h: Dictionary = bot._hint(s)
	t.ok(h.has("actions"), "回合开始有 greedy_hint")
	var acts: Array = h["actions"]
	t.eq(acts[acts.size() - 1], {"action": "recalc"}, "建议以 recalc 结尾")
	if acts.size() >= 2:
		var a0: Dictionary = acts[0]
		var r := Run.place(s, int(a0["card"]), ExternalView.parse_cell(a0["cell"]))
		t.ok(r.ok, "照建议放牌合法")
		bot._advance_plan(JSON.parse_string(JSON.stringify(a0)))   # 走一遍 JSON（数字变 float）
		var h2: Dictionary = bot._hint(r.state)
		t.eq((h2["actions"] as Array).size(), acts.size() - 1, "照做一步，建议少一步")
		bot._advance_plan({"action": "take_back", "cell": "A1"})
		t.ok(bot._hint(r.state).is_empty(), "偏离建议后本回合不再给")
	t.done()


## 用贪心推到第一个商店，再交给脚本化外部决策：选牌、非法宏下标、删牌、离店，然后 EOF。
func test_shop_actions(t) -> void:
	var s := _greedy_to_shop()
	t.ok(s != null, "能推到商店")
	if s == null:
		t.done()
		return
	var io := ExternalIO.scripted(PackedStringArray(["{\"action\":\"shop_pick_card\",\"idx\":0}",
		"{\"action\":\"shop_pick_macro\",\"idx\":9}", "{\"action\":\"shop_delete\",\"deck_idx\":0}",
		"{\"action\":\"shop_next\"}"]))
	var bot := BotExternal.new(io, false, true)
	bot.play_from(s, [])
	var msgs := parse(io.out_lines)
	var st0: Dictionary = msgs[0]
	t.eq(st0["phase"], "shop", "第一条是商店")
	for k in ["cards", "macros", "deck", "can_delete"]:
		t.ok((st0["shop"] as Dictionary).has(k), "shop.%s" % k)
	t.ok((st0["legal"] as Array).has("shop_next"), "商店可离开")
	t.ok(st0.has("greedy_hint"), "商店也有贪心建议")
	t.eq(int(msgs[1]["shop"]["card_taken"]), 0, "选了第 0 张")
	t.eq(msgs[2].get("type"), "error", "宏下标越界 → error")
	t.ok(bool(msgs[4]["shop"]["deleted"]), "删了牌")
	var last_state: Dictionary = of_type(msgs, "state").back()
	t.eq(last_state["phase"], "play", "离店后回到出牌")
	t.eq(int(last_state["season_idx"]), s.season_idx + 1, "进入下一季")
	t.ok(bot.aborted, "脚本读完 → EOF")
	t.done()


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
		if s.phase == RunState.Phase.SHOP:
			return s
	return null


## 子进程跑 sim_main --bot=external --actions-file：2 局，runs CSV 3 行（含表头）、bot 列 = llm。
func test_sim_main_csv(t) -> void:
	var dir := OS.get_user_data_dir().path_join("test_bot_external")
	DirAccess.make_dir_recursive_absolute(dir)
	var actions := dir.path_join("actions.txt")
	var f := FileAccess.open(actions, FileAccess.WRITE)
	f.store_string("\n".join(script_lines(600)) + "\n")
	f.close()
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"), "-s", SIM_MAIN,
		"--", "--bot=external", "--seed-start=1", "--seed-count=2", "--params=res://data/params.json",
		"--difficulty=standard", "--out-dir=" + dir, "--tag=ext", "--actions-file=" + actions, "--hint=off"])
	var out: Array = []
	var rc := OS.execute(OS.get_executable_path(), args, out, true)
	t.eq(rc, 0, "sim_main 退出码")
	var text := "\n".join(PackedStringArray(out))
	t.eq(text.count("\"type\":\"end\""), 2, "2 条 end")
	t.eq(text.count("\"type\":\"done\""), 1, "1 条 done")
	var runs := FileAccess.get_file_as_string(dir.path_join("runs_ext.csv")).strip_edges().split("\n")
	t.eq(runs.size(), 3, "runs CSV = 表头 + 2 行")
	t.ok(runs[0].ends_with(",items_used,items_enabled"), "外部 bot 的 runs 表头带道具两列")
	t.ok(runs.size() == 3 and runs[1].ends_with(",0,0"), "道具关：items_used 0、items_enabled 0")
	t.ok(runs.size() == 3 and runs[1].split(",")[1] == "llm" and runs[2].split(",")[1] == "llm", "bot 列 = llm")
	var pl := FileAccess.get_file_as_string(dir.path_join("placements_ext.csv")).strip_edges().split("\n")
	t.ok(pl.size() >= 2 and pl[0].begins_with("seed,bot,profile,season"), "placements CSV 有表头和数据")
	t.done()
