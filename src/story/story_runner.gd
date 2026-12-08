class_name StoryRunner
extends RefCounted
## 剧情运行层（设计文档 11.0~11.4）：把纯函数的 StoryDirector 接进游戏——什么时候 tick、出来的事件交给谁显示、
## 显示过的记到哪里。由 RunPersistence 持有并按固定顺序调用（开局 / 每次提交都在写盘之前），3D 侧经 RoomSync（room）。
##   on_run_started(s)  新局：清本局记账 → 周期 = Profile.cycles + 1（room.set_cycle）→ tick(null, s)
##   on_committed(s)    每条 Run 命令之后：tick(上一个提交, s)；重算的结果等动画放完（sfx recalc_done）再显示，免得剧透
##   on_restored(s)     读档「继续」（RoomSync.restore 调）：恢复 fired（RunState.story_fired）与来件（world.flags），不 tick
##   on_clue_seen(id)   3D 看了线索：线索 / 证据并进档案位，再 tick(s, s)（证据台词、交账按钮）
##   on_boss_spoken(id) 老板到位开口说了这段：记 fired（老板是异步的，显示了才算出过）；节点另记一条动静「方总来过」
##   on_boss_dropped(id) / on_stood()  闲话没说就被拿掉（玩家坐下了）→ 忘掉它；起身回房间 → 补发坐着时错过的闲话（见下）
##   log_room(...)      房间动静记进「来件与动静」（RoomNotice 调；条目格式见 StoryInbox）
##   on_item_used(id)   用了一件道具（GameController.item_used）：tick(s, s) 带 item_used / item_used:<id> 事件
## 事件分发：boss → room.boss_say（3D 老板进门说；没有 3D 层就不显示也不记）。节点（chatter = false）坐着也说（字幕在 2D
##   字幕条）；闲话（chatter = true）只在站着（room.player_seated() 为假）时交给老板——坐着时不排队、不记 fired，只记成
##   _missed：同一季的商店里玩家起身（on_stood）就补发，过了这季作废（闲话只在季末结算那一 tick 抽，玩家此时几乎总是坐着，
##   不补发的话闲话实际上永远不出）。Chatter only while standing. auditor → 来件面板 + 横幅；
##   option hand_over → 横幅提示一次，按钮由 career_options 每次重算决定（读档后照样在）；ending → GameController.end_story
##   （结算页标题 / 正文）；生涯结局同时写 Profile.career_done。
## roll（闲话 25%）= Rng(局种子 + 季号)：同一季读档前后一样，不用全局 randi。
## 记账：本局 fired → RunState.story_fired（随局存档）；once = slot 的 → Profile.fired_slot；来件条目 → world.flags.story_inbox；
##   evidence / clues_seen / clean_streak / last_end / career_done → Profile 的 [story] 段（见 profile.gd）。
## 每日挑战：ctx.daily = true（StoryDirector 的现有规则：老板节点照常、审计员有专属台词、没有生涯选项），档案位级记账
##   落在每日上下文的内存 Profile 里，不落盘。

const CAREER_OF := {"career_boss_gone": "hand_over", "career_resign": "resign"}
const BANNER_SCALE := 1.6   ## 来件横幅时长 = 审计季横幅时长 × 这个（台词比规则名长）
const BANNER_CHARS_ZH := 40   ## 来件横幅最多几个字（中文；英文按 BANNER_CHARS_EN 个字符）
const BANNER_CHARS_EN := 90

var director := StoryDirector.new()
var fired := PackedStringArray()   ## 本局已显示的事件 id
var inbox: Array = []              ## 本局来件 [{id, season, text: {zh, en}}]，最旧在前
var room: Object = null            ## RoomSync：boss_say / boss_clear / set_cycle / player_seated / room_note；没有 3D 层时 null
var shown: Array = []              ## 本进程显示过的事件（冒烟测试 / bot 统计用）

var _game: GameController
var _host: RunPersistence
var _cur: RunState = null          ## 最近一次提交（或开局 / 读档）的状态
var _cycle := 1
var _deferred: Array = []          ## 等重算动画放完再显示的事件
var _pending := {}                 ## 已交给老板、还没开口的段落 id → {once, chatter, first: 第一句 {zh, en}}
var _missed := {}                  ## 坐着时跳过的闲话 {event, season}；同一季商店里起身时补发（见文件头）
var _in_commit := false            ## 提交过程中：记账不单独写盘（RunPersistence 随后会写）


func attach(game: GameController, host: RunPersistence) -> void:
	_game = game
	_host = host
	if not director.load():
		push_warning("StoryRunner：剧情数据有错：" + director.last_error)
	game.sfx.connect(_on_sfx)
	game.item_used.connect(on_item_used)
	game.end_actions_fn = end_actions
	game.modal_reopen["inbox"] = open_inbox
	game.modal_reopen["story_hand_over"] = ask_hand_over
	game.modal_reopen["story_resign"] = ask_resign
	var panel := _panel()
	if panel != null:
		panel.list_requested.connect(_on_list_requested)
		panel.action_pressed.connect(_on_action)


func cycle() -> int:
	return _cycle


func current() -> RunState:
	return _cur


# ======================== 生命周期（RunPersistence / RoomSync 调） ========================

func on_run_started(s: RunState) -> void:
	_reset_run(s)
	_profile().streak_base = 0
	_profile().save_file()
	_in_commit = true
	_dispatch(_tick(null, s, []))
	_in_commit = false
	_refresh_ui()


func on_restored(s: RunState) -> void:
	_reset_run(s)
	fired = s.story_fired.duplicate()
	inbox = StoryInbox.from_save(_host.world.get("flags", {}).get("story_inbox", []))
	_refresh_ui()


func on_committed(s: RunState) -> void:
	if _cur == null or _cur.seed != s.seed or _cur.data != s.data:   # 没经开局 / 读档接上的局（测试直接 load_state）
		_cur = s
		fired = s.story_fired.duplicate()
		return
	var prev := _cur
	_cur = s
	s.story_fired = fired.duplicate()
	_in_commit = true
	_flush_deferred()
	_update_streak(prev, s)
	var evs := _tick(prev, s, [])
	if StoryDsl.events_of(prev, s, {}).has("recalc"):
		_deferred.append_array(evs)
	else:
		_dispatch(evs)
	if s.phase == RunState.Phase.END and prev.phase != RunState.Phase.END:
		_profile().last_end = s.end_reason
		_profile().save_file()
	_in_commit = false
	_refresh_ui()


func on_clue_seen(id: String, evidence: Array) -> void:
	var p := _profile()
	p.clues_seen_all = _with(p.clues_seen_all, id)
	var ev := Array(p.evidence_all)
	ev.append_array(evidence)
	p.evidence_all = Profile.as_evidence(ev)
	p.save_file()
	if _cur != null and _cur.phase != RunState.Phase.END and not _game.is_animating():
		_dispatch(_tick(_cur, _cur, []))
	_refresh_ui()


## 用了道具（状态已经提交过、tick 过一次）：再 tick 一次带道具事件（周对印章 / 碎纸机有台词），并刷新交账按钮
## （碎纸机可能刚销毁了证据）。Item used: tick again with the item event and refresh the hand-over button.
func on_item_used(id: String) -> void:
	if _cur != null and _cur.phase != RunState.Phase.END:
		_dispatch(_tick(_cur, _cur, ["item_used", "item_used:" + id]))
	_refresh_ui()


func on_boss_spoken(id: String) -> void:
	if not _pending.has(id):
		return
	var p: Dictionary = _pending[id]
	_pending.erase(id)
	_mark(id, String(p["once"]))
	if not p["chatter"] and room != null and room.has_method("room_note"):
		room.room_note("boss", id, StoryInbox.boss_part(p["first"]))


func on_boss_dropped(id: String) -> void:
	_pending.erase(id)


## 起身回到房间：坐着时错过的闲话若还是同一季的商店、也还没出过，现在交给老板。
func on_stood() -> void:
	if _missed.is_empty() or _cur == null:
		return
	var e: Dictionary = _missed["event"]
	var same: bool = _cur.phase == RunState.Phase.SHOP and _cur.season_idx == int(_missed["season"])
	_missed = {}
	if same and not fired.has(e["id"]) and not _profile().fired_slot.has(e["id"]):
		_dispatch([e])


## 房间动静记一条（同季同类同对象只记一次）。新记了返回 true。Record a room note; true if it was new.
func log_room(cat: String, season: int, subject: String, part: Dictionary) -> bool:
	if StoryInbox.has_note(inbox, cat, season, subject):
		return false
	inbox = StoryInbox.add_note(inbox, cat, season, subject, part)
	_save_inbox()
	if not _in_commit:
		_host.flush()
	_refresh_ui()
	return true


# ======================== 生涯动作 ========================

## 当前状态下这个生涯动作能不能做（hand_over / resign）。
func can(action: String) -> bool:
	return _cur != null and director.career_options(_cur, _ctx([])).has(action)


func ask_hand_over() -> void:
	if not can("hand_over"):
		return
	_game.modal().open("story_hand_over", UIStrings.t("hand_over_title"), UIStrings.t("hand_over_body"),
		[[UIStrings.t("btn_hand_over_yes"), hand_over], [UIStrings.t("btn_cancel"), Callable()]], 0, 1)


## 把表格交给审计员：取生涯结局（tick 带 hand_over 事件）→ 结束本局（Run.end_run）→ 结算页。
func hand_over() -> bool:
	if not can("hand_over") or _game.is_animating():
		return false
	_dispatch(_tick(_cur, _cur, ["hand_over"]))
	return _game.end_run_by("hand_over")


func ask_resign() -> void:
	if not can("resign"):
		return
	_game.modal().open("story_resign", UIStrings.t("resign_title"), UIStrings.t("resign_body"),
		[[UIStrings.t("btn_resign_yes"), resign], [UIStrings.t("btn_cancel"), _game.show_end]], 0, 1)


## 递辞呈（清白通关的结算页上）：取生涯结局 → 结算页换成离职证明。
func resign() -> bool:
	if not can("resign"):
		return false
	_dispatch(_tick(_cur, _cur, ["resign"]))
	_game.show_end()
	return true


## 结算页的额外按钮（GameController.end_actions_fn）。
func end_actions() -> Array:
	return [[UIStrings.t("btn_resign"), ask_resign]] if can("resign") else []


func open_inbox() -> void:
	var panel := _panel()
	if panel != null:
		panel.open_list(_game.modal())


# ======================== 内部 ========================

func _reset_run(s: RunState) -> void:
	fired = PackedStringArray()
	inbox = []
	_deferred = []
	_pending = {}
	_missed = {}
	_cur = s
	_cycle = _profile().cycles + 1
	if room != null:
		room.boss_clear()
		room.set_cycle(_cycle)


func _profile() -> Profile:
	return _host.profile


func _daily() -> bool:
	return _host.is_daily or _game.run_daily != ""


func _ctx(events: Array) -> Dictionary:
	var p := _profile()
	return {"cycle": _cycle, "debt": p.debt, "evidence": Array(p.evidence_all), "clues_seen": Array(p.clues_seen_all),
		"daily": _daily(), "fired_slot": p.fired_slot, "clean_streak": p.clean_streak, "last_end": p.last_end,
		"career_done": p.career_done != "", "events": events}


## director.tick，去掉已交给老板、还没开口的段落（不然老板进门前每次提交都会再排一遍）。
func _tick(prev: RunState, next: RunState, events: Array) -> Array:
	var roll := Rng.new(next.seed + next.season_idx).next_float()
	var out: Array = []
	for e in director.tick(prev, next, _ctx(events), fired, roll):
		if not _pending.has(e["id"]):
			out.append(e)
	return out


func _dispatch(evs: Array) -> void:
	for e in evs:
		match String(e["kind"]):
			"ending":
				_show_ending(e)
			"option":
				if e["id"] == "hand_over":
					_banner(func() -> String: return UIStrings.t("story_hand_over_banner"))
				_mark(e["id"], "run")
			"boss":
				if room != null and not _to_boss(e):
					continue   # 闲话坐着不说：不排队、不记 shown / fired
			"auditor":
				_show_auditor(e)
		shown.append(e)


## 交给老板（返回 true）；坐着时的闲话不交，记成 _missed（返回 false）。
func _to_boss(e: Dictionary) -> bool:
	var chatter: bool = e.get("chatter", false)
	if chatter and room.player_seated():
		_missed = {"event": e, "season": _cur.season_idx}
		return false
	var lines: Array = e["lines"]
	_pending[e["id"]] = {"once": e["once"], "chatter": chatter, "first": lines[0] if not lines.is_empty() else {}}
	room.boss_say(lines, e["id"], chatter)
	return true


func _show_ending(e: Dictionary) -> void:
	_game.end_story = e
	var p := _profile()
	if e.get("collect", true):
		p.endings_seen = _with(p.endings_seen, e["id"])
	if e.get("career", false):
		p.career_done = String(CAREER_OF.get(e["id"], ""))
	_mark(e["id"], "run")


func _show_auditor(e: Dictionary) -> void:
	inbox.append({"id": e["id"], "season": _cur.season_idx, "text": e["text"]})
	_save_inbox()
	var text: Dictionary = e["text"]
	_banner(func() -> String: return banner_text(text))
	_mark(e["id"], e["once"])


## 来件横幅的文字（当前语言）：台词过长时截断加「…」（横幅是一行、居中，960 宽的基准画面放不下整句；全文在来件面板里）。
## Banner text for a mail item, truncated so the one-line banner fits; the full text stays in the inbox.
static func banner_text(text: Dictionary) -> String:
	var line := UIStrings.pick(text)
	var cap: int = BANNER_CHARS_EN if UIStrings.lang == "en" else BANNER_CHARS_ZH
	if line.length() > cap:
		line = line.left(cap - 1) + "…"
	return UIStrings.t("story_banner", [line])


func _banner(make: Callable) -> void:
	_game.banners().push_fn(make, _game.audit_banner_seconds * BANNER_SCALE)


## 记「显示过」：本局 fired（随局存档）；once = slot 的再记进档案位。提交过程之外（老板开口、看线索）立刻重写存档。
func _mark(id: String, once: String) -> void:
	if not fired.has(id):
		fired.append(id)
	var p := _profile()
	if once == "slot":
		p.fired_slot = _with(p.fired_slot, id)
	p.save_file()
	if _cur != null:
		_cur.story_fired = fired.duplicate()
	if not _in_commit:
		_host.flush()


## 连续零假账的季数：季结算 / 通关时，本季（从季初 streak_base 起）没放假账 +1，否则清零；换季时记新的季初基数。
func _update_streak(prev: RunState, s: RunState) -> void:
	var ev := StoryDsl.events_of(prev, s, {})
	var p := _profile()
	var fakes := int(s.stats.get("fakes_placed", 0))
	if ev.has("season_end") or ev.has("win"):
		p.clean_streak = p.clean_streak + 1 if fakes <= p.streak_base else 0
	if ev.has("season_start"):
		p.streak_base = fakes
	if ev.has("season_end") or ev.has("win") or ev.has("season_start"):
		p.save_file()


## 列表加一项（已有不加）；返回新列表（不在别的对象的 Packed 属性上原地改）。
static func _with(list: PackedStringArray, id: String) -> PackedStringArray:
	var out := list.duplicate()
	if not out.has(id):
		out.append(id)
	return out


func _flush_deferred() -> void:
	var evs := _deferred
	_deferred = []
	_dispatch(evs)


## 来件列表写进存档的 world.flags（随后由 RunPersistence 或 log_room 写盘）。
func _save_inbox() -> void:
	var flags: Variant = _host.world.get("flags")
	if flags is Dictionary:
		flags["story_inbox"] = inbox.duplicate(true)


func _refresh_ui() -> void:
	var panel := _panel()
	if panel == null:
		return
	panel.set_items(inbox, _game.data)
	panel.set_action(can("hand_over"))


func _panel() -> InboxPanel:
	if _game == null or _game.side_view() == null:
		return null
	return _game.side_view().inbox_panel()


func _on_sfx(id: String) -> void:
	if id == "recalc_done" and not _deferred.is_empty():
		_flush_deferred()
		_refresh_ui()


func _on_list_requested() -> void:
	if _game.modal().is_open() or _game.is_animating():
		return
	_game.sfx.emit("ui_click")
	open_inbox()


func _on_action() -> void:
	if _game.modal().is_open() or _game.is_animating():   # 重算动画中点了：等它放完（可能已经局终）
		return
	_game.sfx.emit("ui_click")
	ask_hand_over()
