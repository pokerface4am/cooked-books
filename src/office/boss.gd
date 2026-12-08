class_name OfficeBoss
extends Node3D
## 老板：从门外走廊沿路点走到桌边 → 转身面向玩家 → 说话 → 原路走回门外消失。
## 模型运行时加载（_ready）：优先 assets/3d/characters/boss.glb（根节点 Boss，动画 Walk / Idle / Talk，
## 脚底原点、面朝 +Z、1.8 米，不缩放）；文件不存在时回退 Quaternius「Man in Suit」（CC0，poly.pizza，
## 动画 Man_Walk / Man_Idle，缩放 0.37）。动画名按「等于或以 |名字 结尾」匹配（glTF 导入常带骨架前缀）。
## 模型正面朝 +z，所以朝向某方向 d 时 rotation.y = atan2(d.x, d.z)。
## 坐着时照常走动 / 说话（2026-10-17：节点台词坐着也要进门，字幕在 2D 字幕条）；只有标题态 office 把 process_mode 设成 DISABLED。
## Walks and talks while the player is seated too; only the title view disables this node.
## 脚步：走动时每走 STEP_LEN 米发一次 stepped(脚下世界坐标)（OfficeView 转成 footstep 3D 声，坐着也听得到）。
## 朝向：watch（玩家相机）有效时每帧把 face_target 设成它的位置；转身与说话全程都朝着玩家（玩家走开也只转身、不追）。
## 站位：进门后走最后一段前调 spot_fn 取站位（OfficeView 按玩家位置与朝向用 pick_spot 算），没有时用 PATH_IN 终点。

signal arrived  ## 走到桌边并转身完毕
signal left     ## 走回门外、已隐藏
signal stepped(pos: Vector3)   ## 走了一步（脚下世界坐标）/ one footstep

enum State { OUTSIDE, ENTERING, TURNING, TALKING, LEAVING }

const HALL := Vector3(-2.3, 0.0, -5.15)
const PATH_IN: Array[Vector3] = [
	Vector3(-2.3, 0.0, -4.3),
	Vector3(-2.15, 0.0, -3.2),
	Vector3(-1.25, 0.0, -1.3),
]
const HEAD_HEIGHT := 1.6
const SPOT_DIST := 2.0    ## 站在玩家前方多远
const SPOT_CLEAR := 0.3   ## 站位 / 走线离家具盒至少多远（老板半个肩宽）
const MODEL_NEW := "res://assets/3d/characters/boss.glb"
const MODEL_OLD := "res://assets/3d/characters/man_in_suit.glb"
const OLD_SCALE := 0.37
const STEP_LEN := 0.62    ## 每步多少米（walk_speed 1.05 时约 0.6 s 一步）
## 每种模型用的动画名：[walk, idle, talk]；talk 为空 = 说话时放 idle。
const ANIMS_NEW: Array[String] = ["Walk", "Idle", "Talk"]
const ANIMS_OLD: Array[String] = ["Man_Walk", "Man_Idle", ""]

@export var walk_speed := 1.05
@export var walk_anim_speed := 1.0
@export var turn_rate := 7.0
@export var face_target := Vector3(0.0, 0.0, 0.62)  ## 说话时面向的点；watch 有效时每帧被覆盖
var watch: Node3D          ## 玩家相机（面向它说话）
var spot_fn := Callable()  ## () -> Vector3：进门后的站位

var state := State.OUTSIDE
var model_path := ""   ## 实际加载的模型（测试 / 截图脚本看用的是哪个）
var walk_anim := ""
var idle_anim := ""
var talk_anim := ""

var _path: Array[Vector3] = []
var _anim: AnimationPlayer
var _stride := 0.0   ## 自上一步以来走了多少米


func _ready() -> void:
	_load_model()
	position = HALL
	visible = false


func _load_model() -> void:
	var use_new := ResourceLoader.exists(MODEL_NEW)
	model_path = MODEL_NEW if use_new else MODEL_OLD
	var packed := load(model_path) as PackedScene
	if packed == null:
		push_error("OfficeBoss：模型加载失败 " + model_path)
		return
	var model := packed.instantiate() as Node3D
	model.name = "Model"
	if not use_new:
		model.scale = Vector3.ONE * OLD_SCALE
	add_child(model)
	_anim = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _anim == null:
		push_error("OfficeBoss：模型里找不到 AnimationPlayer " + model_path)
		return
	var want := ANIMS_NEW if use_new else ANIMS_OLD
	walk_anim = _find_anim(want[0], true)
	idle_anim = _find_anim(want[1], true)
	talk_anim = _find_anim(want[2], false) if want[2] != "" else ""
	if talk_anim == "":
		talk_anim = idle_anim


## 找名为 short 或以 "|short" 结尾的动画并设为循环；找不到时 required 才报错。
func _find_anim(short: String, required: bool) -> String:
	for n in _anim.get_animation_list():
		if n == short or n.ends_with("|" + short):
			_anim.get_animation(n).loop_mode = Animation.LOOP_LINEAR
			return n
	if required:
		push_error("OfficeBoss：%s 缺少动画 %s" % [model_path, short])
	return ""


func enter() -> bool:
	if state != State.OUTSIDE:
		return false
	position = HALL
	rotation.y = 0.0
	visible = true
	_path = PATH_IN.duplicate()
	_path[_path.size() - 1] = _spot()
	state = State.ENTERING
	_play(walk_anim, walk_anim_speed)
	return true


func leave() -> bool:
	if state != State.TALKING:
		return false
	_path = [PATH_IN[1], PATH_IN[0], HALL]
	state = State.LEAVING
	_play(walk_anim, walk_anim_speed)
	return true


## 立即回到门外、隐藏、停动画（回标题 / 新开一局时由 OfficeView.reset_events 调；不发 left 信号）。
func reset() -> void:
	state = State.OUTSIDE
	_path = []
	position = HALL
	rotation.y = 0.0
	visible = false
	if _anim != null:
		_anim.stop()


func is_in_room() -> bool:
	return state != State.OUTSIDE


func head_position() -> Vector3:
	return global_position + Vector3(0.0, HEAD_HEIGHT, 0.0)


func _process(delta: float) -> void:
	if watch != null and watch.is_inside_tree():
		face_target = watch.global_position
	match state:
		State.ENTERING, State.LEAVING:
			_walk(delta)
		State.TURNING:
			if _face(face_target - position, delta) < 0.04:
				state = State.TALKING
				_play(talk_anim, 1.0)
				arrived.emit()
		State.TALKING:
			_face(face_target - position, delta)


func _spot() -> Vector3:
	if spot_fn.is_valid():
		var v: Variant = spot_fn.call()
		if v is Vector3:
			return v
	return PATH_IN[PATH_IN.size() - 1]


func _walk(delta: float) -> void:
	if _path.is_empty():
		_finish_walk()
		return
	var to := _path[0] - position
	to.y = 0.0
	var step := walk_speed * delta
	_stride += minf(step, to.length())
	if _stride >= STEP_LEN:
		_stride -= STEP_LEN
		stepped.emit(position)
	if to.length() <= step:
		position = _path[0]
		_path.pop_front()
		if state == State.ENTERING and _path.size() == 1:
			_path[0] = _spot()   # 进了门再按玩家当前位置重算一次站位
		if _path.is_empty():
			_finish_walk()
		return
	position += to.normalized() * step
	_face(to, delta)


func _finish_walk() -> void:
	if state == State.ENTERING:
		state = State.TURNING
		_play(idle_anim, 1.0)
	else:
		state = State.OUTSIDE
		visible = false
		if _anim != null:
			_anim.stop()
		left.emit()


## 平滑转向 dir；返回剩余角度差（弧度）。
func _face(dir: Vector3, delta: float) -> float:
	var want := atan2(dir.x, dir.z)
	rotation.y = lerp_angle(rotation.y, want, 1.0 - exp(-delta * turn_rate))
	return absf(angle_difference(rotation.y, want))


## 玩家前方约 SPOT_DIST 米的站位（xz 平面）：先正前方，再左右各 25° / 50° / 75°、距离 2.0 / 1.75 / 2.25 依次试；
## 候选点夹进 area（房间可走区域）后，要求离玩家 1.5~2.5 m、不在任何障碍盒（各边放宽 SPOT_CLEAR）里、
## 从门口 door 直线走过去不穿障碍盒。都不行返回 fallback。y 一律 0。
static func pick_spot(player: Vector3, fwd: Vector3, obstacles: Array[Rect2], area: Rect2,
		door: Vector3, fallback: Vector3) -> Vector3:
	var p0 := Vector2(player.x, player.z)
	var f := Vector2(fwd.x, fwd.z).normalized()
	if f == Vector2.ZERO:
		return fallback
	var grown: Array[Rect2] = []
	for r in obstacles:
		grown.append(r.grow(SPOT_CLEAR))
	var d0 := Vector2(door.x, door.z)
	for dist: float in [SPOT_DIST, SPOT_DIST - 0.25, SPOT_DIST + 0.25]:
		for deg: float in [0.0, 25.0, -25.0, 50.0, -50.0, 75.0, -75.0]:
			var c := p0 + f.rotated(deg_to_rad(deg)) * dist
			c = c.clamp(area.position, area.end)
			var gap := c.distance_to(p0)
			if gap < 1.5 or gap > 2.5:
				continue
			if _blocked(c, d0, grown):
				continue
			return Vector3(c.x, 0.0, c.y)
	return fallback


## c 在某个盒子里，或 door → c 的线段（每 5 cm 采样）穿过某个盒子。
static func _blocked(c: Vector2, door: Vector2, boxes: Array[Rect2]) -> bool:
	var n := maxi(1, ceili(door.distance_to(c) / 0.05))
	for i in n + 1:
		var q := door.lerp(c, float(i) / n)
		for r in boxes:
			if r.has_point(q):
				return true
	return false


func _play(anim_name: String, speed: float) -> void:
	if _anim == null or anim_name == "" or not _anim.has_animation(anim_name):
		return
	_anim.play(anim_name, 0.2, speed)
