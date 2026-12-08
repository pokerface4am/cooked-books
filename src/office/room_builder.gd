@tool
class_name OfficeRoom
extends Node3D
## 夜景办公室的静态几何：墙/地/顶/窗/走廊用盒子拼，家具用 Kenney Furniture Kit（CC0）。
## 尺寸与摆位照 prototype/office-3d.html：房间 7×6×2.7，后墙 z=-3.9，门洞 x∈[-2.8,-1.8]，
## 窗洞 x∈[0.1,2.3]、y∈[1.0,2.3]；桌面中心 (0,0.77,-0.45)，CRT 屏幕见 SCREEN_CENTER / SCREEN_SIZE。
## @tool：在编辑器里打开 office.tscn 也能看到房间（生成的子节点不写回 tscn）。
## 碰撞：墙 / 地板 / 家具 / 门口挡板与交互区的常量和建造都在 RoomSolids（room_solids.gd）；本文件只多建一把
## 玩家的椅子（chair，起身时被推开）和挂在显示器上的交互区。重建时整棵 _gen 先 free，所以不会重复建碰撞体。

const FURN := "res://assets/3d/furniture/"
const CRT_LAYER := 2       # CRT 机壳单放一层，屏幕绿光（只照第 1 层）不把机壳染绿
const KENNEY_SCALE := 2.0  # Furniture Kit 约半比例（门高 1.01），统一放大 2 倍
const DOOR_AJAR := -0.8    # 门半掩（弧度，负值朝室内开），留出走廊暖光
## 左墙两个书柜的正面 x。Kenney 书柜原点就在正面、柜体朝 -x 全在墙里，室内只露出正面那一圈木框。
## 左墙内表面是 x = -3.45：正面放在 -3.45 时与墙面严格共面 → 深度冲突（z-fighting），木框边缘随视角出现条纹状
## 亮噪点、换个角度又是实色（2026-10-17 排查：关抖动 / 关阴影 / 关道具灯 / 关 MSAA 都仍闪，让开 1 cm 即消失）。
## 往室内让 1 cm：仍在墙裙前沿（-3.43）之后，0.9 m 以下照旧被墙裙挡住，画面与原来一致。
const BOOKCASE_FRONT_X := -3.44
## CRT 屏幕面（office.tscn 的 Screen 四边形）：中心与尺寸。16:9，与 2D 界面同比例；office.gd 据此算坐下机位。
const SCREEN_CENTER := Vector3(0.0, 1.0, -0.403)
const SCREEN_SIZE := Vector2(0.40, 0.225)
## 整台显示器的包围盒（准星射线检测用，不走物理引擎）。
const MONITOR_BOX := AABB(Vector3(-0.25, 0.77, -0.86), Vector3(0.5, 0.40, 0.46))

const WALL := Color("6f6b5e")
const WALL_DARK := Color("4a473f")
const CEIL := Color("8a8678")
const FLOOR := Color("3a3632")
const FRAME := Color("2b241c")
const HALL_WALL := Color("8a7a62")

var door: Node3D  ## 门扇（Kenney doorway 里的 door 子节点），office.gd 用来开关门
var chair: Node3D  ## 玩家的椅子（原点 = 椅子中心落地点），起身时 office.gd 把它推到 RoomSolids.CHAIR_PUSHED
var interactables := {}  ## id → Interactable（chair / monitor / door / cabinet ……）
var safe: SafeBox  ## 门旁墙角的保险柜（M5，ClueDirector 开门 / 抖动）
## 走动顶灯（WalkLights.CEILING）正上方那块日光灯盘的材质：自发光，强度由 WalkLights 随灯淡入淡出（坐着时为 0）。
var lamp_mat: StandardMaterial3D

var _mats := {}
var _chair_tween: Tween
var _door_tween: Tween


func _ready() -> void:
	for c in get_children():
		if c.name == "_gen":
			c.free()
	var root := Node3D.new()
	root.name = "_gen"
	add_child(root)
	_build_shell(root)
	_build_window(root)
	_build_hall(root)
	_build_desk(root)
	_build_furniture(root)
	interactables = RoomSolids.build(root)
	safe = SafeBox.new()
	safe.position = RoomSolids.SAFE_POS
	root.add_child(safe)
	_build_chair(root)
	var mon := Interactable.make("monitor", "prompt_sit", MONITOR_BOX)
	root.add_child(mon)
	interactables["monitor"] = mon


# ---------------- 房间壳 ----------------

func _build_shell(p: Node3D) -> void:
	_box(p, Vector3(7.0, 0.1, 6.0), Vector3(0, -0.05, -0.9), _floor_mat())
	_box(p, Vector3(7.0, 0.1, 6.0), Vector3(0, 2.75, -0.9), _mat(CEIL))
	var w := _mat(WALL)
	# 后墙：门洞 x∈[-2.8,-1.8] y<2.1；窗洞 x∈[0.1,2.3] y∈[1.0,2.3]
	_box(p, Vector3(0.7, 2.7, 0.1), Vector3(-3.15, 1.35, -3.9), w)
	_box(p, Vector3(1.0, 0.6, 0.1), Vector3(-2.3, 2.4, -3.9), w)
	_box(p, Vector3(1.9, 2.7, 0.1), Vector3(-0.85, 1.35, -3.9), w)
	_box(p, Vector3(2.2, 1.0, 0.1), Vector3(1.2, 0.5, -3.9), w)
	_box(p, Vector3(2.2, 0.4, 0.1), Vector3(1.2, 2.5, -3.9), w)
	_box(p, Vector3(1.2, 2.7, 0.1), Vector3(2.9, 1.35, -3.9), w)
	_box(p, Vector3(0.1, 2.7, 6.0), Vector3(3.5, 1.35, -0.9), w)
	_box(p, Vector3(0.1, 2.7, 6.0), Vector3(-3.5, 1.35, -0.9), w)
	_box(p, Vector3(7.0, 2.7, 0.1), Vector3(0, 1.35, 2.1), w)
	# 墙裙与腰线：下半截深一点，打破大面积平墙
	var dark := _mat(WALL_DARK)
	_box(p, Vector3(0.7, 0.9, 0.02), Vector3(-3.15, 0.45, -3.84), dark)
	_box(p, Vector3(1.9, 0.9, 0.02), Vector3(-0.85, 0.45, -3.84), dark)
	_box(p, Vector3(2.2, 0.9, 0.02), Vector3(1.2, 0.45, -3.84), dark)
	_box(p, Vector3(1.2, 0.9, 0.02), Vector3(2.9, 0.45, -3.84), dark)
	_box(p, Vector3(0.02, 0.9, 6.0), Vector3(3.44, 0.45, -0.9), dark)
	_box(p, Vector3(0.02, 0.9, 6.0), Vector3(-3.44, 0.45, -0.9), dark)
	var rail := _mat(FRAME, 0.6)
	_box(p, Vector3(0.7, 0.04, 0.04), Vector3(-3.15, 0.9, -3.83), rail)
	_box(p, Vector3(1.9, 0.04, 0.04), Vector3(-0.85, 0.9, -3.83), rail)
	_box(p, Vector3(2.2, 0.04, 0.04), Vector3(1.2, 0.9, -3.83), rail)
	_box(p, Vector3(1.2, 0.04, 0.04), Vector3(2.9, 0.9, -3.83), rail)
	_box(p, Vector3(0.04, 0.04, 6.0), Vector3(3.43, 0.9, -0.9), rail)
	_box(p, Vector3(0.04, 0.04, 6.0), Vector3(-3.43, 0.9, -0.9), rail)
	# 墙上：门与窗之间一块软木板（M5 打印报表钉在上面，见 WallReports）、右墙日历（纸）
	_box(p, Vector3(1.76, 0.46, 0.012), Vector3(-0.86, 1.6, -3.844), _mat(Color("6e5236")))
	_box(p, Vector3(1.8, 0.03, 0.02), Vector3(-0.86, 1.845, -3.84), rail)
	_box(p, Vector3(1.8, 0.03, 0.02), Vector3(-0.86, 1.355, -3.84), rail)
	var paper := _mat(Color("e8e2cc"))
	_box(p, Vector3(0.02, 0.6, 0.45), Vector3(3.44, 1.7, -1.6), paper)
	_box(p, Vector3(0.02, 0.4, 0.5), Vector3(3.44, 1.65, -2.6), _mat(Color("c9b98f")))
	# 日光灯盘（吸顶）：z = -1.4 那块在走动顶灯正上方，WALK 时随灯发光（lamp_mat）；另一块常关
	lamp_mat = _mat(Color("b8b6ac"), 0.5).duplicate() as StandardMaterial3D
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color("ffe3b8")
	lamp_mat.emission_energy_multiplier = 0.0
	_box(p, Vector3(1.2, 0.05, 0.32), Vector3(0, 2.68, -1.4), lamp_mat).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_box(p, Vector3(1.2, 0.05, 0.32), Vector3(0, 2.68, -3.0), _mat(Color("b8b6ac"), 0.5))


# ---------------- 窗、百叶、窗外夜景 ----------------

func _build_window(p: Node3D) -> void:
	var fr := _mat(FRAME, 0.7)
	_box(p, Vector3(2.3, 0.06, 0.2), Vector3(1.2, 0.99, -3.84), fr)
	_box(p, Vector3(2.3, 0.06, 0.14), Vector3(1.2, 2.31, -3.9), fr)
	_box(p, Vector3(0.06, 1.38, 0.14), Vector3(0.08, 1.65, -3.9), fr)
	_box(p, Vector3(0.06, 1.38, 0.14), Vector3(2.32, 1.65, -3.9), fr)
	_box(p, Vector3(0.04, 1.3, 0.04), Vector3(1.2, 1.65, -3.92), fr)
	# 百叶：半开，斜片把窗外蓝光切成条
	var slat := _mat(Color("d9d4c2"), 0.8)
	for i in 14:
		var m := _box(p, Vector3(2.2, 0.008, 0.07), Vector3(1.2, 1.06 + i * 0.088, -3.8), slat)
		m.rotation.x = 0.4
	_box(p, Vector3(2.24, 0.04, 0.08), Vector3(1.2, 2.27, -3.8), slat)
	# 远景板：离窗 4 米，有视差
	var city := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(14.0, 7.0)
	city.mesh = q
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/window_city.gdshader")
	city.material_override = sm
	city.position = Vector3(1.5, 1.2, -8.0)
	city.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.add_child(city)


# ---------------- 门外走廊 ----------------

func _build_hall(p: Node3D) -> void:
	var hw := _mat(HALL_WALL)
	_box(p, Vector3(2.8, 0.1, 1.8), Vector3(-2.3, -0.05, -4.85), _mat(Color("4a3e30")))
	_box(p, Vector3(2.8, 0.1, 1.8), Vector3(-2.3, 2.75, -4.85), _mat(Color("6a604e")))
	_box(p, Vector3(2.8, 2.7, 0.1), Vector3(-2.3, 1.35, -5.75), hw)
	_box(p, Vector3(0.1, 2.7, 1.8), Vector3(-3.7, 1.35, -4.85), hw)
	_box(p, Vector3(0.1, 2.7, 1.8), Vector3(-0.9, 1.35, -4.85), hw)
	# 走廊吸顶灯（自发光）
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color("ffd9a0")
	glow.emission_enabled = true
	glow.emission = Color("ffc070")
	glow.emission_energy_multiplier = 2.5
	var lamp := _box(p, Vector3(0.5, 0.06, 0.2), Vector3(-2.3, 2.66, -5.0), glow)
	lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 门框 + 门（Kenney doorway，门扇绕铰链转）
	var dw := _prop(p, "doorway", Vector3(-2.79, 0.0, -3.81), 0.0, 2.06)
	door = dw.find_child("door", true, false) as Node3D
	if door != null:
		door.rotation.y = DOOR_AJAR


# ---------------- 自己的桌子 ----------------

func _build_desk(p: Node3D) -> void:
	# Kenney desk：原点在左后角，前面朝 +z；放大 2 倍后 1.47×0.77×0.78
	_tint(_prop(p, "desk", Vector3(-0.724, 0.0, -0.08), 0.0, KENNEY_SCALE), 0.5)
	# CRT（盒子拼：Kenney 套件里只有平板显示器）。屏幕面 16:9（SCREEN_SIZE），坐下时 2D 界面正好盖住它，
	# 黑色前框（bezel）每边宽 1.5 cm、米色机壳再宽 3.5 cm，坐下视角里两者都看得见。
	var beige := _mat(Color("b9b3a0"), 0.6)
	_box(p, Vector3(0.12, 0.03, 0.12), Vector3(0, 0.78, -0.62), _mat(Color("8f8a7a")))
	var bezel := _mat(Color("2a2a26"), 0.5)
	var bz := SCREEN_SIZE + Vector2(0.03, 0.03)
	var shell: Array[MeshInstance3D] = [
		_box(p, Vector3(0.50, 0.34, 0.30), Vector3(0, 0.995, -0.56), beige),
		_box(p, Vector3(0.40, 0.28, 0.16), Vector3(0, 0.99, -0.78), beige),
		_box(p, Vector3(0.30, 0.05, 0.28), Vector3(0, 0.80, -0.62), beige),
		_box(p, Vector3(bz.x, bz.y, 0.01), Vector3(SCREEN_CENTER.x, SCREEN_CENTER.y, -0.409), bezel),
	]
	for m in shell:
		m.layers = CRT_LAYER
	_box(p, Vector3(0.03, 0.015, 0.01), Vector3(0.19, 0.848, -0.409), _emit(Color("3cff6a"), 1.5))
	# 键盘、鼠标、杯子、纸、文件夹
	_prop(p, "computerKeyboard", Vector3(-0.21, 0.768, -0.06), 0.0, 1.5)
	_prop(p, "computerMouse", Vector3(0.36, 0.768, -0.1), 0.0, 1.5)
	var mug := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.045
	cyl.bottom_radius = 0.04
	cyl.height = 0.1
	cyl.radial_segments = 10
	mug.mesh = cyl
	mug.material_override = _mat(Color("e0e0e0"), 0.4)
	mug.position = Vector3(-0.5, 0.82, -0.25)
	p.add_child(mug)
	var sheet := _mat(Color("efe6cf"))
	for i in 3:
		var s := _box(p, Vector3(0.21, 0.002, 0.3), Vector3(0.5 + i * 0.04, 0.770 + i * 0.002, -0.38), sheet)
		s.rotation.y = 0.2 * i - 0.3
	_box(p, Vector3(0.24, 0.03, 0.32), Vector3(-0.42, 0.785, -0.6), _mat(Color("6b2a2a")))
	# 台灯（灯罩不投影，否则灯泡被自己罩住）
	var lamp := _prop(p, "lampRoundTable", Vector3(-0.62, 0.768, -0.62), 0.6, 1.3)
	_no_shadow(lamp)
	_prop(p, "trashcan", Vector3(0.95, 0.0, -0.15), 0.0, 1.0)


## 玩家的椅子：Kenney chairDesk 转 180°（面朝桌子），模型原点在一角，所以偏移半个包围盒让节点原点落在椅子中心。
## 碰撞盒与交互区挂在椅子节点下，推开 / 拉回时一起动。
func _build_chair(p: Node3D) -> void:
	chair = Node3D.new()
	chair.name = "Chair"
	chair.position = RoomSolids.CHAIR_HOME
	p.add_child(chair)
	_tint(_prop(chair, "chairDesk", Vector3(0.335, 0.0, -0.314), PI, KENNEY_SCALE), 0.7)
	RoomSolids.add_solid(chair, RoomSolids.CHAIR_BOX, "Solid_chair")
	var it := Interactable.make("chair", "prompt_sit", RoomSolids.CHAIR_BOX.grow(0.03))
	chair.add_child(it)
	interactables["chair"] = it


## 椅子补间到 to（time <= 0 立即）；起身推开 / 回座拉回 / 回标题复位时 office.gd 调。
func move_chair(to: Vector3, time: float) -> void:
	if chair == null:
		return
	if _chair_tween != null and _chair_tween.is_valid():
		_chair_tween.kill()
	if time <= 0.0:
		chair.position = to
		return
	_chair_tween = create_tween()
	_chair_tween.tween_property(chair, "position", to, time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


## 门扇补间到 angle（弧度，time <= 0 立即）；老板进出 / 事件复位时 office.gd 调。
func swing_door(angle: float, time: float) -> void:
	if door == null:
		return
	if _door_tween != null and _door_tween.is_valid():
		_door_tween.kill()
	if time <= 0.0:
		door.rotation.y = angle
		return
	_door_tween = create_tween()
	_door_tween.tween_property(door, "rotation:y", angle, time).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


# ---------------- 其余家具 ----------------

func _build_furniture(p: Node3D) -> void:
	# 左墙：书柜（前面朝 +x）
	_prop(p, "bookcaseOpen", Vector3(BOOKCASE_FRONT_X, 0.0, -2.9), PI / 2, KENNEY_SCALE)
	_prop(p, "bookcaseClosedDoors", Vector3(BOOKCASE_FRONT_X, 0.0, -2.0), PI / 2, KENNEY_SCALE)
	for i in 4:
		_prop(p, "books", Vector3(-3.35, 0.06 + i * 0.42, -2.82 + (i % 2) * 0.3), PI / 2, KENNEY_SCALE)
	_prop(p, "coatRackStanding", Vector3(-3.1, 0.0, -3.4), 0.3, KENNEY_SCALE)
	# 右侧：同事的空桌（屏幕黑着）。M4b 桌子向 +z 挪 0.45、椅子挪 0.3（标题机位里椅子别太靠近镜头），文件柜正面留出 0.94 m 站位（RoomSolids 同步）
	_tint(_prop(p, "desk", Vector3(1.55, 0.0, -1.55), 0.0, KENNEY_SCALE), 0.5)
	_prop(p, "computerScreen", Vector3(2.08, 0.768, -2.0), 0.0, 1.6)
	_prop(p, "chairDesk", Vector3(2.05, 0.0, -1.4), PI + 0.4, KENNEY_SCALE)
	_prop(p, "cardboardBoxClosed", Vector3(1.7, 0.768, -2.05), 0.4, 1.4)
	# 文件柜（盒子拼，金属绿灰）
	var metal := _mat(Color("5a6b5a"), 0.5, 0.3)
	_box(p, Vector3(0.6, 1.35, 0.5), Vector3(3.15, 0.675, -3.55), metal)
	for i in 3:
		_box(p, Vector3(0.52, 0.38, 0.01), Vector3(3.15, 0.25 + i * 0.42, -3.295), _mat(Color("4c5c4c"), 0.5, 0.3))
		_box(p, Vector3(0.16, 0.025, 0.03), Vector3(3.15, 0.36 + i * 0.42, -3.28), _mat(Color("c8c8c8"), 0.3, 0.8))
	_prop(p, "radio", Vector3(2.95, 1.35, -3.5), -0.2, 1.4)
	_prop(p, "pottedPlant", Vector3(-0.6, 0.0, -3.55), 0.0, 1.2)


# ---------------- 工具 ----------------

func _box(p: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	m.mesh = b
	m.material_override = mat
	m.position = pos
	p.add_child(m)
	return m


func _prop(p: Node3D, file: String, pos: Vector3, rot_y: float, s: float) -> Node3D:
	var packed := load(FURN + file + ".glb") as PackedScene
	if packed == null:
		push_error("OfficeRoom：家具模型加载失败 " + file)
		var empty := Node3D.new()
		p.add_child(empty)
		return empty
	var n := packed.instantiate() as Node3D
	n.position = pos
	n.rotation.y = rot_y
	n.scale = Vector3.ONE * s
	p.add_child(n)
	return n


## 把模型所有表面的材质复制一份并压暗（Kenney 的木色在台灯下太亮）。
func _tint(n: Node, k: float) -> void:
	var mi := n as MeshInstance3D
	if mi != null and mi.mesh != null:
		for i in mi.mesh.get_surface_count():
			var src := mi.get_active_material(i) as BaseMaterial3D
			if src != null:
				var m := src.duplicate() as BaseMaterial3D
				m.albedo_color = src.albedo_color * Color(k, k, k, 1.0)
				mi.set_surface_override_material(i, m)
	for c in n.get_children():
		_tint(c, k)


func _no_shadow(n: Node) -> void:
	if n is GeometryInstance3D:
		(n as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in n.get_children():
		_no_shadow(c)


func _mat(c: Color, rough := 0.9, metal := 0.0) -> StandardMaterial3D:
	var key := "%s/%s/%s" % [c.to_html(), rough, metal]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	_mats[key] = m
	return m


func _emit(c: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m


func _floor_mat() -> StandardMaterial3D:
	# 地毯：低频噪声做明暗斑驳，抖动后才有东西可抖
	var n := FastNoiseLite.new()
	n.frequency = 0.08
	var t := NoiseTexture2D.new()
	t.width = 128
	t.height = 128
	t.seamless = true
	t.noise = n
	var g := Gradient.new()
	g.set_color(0, FLOOR.darkened(0.25))
	g.set_color(1, FLOOR.lightened(0.12))
	t.color_ramp = g
	var m := StandardMaterial3D.new()
	m.albedo_texture = t
	m.uv1_scale = Vector3(6, 6, 6)
	m.uv1_triplanar = true
	m.roughness = 1.0
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	return m
