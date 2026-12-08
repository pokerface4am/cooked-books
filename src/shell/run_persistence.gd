class_name RunPersistence
extends RefCounted
## 外壳的存档 / 元进度胶水：监听 GameController 的 run_started / state_committed，同步写 SaveStore 与 Profile。
## Shell glue between the 2D controller and the save / meta files.
## 绑定（bind）：存档与 Profile 跟着「当前上下文」走——某个档案位（user://slots/<n>/，见 SlotStore），或每日挑战
##   （SlotStore.DAILY_ROOT，Profile 只在内存里），或没有（路径 ""，不读不写；冒烟测试直接开局时就是这样）。
##   每日记录 daily（DailyRecords，user://daily.cfg）是全局的，不随绑定变。
##   bind() switches the save + Profile to a slot, to the daily run (in-memory Profile), or to nothing.
##   run_started(s)       新局（新游戏 / 再来一局 / 同种子重玩 / 重开）：world 清空、Profile.record_run_start、写盘。
##   state_committed(s)   每条 Run 命令成功后（放牌 / 拿回 / 移动 / 重算 / 商店三步 / 离店 / 改难度）：
##                        s 未结束 → 写盘；s 是 END → 删存档 + 局终结算（_settle，每局只记一次）。
## 局终结算：档案位局 → Profile.record_run_end（周期 +1、嫌疑出局 debt +1）→ Achievements.evaluate → 新成就与奖励
##   写进 Profile → 交给 GameController.new_achievements（结算页列出）。每日局 → 只记 DailyRecords 的结果，
##   不动任何档案位（不计周期 / 成就 / 解锁：每日挑战与档案位互不影响，设计文档 11.0）。
##   Run end: slot runs record cycles / debt / achievements; daily runs only record the daily result.
## 注意重算在「开始播动画」时就提交新状态（不是动画放完才提交）：玩家看到结果后 Alt+F4 再读档，
## 读回的已经是重算之后的状态，不能借此「看了结果再换牌」。
## 读档：bind 之后 read_pending 读一次，结果留在 pending（进档「继续」用）。
## 世界状态（M5）：写盘的 world = 本类的 world（daily / flags）并上 world_fn()（OfficeView.world_state：线索 / 证据 /
##   保险柜 / 墙上报表）。房间里的变化不走 Run 命令，由 GameRoot 调 flush() 立刻按最近一次提交的状态重写存档。
##   局终删档时连本局墙上报表的 PNG 一起删（delete_reports）。
## 剧情（StoryRunner，story）：本类持有并按固定顺序调——开局在记完 Profile 之后、写盘之前；每次提交在写盘之前
##   （它把本局 fired 写进状态、来件写进 world.flags，随这次写盘落地）；局终结算之前（last_end 等先记好）。
## Story: owned here and called before each save write, so its bookkeeping lands in the same write.

var store := SaveStore.new("")
var profile := Profile.new("")
var daily: DailyRecords
var is_daily := false   ## 绑定的是每日挑战那一局 / bound to the daily run
var world := SaveStore.empty_world()
## 读到的存档（read 的结果，ok 为真）；被「继续」取走、或开了新局后清空。
var pending := {}

var world_fn := Callable()   ## () -> Dictionary：3D 房间的世界状态（OfficeView.world_state）；无效时只存 world
var _open := false   ## 有一局在记：开局 / 读档后为真，局终记过一次后为假（防重复记胜负）
var _game: GameController = null
var _last: RunState = null   ## 最近一次写盘的状态（flush 用）
var story := StoryRunner.new()


func _init(daily_path: String = DailyRecords.DEFAULT_PATH) -> void:
	daily = DailyRecords.new(daily_path)
	daily.load_file()


func attach(game: GameController) -> void:
	_game = game
	game.run_started.connect(_on_run_started)
	game.state_committed.connect(_on_committed)
	story.attach(game, self)


## 换上下文：save_path / p 为 "" / 内存 Profile 时不读不写。清掉 pending 与「在记的一局」。
## Switch context; resets pending and the open run.
func bind(save_path: String, p: Profile, daily_ctx: bool) -> void:
	store = SaveStore.new(save_path)
	profile = p if p != null else Profile.new("")
	is_daily = daily_ctx
	world = SaveStore.empty_world()
	pending = {}
	_open = false
	_last = null
	if _game != null:
		_game.profile = profile if not daily_ctx else null
		if not daily_ctx and _game.data != null:
			profile.sync_rewards(_game.data)   # 旧成就补发后来新增的牌 / 宏 / re-grant rewards added after the fact


## 读当前上下文的存档：没有存档返回 ""；读成功把结果放进 pending、返回 ""；读失败返回原因（存档留在盘上）。
func read_pending(data: GameData) -> String:
	pending = {}
	if data == null or not store.exists():
		return ""
	var r := store.read(data)
	if not bool(r["ok"]):
		return String(r["error"])
	pending = r
	return ""


func has_pending() -> bool:
	return not pending.is_empty()


## 取走读到的状态（之后由内存里那局接管）；没有返回 null。
func take_pending() -> RunState:
	if pending.is_empty():
		return null
	var s: RunState = pending["state"]
	world = SaveStore.normalize_world(pending["world"])
	pending = {}
	_open = true
	_last = s
	return s


## 要写盘的 world：外壳的键（daily / flags）并上房间的世界状态（同名键以房间为准）。
func current_world() -> Dictionary:
	var w := world.duplicate(true)
	if world_fn.is_valid():
		var o: Variant = world_fn.call()
		if o is Dictionary:
			w.merge(o, true)
	return w


## 房间里的世界状态变了：按最近一次提交的状态重写存档（没有进行中的局时不写）。
func flush() -> void:
	if _open and _last != null and _last.phase != RunState.Phase.END:
		store.write(_last, current_world())


## 删 w.wall_reports 里记的报表 PNG（只删 user:// 下、文件名 q<数字>.png 的，存档被改过也删不到别处）。返回删了几个。
static func delete_reports(w: Dictionary) -> int:
	var n := 0
	var recs: Variant = w.get("wall_reports", [])
	for r in (recs if recs is Array else []):
		var p := str((r as Dictionary).get("path", "")) if r is Dictionary else ""
		var fname := p.get_file()
		if not p.begins_with("user://") or p.contains("..") or not fname.begins_with("q") or not fname.ends_with(".png"):
			continue
		if not fname.trim_prefix("q").trim_suffix(".png").is_valid_int():
			continue
		if FileAccess.file_exists(p) and DirAccess.remove_absolute(ProjectSettings.globalize_path(p)) == OK:
			n += 1
	return n


## 删掉当前上下文盘上的存档（读档失败后玩家选「删除」）。
func delete_save() -> void:
	pending = {}
	store.clear()


func _on_run_started(s: RunState) -> void:
	pending = {}
	world = SaveStore.empty_world()
	var d := _game.run_daily if _game != null else ""
	world["daily"] = d if Daily.is_date(d) else ""
	_open = true
	_last = s
	if not is_daily:
		profile.record_run_start(s.difficulty)
	if world["daily"] != "":
		daily.record_start(world["daily"], s.season_idx)
	story.on_run_started(s)
	store.write(s, current_world())


func _on_committed(s: RunState) -> void:
	_last = s
	story.on_committed(s)
	if s.phase != RunState.Phase.END:
		store.write(s, current_world())
		if world["daily"] != "":
			daily.record_progress(world["daily"], s.season_idx)
		return
	delete_reports(current_world())
	store.clear()
	if _open:
		_open = false
		_settle(s)


## 局终结算（见文件头）。Run-end bookkeeping (see header).
func _settle(s: RunState) -> void:
	if world["daily"] != "":
		daily.record_end(world["daily"], s)
	if is_daily:
		return
	profile.record_run_end(s)
	var ids := Achievements.evaluate(s, {"runs_started": profile.runs_started}, profile.achievements)
	if s.end_reason == "hand_over":   # 交账结束不是「审计季出局」/ handing over is not a bust
		ids = PackedStringArray(Array(ids).filter(func(id: String) -> bool:
			return String(s.data.achievements[id]["kind"]) != "bust_in_audit"))
	profile.record_achievements(ids, Achievements.rewards(s.data, ids), Daily.today())
	if _game != null:
		_game.new_achievements = ids
