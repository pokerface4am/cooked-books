class_name OfficeView
extends Node
## 3D 夜景办公室（GameRoot 的底层）：坐在桌前环顾 / 起身走动 → 老板进门说三句话 → 坐下 / 起身的镜头运动。
## 本节点只管 3D 与房间 UI（准星、字幕、提示）；鼠标模式、输入路由、2D 层由 GameRoot 管。相机与姿态在 OfficePlayer
## （World/Player）：DESK 坐着转头，WALK 站着走动；look / reset_look / go_seat / go_home / go_title / camera 转调给它。
## 画面：World SubViewport（高 540 + MSAA 2×；低清高 270 + nearest；宽高比跟随窗口）→ office_post.gdshader → Display 铺满。
## 显示器屏幕面贴本局 2D 贴图；坐下推进时 shader 的 flatten 0 → 1，到位与 2D 层（seat_rect）逐像素重合，之后 content_on = 0。
## 标题机位（TITLE_POS / TITLE_LOOK）：进门后桌子左后方的墙角，左边是半掩的门，右边是桌子与显示器。
## 准星：DESK 用 MONITOR_BOX 射线（左键坐下）；WALK 用交互区射线 aim_target、下方显示 prompt；椅子 / 显示器 → desk_requested。
## 文案全在 data/story/office_text.json（OfficeText 按当前语言取；换语言时 GameRoot 调 refresh_text()）。
## 声音：起身 / 回座（椅子）、玩家与老板的脚步、老板开关门 → 发 sound(id, 世界坐标)，GameRoot 转给 AudioDirector.play_3d。
## 老板（boss_live）：离开标题后一直走动 / 计时，坐着也进门（字幕在 2D 字幕条 BossSubtitleBar）。Boss walks while seated.
## 照明：WalkLights（顶灯 + 文件柜补光 + 灯盘自发光）只在 WALK 淡入，坐着 / 标题机位的构图不变。
## M5 线索 / 查看（INSPECT）/ 保险柜 / 墙上报表在 ClueDirector（clues()，本节点只转发主要接口）；老板事件在 OfficeBossEvent。

signal desk_requested   ## WALK 时对着椅子 / 显示器按了 E
signal sound(id: String, pos: Vector3)   ## 3D 房间里的声音事件（SfxTable.ROOM_IDS）
signal clue_seen(id: String)             ## 第一次查看某条线索（clues.json 的 id）
signal safe_opened                       ## 保险柜密码输对、门打开

const HOME_POS := OfficePlayer.HOME_POS
const HOME_LOOK := OfficePlayer.HOME_LOOK
const SEAT_FILL := 0.8   ## 坐下时 16:9 屏幕面最多占画布宽 / 高的比例（ViewFit.seat_rect）
const TITLE_POS := Vector3(-1.9, 1.6, 1.6)
const TITLE_LOOK := Vector3(-0.85, 0.95, -1.4)
const BASE_SENSITIVITY := 0.0024

const MAX_YAW := OfficePlayer.MAX_YAW
const MAX_PITCH := OfficePlayer.MAX_PITCH
const BOSS_AUTO_DELAY := 3.0
const LOW_HEIGHT := 270    ## 3D 内部分辨率的高（宽按窗口比例，ViewFit.world_size）
const HIGH_HEIGHT := 540

const DOOR_SOUND_POS := Vector3(-2.3, 1.0, -3.85)   ## 开关门声的位置（门洞中间）

## 鼠标灵敏度：每个物理像素转多少弧度（用 screen_relative，窗口缩放不影响手感）。GameRoot 按设置改。
@export var sensitivity := BASE_SENSITIVITY

var line_index: int:   ## 当前台词下标；-1 表示没在说话（只读，OfficeBossEvent.index）
	get:
		return _event.index if _event != null else -1
var safe_code: String:   ## 保险柜密码（四位数字串；"" = 还没有上季报表），RoomSync 设；存在 ClueDirector.code
	get: return _clues.code
	set(v): _clues.set_code(v)
var lowres := false
var room_active := true   ## 房间模式（能转头 / 走动、准星与 3D 字幕）；坐下与过渡中为 false
var boss_live := true     ## 老板事件计时与老板走动：标题态 false，进房间后 true（坐着也是 true）
var aim_hot := false      ## 准星对着可交互的东西（DESK：显示器；WALK：启用的交互区）

var _lights: WalkLights
var _event: OfficeBossEvent
var _clues: ClueDirector

@onready var _world: SubViewport = $World
@onready var _player: OfficePlayer = $World/Player
@onready var _room: OfficeRoom = $World/Room
@onready var _boss: OfficeBoss = $World/Boss
@onready var _screen: MeshInstance3D = $World/Screen
@onready var _display: TextureRect = $Display
@onready var _ui: Control = $UI
@onready var _subtitle: Control = $UI/Subtitle
@onready var _hint: Label = $UI/Hint
@onready var _cross: Control = $UI/Crosshair
@onready var _aim_hint: Label = $UI/AimHint


func _ready() -> void:
	_display.texture = _world.get_texture()
	_screen.position = OfficeRoom.SCREEN_CENTER
	(_screen.mesh as QuadMesh).size = OfficeRoom.SCREEN_SIZE
	_screen_mat().set_shader_parameter("quad_aspect", OfficeRoom.SCREEN_SIZE.aspect())
	_boss.watch = _player.camera()
	for key in ["chair", "monitor"]:
		var it := interactable(key)
		if it != null:
			it.interacted.connect(desk_requested.emit)
	OfficeText.load_file()
	_lights = WalkLights.new()
	_world.add_child(_lights)
	_lights.glow_mat = _room.lamp_mat
	_player.stepped.connect(func(pos: Vector3) -> void: sound.emit("footstep", pos))
	_boss.stepped.connect(func(pos: Vector3) -> void: sound.emit("footstep", pos))
	_setup_clues()
	_event = OfficeBossEvent.new(_boss, _room, _player, _subtitle)
	_event.sound_fn = sound.emit
	_event.before_talk = _clues.close
	refresh_text()
	set_lowres(false)


func _process(delta: float) -> void:
	if boss_live:
		_event.tick(delta)
	if not room_active:
		return
	_hint.text = OfficeText.text("hint_walk" if walking() else "hint_desk")
	_update_aim()


## 换语言后立即刷新正在显示的文字（提示、准星提示、当前台词、查看中的纸）。
func refresh_text() -> void:
	_hint.text = OfficeText.text("hint_walk" if walking() else "hint_desk")
	if _event.active():
		_event.show(room_active)
	_clues.render()
	if room_active:
		_update_aim()


# ======================== 环顾与姿态（GameRoot 转发输入） ========================

## rel：鼠标位移（物理像素，InputEventMouseMotion.screen_relative）。直接转头、不插值；DESK 夹紧在 ±35° / ±15°。
func look(rel: Vector2) -> void:
	if not room_active:
		return
	_player.look(rel * sensitivity)


## 站着（WALK）且不在起身 / 回座的过渡里。
func walking() -> bool:
	return _player.stance == OfficePlayer.Stance.WALK and not _player.busy


## 坐着（DESK）且不在过渡里：可以 E 坐到电脑前、可以 Tab 起身。
func at_desk() -> bool:
	return _player.stance == OfficePlayer.Stance.DESK and not _player.busy


## DESK → WALK：起身（椅子同时推开）。不能起身时返回 false。
func rise() -> bool:
	if not room_active or _player.rise() == null:
		return false
	_room.move_chair(RoomSolids.CHAIR_PUSHED, OfficePlayer.RISE_TIME)
	_lights.set_on(true)
	sound.emit("chair", RoomSolids.CHAIR_HOME + Vector3(0.0, 0.4, 0.0))
	return true


## WALK → DESK：走回椅子坐下（椅子同时拉回；时长按路程，见 OfficePlayer.return_time）。
func return_to_desk() -> bool:
	if not room_active or _player.return_to_desk() == null:
		return false
	_room.move_chair(RoomSolids.CHAIR_HOME, _player.return_time)
	_lights.set_on(false)
	sound.emit("chair", RoomSolids.CHAIR_PUSHED + Vector3(0.0, 0.4, 0.0))
	return true


## WALK：对着的交互区按 E。触发了返回 true。
func interact_aim() -> bool:
	return walking() and _player.aim_target != null and _player.aim_target.interact()


func interactable(key: String) -> Interactable:
	return _room.interactables.get(key) as Interactable


func aim_prompt() -> String:
	return _aim_hint.text if _aim_hint.visible else ""


func hint_text() -> String:
	return _hint.text


## 准星（画面中心）射线是否碰到显示器包围盒（DESK 用；不走物理引擎）。
func aim_on_monitor() -> bool:
	var cam := _player.camera()
	var c := Vector2(_world.size) * 0.5
	return OfficeRoom.MONITOR_BOX.intersects_ray(cam.project_ray_origin(c), cam.project_ray_normal(c)) != null


func _update_aim() -> void:
	var text := ""
	if line_index < 0 and not inspecting():
		if walking():
			text = OfficeText.text(_player.aim_target.prompt) if _player.aim_target != null else ""
		elif at_desk() and aim_on_monitor():
			text = OfficeText.text("aim_sit")
	aim_hot = text != ""
	_cross.set("hot", aim_hot)
	_aim_hint.text = text
	_aim_hint.visible = aim_hot


# ======================== 房间状态（GameRoot 调） ========================

## 房间模式开关：关掉时停转头 / 走动、准星 / 提示 / 3D 字幕隐藏；老板不停（boss_live，打开时顺带置 true）。
func set_room_active(on: bool) -> void:
	room_active = on
	_player.active = on
	_set_boss_live(boss_live or on)
	_ui.visible = on
	_event.set_visible(on)
	if not on:
		_aim_hint.visible = false


func _set_boss_live(on: bool) -> void:
	boss_live = on
	_boss.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED


## 视线回正（DESK 相对 HOME_LOOK 的偏转清零）；从标题走到椅子前调，到位时正对显示器。
func reset_look() -> void:
	_player.reset_look()


## 老板事件复位：人回门外、台词清掉、门半掩；rearm = true 时重新开始自动进门倒计时（新开一局时）。
func reset_events(rearm: bool) -> void:
	_event.reset(rearm)


func set_screen_texture(tex: Texture2D) -> void:
	_screen_mat().set_shader_parameter("screen_tex", tex)


## 屏幕面显示内容（true）或只留暗玻璃（false，坐下后 2D 层盖在上面时）。
func set_screen_lit(on: bool) -> void:
	_screen_mat().set_shader_parameter("content_on", 1.0 if on else 0.0)


func screen_lit() -> bool:
	return float(_screen_mat().get_shader_parameter("content_on")) > 0.5


## 屏幕「拉平」程度（crt_screen.gdshader 的 flatten）：0 = 房间里看到的弧面 CRT；1 = 平铺、与 2D 层对齐。
func set_screen_flatten(f: float) -> void:
	_screen_mat().set_shader_parameter("flatten", clampf(f, 0.0, 1.0))


func screen_flatten() -> float:
	var v: Variant = _screen_mat().get_shader_parameter("flatten")
	return float(v) if v != null else 0.0


func _screen_mat() -> ShaderMaterial:
	return _screen.get_active_material(0) as ShaderMaterial


## 低清：高 270 + nearest + 原强度抖动；默认高 540 + MSAA 2× + 线性 + 淡抖动。
func set_lowres(on: bool) -> void:
	lowres = on
	fit_canvas()
	_world.msaa_3d = Viewport.MSAA_DISABLED if on else Viewport.MSAA_2X
	_display.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if on else CanvasItem.TEXTURE_FILTER_LINEAR
	var mat := _display.material as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter("smooth_sample", not on)
		mat.set_shader_parameter("dither_amount", 1.0 if on else 0.5)
		mat.set_shader_parameter("levels", 22.0 if on else 32.0)
		mat.set_shader_parameter("grain_amount", 0.018 if on else 0.012)


## 3D 分辨率跟随窗口比例（启动、切低清、窗口尺寸变化时调）；只在尺寸真的变了才改（改 size 会重建贴图）。
func fit_canvas() -> void:
	var want := ViewFit.world_size(ViewFit.physical_size(get_viewport()), LOW_HEIGHT if lowres else HIGH_HEIGHT)
	if _world.size != want:
		_world.size = want
	var mat := _display.material as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter("src_size", Vector2(want))


# ======================== 坐下 / 起身 / 标题的镜头（转调 Player） ========================

## 坐下机位：正对屏幕面，距离按竖直 FOV 反算（KEEP_HEIGHT），屏幕面高 / 画面高 = seat_rect 高 / 画布高（宽自动对上）。
func seat_position() -> Vector3:
	var fill := seat_rect().size.y / canvas_size().y
	var half_h := OfficeRoom.SCREEN_SIZE.y * 0.5 / fill
	var dist := half_h / tan(deg_to_rad(_player.camera().fov) * 0.5)
	return OfficeRoom.SCREEN_CENTER + Vector3(0.0, 0.0, dist)


## 坐着时窗口尺寸变了（全屏切换）：镜头直接跳到新的坐下机位，3D 屏幕框继续与新的 seat_rect 重合。
func snap_seat() -> void:
	_player.place(seat_position(), Vector3.ZERO)


## 推进到坐下机位，同时把屏幕拉平（flatten → 1），到位时屏幕面就是一块与 seat_rect 对齐的平面画面。
func go_seat(time: float) -> Tween:
	return _player.go_to(seat_position(), Vector3.ZERO, time, _flatten_step(1.0))


## 退回椅子上的坐姿（保留 DESK 视线方向），屏幕弧度 / 边缘压暗随之恢复（flatten → 0）；椅子同步拉回（从标题过来时是推开的）。
func go_home(time: float) -> Tween:
	_room.move_chair(RoomSolids.CHAIR_HOME, time)
	return _player.go_to(HOME_POS, _player.desk_rotation(), time, _flatten_step(0.0))


## 标题机位：先收回 DESK（打断查看 / 起身 / 回座），time <= 0 立即就位（返回 null）否则补间；椅子推开（免得扶手入画）。
func go_title(time: float) -> Tween:
	_set_boss_live(false)
	_clues.abort()
	_player.reset_desk()
	_lights.set_on(false, 0.0)
	_room.move_chair(RoomSolids.CHAIR_PUSHED, maxf(time, 0.0))
	var rot := OfficePlayer.look_rotation(TITLE_POS, TITLE_LOOK)
	if time > 0.0:
		return _player.go_to(TITLE_POS, rot, time, _flatten_step(0.0))
	_player.place(TITLE_POS, rot)
	set_screen_flatten(0.0)
	return null


## 屏幕 flatten 从当前值插到 to，与镜头同一条 t 曲线。
func _flatten_step(to: float) -> Callable:
	var from := screen_flatten()
	return func(t: float) -> void: set_screen_flatten(lerpf(from, to, t))


## 屏幕面四角投影到 Display 上的矩形（Display 本地坐标 = 根画布坐标）。机位在坐下位时应等于 seat_rect。
func projected_screen_rect() -> Rect2:
	var cam := _player.camera()
	var c := OfficeRoom.SCREEN_CENTER
	var h := OfficeRoom.SCREEN_SIZE * 0.5
	var k := canvas_size() / Vector2(_world.size)
	var a := cam.unproject_position(c + Vector3(-h.x, h.y, 0.0)) * k
	var b := cam.unproject_position(c + Vector3(h.x, -h.y, 0.0)) * k
	return Rect2(a, b - a).abs()


## 2D 界面在坐下视角里该占的矩形（根画布坐标）：居中的 16:9，最多占画布 SEAT_FILL（ViewFit.seat_rect）。
func seat_rect() -> Rect2:
	return ViewFit.seat_rect(canvas_size(), ViewFit.pixel_scale(get_viewport()), SEAT_FILL)


# ======================== 老板（输入与截图脚本共用） ========================

func in_dialog() -> bool:
	return _event.active()


## 老板进门（B 调试键 / 自动倒计时）；不在房间模式时只取消自动进门。
func trigger_boss() -> void:
	_event.trigger(room_active)


func dialog_size() -> int:
	return _event.size()


func advance_dialog() -> void:
	_event.advance(room_active)


# ======================== M5 线索 / 保险柜 / 墙上报表（实现在 ClueDirector） ========================

func _setup_clues() -> void:
	_clues = ClueDirector.new()
	add_child(_clues)
	_clues.setup(_room, _player, _ui, [_cross, _hint])
	_clues.clue_seen.connect(clue_seen.emit)
	_clues.safe_opened.connect(safe_opened.emit)
	_clues.sound.connect(sound.emit)


## 换季（RoomSync 在 state_committed 时调）：from_season ≤ idx 的线索出现，换季清零保险柜错误次数。
func set_season(idx: int) -> void:
	_clues.set_season(idx)


## 存档用：{clues_seen, evidence, safe_open, safe_fails, safe_fail_season, wall_reports: [{season, profit, path}]}。
func world_state() -> Dictionary:
	return _clues.world_state()


## 读档恢复（报表按 path 重载 PNG，缺文件贴空白纸）；之后再调 set_season。
func apply_world_state(d: Dictionary) -> void:
	_clues.apply_world_state(d)


## 墙上钉一张打印报表（宽缩到 ≤ 512、PNG 存 user://reports/q{季号}.png，最多 4 张），伴随 ui_sound("print")。
func pin_report(tex: Texture2D, season_idx: int, profit: float) -> void:
	_clues.pin_report(tex, season_idx, profit)


## 查看模式中（含推近 / 退回的镜头）：GameRoot 据此让 is_settled() 为假、拦按键。
func inspecting() -> bool:
	return _clues.inspecting()


## INSPECT 下的按键（GameRoot._input 转来）：E / Esc 关纸、密码盘数字键……处理了返回 true。
func inspect_input(e: InputEvent) -> bool:
	return _clues.handle_input(e)


# ---------------- 只读访问（单行函数）----------------

func look_angles() -> Vector2: return _player.look_angles()
func player() -> OfficePlayer: return _player
func stance() -> OfficePlayer.Stance: return _player.stance
func walk_lights() -> WalkLights: return _lights
func canvas_size() -> Vector2: return ViewFit.canvas_size(get_viewport())   ## 根画布（expand 后的真画布，Display 铺满）
func world_viewport() -> SubViewport: return _world
func camera() -> Camera3D: return _player.camera()
func boss() -> OfficeBoss: return _boss
func boss_event() -> OfficeBossEvent: return _event
func clues() -> ClueDirector: return _clues
