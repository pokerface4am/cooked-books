class_name BotBase
extends RefCounted
## bot 基类 + 一整局的驱动器 play_run。
##
## 子类实现：
##   decide_turn(s) -> [{hand_index, cell, uid}]：本回合按顺序执行的 0~2 次放牌（回合开始时调用一次）。
##     放第 1 张后手牌下标会变，play_run 按 uid 重新定位手牌（没给 uid 才用 hand_index）。
##   decide_shop(s) -> {card_index: -1|0~2, macro_id: "" | 宏 id, delete_uid: -1 | uid}
##   begin_run(s)：每局开局后调用一次（随机 bot 在这里按种子重置自己的 Rng）。
##
## play_run 里任何 RunResult.ok = false 都视为 bot 的 bug：push_error、中止该局，
## 返回的状态 phase = END、end_reason = "error"（sim_main 照常写进 runs.csv，由报告统计 error 条数）。

## 一局最多执行多少步（重算 + 商店），防止 bot / 状态机 bug 导致死循环。正常一局 ≤ 8 季 × 6 + 7。
const MAX_STEPS := 400
## CardDB.Role 下标 → placements.csv 的 role 字符串
const ROLE_NAMES := ["source", "mul", "add", "agg", "cond", "link", "fake", "clean"]


func bot_name() -> String:
	return "base"


func begin_run(_s: RunState) -> void:
	pass


func decide_turn(_s: RunState) -> Array:
	return []


func decide_shop(_s: RunState) -> Dictionary:
	return {"card_index": -1, "macro_id": "", "delete_uid": -1}


## 驱动一整局。log 追加 placements 行：
## {season, turn, card_id, role, cell, covered(0/1), tick, susp_after}——每张本回合放下且参与了重算的牌一行，
## tick = 该次重算的本次利润（含期末冲刺倍率），susp_after = 重算后的嫌疑。
## card_pool / macro_pool：解锁池，原样传给 Run.start（空 = 全部可用）。
static func play_run(bot: BotBase, data: GameData, seed: int, difficulty: String, params: Dictionary,
		log: Array, card_pool: PackedStringArray = PackedStringArray(),
		macro_pool: PackedStringArray = PackedStringArray()) -> RunState:
	var r := Run.start(data, seed, difficulty, params, card_pool, macro_pool)
	if not r.ok:
		push_error("play_run seed=%d：开局失败：%s" % [seed, r.error])
		var e := RunState.new()
		e.data = data
		e.seed = seed
		e.difficulty = difficulty
		return _as_error(e)
	var s: RunState = r.state
	bot.begin_run(s)
	var db: CardDB = data.cards
	var steps := 0
	while s.phase != RunState.Phase.END:
		steps += 1
		if steps > MAX_STEPS:
			return _fail(s, seed, "超过 %d 步仍未结束" % MAX_STEPS)
		if s.phase == RunState.Phase.PLAY:
			var plan: Array = bot.decide_turn(s)
			for p in plan:
				var hi := _hand_index(s, p)
				r = Run.place(s, hi, int(p["cell"]))
				if not r.ok:
					return _fail(s, seed, "place(%d, %d)：%s" % [hi, int(p["cell"]), r.error])
				s = r.state
			var pre := s
			r = Run.recalc(s)
			if not r.ok:
				return _fail(s, seed, "recalc：" + r.error)
			s = r.state
			for tp in pre.turn_placements:
				var card: int = tp["card"]
				log.append({"season": pre.season_idx, "turn": pre.turn, "card_id": db.id_of(card),
					"role": ROLE_NAMES[db.role(card)], "cell": int(tp["cell"]),
					"covered": 1 if tp["covered"] else 0, "tick": s.last_tick, "susp_after": s.suspicion})
		elif s.phase == RunState.Phase.SHOP:
			var d: Dictionary = bot.decide_shop(s)
			var ci: int = d.get("card_index", -1)
			if ci >= 0:
				r = Run.shop_take_card(s, ci)
				if not r.ok:
					return _fail(s, seed, "shop_take_card(%d)：%s" % [ci, r.error])
				s = r.state
			var mid: String = d.get("macro_id", "")
			if mid != "":
				r = Run.shop_take_macro(s, mid)
				if not r.ok:
					return _fail(s, seed, "shop_take_macro(%s)：%s" % [mid, r.error])
				s = r.state
			var du: int = d.get("delete_uid", -1)
			if du >= 0:
				r = Run.shop_delete(s, du)
				if not r.ok:
					return _fail(s, seed, "shop_delete(%d)：%s" % [du, r.error])
				s = r.state
			r = Run.shop_next(s)
			if not r.ok:
				return _fail(s, seed, "shop_next：" + r.error)
			s = r.state
		else:
			return _fail(s, seed, "未知阶段 %d" % s.phase)
	return s


# ---------------- 商店辅助（子类共用） ----------------

## 玩家拥有的牌（与 Run.shop_delete 可删范围一致）：牌库 + 弃牌 + 手牌 + 表上真牌（整年保留模式下表上是复制品，不算）。
## 返回 [{uid, card}]，顺序固定：牌库 → 弃牌 → 手牌 → 表格阅读顺序。
static func owned_cards(s: RunState) -> Array:
	var out: Array = []
	for pile in [s.deck, s.discard, s.hand]:
		for c in pile:
			out.append({"uid": int(c["uid"]), "card": int(c["card"])})
	if not Run.rules_for(s).board_keep_year:
		for i in Evaluator.N:
			if s.board[i] >= 0 and s.board_phantom[i] == 0:
				out.append({"uid": s.board_uid[i], "card": s.board[i]})
	return out


## 拥有的第一张 card_id 牌的 uid；没有返回 -1。
static func owned_uid_of(s: RunState, card_id: String) -> int:
	var ci := s.data.cards.index_of(card_id)
	if ci < 0:
		return -1
	for c in owned_cards(s):
		if int(c["card"]) == ci:
			return int(c["uid"])
	return -1


static func owned_count_of_role(s: RunState, role: int) -> int:
	var n := 0
	for c in owned_cards(s):
		if s.data.cards.role(int(c["card"])) == role:
			n += 1
	return n


# ---------------- 内部 ----------------

static func _hand_index(s: RunState, p: Dictionary) -> int:
	var uid: int = p.get("uid", -1)
	if uid >= 0:
		for k in s.hand.size():
			if int(s.hand[k]["uid"]) == uid:
				return k
		return -1   # 找不到：交给 Run.place 报越界
	return int(p.get("hand_index", -1))


static func _fail(s: RunState, seed: int, msg: String) -> RunState:
	push_error("play_run seed=%d 季 %d 回合 %d：%s" % [seed, s.season_idx, s.turn, msg])
	return _as_error(s.clone())


static func _as_error(s: RunState) -> RunState:
	s.phase = RunState.Phase.END
	s.end_reason = "error"
	s.won = false
	return s
