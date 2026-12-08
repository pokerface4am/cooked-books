extends SceneTree
## 存档接入（M2）无头冒烟：tools\godot.cmd --headless --path <repo> -s res://tests/smoke_save.gd
## （从 smoke_shell.gd 拆出来：那个文件已到 400 行上限。）加载 game_root.tscn，设置 / 日志 / 档案位根目录 / 每日路径
## 全部改到 user://*_smoke_save* 测试路径；存档与元进度在档案 1（slots_smoke_save/1/save.json、profile.cfg、reports/）。
## 「重启」= 把整个 GameRoot 释放掉再实例化一个新的（真的走启动路径），之后经选档页 / ShellSlots.enter(1) 进档读档。
##   没有档案：标题「继续」灰、不弹确认框；
##   建档案 1 开局 → 存档立刻存在、元进度 runs_started = 1；放牌 / 拿回 / 再放（本回合已放未重算也存）/ 重算（动画开始时
##   存档就已是重算后的状态）/ 一路打到商店 / 商店领牌：每步后存档读回 hash == game.state.hash()；
##   回合中途读档后立刻重算 == 原进程重算；
##   重启（商店阶段）→「继续」可用、焦点在它 → 继续后状态 hash 一致、商店弹窗开着且领牌记录一致 → 离店后照常存；
##   重启（出牌阶段、本回合已放牌）→ 继续 → 回合 / 手牌 / 本回合放置一致；
##   一直打到局终 → 存档被删、元进度记一次胜负与一个周期；load_state(END) 打开结算页；「同种子重玩」→ 新存档、
##   runs_started +1；存档删掉后进档 → 新开一局；
##   损坏存档：进档时问（含原因）；「留着」→ 留在标题；再进档「删除存档」→ 新开一局。生涯见 smoke_save_career.gd。
## M5 世界状态（报表 PNG 写到 REPORT_DIR）：开局保险柜「还没有上季报表」、传真规则名 = 第 2 年规则；过季 → 墙上 1 张、
##   存档 world 带 wall_reports / clues_seen；离店进第 2 季 → 密码 = safe_code_for(Q1 利润)；房间里锁死保险柜即存档；
##   重启继续 → 墙上 1 张、密码、规则名、锁定状态都恢复；局终删档连本局报表 PNG 一起删、别的文件不动。
## 退出码：0 通过；1 有断言失败；2 超时。

const ROOT_SCENE := "res://src/office/game_root.tscn"
const SETTINGS_PATH := "user://settings_smoke_save.cfg"
const LOG_PATH := "user://playtest_smoke_save.csv"
const SLOTS_ROOT := "user://slots_smoke_save"
const DAILY_ROOT := "user://daily_run_smoke_save"
const DAILY_PATH := "user://daily_smoke_save.cfg"
const LEGACY := "user://legacy_smoke_save_none"   ## 不存在的旧档路径：不迁移（两个都空会关掉整个外壳的读写）
const SAVE_PATH := SLOTS_ROOT + "/1/save.json"
const PROFILE_PATH := SLOTS_ROOT + "/1/profile.cfg"
const TIMEOUT_S := 120.0
const WAIT_S := 5.0
const MAX_STEPS := 400
const SEED := 5   ## 按本文件的打法（_play_until）第 1 季能过、进商店；改牌表 / 数值后若到不了商店，重新挑种子
const REPORT_DIR := SLOTS_ROOT + "/1/reports/"   ## 档案 1 的报表目录（进档时 Shell 把 WallReports.dir 指过来）
const DECOY := REPORT_DIR + "keep_me.png"   ## 不是本局记录里的文件：局终不能被删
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
	await _first_run()
	await _restart_in_shop()
	await _restart_mid_turn()
	await _play_to_end()
	await _corrupt_save()
	await (load("res://tests/smoke_save_career.gd") as GDScript).new(self).checks()
	_finish(t0)


# ======================== 第一局：每步存档 ========================

func _first_run() -> void:
	_ok(sh.title_screen().button("continue").disabled, "没有档案：「继续」灰")
	_ok(not sh.confirm_box().is_open(), "没有档案：不弹确认框")
	sh.slots.bind_slot(1, SlotStore.create(SLOTS_ROOT, 1, DIFF))   # 建档案 1（固定种子开局，所以不走建档页）
	sh.start_new_run(SEED, DIFF)
	_eq(_cl().reports.dir, REPORT_DIR, "报表目录指到档案 1")
	_check_saved("开局")
	_eq(gr.office.safe_code, "", "开局没有上季报表：密码为空")
	_eq(gr.office.interactable("safe").prompt, "prompt_safe_noreport", "保险柜提示「还没有上季报表」")
	_check_rule("开局")
	_eq(_profile().runs_started, 1, "开局记 runs_started = 1")
	main.select_hand(0)
	main.click_cell(0)
	_check_saved("放牌")
	main.click_cell(0)
	_ok(main.state.turn_placements.is_empty(), "点本回合的牌 = 拿回")
	_check_saved("拿回")
	main.select_hand(0)
	main.click_cell(1)
	_check_saved("再放（本回合已放未重算）")
	_eq(_saved().turn_placements.size(), 1, "存档里带本回合放置记录")
	var expect := Run.recalc(main.state).state.hash()
	_eq(Run.recalc(_saved()).state.hash(), expect, "读档后立刻重算 == 原进程重算")
	_recalc()
	_ok(main.is_animating(), "重算动画中")
	_eq(_saved().hash(), expect, "动画开始时存档已是重算后的状态")
	main.skip_animation()
	_check_saved("重算")
	await _play_until(["shop"], true)
	_eq(main.modal_tag(), "shop", "打到商店（%s，季 %d 回合 %d）" % [main.state.end_reason, main.state.season_idx, main.state.turn])
	_eq(_saved().phase, RunState.Phase.SHOP, "存档在商店阶段")
	_eq(_cl().reports.count(), 1, "过季：墙上钉 1 张报表")
	_cl().mark_seen("boss_note")   # 房间里看了便签（不走 Run 命令）→ 立刻存档
	var w := _saved_world()
	_eq((w["wall_reports"] as Array).size(), 1, "存档 world 带 1 条 wall_reports")
	_ok(Array(w["clues_seen"]).has("boss_note"), "看线索即存档：world.clues_seen 有 boss_note")
	_ok(FileAccess.file_exists(String(w["wall_reports"][0]["path"])), "报表 PNG 在 REPORT_DIR")
	main.shop_pick_card(0)
	_eq(int(main.state.shop["card_taken"]), 0, "商店领第 1 张")
	_check_saved("商店领牌")


# ======================== 重启：商店阶段 / 出牌阶段 ========================

func _restart_in_shop() -> void:
	var h := main.state.hash()
	await _respawn()
	var title := sh.title_screen()
	_ok(not title.button("continue").disabled, "重启后有存档：「继续」可用")
	_eq(root.gui_get_focus_owner(), title.button("continue"), "焦点在「继续」")
	_ok(not sh.confirm_box().is_open(), "存档完好：不弹确认框")
	_ok(main.state == null, "继续前内存里没有对局")
	_click(title.button("continue"))
	await process_frame
	_click(title.list_page().row_button(1))
	await process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "继续 → 档案 1 → PLAYING")
	_ok(main.state != null and main.state.hash() == h, "读档状态 hash == 重启前")
	_eq(main.modal_tag(), "shop", "商店阶段读档：商店弹窗开着")
	_eq(int(main.state.shop["card_taken"]), 0, "领牌记录一致")
	_eq(main.difficulty, DIFF, "难度跟存档走")
	_eq(_profile().runs_started, 1, "读档继续不算开新局")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "继续后走到椅子")
	_eq(_cl().reports.count(), 1, "继续后墙上 1 张")
	main.shop_next()
	_eq(main.state.phase, RunState.Phase.PLAY, "离店进下一季")
	_check_saved("离店")
	var w := _saved_world()
	_ok((w["wall_reports"] as Array).size() == 1 and Array(w["clues_seen"]).has("boss_note"),
		"第 2 季存档 world：wall_reports 1 条、clues_seen 保留")
	_eq(gr.office.safe_code, ClueBook.safe_code_for(_q1_profit()), "第 2 季密码 = safe_code_for(Q1 利润)")
	var cl := _cl()
	cl.safe_fails = ClueDirector.MAX_FAILS   # 模拟本季输错 3 次（流程见 smoke_office_clues），房间变化即存档
	cl.safe_fail_season = main.state.season_idx
	cl.world_changed.emit()
	_eq(int(_saved_world()["safe_fails"]), ClueDirector.MAX_FAILS, "保险柜锁定写进存档")


func _restart_mid_turn() -> void:
	main.select_hand(0)
	main.click_cell(2)
	_ok(not main.state.turn_placements.is_empty(), "（前提）本回合已放牌")
	var s0 := main.state
	var expect := Run.recalc(s0).state.hash()
	await _respawn()
	sh.slots.enter(1)
	var s := main.state
	_ok(s != null and s.hash() == s0.hash(), "出牌阶段读档：hash 一致")
	if s == null:
		return
	_eq(s.turn, s0.turn, "回合一致")
	_eq(s.season_idx, s0.season_idx, "季一致")
	_eq(main.hand_view_count(), s0.hand.size(), "手牌张数一致（界面）")
	_eq(s.turn_placements.size(), s0.turn_placements.size(), "本回合放置一致")
	_eq(_cl().reports.count(), 1, "重启继续：墙上 1 张")
	_eq(gr.office.safe_code, ClueBook.safe_code_for(_q1_profit()), "重启继续：密码 = safe_code_for(Q1 利润)")
	_check_rule("重启继续")
	_ok(_cl().locked(), "重启继续：本季保险柜仍锁定")
	_eq(gr.office.interactable("safe").prompt, "prompt_safe_locked", "……提示「今晚打不开了」")
	_eq(main.modal_tag(), "", "出牌阶段读档不弹窗")
	_recalc()
	main.skip_animation()
	_eq(main.state.hash(), expect, "读档后立刻重算 == 原进程重算（界面路径）")
	_check_saved("读档后重算")


# ======================== 局终 ========================

func _play_to_end() -> void:
	DirAccess.make_dir_recursive_absolute(REPORT_DIR)
	var f := FileAccess.open(DECOY, FileAccess.WRITE)
	f.store_string("x")
	f.close()
	await _play_until(["end"], false)
	_eq(main.modal_tag(), "end", "打到结算页")
	_ok(not FileAccess.file_exists(SAVE_PATH), "局终后存档被删")
	var recs: Array = gr.office.world_state()["wall_reports"]
	var left := recs.filter(func(r: Dictionary) -> bool: return FileAccess.file_exists(String(r["path"])))
	_ok(not recs.is_empty() and left.is_empty(), "局终删档连本局报表 PNG 一起删（%d 张，剩 %d）" % [recs.size(), left.size()])
	_ok(FileAccess.file_exists(DECOY), "不是本局记录里的文件不删")
	var p := _profile()
	_eq(p.runs_won + p.runs_lost, 1, "局终记一次胜负（won=%d lost=%d）" % [p.runs_won, p.runs_lost])
	_eq(p.cycles, 1, "局终记一个周期")
	var end_state := main.state
	main.load_state(end_state)
	_eq(main.modal_tag(), "end", "load_state(END) 打开结算页")
	_eq(_profile().runs_won + _profile().runs_lost, 1, "load_state 不重复记胜负")
	main.replay_same_seed()
	_ok(FileAccess.file_exists(SAVE_PATH), "同种子重玩 → 新存档")
	_check_saved("同种子重玩")
	_eq(_profile().runs_started, 2, "同种子重玩 runs_started +1")
	await _respawn()
	sh.slots.enter(1)
	_eq(main.state.season_idx, 0, "重启继续的是新开的那局")
	# 存档删掉后再重启：档案还在，进档 = 新开一局
	SaveStore.new(SAVE_PATH).clear()
	await _respawn()
	_ok(not sh.title_screen().button("continue").disabled, "存档删掉后档案还在：「继续」可用")
	sh.slots.enter(1)
	_ok(main.state != null and main.state.season_idx == 0 and sh.state == Shell.AppState.PLAYING, "进档没有存档 → 新开一局")
	_eq(_profile().runs_started, 3, "……开局数 +1")
	_ok(FileAccess.file_exists(SAVE_PATH), "……新局的存档")


# ======================== 损坏存档 ========================

func _corrupt_save() -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f.store_string('{"v":1,"run":{"v":1,"seed":')   # 写到一半就断了
	f.close()
	await _respawn()
	var cb := sh.confirm_box()
	_ok(not cb.is_open(), "损坏存档：启动不问（进档时才读）")
	sh.slots.enter(1)
	await process_frame   # 确认框刚弹出，等一帧排版再点
	_ok(cb.is_open(), "损坏存档：进档弹确认框")
	_ok(cb.body_text().begins_with("存档无法读取（") and cb.body_text().contains("JSON"), "文案含原因：" + cb.body_text())
	_eq(cb.yes_button().text, UIStrings.t("btn_delete_save"), "确认按钮「删除存档」")
	_eq(cb.no_button().text, UIStrings.t("btn_keep_save"), "取消按钮「留着」")
	_click(cb.no_button())
	await process_frame
	_ok(not cb.is_open() and FileAccess.file_exists(SAVE_PATH), "「留着」→ 文件还在")
	_eq(sh.state, Shell.AppState.TITLE, "……留在标题（进不了这个档案）")
	sh.slots.enter(1)
	await process_frame
	_ok(cb.is_open(), "再进档仍问")
	_click(cb.yes_button())
	await process_frame
	_ok(not cb.is_open() and sh.state == Shell.AppState.PLAYING, "「删除存档」→ 这个档案新开一局")
	_ok(main.state != null and main.state.season_idx == 0 and _saved().hash() == main.state.hash(), "……新局的存档")
	_eq(cb.no_button().text, UIStrings.t("btn_keep_save"), "（同一个框）")
	cb.ask("x", "y", Callable())
	_eq(cb.no_button().text, UIStrings.t("btn_cancel"), "下次普通确认框的取消按钮回到「取消」")
	cb.cancel()


# ======================== 工具 ========================

func _spawn() -> void:
	var inst := (load(ROOT_SCENE) as PackedScene).instantiate() as GameRoot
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
	await process_frame
	await process_frame
	sh = inst.shell


## 「重启游戏」：整个根场景释放掉，再实例化一个新的（启动读档路径重新走一遍）。
func _respawn() -> void:
	paused = false
	gr.free()
	await process_frame
	await _spawn()


## 存档读回的状态（读不出来记失败并返回空的新状态）。
func _saved() -> RunState:
	var r := SaveStore.new(SAVE_PATH).read(main.data)
	if not bool(r["ok"]):
		_ok(false, "存档读不出来：" + String(r["error"]))
		return RunState.new()
	return r["state"]


func _saved_world() -> Dictionary:
	return SaveStore.new(SAVE_PATH).read(main.data)["world"]


func _cl() -> ClueDirector:
	return gr.office.clues()


## 墙上 Q1 那张的利润。
func _q1_profit() -> float:
	for r in gr.office.world_state()["wall_reports"]:
		if int(r["season"]) == 0:
			return float(r["profit"])
	_ok(false, "墙上没有 Q1 报表")
	return -1.0


## 传真的 {rule} = 第 2 年审计规则名（不是「？」）。
func _check_rule(label: String) -> void:
	var want := main.data.audit_name(main.state.audit_rules[1], UIStrings.lang)
	_ok(want != "" and _cl().vars["rule"] == want, "%s：传真规则名 = 第 2 年规则「%s」（实际 %s）" % [label, want, _cl().vars["rule"]])


func _check_saved(label: String) -> void:
	_eq(_saved().hash(), main.state.hash(), label + "：存档 hash == game.state.hash()")


func _profile() -> Profile:
	var p := Profile.new(PROFILE_PATH)
	p.load_file()
	return p


func _recalc() -> void:
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()


## 每回合放 1 张、重算（每步核对存档），直到出现 tags 里的弹窗；商店一律跳过（stop_at 里没有 shop 时）。
func _play_until(tags: Array, check_each: bool) -> void:
	for step in MAX_STEPS:
		var tag := main.modal_tag()
		if tags.has(tag):
			return
		if tag == "shop":
			main.modal_accept()
			_check_saved("离店（循环中）")
			continue
		if main.state.phase != RunState.Phase.PLAY:
			await process_frame
			continue
		if main.state.hand.size() > 0:
			main.select_hand(0)
			main.click_cell((step + 3) % 20)
		_recalc()
		if main.is_animating():
			main.skip_animation()
		if check_each and main.state.phase != RunState.Phase.END:
			_check_saved("第 %d 步" % step)


func _until(cond: Callable) -> bool:
	var t := 0.0
	while t < WAIT_S:
		if cond.call():
			return true
		await process_frame
		t += root.get_process_delta_time()
	return false


func _click(c: Control) -> void:
	if c == null:
		_ok(false, "要点的控件不存在")
		return
	var pos := c.get_global_rect().get_center()
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = pos
		ev.global_position = pos
		root.push_input(ev, true)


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
	print("smoke_save：%d 项检查，%d 失败，%d ms" % [_checks, _fails.size(), Time.get_ticks_msec() - t0])
	paused = false
	_cleanup()
	quit(0 if _fails.is_empty() else 1)


func _on_timeout() -> void:
	printerr("smoke_save：超时（%d 项检查，%d 失败）" % [_checks, _fails.size()])
	for f in _fails:
		printerr("FAIL ", f)
	quit(2)
