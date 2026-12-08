extends SceneTree
## 根场景（3D 办公室 + 2D 游戏）的自动走查 + 截图（验证用，不进正式流程）。
## 用法：tools\office.cmd --capture <目录>（= tools\godot.cmd --path . -s res://src/office/capture.gd -- --out=<目录>）
## 不捕获系统鼠标（GameRoot.capture_mouse = false），设置写到 user://settings_capture.cfg，不记试玩日志。
## 截图（窗口默认 1920×1080）：
##   title_1 / title_2_settings  标题界面（门口机位静景 + 菜单窗口）/ 标题上打开设置面板
##   pause_1       房间里按 Esc 的暂停菜单
##   room_*        房间模式：准星对着显示器 / 转开 / 老板说话 / 低清模式
##   aa_*          同一机位 MSAA 关 / 2× / FXAA，打印与 MSAA 关的差异像素数（判断 gl_compatibility 下是否生效）
##   seated_0*     坐下过渡：0 推进途中 / 0b 推到位、2D 层刚开始淡入（基本是拉平后的 3D 屏幕）/ 0c 淡入一半；
##                 并打印 0b 与坐下后（2D 层）在 seat_rect 内的平均色差，衡量「到位那一下」看不看得出切换
##   seated_*      坐下模式：开局界面 / 开局后的表格；native = 按物理像素渲染（1.6 倍），ss = 2 倍渲染缩 0.8；
##                 *_crop 是顶栏文字区域的 1:1 裁切，*_crop3x 是 nearest 放大 3 倍便于看像素
##   lowres_*      低清模式的房间与坐下
##   walk_1_door   起身走动：站在房间中间（桌子左边）看门
##   walk_2_cabinet 走到文件柜前对着它（文件柜是 M5 占位、默认不显示提示；截图时临时启用，预览提示样式）
##   walk_3_desk_from_door 站在门口看向自己的桌子
##   walk_4_bookcase_l / _r  站在房间中间偏左，朝左墙书柜偏 -25° / +25° 两个角度（书柜木框边缘闪烁的复现机位）；
##                 同时打印场景里每盏 Light3D（位置 / 能量 / 范围 / 阴影）与书柜各网格受哪些灯影响（_light_report）
##   walk_* 都在 WALK 姿态，顶灯 / 文件柜补光（WalkLights）已淡入；坐着的各张图不受影响
##   inspect_1_note  M5：对着桌上的老板便签按 E（镜头推近 + Win95 纸窗口）
##   safe_1 / safe_2_open  M5：保险柜密码盘 / 输对后门开、U 盘那张纸
##   wall_1_reports  M5：窗边软木板上的打印报表（截 2D 表格区贴图，3 张），报表 PNG 写到 user://reports_capture/
##   seated_4_busy / inbox_3_list / end_1_clear / end_2_hearing  商店用：满盘表格、来件列表、结算页（capture_shots.gd）
## 全程每秒打印一次 FPS。不读写存档 / 档案（Shell 的存档路径置空），首局引导关掉（不挡截图）。
## 语言：-- --lang en（或 --lang=en）启动后切英文，只存 EN_SHOTS 里的几张、改名为 en_*.png（其余机位照走不存）。
## 显示适配：-- --size=WxH（或 --size WxH）改窗口尺寸，只截 ratio_<比例>_title / _seated 两张就退出（capture_ratio.gd）。

const ROOT_SCENE := "res://src/office/game_root.tscn"
const SETTINGS := "user://settings_capture.cfg"
const TIMEOUT := 30.0
## 文字对比裁切区（基准坐标，2D 层左上角起）：标题栏 + 顶栏两行
const CROP := Rect2(0, 0, 420, 40)
const SEED := 2024
## 书柜复现机位：胶囊站位（房间中间偏左）与瞄准点（两个书柜正面之间），左右各偏 BOOKCASE_YAW。
const BOOKCASE_STAND := Vector3(-1.4, 0.0, -1.6)
const BOOKCASE_AIM := Vector3(-3.45, 0.95, -2.45)
const BOOKCASE_YAW := deg_to_rad(25.0)
const SHOTS := preload("res://src/office/capture_shots.gd")
const LightBudget := preload("res://src/office/light_budget.gd")
## 英文模式要存的截图：中文机位名 → 英文文件名（商店页用）。
const EN_SHOTS := {"title_1.png": "en_title_1.png", "walk_1_door.png": "en_walk_door.png",
	"safe_2_open.png": "en_safe_open.png", "seated_4_busy.png": "en_seated_sheet.png", "inbox_3_list.png": "en_inbox.png",
	"end_1_clear.png": "en_end_clear.png", "end_2_hearing.png": "en_end_hearing.png"}

var _out := ""
var _size := Vector2i(1920, 1080)
var _ratio_only := false
var _lang := ""
var _fps: Array[float] = []
var _gr: GameRoot


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i].begins_with("--out="):
			_out = args[i].substr(6)
		elif args[i].begins_with("--lang"):
			_lang = args[i].substr(7) if args[i].begins_with("--lang=") else (args[i + 1] if i + 1 < args.size() else "")
		elif args[i].begins_with("--size"):
			var v := args[i].substr(7) if args[i].begins_with("--size=") else (args[i + 1] if i + 1 < args.size() else "")
			var wh := v.split("x")
			if wh.size() == 2 and int(wh[0]) > 0 and int(wh[1]) > 0:
				_size = Vector2i(int(wh[0]), int(wh[1]))
				_ratio_only = true
	if _out == "":
		_out = OS.get_user_data_dir()
	DirAccess.make_dir_recursive_absolute(_out)
	if FileAccess.file_exists(SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	root.size = _size
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_size(_size)
	var inst := (load(ROOT_SCENE) as PackedScene).instantiate() as GameRoot
	inst.capture_mouse = false
	inst.get_node("Shell").save_path = ""      # 不读写存档 / 档案（不碰真实 user://slots）
	inst.get_node("Shell").profile_path = ""
	var main = inst.get_node(GameRoot.GAME_PATH)
	main.settings_path = SETTINGS
	main.playtest_log_path = ""
	root.add_child(inst)
	current_scene = inst
	_gr = inst
	_run.call_deferred()


func _run() -> void:
	_gr.game.settings.set_guide_done(true)
	if _lang != "":
		_gr.game.set_language(_lang)
	if _ratio_only:
		var cr := CaptureRatio.new(self, _gr)   # 显示适配的两张截图（capture_ratio.gd），跑完 quit
		await cr.run()
		return
	_sample_fps()
	await _wait(1.5)
	print("[capture] 窗口 %s，根视口倍数 %.2f，老板模型 %s" % [root.size,
		root.get_final_transform().get_scale().x, _gr.office.boss().model_path])
	var office := _gr.office
	await _shell_shots()
	await _shot("room_1_aim.png")
	office.look(Vector2(-180, 40))
	await _shot("room_2_look.png")
	office.look(Vector2(180, -40))
	await _aa_compare()
	print("[capture] 老板进门")
	office.trigger_boss()
	if not await _wait_until(func() -> bool: return office.line_index == 0):
		_fail("老板没走到桌边")
		return
	office.look(Vector2(-300, -60))   # 往左上看老板（rel.x 负 = 向左）
	await _wait(0.5)
	await _shot("room_3_boss.png")
	for i in 3:
		office.advance_dialog()
		await _wait(0.2)
	office.look(Vector2(300, 60))
	if not await _wait_until(func() -> bool: return not office.boss().visible):
		_fail("老板没走回门外")
		return
	if not await _walk_shots():
		return
	print("[capture] 坐下")
	_gr.sit_down()
	await _wait(0.6)
	await _shot("seated_0_pushin.png")
	if not await _wait_until(func() -> bool: return _gr.game_layer_visible()):
		_fail("推进没结束")
		return
	var flat := await _shot("seated_0b_flat.png")
	await _wait(GameRoot.FADE_TIME * 0.5)
	await _shot("seated_0c_fade.png")
	if not await _wait_until(func() -> bool: return _gr.mode == GameRoot.Mode.SEATED):
		_fail("没进入坐下模式")
		return
	await _wait(0.3)
	var seated := await _shot("seated_1_start_native.png")
	_report_handover(flat, seated)
	var main: GameController = _gr.game
	await _seated_pair("seated_2_sheet")
	main.select_hand(0)
	main.click_cell(0)
	await _wait(0.3)
	main.show_rules()
	await _wait(0.3)
	await _shot("seated_3_rules.png")
	main.modal_cancel()
	_gr.stand_up()
	if not await _wait_until(func() -> bool: return _gr.mode == GameRoot.Mode.ROOM):
		_fail("没回到房间")
		return
	await _wait(0.3)
	await _shot("room_4_back.png")
	main.set_lowres(true)
	await _wait(0.4)
	await _shot("lowres_room.png")
	_gr.sit_down()
	if not await _wait_until(func() -> bool: return _gr.mode == GameRoot.Mode.SEATED):
		_fail("低清模式没坐下")
		return
	await _wait(0.3)
	await _shot("lowres_seated.png")
	main.set_lowres(false)
	await _wait(0.3)
	await SHOTS.new(self, _gr).run()
	print("[capture] OK 流程跑通；FPS 采样 = ", _fps)
	if FileAccess.file_exists(SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	quit(0)


## 标题界面、标题上的设置面板；开局走到椅子；房间里暂停菜单。结束时在房间（继续后的状态）。
func _shell_shots() -> void:
	var sh := _gr.shell
	await _shot("title_1.png")
	sh.title_screen().button("settings").pressed.emit()
	await _wait(0.3)
	await _shot("title_2_settings.png")
	sh.settings_panel().close()
	print("[capture] 新游戏（种子 %d）→ 走到椅子" % SEED)
	sh.start_new_run(SEED, "standard")
	if not await _wait_until(func() -> bool: return _gr.mode == GameRoot.Mode.ROOM):
		_fail("没走到椅子")
		return
	await _wait(0.3)
	sh.pause()
	await _wait(0.3)
	await _shot("pause_1.png")
	sh.resume()
	await _wait(0.3)


## 起身 → 两个走动机位 → 走回椅子（DESK）。失败返回 false（已 quit）。
func _walk_shots() -> bool:
	var office := _gr.office
	var p := office.player()
	print("[capture] 起身走动")
	_gr.rise()
	if not await _wait_until(func() -> bool: return office.walking()):
		_fail("没起身")
		return false
	print("[capture] 走动补光 level = %.2f" % office.walk_lights().level)
	p.warp(Vector3(-1.3, 0.0, -1.0), 0.0)
	p.face(Vector3(-2.3, 1.1, -3.9))
	await _wait(0.4)
	await _shot("walk_1_door.png")
	await bookcase_shots()
	var cab := office.interactable("cabinet")
	cab.enabled = true
	p.warp(Vector3(2.05, 0.0, -2.68), 0.0)   # 同事桌挪开后（M4b）文件柜正面有站位
	p.face(Vector3(3.15, 0.75, -3.55))
	await _wait(0.4)
	print("[capture] 文件柜提示：", office.aim_prompt())
	await _shot("walk_2_cabinet.png")
	cab.enabled = false
	p.warp(Vector3(-2.2, 0.0, -2.75), 0.0)
	p.face(Vector3(0.0, 0.85, -0.4))
	await _wait(0.4)
	await _shot("walk_3_desk_from_door.png")
	if not await _clue_shots():
		return false
	_gr.return_to_desk()
	if not await _wait_until(func() -> bool: return office.at_desk()):
		_fail("没走回椅子")
		return false
	return true


## 书柜复现：同一站位朝书柜 -25° / +25° 各截一张（suffix 加在文件名后，A/B 对比用），并打印灯光统计。
func bookcase_shots(suffix := "") -> void:
	var p := _gr.office.player()
	var eye := BOOKCASE_STAND + Vector3(0.0, OfficePlayer.EYE, 0.0)
	var rot := OfficePlayer.look_rotation(eye, BOOKCASE_AIM)
	for side in [["l", -1.0], ["r", 1.0]]:
		p.warp(BOOKCASE_STAND, rot.y + BOOKCASE_YAW * float(side[1]), rot.x)
		await _wait(0.4)
		await _shot("walk_4_bookcase_%s%s.png" % [side[0], suffix])
	_light_report()


## 打印场景里全部 Light3D，以及名字含 bookcase 的家具网格各自被几盏灯的范围罩住
## （按 OmniLight 的包围立方体与网格 AABB 相交估算——引擎配对灯与物体用的就是 AABB，gl_compatibility 每个物体最多 8 盏）。
func _light_report() -> void:
	var world := _gr.office.world_viewport()
	var lights := LightBudget.lights_in(world)
	print("[capture] Light3D 共 %d 盏（显示中 %d）：" % [world.find_children("*", "Light3D", true, false).size(), lights.size()])
	for l in world.find_children("*", "Light3D", true, false):
		var o := l as OmniLight3D
		print("[capture]   %s/%s pos=%s energy=%.2f range=%.2f shadow=%s visible=%s" % [l.get_parent().name, l.name,
			(l as Node3D).global_position, (l as Light3D).light_energy, o.omni_range if o != null else -1.0,
			(l as Light3D).shadow_enabled, (l as Node3D).is_visible_in_tree()])
	for mi in LightBudget.meshes_in(world):
		if String(mi.get_parent().name + mi.name).to_lower().contains("book"):
			var hit := LightBudget.lights_touching(mi, lights)
			print("[capture]   书柜网格 %s/%s 受灯 %d 盏：%s" % [mi.get_parent().name, mi.name, hit.size(),
				", ".join(hit.map(func(l: Light3D) -> String: return "%s/%s" % [l.get_parent().name, l.name]))])
	var worst := LightBudget.worst(world)
	print("[capture]   受灯最多的网格：%s，%d 盏" % [worst[0], worst[1]])


## M5 线索：便签查看、保险柜、墙上报表。结束时世界状态清空、回到第 0 季、仍在 WALK。失败返回 false（已 quit）。
func _clue_shots() -> bool:
	var office := _gr.office
	var p := office.player()
	var cl := office.clues()
	cl.reports.dir = "user://reports_capture/"
	cl.set_cycle(4)   # 保险柜第 3 周期起才在、U 盘第 4 周期起（不读档案时是第 1 周期）
	office.set_season(5)
	for i in 3:
		await _gr.pin_sheet_report(i, [3500.0, 14300.0, 9870.0][i])
	p.warp(Vector3(0.1, 0.0, 0.5), 0.0)
	if not await _inspect(ClueProps.focus_of("desk_note"), "inspect_1_note.png"):
		return false
	office.safe_code = "1430"
	p.warp(Vector3(-1.3, 0.0, -2.75), 0.0)
	if not await _inspect(cl._room.safe.focus_point(), "safe_1.png", "1400"):
		return false
	cl.panel.dial().set_code("1430")
	cl.panel.dial().confirm()
	if not await _wait_until(func() -> bool: return cl.panel.visible):
		_fail("保险柜没打开")
		return false
	await _wait(0.2)
	await _shot("safe_2_open.png")
	cl.close()
	await _wait_until(func() -> bool: return not office.inspecting())
	p.warp(Vector3(-0.6, 0.0, -1.95), 0.0)
	p.face(Vector3(-0.95, 1.2, -3.84))
	await _wait(0.4)
	print("[capture] 报表提示：", office.aim_prompt())
	await _shot("wall_1_reports.png")
	cl.reset_world()
	cl.set_cycle(1)
	office.set_season(0)
	return true


## WALK：看向 focus、按交互（准星对着的交互区），等纸弹出后截图；dial 非空时先在密码盘上拨好数字。
func _inspect(focus: Vector3, file: String, dial := "") -> bool:
	var office := _gr.office
	office.player().face(focus)
	await _wait(0.3)
	if not office.interact_aim() or not await _wait_until(func() -> bool: return office.clues().panel.visible):
		_fail("查看没弹出纸窗口：" + file)
		return false
	if dial != "":
		office.clues().panel.dial().set_code(dial)
	await _wait(0.2)
	await _shot(file)
	if dial == "":
		office.clues().close()
		await _wait_until(func() -> bool: return not office.inspecting())
	return true


## 同一画面两种 2D 渲染方案各截一张 + 文字裁切。
func _seated_pair(prefix: String) -> void:
	for ss in [false, true]:
		_gr.set_supersample(ss)
		await _wait(0.3)
		var tag := "ss" if ss else "native"
		var img := await _shot("%s_%s.png" % [prefix, tag])
		_save_crop(img, "%s_%s" % [prefix, tag])
	_gr.set_supersample(false)


func _save_crop(img: Image, name: String) -> void:
	if _lang != "":
		return
	var k := root.get_final_transform().get_scale().x
	var r := _gr.screen_rect()
	var origin := root.get_final_transform() * r.position
	var px := Rect2i(Vector2i(origin + CROP.position * k * 0.8), Vector2i(CROP.size * k * 0.8))
	px = px.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var crop := img.get_region(px)
	crop.save_png(_out.path_join(name + "_crop.png"))
	var big := crop.duplicate() as Image
	big.resize(crop.get_width() * 3, crop.get_height() * 3, Image.INTERPOLATE_NEAREST)
	big.save_png(_out.path_join(name + "_crop3x.png"))


## 推到位时 3D 屏幕（拉平后）与 2D 层在 seat_rect 内的差异：平均每通道色差、平均亮度。差得越少，淡入越看不出来。
func _report_handover(a: Image, b: Image) -> void:
	var r := _gr.office.seat_rect()
	var px := Rect2i(Vector2i(root.get_final_transform() * r.position), Vector2i(r.size * root.get_final_transform().get_scale().x))
	px = px.intersection(Rect2i(Vector2i.ZERO, a.get_size()))
	var sum := 0.0
	var la := 0.0
	var lb := 0.0
	var n := 0
	for y in range(px.position.y, px.end.y, 2):
		for x in range(px.position.x, px.end.x, 2):
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			sum += (absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b)) / 3.0
			la += ca.get_luminance()
			lb += cb.get_luminance()
			n += 1
	n = maxi(n, 1)
	print("[capture] 交接对比（seat_rect %s）：平均色差 %.1f/255，亮度 3D 拉平 %.3f → 2D 层 %.3f" % [px,
		sum / n * 255.0, la / n, lb / n])


## MSAA / FXAA 是否生效：同一机位三张图，数与「全关」不同的像素。
func _aa_compare() -> void:
	var w := _gr.office.world_viewport()
	var shots := {}
	for cfg in [["off", Viewport.MSAA_DISABLED, Viewport.SCREEN_SPACE_AA_DISABLED],
			["msaa2", Viewport.MSAA_2X, Viewport.SCREEN_SPACE_AA_DISABLED],
			["fxaa", Viewport.MSAA_DISABLED, Viewport.SCREEN_SPACE_AA_FXAA]]:
		w.msaa_3d = cfg[1]
		w.screen_space_aa = cfg[2]
		await _wait(0.3)
		shots[cfg[0]] = await _shot("aa_%s.png" % cfg[0], true)
	w.msaa_3d = Viewport.MSAA_2X
	w.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	for n in ["msaa2", "fxaa"]:
		print("[capture] AA %s 与全关不同的像素：%d" % [n, _diff(shots["off"], shots[n])])


## World SubViewport 的原始画面（不经后处理与颗粒，避免颗粒噪声干扰比较）。
func _world_image() -> Image:
	return _gr.office.world_viewport().get_texture().get_image()


static func _diff(a: Image, b: Image) -> int:
	if a.get_size() != b.get_size():
		return -1
	var n := 0
	for y in a.get_height():
		for x in a.get_width():
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			if absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b) > 0.02:
				n += 1
	return n


func _sample_fps() -> void:
	while true:
		await create_timer(1.0).timeout
		var f := Engine.get_frames_per_second()
		_fps.append(f)
		print("[capture] fps=", f)


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _wait_until(cond: Callable) -> bool:
	var t := 0.0
	while t < TIMEOUT:
		if cond.call():
			return true
		await process_frame
		t += root.get_process_delta_time()
	return false


func _shot(file: String, world_only := false) -> Image:
	await RenderingServer.frame_post_draw
	var img := _world_image() if world_only else root.get_texture().get_image()
	if _lang != "":
		file = EN_SHOTS.get(file, ("en_" + file) if _ratio_only else "")   # 显示适配模式两张都存
		if file == "":
			return img
	var path := _out.path_join(file)
	var err := img.save_png(path)
	print("[capture] 截图 %s %s -> %s (%s)" % [file, img.get_size(), path, error_string(err)])
	return img


func _fail(msg: String) -> void:
	push_error("[capture] 失败：" + msg)
	quit(1)
