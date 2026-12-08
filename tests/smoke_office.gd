extends SceneTree
## 根场景（3D 办公室 + 2D 游戏）无头冒烟：tools\godot.cmd --headless --path <repo> -s res://tests/smoke_office.gd
## 加载 game_root.tscn（把 2D 主界面的设置 / 日志路径改到测试文件，不碰真实数据），启动在标题（外壳的事，
## 细节见 smoke_shell.gd），经 Shell.start_new_run 开局走到椅子，然后：
##   房间模式、鼠标捕获（看 GameRoot.mouse_captured；无头下 Input.mouse_mode 设不进去）、2D 层隐藏且不收输入、
##   显示器屏幕面亮着；房间模式下按回车 / 点击都进不了 2D 游戏；
##   低清模式开关 → 3D SubViewport 高 270 / 540（宽高比同画布）、MSAA、过滤方式、设置文件；
##   Esc = 外壳暂停（释放鼠标、树暂停），暂停中 E 不坐下，再按 Esc 继续（重新捕获）；
##   2D SubViewport 尺寸与模式无关（= GameRoot.feed_size()），坐下 / 起身过渡全程不变（改尺寸会让显示器画面跳一帧）；
##   E → 过渡 → 坐下：推进全程 3D 屏幕亮着、flatten 单调 0 → 1，2D 层任何时刻都摆在 seat_rect（只淡入、不缩放），
##   坐下后 2D 层可见、鼠标可见、3D 屏幕熄灭、flatten = 1、坐下机位下屏幕面投影与 2D 矩形对齐（≤ 3%）、按 B 老板不进门；
##   起身：STANDING 第一帧 3D 屏幕就亮回，回房间后 flatten = 0；
##   鼠标点手牌真的选中（点击经 SubViewportContainer 转发进 2D）；
##   选中手牌时 Esc 交给游戏（取消选中）、规则弹窗开着时 Esc 关弹窗，都不起身；Tab 起身；
##   起身后牌局还在（同一个 RunState、重算次数 / 季不变）、回车不进游戏；再坐下牌局还在；
##   标题栏「起身」按钮起身；supersample 开关切 2D 渲染尺寸。
## M3 走动（smoke_office_walk.gd，单文件 ≤ 400 行所以拆出去）：ARRIVING 中 Tab 无效、到位是 DESK；DESK Tab → WALK（眼高 1.6、转头不限幅、俯仰 ±80°）；
##   老板在 WALK 时进门：站位距玩家 1.5~2.5 m 且面向玩家（< 10°），玩家走开 > 4 m 老板只转身不追，E 推进台词；
##   向前走 2 秒被桌子挡住；向门口走被挡且准星提示「下班再说」、按 E 无事；WALK 时 Tab 无动作；
##   暂停期间按住前进不动、继续后鼠标重新捕获；对着椅子 E → 0.6 s 后 DESK 且相机 ≈ HOME_POS（1e-3）；
##   从桌子背后对着显示器 E 也能绕回椅子。之后接原有的 DESK → E → SEATED 链路。
## M4b 声音 / 照明 / 文案（smoke_office_audio.gd）：bus、开场环境音与音乐、开关门 / 椅子 / 脚步声计数、顶灯只在 WALK 亮、
##   暂停压低音乐且按钮音能播、连按不耗尽、静音 bus、缺文件、滴答音高、sfx 信号接线、切语言后 3D 提示刷新。
## 显示适配（smoke_office_ratio.gd）：坐着时 16:9 / 16:10 / 21:9 / 5:4 窗口下 3D 铺满、World 比例、seat_rect 16:9 与投影对齐。
## M5 线索（smoke_office_clues.gd）：clues.json / 季可见性 / INSPECT（不稳态、Esc 只关纸、暂停延后）/ 证据 / 保险柜 /
##   墙上报表 / world_state 往返 / 查看中老板进门 / 灯盘发光。
## 退出码：0 通过；1 有断言失败；2 超时。

const ROOT_SCENE := "res://src/office/game_root.tscn"
const WalkSmoke := preload("res://tests/smoke_office_walk.gd")
const AudioSmoke := preload("res://tests/smoke_office_audio.gd")
const ClueSmoke := preload("res://tests/smoke_office_clues.gd")
const RatioSmoke := preload("res://tests/smoke_office_ratio.gd")
const SETTINGS_PATH := "user://settings_smoke_office.cfg"
const LOG_PATH := "user://playtest_smoke_office.csv"
const TIMEOUT_S := 150.0
const WAIT_S := 5.0
const ALIGN_TOL := 0.03
const SEED := 2024

var _fails := PackedStringArray()
var _checks := 0


func _initialize() -> void:
	create_timer(TIMEOUT_S).timeout.connect(_on_timeout)
	_run()


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	for f in [SETTINGS_PATH, LOG_PATH]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	var packed := load(ROOT_SCENE) as PackedScene
	_ok(packed != null, "加载 game_root.tscn")
	if packed == null:
		_finish(t0)
		return
	var gr = packed.instantiate()
	_ok(gr is GameRoot, "根节点是 GameRoot")
	var main = gr.get_node(GameRoot.GAME_PATH)
	_ok(main is GameController, "2D 主界面实例在 GameLayer/Screen/GameViewport/Main")
	if not (gr is GameRoot and main is GameController):
		_finish(t0)
		return
	main.settings_path = SETTINGS_PATH
	main.playtest_log_path = LOG_PATH
	main.banner_seconds = 0.0
	main.year_banner_seconds = 0.0
	main.audit_banner_seconds = 0.0
	main.toast_seconds = 0.0
	gr.get_node("Shell").save_path = ""      # M2：不读不写存档 / 元进度（不碰真实 user://save.json）
	gr.get_node("Shell").profile_path = ""
	root.add_child(gr)
	await process_frame
	await process_frame
	var office: OfficeView = gr.office
	var vp: SubViewport = gr.game_viewport()

	# ---- 启动在标题；开局 → 走到椅子 → 房间模式 ----
	_eq(gr.mode, GameRoot.Mode.TITLE, "启动在标题机位")
	_eq(main.modal().tag(), "", "嵌在根场景时不自动弹 2D 开局界面")
	gr.shell.start_new_run(SEED, "standard")
	_eq(gr.mode, GameRoot.Mode.ARRIVING, "开局先走向椅子（ARRIVING）")
	_key(KEY_TAB)
	await process_frame
	_eq(gr.mode, GameRoot.Mode.ARRIVING, "ARRIVING 中按 Tab 无效")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "开局后走到椅子进房间模式")
	_ok(main.state != null and main.state.seed == SEED, "开局成功（种子 %d）" % SEED)
	_eq(gr.stance(), OfficePlayer.Stance.DESK, "到位后是 DESK 姿态")
	if main.state == null:
		_finish(t0)
		return
	var s0: RunState = main.state
	_eq(gr.mode, GameRoot.Mode.ROOM, "房间模式")
	_ok(gr.mouse_captured, "房间模式鼠标捕获")
	_ok(not gr.game_layer_visible(), "房间模式 2D 层隐藏")
	_ok(vp.gui_disable_input, "房间模式 2D 不收输入")
	_ok(office.screen_lit(), "房间模式显示器屏幕面亮着")
	var feed: Vector2i = gr.feed_size()
	_eq(vp.size, feed, "房间模式屏幕贴图 = 坐下尺寸（feed_size）")
	_ok(office.screen_flatten() < 1e-4, "房间模式屏幕不拉平（flatten = 0）")
	_room_feed_checks(vp, "初始")
	_ok(main.stand_button() != null and main.stand_button().visible, "嵌入根场景时显示「起身」按钮")
	_eq(office.boss().state, OfficeBoss.State.OUTSIDE, "老板一开始在门外")
	_ok(office.boss().model_path != "", "老板模型已加载：" + office.boss().model_path)
	_key(KEY_ENTER)
	await process_frame
	_eq(main.state.recalcs_used, 0, "房间模式按回车进不了 2D（不重算）")
	office.look(Vector2(-2000, 0))
	_ok(not office.aim_on_monitor(), "转头离开显示器")
	_ok(absf(office.look_angles().x - OfficeView.MAX_YAW) < 1e-4, "yaw 夹紧在 +35°")
	_click_at(Vector2(480, 270))
	await process_frame
	_eq(gr.mode, GameRoot.Mode.ROOM, "准星不对显示器时左键不坐下")
	office.look(Vector2(OfficeView.MAX_YAW / office.sensitivity, 0))
	_ok(absf(office.look_angles().x) < 1e-3, "转回正前方")
	_ok(office.aim_on_monitor(), "正前方准星对着显示器")

	# ---- 低清模式 ----
	var w: SubViewport = office.world_viewport()
	var cv := ViewFit.physical_size(root)
	var high := ViewFit.world_size(cv, OfficeView.HIGH_HEIGHT)
	_eq(w.size, high, "默认 3D 内部分辨率：高约 540、比例同窗口 %s" % cv)
	_eq(w.msaa_3d, Viewport.MSAA_2X, "默认 MSAA 2×")
	main.set_lowres(true)
	_eq(w.size, ViewFit.world_size(cv, OfficeView.LOW_HEIGHT), "低清模式：高约 270、比例同窗口")
	_eq(w.msaa_3d, Viewport.MSAA_DISABLED, "低清模式关 MSAA")
	_ok(office.lowres, "低清模式标记")
	var cf := ConfigFile.new()
	_eq(cf.load(SETTINGS_PATH), OK, "设置写到 " + SETTINGS_PATH)
	_eq(cf.get_value(UISettings.SEC_DISPLAY, UISettings.KEY_LOWRES, false), true, "文件里 lowres = true")
	main.set_lowres(false)
	_eq(w.size, high, "关低清回默认分辨率")

	# ---- 房间模式 Esc = 外壳暂停 ----
	_key(KEY_ESCAPE)
	await process_frame
	_ok(paused and gr.shell.state == Shell.AppState.PAUSED and not gr.mouse_captured, "Esc：暂停（树暂停）并释放鼠标")
	_key(KEY_E)
	await process_frame
	_eq(gr.mode, GameRoot.Mode.ROOM, "暂停时按 E 不坐下")
	_key(KEY_ESCAPE)
	await process_frame
	_ok(not paused and gr.mouse_captured, "再按 Esc 继续、重新捕获")
	_eq(gr.mode, GameRoot.Mode.ROOM, "继续后仍在房间")

	# ---- M3：起身走动、碰撞、交互、老板朝向 ----
	var walk = WalkSmoke.new(self)   # 留引用：RefCounted 在 await 期间要活着
	await walk.run(gr, office)
	_ok(office.at_desk(), "走动检查结束回到 DESK")
	var snd = AudioSmoke.new(self)
	await snd.run(gr, office)
	_ok(office.at_desk() and gr.mode == GameRoot.Mode.ROOM, "声音检查结束仍在 ROOM / DESK")
	var clue = ClueSmoke.new(self)
	await clue.run(gr, office)
	_ok(office.at_desk() and gr.mode == GameRoot.Mode.ROOM and not paused, "线索检查结束仍在 ROOM / DESK")

	# ---- E 坐下 ----
	_key(KEY_E)
	await process_frame
	_eq(gr.mode, GameRoot.Mode.SITTING, "按 E 进入坐下过渡")
	_ok(not gr.mouse_captured, "坐下时释放鼠标")
	var sit := {"size": true, "lit": true, "rect": true, "mono": true, "frames": 0, "flat": 0.0}
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.SEATED,
		func() -> void: _probe_sitting(gr, office, vp, feed, sit)), "过渡结束进入坐下模式")
	_ok(sit["frames"] > 5, "坐下过渡跨了多帧（%d）" % sit["frames"])
	_ok(sit["size"], "坐下过渡全程 2D SubViewport 尺寸不变")
	_ok(sit["lit"], "SITTING 期间 3D 屏幕一直亮着")
	_ok(sit["rect"], "SITTING 期间 2D 层一直摆在 seat_rect（不从中心放大）")
	_ok(sit["mono"], "推进中 flatten 单调不减")
	_eq(vp.size, feed, "坐下后 2D SubViewport 尺寸仍是 feed_size")
	_ok(gr.game_layer_visible(), "坐下后 2D 层可见")
	_ok(not vp.gui_disable_input, "坐下后 2D 收输入")
	_ok(not office.screen_lit(), "坐下后 3D 屏幕熄灭（不双重显示）")
	_ok(absf(office.screen_flatten() - 1.0) < 1e-4, "坐下后屏幕完全拉平（flatten = 1）")
	_check_alignment(gr, office, vp)
	_key(KEY_B)
	await process_frame
	_eq(office.boss().state, OfficeBoss.State.OUTSIDE, "坐下时按 B 老板不进门")
	_eq(office.boss().process_mode, Node.PROCESS_MODE_INHERIT, "坐下时老板不暂停（节点台词坐着也进门，2026-10-17）")

	# ---- 鼠标点手牌（点击经容器转发进 2D） ----
	_click_game(gr, main.card_view(0))
	await process_frame
	_eq(main.selected, 0, "鼠标点第 0 张手牌经容器转发进 2D：选中")

	# ---- Esc：游戏用得上时交给游戏 ----
	_key(KEY_ESCAPE)
	await process_frame
	await process_frame
	_eq(main.selected, -1, "选中手牌时 Esc 交给游戏（取消选中）")
	_eq(gr.mode, GameRoot.Mode.SEATED, "……不起身")
	main.show_rules()
	_eq(main.modal().tag(), "rules", "打开规则弹窗")
	_key(KEY_ESCAPE)
	await process_frame
	await process_frame
	_ok(not main.modal().is_open(), "规则弹窗开着时 Esc 关弹窗")
	_eq(gr.mode, GameRoot.Mode.SEATED, "……不起身")

	# ---- Tab 起身，牌局保留 ----
	var recalcs := s0.recalcs_used
	var season := s0.season_idx
	_key(KEY_TAB)
	await process_frame
	await process_frame
	_eq(gr.mode, GameRoot.Mode.STANDING, "Tab 起身")
	_ok(office.screen_lit(), "STANDING 一开始 3D 屏幕就亮回")
	var stand := {"size": true, "lit": true, "rect": true, "frames": 0}
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM,
		func() -> void: _probe_standing(gr, office, vp, feed, stand)), "起身过渡结束回房间")
	_ok(stand["size"], "起身过渡全程 2D SubViewport 尺寸不变")
	_ok(stand["lit"], "STANDING 期间 3D 屏幕一直亮着")
	_ok(stand["rect"], "STANDING 期间 2D 层一直摆在 seat_rect")
	_ok(gr.mouse_captured, "回房间重新捕获鼠标")
	_ok(not gr.game_layer_visible(), "回房间 2D 层隐藏")
	_ok(vp.gui_disable_input, "回房间 2D 不收输入")
	_ok(office.screen_lit(), "回房间 3D 屏幕亮回")
	_ok(office.screen_flatten() < 1e-4, "回房间屏幕弧度恢复（flatten = 0）")
	_eq(vp.size, feed, "回房间屏幕贴图尺寸不变")
	_room_feed_checks(vp, "起身后")
	_key(KEY_ENTER)
	await process_frame
	_eq(main.state.recalcs_used, recalcs, "房间模式回车不触发重算")
	_ok(main.state == s0, "起身后还是同一局")

	# ---- 再坐下：牌局还在 ----
	gr.sit_down()
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.SEATED), "再次坐下")
	_ok(main.state == s0, "再坐下还是同一局（RunState 同一个对象）")
	_eq(main.state.recalcs_used, recalcs, "重算次数不变")
	_eq(main.state.season_idx, season, "季不变")
	var ratio = RatioSmoke.new(self)   # 显示适配：四种窗口比例下坐着检查（结束时恢复窗口尺寸）
	await ratio.run(gr, office)

	# ---- supersample 方案 ----
	var k := float(vp.size.x) / office.seat_rect().size.x
	gr.set_supersample(true)
	_eq(vp.size, Vector2i(GameRoot.BASE * ceilf(OfficeView.SEAT_FILL * k)), "supersample：整数倍渲染")
	_ok(_rect_close(gr.screen_rect(), office.seat_rect(), 0.5), "supersample：显示矩形仍是 seat_rect")
	gr.set_supersample(false)
	_eq(vp.size, Vector2i((office.seat_rect().size * k).round()), "默认：按物理像素渲染")

	# ---- 标题栏「起身」按钮 ----
	_click_game(gr, main.stand_button())
	await process_frame
	await process_frame
	_eq(gr.mode, GameRoot.Mode.STANDING, "点标题栏「起身」起身")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "回到房间")
	_ok(main.state == s0, "牌局仍保留")
	_finish(t0)


## 坐下机位下 3D 屏幕面的投影矩形与 2D 矩形对齐（各边误差 ≤ 矩形尺寸的 ALIGN_TOL）。
func _check_alignment(gr, office: OfficeView, vp: SubViewport) -> void:
	var want := office.seat_rect()
	var got := office.projected_screen_rect()
	var ex := maxf(absf(got.position.x - want.position.x), absf(got.end.x - want.end.x)) / want.size.x
	var ey := maxf(absf(got.position.y - want.position.y), absf(got.end.y - want.end.y)) / want.size.y
	var msg := "3D 屏幕面投影与 2D 矩形对齐（误差 x %.2f%% y %.2f%%，投影 %s，2D %s）" % [ex * 100, ey * 100, got, want]
	print("smoke_office：", msg, "；2D 渲染 ", vp.size)
	_ok(ex <= ALIGN_TOL and ey <= ALIGN_TOL, msg)
	_ok(_rect_close(gr.screen_rect(), want, 0.5), "2D 层到位后正好是 seat_rect")
	var k := float(vp.size.x) / want.size.x
	_ok(is_equal_approx(k, roundf(k * 10.0) / 10.0), "2D 渲染尺寸 = seat_rect × 根视口倍数（%.2f）" % k)


## 坐下过渡每帧：SubViewport 尺寸不变、3D 屏幕亮着、2D 层在 seat_rect、flatten 单调不减。
func _probe_sitting(gr, office: OfficeView, vp: SubViewport, feed: Vector2i, st: Dictionary) -> void:
	if gr.mode != GameRoot.Mode.SITTING:
		return
	st["frames"] += 1
	st["size"] = st["size"] and vp.size == feed
	st["lit"] = st["lit"] and office.screen_lit()
	st["rect"] = st["rect"] and _rect_close(gr.screen_rect(), office.seat_rect(), 0.5)
	var f := office.screen_flatten()
	st["mono"] = st["mono"] and f >= float(st["flat"]) - 1e-5
	st["flat"] = f


## 起身过渡每帧：SubViewport 尺寸不变、3D 屏幕亮着、2D 层在 seat_rect。
func _probe_standing(gr, office: OfficeView, vp: SubViewport, feed: Vector2i, st: Dictionary) -> void:
	if gr.mode != GameRoot.Mode.STANDING:
		return
	st["frames"] += 1
	st["size"] = st["size"] and vp.size == feed
	st["lit"] = st["lit"] and office.screen_lit()
	st["rect"] = st["rect"] and _rect_close(gr.screen_rect(), office.seat_rect(), 0.5)


## 房间模式下 2D 游戏贴在 3D 显示器上：SubViewport 必须一直在更新（容器被隐藏时 Godot 会把它关掉 → 屏幕全黑），
## 容器透明且不接鼠标（否则房间模式的点击被它吃掉）。
func _room_feed_checks(vp: SubViewport, when: String) -> void:
	_eq(vp.render_target_update_mode, SubViewport.UPDATE_ALWAYS, when + "：2D SubViewport 一直更新（显示器不黑屏）")
	var screen: Control = vp.get_parent()
	_ok(screen.is_visible_in_tree(), when + "：2D 容器在树里可见（只是透明）")
	_eq(screen.mouse_filter, Control.MOUSE_FILTER_IGNORE, when + "：2D 容器不接鼠标")
	_ok(screen.modulate.a < 0.01, when + "：2D 容器透明")


static func _rect_close(a: Rect2, b: Rect2, tol: float) -> bool:
	return a.position.distance_to(b.position) <= tol and a.size.distance_to(b.size) <= tol


## 等 cond 成立（最多 WAIT_S 秒）；each 有效时每帧先调一次（用来逐帧检查过渡中的状态）。
func _until(cond: Callable, each := Callable(), limit := WAIT_S) -> bool:
	var t := 0.0
	while t < limit:
		if each.is_valid():
			each.call()
		if cond.call():
			return true
		await process_frame
		t += root.get_process_delta_time()
	return false


## 点 2D 游戏里的控件：控件在 960×540 游戏坐标里的中心 → SubViewport 像素 → 容器 → 根画布坐标，再从根视口推进去。
func _click_game(gr, c: Control) -> void:
	var vp: SubViewport = gr.game_viewport()
	var p := c.get_global_rect().get_center() * Vector2(vp.size) / GameRoot.BASE
	var screen: Control = vp.get_parent()
	_click_at(screen.get_global_transform_with_canvas() * p)


func _click_at(pos: Vector2) -> void:
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = pos
		ev.global_position = pos
		root.push_input(ev, true)


func _key(code: Key) -> void:
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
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


func _finish(t0: int) -> void:
	for f in _fails:
		printerr("FAIL ", f)
	print("smoke_office：%d 项检查，%d 失败，%d ms" % [_checks, _fails.size(), Time.get_ticks_msec() - t0])
	for f in [SETTINGS_PATH, LOG_PATH]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	quit(0 if _fails.is_empty() else 1)


func _on_timeout() -> void:
	printerr("smoke_office：超时（%d 项检查，%d 失败）" % [_checks, _fails.size()])
	for f in _fails:
		printerr("FAIL ", f)
	quit(2)
