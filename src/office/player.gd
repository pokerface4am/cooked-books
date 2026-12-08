class_name OfficePlayer
extends CharacterBody3D
## 第一人称玩家：胶囊碰撞体（半径 0.3、高 1.7）+ Camera3D 子节点（near 0.05）。
## 姿态：
##   DESK  坐在椅子上：相机在 HOME_POS，只能转头 ±35° / ±15°（相对 HOME_LOOK），不走动、不查交互区。
##   WALK  站着：眼高 1.6，WASD 1.6 m/s（move_and_slide，FLOATING 模式锁 y），鼠标转头不限幅、俯仰 ±80°；
##         每个物理帧从相机中心打 REACH 米射线，只查 Interactable.LAYER，命中且启用的记在 aim_target。
## 本节点从不旋转 / 缩放（朝向全在相机上）。DESK、标题机位、坐下推进时胶囊停在世界原点且碰撞关掉，
## 此时相机本地坐标 = 世界坐标（外壳的冒烟测试直接比较 camera().position 与 TITLE_POS / HOME_POS）；
## 只有 WALK（及起身 / 回座的过渡）胶囊才在真实位置，相机本地坐标 = (0, EYE, 0)。
## 镜头补间（go_to / go_path）一律按相机的世界坐标算，位置 / 朝向 / 调用方的 step（屏幕 flatten）走同一条 t 曲线。
## 暂停时（树暂停）本节点的 _physics_process 与补间都停（PAUSABLE），不会走动。
## 脚步：WALK 时真实移动速度 > STEP_MIN_SPEED 就每 STEP_INTERVAL 秒发一次 stepped(脚下世界坐标)（OfficeView 转成脚步声）。
## 回座时长按相机折线路程算：路程 / RETURN_SPEED，最短 RETURN_MIN（return_time 记最近一次的时长，椅子拉回用同一个数）。

enum Stance { DESK, WALK }

const HOME_POS := Vector3(0.0, 1.22, 0.62)
const HOME_LOOK := Vector3(0.0, 1.0, -0.5)
const MAX_YAW := deg_to_rad(35.0)     ## DESK 限幅
const MAX_PITCH := deg_to_rad(15.0)
const WALK_PITCH := deg_to_rad(80.0)  ## WALK 俯仰限幅
const RADIUS := 0.3
const HEIGHT := 1.7
const LIFT := 0.02     ## 胶囊底离地一点，免得 move_and_slide 一直和地板摩擦
const EYE := 1.6
const SPEED := 1.6
const REACH := 2.0
const STAND_BODY := Vector3(0.0, 0.0, 0.55)  ## 起身后胶囊位置：桌子前沿（z -0.03）与推开的椅子之间
const RISE_TIME := 0.4
const RETURN_SPEED := 1.6   ## 回座镜头速度 m/s（= 走路速度）
const RETURN_MIN := 0.4
const STEP_INTERVAL := 0.55
const STEP_MIN_SPEED := 0.3
## 回座的镜头绕桌：相机在 z < DESK_FRONT_Z（桌前沿之后）时先横移到 |x| ≥ DESK_SIDE_X 再绕到桌前，不穿桌子 / 显示器。
const DESK_FRONT_Z := 0.25
const DESK_SIDE_X := 1.15

signal stance_changed(stance: Stance)
signal stepped(pos: Vector3)   ## WALK 时走了一步（脚下的世界坐标）

var stance := Stance.DESK
var active := false   ## 房间模式（OfficeView.room_active 同步过来）：WALK 走动与射线只在此时进行
var busy := false     ## 起身 / 回座的镜头补间进行中：不转头、不走动、不查交互区
var aim_target: Interactable   ## WALK 时准星对着的、已启用的交互区；没有为 null
var return_time := RETURN_MIN  ## 最近一次回座的时长（秒）
var step_count := 0            ## 累计步数（测试看）

var _yaw := 0.0       ## DESK：相对 HOME_LOOK 的偏转（已夹紧）
var _pitch := 0.0
var _walk_yaw := 0.0  ## WALK：绝对朝向
var _walk_pitch := 0.0
var _base := Vector3.ZERO   ## HOME_LOOK 的欧拉角
var _tween: Tween
var _shape: CollisionShape3D
var _step_t := 0.0
var _inspect_from: Array = []   ## 查看线索前的 [相机世界坐标, 朝向]；没在查看为空

@onready var _cam: Camera3D = $Camera3D


func _ready() -> void:
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	collision_layer = 0
	collision_mask = RoomSolids.WORLD_LAYER
	var cap := CapsuleShape3D.new()
	cap.radius = RADIUS
	cap.height = HEIGHT
	_shape = CollisionShape3D.new()
	_shape.shape = cap
	_shape.position = Vector3(0.0, HEIGHT * 0.5 + LIFT, 0.0)
	add_child(_shape)
	_base = look_rotation(HOME_POS, HOME_LOOK)
	_park(HOME_POS)
	_cam.rotation = desk_rotation()


func _physics_process(delta: float) -> void:
	if not active or busy or stance != Stance.WALK:
		aim_target = null
		return
	var v := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	velocity = Basis(Vector3.UP, _walk_yaw) * Vector3(v.x, 0.0, v.y) * SPEED
	move_and_slide()
	position.y = 0.0
	_count_step(delta)
	aim_target = _cast_aim()


## 真在移动（贴墙推不算）时累计时间，满 STEP_INTERVAL 发一步；停下后重置，下次起步约 0.2 s 就响第一步。
func _count_step(delta: float) -> void:
	if get_real_velocity().length() < STEP_MIN_SPEED:
		_step_t = STEP_INTERVAL * 0.6
		return
	_step_t += delta
	if _step_t >= STEP_INTERVAL:
		_step_t -= STEP_INTERVAL
		step_count += 1
		stepped.emit(position)


## 相机中心 REACH 米射线，只查交互层；命中未启用的也算「没对着」。
func _cast_aim() -> Interactable:
	var from := _cam.global_position
	var q := PhysicsRayQueryParameters3D.create(from, from - _cam.global_basis.z * REACH, Interactable.LAYER_MASK)
	q.collide_with_areas = true
	q.collide_with_bodies = false
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var it := hit.get("collider") as Interactable
	return it if it != null and it.enabled else null


# ======================== 转头 ========================

## d：本帧转动量（弧度，x 向右为正、y 向下为正；调用方已乘灵敏度）。DESK 限幅，WALK 不限偏航、俯仰 ±80°。
func look(d: Vector2) -> void:
	if busy:
		return
	if stance == Stance.DESK:
		_yaw = clampf(_yaw - d.x, -MAX_YAW, MAX_YAW)
		_pitch = clampf(_pitch - d.y, -MAX_PITCH, MAX_PITCH)
		_cam.rotation = desk_rotation()
	else:
		_walk_yaw = wrapf(_walk_yaw - d.x, -PI, PI)
		_walk_pitch = clampf(_walk_pitch - d.y, -WALK_PITCH, WALK_PITCH)
		_cam.rotation = walk_rotation()


## DESK：相对 HOME_LOOK 的 (yaw, pitch)；WALK：绝对 (yaw, pitch)。
func look_angles() -> Vector2:
	return Vector2(_yaw, _pitch) if stance == Stance.DESK else Vector2(_walk_yaw, _walk_pitch)


## DESK 视线回正（正对显示器）。
func reset_look() -> void:
	_yaw = 0.0
	_pitch = 0.0


func desk_rotation() -> Vector3:
	return Vector3(_base.x + _pitch, _base.y + _yaw, 0.0)


func walk_rotation() -> Vector3:
	return Vector3(_walk_pitch, _walk_yaw, 0.0)


## WALK：转向看着世界坐标里的点 p（测试 / 截图脚本用）。
func face(p: Vector3) -> void:
	var r := look_rotation(cam_position(), p)
	_walk_yaw = r.y
	_walk_pitch = clampf(r.x, -WALK_PITCH, WALK_PITCH)
	_cam.rotation = walk_rotation()


## 水平朝前的单位向量（相机偏航）。
func forward() -> Vector3:
	return Basis(Vector3.UP, _cam.rotation.y) * Vector3.FORWARD


## 从 pos 看向 target 的欧拉角（pitch, yaw, 0）。
static func look_rotation(pos: Vector3, target: Vector3) -> Vector3:
	var dir := (target - pos).normalized()
	return Vector3(asin(dir.y), atan2(-dir.x, -dir.z), 0.0)


# ======================== 姿态切换 ========================

## DESK → WALK：胶囊放到 STAND_BODY，相机从坐姿升到眼高（RISE_TIME），保留当前视线方向。返回补间；不能起身时 null。
func rise() -> Tween:
	if stance != Stance.DESK or busy:
		return null
	busy = true
	var rot := _cam.rotation
	_walk_yaw = wrapf(rot.y, -PI, PI)
	_walk_pitch = clampf(rot.x, -WALK_PITCH, WALK_PITCH)
	_move_body(STAND_BODY)
	_shape.disabled = false
	var tw := go_to(STAND_BODY + Vector3(0.0, EYE, 0.0), walk_rotation(), RISE_TIME)
	tw.finished.connect(_set_stance.bind(Stance.WALK))
	return tw


## WALK → DESK：胶囊停回原点（关碰撞），相机沿不穿桌的折线回 HOME_POS、视线回正（时长按路程，见 return_time）。
func return_to_desk() -> Tween:
	if stance != Stance.WALK or busy:
		return null
	busy = true
	var from := cam_position()
	_park(from)
	reset_look()
	var path := _return_path(from)
	return_time = path_time(from, path)
	var tw := go_path(path, desk_rotation(), return_time)
	tw.finished.connect(_set_stance.bind(Stance.DESK))
	return tw


## 立即回到 DESK（打断起身 / 回座补间；回标题时用）。相机世界位置不变，由调用方接着摆机位。
func reset_desk() -> void:
	_kill_tween()
	_inspect_from = []
	_park(cam_position())
	busy = false
	reset_look()
	_set_stance(Stance.DESK)


# ======================== 查看线索（INSPECT，ClueDirector 调） ========================

## WALK：锁定（busy：不走动、不转头、不查交互区），记下相机位置与朝向，time 秒推到世界坐标 pos、朝向 rot。
func inspect_push(pos: Vector3, rot: Vector3, time: float) -> Tween:
	if not busy:
		_inspect_from = [cam_position(), _cam.rotation]
	busy = true
	return go_to(pos, rot, time)


## 退回 inspect_push 之前的相机位置与朝向（time 秒），结束时解锁。没推过时直接返回一个空补间。
func inspect_back(time: float) -> Tween:
	if _inspect_from.is_empty():
		busy = false
		return go_to(cam_position(), _cam.rotation, 0.01)
	var from: Array = _inspect_from
	_inspect_from = []
	var tw := go_to(from[0], from[1], time)
	tw.finished.connect(func() -> void: busy = false)
	return tw


## 立即取消查看（回标题 / 读档）：相机瞬回原位、解锁。
func inspect_cancel() -> void:
	if not _inspect_from.is_empty():
		place(_inspect_from[0], _inspect_from[1])
		busy = false
	_inspect_from = []


## WALK：把胶囊瞬移到 pos（y 归零）并朝向 (yaw, pitch)；测试 / 截图脚本用。
func warp(pos: Vector3, yaw: float, pitch := 0.0) -> void:
	position = Vector3(pos.x, 0.0, pos.z)
	_cam.position = Vector3(0.0, EYE, 0.0)
	_walk_yaw = yaw
	_walk_pitch = clampf(pitch, -WALK_PITCH, WALK_PITCH)
	_cam.rotation = walk_rotation()


func _set_stance(s: Stance) -> void:
	busy = false
	if s == Stance.DESK:
		_shape.disabled = true
	if stance != s:
		stance = s
		stance_changed.emit(s)


## 回座镜头的折线（终点 HOME_POS）。相机在桌前沿之后（桌子侧面 / 背后）时先横移到桌子侧面、再绕到桌前。
func _return_path(from: Vector3) -> Array[Vector3]:
	var pts: Array[Vector3] = []
	if from.z < DESK_FRONT_Z:
		var side := 1.0 if from.x >= 0.0 else -1.0
		var x := side * maxf(absf(from.x), DESK_SIDE_X)
		if absf(from.x) < DESK_SIDE_X:
			pts.append(Vector3(x, from.y, from.z))
		pts.append(Vector3(x, from.y, STAND_BODY.z))
	pts.append(HOME_POS)
	return pts


# ======================== 镜头补间 ========================

func camera() -> Camera3D:
	return _cam


## 相机的世界坐标（本节点不旋转，= 本节点位置 + 相机本地坐标）。
func cam_position() -> Vector3:
	return position + _cam.position


## 立即把相机摆到世界坐标 pos、朝向 rot（打断补间）。
func place(pos: Vector3, rot: Vector3) -> void:
	_kill_tween()
	_set_cam(pos)
	_cam.rotation = rot


## 相机补间到世界坐标 pos、朝向 rot；step(t) 每步与镜头同一条 t 曲线调用（屏幕 flatten 同步用）。
func go_to(pos: Vector3, rot: Vector3, time: float, step := Callable()) -> Tween:
	var pts: Array[Vector3] = [pos]
	return go_path(pts, rot, time, step)


## 沿折线 points（从当前相机位置出发，按弧长匀速参数化）补间，朝向线性插到 rot。
func go_path(points: Array[Vector3], rot: Vector3, time: float, step := Callable()) -> Tween:
	_kill_tween()
	var pts: Array[Vector3] = [cam_position()]
	pts.append_array(points)
	var from_rot := _cam.rotation
	_tween = create_tween()
	_tween.tween_method(func(t: float) -> void:
		_set_cam(_along(pts, t))
		_cam.rotation = Vector3(lerp_angle(from_rot.x, rot.x, t), lerp_angle(from_rot.y, rot.y, t), 0.0)
		if step.is_valid():
			step.call(t),
		0.0, 1.0, time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return _tween


## 从 from 沿折线 pts 走完的时长：路程 / RETURN_SPEED，最短 RETURN_MIN。
static func path_time(from: Vector3, pts: Array[Vector3]) -> float:
	var total := 0.0
	var prev := from
	for q in pts:
		total += prev.distance_to(q)
		prev = q
	return maxf(RETURN_MIN, total / RETURN_SPEED)


## 折线上弧长比例 t 处的点；t = 1 精确落在终点。
static func _along(pts: Array[Vector3], t: float) -> Vector3:
	var total := 0.0
	for i in range(1, pts.size()):
		total += pts[i - 1].distance_to(pts[i])
	if total <= 1e-6 or t >= 1.0:
		return pts[pts.size() - 1]
	var left := t * total
	for i in range(1, pts.size()):
		var seg := pts[i - 1].distance_to(pts[i])
		if left <= seg:
			return pts[i - 1].lerp(pts[i], left / seg if seg > 0.0 else 1.0)
		left -= seg
	return pts[pts.size() - 1]


func _set_cam(world: Vector3) -> void:
	_cam.position = world - position


## 胶囊挪到 pos（y 归零），相机世界位置不变。
func _move_body(pos: Vector3) -> void:
	var w := cam_position()
	position = Vector3(pos.x, 0.0, pos.z)
	_set_cam(w)


## 胶囊停回世界原点并关碰撞（DESK / 标题 / 坐下推进），相机摆到世界坐标 cam_world。
func _park(cam_world: Vector3) -> void:
	position = Vector3.ZERO
	velocity = Vector3.ZERO
	_shape.disabled = true
	_set_cam(cam_world)


func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
