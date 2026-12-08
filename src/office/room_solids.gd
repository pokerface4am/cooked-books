@tool
class_name RoomSolids
extends RefCounted
## 办公室的碰撞体与交互区常量（全部写在这一处）+ 建造函数，OfficeRoom 建房时调 build()。
## 坐标一律世界坐标的 AABB（position = 最小角），来源是 Kenney 模型摆好后量出来的包围盒，家具各边放宽约 2~3 cm。
## 层：墙 / 地板 / 家具 / 门口挡板 = 物理第 1 层（玩家胶囊的 collision_mask）；交互区 = Interactable.LAYER（第 8 层）。
## 窗洞不开洞：整段后墙（门洞右边到右墙）是一个实体盒。门洞用隐形的 DOOR_BLOCK 堵住，向室内多伸出 0.75 m，
## 把半掩的门扇也包进去（门扇没有碰撞体，走到门扇里会穿模）。
## 椅子不在这里建：它会被推开 / 拉回（OfficeRoom.chair），碰撞盒与交互区挂在椅子节点下（CHAIR_BOX 是椅子本地坐标）。

const WORLD_LAYER := 1

## 地板与四面墙。墙厚 0.1，内表面：左右 x = ±3.45，后墙（门窗那面）z = -3.85，背后墙 z = 2.05。
const WALLS: Array[AABB] = [
	AABB(Vector3(-3.5, -0.1, -3.9), Vector3(7.0, 0.1, 6.0)),     # 地板
	AABB(Vector3(-3.55, 0.0, -3.95), Vector3(0.75, 2.7, 0.1)),   # 后墙：门洞左边
	AABB(Vector3(-1.8, 0.0, -3.95), Vector3(5.35, 2.7, 0.1)),    # 后墙：门洞右边到右墙（含窗洞）
	AABB(Vector3(3.45, 0.0, -3.95), Vector3(0.1, 2.7, 6.1)),     # 右墙
	AABB(Vector3(-3.55, 0.0, -3.95), Vector3(0.1, 2.7, 6.1)),    # 左墙
	AABB(Vector3(-3.55, 0.0, 2.05), Vector3(7.1, 2.7, 0.1)),     # 背后墙
]
## 门洞挡板（x ∈ [-2.8, -1.8]，z 到 -3.1）：下班前出不去。
const DOOR_BLOCK := AABB(Vector3(-2.8, 0.0, -3.95), Vector3(1.0, 2.1, 0.85))

## 家具实体盒（玩家不能穿；老板挑站位时也避开它们，见 obstacles()）。
## 同事桌 / 椅 M4b 起向 +z 挪了 0.45 / 0.3：文件柜正面（z = -3.28）到同事桌背面（z = -2.34）留 0.94 m 站位。
const FURNITURE := {
	"desk": AABB(Vector3(-0.77, 0.0, -0.87), Vector3(1.52, 0.8, 0.84)),        # 自己的桌子，前沿 z = -0.03
	"desk2": AABB(Vector3(1.5, 0.0, -2.34), Vector3(1.53, 0.8, 0.84)),         # 同事的桌子（M4b +z 0.45）
	"chair2": AABB(Vector3(1.42, 0.0, -1.42), Vector3(0.9, 1.22, 0.88)),       # 同事的椅子（斜放，M4b +z 0.3）
	"cabinet": AABB(Vector3(2.83, 0.0, -3.82), Vector3(0.64, 1.4, 0.54)),      # 文件柜
	"bookcase": AABB(Vector3(-3.5, 0.0, -3.72), Vector3(0.2, 1.8, 1.74)),      # 左墙两个书柜（大半嵌在墙里）
	"coat_rack": AABB(Vector3(-3.45, 0.0, -3.75), Vector3(0.7, 1.55, 0.7)),    # 衣帽架（脚张得开）
	"plant": AABB(Vector3(-0.75, 0.0, -3.85), Vector3(0.3, 0.8, 0.47)),        # 盆栽
	"trashcan": AABB(Vector3(0.83, 0.0, -0.28), Vector3(0.24, 0.45, 0.27)),    # 碎纸篓
	"safe": AABB(Vector3(-1.72, 0.0, -3.85), Vector3(0.54, 0.62, 0.52)),       # 保险柜（门旁墙角，SafeBox，M5）
}

## 保险柜（SafeBox）底面中心：门洞右边（x -1.8）往右 0.35 m、贴后墙。老板进门的路线在 x ≈ -2.2，离柜体 0.5 m 以上。
const SAFE_POS := Vector3(-1.45, 0.0, -3.6)

## 椅子：CHAIR_HOME 是坐着时椅子中心（地面），起身时推到 CHAIR_PUSHED；CHAIR_BOX 是椅子本地坐标的包围盒。
const CHAIR_HOME := Vector3(0.0, 0.0, 0.72)
const CHAIR_PUSHED := Vector3(0.0, 0.0, 1.25)
const CHAIR_BOX := AABB(Vector3(-0.35, 0.0, -0.33), Vector3(0.7, 1.25, 0.66))

## 交互区：id → [AABB, 提示文案键（data/story/office_text.json）, 启用]。椅子 / 显示器由 OfficeRoom 自己挂（需要椅子节点 / MONITOR_BOX）。
## 线索锚点（data/story/clues.json 的 anchor）：desk_note / trashcan / radio / cabinet（上两层抽屉，传真）/
## cabinet_lower（最下层抽屉，合同）/ colleague_desk / safe。它们默认停用，ClueDirector 按季启用并改提示文案。
## 墙上报表的交互区由 WallReports 自己挂（每个槽位一个）。enabled = false：射线照样命中，但不显示提示。
const INTERACT := {
	"door": [AABB(Vector3(-2.85, 0.0, -3.95), Vector3(1.1, 2.2, 0.95)), "prompt_door", true],
	"desk_note": [AABB(Vector3(0.16, 0.74, -0.35), Vector3(0.22, 0.08, 0.22)), "prompt_inspect", false],
	"cabinet": [AABB(Vector3(2.82, 0.47, -3.83), Vector3(0.66, 0.89, 0.58)), "prompt_inspect", false],
	"cabinet_lower": [AABB(Vector3(2.82, 0.0, -3.83), Vector3(0.66, 0.47, 0.6)), "prompt_inspect", false],
	"colleague_desk": [AABB(Vector3(1.5, 0.0, -2.35), Vector3(1.55, 1.25, 0.86)), "prompt_inspect", false],
	"trashcan": [AABB(Vector3(0.82, 0.0, -0.29), Vector3(0.26, 0.5, 0.29)), "prompt_inspect", false],
	"radio": [AABB(Vector3(2.93, 1.34, -3.65), Vector3(0.5, 0.35, 0.3)), "prompt_listen", false],
	"safe": [AABB(Vector3(-1.73, 0.0, -3.86), Vector3(0.56, 0.64, 0.55)), "prompt_safe", false],
	"bookcase": [AABB(Vector3(-3.46, 0.0, -3.72), Vector3(0.2, 1.8, 1.74)), "prompt_m5", false],
}

## 老板可站的区域（房间内表面各边退 0.4 m），xz 平面。
const WALK_AREA := Rect2(Vector2(-3.05, -3.45), Vector2(6.1, 5.1))


## 建全部墙 / 挡板 / 家具碰撞体与交互区（挂到 p 下），返回 id → Interactable。
static func build(p: Node3D) -> Dictionary:
	for b in WALLS:
		add_solid(p, b, "Wall")
	add_solid(p, DOOR_BLOCK, "DoorBlock")
	for k in FURNITURE:
		add_solid(p, FURNITURE[k], "Solid_" + k)
	var out := {}
	for k in INTERACT:
		var d: Array = INTERACT[k]
		var it := Interactable.make(k, d[1], d[0], d[2])
		p.add_child(it)
		out[k] = it
	return out


## 一个盒形 StaticBody3D（第 1 层），box 是父节点坐标里的 AABB。
static func add_solid(p: Node3D, box: AABB, label: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = WORLD_LAYER
	body.collision_mask = 0
	body.position = box.get_center()
	var shape := BoxShape3D.new()
	shape.size = box.size
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	p.add_child(body)
	return body


## 老板挑站位要避开的盒子（xz 平面）：全部家具 + 椅子当前位置（chair_pos 是椅子中心）。
static func obstacles(chair_pos: Vector3) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for k in FURNITURE:
		out.append(flat(FURNITURE[k]))
	var c := CHAIR_BOX
	c.position += chair_pos
	out.append(flat(c))
	return out


static func flat(b: AABB) -> Rect2:
	return Rect2(Vector2(b.position.x, b.position.z), Vector2(b.size.x, b.size.z))
