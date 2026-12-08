class_name GameRoot
extends Node
## 根场景（project.godot 的 main_scene）：3D 办公室在底层，真正的 2D 游戏（main.tscn，只实例化这一次）
## 在 GameLayer 里。玩家坐在桌前环顾（FPS 式鼠标），可以起身在房间里走动，坐到电脑前在 3D 显示器的框里玩 2D 界面。
##
## 外壳（Shell，本节点的子节点 $Shell）管标题 / 暂停 / 设置；本节点只管 3D 与 2D 层的模式与输入路由。
## 模式：
##   TITLE     标题界面背景：镜头在标题机位（OfficeView.TITLE_POS），鼠标可见、不转头、老板计时器不走、
##             2D 层隐藏；显示器上是这局 2D 的贴图（还没开局时是空白工作表，不弹开局界面）。
##   ARRIVING  新游戏 / 继续：镜头从标题机位平滑移到椅子（ARRIVE_TIME），到位 → ROOM。
##   ROOM      鼠标捕获（CAPTURED），screen_relative 直接转头；B 老板进门（调试键）；Esc = 外壳暂停菜单（Shell）。
##             2D 层隐藏、不收输入；显示器屏幕面贴的就是这一局的 SubViewport 贴图。
##             ROOM 内再分两个姿态（office.stance()，OfficePlayer.Stance）：
##               DESK  坐在椅子上，转头 ±35° / ±15°；E（或准星对着显示器时左键）→ sit_down → SITTING；
##                     Tab → rise：镜头 0.4 s 升到站姿、椅子推开 → WALK。
##               WALK  WASD 走动（碰撞）、转头不限幅；准星对着交互区时显示提示，E / 左键触发：
##                     椅子 / 显示器 → return_to_desk（镜头回 HOME_POS、椅子拉回）→ DESK；门口「下班再说」无动作；Tab 无动作。
##             两个姿态都是稳态（is_settled），都捕获鼠标；起身 / 回座的补间也算 ROOM（暂停时补间一起停）。
##             老板说话时 E / 左键优先推进台词（DESK 与 WALK 都是）。坐着时老板照样进门（节点台词），字幕在 2D 层下方的
##             BossSubtitleBar（layer 2），E / 空格推进——_gate_input 在交给 2D 之前先问 RoomSync.subtitle_input。
##   SITTING   释放鼠标 → 镜头 SIT_TIME 推进到坐下位，3D 屏幕一直亮着、同时被「拉平」（OfficeView.go_seat 把
##             屏幕 shader 的 flatten 0 → 1）→ 到位后 2D 层（始终摆在 seat_rect，不缩放）alpha 0 → 1 淡入 FADE_TIME
##             → 淡入结束才熄灭 3D 屏幕、进入 SEATED。到位时 3D 屏幕投影 = seat_rect，两层像素重合，看起来只是变清晰。
##   SEATED    鼠标可见，2D 界面正常操作；3D 屏幕熄灭（被 2D 层盖住）；Tab 或标题栏「起身」→ STANDING。
##             Esc 链（_gate_input）：有可取消的弹窗 → 交给游戏取消；有选中手牌 → 交给游戏取消选中；否则 → 暂停菜单。
##   STANDING  3D 屏幕先亮回（此时仍被不透明的 2D 层盖着）→ 2D 层淡出 FADE_TIME → 镜头退回坐姿、flatten 1 → 0
##             → 重新捕获鼠标 → ROOM。
## 稳态 = ROOM / SEATED（进入时发 settled）；外壳只在稳态暂停，过渡中按 Esc 记下来，到稳态立刻暂停。
## M5 查看线索（INSPECT）：不算稳态、鼠标可见，E / Esc 只关纸（_input 先拦）；退出后重新捕获并发 settled。季 / 新局 / 季末报表 /
## 保险柜密码 / 传真规则名 / 读档恢复房间 / 房间变化即存档的接线在 RoomSync（_sync）。
## 2D SubViewport 的分辨率不随模式变（按坐下尺寸，只在窗口尺寸变化时重算）：各模式用同一张贴图，过渡中不跳帧。
## 牌局状态全程保留：main.tscn 的实例一直在树里，只切显示与输入。
## 声音（$Audio，AudioDirector）：启动（标题）与离开标题时开环境音 + 音乐；房间事件（OfficeView.sound）→ play_3d；
## 2D 侧 GameController.sfx(id) → play(id)、language_changed → 刷新 3D 文案（另一模块的接口，防御式连接）；
## 音量在 _apply_settings（启动与 settings_changed）里 AudioDirector.apply_volumes。
## 2D 层放在 SubViewport 里（不是 CanvasLayer 下缩放）：main.tscn 自带 CanvasLayer（CRT），弹窗按 get_viewport_rect() 定位，
## 父 CanvasLayer 的变换管不到子 CanvasLayer。SubViewport 让它活在 960×540 里，输入由 GameScreen 的 gate 按模式放行。
## 显示适配（ViewFit）：根画布 expand + fractional；坐下后 2D 区域 = 画布中央 16:9 的 seat_rect（768×432 画布像素）。
## supersample false（默认）按物理像素 1:1 渲染；true 按整数倍渲染再线性缩小。

signal settled   ## 进入稳态（ROOM / SEATED）；Shell 用它执行过渡中按下的暂停

enum Mode { TITLE, ARRIVING, ROOM, SITTING, SEATED, STANDING }

const GAME_PATH := ^"GameLayer/Screen/GameViewport/Main"
const BASE := Vector2(960, 540)
const SIT_TIME := 1.0
const FADE_TIME := 0.12   ## 推到位后 2D 层淡入 / 起身前淡出的时长（两层已对齐，只是很短的交叠）
const STAND_TIME := 0.8
const ARRIVE_TIME := 1.2   ## 标题机位 → 椅子
const TITLE_TIME := 0.8    ## 回标题时镜头退回标题机位
const MUSIC_TRACK := "music_night"

## 真的去捕获系统鼠标；截图脚本关掉，免得抢走正在用电脑的人的鼠标。状态变量 mouse_captured 不受影响。
@export var capture_mouse := true
@export var supersample := false

var mode := Mode.TITLE
var mouse_captured := false   ## 想要的鼠标状态（无头模式下 Input.mouse_mode 设不进去，测试看这个）
var game: GameController

var _fade := 0.0   ## 2D 层不透明度：0 = 透明（房间 / 推进中），1 = 完全盖住 3D 屏幕（坐下）
## 2D 层是否显示（坐下 / 淡入淡出中）。注意不能用 CanvasLayer / 容器的 visible 隐藏：SubViewportContainer
## 隐藏时会把子 SubViewport 的更新模式改成 DISABLED，房间模式下显示器屏幕就黑了。所以隐藏 = 透明 + 不接鼠标。
var _shown := false
var _fade_tween: Tween
var _crt: CanvasItem
var _sync: RoomSync

@onready var office: OfficeView = $Office
@onready var _screen: GameScreen = $GameLayer/Screen
@onready var _vp: SubViewport = $GameLayer/Screen/GameViewport
@onready var _glass: ColorRect = $GameLayer/Glass
@onready var shell: Shell = $Shell
@onready var audio: AudioDirector = $Audio


func _ready() -> void:
	game = get_node(GAME_PATH) as GameController
	_crt = game.find_child("CRT", true, false) as CanvasItem
	_screen.gate = _gate_input
	_vp.size_2d_override = Vector2i(BASE)
	_vp.size_2d_override_stretch = true
	office.set_screen_texture(_vp.get_texture())
	game.settings_changed.connect(_apply_settings)
	game.stand_button().visible = true
	game.stand_button().pressed.connect(stand_up)
	office.desk_requested.connect(return_to_desk)
	office.clues().inspect_changed.connect(_on_inspect_changed)
	_sync = RoomSync.new(self, office, game, _vp, BASE)
	_sync.attach()
	get_tree().root.size_changed.connect(_layout)
	_layout()
	_apply_settings()
	enter_title_view(0.0)
	_setup_audio()
	shell.setup(self)   # 子节点先 _ready；外壳要用到本节点与 2D 控制器，等这里都就绪再建


# ======================== 命令（输入与测试 / 截图脚本共用） ========================

func sit_down() -> void:
	if mode != Mode.ROOM or not office.at_desk():
		return
	mode = Mode.SITTING
	set_mouse_captured(false)
	office.set_room_active(false)
	office.go_seat(SIT_TIME).finished.connect(_fade_in)


func stand_up() -> void:
	if mode != Mode.SEATED:
		return
	mode = Mode.STANDING
	_vp.gui_disable_input = true
	game.tooltip().hide_tip()
	office.set_screen_lit(true)   # 2D 层此刻还完全不透明，3D 屏幕先在底下亮好，淡出时露出来的就是同一幅画面
	_tween_fade(0.0, FADE_TIME).finished.connect(_after_fade_out)


## ROOM / DESK → WALK：从椅子上站起来（镜头升到站姿眼高、椅子推开）。
func rise() -> void:
	if mode == Mode.ROOM and office.at_desk():
		office.rise()


## ROOM / WALK → DESK：走回椅子坐下（镜头平滑回 HOME_POS、视线回正、椅子拉回）。
func return_to_desk() -> void:
	if mode == Mode.ROOM and office.walking():
		office.return_to_desk()


## 当前姿态（只在 ROOM 有意义；其余模式都是 DESK）。
func stance() -> OfficePlayer.Stance:
	return office.stance()


## 进标题：2D 层立即隐藏、不收输入，3D 屏幕亮着显示 2D 贴图，房间停住（不转头、老板计时器不走、老板回门外），
## 鼠标可见，镜头 time 秒回标题机位（0 = 立即）。任何模式都可调（会打断进行中的过渡）。
func enter_title_view(time: float) -> void:
	mode = Mode.TITLE
	_show_layer(false)
	_vp.gui_disable_input = true
	_set_crt(false)
	game.tooltip().hide_tip()
	office.set_screen_lit(true)
	office.set_room_active(false)
	office.reset_events(false)
	set_mouse_captured(false)
	office.go_title(time)


## 离开标题：视线回正，镜头 ARRIVE_TIME 走到椅子 → ROOM。new_run = true 时老板自动进门倒计时重新开始。
func leave_title_view(new_run: bool) -> void:
	if mode != Mode.TITLE:
		return
	mode = Mode.ARRIVING
	_start_ambience()
	office.reset_look()
	if new_run:
		office.reset_events(true)
	office.go_home(ARRIVE_TIME).finished.connect(_enter_room)


func is_settled() -> bool:
	return (mode == Mode.ROOM and not office.inspecting()) or mode == Mode.SEATED


## 网页版：浏览器只在用户点击后的一小段时间里允许锁定鼠标，动画结束时自动请求的那次可能被拒，
## 按 Esc 也会让浏览器直接解锁。想要锁定却没锁上时，这一下点击只用来重新锁定（不当作交互）。
## Web: the browser may refuse the automatic pointer lock, and Esc releases it. If we want it locked but it is not,
## the click only re-locks (it is not treated as an interaction).
func _relock_web() -> bool:
	if not OS.has_feature("web") or not capture_mouse or not mouse_captured:
		return false
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	return true


## 想要的鼠标状态；capture_mouse 为假（截图脚本）时只记状态、不真的捕获。
func set_mouse_captured(captured: bool) -> void:
	mouse_captured = captured
	if capture_mouse:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if captured else Input.MOUSE_MODE_VISIBLE


func set_supersample(on: bool) -> void:
	supersample = on
	_layout()


## 2D SubViewport 应有的分辨率：坐下时 2D 区域（seat_rect）的物理像素；supersample 时按整数倍。与模式无关。
func feed_size() -> Vector2i:
	var k := _pixel_scale()
	if supersample:
		return Vector2i(BASE * ceilf(OfficeView.SEAT_FILL * k.x))
	return Vector2i((office.seat_rect().size * k).round())


## 2D 层在根画布里的矩形；始终等于 office.seat_rect()（只淡入淡出，不缩放）。
func screen_rect() -> Rect2:
	return Rect2(_screen.position, Vector2(_vp.size) * _screen.scale)


func game_viewport() -> SubViewport:
	return _vp


func game_layer_visible() -> bool:
	return _shown


# ======================== 模式切换 ========================

func _enter_room() -> void:
	mode = Mode.ROOM
	_show_layer(false)
	_vp.gui_disable_input = true
	_set_crt(false)
	office.set_screen_lit(true)
	office.set_room_active(true)
	set_mouse_captured(true)
	settled.emit()


## 镜头推到位（3D 屏幕已拉平、与 seat_rect 对齐）：2D 层在原位淡入，结束时才熄灭 3D 屏幕、放开输入。
## 淡入是普通 alpha 混合（2D 层盖在 3D 画面之上），不是叠加，所以交叠期间不会变亮。
func _fade_in() -> void:
	_set_crt(game.settings.scanlines)
	_show_layer(true)
	_tween_fade(1.0, FADE_TIME).finished.connect(func() -> void:
		office.set_screen_lit(false)
		mode = Mode.SEATED
		_vp.gui_disable_input = false
		settled.emit())


func _after_fade_out() -> void:
	_show_layer(false)
	_set_crt(false)
	office.go_home(STAND_TIME).finished.connect(_enter_room)


## 2D 界面自带的 CRT 扫描线：只在坐下后（含淡入淡出）按设置显示；房间模式贴在 3D 屏幕上时关掉
## （缩小后和像素网格打出摩尔纹）。
func _set_crt(on: bool) -> void:
	if _crt != null:
		_crt.visible = on


func _apply_settings() -> void:
	AudioDirector.apply_volumes(game.settings)
	office.set_lowres(game.settings.lowres)
	office.sensitivity = OfficeView.BASE_SENSITIVITY * game.settings.mouse_sensitivity
	_set_crt(_shown and game.settings.scanlines)


## 声音接线（见文件头）。
func _setup_audio() -> void:
	audio.attach_world(office.world_viewport())
	office.sound.connect(audio.play_3d)
	office.clues().ui_sound.connect(audio.play)
	AudioDirector.connect_loose(game, "sfx", audio.play, 1)
	AudioDirector.connect_loose(game, "language_changed", office.refresh_text, 0)
	_start_ambience()


func _start_ambience() -> void:
	audio.ambience(true)
	audio.music(MUSIC_TRACK)


# ======================== 2D 层排版与淡入淡出 ========================

func _show_layer(on: bool) -> void:
	_shown = on
	_screen.mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE
	if not on:
		_kill_fade()
		_set_fade(0.0)


## 启动 / 窗口尺寸变化 / 切 supersample 时调（模式切换不调：改 _vp.size 会让 3D 屏幕贴图跳一帧）；坐着时镜头跳到新坐下机位。
func _layout() -> void:
	office.fit_canvas()
	if mode == Mode.SEATED:
		office.snap_seat()
	var rect := office.seat_rect()
	var size := feed_size()
	if _vp.size != size:
		_vp.size = size
	_screen.size = Vector2(size)
	_screen.scale = rect.size / Vector2(size)
	_screen.position = rect.position
	_screen.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR if supersample else CanvasItem.TEXTURE_FILTER_NEAREST
	var mat := _glass.material as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter("canvas_size", office.canvas_size())
		mat.set_shader_parameter("rect", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))


## 根视口的拉伸倍数（各轴；fractional：1920×1080 时 2，2560×1600 时 2.667；窗口比 960×540 小时按 1）。
func _pixel_scale() -> Vector2:
	return ViewFit.pixel_scale(get_viewport()).max(Vector2.ONE)


func _tween_fade(to: float, time: float) -> Tween:
	_kill_fade()
	_fade_tween = create_tween()
	_fade_tween.tween_method(_set_fade, _fade, to, time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return _fade_tween


func _kill_fade() -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()


## 2D 层与玻璃边一起改不透明度；位置与缩放由 _layout 定死在 seat_rect，这里不动。
func _set_fade(a: float) -> void:
	_fade = a
	_screen.modulate.a = a
	_glass.modulate.a = a


# ======================== 输入 ========================

## 坐下时才把事件放进 2D 游戏。Tab = 起身；Esc：游戏用得上（可取消的弹窗 / 选中的手牌）就交给游戏，
## 否则在这里拦下来开暂停菜单。拦下的键标记为已处理，免得再传到外壳的 _unhandled_input（那里 Esc = 继续）。
func _gate_input(e: InputEvent) -> bool:
	if mode != Mode.SEATED:
		return false
	if _sync.subtitle_input(e):   # 老板字幕条：E / 空格推进，不进 2D
		get_viewport().set_input_as_handled()
		return false
	if e.is_action_pressed("stand"):
		get_viewport().set_input_as_handled()
		stand_up.call_deferred()
		return false
	if e.is_action_pressed("pause") and not _game_wants_esc():
		get_viewport().set_input_as_handled()
		shell.pause()
		return false
	return true


func _game_wants_esc() -> bool:
	var m := game.modal()
	if m.is_open():
		return m.can_cancel()
	return game.selected >= 0


## 房间模式：鼠标转头、E / 左键交互（或推进老板台词）、Tab 起身、B 老板进门。Esc 由外壳处理（暂停菜单）。
## WASD 走动不在这里：OfficePlayer._physics_process 直接读 Input（暂停时物理不跑，自然不动）。
func _unhandled_input(e: InputEvent) -> void:
	if mode != Mode.ROOM or office.inspecting():
		return
	var mm := e as InputEventMouseMotion
	if mm != null:
		office.look(mm.screen_relative)
		return
	var k := e as InputEventKey
	var mb := e as InputEventMouseButton
	if mb != null and mb.pressed and _relock_web():
		get_viewport().set_input_as_handled()
		return
	if e.is_action_pressed("interact"):
		_interact(true)
	elif e.is_action_pressed("stand"):
		get_viewport().set_input_as_handled()
		rise()
	elif k != null and k.pressed and not k.echo and k.keycode == KEY_B:
		office.trigger_boss()
	elif mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		_interact(false)


## E / 左键：老板说话时推进台词；WALK 时触发准星对着的交互区；DESK 时坐下（E 随时可坐，左键要准星对着显示器）。
func _interact(by_key: bool) -> void:
	if office.in_dialog():
		office.advance_dialog()
	elif office.walking():
		office.interact_aim()
	elif by_key or office.aim_on_monitor():
		sit_down()


# ======================== M5 查看线索 / 墙上报表 ========================

## 查看模式的按键先于 GUI 与外壳拦下（E / Esc 关纸、密码盘数字键、Tab 吞掉）；鼠标事件放行给纸窗口。
func _input(e: InputEvent) -> void:
	if mode == Mode.ROOM and office.inspecting() and office.inspect_input(e):
		get_viewport().set_input_as_handled()


## 进入查看：放开鼠标；完全退出（镜头退回）：重新捕获并发 settled（过渡中按的暂停此时执行）。
func _on_inspect_changed(on: bool) -> void:
	if mode != Mode.ROOM:
		return
	set_mouse_captured(not on)
	if not on:
		settled.emit()


## 截 2D 表格区贴到墙上（季末 season_pass 时 RoomSync 自动调；避开过季横幅，见 RoomSync.capture_report）。
func pin_sheet_report(season_idx: int, profit: float) -> void:
	await _sync.capture_report(season_idx, profit)


## 读档「继续」后恢复房间（Shell.continue_run 调）：世界状态 → 保险柜密码 / 传真规则名 → 季。
func restore_world(world: Dictionary) -> void:
	_sync.restore(world, game.state)
