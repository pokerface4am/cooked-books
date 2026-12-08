class_name StoryDirector
extends RefCounted
## 剧情导演（设计文档 11.0~11.4）：给定一次状态变化，算出这一刻该出的老板台词 / 审计员来件 / 结局 / 生涯选项。
## 纯函数风格：tick 不改任何内部状态，同样的输入永远给同样的输出（幂等）。「出过没有」全靠调用方传入的 fired：
##   - fired（PackedStringArray）：本局已显示过的事件 id（老板节点、once = run 的审计员台词、选项、结局），每局清空，
##     随局存档（读档继续时原样恢复，否则同一局会重播）。
##   - ctx.fired_slot：档案位级已显示过的 id（闲话、once = slot 的审计员台词），跨局保留。
##   调用方只把**真正显示了**的 id 记进去；没显示的下次 tick 条件仍满足时会再给（状态型条件），所以「其余留待下次」。
## 输出 tick → Array[Dictionary]，按 priority 从高到低：
##   {kind: "ending", id, priority, career: bool, collect: bool, title: {zh, en}, body: {zh, en}}
##   {kind: "option", id: "hand_over" | "resign", priority}
##   {kind: "boss", id, priority, once: "run" | "slot", chatter: bool, lines: [{zh, en}…]}
##   {kind: "auditor", id, group, priority, once, text: {zh, en}}
## 规则：老板每 tick 最多一个节点（取 priority 最高；同分取文件顺序靠前），没有节点时普通季结算后才抽闲话
## （roll < CHATTER_P，档案位内不重复）；审计员每 tick 最多一条（取 priority 最高的组，组内优先挑档案位里没出过的，
## 再按 hash(局种子, 组名) 定一条——同一局读档前后选的是同一条）。文案里的 {rule} 已替换成当年审计规则名。
## ctx 键（都可省）：cycle(1)、debt(0)、difficulty(next.difficulty)、evidence([])、clues_seen([])、daily(false)、
##   fired_slot([])、clean_streak(按 stats 推)、last_end("")、career_done(false)、events([]：调用方事件 hand_over / resign；
##   用了道具时带 "item_used" 与 "item_used:<道具 id>"，审计员条目用 {"event": "item_used", "item": "seal"} 接——
##   StoryRunner.on_item_used 发；2026-10-17 道具系统)。

const DEFAULT_DIR := "res://data/story"
const ENDING_PRIORITY := 1000
const OPTION_PRIORITY := 900
const BOSS_PRIORITY := 500     ## 老板事件 priority = 这个 + 节点 priority（闲话 = 这个）
const CHATTER_P := 0.25
const CLEAN_ENDING := "run_clean"
const RUN_ENDINGS: Array[String] = ["run_clean", "run_landing", "run_hearing", "run_layoff"]
const CAREER_ENDINGS: Array[String] = ["career_boss_gone", "career_resign"]

var data := StoryData.new()
var last_error := ""
var _group_of := {}    ## 事件 id → 组名（审计员 = group 或 id；老板节点 = id）
var _members := {}     ## 审计员组名 → [条目…]（文件顺序）


## 读并校验 dir 下全部剧情文件；有错返回 false，错误拼进 last_error（合法条目照常可用）。
func load(dir := DEFAULT_DIR) -> bool:
	data = StoryData.new()
	var ok := data.load_dir(dir)
	_group_of.clear()
	_members.clear()
	for n in data.boss_nodes:
		_group_of[n["id"]] = n["id"]
	for e in data.auditor:
		var g := String(e.get("group", e["id"]))
		_group_of[e["id"]] = g
		if not _members.has(g):
			_members[g] = []
		(_members[g] as Array).append(e)
	var ids := {}
	for e in data.endings:
		ids[e["id"]] = true
	for id in RUN_ENDINGS + CAREER_ENDINGS:
		if not ids.has(id):
			data.errors.append("endings.json：缺结局 " + id)
	last_error = "；".join(data.errors)
	return ok and data.errors.is_empty()


## 一次状态变化 prev → next（prev = null 表示开局）。roll ∈ [0, 1)：调用方的随机数，只用于闲话 25%。
func tick(prev: RunState, next: RunState, ctx: Dictionary, fired: PackedStringArray, roll: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if next == null or next.data == null:
		return out
	var options := career_options(next, ctx)
	var f := StoryDsl.facts(prev, next, ctx, _fired_groups(fired), options)
	var slot := _set_of(ctx.get("fired_slot", []))
	_add_endings(f, next, ctx, fired, out)
	for id in options:
		if not fired.has(id):
			out.append({"kind": "option", "id": id, "priority": OPTION_PRIORITY})
	var boss := _pick_boss(f, next, fired)
	if boss.is_empty():
		boss = _pick_chatter(f, next, fired, slot, roll)
	if not boss.is_empty():
		out.append(boss)
	var aud := _pick_auditor(f, next, fired, slot)
	if not aud.is_empty():
		out.append(aud)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["priority"]) > int(b["priority"]))
	return out


## 局终结算用哪个结局（RUN_ENDINGS 之一）；final 不在局终返回 ""。endings.json 里 kind = run 的按文件顺序取第一个满足的。
func run_ending(final: RunState, ctx: Dictionary) -> String:
	if final == null or final.data == null or final.phase != RunState.Phase.END:
		return ""
	var f := StoryDsl.facts(final, final, ctx, {}, [])
	for e in data.endings:
		if e["kind"] == "run" and StoryDsl.matches(e["cond"], f):
			return String(e["id"])
	return ""


## 当前状态下可选的生涯动作：审计季 2 出牌阶段（任意回合）且证据 3/3 → hand_over；清白通关结算 → resign。
## 每日挑战（ctx.daily）、档案位已达成生涯结局（ctx.career_done）时没有。
## Career actions: hand_over in any turn of the last audit season with 3/3 evidence; resign on a clean win.
## （hand_over 原为「审计季 2 第 1 回合」，2026-10-16 放宽为整季：读档或错过第 1 回合也还能交。）
func career_options(next: RunState, ctx: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if next == null or next.data == null or ctx.get("daily", false) == true or ctx.get("career_done", false) == true:
		return out
	var audits := next.data.audit_idx
	var last_audit: int = audits[audits.size() - 1] if not audits.is_empty() else -1
	if next.phase == RunState.Phase.PLAY and next.season_idx == last_audit and StoryDsl.evidence_count(ctx) >= 3:
		out.append("hand_over")
	if run_ending(next, ctx) == CLEAN_ENDING:
		out.append("resign")
	return out


## 结局文案（档案 / 结算页按 id 取）。没有返回 {}。
func ending(id: String) -> Dictionary:
	for e in data.endings:
		if e["id"] == id:
			return e
	return {}


# ======================== 内部 ========================

## 局终那一 tick 出本局结局；ctx.events 带 hand_over / resign 且条件满足时出生涯结局。
func _add_endings(f: Dictionary, next: RunState, ctx: Dictionary, fired: PackedStringArray, out: Array[Dictionary]) -> void:
	var ev: Dictionary = f["events"]
	var ids: Array[String] = []
	if ev.has("win") or ev.has("bust_suspicion") or ev.has("bust_quota"):
		ids.append(run_ending(next, ctx))
	for e in data.endings:
		if e["kind"] == "career" and StoryDsl.matches(e["cond"], f):
			ids.append(String(e["id"]))
	for id in ids:
		var e := ending(id)
		if e.is_empty() or fired.has(id):
			continue
		out.append({"kind": "ending", "id": id, "priority": ENDING_PRIORITY, "career": e["kind"] == "career",
			"collect": e.get("collect", true), "title": _fmt(e["title"], next), "body": _fmt(e["body"], next)})


func _pick_boss(f: Dictionary, next: RunState, fired: PackedStringArray) -> Dictionary:
	var best := {}
	for n in data.boss_nodes:
		if fired.has(n["id"]) or not StoryDsl.matches(n["trigger"], f):
			continue
		if best.is_empty() or float(n.get("priority", 0)) > float(best.get("priority", 0)):
			best = n
	if best.is_empty():
		return {}
	return {"kind": "boss", "id": best["id"], "priority": BOSS_PRIORITY + int(best.get("priority", 0)),
		"once": "run", "chatter": false, "lines": _fmt_lines(best["lines"], next)}


## 闲话：普通季（非审计季）结算后、本 tick 没有老板节点、roll < CHATTER_P；档案位内不重复。
func _pick_chatter(f: Dictionary, next: RunState, fired: PackedStringArray, slot: Dictionary, roll: float) -> Dictionary:
	if not (f["events"] as Dictionary).has("season_end") or next.data.is_audit_season(next.season_idx):
		return {}
	if roll >= CHATTER_P:
		return {}
	var pool: Array = data.chatter.filter(func(c): return not slot.has(c["id"]) and not fired.has(c["id"]))
	if pool.is_empty():
		return {}
	var c: Dictionary = pool[posmod(hash([next.seed, next.season_idx]), pool.size())]
	return {"kind": "boss", "id": c["id"], "priority": BOSS_PRIORITY, "once": "slot", "chatter": true,
		"lines": _fmt_lines(c["lines"], next)}


## 满足条件、组未用掉的条目里取 priority 最高的那组（同分取文件顺序靠前），再在组内定一条。
func _pick_auditor(f: Dictionary, next: RunState, fired: PackedStringArray, slot: Dictionary) -> Dictionary:
	var best := {}
	for e in data.auditor:
		if best.is_empty() or float(e["priority"]) > float(best["priority"]):
			if not _used(e, fired, slot) and StoryDsl.matches(e["trigger"], f):
				best = e
	if best.is_empty():
		return {}
	var g := String(_group_of[best["id"]])
	var members: Array = _members[g]
	var fresh: Array = members.filter(func(m): return not slot.has(m["id"]))
	var pool: Array = fresh if not fresh.is_empty() else members
	var e: Dictionary = pool[posmod(hash([next.seed, g]), pool.size())]
	return {"kind": "auditor", "id": e["id"], "group": g, "priority": int(e["priority"]), "once": e["once"],
		"text": _fmt(e["text"], next)}


## 组已用掉：同组任一条本局出过；once = slot 的还看档案位。
func _used(e: Dictionary, fired: PackedStringArray, slot: Dictionary) -> bool:
	for m in _members[_group_of[e["id"]]]:
		if fired.has(m["id"]) or (e["once"] == "slot" and slot.has(m["id"])):
			return true
	return false


func _fired_groups(fired: PackedStringArray) -> Dictionary:
	var g := {}
	for id in fired:
		g[_group_of.get(id, id)] = true
	return g


static func _set_of(v: Variant) -> Dictionary:
	var s := {}
	if v is Array or v is PackedStringArray:
		for x in v:
			s[String(x)] = true
	return s


## 替换占位符：{rule} = 当年审计规则名（按语言）。
static func _fmt(t: Dictionary, next: RunState) -> Dictionary:
	var out := {}
	for lang in ["zh", "en"]:
		var rule: String = next.data.audit_name(next.audit_rule, lang) if next.audit_rule != "" else "?"
		out[lang] = String(t.get(lang, "")).format({"rule": rule})
	return out


static func _fmt_lines(lines: Array, next: RunState) -> Array:
	return lines.map(func(l): return _fmt(l, next))
