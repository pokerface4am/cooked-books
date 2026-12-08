extends SceneTree
## 宣传片导演脚本：按时间轴把游戏真实地演一遍，用 Godot Movie Maker 逐帧录下来（画面 + 声音）。
##
## 用法（不能 headless；输出 PNG 序列 + 同名 WAV）：
##   godot --path . -s res://tools/trailer/trailer.gd --write-movie <绝对路径>/f.png --fixed-fps 30 \
##         --resolution 1920x1080 -- --lang=zh
## 然后 python tools/trailer/cut.py 删掉幕布帧并剪好音频，再用 Blender 合成 mp4（见 tools/trailer/README.md）。
##
## 画面里的数值都是游戏逻辑真实算出来的：选局用 seed_search.gd（种子 488，贪心 bot 先打 14 个出牌回合），
## 展示回合的放牌就是贪心 bot 那一步的决定；假账牌和格子也是 seed_search 选出的那一张。
## 光标和拖动中的牌影是本脚本画的（Movie Maker 录不到系统鼠标），牌落格、重算、嫌疑、台词都走游戏自己的接口。
## 准备和切场时全屏铺品红幕布，cut.py 按「整帧品红」删帧，所以切场是硬切。

const ROOT_SCENE := "res://src/office/game_root.tscn"
const SETTINGS := "user://settings_trailer.cfg"
const Search := preload("res://tools/trailer/seed_search.gd")
## 选局（seed_search.gd 的输出；命令行 --seed= --turns= --fake= --cell= 可覆盖）
var SEED := 488
var TURNS := 14
var FAKE_ID := "inflate"
var FAKE_CELL := 6
const SAFE_STAND := Vector3(-1.3, 0.0, -2.75)
const DOOR_LOOK := Vector3(-2.3, 1.45, -3.85)
const REPORT_STAND := Vector3(-0.6, 0.0, -1.95)   ## 墙上报表前（窗边软木板）
const REPORT_LOOK := Vector3(-0.95, 1.2, -3.84)
const BACK_STAND := Vector3(-0.35, 0.0, -1.25)   ## 开完保险柜退回桌边，离门远一点看老板进来
const FPS := 30.0
const CURTAIN := Color(1.0, 0.0, 1.0)
const BASE := Vector2(960.0, 540.0)
const FONT_PATH := "res://fonts/fusion-pixel-12px-monospaced-zh_hans.ttf"
const OVERLAY_LAYER := 120

const TEXT := {
	"zh": {"title": "表格做账", "subtitle": "在电子表格里做假账的肉鸽卡牌",
		"chain": "公式牌串成引用链，按回车重算", "fake": "做假账分数更高，嫌疑也更高",
		"room": "季与季之间，办公室里藏着线索", "end": "两年八季，把账做平，别被审计查出来",
		"card_title": "表格做账", "card_free": "免费 · 浏览器里就能玩",
		"card_url": "pokerface4am.github.io/cooked-books", "card_more": "也有 Windows 版 · 开源",
		"tick": "本次利润 %s · 季利润 %s / 目标 %s",
		"card": "假账牌「%s」：按回车后嫌疑将到 %d / %d",
		"tick_fake": "本次利润 %s（老实打是 %s）· 嫌疑 %d → %d",
		"auditor": "审计员：%s",
		"report": "墙上的上季报表：利润 %s",
		"code": "保险柜密码 = 上季利润的前四位：%s",
		"speaker": "%s：%s",
		"bust": "嫌疑 %d，审计季的线降到 %d：%s",
		"ending": "这一局的结局：%s"},
	"en": {"title": "Cooked Books", "subtitle": "A roguelike deckbuilder about cooking the books",
		"chain": "Chain formula cards. Press Enter to recalc.",
		"fake": "Fake entries pay more. And raise suspicion.", "room": "Between quarters, the office hides clues.",
		"end": "Two years, eight quarters. Don't get caught.",
		"card_title": "Cooked Books", "card_free": "Free · plays in your browser",
		"card_url": "pokerface4am.github.io/cooked-books", "card_more": "Windows build too · open source",
		"tick": "This recalc: %s · Quarter: %s / %s",
		"card": "\"%s\" (fake): suspicion → %d / %d",
		"tick_fake": "%s (honest play: %s) · Suspicion %d → %d",
		"auditor": "Auditor: %s",
		"report": "Last quarter's report on the wall: %s",
		"code": "Safe code = last quarter's profit: %s",
		"speaker": "%s: %s",
		"bust": "Suspicion %d, audit limit %d: %s",
		"ending": "This run ended in: %s"},
}

var _lang := "zh"
var _gr: GameRoot
var _main: GameController
var _font: Font
var _ui: Control            # 覆盖层根（铺满画布）
var _curtain: ColorRect
var _cursor: FakeCursor
var _ghost: TextureRect
var _caption: PanelContainer
var _caption_label: Label
var _callout: PanelContainer      ## 画面底部的大字提示（游戏里的真实数字，手机上也看得清）
var _callout_label: Label
var _title: Label
var _card: Control
var _bot: BotGreedy
## 横幅（审计员「来件」）：none = 一出现就跳过（不挡拖牌的画面）；susp = 只留嫌疑台词；all = 都留。
var _banner_mode := "none"
var _susp_texts := PackedStringArray()
## 老板自动进门倒计时冻结（否则坐着时他会自己进门、起身后接着说话，挡住保险柜交互）；房间那段手动叫他进门。
var _hold_boss := true
## 窗口被最小化时引擎不画新帧，Movie Maker 会一直重复写上一帧：每帧检查并恢复窗口，记下没画出来的帧数。
var _last_drawn := -1
var _last_profit := 0.0          ## 上一季利润（墙上报表 / 保险柜密码）
var _scr_pos0 := Vector2.ZERO     ## 2D 层原来的位置 / 缩放（推近后还原）
var _scr_scale0 := Vector2.ONE
var _hide_room_ui := false        ## 3D 段隐藏操作提示、准星、游戏自己的老板字幕（台词改用底部大字）
var _last_frame := -1
var _stalls := 0


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--lang="):
			_lang = a.substr(7)
		elif a.begins_with("--seed="):
			SEED = int(a.substr(7))
		elif a.begins_with("--turns="):
			TURNS = int(a.substr(8))
		elif a.begins_with("--fake="):
			FAKE_ID = a.substr(7)
		elif a.begins_with("--cell="):
			FAKE_CELL = int(a.substr(7))
	if not TEXT.has(_lang):
		_lang = "zh"
	seed(1)   # 音效变体 / 音高抖动用引擎随机数：固定下来，重录结果一致
	if FileAccess.file_exists(SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	root.size = Vector2i(1920, 1080)
	var inst := (load(ROOT_SCENE) as PackedScene).instantiate() as GameRoot
	inst.capture_mouse = false
	inst.get_node("Shell").save_path = ""
	inst.get_node("Shell").profile_path = ""
	inst.get_node("Shell").pause_on_focus_loss = false   # 命令行启动的窗口没有焦点，不能让它自动暂停
	var main = inst.get_node(GameRoot.GAME_PATH)
	main.settings_path = SETTINGS
	main.playtest_log_path = ""
	root.add_child(inst)
	current_scene = inst
	_gr = inst
	_build_overlay()
	_run.call_deferred()


# ======================== 时间轴 ========================

func _run() -> void:
	_main = _gr.game
	_main.settings.set_guide_done(true)
	_main.set_language(_lang)
	_load_susp_texts()
	# 录制时主音量放到 50（重算滴答连响时不顶满），cut.py 再把峰值统一拉到 -1 dBFS
	_main.settings.volume_master = 50
	SystemSettings.apply_master_volume(50)
	_gr.shell.title_screen().visible = false   # 开场只要门口机位的房间，不要菜单窗口
	await _sec(1.0)                            # 幕布后等场景、字体、着色器都就绪
	await _seg_arrive()
	await _seg_showcase()
	await _seg_fake()
	await _seg_room()
	await _seg_end()
	await _seg_card()
	if FileAccess.file_exists(SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
	print("[trailer] done, %d frames drawn, %d stalled" % [Engine.get_frames_drawn(), _stalls])
	if _stalls > 0:
		push_error("[trailer] 有 %d 帧没画出来（窗口被最小化或挡住？），这次录制不能用，请重录" % _stalls)
		quit(3)
		return
	quit(0)


## 门口机位 → 片名（第 0 帧就完整显示）→ 镜头推到椅子 → 坐下，表格出现。
func _seg_arrive() -> void:
	_title.modulate.a = 1.0
	_curtain.visible = false
	await _sec(1.6)
	_fade(_title, 0.0, 0.35)
	_gr.shell.start_new_run(SEED, "standard")
	await _until(func() -> bool: return _gr.mode == GameRoot.Mode.ROOM, 4.0)
	await _sec(0.2)
	_gr.sit_down()
	await _until(func() -> bool: return _gr.mode == GameRoot.Mode.SEATED, 4.0)
	await _sec(0.3)


## 硬切到展示回合：贪心 bot 先打 TURNS 个出牌回合；这一回合照 bot 的决定放牌、重算（重算时推近表格）。
func _seg_showcase() -> void:
	_curtain.visible = true
	await _sec(0.1)
	var s: RunState = _main.state
	_bot = BotGreedy.new()
	_bot.begin_run(s)
	var turns := 0
	var profits := {}   # 季号 → 那一季结束时的季利润（墙上报表 / 保险柜密码用）
	while turns < TURNS:
		if s.phase == RunState.Phase.SHOP:
			profits[s.season_idx] = s.season_profit
			s = Search._shop(s, _bot)
		else:
			s = Search._play(s, _bot.decide_turn(s))
			turns += 1
		assert(s != null and s.phase != RunState.Phase.END, "trailer：快进途中这一局结束了")
	_main._run.show_state(s)
	var cl := _gr.office.clues()
	cl.set_cycle(4)                       # 保险柜第 3 周期起才在房间里
	_gr.office.set_season(s.season_idx)
	var past: Array = profits.keys()
	past.sort()
	for q in past.slice(maxi(0, past.size() - 3)):   # 墙上钉最近三季的报表（游戏里每季结束时也是这样钉的）
		await _gr.pin_sheet_report(int(q), float(profits[q]))
	if not past.is_empty():
		_last_profit = float(profits[past.back()])
		_gr.office.safe_code = ClueBook.safe_code_for(_last_profit)
	print("[trailer] 各季利润 %s，保险柜密码 %s" % [profits, _gr.office.safe_code])
	await _quiet()
	_scr_pos0 = _gr._screen.position
	_scr_scale0 = _gr._screen.scale
	print("[trailer] 展示回合：%s 第 %d 回合，表上 %d 张，季利润 %s / %d，嫌疑 %d / %d" % [
		Run.season_name(s, "zh"), s.turn, Search._filled(s), s.season_profit, Run.quota(s), s.suspicion, Run.threshold(s)])
	var plan: Array = _bot.decide_turn(_main.state)
	_cursor.position = _to_root(Vector2(480, 470))
	_cursor.visible = true
	_curtain.visible = false
	_show_caption("chain")
	await _sec(0.4)
	for p in plan:
		await _drag(BotBase._hand_index(_main.state, p), int(p["cell"]))
	await _recalc(true)
	print("[trailer] 展示回合重算：本次利润 %s，季利润 %s，嫌疑 %d" % [_main.state.last_tick, _main.state.season_profit,
		_main.state.suspicion])
	_show_callout(TEXT[_lang]["tick"] % [NumberFormat.fmt(_main.state.last_tick), NumberFormat.fmt(_main.state.season_profit),
		NumberFormat.fmt(Run.quota(_main.state))])
	await _sec(1.8)
	await _zoom(1.0, 0.35)
	_hide_callout()


## 假账牌：先算出「这一回合老老实实打能拿多少」（另起一个贪心 bot，只放非假账牌），再把假账牌放下去重算。
func _seg_fake() -> void:
	_show_caption("fake")
	var h := -1
	for k in _main.state.hand.size():
		if _main.state.data.cards.id_of(int(_main.state.hand[k]["card"])) == FAKE_ID:
			h = k
	if h < 0:   # 选局参数和这一局对不上（只在试跑时会发生）：随便拿一张假账牌，大声提醒
		push_warning("[trailer] 手里没有 %s，改用任意假账牌（选局参数不对，正式录制前要修）" % FAKE_ID)
		for k in _main.state.hand.size():
			if _main.state.data.cards.role(int(_main.state.hand[k]["card"])) == CardDB.Role.FAKE:
				h = k
		for i in RunState.N:
			if _main.state.board[i] < 0:
				FAKE_CELL = i
				break
	assert(h >= 0, "trailer：手里没有假账牌")
	var honest_bot := BotGreedy.new()
	honest_bot.begin_run(_main.state)
	var honest := Search._play(_main.state, honest_bot.decide_turn(_main.state))
	var honest_tick: float = honest.last_tick if honest != null else 0.0
	print("[trailer] 同一回合老实打（贪心 bot）：本次利润 %s，嫌疑 %d" % [honest_tick, honest.suspicion if honest != null else -1])
	var card_id := int(_main.state.hand[h]["card"])
	await _sec(0.3)
	await _drag(h, FAKE_CELL)
	_show_callout(TEXT[_lang]["card"] % [_main.state.data.cards.name(card_id, _lang),
		Run.suspicion_preview(_main.state), Run.threshold(_main.state)])
	await _sec(1.6)
	print("[trailer] 假账放下：按回车后嫌疑将到 %d / %d" % [Run.suspicion_preview(_main.state), Run.threshold(_main.state)])
	_hide_callout()
	_banner_mode = "susp"
	var susp0: int = _main.state.suspicion
	await _recalc(true)
	_show_callout(TEXT[_lang]["tick_fake"] % [NumberFormat.fmt(_main.state.last_tick), NumberFormat.fmt(honest_tick), susp0,
		_main.state.suspicion])
	print("[trailer] 假账重算：本次利润 %s，嫌疑 %d" % [_main.state.last_tick, _main.state.suspicion])
	await _sec(1.9)
	await _until(func() -> bool: return _main.banners().is_showing(), 1.5)
	var line := _main.banners().current_text().trim_prefix(UIStrings.t("story_banner", [""]))
	print("[trailer] 横幅：", _main.banners().current_text())
	_show_callout(TEXT[_lang]["auditor"] % line)
	await _until(func() -> bool: return not _main.banners().is_showing(), 4.0)
	_banner_mode = "none"
	await _zoom(1.0, 0.35)
	_hide_callout()
	await _sec(0.2)


## 点「起身」→ 看墙上报表（密码就是上季利润）→ 保险柜拨密码开门（纸窗放大）→ 门响，退回桌边，老板进来说话。
func _seg_room() -> void:
	_show_caption("room")
	var stand := _main.stand_button()
	await _move_cursor(_ctrl_rect(stand).get_center(), 0.45)
	await _click()
	_cursor.visible = false
	_gr.stand_up()
	_hide_room_ui = true
	await _until(func() -> bool: return _gr.mode == GameRoot.Mode.ROOM, 2.0)
	await _sec(0.1)
	_gr.rise()
	await _until(func() -> bool: return _gr.office.walking(), 2.0)
	await _walk_to(REPORT_STAND, REPORT_LOOK, 1.5)
	_show_callout(TEXT[_lang]["report"] % NumberFormat.fmt(_last_profit))
	await _sec(1.5)
	_hide_callout()
	var cl := _gr.office.clues()
	var focus: Vector3 = cl._room.safe.focus_point()
	await _walk_to(SAFE_STAND, focus, 1.3)
	_gr.office.player().face(focus)
	await _sec(0.15)
	assert(_gr.office.interact_aim(), "trailer：准星没对着保险柜")
	await _until(func() -> bool: return cl.panel.visible, 2.0)
	_hide_caption(0.2)   # 放大的纸窗会顶到画面上沿，先收起顶部字幕
	_enlarge(cl.panel, 1.6)
	_show_callout(TEXT[_lang]["code"] % _gr.office.safe_code)
	await _sec(0.3)
	var dial := cl.panel.dial()
	for i in 4:
		var want := int(String(_gr.office.safe_code)[i])
		while dial.digits[i] != want:
			dial.step(i, 1)
			cl.ui_sound.emit("ui_click")
			await _sec(0.07)
		await _sec(0.08)
	dial.confirm()
	_hide_callout()
	var lines := _boss_lines(_main.state.season_idx)
	_gr.office.boss_event().clear()   # 开局以来积下的台词不要，只说这一季的
	if not lines.is_empty():
		_gr.office.boss_event().say(lines, "trailer")
	await _sec(0.4)
	_enlarge(cl.panel, 1.6)   # 柜门开后换成那张纸，重新放大
	_hold_boss = false
	_gr.office.trigger_boss()   # 读纸的时候门响了，老板在路上
	await _sec(2.2)
	cl.close()
	await _until(func() -> bool: return not _gr.office.inspecting(), 2.0)
	await _walk_to(BACK_STAND, DOOR_LOOK, 1.0)
	await _until(func() -> bool: return _gr.office.line_index == 0, 6.0)
	await _turn_to(_gr.office.boss().global_position + Vector3(0.0, 1.5, 0.0), 0.45)   # 他开口时转头看他
	var speaker: String = (_gr.office.get_node("UI/Subtitle/Speaker") as Label).text
	var said: String = (_gr.office.get_node("UI/Subtitle/Line") as Label).text
	_show_callout(TEXT[_lang]["speaker"] % [speaker, said])
	await _sec(1.8)
	_hide_callout()


## 硬切到这一局真实的结局：从刚才的局面接着让贪心 bot 打完，结算页显示它的结局和原因。
func _seg_end() -> void:
	_curtain.visible = true
	_hide_caption(0.0)
	var guard := 0
	while _gr.office.in_dialog() and guard < 20:
		_gr.office.advance_dialog()
		guard += 1
		await _sec(0.05)
	_gr.return_to_desk()
	await _until(func() -> bool: return _gr.mode == GameRoot.Mode.ROOM and _gr.office.at_desk(), 6.0)
	_gr.sit_down()
	await _until(func() -> bool: return _gr.mode == GameRoot.Mode.SEATED, 4.0)
	_hide_room_ui = false
	var s: RunState = _main.state
	for step in 400:
		if s.phase == RunState.Phase.END:
			break
		if s.phase == RunState.Phase.SHOP:
			s = Search._shop(s, _bot)
		else:
			s = Search._play(s, _bot.decide_turn(s))
		assert(s != null, "trailer：打到结局途中出错")
	var ending := {"win": "run_landing", "suspicion": "run_hearing", "quota": "run_layoff"}.get(s.end_reason, "run_landing") as String
	print("[trailer] 结局：%s（%s），第 %d 季，嫌疑 %d / 阈值 %d，总利润 %s" % [ending, s.end_reason, s.season_idx, s.suspicion,
		Run.threshold(s), s.stats.get("total_profit", 0.0)])
	await _quiet()
	_main.state = s
	_main.end_story = _gr.shell.persistence.story.director.ending(ending)
	_main.show_end()
	await _sec(0.3)
	_curtain.visible = false
	_show_caption("end")
	if s.end_reason == "suspicion":
		_show_callout(TEXT[_lang]["bust"] % [s.suspicion, Run.threshold(s), _main.modal_title()])
	else:
		_show_callout(TEXT[_lang]["ending"] % _main.modal_title())
	await _sec(3.0)
	_hide_callout()


## 结尾卡：片名、免费网页版、网址。
func _seg_card() -> void:
	_hide_caption(0.25)
	await _fade(_card, 1.0, 0.35)
	await _sec(3.4)


# ======================== 操作 ========================

## 从手牌第 k 张拖到格 cell：光标过去 → 按下出牌影 → 拖到格子 → 松开时真正放牌。
func _drag(k: int, cell: int) -> void:
	var cv := _main.card_view(k)
	var cr := _ctrl_rect(cv)
	var grab := cr.position + Vector2(cr.size.x * 0.5, cr.size.y * 0.4)
	await _move_cursor(grab, 0.4)
	_cursor.set_pressed(true)
	_ghost.texture = _snapshot(cv)
	_ghost.size = cr.size
	_ghost.position = cr.position
	_ghost.visible = true
	_main.select_hand(k)
	await _sec(0.08)
	var dst := _ctrl_rect(_main.cell_view(cell)).get_center()
	var off := cr.position - grab
	var tw := _ui.create_tween().set_parallel()
	tw.tween_property(_cursor, "position", dst, 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(_ghost, "position", dst + off, 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await tw.finished
	_ghost.visible = false
	_cursor.set_pressed(false)
	_main.click_cell(cell)
	await _sec(0.3)


## 光标到「回车重算」按钮、点一下，等逐格回放结束。
func _recalc(zoom := false) -> void:
	await _move_cursor(_ctrl_rect(_main._recalc_btn).get_center(), 0.4)
	await _click()
	if zoom:   # 推近表格看逐格滚动：光标和顶部字幕先收起（推近后会压在表头上）
		_cursor.visible = false
		_hide_caption(0.2)
		await _zoom(1.45, 0.35)
	_main.request_recalc()
	if _main.modal_tag() == "confirm":
		_main.modal_accept()
	await _sec(0.1)
	await _until(func() -> bool: return not _main.is_animating(), 8.0)


func _click() -> void:
	_cursor.set_pressed(true)
	await _sec(0.1)
	_cursor.set_pressed(false)


func _move_cursor(to: Vector2, t: float) -> void:
	var tw := _ui.create_tween()
	tw.tween_property(_cursor, "position", to, t).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await tw.finished


## WALK：脚下从当前位置走到 to（同时转向看 look），每 0.42 秒一声脚步。
func _walk_to(to: Vector3, look: Vector3, t: float) -> void:
	var p := _gr.office.player()
	var from := p.position
	var r0 := p.walk_rotation()
	var n := int(round(t * FPS))
	var next_step := 0.2
	for i in n + 1:
		var u := float(i) / float(n)
		var e := u * u * (3.0 - 2.0 * u)
		var pos := from.lerp(Vector3(to.x, 0.0, to.z), e)
		var want := OfficePlayer.look_rotation(pos + Vector3(0.0, OfficePlayer.EYE, 0.0), look)
		var k := clampf(u * 2.5, 0.0, 1.0)
		p.warp(pos, lerp_angle(r0.y, want.y, k), lerpf(r0.x, want.x, k))
		if u * t >= next_step and u < 0.97:
			_gr.office.sound.emit("footstep", pos)
			next_step += 0.42
		await process_frame


## WALK：原地转向看 look。
func _turn_to(look: Vector3, t: float) -> void:
	var p := _gr.office.player()
	var r0 := p.walk_rotation()
	var want := OfficePlayer.look_rotation(p.cam_position(), look)
	var n := int(round(t * FPS))
	for i in n + 1:
		var u := float(i) / float(n)
		var e := u * u * (3.0 - 2.0 * u)
		p.warp(p.position, lerp_angle(r0.y, want.y, e), lerpf(r0.x, want.x, e))
		await process_frame


## 每帧：冻结老板自动进门；按 _banner_mode 跳过不要的横幅。
func _police() -> void:
	if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	var frame := Engine.get_process_frames()
	if frame != _last_frame:   # 同一帧里可能被调多次，只在逻辑帧前进时比较
		var drawn := Engine.get_frames_drawn()
		if _last_drawn >= 0 and drawn == _last_drawn:
			_stalls += 1
		_last_drawn = drawn
		_last_frame = frame
	if _hold_boss:
		_gr.office.boss_event()._delay = 9999.0
	if _hide_room_ui:
		for path in ["UI/Hint", "UI/Crosshair", "UI/AimHint", "UI/Subtitle"]:
			(_gr.office.get_node(path) as CanvasItem).modulate.a = 0.0
	var b := _main.banners() if _main != null else null
	if b == null or not b.is_showing() or _banner_mode == "all":
		return
	if _banner_mode == "none" or not _susp_texts.has(b.current_text()):
		b.skip()


## 审计员「嫌疑过半 / 80%」那几句的横幅文字（当前语言），用来认出要留的横幅。
func _load_susp_texts() -> void:
	var f := FileAccess.open("res://data/story/auditor.json", FileAccess.READ)
	var d: Dictionary = JSON.parse_string(f.get_as_text())
	for e in d["lines"]:
		if String(e.get("group", "")) in ["susp50", "susp80"]:
			_susp_texts.append(StoryRunner.banner_text(e["text"]))


## 老板这一季会说的台词（boss.json 里按季度触发的节点）：第 3~6 季说「最后一关」，更早说「下季周要来」。
func _boss_lines(season: int) -> Array:
	var f := FileAccess.open("res://data/story/boss.json", FileAccess.READ)
	var d: Dictionary = JSON.parse_string(f.get_as_text())
	var want := "pre_audit2" if season >= 3 else "pre_audit1"
	for n in d["nodes"]:
		if n["id"] == want:
			return n["lines"]
	return []


## 幕布后清场：横幅、动画、老板台词都结束。
func _quiet() -> void:
	for i in 10:
		if _main.banners().is_showing():
			_main.banners().skip()
		if _main.is_animating():
			_main.skip_animation()
		if _gr.office.in_dialog():
			_gr.office.advance_dialog()
		await process_frame


# ======================== 覆盖层 ========================

func _build_overlay() -> void:
	_font = load(FONT_PATH) as Font
	var layer := CanvasLayer.new()
	layer.layer = OVERLAY_LAYER
	root.add_child(layer)
	_ui = Control.new()
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_ui)

	_ghost = TextureRect.new()
	_ghost.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_ghost.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_ghost.modulate = Color(1, 1, 1, 0.9)
	_ghost.visible = false
	_ui.add_child(_ghost)

	_cursor = FakeCursor.new()
	_cursor.visible = false
	_ui.add_child(_cursor)

	_caption = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.0, 0.0, 0.0, 0.78)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	_caption.add_theme_stylebox_override("panel", sb)
	_caption_label = _label(36)
	_caption.add_child(_caption_label)
	_caption.modulate.a = 0.0
	_ui.add_child(_caption)

	_callout = PanelContainer.new()
	var sb2 := sb.duplicate() as StyleBoxFlat
	sb2.bg_color = Color(0.0, 0.0, 0.0, 0.82)
	_callout.add_theme_stylebox_override("panel", sb2)
	_callout_label = _label(36)
	_callout_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.45))
	_callout.add_child(_callout_label)
	_callout.modulate.a = 0.0
	_ui.add_child(_callout)

	_title = _label(72)
	_title.text = TEXT[_lang]["title"]
	_title.add_theme_constant_override("outline_size", 12)
	_title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_title.modulate.a = 0.0
	_title.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_title.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_title.grow_vertical = Control.GROW_DIRECTION_BOTH
	_title.position.y -= 40
	_ui.add_child(_title)
	var sub := _label(36)
	sub.text = TEXT[_lang]["subtitle"]
	sub.add_theme_constant_override("outline_size", 10)
	sub.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	sub.add_theme_color_override("font_color", Color(1.0, 0.86, 0.45))
	sub.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)   # 挂在片名底边正下方，跟着片名一起淡入淡出
	sub.grow_horizontal = Control.GROW_DIRECTION_BOTH
	sub.grow_vertical = Control.GROW_DIRECTION_END
	sub.offset_top = 8.0
	_title.add_child(sub)

	_card = _build_card()
	_card.modulate.a = 0.0
	_ui.add_child(_card)

	_curtain = ColorRect.new()
	_curtain.color = CURTAIN
	_curtain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_curtain.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui.add_child(_curtain)


func _build_card() -> Control:
	var t: Dictionary = TEXT[_lang]
	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.03, 0.06, 0.97)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.add_theme_constant_override("separation", 14)
	bg.add_child(box)
	var title := _label(72)
	title.text = t["card_title"]
	box.add_child(title)
	var free := _label(36)
	free.text = t["card_free"]
	free.add_theme_color_override("font_color", Color(1.0, 0.86, 0.45))
	box.add_child(free)
	var url := _label(36)
	url.text = t["card_url"]
	box.add_child(url)
	var more := _label(24)
	more.text = t["card_more"]
	more.add_theme_color_override("font_color", Color(0.75, 0.78, 0.85))
	box.add_child(more)
	return bg


func _label(size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color(1, 1, 1))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## 字幕：画面顶部居中（坐下时落在显示器上方的边框里，不挡表格；房间里不挡底部的操作提示和老板字幕）。
func _show_caption(key: String) -> void:
	_caption_label.text = TEXT[_lang][key]
	_caption.reset_size()
	var w := _ui.size.x
	_caption.position = Vector2((w - _caption.size.x) * 0.5, 5.0)
	_caption.modulate.a = 0.0
	_fade(_caption, 1.0, 0.25)


## 推近 / 还原 2D 层（改 GameRoot 里 SubViewportContainer 的位置和缩放）。z = 1 还原。
## 推近时对准表上有牌的那片格子，并夹住边界，让 2D 层始终铺满画面。
func _zoom(z: float, t: float) -> void:
	var scr: Control = _gr._screen
	var to_scale := _scr_scale0 * z
	var to_pos := _scr_pos0
	if z > 1.0:
		var box := Rect2()
		var first := true
		for i in RunState.N:
			if _main.state.board[i] < 0:
				continue
			var r := _main.cell_view(i).get_global_rect()
			box = r if first else box.merge(r)
			first = false
		var focus := box.get_center() if not first else BASE * 0.5
		var size := Vector2(_gr.game_viewport().size) * to_scale
		to_pos = _ui.size * 0.5 - focus * (size / BASE)
		to_pos.x = clampf(to_pos.x, _ui.size.x - size.x, 0.0)
		to_pos.y = clampf(to_pos.y, _ui.size.y - size.y, 0.0)
	var tw := _ui.create_tween().set_parallel()
	tw.tween_property(scr, "scale", to_scale, t).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(scr, "position", to_pos, t).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await tw.finished


## 把游戏里的纸窗（保险柜密码盘 / 柜里的纸）以中心放大 k 倍，手机上也看得清。
func _enlarge(c: Control, k: float) -> void:
	c.pivot_offset = c.size * 0.5
	c.scale = Vector2(k, k)


## 底部大字提示：坐着时落在显示器下方的边框里。
func _show_callout(text: String) -> void:
	_callout_label.text = text
	_callout_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_callout_label.custom_minimum_size = Vector2.ZERO
	_callout.reset_size()
	if _callout.size.x > _ui.size.x - 24.0:   # 一行放不下（英文长句）：字号不变，折成两行（像素字体缩小会糊，手机上也看不清）
		_callout_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_callout_label.custom_minimum_size = Vector2(_ui.size.x - 80.0, 0.0)
		_callout.size = Vector2.ZERO
		_callout.reset_size()
	_callout.position = Vector2((_ui.size.x - _callout.size.x) * 0.5, _ui.size.y - _callout.size.y - 4.0)
	_callout.modulate.a = 0.0
	_fade(_callout, 1.0, 0.2)
	# 折行后的高度下一帧才算出来：等一帧按实际大小重新贴底（这一帧还几乎透明，看不出来）
	await process_frame
	_callout.reset_size()
	_callout.position = Vector2((_ui.size.x - _callout.size.x) * 0.5, _ui.size.y - _callout.size.y - 4.0)


func _hide_callout() -> void:
	_fade(_callout, 0.0, 0.2)


func _hide_caption(t: float) -> void:
	if t <= 0.0:
		_caption.modulate.a = 0.0
	else:
		_fade(_caption, 0.0, t)


func _fade(c: CanvasItem, to: float, t: float) -> void:
	var tw := _ui.create_tween()
	tw.tween_property(c, "modulate:a", to, t)
	await tw.finished


# ======================== 坐标与截图 ========================

## 2D 游戏（960×540 基准）里的点 → 覆盖层坐标（根画布）。
func _to_root(p: Vector2) -> Vector2:
	var sr := _gr.screen_rect()
	return sr.position + p * (sr.size / BASE)


func _ctrl_rect(c: Control) -> Rect2:
	var r := c.get_global_rect()
	var a := _to_root(r.position)
	return Rect2(a, _to_root(r.end) - a)


## 从 2D 层的贴图里截下控件那块，当拖动中的牌影。
func _snapshot(c: Control) -> ImageTexture:
	var vp := _gr.game_viewport()
	var k := Vector2(vp.size) / BASE
	var r := c.get_global_rect()
	var px := Rect2i(Vector2i((r.position * k).round()), Vector2i((r.size * k).round()))
	var img := vp.get_texture().get_image()
	px = px.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	return ImageTexture.create_from_image(img.get_region(px))


# ======================== 等待 ========================

func _sec(t: float) -> void:
	for i in maxi(1, int(round(t * FPS))):
		_police()
		await process_frame


func _until(cond: Callable, timeout: float) -> void:
	var n := int(round(timeout * FPS))
	for i in n:
		if cond.call():
			return
		_police()
		await process_frame
	push_warning("[trailer] 等待超时（%.1f 秒）" % timeout)


## Win95 式箭头光标（白底黑边）；按下时略微缩小。
class FakeCursor extends Control:
	const PTS := [Vector2(0, 0), Vector2(0, 16), Vector2(4, 12.4), Vector2(6.6, 18.2), Vector2(9.0, 17.2),
		Vector2(6.4, 11.4), Vector2(11.2, 11.4)]
	const SCALE := 1.35
	var _down := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size = Vector2(16, 26)

	func set_pressed(on: bool) -> void:
		_down = on
		queue_redraw()

	func _draw() -> void:
		var k := SCALE * (0.88 if _down else 1.0)
		var pts := PackedVector2Array()
		for p in PTS:
			pts.append(p * k)
		var shadow := PackedVector2Array()
		for p in pts:
			shadow.append(p + Vector2(1.2, 1.2))
		draw_colored_polygon(shadow, Color(0, 0, 0, 0.35))
		draw_colored_polygon(pts, Color(1, 1, 1))
		var loop := pts.duplicate()
		loop.append(pts[0])
		draw_polyline(loop, Color(0, 0, 0), 1.0)
