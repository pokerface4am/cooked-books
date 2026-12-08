extends SceneTree
## 剧情接线（StoryRunner）无头冒烟：tools\godot.cmd --headless --path <repo> -s res://tests/smoke_story.gd
## （tools\test.cmd 第 7 步。）加载 game_root.tscn，设置 / 日志 / 档案位 / 每日路径全部改到 user://*_smoke_story*。
## Story wiring smoke test: boss lines from data, the inbox panel, endings on the end screen, career endings, cycles.
##   开局：来件 1 条（公示规则）；老板进门说开场三句（字幕 = boss.json 的 intro），开口即记 fired 并写进存档；
##     切英文 → 字幕与来件变英文；说完离开。
##   第 1 季首次重算 → 来件 +1（到任）；嫌疑抬到 50% → 来件 +1 且横幅出现、存档 story_fired 有它。
##   重启 + 进档继续：fired / 来件恢复、不重播开场；同样嫌疑再提交 → 同一组不再出现。
##   打到商店（周期 1 第 1 季结算）→ aud_hint_desk（第一局引导）；3D 看三份证据 → 档案位 evidence = 1~3；
##     进审计季 2 → 「把表格交给审计员」按钮 + 横幅；重启继续后按钮仍在；交账 → 结算页「证人保护」、Profile.career_done、
##     选档摘要「已完结」；切英文结算页标题英文。
##   再开一局：周期 2、线索周期 2、老板说 intro_again；审计季 2 也不再给交账（career_done）。
##   档案 2：清白通关 → 结算页「递辞呈」→ 确认 → 「离职证明」、career_done = resign、按钮消失。
##   每日挑战：ctx.daily（老板开场照常、没有生涯选项）。
##   结算页周期行 / 回标题 / 继续生涯 / 每日局结算（smoke_story_end.gd）。
##   3D 事件在 2D 上的脚印（smoke_story_room.gd）：坐着时节点字幕条、闲话只在站着时说、商店「下班了」、来件与动静。
## 带窗口跑并加 -- --shot=<目录> 时另存来件面板截图 inbox_1.png（坐下后的 2D 层）与 inbox_2.png（列表弹窗）。

const ROOT_SCENE := "res://src/office/game_root.tscn"
const SETTINGS_PATH := "user://settings_smoke_story.cfg"
const LOG_PATH := "user://playtest_smoke_story.csv"
const SLOTS_ROOT := "user://slots_smoke_story"
const DAILY_ROOT := "user://daily_run_smoke_story"
const DAILY_PATH := "user://daily_smoke_story.cfg"
const LEGACY := "user://legacy_smoke_story_none"
const TIMEOUT_S := 240.0
const WAIT_S := 20.0
const MAX_STEPS := 200
const SEED := 5
const DIFF := "loose"
const RoomSmoke := preload("res://tests/smoke_story_room.gd")
const EndSmoke := preload("res://tests/smoke_story_end.gd")

var _fails := PackedStringArray()
var _checks := 0
var _shot_dir := ""
var gr: GameRoot
var sh: Shell
var main: GameController


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			_shot_dir = a.substr(7)
	create_timer(TIMEOUT_S).timeout.connect(_on_timeout)
	_run()


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	_cleanup()
	await _spawn()
	await _intro_checks()
	await _inbox_checks()
	await _shots()
	await _restore_checks()
	await _hand_over_checks()
	await _next_cycle_checks()
	await _resign_checks()
	await _daily_checks()
	await EndSmoke.new(self).daily_end()
	main.modal().close()
	await RoomSmoke.new(self).run()
	_finish(t0)


# ======================== 开局：老板与来件 ========================

func _intro_checks() -> void:
	sh.slots.bind_slot(1, SlotStore.create(SLOTS_ROOT, 1, DIFF))
	sh.start_new_run(SEED, DIFF)
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "开局走到椅子")
	var st := _story()
	_eq(st.cycle(), 1, "周期 1")
	_eq(gr.office.clues().cycle, 1, "线索周期 1")
	_eq(_inbox().mail_count(), 1, "开局来件 1 条（公示规则；房间动静另算）")
	_ok(_banner_seen(st.inbox[0]), "……同时横幅短弹")
	_ok(await _until(func() -> bool: return gr.office.line_index == 0), "老板进门开口")
	var intro: Array = st.director.data.boss_nodes[0]["lines"]
	_eq(gr.office.dialog_size(), 3, "开场三句")
	_eq(_line(), intro[0]["zh"], "字幕 = boss.json intro 第 1 句")
	_ok(st.fired.has("intro") and _saved(1).story_fired.has("intro"), "开口即记 fired，并写进存档")
	main.set_language("en")
	_eq(_line(), intro[0]["en"], "切英文：字幕换英文")
	var mail := _inbox().item_text(st.inbox[0])
	_ok(mail.contains(String(st.inbox[0]["text"]["en"])) and mail.contains("Zhou"), "切英文：来件换英文（%s）" % mail)
	main.set_language("zh")
	_eq(_line(), intro[0]["zh"], "切回中文")
	for i in 3:
		gr.office.advance_dialog()
	_ok(await _until(func() -> bool: return gr.office.boss().state == OfficeBoss.State.OUTSIDE), "说完离开")


func _inbox_checks() -> void:
	var st := _story()
	var n0 := _inbox().mail_count()
	_place()
	_recalc()
	_eq(_inbox().mail_count(), n0 + 1, "第 1 季首次重算后来件 +1")
	_ok(String(st.inbox.back()["id"]).begins_with("aud_arrive"), "……是到任台词（%s）" % st.inbox.back()["id"])
	var s := main.state
	s.suspicion = ceili(Run.threshold(s) * 0.5)
	var h := main.banners().history.size()
	_place()
	_eq(_inbox().mail_count(), n0 + 2, "嫌疑抬到 50% 后来件 +1")
	var last: Dictionary = st.inbox.back()
	_ok(["early_heat", "susp50"].has(st.director._group_of.get(last["id"], "")), "……是嫌疑台词（%s）" % last["id"])
	_ok(_banner_seen(last, h), "……横幅出现")
	_ok(_saved(1).story_fired.has(last["id"]), "……存档 story_fired 有它")


func _restore_checks() -> void:
	var before := Array(_story().fired)
	var n := _inbox().count()
	await _respawn()
	sh.slots.enter(1)
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "重启后进档继续")
	var st := _story()
	_eq(Array(st.fired), before, "读档继续：fired 恢复")
	_eq(_inbox().count(), n, "读档继续：来件恢复")
	_eq(_boss_event().queued(), 0, "读档继续不重播开场（不 tick(null)）")
	_place()
	var ids: Array = st.inbox.map(func(it: Dictionary) -> String: return it["id"])
	var groups: Array = ids.map(func(id: String) -> String: return st.director._group_of.get(id, id))
	_eq(groups.count("early_heat") + groups.count("susp50"), 1, "同一条嫌疑台词不再出现（%s）" % str(ids))


# ======================== 生涯结局：交账 ========================

func _hand_over_checks() -> void:
	var st := _story()
	_ok(await _play_until_shop(), "打到第 1 季商店")
	for i in 3:
		if st.fired.has("aud_hint_desk"):
			break
		main.shop_pick_card(0)
	_ok(st.fired.has("aud_hint_desk") and _profile(1).fired_slot.has("aud_hint_desk"), "第一局引导 aud_hint_desk（档案位一次）")
	for id in ["transfer_slip", "related_contract", "safe_usb"]:
		gr.office.clues().mark_seen(id)
	_eq(Array(_profile(1).evidence_all), [1, 2, 3], "3D 看三份证据 → 档案位 evidence 1~3")
	var s := main.state
	s.season_idx = 6
	s.audit_rule = s.audit_rules[1]
	var h := main.banners().history.size()
	main.shop_next()
	_eq(main.state.season_idx, 7, "进审计季 2")
	_ok(_inbox().action_shown(), "右栏出现「把表格交给审计员」")
	_ok(main.banners().history.slice(h).has(UIStrings.t("story_hand_over_banner")), "……横幅提示")
	await _respawn()
	sh.slots.enter(1)
	await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM)
	_ok(_inbox().action_shown(), "审计季 2 读档继续后按钮仍在")
	_place()
	_ok(_inbox().action_shown(), "审计季 2 第 2 次提交后按钮仍在（整季窗口）")
	_inbox().action_button().pressed.emit()
	_eq(main.modal_tag(), "story_hand_over", "点按钮 → 确认框")
	main.modal_accept()
	_eq(main.modal_tag(), "end", "交账 → 结算页")
	_eq(main.modal_title(), "证人保护", "结算页标题 = 证人保护")
	_ok(main.modal_body().contains(UIStrings.t("end_reason_hand_over")), "正文下方保留数据行")
	_eq(main.state.end_reason, "hand_over", "end_reason = hand_over")
	_eq(_profile(1).career_done, "hand_over", "Profile.career_done = hand_over")
	_ok(_profile(1).endings_seen.has("career_boss_gone"), "结局收集记 career_boss_gone")
	_ok(not _profile(1).achievements.has("first_bust"), "交账不算「审计季出局」成就")
	_ok(SlotListPage.row_text(SlotStore.summary(SLOTS_ROOT, 1)).ends_with(UIStrings.t("slot_row_done")), "选档摘要「已完结」")
	main.set_language("en")
	_eq(main.modal_title(), "Witness Protection", "切英文：结算页标题英文")
	main.set_language("zh")


func _next_cycle_checks() -> void:
	main.modal().close()
	sh.start_new_run(SEED + 1, DIFF)
	var st := _story()
	_eq(st.cycle(), 2, "交账后新局：周期 2")
	_eq(gr.office.clues().cycle, 2, "线索周期 2")
	var boss: Array = st.shown.filter(func(e: Dictionary) -> bool: return e["kind"] == "boss")
	_eq(String(boss.back()["id"]) if not boss.is_empty() else "", "intro_again", "老板说 intro_again")
	var s7 := main.state.clone()
	s7.season_idx = 7
	_eq(st.director.career_options(s7, st._ctx([])).size(), 0, "career_done 后审计季 2 不再给交账")
	_ok(not _inbox().action_shown(), "按钮不出现")


# ======================== 生涯结局：递辞呈（档案 2） ========================

func _resign_checks() -> void:
	main.modal().close()
	sh.slots.bind_slot(2, SlotStore.create(SLOTS_ROOT, 2, DIFF))
	sh.start_new_run(SEED, DIFF)
	var prev := main.state.clone()
	prev.season_idx = 7
	prev.audit_rule = prev.audit_rules[1]
	prev.stats["fakes_placed"] = 0
	main.state = prev
	main.state_committed.emit(prev)
	var fin := prev.clone()
	fin.phase = RunState.Phase.END
	fin.won = true
	fin.end_reason = "win"
	main.state = fin
	main.state_committed.emit(fin)
	main.show_end()
	_eq(main.modal_title(), "年审报告：无保留意见", "清白通关 → run_clean 标题")
	await EndSmoke.new(self).before_resign()
	var b := main.modal_button(3)
	_eq(b.text if b != null else "", "递辞呈", "结算页多一个「递辞呈」（排在三个按钮之后）")
	if b == null:
		return
	b.pressed.emit()
	_eq(main.modal_tag(), "story_resign", "→ 确认框")
	main.modal_accept()
	_eq(main.modal_title(), "离职证明", "→ 离职证明")
	_eq(_profile(2).career_done, "resign", "Profile.career_done = resign")
	_ok(main.modal_button(3) == null, "递辞呈之后不再给按钮")
	_eq(_profile(1).career_done, "hand_over", "档案 1 不受影响")
	await EndSmoke.new(self).after_resign()


func _daily_checks() -> void:
	main.modal().close()
	sh.start_new_run(SEED, "standard", Daily.today())
	var st := _story()
	_ok(st._ctx([])["daily"] == true, "每日局：ctx.daily")
	_eq(st.cycle(), 1, "每日局：内存 Profile，周期 1")
	_ok(st.shown.back()["kind"] in ["auditor", "boss"], "每日局：剧情照常（老板开场 / 公示规则）")
	var s7 := main.state.clone()
	s7.season_idx = 7
	_eq(st.director.career_options(s7, st._ctx([])).size(), 0, "每日局没有生涯选项")


# ======================== 截图（带窗口 + --shot） ========================

func _shots() -> void:
	if _shot_dir == "" or DisplayServer.get_name() == "headless":
		return
	DirAccess.make_dir_recursive_absolute(_shot_dir)
	gr.sit_down()
	await _until(func() -> bool: return gr.mode == GameRoot.Mode.SEATED)
	await create_timer(0.6).timeout
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(_shot_dir.path_join("inbox_1.png"))
	_story().open_inbox()
	await create_timer(0.3).timeout
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(_shot_dir.path_join("inbox_2.png"))
	main.modal().close()
	gr.rise()
	await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM)


# ======================== 工具 ========================

func _story() -> StoryRunner:
	return sh.persistence.story


func _inbox() -> InboxPanel:
	return main.side_view().inbox_panel()


func _boss_event() -> OfficeBossEvent:
	return gr.office.get("_event") as OfficeBossEvent


func _line() -> String:
	return (gr.office.get_node("UI/Subtitle/Line") as Label).text


func _banner_seen(item: Dictionary, from := 0) -> bool:
	return main.banners().history.slice(from).has(StoryRunner.banner_text(item["text"]))


## 放一张手牌到第一个空格（没有空格放 A1）。
func _place() -> void:
	var s := main.state
	if s == null or s.phase != RunState.Phase.PLAY or s.hand.is_empty():
		return
	var cell := 0
	for i in RunState.N:
		if s.board[i] < 0:
			cell = i
			break
	main.select_hand(0)
	main.click_cell(cell)


func _recalc() -> void:
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	if main.is_animating():
		main.skip_animation()


func _play_until_shop() -> bool:
	for step in MAX_STEPS:
		if main.modal_tag() == "shop":
			return true
		if main.state.phase != RunState.Phase.PLAY:
			await process_frame
			continue
		main.state.suspicion = 0   # 只为走到商店：别让前面抬上去的嫌疑把这局爆掉
		_place()
		_recalc()
	return false


func _saved(n: int) -> RunState:
	var r := SaveStore.new(SlotStore.save_path(SLOTS_ROOT, n)).read(main.data)
	return r["state"] if bool(r["ok"]) else RunState.new()


func _profile(n: int) -> Profile:
	var p := Profile.new(SlotStore.profile_path(SLOTS_ROOT, n))
	p.load_file()
	return p


func _spawn() -> void:
	var inst := (load(ROOT_SCENE) as PackedScene).instantiate() as GameRoot
	inst.capture_mouse = false
	main = inst.get_node(GameRoot.GAME_PATH) as GameController
	main.settings_path = SETTINGS_PATH
	main.playtest_log_path = LOG_PATH
	main.banner_seconds = 0.0
	main.year_banner_seconds = 0.0
	main.audit_banner_seconds = 0.0
	main.toast_seconds = 0.0
	var shell := inst.get_node("Shell") as Shell
	shell.slots_root = SLOTS_ROOT
	shell.daily_root = DAILY_ROOT
	shell.daily_path = DAILY_PATH
	shell.save_path = LEGACY
	shell.profile_path = LEGACY
	root.add_child(inst)
	gr = inst
	sh = shell
	await process_frame
	await process_frame


func _respawn() -> void:
	paused = false
	gr.free()
	await process_frame
	await _spawn()


func _until(cond: Callable) -> bool:
	var t := 0.0
	while t < WAIT_S:
		if cond.call():
			return true
		await process_frame
		t += root.get_process_delta_time()
	return cond.call()


func _ok(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails.append(msg)


func _eq(a, b, msg: String) -> void:
	_checks += 1
	if a != b:
		_fails.append("%s：期望 %s，实际 %s" % [msg, b, a])


func _cleanup() -> void:
	for f in [SETTINGS_PATH, LOG_PATH, DAILY_PATH]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	for d in [SLOTS_ROOT, DAILY_ROOT]:
		SlotStore.remove_tree(d)


func _finish(t0: int) -> void:
	for f in _fails:
		printerr("FAIL ", f)
	print("smoke_story：%d 项检查，%d 失败，%d ms" % [_checks, _fails.size(), Time.get_ticks_msec() - t0])
	paused = false
	_cleanup()
	quit(0 if _fails.is_empty() else 1)


func _on_timeout() -> void:
	printerr("smoke_story：超时（%d 项检查，%d 失败）" % [_checks, _fails.size()])
	for f in _fails:
		printerr("FAIL ", f)
	quit(2)
