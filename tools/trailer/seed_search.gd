extends SceneTree
## 宣传片选局：纯逻辑层（不开画面）用 BotGreedy 打 N 个种子，找适合拍的「展示回合」。
## 用法：godot --headless --path . -s res://tools/trailer/seed_search.gd -- --from=1 --count=300
##
## 展示回合 T（出牌阶段、贪心 bot 下一步要放牌）要满足：
##   - 第 2 季以后，表上已经有 ≥ min_filled 张牌（画面够满）；
##   - 贪心这一回合放 ≥ 2 张，重算后嫌疑比例 < 0.8，且这局之前从没到过 0.8（审计员「嫌疑 80%」台词还没说过）；
##   - 重算后仍在同一季的出牌阶段，手里有一张假账牌：放下去以后「按回车后将到」落在阈值的 [0.8, 1.0) 之间
##     （重算后会触发审计员台词、但不会被抓）。
## 和游戏里一致：开局参数 = data.params 原样、牌池 / 宏池 = 新档案的起始解锁。
## 输出按「展示回合的本次利润」排序的候选，trailer.gd 用 --seed / --turns 重放到同一个回合。

const DIFFICULTY := "standard"
var min_filled := 9      ## --min-filled=N
var min_season := 2      ## --min-season=N
const MAX_STEPS := 400

var _dbg := {}
var _cards := PackedStringArray()
var _macros := PackedStringArray()


func _hit(k: String) -> void:
	_dbg[k] = int(_dbg.get(k, 0)) + 1


func _initialize() -> void:
	var from := 1
	var count := 200
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--from="):
			from = int(a.substr(7))
		elif a.begins_with("--count="):
			count = int(a.substr(8))
		elif a.begins_with("--min-filled="):
			min_filled = int(a.substr(13))
		elif a.begins_with("--min-season="):
			min_season = int(a.substr(13))
	var data := GameData.new()
	if not data.load_dir():
		push_error("seed_search：GameData 加载失败：" + data.last_error)
		quit(1)
		return
	# 和游戏里新档案一致：没解锁任何东西时的起始牌池 / 宏池（RunFlow.pools_for → GameData.pool_cards / pool_macros）
	_cards = data.pool_cards(PackedStringArray())
	_macros = data.pool_macros(PackedStringArray())
	print("seed_search：起始牌池 %d 张、宏池 %d 个" % [_cards.size(), _macros.size()])
	var found: Array = []
	for seed in range(from, from + count):
		var c := _search(data, seed)
		if not c.is_empty():
			found.append(c)
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["tick"] > b["tick"])
	print("seed_search：%d 个种子里 %d 个有展示回合" % [count, found.size()])
	print("seed_search：各关卡通过次数 ", _dbg)
	for c in found.slice(0, 15):
		print("seed=%d turns=%d season=%d filled=%d place=%d tick=%s season_profit=%s/%s susp=%d→fake %d/%d (%.2f, line %.1f) fake=%s@%d fake_tick=%s" % [
			c["seed"], c["turns"], c["season"], c["filled"], c["place"], c["tick"], c["season_profit"], c["quota"],
			c["susp"], c["fake_next"], c["thr"], c["ratio"], c["line"], c["fake_id"], c["fake_cell"], c["fake_tick"]])
	quit(0)


## 一个种子：返回第一个合格的展示回合（找不到返回 {}）。turns = 从开局起要先替 bot 走多少个「出牌回合」。
func _search(data: GameData, seed: int) -> Dictionary:
	var r := Run.start(data, seed, DIFFICULTY, data.params.duplicate(), _cards, _macros)
	if not r.ok:
		return {}
	var s: RunState = r.state
	var bot := BotGreedy.new()
	bot.begin_run(s)
	var turns := 0
	var max_ratio := 0.0
	for step in MAX_STEPS:
		if s.phase == RunState.Phase.END:
			return {}
		if s.phase == RunState.Phase.SHOP:
			s = _shop(s, bot)
			if s == null:
				return {}
			continue
		var plan: Array = bot.decide_turn(s)
		var thr := Run.threshold(s)
		var cand := {}
		_hit("a_play")
		if s.season_idx >= min_season:
			_hit("b_season2")
			if _filled(s) >= min_filled:
				_hit("c_filled")
				if plan.size() >= 2:
					_hit("d_plan2")
					if max_ratio < 0.8:
						_hit("e_ratio")
		if s.season_idx >= min_season and _filled(s) >= min_filled and plan.size() >= 2 and max_ratio < 0.8:
			cand = _try_showcase(s, plan, thr, max_ratio)
		if not cand.is_empty():
			cand["seed"] = seed
			cand["turns"] = turns
			return cand
		s = _play(s, plan)
		if s == null:
			return {}
		turns += 1
		max_ratio = maxf(max_ratio, float(s.suspicion) / maxf(1.0, float(Run.threshold(s))))
	return {}


## T 合格就返回描述，否则 {}。
## 审计员「嫌疑过半」「嫌疑 80%」两组台词各一局一次：这局之前没到过的那条线，假账牌要把嫌疑推过去（但不到阈值）。
func _try_showcase(t: RunState, plan: Array, thr: int, max_ratio: float) -> Dictionary:
	var line := 0.5 if max_ratio < 0.5 else 0.8
	var before := _filled(t)
	var s := _play(t, plan)
	if s == null or s.phase != RunState.Phase.PLAY or s.season_idx != t.season_idx:
		return {}
	_hit("f_same_season")
	var tick := s.last_tick
	if float(s.suspicion) / float(thr) >= line:
		return {}
	_hit("g_susp_ok")
	if Run.recalcs_per_season(s) - s.recalcs_used < 1:
		return {}
	_hit("h_recalc_left")
	var best := {}
	var db: CardDB = s.data.cards
	for h in s.hand.size():
		var card: int = s.hand[h]["card"]
		if db.role(card) != CardDB.Role.FAKE:
			continue
		_hit("i_fake_in_hand")
		for cell in RunState.N:
			if s.board[cell] >= 0:
				continue
			var p := Run.place(s, h, cell)
			if not p.ok:
				continue
			var nxt := Run.suspicion_preview(p.state)
			var ratio := float(nxt) / float(Run.threshold(p.state))
			_hit("j_ratio_%.1f" % snappedf(ratio, 0.1))
			if ratio < line or ratio >= 1.0:
				continue
			var rc := Run.recalc(p.state)
			if not rc.ok or rc.state.phase == RunState.Phase.END:
				continue
			if best.is_empty() or rc.state.last_tick > float(best["fake_tick"]):
				best = {"fake_id": db.id_of(card), "fake_hand": h, "fake_cell": cell, "fake_next": nxt,
					"ratio": ratio, "line": line, "fake_tick": rc.state.last_tick}
	if best.is_empty():
		return {}
	best.merge({"season": t.season_idx, "filled": before, "place": plan.size(), "tick": tick,
		"season_profit": s.season_profit, "quota": Run.quota(s), "susp": s.suspicion, "thr": thr})
	return best


static func _play(s0: RunState, plan: Array) -> RunState:
	var s := s0
	for p in plan:
		var r := Run.place(s, BotBase._hand_index(s, p), int(p["cell"]))
		if not r.ok:
			return null
		s = r.state
	var rc := Run.recalc(s)
	return rc.state if rc.ok else null


static func _shop(s0: RunState, bot: BotGreedy) -> RunState:
	var s := s0
	var d: Dictionary = bot.decide_shop(s)
	var r: Run.RunResult
	if int(d.get("card_index", -1)) >= 0:
		r = Run.shop_take_card(s, int(d["card_index"]))
		if r.ok:
			s = r.state
	if String(d.get("macro_id", "")) != "":
		r = Run.shop_take_macro(s, String(d["macro_id"]))
		if r.ok:
			s = r.state
	if int(d.get("delete_uid", -1)) >= 0:
		r = Run.shop_delete(s, int(d["delete_uid"]))
		if r.ok:
			s = r.state
	r = Run.shop_next(s)
	return r.state if r.ok else null


static func _filled(s: RunState) -> int:
	var n := 0
	for i in RunState.N:
		if s.board[i] >= 0:
			n += 1
	return n
