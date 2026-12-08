extends SceneTree
## 游戏外壳（标题 / 暂停 / 设置 / 确认框）无头冒烟：tools\godot.cmd --headless --path <repo> -s res://tests/smoke_shell.gd
## 加载 game_root.tscn（设置 / 日志 / 存档 / 元进度路径改到测试文件，不碰真实数据；存档流程在 smoke_save.gd），按玩家路径走一遍：
##   启动在 TITLE：鼠标可见、2D 层隐藏、没弹 2D 开局界面、「继续」灰、「每日挑战」「档案」可用（M6）；标题态 E / B / Esc 无动作；
##   键盘：方向键跳过灰按钮、回车按下；设置面板开着时 Esc 只关面板（标题态的设置里没有「难度」）；
##   建档页（档案位改造，设计文档 11.0）：默认档案 1、Esc 回菜单；选宽松开始 → 建档 → 约 1.2 s 走到椅子 → ROOM、难度正确；
##   选档页 / 多档 / 三位全满 / 删除 / 删正在玩的档案 / 旧档迁移见 smoke_slots.gd；M6 解锁池 / 成就 / 档案 / 每日见 smoke_archive.gd；
##   ROOM Esc → PAUSED（树暂停、鼠标可见、老板自动进门计时停住）；暂停中失焦无副作用；设置：全屏 / 灵敏度 / 音量 → 应用（OfficeView.sensitivity、AudioServer 主 bus）→ 写盘 → 新 UISettings 读回一致；
##   F11 / Alt+Enter 切全屏并写回；resume；SITTING 中 Esc 不立即暂停、到 SEATED 自动暂停；SEATED Esc 三种情形（可取消弹窗 → 关弹窗 / 有选中 → 取消选中 / 都没有 → 暂停）；Tab 起身；
##   回标题要确认（文案说已自动保存）→「继续」→ 选档页 → 档案 1 → 还是同一局；标题新游戏不再确认（进建档页、档案 1 灰）；
##   退出时有没打完的一局 → 确认框；
##   窗口尺寸变化（全屏切换）后坐下 2D 层仍与 seat_rect 对齐；四种窗口比例下外壳整数倍、居中、物理坐标点击命中（smoke_shell_ratio.gd）；
##   按钮音：暂停菜单「继续」→ ui_click +1（暂停态里发）；确认框「取消」→ ui_back +1；Esc 关确认框 → ui_back +1。
##   退出码：0 通过；1 有断言失败；2 超时。

const ROOT_SCENE := "res://src/office/game_root.tscn"
const SETTINGS_PATH := "user://settings_smoke_shell.cfg"
const LOG_PATH := "user://playtest_smoke_shell.csv"
const SLOTS_ROOT := "user://slots_smoke_shell"
const DAILY_ROOT := "user://daily_run_smoke_shell"
const DAILY_PATH := "user://daily_smoke_shell.cfg"
const LEGACY_SAVE := "user://save_smoke_shell.json"        ## 不存在：不迁移（迁移在 smoke_slots 里另配路径测）
const LEGACY_PROFILE := "user://profile_smoke_shell.cfg"
const TIMEOUT_S := 90.0
const WAIT_S := 5.0

var _fails := PackedStringArray()
var _checks := 0
var gr: GameRoot
var sh: Shell
var main: GameController
var sfx_counts := {}   ## GameController.sfx id → 次数（外壳按钮音也经它发）


func _initialize() -> void:
	create_timer(TIMEOUT_S).timeout.connect(_on_timeout)
	_run()


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	_cleanup()
	var inst := (load(ROOT_SCENE) as PackedScene).instantiate() as GameRoot
	main = inst.get_node(GameRoot.GAME_PATH) as GameController
	main.settings_path = SETTINGS_PATH
	main.playtest_log_path = LOG_PATH
	main.banner_seconds = 0.0
	main.year_banner_seconds = 0.0
	main.audit_banner_seconds = 0.0
	main.toast_seconds = 0.0
	configure(inst.get_node("Shell") as Shell)
	root.add_child(inst)
	gr = inst
	await process_frame
	await process_frame
	sh = inst.shell   # @onready：进树、_ready 之后才有
	main.sfx.connect(func(id: String) -> void: sfx_counts[id] = _sfx(id) + 1)
	await (load("res://tests/smoke_shell_ratio.gd") as GDScript).new(self, sh).checks()   # 显示适配：外壳整数倍 + 居中
	await _title_checks()
	await (load("res://tests/smoke_shell_credits.gd") as GDScript).new(self, sh, main).checks()   # M7 致谢页 / 引导复选
	await _new_game_checks()
	await _pause_checks()
	await _settings_checks()
	await (load("res://tests/smoke_shell_lang.gd") as GDScript).new(self, sh, main, SETTINGS_PATH).checks()
	await _pending_and_seated_checks()
	await _title_round_trip()
	var slots = (load("res://tests/smoke_slots.gd") as GDScript).new(self)
	await slots.checks()   # 含：新游戏不再确认 / 退出确认 / 窗口尺寸变化（从本文件挪过去，本文件到了 400 行上限）
	await (load("res://tests/smoke_archive.gd") as GDScript).new(self).checks()
	await slots.migration_checks()
	_finish(t0)


## 外壳的存档路径全改到测试目录（smoke_archive / smoke_slots 重启时也用）。Point every shell path at test files.
func configure(shell: Shell) -> void:
	shell.slots_root = SLOTS_ROOT
	shell.daily_root = DAILY_ROOT
	shell.daily_path = DAILY_PATH
	shell.save_path = LEGACY_SAVE
	shell.profile_path = LEGACY_PROFILE


# ======================== 标题 ========================

func _title_checks() -> void:
	var title := sh.title_screen()
	_eq(sh.state, Shell.AppState.TITLE, "启动在 TITLE")
	_eq(gr.mode, GameRoot.Mode.TITLE, "GameRoot 在标题机位")
	_ok(not gr.mouse_captured, "标题态鼠标可见")
	_ok(not gr.game_layer_visible(), "标题态 2D 层不显示")
	_ok(gr.game_viewport().gui_disable_input, "标题态 2D 不收输入")
	_eq(main.modal_tag(), "", "不弹 2D 开局界面（显示器上是空白工作表）")
	_ok(main.state == null, "还没有对局")
	_ok(gr.office.camera().position.is_equal_approx(OfficeView.TITLE_POS), "镜头在标题机位")
	_ok(title.is_visible_in_tree(), "标题窗口可见")
	_ok(title.button("continue").disabled, "没有对局时「继续」灰")
	_ok(not title.button("daily").disabled and not title.button("archive").disabled, "「每日挑战」「档案」可用（M6）")
	_ok(sh.layer().layer > (gr.get_node("GameLayer") as CanvasLayer).layer, "外壳层在 2D 层之上")
	_eq(sh.process_mode, Node.PROCESS_MODE_ALWAYS, "外壳暂停时照常处理")
	for k in [KEY_E, KEY_B, KEY_ESCAPE]:
		_key(k)
	await process_frame
	_eq(gr.mode, GameRoot.Mode.TITLE, "标题态 E 不坐下")
	_eq(gr.office.boss().state, OfficeBoss.State.OUTSIDE, "标题态 B 老板不进门")
	_eq(sh.state, Shell.AppState.TITLE, "标题态 Esc 无动作")
	await create_timer(0.3).timeout
	_eq(gr.office.boss().state, OfficeBoss.State.OUTSIDE, "标题态老板计时器不走")
	# 键盘：焦点默认在「新游戏」，下 = 跳过灰的「继续」到「每日挑战」，再下两次到「设置」，回车 = 打开设置；Esc 只关面板
	_eq(root.gui_get_focus_owner(), title.button("new"), "焦点默认在「新游戏」")
	_key(KEY_DOWN)
	await process_frame
	_eq(root.gui_get_focus_owner(), title.button("daily"), "方向键下跳过灰的「继续」到「每日挑战」")
	_key(KEY_DOWN)
	_key(KEY_DOWN)
	await process_frame
	_eq(root.gui_get_focus_owner(), title.button("settings"), "再下两次到「设置」")
	_key(KEY_ENTER)
	await process_frame
	_ok(sh.settings_panel().is_open(), "回车按下「设置」打开设置面板")
	_key(KEY_ESCAPE)
	await process_frame
	_ok(not sh.settings_panel().is_open(), "设置面板开着时 Esc 关面板")
	_eq(sh.state, Shell.AppState.TITLE, "……仍在标题")
	_ok(root.gui_get_focus_owner() != null, "关面板后焦点回到标题窗口")
	sh.title_screen().button("settings").pressed.emit()
	_ok(not sh.settings_panel().difficulty_shown(), "标题态的设置里没有「难度」")
	sh.settings_panel().close()


func _new_game_checks() -> void:
	var title := sh.title_screen()
	_click(title.button("new"))
	await process_frame
	_ok(title.on_new_page(), "点「新游戏」进建档页（没有档案，不确认）")
	_ok(not sh.confirm_box().is_open(), "……没有确认框")
	var np := title.new_page()
	_eq(np.selected_slot(), 1, "默认选第一个空位：档案 1")
	_ok(not np.slot_box(2).disabled and not np.slot_box(3).disabled, "三个位都空、都可选")
	_eq(np.slot_box(1).text, UIStrings.t("slot_empty", [1]), "空位文字")
	_eq(np.picker().line_text("standard"), DifficultyPicker.difficulty_line(main.data, "standard"), "难度说明行沿用")
	_eq(root.gui_get_focus_owner(), np.start_button(), "焦点在「开始」")
	_key(KEY_ESCAPE)
	await process_frame
	_ok(not title.on_sub_page() and title.is_visible_in_tree(), "Esc 从建档页回菜单")
	_click(title.button("new"))
	await process_frame
	_click(np.picker().radio("loose"))
	_eq(np.picker().selected_difficulty(), "loose", "选宽松")
	var t := Time.get_ticks_msec()
	_click(np.start_button())
	await process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "开始 → PLAYING")
	_eq(gr.mode, GameRoot.Mode.ARRIVING, "镜头从门口机位走向椅子")
	_ok(not title.is_visible_in_tree(), "标题窗口隐藏")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "走到椅子进 ROOM")
	var ms := Time.get_ticks_msec() - t
	_ok(ms >= 1000 and ms <= 2500, "走到椅子约 1.2 s（实际 %d ms）" % ms)
	_ok(main.state != null and main.state.difficulty == "loose", "难度 = 宽松")
	_eq(sh.slots.active, 1, "进了档案 1")
	var prof := Profile.new(SlotStore.profile_path(SLOTS_ROOT, 1))
	_ok(prof.load_file() and prof.difficulty == "loose" and prof.runs_started == 1, "档案 1 建好：难度宽松、开局 1 次")
	_ok(FileAccess.file_exists(SlotStore.save_path(SLOTS_ROOT, 1)), "存档写在 slots/1/save.json")
	_ok(gr.mouse_captured, "进房间捕获鼠标")
	_ok(gr.office.camera().position.distance_to(OfficeView.HOME_POS) < 1e-3, "镜头到椅子坐姿位")


# ======================== 暂停 ========================

func _pause_checks() -> void:
	_key(KEY_ESCAPE)
	await process_frame
	_eq(sh.state, Shell.AppState.PAUSED, "ROOM Esc → PAUSED")
	_ok(paused, "get_tree().paused")
	_ok(not gr.mouse_captured, "暂停时鼠标可见")
	_ok(sh.pause_menu().is_visible_in_tree(), "暂停菜单可见")
	await create_timer(OfficeView.BOSS_AUTO_DELAY + 0.4).timeout
	_eq(gr.office.boss().state, OfficeBoss.State.OUTSIDE, "暂停期间老板自动进门计时停住")
	sh.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	_eq(sh.state, Shell.AppState.PAUSED, "暂停中切走窗口：仍是暂停（无副作用）")
	_ok(sh.pause_menu().is_visible_in_tree(), "……暂停菜单还在")


func _settings_checks() -> void:
	_click(sh.pause_menu().button("settings"))
	await process_frame
	var sp := sh.settings_panel()
	_ok(sp.is_open(), "暂停菜单「设置」打开设置面板")
	_ok(sp.difficulty_shown() and sp.difficulty_picker().selected_difficulty() == "loose",
		"对局中（档案位的局）设置里有「难度」，选中档案的难度")
	_ok(not sp.language_box("en").disabled, "English 可选（M4a；切换流程见 smoke_shell_lang.gd）")
	_ok(sp.language_box("zh").button_pressed, "语言 = 中文")
	_eq(sp.slider("volume_music").value, 70.0, "音乐音量默认 70")
	_click(sp.checkbox("fullscreen"))
	_ok(main.settings.fullscreen, "勾全屏 → settings.fullscreen")
	sp.slider("mouse_sensitivity").value = 2.0
	_ok(is_equal_approx(gr.office.sensitivity, OfficeView.BASE_SENSITIVITY * 2.0), "灵敏度 2.0 → OfficeView.sensitivity = 0.0048")
	sp.slider("volume_master").value = 50.0
	_ok(absf(AudioServer.get_bus_volume_db(0) - linear_to_db(0.5)) < 0.01, "主音量 50 → 主 bus %.2f dB" % AudioServer.get_bus_volume_db(0))
	sp.slider("volume_sfx").value = 30.0
	_eq(sp.value_text("volume_sfx"), "30", "音效数值标签")
	var back := UISettings.new(SETTINGS_PATH)
	_ok(back.load_file(), "读回设置文件")
	_ok(back.fullscreen and back.volume_master == 50 and back.volume_sfx == 30, "读回：全屏 / 主音量 50 / 音效 30")
	_ok(is_equal_approx(back.mouse_sensitivity, 2.0), "读回：灵敏度 2.0")
	_ok(back.vsync and back.volume_music == 70 and back.language == "zh", "读回：未改的项保持默认")
	_key(KEY_F11)
	await process_frame
	_ok(not main.settings.fullscreen, "F11 切回窗口")
	_ok(not sp.checkbox("fullscreen").button_pressed, "设置面板复选框跟着同步")
	_key(KEY_ENTER, true)
	await process_frame
	_ok(main.settings.fullscreen, "Alt+Enter 切全屏")
	_eq(sh.state, Shell.AppState.PAUSED, "切全屏不影响暂停")
	back = UISettings.new(SETTINGS_PATH)
	back.load_file()
	_ok(back.fullscreen, "Alt+Enter 写回设置文件")
	_click(sp.checkbox("fullscreen"))
	_ok(not main.settings.fullscreen, "取消全屏")
	_key(KEY_ESCAPE)
	await process_frame
	_ok(not sp.is_open(), "Esc 关设置面板")
	_eq(sh.state, Shell.AppState.PAUSED, "……仍暂停")
	_key(KEY_ESCAPE)
	await process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "PAUSED Esc → 继续")
	_ok(not paused and gr.mouse_captured, "继续：树恢复、重新捕获鼠标")


# ======================== 过渡中暂停 / 坐下后的 Esc 链 ========================

func _pending_and_seated_checks() -> void:
	gr.sit_down()
	await process_frame
	_eq(gr.mode, GameRoot.Mode.SITTING, "坐下过渡中")
	_key(KEY_ESCAPE)
	await process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "SITTING 中按 Esc 不立即暂停")
	_ok(sh.pause_pending() and not paused, "……记下待暂停")
	_ok(await _until(func() -> bool: return sh.state == Shell.AppState.PAUSED), "到 SEATED 后自动暂停")
	_eq(gr.mode, GameRoot.Mode.SEATED, "……此时已坐下")
	var clicks := _sfx("ui_click")
	_click(sh.pause_menu().button("resume"))
	await process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "点「继续」恢复")
	_eq(_sfx("ui_click"), clicks + 1, "暂停菜单按「继续」发一次 ui_click（暂停态里）")
	_ok(not gr.mouse_captured, "坐下时继续后鼠标仍可见")
	# 打一回合，留给回标题后「继续」比对
	main.select_hand(0)
	main.click_cell(0)
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	main.skip_animation()
	_eq(main.state.recalcs_used, 1, "坐下后重算一次")
	# Esc 三种情形
	main.show_rules()
	await _esc()
	_ok(not main.modal().is_open(), "SEATED：可取消弹窗开着 → Esc 关弹窗")
	_eq(sh.state, Shell.AppState.PLAYING, "……不暂停")
	main.select_hand(0)
	await _esc()
	_eq(main.selected, -1, "SEATED：有选中 → Esc 取消选中")
	_eq(sh.state, Shell.AppState.PLAYING, "……不暂停")
	await _esc()
	_eq(sh.state, Shell.AppState.PAUSED, "SEATED：都没有 → Esc 暂停")
	_eq(gr.mode, GameRoot.Mode.SEATED, "……不起身")
	sh.resume()
	_key(KEY_TAB)
	await process_frame
	await process_frame
	_eq(gr.mode, GameRoot.Mode.STANDING, "Tab 起身")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "回到房间")


# ======================== 回标题 / 继续 ========================

func _title_round_trip() -> void:
	var s0 := main.state
	var turn := s0.turn
	var recalcs := s0.recalcs_used
	_key(KEY_ESCAPE)
	await process_frame
	_click(sh.pause_menu().button("title"))
	await process_frame
	var cb := sh.confirm_box()
	_ok(cb.is_open(), "局中「回标题」要确认")
	_ok(cb.body_text().contains("自动保存") and not cb.body_text().contains("丢失"), "确认文案说已自动保存：" + cb.body_text())
	var backs := _sfx("ui_back")
	_key(KEY_ESCAPE)
	await process_frame
	_ok(not cb.is_open() and sh.state == Shell.AppState.PAUSED, "Esc 取消确认框，仍暂停")
	_eq(_sfx("ui_back"), backs + 1, "Esc 关确认框发 ui_back")
	_click(sh.pause_menu().button("title"))
	await process_frame
	_click(cb.yes_button())
	await process_frame
	_eq(sh.state, Shell.AppState.TITLE, "确认 → 回标题")
	_ok(not paused, "回标题时树不暂停")
	_eq(gr.mode, GameRoot.Mode.TITLE, "GameRoot 回标题机位")
	_ok(not gr.mouse_captured and not gr.game_layer_visible(), "标题态鼠标可见、2D 层隐藏")
	var title := sh.title_screen()
	_ok(not title.button("continue").disabled, "有档案时「继续」可用")
	_eq(root.gui_get_focus_owner(), title.button("continue"), "焦点默认在「继续」")
	_click(title.button("continue"))
	await process_frame
	_ok(title.on_list_page(), "「继续」→ 选档页")
	_eq(root.gui_get_focus_owner(), title.list_page().row_button(1), "焦点在档案 1")
	_click(title.list_page().row_button(1))
	await process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "选档案 1 → PLAYING")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "继续后走到椅子")
	_ok(main.state == s0, "还是同一局（同一个 RunState）")
	_eq(main.state.turn, turn, "回合数不变")
	_eq(main.state.recalcs_used, recalcs, "重算次数不变")


# ======================== 工具 ========================

## 坐下时的 Esc：经 GameScreen.gate 转发进 2D 要两帧。
func _esc() -> void:
	_key(KEY_ESCAPE)
	await process_frame
	await process_frame


func _sfx(id: String) -> int:
	return int(sfx_counts.get(id, 0))



func _until(cond: Callable) -> bool:
	var t := 0.0
	while t < WAIT_S:
		if cond.call():
			return true
		await process_frame
		t += root.get_process_delta_time()
	return false


## 点外壳里的控件：中心点经外壳 CanvasLayer 的变换（ViewFit.fit_shell 的整数倍修正）换到根画布坐标。
func _click(c: Control) -> void:
	if c == null:
		_ok(false, "要点的控件不存在")
		return
	var pos := c.get_global_transform_with_canvas() * (c.size * 0.5)
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = pos
		ev.global_position = pos
		root.push_input(ev, true)


func _key(code: Key, alt := false) -> void:
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.alt_pressed = alt
		ev.pressed = down
		root.push_input(ev)


func _ok(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails.append(msg)


func _eq(a, b, msg: String) -> void:
	_checks += 1
	if a != b:
		_fails.append("%s：期望 %s，实际 %s" % [msg, b, a])


func _cleanup() -> void:
	for f in [SETTINGS_PATH, LOG_PATH, DAILY_PATH, LEGACY_SAVE, LEGACY_PROFILE]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	for d in [SLOTS_ROOT, DAILY_ROOT]:
		SlotStore.remove_tree(d)


func _finish(t0: int) -> void:
	for f in _fails:
		printerr("FAIL ", f)
	print("smoke_shell：%d 项检查，%d 失败，%d ms" % [_checks, _fails.size(), Time.get_ticks_msec() - t0])
	paused = false
	_cleanup()
	quit(0 if _fails.is_empty() else 1)


func _on_timeout() -> void:
	printerr("smoke_shell：超时（%d 项检查，%d 失败）" % [_checks, _fails.size()])
	for f in _fails:
		printerr("FAIL ", f)
	quit(2)
