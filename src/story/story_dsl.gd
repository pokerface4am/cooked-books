class_name StoryDsl
extends RefCounted
## 剧情触发条件 DSL（老板节点 / 审计员台词 / 结局共用；设计文档 11.1 / 11.2 / 11.4）。纯函数。
## 条件是一个对象，多个键之间是 AND。先把 (prev, next, ctx, fired) 算成一张「事实表」facts()，再逐键比对 matches()。
##
## 事件键（这一 tick 发生了什么，由 prev → next 推出；ctx.events 里调用方追加的也算）：
##   "event": 名字或名字数组（任一发生即真）。名字见 EVENTS：
##     run_start（prev == null，开局）、recalc（一次重算）、season_start（换季，商店 → 下一季）、
##     season_end（出牌 → 商店，即本季达标结算）、bust_suspicion / bust_quota / win（进入局终）、
##     fake_covered（本 tick 新放的牌盖住了一张假账牌）、clean_placed（本 tick 新放了一张合规类牌）、
##     hand_over / resign（只来自 ctx.events：玩家点了「把表格交给审计员」/「递辞呈」）、
##     item_used（只来自 ctx.events：用了一件道具；调用方同时带 "item_used:<道具 id>"，见下面的 item 键）。
##   "item": 道具 id      = 本 tick 用了这件道具（ctx.events 里有 "item_used:<id>"；2026-10-17 道具系统）。
##   "season_end": [季下标…]  = season_end 且 next.season_idx 在列表里。
##   "audit_passed": k        = 第 k 个审计季（data.audit_idx[k]，0 起）结算通过；最后一季的通过就是 win。
## 状态键（看 next 的当前状态，满足就一直满足——一局内不重复靠 fired 过滤）：
##   "season" / "turn": [整数…]；"phase": "play" | "shop" | "end"（或数组）；"difficulty": 名字或数组；
##   "daily": bool；"last_end": 上一局的 end_reason（ctx.last_end）；"macro_has": 宏 id；"end_reason": 名字或数组；
##   "option": "hand_over" | "resign"（StoryDirector.career_options 里有它）；"clue_seen": 线索 id（ctx.clues_seen）。
## 数值键："<指标>_ge": x（指标 ≥ x）、"<指标>_lt": x（指标 < x）。指标见 METRICS / metrics_of。
## 顺序键（引用组名；审计员条目的组 = group，缺省 = 自己的 id；老板节点的组 = 节点 id）：
##   "after": [组…]  本局已出过其中任一组；"unless": [组…]  本局一个都没出过。

const EVENTS: Array[String] = ["run_start", "recalc", "season_start", "season_end", "bust_suspicion",
	"bust_quota", "win", "fake_covered", "clean_placed", "hand_over", "resign", "item_used"]
const PHASES: Array[String] = ["play", "shop", "end"]
## 指标：cycle / debt（ctx）、susp_ratio（next 嫌疑 / 当季阈值）、prev_susp_ratio（prev 的同一比值；审计季通过后
## next 嫌疑已清零，所以「过审时嫌疑高不高」看它）、cell（stats.max_cell）、fakes（stats.fakes_placed）、
## macros（已拿宏数）、recalcs（本季已重算次数）、recalcs_left（本季剩余重算）、quota_ratio（本季利润 / 目标）、
## evidence（ctx.evidence 里 1~3 的个数）、clean_streak（连续零假账的已结算季数）、seen（ctx.clues_seen 个数）。
const METRICS: Array[String] = ["cycle", "debt", "susp_ratio", "prev_susp_ratio", "cell", "fakes", "macros",
	"recalcs", "recalcs_left", "quota_ratio", "evidence", "clean_streak", "seen"]
## 键 → 值的形状：names = 字符串或非空字符串数组；name = 字符串；ints = 非空整数数组；int；bool
const KEYS := {"event": "names", "season_end": "ints", "audit_passed": "int", "season": "ints", "turn": "ints",
	"phase": "names", "difficulty": "names", "daily": "bool", "last_end": "names", "macro_has": "name",
	"end_reason": "names", "after": "names", "unless": "names", "option": "name", "clue_seen": "name",
	"item": "name"}


# ======================== 校验 ========================

## 合法返回 ""，否则返回错误说明。groups：已知组名（after / unless 引用要在里面；传 {} 跳过这项检查）。
static func validate(trig: Variant, groups: Dictionary = {}) -> String:
	if not (trig is Dictionary) or (trig as Dictionary).is_empty():
		return "条件须是非空对象"
	for k in trig:
		var why := _validate_key(String(k), trig[k], groups)
		if why != "":
			return "%s：%s" % [k, why]
	return ""


static func _validate_key(k: String, v: Variant, groups: Dictionary) -> String:
	if not KEYS.has(k):
		var metric := k.substr(0, k.length() - 3)
		if (k.ends_with("_ge") or k.ends_with("_lt")) and METRICS.has(metric):
			return "" if (v is float or v is int) else "须是数"
		return "未知键"
	var shape: String = KEYS[k]
	var ok: bool
	match shape:
		"names":
			ok = v is String or (v is Array and not (v as Array).is_empty() and (v as Array).all(func(x): return x is String))
		"name":
			ok = v is String
		"ints":
			ok = v is Array and not (v as Array).is_empty() and (v as Array).all(_is_int)
		"int":
			ok = _is_int(v)
		"bool":
			ok = v is bool
	if not ok:
		return "值的形状须是 " + shape
	var names := _names(v) if shape == "names" else PackedStringArray()
	if k == "event" and names.size() != _count_in(names, EVENTS):
		return "未知事件 " + str(v)
	if k == "phase" and names.size() != _count_in(names, PHASES):
		return "未知阶段 " + str(v)
	if (k == "after" or k == "unless") and not groups.is_empty() and names.size() != _count_in(names, groups.keys()):
		return "引用了不存在的组 " + str(v)
	return ""


static func _is_int(x: Variant) -> bool:
	return x is int or (x is float and float(x) == floorf(float(x)))


static func _count_in(names: PackedStringArray, pool: Array) -> int:
	return names.size() - Array(names).filter(func(n): return not pool.has(n)).size()


# ======================== 事实表 ========================

## fired_groups：本局已出过的组（{组名: true}）；options：career_options 的结果。
static func facts(prev: RunState, next: RunState, ctx: Dictionary, fired_groups: Dictionary,
		options: Array) -> Dictionary:
	var data: GameData = next.data
	return {"events": events_of(prev, next, ctx), "season": next.season_idx, "turn": next.turn,
		"phase": phase_name(next.phase), "difficulty": String(ctx.get("difficulty", next.difficulty)),
		"daily": ctx.get("daily", false) == true, "last_end": String(ctx.get("last_end", "")),
		"macros": next.macros, "end_reason": next.end_reason, "fired_groups": fired_groups,
		"options": options, "clues_seen": Array(ctx.get("clues_seen", [])),
		"audit_idx": data.audit_idx, "last_season": data.season_count() - 1,
		"metrics": metrics_of(prev, next, ctx)}


static func phase_name(p: int) -> String:
	return PHASES[clampi(p, 0, PHASES.size() - 1)]


## 本 tick 的事件集合 {名字: true}。
static func events_of(prev: RunState, next: RunState, ctx: Dictionary) -> Dictionary:
	var ev := {}
	for e in ctx.get("events", []):
		ev[String(e)] = true
	if prev == null:
		ev["run_start"] = true
		return ev
	var same_season := prev.season_idx == next.season_idx
	if prev.phase == RunState.Phase.PLAY and same_season and next.recalcs_used == prev.recalcs_used + 1:
		ev["recalc"] = true
	if not same_season:
		ev["season_start"] = true
	if prev.phase == RunState.Phase.PLAY and next.phase == RunState.Phase.SHOP:
		ev["season_end"] = true
	if prev.phase != RunState.Phase.END and next.phase == RunState.Phase.END:
		match next.end_reason:
			"win":
				ev["win"] = true
			"suspicion":
				ev["bust_suspicion"] = true
			"quota":
				ev["bust_quota"] = true
	_placement_events(prev, next, ev)
	return ev


## 本 tick 新放的牌（next.turn_placements 里 prev 没有的 uid）：合规类 → clean_placed；盖住假账牌 → fake_covered。
static func _placement_events(prev: RunState, next: RunState, ev: Dictionary) -> void:
	var old := {}
	for p in prev.turn_placements:
		old[int(p["uid"])] = true
	var db: CardDB = next.data.cards
	for p in next.turn_placements:
		if old.has(int(p["uid"])):
			continue
		if db.role(int(p["card"])) == CardDB.Role.CLEAN:
			ev["clean_placed"] = true
		var cov: Dictionary = p.get("cov", {})
		if p.get("covered", false) and int(cov.get("card", -1)) >= 0 and db.role(int(cov["card"])) == CardDB.Role.FAKE:
			ev["fake_covered"] = true


static func metrics_of(prev: RunState, next: RunState, ctx: Dictionary) -> Dictionary:
	var prev_ratio := 0.0
	if prev != null:
		prev_ratio = float(prev.suspicion) / float(maxi(1, Run.threshold(prev)))
	return {"cycle": int(ctx.get("cycle", 1)), "debt": int(ctx.get("debt", 0)),
		"susp_ratio": float(next.suspicion) / float(maxi(1, Run.threshold(next))),
		"prev_susp_ratio": prev_ratio,
		"cell": float(next.stats.get("max_cell", 0.0)), "fakes": int(next.stats.get("fakes_placed", 0)),
		"macros": next.macros.size(), "recalcs": next.recalcs_used,
		"recalcs_left": Run.recalcs_per_season(next) - next.recalcs_used,
		"quota_ratio": next.season_profit / float(maxi(1, Run.quota(next))),
		"evidence": evidence_count(ctx), "clean_streak": clean_streak(next, ctx),
		"seen": (ctx.get("clues_seen", []) as Array).size()}


## ctx.evidence 里 1、2、3 各算一次（数字可能是 float）。
static func evidence_count(ctx: Dictionary) -> int:
	var have := {}
	for v in ctx.get("evidence", []):
		if (v is int or v is float) and int(v) >= 1 and int(v) <= 3:
			have[int(v)] = true
	return have.size()


## 连续零假账的已结算季数：优先 ctx.clean_streak（调用方逐季维护）；没给时只能算「整局一张假账没放」的情形：
## 已结算季数（商店阶段 / 通关时含当前季），放过假账则为 0。
static func clean_streak(next: RunState, ctx: Dictionary) -> int:
	if ctx.has("clean_streak"):
		return int(ctx["clean_streak"])
	if int(next.stats.get("fakes_placed", 0)) > 0:
		return 0
	var done_now := next.phase == RunState.Phase.SHOP or (next.phase == RunState.Phase.END and next.won)
	return next.season_idx + (1 if done_now else 0)


# ======================== 比对 ========================

static func matches(trig: Dictionary, f: Dictionary) -> bool:
	for k in trig:
		if not _check(String(k), trig[k], f):
			return false
	return true


static func _check(k: String, v: Variant, f: Dictionary) -> bool:
	var ev: Dictionary = f["events"]
	match k:
		"event":
			return _any_in(v, ev)
		"season_end":
			return ev.has("season_end") and _int_in(f["season"], v)
		"audit_passed":
			return _audit_passed(int(v), f)
		"season", "turn":
			return _int_in(f[k], v)
		"phase", "difficulty", "last_end", "end_reason":
			return _names(v).has(f[k])
		"daily":
			return bool(v) == f["daily"]
		"macro_has":
			return (f["macros"] as PackedStringArray).has(String(v))
		"after":
			return _any_in(v, f["fired_groups"])
		"unless":
			return not _any_in(v, f["fired_groups"])
		"option":
			return (f["options"] as Array).has(String(v))
		"clue_seen":
			return (f["clues_seen"] as Array).has(String(v))
		"item":
			return ev.has("item_used:" + String(v))
	var x := float((f["metrics"] as Dictionary).get(k.substr(0, k.length() - 3), 0.0))
	return x >= float(v) if k.ends_with("_ge") else x < float(v)


static func _audit_passed(k: int, f: Dictionary) -> bool:
	var idx: PackedInt32Array = f["audit_idx"]
	if k < 0 or k >= idx.size():
		return false
	var ev: Dictionary = f["events"]
	if idx[k] == int(f["last_season"]):
		return ev.has("win")
	return ev.has("season_end") and int(f["season"]) == idx[k]


static func _names(v: Variant) -> PackedStringArray:
	if v is String:
		return PackedStringArray([v])
	return PackedStringArray(v as Array)


static func _any_in(v: Variant, pool: Dictionary) -> bool:
	for n in _names(v):
		if pool.has(n):
			return true
	return false


static func _int_in(x: int, list: Variant) -> bool:
	for n in list:
		if int(n) == x:
			return true
	return false
