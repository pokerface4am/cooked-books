class_name Run
extends RefCounted
## 一局的状态机（纯函数式静态命令集）。设计文档 1、2、3.2~3.5、10 节。
##
## 约定：
## - 每个命令接收 RunState，不修改入参；成功返回 clone 后修改的新状态，失败返回 ok=false、state=入参本身。
## - 所有随机只用 state.rng_state 驱动的 Rng（命令开始时取出、用完写回），RNG 消耗顺序固定：
##   开局：洗起始牌组 → 连抽各年审计规则（audit_rules）→ 季初洗牌 → 抽牌（不够时再洗）；商店：先抽牌、再洗宏。
## - RuleSet 不缓存，每次从 state 现编译（RuleCompiler.compile 很便宜），保证永远与 state 一致。
## - 规则判断（是否审计季、阈值、重算次数、抽牌数、清表规则等）只读编译出的 RuleSet，不在这里写死宏 id。

const N := 20
const EXTERNAL_ENDS: Array[String] = ["hand_over"]   ## Run.end_run 接受的结束原因


class RunResult:
	extends RefCounted
	var ok: bool = false
	var error: String = ""
	var state: RunState = null

	func _init(p_ok: bool, p_error: String, p_state: RunState) -> void:
		ok = p_ok
		error = p_error
		state = p_state


# ======================== 开局 ========================

## 开局（带错误信息）。未知难度 / 数据未加载 / 解锁池不合法时 ok=false、state=null。
## unlocked_cards / unlocked_macros：解锁池（白名单，可用的全部 id；空 = 全部可用，bot / 仿真 / 测试默认）。
## 玩家开局请传 data.pool_cards(profile 已解锁) / data.pool_macros(...)。池只影响商店，不消耗 RNG。
static func start(data: GameData, seed: int, difficulty: String, params: Dictionary,
		unlocked_cards: PackedStringArray = PackedStringArray(),
		unlocked_macros: PackedStringArray = PackedStringArray()) -> RunResult:
	if data == null or data.cards == null or data.quotas.is_empty():
		return RunResult.new(false, "GameData 未加载", null)
	if not data.difficulty.has(difficulty):
		return RunResult.new(false, "未知难度 %s" % difficulty, null)
	var cp := UnlockData.normalize_pool(unlocked_cards, data.cards.ids, _start_deck_ids(data), "牌")
	var mp := UnlockData.normalize_pool(unlocked_macros, data.macro_ids, PackedStringArray(), "宏")
	for res in [cp, mp]:
		if res["error"] != "":
			return RunResult.new(false, res["error"], null)
	# params 是系统边界（bot / 调参脚本直接传 Dictionary）：复用 Params 的校验，缺的键补默认值
	var perrs := PackedStringArray()
	var p := Params.parse_text(JSON.stringify(params), perrs)
	if not perrs.is_empty():
		return RunResult.new(false, "params 不合法：" + "；".join(perrs), null)
	var s := RunState.new()
	s.data = data
	s.seed = seed
	s.difficulty = difficulty
	s.params = p
	s.card_pool = cp["ids"]
	s.macro_pool = mp["ids"]
	var rng := Rng.new(seed)
	var deck: Array = []
	for c in data.start_deck:
		deck.append(s.new_card(c))
	s.deck = rng.shuffle(deck)
	_draw_rules(s, rng, data.year_of(data.season_count() - 1) + 1)
	_start_season(s, rng)
	s.rng_state = rng.get_state()
	return RunResult.new(true, "", s)


## 开局；失败时 push_error 并返回 null（要错误信息请用 start()）。解锁池参数同 start()。
static func new_run(data: GameData, seed: int, difficulty: String, params: Dictionary,
		unlocked_cards: PackedStringArray = PackedStringArray(),
		unlocked_macros: PackedStringArray = PackedStringArray()) -> RunState:
	var r := start(data, seed, difficulty, params, unlocked_cards, unlocked_macros)
	if not r.ok:
		push_error("Run.new_run：" + r.error)
	return r.state


# ======================== 出牌阶段 ========================

## 把第 hand_index 张手牌放进 cell（0~19）。
## - 目标格是本回合刚放的牌：换牌，旧牌回手牌，不占本回合放牌数。
## - 否则本回合已放数须 < place_max；目标格有牌时被覆盖：真牌进弃牌堆，幻影 / 整年保留模式的复制品直接消失。
## - board_keep_year：表上放的是复制品（新 uid），原牌立刻进弃牌堆。
static func place(s0: RunState, hand_index: int, cell: int) -> RunResult:
	if s0.phase != RunState.Phase.PLAY:
		return _fail(s0, "不在出牌阶段")
	if hand_index < 0 or hand_index >= s0.hand.size():
		return _fail(s0, "手牌下标 %d 越界" % hand_index)
	if cell < 0 or cell >= N:
		return _fail(s0, "格 %d 越界" % cell)
	var rules := rules_for(s0)
	var swap := s0.placed_this_turn(cell)
	if not swap and s0.turn_placements.size() >= rules.place_max:
		return _fail(s0, "本回合最多放 %d 张" % rules.place_max)
	var s := s0.clone()
	var h: Dictionary = s.hand[hand_index]
	s.hand.remove_at(hand_index)
	var cov := {}
	var covered := false
	if swap:
		var k := _placement_index(s, cell)
		var old: Dictionary = s.turn_placements[k]
		s.turn_placements.remove_at(k)
		s.clear_cell(cell)
		_return_to_hand(s, old)
		cov = old["cov"]
		covered = old["covered"]
	elif s.board[cell] >= 0:
		cov = _evict(s, cell, rules)
		covered = true
	var card: int = h["card"]
	var uid: int = h["uid"]
	var src_uid := -1
	if rules.board_keep_year:
		s.discard.append(h)
		src_uid = uid
		uid = s.next_uid
		s.next_uid += 1
	s.set_cell(cell, card, uid, s.turn, false)
	s.turn_placements.append({"card": card, "cell": cell, "covered": covered, "uid": uid,
		"src_uid": src_uid, "cov": cov})
	if _is_fake(s, card):
		s.stats["fakes_placed"] = int(s.stats["fakes_placed"]) + 1
	return _ok(s)


## 拿回本回合放在 cell 的牌（幻影 / 早先回合的牌不行）。它覆盖过的牌原样复原。
static func take_back(s0: RunState, cell: int) -> RunResult:
	if s0.phase != RunState.Phase.PLAY:
		return _fail(s0, "不在出牌阶段")
	if cell < 0 or cell >= N:
		return _fail(s0, "格 %d 越界" % cell)
	if not s0.placed_this_turn(cell):
		return _fail(s0, "只能拿回本回合放的牌")
	var s := s0.clone()
	var k := _placement_index(s, cell)
	var entry: Dictionary = s.turn_placements[k]
	s.turn_placements.remove_at(k)
	s.clear_cell(cell)
	_return_to_hand(s, entry)
	_restore_covered(s, cell, entry["cov"])
	return _ok(s)


## 回车重算。顺序：求值 → 本次利润（最后一次 × tick_mul_last）→ 嫌疑 → 判出局 → 判达标 → 判重算用尽 → 下一回合。
static func recalc(s0: RunState) -> RunResult:
	if s0.phase != RunState.Phase.PLAY:
		return _fail(s0, "不在出牌阶段")
	var rules := rules_for(s0)
	if s0.turn_placements.size() < rules.place_min:
		return _fail(s0, "本回合至少放 %d 张" % rules.place_min)
	var s := s0.clone()
	var db: CardDB = s.data.cards
	var env := EvalEnv.for_state(s, rules)   # 嫌疑取加嫌疑之前的值；每格重算次数 +1
	Evaluator.evaluate(s.board, db, rules, s.values, s.has, 0, env)
	s.board_ticks = env.ticks
	s.revealed = true
	s.last_rating = Evaluator.rating(s.board, db, rules)
	var tick_mul: float = rules.tick_mul_last if s.recalcs_used + 1 >= rules.recalcs_per_season else 1.0
	var tick := Evaluator.profit(s.values, s.has, rules) * (1.0 + s.last_rating)
	if tick_mul != 1.0:
		tick *= tick_mul
	s.last_tick = tick
	s.season_profit += tick
	_tally(s, rules, env, tick, tick_mul)
	s.suspicion = maxi(0, s.suspicion + Suspicion.gain(s.board, s.values, db, rules, s.suspicion))
	var ratio := float(s.suspicion) / float(maxi(1, rules.susp_threshold))
	s.stats["max_susp_ratio"] = maxf(float(s.stats["max_susp_ratio"]), ratio)
	s.recalcs_used += 1
	var rng := _rng_of(s)
	if s.suspicion >= rules.susp_threshold:
		_end(s, "suspicion")
	elif s.season_profit >= float(quota(s)):
		if s.season_idx >= s.data.season_count() - 1:
			_end(s, "win")
		else:
			if s.data.is_audit_season(s.season_idx):
				s.suspicion = 0
			s.discard.append_array(s.hand)
			s.hand = []
			s.phase = RunState.Phase.SHOP
			ShopGen.gen(s, rng)
	elif s.recalcs_used >= rules.recalcs_per_season:
		_end(s, "quota")
	else:
		s.discard.append_array(s.hand)
		s.hand = []
		s.turn += 1
		s.turn_placements = []
		_draw(s, rng, rules.draw_count)
	s.rng_state = rng.get_state()
	return _ok(s)


## 重算后的局内统计：累计利润、最大格值、按机制归因的利润（Archetype，加嫌疑之前调用）。
static func _tally(s: RunState, rules: RuleSet, env: EvalEnv, tick: float, tick_mul: float) -> void:
	s.stats["total_profit"] = float(s.stats["total_profit"]) + tick
	var mx: float = s.stats["max_cell"]
	for i in N:
		if s.has[i] != 0 and s.values[i] > mx:
			mx = s.values[i]
	s.stats["max_cell"] = mx
	var part := Archetype.split(s.board, s.values, s.has, s.data.cards, rules, env,
		Archetype.kept_mask(s, rules), s.last_rating, tick_mul)
	s.stats["arch"] = Archetype.accumulate(s.stats.get("arch"), part)


## 单格预览：用当前表格求值，返回 {value: float, has: bool, dependents: PackedInt32Array（直接引用本格的格）}。
## cell 越界返回 {}。
static func preview_cell(s: RunState, cell: int) -> Dictionary:
	if cell < 0 or cell >= N:
		return {}
	var rules := rules_for(s)
	var vals := PackedFloat64Array()
	vals.resize(N)
	var hs := PackedByteArray()
	hs.resize(N)
	Evaluator.evaluate(s.board, s.data.cards, rules, vals, hs, 0, EvalEnv.for_state(s, rules))
	return {"value": vals[cell], "has": hs[cell] != 0, "dependents": dependents(s.board, s.data.cards, cell)}


## 直接依赖 cell 的格（阅读顺序在它后面、且某个引用指向它）。
static func dependents(board: PackedInt32Array, db: CardDB, cell: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var r := Evaluator.row_of(cell)
	var c := Evaluator.col_of(cell)
	for j in range(cell + 1, N):
		var card: int = board[j]
		if card < 0:
			continue
		var rj := Evaluator.row_of(j)
		var cj := Evaluator.col_of(j)
		for q in db.ref_counts[card]:
			var hit := false
			match db.ref_slots[card * CardDB.MAX_REFS + q]:
				CardDB.Ref.LEFT:
					hit = rj == r and cj == c + 1
				CardDB.Ref.UP:
					hit = cj == c and rj == r + 1
				CardDB.Ref.UL:
					hit = rj == r + 1 and cj == c + 1
				CardDB.Ref.ROW:
					hit = rj == r and cj > c
				CardDB.Ref.COL:
					hit = cj == c and rj > r
			if hit:
				out.append(j)
				break
	return out


## 按当前表格「按回车后将到」的嫌疑：max(0, 嫌疑 + gain)。
static func suspicion_preview(s: RunState) -> int:
	var rules := rules_for(s)
	var vals := PackedFloat64Array()
	vals.resize(N)
	var hs := PackedByteArray()
	hs.resize(N)
	Evaluator.evaluate(s.board, s.data.cards, rules, vals, hs, 0, EvalEnv.for_state(s, rules))
	return maxi(0, s.suspicion + Suspicion.gain(s.board, vals, s.data.cards, rules, s.suspicion))


# ======================== 商店 ========================

## 三选一：选第 index 张（再选别的即改选）。
static func shop_take_card(s0: RunState, index: int) -> RunResult:
	if s0.phase != RunState.Phase.SHOP:
		return _fail(s0, "不在商店阶段")
	if index < 0 or index >= (s0.shop["cards"] as Array).size():
		return _fail(s0, "商店牌下标 %d 越界" % index)
	var s := s0.clone()
	s.shop["card_taken"] = index
	return _ok(s)


static func shop_untake_card(s0: RunState) -> RunResult:
	if s0.phase != RunState.Phase.SHOP:
		return _fail(s0, "不在商店阶段")
	var s := s0.clone()
	s.shop["card_taken"] = -1
	return _ok(s)


## 二选一宏。
static func shop_take_macro(s0: RunState, id: String) -> RunResult:
	if s0.phase != RunState.Phase.SHOP:
		return _fail(s0, "不在商店阶段")
	if not (s0.shop["macros"] as Array).has(id):
		return _fail(s0, "本次商店没有宏 %s" % id)
	var s := s0.clone()
	s.shop["macro_taken"] = id
	return _ok(s)


static func shop_untake_macro(s0: RunState) -> RunResult:
	if s0.phase != RunState.Phase.SHOP:
		return _fail(s0, "不在商店阶段")
	var s := s0.clone()
	s.shop["macro_taken"] = ""
	return _ok(s)


## 删 1 张牌（牌库 / 弃牌堆 / 表上的真牌）。每次商店 1 次；拥有的牌数须 > deck_min。
static func shop_delete(s0: RunState, uid: int) -> RunResult:
	if s0.phase != RunState.Phase.SHOP:
		return _fail(s0, "不在商店阶段")
	if int(s0.shop["deleted_uid"]) >= 0:
		return _fail(s0, "本次商店已经删过牌")
	if not can_delete(s0):
		return _fail(s0, "牌库不能少于 %d 张" % s0.data.deck_min)
	var s := s0.clone()
	var card := -1
	for pile in [s.deck, s.discard, s.hand]:
		var k := _find_uid(pile, uid)
		if k >= 0:
			card = pile[k]["card"]
			pile.remove_at(k)
			break
	if card < 0 and not rules_for(s).board_keep_year:
		for i in N:
			if s.board[i] >= 0 and s.board_phantom[i] == 0 and s.board_uid[i] == uid:
				card = s.board[i]
				s.clear_cell(i)
				break
	if card < 0:
		return _fail(s0, "找不到可删的牌 uid=%d" % uid)
	s.shop["deleted_uid"] = uid
	s.shop["deleted_card"] = card
	return _ok(s)


## 离开商店：领的牌进弃牌堆、宏加入，进入下一季。
static func shop_next(s0: RunState) -> RunResult:
	if s0.phase != RunState.Phase.SHOP:
		return _fail(s0, "不在商店阶段")
	if s0.season_idx + 1 >= s0.data.season_count():
		return _fail(s0, "已经是最后一季")
	var s := s0.clone()
	var taken: int = s.shop["card_taken"]
	if taken >= 0:
		s.discard.append(s.new_card(int(s.shop["cards"][taken])))
	var m: String = s.shop["macro_taken"]
	if m != "" and not s.macros.has(m):
		var keep_before := rules_for(s).board_keep_year
		s.macros.append(m)
		if not keep_before and rules_for(s).board_keep_year:
			_enter_keep_year(s)
	s.season_idx += 1
	var rng := _rng_of(s)
	_start_season(s, rng)
	s.rng_state = rng.get_state()
	return _ok(s)


## 玩家主动结束本局（剧情的生涯动作，设计文档 11.4）：只接受 EXTERNAL_ENDS 里的原因（"hand_over" = 把表格交给审计员）；
## 只在出牌阶段可用；不计利润、不消耗 RNG。是否「有资格」由 StoryDirector.career_options 判断，这里不重复。
## Player-chosen run end (career action); only during play; no RNG. Eligibility is StoryDirector's call.
static func end_run(s0: RunState, reason: String) -> RunResult:
	if not EXTERNAL_ENDS.has(reason):
		return _fail(s0, "未知的结束原因 %s" % reason)
	if s0.phase != RunState.Phase.PLAY:
		return _fail(s0, "不在出牌阶段")
	var s := s0.clone()
	_end(s, reason)
	return _ok(s)


## 改难度（暂停菜单的设置）：记成 pending_difficulty，下一季开始时生效（不动本季规则，不消耗 RNG）；
## 与当前难度相同 = 撤销待生效的改动。局终后没有下一季，返回失败。
## Change difficulty from the next season on (kept as pending_difficulty; no RNG use). Same as current = cancel.
static func set_pending_difficulty(s0: RunState, id: String) -> RunResult:
	if not s0.data.difficulty.has(id):
		return _fail(s0, "未知难度 %s" % id)
	if s0.phase == RunState.Phase.END:
		return _fail(s0, "这一局已经结束")
	var s := s0.clone()
	s.pending_difficulty = "" if id == s.difficulty else id
	return _ok(s)


# ======================== 查询辅助 ========================

static func rules_for(s: RunState) -> RuleSet:
	return RuleCompiler.compile(s.data, s.difficulty, s.macros, s.season_idx, s.audit_rule, s.params)


static func quota(s: RunState) -> int:
	return RuleCompiler.quota_for(s.data, s.season_idx, s.macros, s.difficulty, quota_bonus(s))


## 生涯加码（params.quota_bonus，开局定、整局不变）。Career quota bonus (fixed at run start).
static func quota_bonus(s: RunState) -> float:
	return float(s.params.get("quota_bonus", 0.0))


## 下一季用的难度（有待生效的就是它）。Difficulty the next season will use.
static func next_difficulty(s: RunState) -> String:
	return s.pending_difficulty if s.pending_difficulty != "" else s.difficulty


static func threshold(s: RunState) -> int:
	return rules_for(s).susp_threshold


static func recalcs_per_season(s: RunState) -> int:
	return rules_for(s).recalcs_per_season


static func is_audit(s: RunState) -> bool:
	return s.data.is_audit_season(s.season_idx)


static func season_name(s: RunState, lang: String = "zh") -> String:
	return s.data.season_name(s.season_idx, lang)


## 玩家拥有的牌数：牌库 + 弃牌 + 手牌 + 表上真牌（幻影不算；整年保留模式下表上是复制品，也不算）。
static func owned_count(s: RunState) -> int:
	var n: int = s.deck.size() + s.discard.size() + s.hand.size()
	if not rules_for(s).board_keep_year:
		for i in N:
			if s.board[i] >= 0 and s.board_phantom[i] == 0:
				n += 1
	return n


static func can_delete(s: RunState) -> bool:
	return s.phase == RunState.Phase.SHOP and int(s.shop.get("deleted_uid", -1)) < 0 \
		and owned_count(s) > s.data.deck_min


# ======================== 内部 ========================

static func _ok(s: RunState) -> RunResult:
	return RunResult.new(true, "", s)


static func _fail(s: RunState, msg: String) -> RunResult:
	return RunResult.new(false, msg, s)


static func _rng_of(s: RunState) -> Rng:
	var r := Rng.new()
	r.set_state(s.rng_state)
	return r


static func _start_deck_ids(data: GameData) -> PackedStringArray:
	var out := PackedStringArray()
	for ci in data.start_deck:
		out.append(data.cards.id_of(ci))
	return out


static func _is_fake(s: RunState, card: int) -> bool:
	return s.data.cards.role(card) == CardDB.Role.FAKE


static func _find_uid(pile: Array, uid: int) -> int:
	for k in pile.size():
		if int(pile[k]["uid"]) == uid:
			return k
	return -1


static func _placement_index(s: RunState, cell: int) -> int:
	for k in s.turn_placements.size():
		if int(s.turn_placements[k]["cell"]) == cell:
			return k
	push_error("Run：格 %d 标为本回合放置，但 turn_placements 里没有记录" % cell)
	return -1


## 把一条本回合放置撤回手牌（不动表格）。整年保留模式下取回的是弃牌堆里的原牌。
static func _return_to_hand(s: RunState, entry: Dictionary) -> void:
	var src: int = entry["src_uid"]
	if src >= 0:
		var k := _find_uid(s.discard, src)
		if k >= 0:
			s.hand.append(s.discard[k])
			s.discard.remove_at(k)
		else:
			push_error("Run：整年保留模式下找不到原牌 uid=%d" % src)
	else:
		s.hand.append({"uid": entry["uid"], "card": entry["card"]})
	if _is_fake(s, int(entry["card"])):
		s.stats["fakes_placed"] = int(s.stats["fakes_placed"]) - 1


## 覆盖：移走 cell 上的牌，返回复原所需信息。真牌进弃牌堆；幻影与整年保留模式的复制品直接消失。
static func _evict(s: RunState, cell: int, rules: RuleSet) -> Dictionary:
	var phantom := s.board_phantom[cell] != 0
	var to_discard := not phantom and not rules.board_keep_year
	var cov := {"uid": s.board_uid[cell], "card": s.board[cell], "turn": s.board_turn[cell],
		"phantom": phantom, "discarded": to_discard, "ticks": s.board_ticks[cell]}
	if to_discard:
		s.discard.append({"uid": s.board_uid[cell], "card": s.board[cell]})
	s.clear_cell(cell)
	return cov


static func _restore_covered(s: RunState, cell: int, cov: Dictionary) -> void:
	if cov.is_empty():
		return
	if cov["discarded"]:
		var k := _find_uid(s.discard, int(cov["uid"]))
		if k >= 0:
			s.discard.remove_at(k)
		else:
			push_error("Run：复原被覆盖的牌时弃牌堆里找不到 uid=%d" % int(cov["uid"]))
	s.set_cell(cell, int(cov["card"]), int(cov["uid"]), int(cov["turn"]), bool(cov["phantom"]))
	s.board_ticks[cell] = int(cov.get("ticks", 0))


static func _end(s: RunState, reason: String) -> void:
	s.phase = RunState.Phase.END
	s.end_reason = reason
	s.won = reason == "win"


## 抽 n 张：牌库不够先把弃牌堆洗回（整体洗牌），仍不够抽完为止。
static func _draw(s: RunState, rng: Rng, n: int) -> void:
	if s.deck.size() < n:
		s.deck = rng.shuffle(s.deck + s.discard)
		s.discard = []
	for _k in mini(n, s.deck.size()):
		s.hand.append(s.deck.pop_front())


## audit_rules 补到 years 条（同一 rng 依次抽）。开局一次抽齐；之后只有旧存档（缺后面年份）才会在年初补抽。
static func _draw_rules(s: RunState, rng: Rng, years: int) -> void:
	while s.audit_rules.size() < years:
		s.audit_rules.append(s.data.audit_ids[rng.next_int(s.data.audit_ids.size())])


## 季开始：（有待生效的难度先换上）年初公示本年审计规则（audit_rules[年]）→ 清表 → 弃牌堆洗回 → 重置季内状态 → 自动填充 → 抽牌。
static func _start_season(s: RunState, rng: Rng) -> void:
	if s.pending_difficulty != "":   # 暂停菜单改的难度从这一季起生效 / pending difficulty takes effect now
		s.difficulty = s.pending_difficulty
		s.pending_difficulty = ""
	if s.data.is_year_start(s.season_idx):
		var y := s.data.year_of(s.season_idx)
		_draw_rules(s, rng, y + 1)
		s.audit_rule = s.audit_rules[y]
	var rules := rules_for(s)
	_clear_board(s, rules)
	s.discard.append_array(s.hand)
	s.hand = []
	s.deck = rng.shuffle(s.deck + s.discard)
	s.discard = []
	s.values.fill(0.0)
	s.has.fill(0)
	s.revealed = false
	s.season_profit = 0.0
	s.last_tick = 0.0
	s.last_rating = 0.0
	s.recalcs_used = 0
	s.turn = 0
	s.turn_placements = []
	s.shop = {}
	s.phase = RunState.Phase.PLAY
	if rules.autofill_card_id != "" and s.board[0] < 0:
		var ci := s.data.cards.index_of(rules.autofill_card_id)
		if ci >= 0:
			s.set_cell(0, ci, s.next_uid, -1, true)
			s.next_uid += 1
	_draw(s, rng, rules.draw_count)


## 切到整年保留模式（宏「长期挂账」刚拿到）：整年模式下表上是复制品、原牌在弃牌堆。表上现有的真牌
## 是季末清表模式下放的原牌，把原牌送进弃牌堆、表上换成复制品（新 uid），否则之后覆盖 / 清表时原牌会凭空消失。
static func _enter_keep_year(s: RunState) -> void:
	for i in N:
		if s.board[i] >= 0 and s.board_phantom[i] == 0:
			s.discard.append({"uid": s.board_uid[i], "card": s.board[i]})
			s.board_uid[i] = s.next_uid
			s.next_uid += 1


## 季末清表：
## - 幻影牌一律移除。
## - 季末清表模式：清全表（freeze_cells 里的格保留）；整年保留模式：只在刚过完审计季后清。
## - 清下来的真牌进弃牌堆；整年保留模式下表上是复制品，直接消失。
## - 留下的牌 board_turn 置 -1（不再算「本回合放的」）。
static func _clear_board(s: RunState, rules: RuleSet) -> void:
	var keep_year := rules.board_keep_year
	var full_clear := not keep_year or (s.season_idx > 0 and s.data.is_audit_season(s.season_idx - 1))
	for i in N:
		if s.board[i] < 0:
			continue
		if s.board_phantom[i] != 0:
			s.clear_cell(i)
			continue
		var frozen := rules.freeze_cells.has(i)
		if full_clear and not frozen:
			if not keep_year:
				s.discard.append({"uid": s.board_uid[i], "card": s.board[i]})
			s.clear_cell(i)
		else:
			s.board_turn[i] = -1
