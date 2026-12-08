@tool
class_name Interactable
extends Area3D
## 房间里可交互的东西（椅子、显示器、门口、文件柜……）：一个只给射线查的 Area3D。
## 玩家（OfficePlayer）站着时从相机中心打 REACH 米射线，只查 LAYER 这一层（collide_with_areas = true、不查实体），
## 命中且 enabled 时 OfficeView 在准星下方显示 prompt（文案键，OfficeText.text 按当前语言取），按 interact（E / 左键）发 interacted。
## enabled = false：射线照样命中，但不显示提示、按 E 无反应（M5 再接的文件柜 / 收音机等先挂上占位）。
## @tool：OfficeRoom 是 @tool，编辑器里建房也会建这些节点，脚本需能在编辑器里跑 setup。

signal interacted

const LAYER := 8                    ## 专用物理层（第 8 层），与墙 / 家具的第 1 层分开
const LAYER_MASK := 1 << (LAYER - 1)

@export var prompt := ""   ## 文案键（data/story/office_text.json，如 prompt_door）
@export var enabled := true
var id := ""   ## 名字（chair / monitor / door / cabinet ……），测试与 OfficeView 按它找


## 建一个盒形交互区：box 是父节点坐标里的 AABB。
static func make(key: String, text_key: String, box: AABB, on := true) -> Interactable:
	var it := Interactable.new()
	it.name = "Interact_" + key
	it.id = key
	it.prompt = text_key
	it.enabled = on
	it.collision_layer = LAYER_MASK
	it.collision_mask = 0
	it.monitoring = false
	it.monitorable = true
	it.position = box.get_center()
	var shape := BoxShape3D.new()
	shape.size = box.size
	var cs := CollisionShape3D.new()
	cs.shape = shape
	it.add_child(cs)
	return it


## 玩家对着它按了交互键；未启用时什么都不做，返回是否触发。
func interact() -> bool:
	if not enabled:
		return false
	interacted.emit()
	return true
