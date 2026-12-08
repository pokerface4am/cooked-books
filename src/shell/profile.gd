class_name Profile
extends RefCounted
## 一个档案位（一段职业生涯）的元进度（ConfigFile，user://slots/<n>/profile.cfg，见 SlotStore）：跨局保留的统计、
## 解锁、成就与生涯字段，和「当前这一局」的存档（SaveStore，同目录 save.json）分开。
## Meta progress of one career slot: stats, unlocks, achievements and career fields (the run save lives next to it).
##   stats/runs_started        开过的局数（新游戏 / 再来一局 / 同种子重玩 / 重开都算；读档继续不算）
##   stats/runs_won|runs_lost  打完的局里赢 / 输的局数（中途重开、放弃的局不算输）
##   stats/best_profit         打完的局里最高的总利润（stats.total_profit）
##   stats/wins_by_difficulty  {难度 id: 赢的局数}
##   unlocks/cards|macros      已解锁的牌 / 宏 id（成就奖励追加进来；开局池 = 初始可用 + 这些，见 GameData.pool_cards）
##                             unlocked card / macro ids (achievement rewards are appended here)
##   achievements/ids          已达成的成就 id（达成顺序）/ achieved achievement ids, in order achieved
##   achievements/achieved_at  {成就 id: "YYYY-MM-DD"} 达成日期（本地）/ local date each was achieved
##   endings/seen              见过的结局 id（M5 用，现在空）
##   career/difficulty         档案位的难度（新建时选；暂停菜单的设置里可改，对局里下一季生效）/ the slot's difficulty
##   career/cycles             打完的局数 = 周期数（通关 / 出局都算；中途重开不算）/ finished runs (cycles)
##   career/debt               审计出局（嫌疑爆）次数，上限 DEBT_MAX；开局董事会目标 ×(1 + QUOTA_STEP × debt)
##                             suspicion busts, capped; each raises later runs' board targets by QUOTA_STEP
##   career/last_result        上一局结果 "win" / "lose"（"" = 还没打完过）/ last finished run's result
##   career/last_played        最后游玩日期 "YYYY-MM-DD"（开局 / 局终 / 进档时更新）/ last played date
##   story/fired_slot          档案位级已显示的剧情 id（闲话、once = slot 的审计员台词）/ story ids shown once per career
##   story/evidence            跨局看到过的证据编号（1~3 的并集）/ evidence numbers ever seen in this career
##   story/clues_seen          跨局看过的线索 id（并集）/ clue ids ever inspected
##   story/clean_streak        连续零假账的已结算季数（跨局累计；放过假账的季清零）/ seasons in a row without fakes
##   story/streak_base         当前季开始时本局的 fakes_placed（判断这一季干不干净；读档继续用）
##   story/last_end            上一局的 end_reason（"" / win / suspicion / quota / hand_over）/ last run's end_reason
##   story/career_done         达成的生涯结局（"" / hand_over / resign）；非空 = 档案位已完结 / career ending reached
## 每日挑战记录不在这里（全局，见 DailyRecords）。Daily records are global (DailyRecords), not per slot.
## 读失败（文件不存在 / 损坏）一律用默认值；手改坏的单项回默认；写失败只 push_warning，不影响游戏。
## path = "" 时不读不写（全用默认值）。record_* 改完立刻存盘；存盘前自动建目录。

const SEC_STATS := "stats"
const SEC_UNLOCKS := "unlocks"
const SEC_ENDINGS := "endings"
const SEC_ACH := "achievements"
const SEC_CAREER := "career"
const SEC_STORY := "story"
const CAREER_DONE := ["", "hand_over", "resign"]
const COUNT_KEYS: Array[String] = ["runs_started", "runs_won", "runs_lost"]
const CAREER_KEYS: Array[String] = ["difficulty", "cycles", "debt", "last_result", "last_played"]
const DEFAULT_DIFFICULTY := "standard"
const DEBT_MAX := 4
const QUOTA_STEP := 0.05
const RESULTS := ["", "win", "lose", "career"]

var path: String
var runs_started := 0
var runs_won := 0
var runs_lost := 0
var best_profit := 0.0
var wins_by_difficulty := {}
var unlocked_cards := PackedStringArray()
var unlocked_macros := PackedStringArray()
var endings_seen := PackedStringArray()
var achievements := PackedStringArray()
var achieved_at := {}
var difficulty := DEFAULT_DIFFICULTY
var cycles := 0
var debt := 0
var last_result := ""
var last_played := ""
var fired_slot := PackedStringArray()
var evidence_all := PackedInt32Array()
var clues_seen_all := PackedStringArray()
var clean_streak := 0
var streak_base := 0
var last_end := ""
var career_done := ""


func _init(p_path: String = "") -> void:
	path = p_path


## 从 path 读；文件不存在时保持默认并返回 true；损坏时返回 false（值保持默认），并把坏文件复制到 <path>.bad
## （下一次存盘会用默认值覆盖 path，留一份给玩家 / 开发者手工救回解锁）。
## Load from path. Missing file -> defaults, true. Corrupt -> defaults, false, and the bad file is copied to <path>.bad.
func load_file() -> bool:
	if path == "" or not FileAccess.file_exists(path):
		return true
	var cf := ConfigFile.new()
	var err := cf.load(path)
	if err != OK:
		push_warning("Profile：读取 %s 失败（%s），用默认值" % [path, error_string(err)])
		DirAccess.copy_absolute(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(path + ".bad"))
		return false
	for k in COUNT_KEYS:
		set(k, as_count(cf.get_value(SEC_STATS, k, 0)))
	best_profit = as_finite(cf.get_value(SEC_STATS, "best_profit", 0.0))
	wins_by_difficulty = _as_count_dict(cf.get_value(SEC_STATS, "wins_by_difficulty", {}))
	unlocked_cards = _as_ids(cf.get_value(SEC_UNLOCKS, "cards", PackedStringArray()))
	unlocked_macros = _as_ids(cf.get_value(SEC_UNLOCKS, "macros", PackedStringArray()))
	endings_seen = _as_ids(cf.get_value(SEC_ENDINGS, "seen", PackedStringArray()))
	achievements = _as_ids(cf.get_value(SEC_ACH, "ids", PackedStringArray()))
	achieved_at = _as_dates(cf.get_value(SEC_ACH, "achieved_at", {}))
	_load_career(cf)
	_load_story(cf)
	return true


## 生涯字段：难度须是非空字符串（是否是数据里的难度由 Shell 进档时查）；debt 夹到 DEBT_MAX；坏值回默认。
## Career fields; difficulty must be a non-empty string (checked against the data on slot entry), debt is clamped.
func _load_career(cf: ConfigFile) -> void:
	var d: Variant = cf.get_value(SEC_CAREER, "difficulty", DEFAULT_DIFFICULTY)
	difficulty = d if d is String and d != "" else DEFAULT_DIFFICULTY
	cycles = as_count(cf.get_value(SEC_CAREER, "cycles", 0))
	debt = mini(as_count(cf.get_value(SEC_CAREER, "debt", 0)), DEBT_MAX)
	var r: Variant = cf.get_value(SEC_CAREER, "last_result", "")
	last_result = r if r is String and RESULTS.has(r) else ""
	var lp: Variant = cf.get_value(SEC_CAREER, "last_played", "")
	last_played = lp if Daily.is_date(lp) else ""


## 剧情段（StoryRunner 读写）：坏值回默认；证据只留 1~3、去重排序。Story section; bad values fall back to defaults.
func _load_story(cf: ConfigFile) -> void:
	fired_slot = _as_ids(cf.get_value(SEC_STORY, "fired_slot", PackedStringArray()))
	clues_seen_all = _as_ids(cf.get_value(SEC_STORY, "clues_seen", PackedStringArray()))
	evidence_all = as_evidence(cf.get_value(SEC_STORY, "evidence", PackedInt32Array()))
	clean_streak = as_count(cf.get_value(SEC_STORY, "clean_streak", 0))
	streak_base = as_count(cf.get_value(SEC_STORY, "streak_base", 0))
	var le: Variant = cf.get_value(SEC_STORY, "last_end", "")
	last_end = le if le is String else ""
	var cd: Variant = cf.get_value(SEC_STORY, "career_done", "")
	career_done = cd if cd is String and CAREER_DONE.has(cd) else ""


## 证据编号：1~3 的整数（float 整数值也认），去重升序。Evidence numbers 1..3, unique, sorted.
static func as_evidence(v: Variant) -> PackedInt32Array:
	var have: Array[int] = []
	if v is Array or v is PackedInt32Array or v is PackedInt64Array or v is PackedFloat64Array:
		for x in v:
			var n := as_count(x)
			if n >= 1 and n <= 3 and not have.has(n):
				have.append(n)
	have.sort()
	return PackedInt32Array(have)


func save_file() -> bool:
	if path == "":
		return false
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var cf := ConfigFile.new()
	for k in COUNT_KEYS:
		cf.set_value(SEC_STATS, k, get(k))
	cf.set_value(SEC_STATS, "best_profit", best_profit)
	cf.set_value(SEC_STATS, "wins_by_difficulty", wins_by_difficulty)
	cf.set_value(SEC_UNLOCKS, "cards", unlocked_cards)
	cf.set_value(SEC_UNLOCKS, "macros", unlocked_macros)
	cf.set_value(SEC_ENDINGS, "seen", endings_seen)
	cf.set_value(SEC_ACH, "ids", achievements)
	cf.set_value(SEC_ACH, "achieved_at", achieved_at)
	for k in CAREER_KEYS:
		cf.set_value(SEC_CAREER, k, get(k))
	cf.set_value(SEC_STORY, "fired_slot", fired_slot)
	cf.set_value(SEC_STORY, "evidence", evidence_all)
	cf.set_value(SEC_STORY, "clues_seen", clues_seen_all)
	for k in ["clean_streak", "streak_base", "last_end", "career_done"]:
		cf.set_value(SEC_STORY, k, get(k))
	var err := cf.save(path)
	if err != OK:
		push_warning("Profile：写入 %s 失败（%s）" % [path, error_string(err)])
		return false
	return true


## 开了一局（difficulty 现在只为接口完整）。Started a run.
func record_run_start(_difficulty: String) -> void:
	runs_started += 1
	last_played = Daily.today()
	save_file()


## 一局打完（state.phase 必须是 END）：胜负、最高利润、按难度的胜场；生涯：周期 +1，嫌疑出局 debt +1（封顶）。
## A run finished: stats; career: cycles +1, and a suspicion bust adds one debt (capped at DEBT_MAX).
func record_run_end(state: RunState) -> void:
	if state == null or state.phase != RunState.Phase.END:
		return
	cycles += 1
	if state.end_reason == "suspicion":
		debt = mini(debt + 1, DEBT_MAX)
	# 交账是生涯结局，不算赢也不算输 / handing over is a career ending, neither win nor loss
	var career_exit := state.end_reason == "hand_over"
	last_result = "career" if career_exit else ("win" if state.won else "lose")
	last_played = Daily.today()
	if state.won:
		runs_won += 1
		wins_by_difficulty[state.difficulty] = int(wins_by_difficulty.get(state.difficulty, 0)) + 1
	elif not career_exit:
		runs_lost += 1
	var profit := float(state.stats.get("total_profit", 0.0))
	var first := runs_won + runs_lost == 1
	if is_finite(profit) and (first or profit > best_profit):
		best_profit = profit
	save_file()


## 记新达成的成就（Achievements.evaluate 的结果）与奖励（Achievements.rewards：{cards, macros}），date = 达成日期。
## 已有的 id 跳过；奖励去重追加进解锁列表。空列表不存盘。
## Record newly achieved ids and their rewards ({cards, macros}); existing ids are skipped, rewards appended without dupes.
func record_achievements(ids: PackedStringArray, rewards: Dictionary, date: String) -> void:
	if ids.is_empty():
		return
	for id in ids:
		if not achievements.has(id):
			achievements.append(id)
			achieved_at[id] = date
	unlocked_cards = _union(unlocked_cards, rewards.get("cards", PackedStringArray()))
	unlocked_macros = _union(unlocked_macros, rewards.get("macros", PackedStringArray()))
	save_file()


## 按已达成的成就补发奖励（牌表后来新增的、挂在旧成就上的牌 / 宏不会被追溯，这里补上）。有变化时存盘并返回 true。
## Re-grant rewards for already-achieved ids (cards added to the data after an achievement was earned are not retroactive otherwise).
func sync_rewards(data: GameData) -> bool:
	if data == null or achievements.is_empty():
		return false
	var r := Achievements.rewards(data, achievements)
	var cards := _union(unlocked_cards, r.get("cards", PackedStringArray()))
	var macros := _union(unlocked_macros, r.get("macros", PackedStringArray()))
	if cards.size() == unlocked_cards.size() and macros.size() == unlocked_macros.size():
		return false
	unlocked_cards = cards
	unlocked_macros = macros
	save_file()
	return true


## 下一局开局的董事会目标加码（给 Run.start 的 params.quota_bonus）。The board-target bonus for the next run.
func quota_bonus() -> float:
	return QUOTA_STEP * float(mini(debt, DEBT_MAX))


## 改档案位难度（暂停菜单的设置）并存盘。Change the slot's difficulty and save.
func set_difficulty(id: String) -> void:
	if id == "" or id == difficulty:
		return
	difficulty = id
	save_file()


## 进档时记最后游玩日期。Stamp the last-played date (on slot entry).
func touch() -> void:
	last_played = Daily.today()
	save_file()


# ======================== 坏值处理 ========================

## 计数：非负整数（ConfigFile 读回可能是 float，整数值也认），其余回 0。DailyRecords 也用。
static func as_count(v: Variant) -> int:
	if v is int and v >= 0:
		return v
	if v is float and is_finite(v) and v >= 0.0 and v == floorf(v) and v < 2147483647.0:
		return int(v)
	return 0


static func as_finite(v: Variant) -> float:
	if (v is int or v is float) and is_finite(float(v)):
		return float(v)
	return 0.0


## {字符串键: 非负整数}；值不对的条目丢掉。
static func _as_count_dict(v: Variant) -> Dictionary:
	var out := {}
	if not (v is Dictionary):
		return out
	for k in v:
		if k is String and (v[k] is int or v[k] is float):
			var n := as_count(v[k])
			if n > 0:
				out[k] = n
	return out


## 字符串 id 列表：PackedStringArray 或全是字符串的 Array 都认，去重保序；其余回空。
static func _as_ids(v: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if not (v is PackedStringArray or v is Array):
		return out
	for x in v:
		if not (x is String):
			return PackedStringArray()
		if not out.has(x):
			out.append(x)
	return out


## 去重并集（a 的顺序在前）。Union without duplicates, a's order first.
static func _union(a: PackedStringArray, b: Variant) -> PackedStringArray:
	var out := PackedStringArray(a)
	if b is PackedStringArray or b is Array:
		for x in b:
			if x is String and not out.has(x):
				out.append(x)
	return out


## {字符串键: 日期串}；不合法的条目丢掉。{string: "YYYY-MM-DD"}; bad entries dropped.
static func _as_dates(v: Variant) -> Dictionary:
	var out := {}
	if v is Dictionary:
		for k in v:
			if k is String and Daily.is_date(v[k]):
				out[k] = v[k]
	return out
