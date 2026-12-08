class_name ItemProps
extends Node3D
## 道具的 3D 小物件与拾取（2026-10-17 道具系统；RoomSync 建在 World SubViewport 下，按状态 show_items）。
## 3D item props and pick-up. Built by RoomSync under the World SubViewport; shown per RunItems.spawned(state).
##   每种道具一个程序建模的小物件（咖啡杯 = 圆柱、计算器 = 扁盒、修正液 = 小瓶、钥匙 = 扁条、印章 = 方柱、
##   收音机换台 = 收音机上的绿色指示灯、碎纸机 = 碎纸篓旁的小机器盒），自发光 + 小范围 OmniLight（微光，缓慢呼吸），
##   挂一个 Interactable（提示「E 拾取 · 名」，抽屉满时「抽屉满了」），按 E 发 picked(id)，由 RoomSync 发 RunItems.pick。
##   点位 SPOTS 的键 = data/items.json 的 anchor；坐标量自 room_builder.gd / room_solids.gd 的摆位（世界坐标）。
## 射线：道具交互区放在单独的物理层 ITEM_LAYER（不在 Interactable.LAYER 上）。线索的交互区很大（同事桌整张、碎纸篓
##   整个），玩家的射线会先打到它们，道具就点不到；所以本节点在玩家之后（process_physics_priority 更大）沿同一条视线
##   只查道具层，打中显示中的道具就把 OfficePlayer.aim_target 换成它（道具优先；不改 player.gd）。
##   隐藏的道具 collision_layer = 0，射线打不到。
## 提示文案：Interactable.prompt 是 OfficeText 的键；道具名在 items.json，不改 office_text.json，所以把
##   「item_pick_<id>」「item_drawer_full」两类 {zh, en} 条目注入 OfficeText 的表（模板来自 UIStrings 两张表），切语言照常生效。

signal picked(id: String)

const ITEM_LAYER := 9
const ITEM_MASK := 1 << (ITEM_LAYER - 1)
const MARGIN := 0.05      ## 交互区比物件各边大这么多（好瞄）
const GLOW_RANGE := 0.45
const GLOW_ENERGY := 0.6
const PULSE_HZ := 0.6
const FULL_KEY := "item_drawer_full"
## anchor → [位置（物件中心，世界坐标）, 形状 "cyl" / "box", 尺寸（cyl: x = 半径、y = 高）, 颜色, 发光色]
const SPOTS := {
	"colleague_desk": [Vector3(2.85, 0.815, -1.78), "cyl", Vector3(0.035, 0.09, 0.0), Color("d9c8a8"), Color("ffcf80")],
	"bookcase": [Vector3(-3.38, 0.912, -3.45), "box", Vector3(0.08, 0.02, 0.12), Color("3c3c40"), Color("9fe0a0")],
	"desk_drawer": [Vector3(-0.66, 0.80, -0.36), "cyl", Vector3(0.015, 0.06, 0.0), Color("f4f4ee"), Color("ffffff")],
	"coat_rack": [Vector3(-3.03, 1.30, -3.40), "box", Vector3(0.015, 0.075, 0.025), Color("d4b14a"), Color("ffd760")],
	"safe_side": [Vector3(-1.35, 0.66, -3.55), "box", Vector3(0.04, 0.07, 0.04), Color("9e2b25"), Color("ff6050")],
	"radio": [Vector3(3.10, 1.47, -3.36), "box", Vector3(0.018, 0.018, 0.01), Color("40ff70"), Color("30ff60")],
	"trashcan": [Vector3(1.22, 0.065, -0.15), "box", Vector3(0.2, 0.13, 0.13), Color("4a4f55"), Color("a0c8ff")],
}

var _player: OfficePlayer = null
var _nodes := {}          ## 道具 id → Node3D（物件 + 灯 + 交互区）
var _its := {}            ## 道具 id → Interactable
var _lights: Array[OmniLight3D] = []
var _t := 0.0


func setup(player: OfficePlayer) -> void:
	name = "Items"
	_player = player
	process_physics_priority = 100   # 在 OfficePlayer（0）之后：它算完 aim_target 我们再看道具
	for id in Items.shared().ids:
		var anchor := Items.shared().anchor(id)
		if not SPOTS.has(anchor):
			push_error("ItemProps：道具 %s 的点位 %s 没有坐标" % [id, anchor])
			continue
		_build(id, SPOTS[anchor])
	show_items(PackedStringArray(), false)


## 显示 ids 里的道具（其余隐藏、射线打不到）；full = 抽屉满了（提示换成「抽屉满了」，按 E 不拾取）。
func show_items(ids: PackedStringArray, full: bool) -> void:
	ensure_prompts()
	for id in _nodes:
		var on := ids.has(id)
		(_nodes[id] as Node3D).visible = on
		var it: Interactable = _its[id]
		it.collision_layer = ITEM_MASK if on else 0
		it.enabled = on
		it.prompt = FULL_KEY if full else "item_pick_" + id
	if _player != null and _player.aim_target != null and _its.values().has(_player.aim_target) \
			and not _player.aim_target.enabled:
		_player.aim_target = null


## 现在显示着的道具 id（冒烟测试用）。
func shown() -> PackedStringArray:
	var out := PackedStringArray()
	for id in _nodes:
		if (_nodes[id] as Node3D).visible:
			out.append(id)
	return out


func node_of(id: String) -> Node3D:
	return _nodes.get(id) as Node3D


func interactable(id: String) -> Interactable:
	return _its.get(id) as Interactable


## 站在哪、朝哪看能对准这件道具（冒烟测试 / 截图用）：[胶囊位置, yaw, pitch]。从「朝房间中心」开始每 45° 试一个方向、
## 由近到远试几个距离，取第一个胶囊（半径 RADIUS）不压家具、在房间里的站位。找不到返回 []。
## Where to stand and look to aim at an item (tests / screenshots): [body position, yaw, pitch]; [] if none fits.
func aim_pose(id: String) -> Array:
	var spot: Array = SPOTS.get(Items.shared().anchor(id), [])
	if spot.is_empty():
		return []
	var target: Vector3 = spot[0]
	var base := atan2(-target.x, -1.0 - target.z)
	for dist in [0.8, 1.1, 1.4]:
		for k in 8:
			var a := base + PI / 4.0 * float((k + 1) / 2) * (1.0 if k % 2 == 1 else -1.0)
			var eye := Vector3(target.x + sin(a) * dist, OfficePlayer.EYE, target.z + cos(a) * dist)
			if _free(Vector2(eye.x, eye.z)):
				var rot := OfficePlayer.look_rotation(eye, target)
				return [Vector3(eye.x, 0.0, eye.z), rot.y, rot.x]
	return []


static func _free(p: Vector2) -> bool:
	var r := OfficePlayer.RADIUS
	if not RoomSolids.WALK_AREA.grow(0.1).has_point(p):
		return false
	for k in RoomSolids.FURNITURE:
		if RoomSolids.flat(RoomSolids.FURNITURE[k]).grow(r).has_point(p):
			return false
	return not RoomSolids.flat(AABB(RoomSolids.CHAIR_PUSHED + RoomSolids.CHAIR_BOX.position, RoomSolids.CHAIR_BOX.size)) 		.grow(r).has_point(p)


## 道具的提示文案注入 OfficeText 的表（见文件头）；OfficeText 重新读文件后再调一次即可。
static func ensure_prompts() -> void:
	var zh: Dictionary = UIStrings.T_ZH
	var en: Dictionary = UIStrings.T_EN
	var db := Items.shared()
	for id in db.ids:
		OfficeText._data["item_pick_" + id] = {"zh": String(zh["item_pick_prompt"]) % db.item_name(id, "zh"),
			"en": String(en["item_pick_prompt"]) % db.item_name(id, "en")}
	OfficeText._data[FULL_KEY] = {"zh": zh["item_drawer_full"], "en": en["item_drawer_full"]}


func _physics_process(_delta: float) -> void:
	if _player == null or not _player.active or _player.busy or _player.stance != OfficePlayer.Stance.WALK:
		return
	var cam := _player.camera()
	var from := cam.global_position
	var q := PhysicsRayQueryParameters3D.create(from, from - cam.global_basis.z * OfficePlayer.REACH, ITEM_MASK)
	q.collide_with_areas = true
	q.collide_with_bodies = false
	var it := get_world_3d().direct_space_state.intersect_ray(q).get("collider") as Interactable
	if it != null and it.enabled:
		_player.aim_target = it


func _process(delta: float) -> void:
	_t += delta
	var k := 0.75 + 0.25 * sin(_t * TAU * PULSE_HZ)
	for l in _lights:
		l.light_energy = GLOW_ENERGY * k


func _build(id: String, spot: Array) -> void:
	var root := Node3D.new()
	root.name = "Item_" + id
	add_child(root)
	var pos: Vector3 = spot[0]
	var size: Vector3 = spot[2]
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = _mesh(String(spot[1]), size)
	var m := StandardMaterial3D.new()
	m.albedo_color = spot[3]
	m.emission_enabled = true
	m.emission = spot[4]
	m.emission_energy_multiplier = 0.6 if id != "radio" else 3.0
	m.roughness = 0.5
	mi.material_override = m
	mi.position = pos
	root.add_child(mi)
	var light := OmniLight3D.new()
	light.name = "Glow"
	light.light_color = spot[4]
	light.omni_range = GLOW_RANGE
	light.light_energy = GLOW_ENERGY
	light.shadow_enabled = false
	light.position = pos + Vector3(0.0, 0.08, 0.0)
	root.add_child(light)
	_lights.append(light)
	var half := _extent(String(spot[1]), size) * 0.5 + Vector3.ONE * MARGIN
	var it := Interactable.make("item_" + id, "item_pick_" + id, AABB(pos - half, half * 2.0), false)
	it.collision_layer = 0
	it.interacted.connect(_on_interacted.bind(id))
	root.add_child(it)
	_nodes[id] = root
	_its[id] = it


func _on_interacted(id: String) -> void:
	picked.emit(id)


static func _mesh(kind: String, size: Vector3) -> Mesh:
	if kind == "cyl":
		var c := CylinderMesh.new()
		c.top_radius = size.x
		c.bottom_radius = size.x * 0.9
		c.height = size.y
		c.radial_segments = 10
		return c
	var b := BoxMesh.new()
	b.size = size
	return b


static func _extent(kind: String, size: Vector3) -> Vector3:
	return Vector3(size.x * 2.0, size.y, size.x * 2.0) if kind == "cyl" else size
