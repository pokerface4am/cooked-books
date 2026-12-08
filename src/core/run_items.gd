class_name RunItems
extends RefCounted
## 道具的 Run 命令（2026-10-17 道具系统；纯函数式静态命令，约定同 Run：不改入参，成功返回 clone 后改的新状态，
## 失败 ok=false、state=入参本身）。不改 run.gd：需要的 Run 内部状态全部经 RunState 字段（items / item_flags）操作。
## Item commands, same contract as Run (never mutate the input). run.gd is untouched: everything goes through RunState.
##
## 刷新 spawned(s)：刷新「轮次」= 刷出它们的那季季号——商店阶段 = 本季，出牌阶段 = 上一季（季末刷的道具留在房间里，
##   直到下一次季末换一批），局终 / 第 1 季出牌 = 没有。每轮按 Rng(局种子 + 轮次 + SPAWN_SALT) 从道具表里抽 1~2 件
##   （各占自己的点位，不重复）。纯函数：同一状态永远同一结果，读档后点位物件按它恢复，不进存档 world。
##   本轮拿过一件（item_flags.picked_season == 轮次）就全部消失（一季最多拿 1 件）；item_flags.disabled 时不刷。
## 拾取 pick(s, id)：抽屉 DRAWER_CAP = 2 格，满了拒绝（「抽屉满了」）。
## 使用 use(s, id, arg, evidence)：用后从抽屉移除；条件不满足时拒绝且不消耗。各道具：
##   coffee     recalcs_used − 1（须 > 0：Run.recalc 只比较 recalcs_used 与每季次数，减一即多一次，不改 run.gd）
##   calculator 只消耗；预览值由 preview(s) 算（与 Run.recalc 同一套求值 / 评级 / 末次倍率，不改状态）
##   whiteout   arg = 格号：上回合或更早放下的真牌回手，被它覆盖过的牌不复原；整年保留模式下表上是复制品，
##              改为把弃牌堆（其次牌库）里同名的原牌拿回手、复制品消失
##   key        arg = 弃牌堆里那张的 uid：回手
##   seal       审计季出牌阶段：audit_rule 暂存到 item_flags.suppressed_rule 并置空——Run.rules_for 读的就是
##              RunState.audit_rule（RuleCompiler 只在审计季且 audit_rule 非空时套审计 effect），所以本季剩下的重算
##              都不套审计规则（「时间紧迫」的 3 次也回到 4 次）；阈值的审计倍率（难度 audit_mul）不是规则，照旧。
##              不用手动恢复：审计季必是年末季，下一季必是年初，Run._start_season 会按 audit_rules[年] 重设 audit_rule；
##              最后一个审计季之后是局终。SaveCodec 的一致性检查认这个暂存（suppressed_season == 当前季）。
##   radio      出牌阶段：item_flags.reroll_shop = true（下一次商店可 reroll_shop 一次）；商店阶段：立刻重发
##   shredder   嫌疑 − SHRED_SUSP（下限 0）；evidence（档案位证据并集）为空时拒绝。销毁哪份见 shred_target，
##              证据在档案位 / 3D 世界里，不在 RunState，由调用方（RoomSync）删
## 商店重发 reroll_shop：用 RunState 的 rng 走 ShopGen.gen（与 Run 同一个生成器），保留本次已删的牌（删牌每店一次）。

const N := RunState.N
const DRAWER_CAP := 2
const SHRED_SUSP := 30
const SPAWN_SALT := 77
const SPAWN_MAX := 2

## 失败原因（中文，与 Run 的错误同风格；界面经 error_key 换成 item_err_<键> 的当前语言文案）。
const ERR := {
	"ended": "这一局已经结束",
	"disabled": "本局不用道具",
	"unknown": "没有这种道具",
	"not_here": "这里没有这件道具",
	"picked": "这一季已经拿过一件道具了",
	"full": "抽屉满了",
	"no_item": "抽屉里没有这件道具",
	"not_play": "只能在出牌阶段用",
	"not_shop": "只能在商店里用",
	"no_recalc": "本季还没重算过，咖啡先留着",
	"bad_cell": "这一格没有可以拿回的旧牌",
	"this_turn": "本回合放的牌直接点就能拿回",
	"no_original": "找不到这张牌的原牌",
	"no_discard": "弃牌堆里没有这张牌",
	"not_audit": "审计季才用得上印章",
	"sealed": "本季已经盖过章了",
	"radio_set": "收音机已经调好台了",
	"no_reroll": "这次商店不能换一批",
	"no_evidence": "没有证据可销毁",
}


# ======================== 查询 ========================

static func flag(s: RunState, key: String) -> Variant:
	return s.item_flags.get(key, RunState.ITEM_FLAGS_DEFAULT[key])


static func enabled(s: RunState) -> bool:
	return not bool(flag(s, "disabled")) and not Items.shared().ids.is_empty()


## 刷新轮次（见文件头）；-1 = 现在房间里没有道具。Spawn round; -1 = nothing in the room now.
static func spawn_round(s: RunState) -> int:
	match s.phase:
		RunState.Phase.SHOP:
			return s.season_idx
		RunState.Phase.PLAY:
			return s.season_idx - 1
	return -1


static func picked_this_round(s: RunState) -> bool:
	var r := spawn_round(s)
	return r >= 0 and int(flag(s, "picked_season")) == r


## 现在房间里有哪些道具（id，按点位无关的抽签顺序）。Items lying in the room right now.
static func spawned(s: RunState) -> PackedStringArray:
	var r := spawn_round(s)
	if r < 0 or not enabled(s) or picked_this_round(s):
		return PackedStringArray()
	return roll(s.seed, r)


## 第 round 轮刷哪几件：1 ~ SPAWN_MAX 件，不重复。Which items round `round` spawns.
static func roll(seed: int, round: int) -> PackedStringArray:
	var rng := Rng.new(seed + round + SPAWN_SALT)
	var n := 1 + rng.next_int(SPAWN_MAX)
	return PackedStringArray(rng.shuffle(Array(Items.shared().ids)).slice(0, n))


## 需要额外参数的道具：修正液 "cell"（格号）、钥匙 "discard"（弃牌 uid）；其余 ""。
static func arg_kind(id: String) -> String:
	match Items.shared().effect(id):
		"take_back_old":
			return "cell"
		"discard_pick":
			return "discard"
	return ""


## 修正液能拿回的格（阅读顺序）。Cells whiteout can take back.
static func old_cells(s: RunState) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in N:
		if _take_back_error(s, i) == "":
			out.append(i)
	return out


## 碎纸机销毁哪一份：证据并集里编号最大的（1~3；没有返回 0）。Which evidence the shredder destroys (0 = none).
static func shred_target(evidence: Array) -> int:
	var best := 0
	for v in evidence:
		if (v is int or v is float) and int(v) >= 1 and int(v) <= 3:
			best = maxi(best, int(v))
	return best


## 错误文本 → ERR 的键（界面换语言用；认不出返回 ""）。
static func error_key(msg: String) -> String:
	for k in ERR:
		if ERR[k] == msg:
			return k
	return ""


## 旧计算器的预览：与 Run.recalc 同一套求值（values / has / 本次利润 tick / 评级 / 回车后嫌疑），不改状态。
## Calculator preview, computed exactly like Run.recalc; the state is not touched.
static func preview(s: RunState) -> Dictionary:
	var rules := Run.rules_for(s)
	var db: CardDB = s.data.cards
	var vals := PackedFloat64Array()
	vals.resize(N)
	var hs := PackedByteArray()
	hs.resize(N)
	Evaluator.evaluate(s.board, db, rules, vals, hs, 0, EvalEnv.for_state(s, rules))
	var rating := Evaluator.rating(s.board, db, rules)
	var tick := Evaluator.profit(vals, hs, rules) * (1.0 + rating)
	if s.recalcs_used + 1 >= rules.recalcs_per_season:
		tick *= rules.tick_mul_last
	return {"values": vals, "has": hs, "tick": tick, "rating": rating, "susp": Run.suspicion_preview(s)}


static func can_reroll(s: RunState) -> bool:
	return s.phase == RunState.Phase.SHOP and bool(flag(s, "reroll_shop"))


# ======================== 命令 ========================

## 本局开 / 关道具（关 = 不再刷；抽屉里已有的照常能用）。Enable / disable spawning for this run.
static func set_enabled(s0: RunState, on: bool) -> Run.RunResult:
	var s := _clone(s0)
	s.item_flags["disabled"] = not on
	return _ok(s)


static func pick(s0: RunState, id: String) -> Run.RunResult:
	var why := pick_error(s0, id)
	if why != "":
		return _fail(s0, why)
	var s := _clone(s0)
	s.items.append(id)
	s.item_flags["picked_season"] = spawn_round(s)
	return _ok(s)


## 拾取不了的原因（"" = 能拾取）。Why id cannot be picked up ("" = it can).
static func pick_error(s: RunState, id: String) -> String:
	if s.phase == RunState.Phase.END:
		return ERR["ended"]
	if not enabled(s):
		return ERR["disabled"]
	if picked_this_round(s):
		return ERR["picked"]
	if not spawned(s).has(id):
		return ERR["not_here"]
	if s.items.size() >= DRAWER_CAP:
		return ERR["full"]
	return ""


## 用抽屉里的 id（见文件头）。arg：修正液 = 格号、钥匙 = 弃牌 uid；evidence：碎纸机要的档案位证据并集。
static func use(s0: RunState, id: String, arg: int = -1, evidence: Array = []) -> Run.RunResult:
	var why := use_error(s0, id, arg, evidence)
	if why != "":
		return _fail(s0, why)
	var s := _clone(s0)
	s.items.remove_at(s.items.find(id))
	match Items.shared().effect(id):
		"extra_recalc":
			s.recalcs_used -= 1
		"take_back_old":
			_take_back_old(s, arg)
		"discard_pick":
			var k := _find_uid(s.discard, arg)
			s.hand.append(s.discard[k])
			s.discard.remove_at(k)
		"suppress_audit":
			s.item_flags["suppressed_rule"] = s.audit_rule
			s.item_flags["suppressed_season"] = s.season_idx
			s.audit_rule = ""
		"reroll_shop":
			if s.phase == RunState.Phase.SHOP:
				_reroll(s)
			else:
				s.item_flags["reroll_shop"] = true
		"shred":
			s.suspicion = maxi(0, s.suspicion - SHRED_SUSP)
	return _ok(s)


## 用不了的原因（"" = 能用）。界面据此灰掉 / 提示，不消耗道具。Why id cannot be used right now.
static func use_error(s: RunState, id: String, arg: int = -1, evidence: Array = []) -> String:
	if s.phase == RunState.Phase.END:
		return ERR["ended"]
	if not Items.shared().has(id):
		return ERR["unknown"]
	if not s.items.has(id):
		return ERR["no_item"]
	var eff := Items.shared().effect(id)
	if eff == "shred":
		return "" if shred_target(evidence) > 0 else ERR["no_evidence"]
	if eff == "reroll_shop" and s.phase == RunState.Phase.SHOP:
		return ""
	if s.phase != RunState.Phase.PLAY:
		return ERR["not_play"]
	return _play_error(s, eff, arg)


## 商店「换一批」（收音机调过台才有，一次）。Shop re-deal, once per radio.
static func reroll_shop(s0: RunState) -> Run.RunResult:
	if s0.phase != RunState.Phase.SHOP:
		return _fail(s0, ERR["not_shop"])
	if not can_reroll(s0):
		return _fail(s0, ERR["no_reroll"])
	var s := _clone(s0)
	s.item_flags["reroll_shop"] = false
	_reroll(s)
	return _ok(s)


# ======================== 内部 ========================

static func _play_error(s: RunState, eff: String, arg: int) -> String:
	match eff:
		"extra_recalc":
			return "" if s.recalcs_used > 0 else ERR["no_recalc"]
		"take_back_old":
			return _take_back_error(s, arg)
		"discard_pick":
			return "" if _find_uid(s.discard, arg) >= 0 else ERR["no_discard"]
		"suppress_audit":
			if int(flag(s, "suppressed_season")) == s.season_idx and String(flag(s, "suppressed_rule")) != "":
				return ERR["sealed"]
			return "" if Run.is_audit(s) and s.audit_rule != "" else ERR["not_audit"]
		"reroll_shop":
			return ERR["radio_set"] if bool(flag(s, "reroll_shop")) else ""
	return ""


static func _take_back_error(s: RunState, cell: int) -> String:
	if cell < 0 or cell >= N or s.board[cell] < 0 or s.board_phantom[cell] != 0:
		return ERR["bad_cell"]
	if s.placed_this_turn(cell):
		return ERR["this_turn"]
	if Run.rules_for(s).board_keep_year and _find_original(s, s.board[cell]).is_empty():
		return ERR["no_original"]
	return ""


## 修正液：表上的牌回手、格清空（覆盖记录只属于本回合，旧牌没有，被盖掉的牌回不来）。整年保留模式见文件头。
## 统计 fakes_placed 不减：那张牌已经放过、嫌疑也已经算过。
static func _take_back_old(s: RunState, cell: int) -> void:
	if Run.rules_for(s).board_keep_year:
		var at := _find_original(s, s.board[cell])
		var pile: Array = s.discard if at["pile"] == "discard" else s.deck
		s.hand.append(pile[int(at["k"])])
		pile.remove_at(int(at["k"]))
	else:
		s.hand.append({"uid": s.board_uid[cell], "card": s.board[cell]})
	s.clear_cell(cell)


## 整年保留模式下表上复制品对应的原牌：弃牌堆优先，其次牌库。{pile, k} 或 {}。
static func _find_original(s: RunState, card: int) -> Dictionary:
	for pile_name in ["discard", "deck"]:
		var pile: Array = s.discard if pile_name == "discard" else s.deck
		for k in pile.size():
			if int(pile[k]["card"]) == card:
				return {"pile": pile_name, "k": k}
	return {}


## 用 RunState 的 rng 重新生成商店（ShopGen.gen，与 Run 同一个生成器）；本次已删的牌保留（删牌每店一次）。
static func _reroll(s: RunState) -> void:
	var del_uid := int(s.shop.get("deleted_uid", -1))
	var del_card := int(s.shop.get("deleted_card", -1))
	var rng := Rng.new()
	rng.set_state(s.rng_state)
	ShopGen.gen(s, rng)
	s.shop["deleted_uid"] = del_uid
	s.shop["deleted_card"] = del_card
	s.rng_state = rng.get_state()


static func _find_uid(pile: Array, uid: int) -> int:
	for k in pile.size():
		if int(pile[k]["uid"]) == uid:
			return k
	return -1


## clone 并把 item_flags 规整成固定键、固定顺序（旧状态缺键时补默认值）。
static func _clone(s0: RunState) -> RunState:
	var s := s0.clone()
	var f: Dictionary = RunState.ITEM_FLAGS_DEFAULT.duplicate()
	for k in f:
		if s.item_flags.has(k):
			f[k] = s.item_flags[k]
	s.item_flags = f
	return s


static func _ok(s: RunState) -> Run.RunResult:
	return Run.RunResult.new(true, "", s)


static func _fail(s: RunState, msg: String) -> Run.RunResult:
	return Run.RunResult.new(false, msg, s)
