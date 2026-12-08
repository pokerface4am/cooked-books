class_name Achievements
extends RefCounted
## 成就判定（M6，纯静态，不碰文件 / UI）。
## 成就表：data/achievements.json → GameData.achievement_ids / achievements（{kind, arg, difficulties, name, desc}）；
## 达成后解锁什么由 cards.json / macros.json 的 unlock 字段反查（rewards()）。
##
## 调用约定：每局结束（phase == END）调用一次 evaluate(final_state, history_stats, already)。
## - history_stats（调用方从 Profile 取）：runs_started:int = 开过的局数，**含本局**
##   （Profile.record_run_start 开局时已 +1）。缺键按 0。
## - already：已达成的成就 id；返回值不会再含它们（first_bust 的「首次」语义靠它）。
## - 出局局同样判定：reach / pass / bust / max_cell / runs_started / macros_taken 都不要求通关。
## - 未结束的局、end_reason == "error"（bot 出错）返回空。
##
## 种类（kind，参数 arg）：
##   reach_season(季)   终局 season_idx ≥ arg（走到过该季）
##   pass_season(季)    终局 season_idx > arg，或通关
##   runs_started(n)    history_stats.runs_started ≥ n
##   bust_in_audit      没通关且死在审计季（嫌疑或没达标都算）
##   max_cell(x)        stats.max_cell ≥ x
##   win                通关；带 difficulties 时难度须在其中
##   no_fake_win        通关且 stats.fakes_placed == 0
##   susp_ratio_win(r)  通关且 stats.max_susp_ratio ≥ r
##   macros_taken(n)    终局拥有的宏数 ≥ n（宏只能在商店领，等于本局领过的宏数）


## 本局新达成的成就 id（成就表顺序）。
static func evaluate(s: RunState, history_stats: Dictionary,
		already: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	var out := PackedStringArray()
	if s == null or s.data == null or s.phase != RunState.Phase.END or s.end_reason == "error":
		return out
	for id in s.data.achievement_ids:
		if not already.has(id) and is_met(s, history_stats, s.data.achievements[id]):
			out.append(id)
	return out


## 单条成就是否满足（不看 already）。a 是 GameData.achievements 的一项。
static func is_met(s: RunState, history_stats: Dictionary, a: Dictionary) -> bool:
	var arg: float = a["arg"]
	match String(a["kind"]):
		"reach_season":
			return s.season_idx >= int(arg)
		"pass_season":
			return s.season_idx > int(arg) or s.won
		"runs_started":
			return int(history_stats.get("runs_started", 0)) >= int(arg)
		"bust_in_audit":
			return not s.won and s.data.is_audit_season(s.season_idx)
		"max_cell":
			return float(s.stats["max_cell"]) >= arg
		"win":
			var diffs: PackedStringArray = a["difficulties"]
			return s.won and (diffs.is_empty() or diffs.has(s.difficulty))
		"no_fake_win":
			return s.won and int(s.stats["fakes_placed"]) == 0
		"susp_ratio_win":
			return s.won and float(s.stats.get("max_susp_ratio", 0.0)) >= arg
		"macros_taken":
			return s.macros.size() >= int(arg)
	push_error("Achievements：未知种类 %s" % str(a["kind"]))
	return false


## 一组成就合起来解锁的牌 / 宏：{cards: PackedStringArray, macros: PackedStringArray}（去重，数据文件顺序）。
static func rewards(data: GameData, ids: PackedStringArray) -> Dictionary:
	var cs := PackedStringArray()
	var ms := PackedStringArray()
	for i in data.cards.count():
		if data.cards.unlocks[i] != "" and ids.has(data.cards.unlocks[i]):
			cs.append(data.cards.ids[i])
	for id in data.macro_ids:
		var u: String = data.macros[id]["unlock"]
		if u != "" and ids.has(u):
			ms.append(id)
	return {"cards": cs, "macros": ms}
