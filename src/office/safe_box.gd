@tool
class_name SafeBox
extends Node3D
## 老板门旁墙角的保险柜（程序建模：盒子拼）。原点 = 柜体底面中心，正面朝 +z；尺寸 SIZE（0.5×0.6×0.5）。
## 柜体是空心的（五块板），门扇挂在左前棱的铰链节点上，比门洞每边小 GAP 留出门缝；门上有密码转盘（圆柱）、把手和一颗状态灯（关着红、开了绿，暗角里也看得见柜子在哪）。
## 柜内底板上放一个 U 盘小物件，门开后才显示。碰撞盒在 RoomSolids.FURNITURE["safe"]，交互区在 INTERACT["safe"]。
## open(time) 门扇绕铰链转到 OPEN_ANGLE（向外、朝 +z 打开）；shake() 输错密码时转盘 / 门左右抖一下。
## @tool：OfficeRoom 是 @tool，编辑器里建房也会建它。

const SIZE := Vector3(0.5, 0.6, 0.5)
const WALL := 0.03          ## 板厚
const GAP := 0.006          ## 门缝
const OPEN_ANGLE := -1.75   ## 门开到的角度（弧度，负 = 朝 +z 向外）
const OPEN_TIME := 0.6
const BODY := Color("5d636a")
const INSIDE := Color("1c1d1f")
const DOOR := Color("6a7178")
const BRASS := Color("b49a5a")

var is_open := false
var usb: Node3D   ## 柜内 U 盘（门开后显示）

var _hinge: Node3D
var _door: Node3D
var _led: StandardMaterial3D
var _tween: Tween


func _ready() -> void:
	name = "Safe"
	_build_body()
	_build_door()
	usb = _box(self, Vector3(0.06, 0.016, 0.022), Vector3(0.02, WALL + 0.008, -0.05), _mat(Color("2a4f8a"), 0.4))
	_box(usb, Vector3(0.02, 0.01, 0.018), Vector3(-0.038, 0.0, 0.0), _mat(Color("c8c8c8"), 0.3, 0.8))
	usb.visible = false


func _build_body() -> void:
	var m := _mat(BODY, 0.5, 0.2)
	var h := SIZE * 0.5
	_box(self, Vector3(SIZE.x, SIZE.y, WALL), Vector3(0, h.y, -h.z + WALL * 0.5), m)          # 背板
	_box(self, Vector3(WALL, SIZE.y, SIZE.z), Vector3(-h.x + WALL * 0.5, h.y, 0), m)          # 左
	_box(self, Vector3(WALL, SIZE.y, SIZE.z), Vector3(h.x - WALL * 0.5, h.y, 0), m)           # 右
	_box(self, Vector3(SIZE.x, WALL, SIZE.z), Vector3(0, SIZE.y - WALL * 0.5, 0), m)          # 顶
	_box(self, Vector3(SIZE.x, WALL, SIZE.z), Vector3(0, WALL * 0.5, 0), m)                   # 底
	_box(self, Vector3(SIZE.x - WALL * 2, SIZE.y - WALL * 2, 0.005),
		Vector3(0, h.y, -h.z + WALL + 0.003), _mat(INSIDE))                                    # 内衬（暗）
	_box(self, Vector3(SIZE.x - WALL * 2, 0.012, SIZE.z - WALL * 2), Vector3(0, h.y, -0.01), _mat(INSIDE))  # 隔板


## 门扇：铰链在左前棱（x = -SIZE.x / 2，z = SIZE.z / 2），门扇向 +x 伸出。
func _build_door() -> void:
	_hinge = Node3D.new()
	_hinge.name = "Hinge"
	_hinge.position = Vector3(-SIZE.x * 0.5 + WALL, 0.0, SIZE.z * 0.5)
	add_child(_hinge)
	_door = Node3D.new()
	_hinge.add_child(_door)
	var w := SIZE.x - WALL * 2.0 - GAP * 2.0
	var hgt := SIZE.y - WALL * 2.0 - GAP * 2.0
	_box(_door, Vector3(w, hgt, 0.025), Vector3(GAP + w * 0.5, SIZE.y * 0.5, -0.0125), _mat(DOOR, 0.45, 0.2))
	_led = _mat(Color("ff3020"))
	_led.emission_enabled = true
	_led.emission_energy_multiplier = 2.5
	_box(_door, Vector3(0.014, 0.014, 0.008), Vector3(GAP + w * 0.82, SIZE.y * 0.62, 0.004), _led)
	_set_led(false)
	var dial := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.045
	cyl.bottom_radius = 0.05
	cyl.height = 0.025
	cyl.radial_segments = 16
	dial.mesh = cyl
	dial.material_override = _mat(BRASS, 0.35, 0.8)
	dial.rotation.x = PI / 2.0
	dial.position = Vector3(GAP + w * 0.5, SIZE.y * 0.56, 0.012)
	_door.add_child(dial)
	_box(_door, Vector3(0.008, 0.02, 0.006), dial.position + Vector3(0, 0.03, 0.014), _mat(Color("e8e2cc")))  # 刻度
	_box(_door, Vector3(0.025, 0.1, 0.03), Vector3(GAP + w * 0.82, SIZE.y * 0.42, 0.015), _mat(BRASS, 0.35, 0.8))


## 开门（time <= 0 立即，读档恢复用）。返回补间（立即时 null）。
func open(time := OPEN_TIME) -> Tween:
	is_open = true
	usb.visible = true
	_set_led(true)
	_kill()
	if time <= 0.0:
		_hinge.rotation.y = OPEN_ANGLE
		return null
	_tween = create_tween()
	_tween.tween_property(_hinge, "rotation:y", OPEN_ANGLE, time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	return _tween


## 关门复位（新开一局）。
func close_now() -> void:
	_kill()
	is_open = false
	usb.visible = false
	_set_led(false)
	_hinge.rotation.y = 0.0
	_door.position = Vector3.ZERO


## 输错密码：门扇左右抖 0.25 s。
func shake() -> void:
	if is_open:
		return
	_kill()
	_tween = create_tween()
	for dx in [0.006, -0.006, 0.004, -0.003, 0.0]:
		_tween.tween_property(_door, "position:x", dx, 0.05)


## 镜头推近查看时对准的点（世界坐标）：门正面中心。
func focus_point() -> Vector3:
	return global_position + Vector3(0.0, SIZE.y * 0.55, SIZE.z * 0.5)


func _set_led(open_: bool) -> void:
	var c := Color("40ff70") if open_ else Color("ff3020")
	_led.albedo_color = c
	_led.emission = c


func _kill() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()


static func _box(p: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	m.mesh = b
	m.material_override = mat
	m.position = pos
	p.add_child(m)
	return m


static func _mat(c: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m
