extends SceneTree
## 道具系统无头冒烟：tools\godot.cmd --headless --path <repo> -s res://tests/smoke_items.gd（tools\test.cmd 第 8 步）。
## Item system smoke test on game_root.tscn (settings / logs / slots redirected to user://*_smoke_items*).
##   打到第 1 季商店 → 3D 出现本轮道具（= RunItems.spawned）→ 重启进档继续：点位物件恢复；
##   抽屉塞满 → 对准道具提示「抽屉满了」、按 E 不拾取 → 清空后走到点位 E 拾取 → 抽屉显示、其余道具消失、存档带 items；
##   下一季：咖啡（剩余重算 +1）→ 修正液（选格拿回旧牌）→ 碎纸机（嫌疑 -30、档案位证据 -1、周的台词）
##   → 钥匙（从弃牌堆取牌）→ 丢弃（确认框三个按钮；取消不变；丢弃后空一格、存档同步；重算动画中丢弃先跳完动画）
##   → 重启继续：抽屉仍在。

const ROOT_SCENE := "res://src/office/game_root.tscn"
const SETTINGS_PATH := "user://settings_smoke_items.cfg"
const LOG_PATH := "user://playtest_smoke_items.csv"
const SLOTS_ROOT := "user://slots_smoke_items"
const DAILY_ROOT := "user://daily_run_smoke_items"
const DAILY_PATH := "user://daily_smoke_items.cfg"
const LEGACY := "user://legacy_smoke_items_none"
const TIMEOUT_S := 240.0
const WAIT_S := 20.0
const MAX_STEPS := 200
const SEED := 5
const DIFF := "loose"

var _fails := PackedStringArray()
var _checks := 0
var gr: GameRoot
var sh: Shell
var main: GameController


func _initialize() -> void:
	create_timer(TIMEOUT_S).timeout.connect(_on_timeout)
	_run()


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	_cleanup()
	await _spawn()
	sh.slots.bind_slot(1, SlotStore.create(SLOTS_ROOT, 1, DIFF))
	sh.start_new_run(SEED, DIFF)
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "开局走到椅子")
	_eq(_props().shown().size(), 0, "第 1 季出牌：房间里没有道具")
	_ok(await _play_until_shop(), "打到第 1 季商店")
	await _spawn_checks()
	await _pick_checks()
	await _use_checks()
	_discard_checks()
	await _reload_checks()
	_finish(t0)


# ======================== 刷新 / 读档恢复 ========================

func _spawn_checks() -> void:
	var want := RunItems.spawned(main.state)
	_ok(not want.is_empty(), "商店：刷出 1~2 件（%s）" % str(want))
	_eq(_props().shown(), want, "3D 显示的 = RunItems.spawned")
	for id in want:
		_ok(_props().node_of(id).visible and _props().interactable(id).enabled, "%s 物件显示、交互区启用" % id)
	await _respawn()
	sh.slots.enter(1)
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "重启后进档继续")
	_eq(_props().shown(), want, "读档后点位物件恢复")


# ======================== 拾取 ========================

func _pick_checks() -> void:
	var id := RunItems.spawned(main.state)[0]
	gr.rise()
	_ok(await _until(func() -> bool: return gr.office.walking()), "起身")
	_set_items(["calculator", "radio"])
	_ok(await _aim(id), "对准 %s" % id)
	_eq(gr.office.aim_prompt(), OfficeText.text(ItemProps.FULL_KEY), "抽屉满：提示「抽屉满了」")
	_eq(OfficeText.text(ItemProps.FULL_KEY), "抽屉满了，先在抽屉里丢一件", "……提示指向抽屉里的丢弃")
	gr.office.interact_aim()
	_eq(Array(main.state.items), ["calculator", "radio"], "抽屉满：按 E 不拾取")
	_set_items([])
	await physics_frame
	await process_frame
	var name_zh := Items.shared().item_name(id, "zh")
	_eq(gr.office.aim_prompt(), "E 拾取 · " + name_zh, "提示「E 拾取 · 名」")
	_ok(gr.office.interact_aim(), "按 E")
	_eq(Array(main.state.items), [id], "进抽屉")
	_eq(_props().shown().size(), 0, "一季一件：其余道具全部消失")
	_eq(main.drawer_panel().slot_button(0).text, name_zh, "抽屉第 1 格显示道具名")
	_ok(main.side_view().get_children().has(main.drawer_panel()), "抽屉面板挂在右栏")
	_eq(Array(_saved(1).items), [id], "存档带 items")
	gr.return_to_desk()
	await _until(func() -> bool: return gr.office.at_desk())


# ======================== 使用 ========================

func _use_checks() -> void:
	main.modal().close()
	main.shop_next()
	_ok(main.state.phase == RunState.Phase.PLAY and main.state.season_idx == 1, "进第 2 季")
	_place()
	_recalc()
	_ok(main.state.phase == RunState.Phase.PLAY and main.state.recalcs_used == 1, "第 2 季重算一次")
	await _coffee_whiteout()
	await _shredder_key()


func _coffee_whiteout() -> void:
	_set_items(["coffee", "whiteout"])
	var left := Run.recalcs_per_season(main.state) - main.state.recalcs_used
	_use_slot(0)
	_eq(Run.recalcs_per_season(main.state) - main.state.recalcs_used, left + 1, "咖啡：剩余重算 +1")
	_eq(Array(main.state.items), ["whiteout"], "咖啡用掉")
	var cells := RunItems.old_cells(main.state)
	_ok(not cells.is_empty(), "有上回合的旧牌可拿回")
	if cells.is_empty():
		return
	var hand := main.state.hand.size()
	_use_slot(0)
	_eq(main.modal_tag(), "item_choose", "修正液：选格列表")
	var opts: Array = main.drawer_panel().choice_buttons()
	_eq(opts.size(), cells.size(), "列表 = 可拿回的格")
	if opts.is_empty():
		return
	(opts[0] as Button).pressed.emit()
	_eq(main.state.board[cells[0]], -1, "修正液：格清空")
	_eq(main.state.hand.size(), hand + 1, "……牌回手")


func _shredder_key() -> void:
	for clue in ["transfer_slip", "related_contract", "safe_usb"]:
		gr.office.clues().mark_seen(clue)
	_eq(Array(_profile(1).evidence_all), [1, 2, 3], "看三份证据 → 档案位 evidence 1~3")
	_set_items(["shredder", "key"])
	main.state.suspicion = 40
	_use_slot(0)
	_eq(main.state.suspicion, 10, "碎纸机：嫌疑 -30")
	_eq(Array(_profile(1).evidence_all), [1, 2], "档案位证据 -1（编号最大的 3 没了）")
	_ok(not gr.office.clues().evidence.has(3), "房间这局的证据也删掉")
	_ok(_story().fired.has("aud_item_shredder"), "周对碎纸机有一句")
	var disc := main.state.discard.size()
	var hand := main.state.hand.size()
	_ok(disc > 0, "弃牌堆有牌")
	_use_slot(0)
	var opts: Array = main.drawer_panel().choice_buttons()
	_eq(main.modal_tag(), "item_choose", "钥匙：弃牌列表")
	if opts.is_empty():
		return
	(opts[0] as Button).pressed.emit()
	_eq(main.state.discard.size(), disc - 1, "钥匙：弃牌堆 -1")
	_eq(main.state.hand.size(), hand + 1, "……手牌 +1")
	_eq(main.state.items.size(), 0, "道具都用掉了")


# ======================== 丢弃 ========================

func _discard_checks() -> void:
	var dp := main.drawer_panel()
	_set_items(["seal", "radio"])
	dp.press_slot(0)
	_eq(main.modal_tag(), "item_use", "点抽屉：确认框")
	_eq(_button_texts(), ["使用", "丢弃", "取消"], "确认框三个按钮")
	_ok(main.modal_body().contains("现在用不了："), "非审计季的印章：正文写用不了的原因")
	main.modal_cancel()
	_eq(Array(main.state.items), ["seal", "radio"], "丢弃确认取消：抽屉不变")
	_eq(Array(_saved(1).items), ["seal", "radio"], "……存档不变")
	var heard: Array = []
	var rec := func(id: String) -> void: heard.append(id)
	main.sfx.connect(rec)
	dp.press_slot(1)
	main.modal_button(1).pressed.emit()
	main.sfx.disconnect(rec)
	_eq(Array(main.state.items), ["seal"], "丢弃：抽屉空一格")
	_eq(Array(_saved(1).items), ["seal"], "丢弃：存档里 items 同步")
	_ok(heard.has("ui_back"), "丢弃：ui_back（%s）" % str(heard))
	_eq(main.get("_toast_text"), "扔掉了%s。" % Items.shared().item_name("radio", "zh"), "丢弃：toast")
	_eq(dp.slot_button(1).text, UIStrings.t("drawer_slot_empty"), "第 2 格显示（空）")
	_discard_during_anim()


## 重算动画中丢弃（3D / 脚本入口；点抽屉在动画中不开框）：先跳完动画、重算结果落定，再从那个结果里丢。
func _discard_during_anim() -> void:
	var dp := main.drawer_panel()
	_set_items(["coffee", "radio"])
	main.state.suspicion = 0
	_place()
	var want := Run.recalc(main.state).state
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	_ok(main.is_animating(), "（前提）重算动画在播")
	dp.press_slot(1)
	_ok(main.modal_tag() != "item_use", "动画中点抽屉：不开确认框")
	_ok(dp.discard("radio"), "动画中丢弃")
	_ok(not main.is_animating(), "……动画先跳完")
	_ok(main.state.season_profit == want.season_profit and main.state.phase == want.phase, "……重算结果没被盖掉（%s %s / %s %s）" % [main.state.season_profit, main.state.phase, want.season_profit, want.phase])
	_eq(Array(main.state.items), ["coffee"], "……抽屉只剩咖啡")
	_eq(Array(_saved(1).items), ["coffee"], "……存档同步")


func _button_texts() -> Array:
	var out := []
	for k in 4:
		var b: Button = main.modal_button(k)
		if b != null:
			out.append(b.text)
	return out


func _reload_checks() -> void:
	_set_items(["seal", "radio"])
	_use_slot(0)
	_eq(main.state.items.size(), 2, "非审计季用印章：无效、不消耗")
	await _respawn()
	sh.slots.enter(1)
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "重启后再进档")
	_eq(Array(main.state.items), ["seal", "radio"], "读档后抽屉仍在")
	_eq(main.drawer_panel().slot_button(1).text, Items.shared().item_name("radio", "zh"), "抽屉面板显示")


# ======================== 工具 ========================

func _props() -> ItemProps:
	return (gr.get("_sync") as RoomSync).item_props()


func _story() -> StoryRunner:
	return sh.persistence.story


## 只在测试里：直接改抽屉，再按提交重画（房间按新状态重摆、存档）。
func _set_items(ids: Array) -> void:
	main.state.items = PackedStringArray(ids)
	main.state_committed.emit(main.state)
	main.render()


## 点抽屉第 k 格；弹出确认框就确认。
func _use_slot(k: int) -> void:
	main.drawer_panel().press_slot(k)
	if main.modal_tag() == "item_use":
		main.modal_accept()


func _aim(id: String) -> bool:
	var pose := _props().aim_pose(id)
	if pose.is_empty():
		return false
	gr.office.player().warp(pose[0], pose[1], pose[2])
	for i in 3:
		await physics_frame
		await process_frame
	return gr.office.player().aim_target == _props().interactable(id)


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
		main.state.suspicion = 0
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
	print("smoke_items：%d 项检查，%d 失败，%d ms" % [_checks, _fails.size(), Time.get_ticks_msec() - t0])
	paused = false
	_cleanup()
	quit(0 if _fails.is_empty() else 1)


func _on_timeout() -> void:
	printerr("smoke_items：超时（%d 项检查，%d 失败）" % [_checks, _fails.size()])
	for f in _fails:
		printerr("FAIL ", f)
	quit(2)
