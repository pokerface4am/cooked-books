class_name RoomSync
extends RefCounted
## GameRoot 的 M5 接线（从 game_root.gd 拆出来，单文件 ≤ 400 行）：2D 牌局 ↔ 3D 房间的世界状态 ↔ 存档。
##   state_committed(s)   → 保险柜密码 + 传真规则名 → office.set_season(s.season_idx)；
##   run_started(s)       → 世界清空（reset_world），再同上；
##   sfx("season_pass")   → 截表格贴墙（capture_report，避开过季横幅）；
##   language_changed     → 传真的规则名按新语言重取；
##   clues.world_changed  → 存档 flush（看了线索 / 输错密码 / 开柜 / 贴报表不走 Run 命令，要单独写盘）；
##   restore(world, s)    → 读档「继续」：apply_world_state → 同 state_committed（Shell.continue_run 经 GameRoot 调）。
## 保险柜密码 = ClueBook.safe_code_for(上一季利润)，上一季 = world_state().wall_reports 里季号最大且 < 当前季的那条；
##   没有（第 1 季，或报表都被挤掉 / 丢了）→ ""，保险柜提示「还没有上季报表」。第 8 季通关不发 season_pass，Q8 不钉报表（接受）。
##   季末进商店时 state_committed 的季号还是刚结束的那季，这时新钉的报表不算「上一季」；离店进下一季才算。
## 剧情（StoryRunner，外壳 RunPersistence.story 持有）：GameRoot 就绪后（ready 信号，那时外壳已建好）接上——
##   本类是它的 room：boss_say / boss_clear 转给老板事件（OfficeView.boss_event()）、set_cycle 转给 ClueDirector；
##   老板开口 → story.on_boss_spoken；闲话被拿掉 → story.on_boss_dropped；clue_seen → story.on_clue_seen（带本局证据）；
##   读档「继续」restore 末尾 → story.on_restored；起身回到房间（GameRoot.settled 且 ROOM）→ story.on_stood。
##   player_seated()：玩家在电脑前（GameRoot 不在 ROOM）——闲话只在站着时说（StoryRunner / OfficeBossEvent 都问这里）。
## 2D 上的脚印（RoomNotice）：坐着时的老板字幕条、「来件与动静」的房间记录、商店顶部「下班了」一行（room_note / subtitle_input 转发）。
## Story wiring: this object is the StoryRunner's room (boss lines, clue cycle); clue / boss / restore events go back to it.
## 道具（2026-10-17 道具系统）：ItemProps（World SubViewport 下）按 RunItems.spawned(state) 显示当前这轮刷出的道具——
##   每次 state_committed / 开局 / 读档都重算（纯函数，读档后点位物件自然恢复，不进 world）；抽屉满时提示「抽屉满了」。
##   picked(id) → RunItems.pick（先跳完重算动画，免得拿旧状态比）→ DrawerPanel.apply 提交（存档）→ 音效。
##   碎纸机的钩子：GameController.evidence_fn = 档案位证据并集（Profile.evidence_all ∪ 房间 clues.evidence），
##   destroy_evidence_fn(n) = 两边都删掉第 n 号、Profile 写盘、存档 flush。
## Items: ItemProps shows RunItems.spawned(state) on every commit / start / restore; pick-ups and shredder hooks wired here.
## 传真 {rule} = 第 2 年的审计规则名（state.audit_rules[1]，开局就定好，与第 2 年年初横幅用的 audit_rule 是同一条）；
##   没有（旧存档）→「？」。

const NO_RULE := "？"
const RULE_YEAR := 1   ## 传真揭示的是第几年（0 起）的规则

var _office: OfficeView
var _game: GameController
var _vp: SubViewport
var _base: Vector2
var _root: GameRoot
var _story: StoryRunner = null
var _items: ItemProps = null
var _notice: RoomNotice = null


func _init(root: GameRoot, office: OfficeView, game: GameController, vp: SubViewport, base: Vector2) -> void:
	_root = root
	_office = office
	_game = game
	_vp = vp
	_base = base


func attach() -> void:
	_game.state_committed.connect(_on_state)
	_game.run_started.connect(_on_run_started)
	_game.sfx.connect(_on_sfx)
	_game.language_changed.connect(func(_l: String) -> void: refresh_rule(_game.state))
	_office.clues().world_changed.connect(_flush_world)
	_office.clues().clue_seen.connect(_on_clue_seen)
	_root.ready.connect(_link_story, CONNECT_ONE_SHOT)
	_items = ItemProps.new()
	_office.world_viewport().add_child(_items)
	_items.setup(_office.player())
	_items.picked.connect(_on_item_picked)
	_game.evidence_fn = evidence
	_game.destroy_evidence_fn = destroy_evidence
	_office.boss_event().seated_fn = player_seated
	_notice = RoomNotice.new(_root, _office, _game, story, player_seated)
	_notice.attach()
	_root.settled.connect(_on_settled)


## 外壳建好后接上剧情层（没有外壳 / 持久层时不接：3D 照常，只是没有剧情台词）。
func _link_story() -> void:
	if _root.shell == null or _root.shell.persistence == null:
		return
	_story = _root.shell.persistence.story
	_story.room = self
	var ev := _boss_event()
	if ev != null:
		ev.spoken_fn = _story.on_boss_spoken
		ev.dropped_fn = _story.on_boss_dropped


func story() -> StoryRunner:
	return _story


func item_props() -> ItemProps:
	return _items


func notice() -> RoomNotice:
	return _notice


## 剧情层：老板排一段台词（lines = [{zh, en}…]；chatter = 闲话）。
func boss_say(lines: Array, id: String, chatter := false) -> void:
	var ev := _boss_event()
	if ev != null:
		ev.say(lines, id, chatter)


## 玩家此刻坐在电脑前（GameRoot 不在 ROOM：坐下中 / 坐着 / 起身中 / 标题 / 走向椅子）。
func player_seated() -> bool:
	return not is_instance_valid(_root) or _root.mode != GameRoot.Mode.ROOM


## 剧情层：房间动静记一条（老板节点开口时；季号取当前状态）。
func room_note(cat: String, subject: String, part: Dictionary) -> void:
	if _notice != null and _game.state != null:
		_notice.note(cat, _game.state.season_idx, subject, part)


## GameRoot._gate_input：坐着时字幕条的 E / 空格。
func subtitle_input(e: InputEvent) -> bool:
	return _notice != null and _notice.subtitle_input(e)


func _on_settled() -> void:
	if _story != null and _root.mode == GameRoot.Mode.ROOM:
		_story.on_stood()


## 剧情层：丢掉老板排队 / 正在说的台词（新局 / 读档）。
func boss_clear() -> void:
	var ev := _boss_event()
	if ev != null:
		ev.clear()


## 剧情层：档案位周期（线索按周期出现）。
func set_cycle(n: int) -> void:
	_office.clues().set_cycle(n)


func _boss_event() -> OfficeBossEvent:
	return _office.boss_event()


func _on_clue_seen(id: String) -> void:
	if _story != null:
		_story.on_clue_seen(id, Array(_office.clues().evidence))


## 读档「继续」后恢复房间（报表按 path 重载 PNG）；之后季 / 密码 / 规则名按状态重设。
func restore(world: Dictionary, s: RunState) -> void:
	_office.apply_world_state(world)
	_notice.reset()
	if s != null:
		_on_state(s)
		if _story != null:
			_story.on_restored(s)


func _on_run_started(s: RunState) -> void:
	_office.clues().reset_world()
	_notice.reset()
	_on_state(s)


func _on_state(s: RunState) -> void:
	_office.safe_code = code_for(s.season_idx)
	refresh_rule(s)
	_office.set_season(s.season_idx)
	refresh_items(s)
	_notice.on_state(s)


## 当前季的保险柜密码（见文件头）。
func code_for(season_idx: int) -> String:
	var best := -1
	var profit := 0.0
	for r in _office.world_state().get("wall_reports", []):
		var q := int((r as Dictionary).get("season", -1))
		if q < season_idx and q > best:
			best = q
			profit = float(r.get("profit", 0.0))
	return ClueBook.safe_code_for(profit) if best >= 0 else ""


## 传真的 {rule}：第 2 年审计规则的名字（当前语言）；正在看的纸立即重画。
func refresh_rule(s: RunState) -> void:
	var rule_name := ""
	if s != null and s.audit_rules.size() > RULE_YEAR:
		rule_name = s.data.audit_name(s.audit_rules[RULE_YEAR], UIStrings.lang)
	var cl := _office.clues()
	cl.vars["rule"] = rule_name if rule_name != "" else NO_RULE
	cl.render()


func _on_sfx(id: String) -> void:
	if id == "season_pass" and _game.state != null:
		capture_report(_game.state.season_idx, _game.state.season_profit)


## 截 2D 表格区贴到墙上。过季横幅与 season_pass 音效同一帧出现（音效先发、横幅随即 push），所以下一帧渲染前把横幅
## 藏起来（BannerQueue.veil）、渲染完截图后再放出来：横幅晚出现一帧（约 16 ms，看不出来），截到的是不带横幅的表格；
## 商店弹窗要等横幅播完才开，不在这一帧。无头模式不渲染（frame_*_draw 不发）：直接贴空白报表纸（ReportCapture 也读不到图）。
func capture_report(season_idx: int, profit: float) -> void:
	if DisplayServer.get_name() == "headless":
		_office.pin_report(null, season_idx, profit)
		return
	await RenderingServer.frame_pre_draw
	if not is_instance_valid(_game):
		return
	_game.banners().veil(true)
	await RenderingServer.frame_post_draw
	if not is_instance_valid(_game):
		return
	var tex: Texture2D = ReportCapture.grab(_vp, _game, _base) if is_instance_valid(_vp) else null
	_game.banners().veil(false)
	if is_instance_valid(_office):
		_office.pin_report(tex, season_idx, profit)


# ======================== 道具 ========================

## 房间里的道具按状态重摆（见文件头）。
func refresh_items(s: RunState) -> void:
	if _items == null:
		return
	if s == null:
		_items.show_items(PackedStringArray(), false)
		return
	_items.show_items(RunItems.spawned(s), s.items.size() >= RunItems.DRAWER_CAP)


func _on_item_picked(id: String) -> void:
	_game.skip_animation()   # 动画放完才换 state：先落定，按最新状态拾取
	if _game.state == null:
		return
	var r := RunItems.pick(_game.state, id)
	if not r.ok:
		_game.sfx.emit("ui_back")
		return
	_game.drawer_panel().apply(r)
	_game.sfx.emit("shop_pick")


## 档案位证据并集（碎纸机用）：Profile.evidence_all ∪ 房间这局看到的。Evidence union for the shredder.
func evidence() -> Array:
	var have := {}
	for v in _office.clues().evidence:
		have[int(v)] = true
	var p := _profile()
	if p != null:
		for v in p.evidence_all:
			have[int(v)] = true
	var out := have.keys()
	out.sort()
	return out


## 碎纸机销毁第 n 号证据：房间与档案位两边都删，Profile 写盘，存档 flush。Shredder: destroy evidence n everywhere.
func destroy_evidence(n: int) -> void:
	_office.clues().evidence.erase(n)
	var p := _profile()
	if p != null:
		var keep := Array(p.evidence_all).filter(func(v: int) -> bool: return v != n)
		p.evidence_all = Profile.as_evidence(keep)
		p.save_file()
	_flush_world()


func _profile() -> Profile:
	if is_instance_valid(_root) and _root.shell != null and _root.shell.persistence != null:
		return _root.shell.persistence.profile
	return null


func _flush_world() -> void:
	if is_instance_valid(_root) and _root.shell != null and _root.shell.persistence != null:
		_root.shell.persistence.flush()
