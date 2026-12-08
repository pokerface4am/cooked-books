extends RefCounted
## 灯数预算估算（截图诊断 / 冒烟断言用，不进正式流程）：gl_compatibility 每个物体最多受 8 盏灯
## （rendering/limits/opengl/max_lights_per_object），超出的灯按剔除结果的顺序被丢掉——顺序随相机视锥变化，
## 于是同一个网格换个角度看，受到的灯就不一样（整块忽明忽暗）。
## 估算方式与引擎配对一致：灯的包围盒（OmniLight = 边长 2 × range 的立方体）与网格的世界 AABB 相交，且
## light_cull_mask 与网格 layers 有交集，才算「罩住」。只算显示中（is_visible_in_tree）、能量 > 0 的灯。
## 用 preload 引用（不注册 class_name，免得改全局类缓存）。

const LIMIT := 8


## root 子树里显示中、能量 > 0 的灯。
static func lights_in(root: Node) -> Array[Light3D]:
	var out: Array[Light3D] = []
	for n in root.find_children("*", "Light3D", true, false):
		var l := n as Light3D
		if l.is_visible_in_tree() and l.light_energy > 0.0:
			out.append(l)
	return out


## root 子树里显示中、有网格的 MeshInstance3D。
static func meshes_in(root: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh != null and mi.is_visible_in_tree():
			out.append(mi)
	return out


## 灯的世界包围盒（只支持 Omni / Spot；方向光照全场，返回 null 表示「罩住一切」）。
static func light_box(l: Light3D) -> Variant:
	var r := 0.0
	if l is OmniLight3D:
		r = (l as OmniLight3D).omni_range
	elif l is SpotLight3D:
		r = (l as SpotLight3D).spot_range
	else:
		return null
	return l.global_transform * AABB(Vector3.ONE * -r, Vector3.ONE * r * 2.0)


## 罩住网格 mi 的灯。
static func lights_touching(mi: MeshInstance3D, lights: Array[Light3D]) -> Array[Light3D]:
	var box := mi.global_transform * mi.get_aabb()
	var out: Array[Light3D] = []
	for l in lights:
		if l.light_cull_mask & mi.layers == 0:
			continue
		var lb: Variant = light_box(l)
		if lb == null or (lb as AABB).intersects(box):
			out.append(l)
	return out


## 受灯最多的网格：[网格路径（父名/名）, 灯数]。
static func worst(root: Node) -> Array:
	var lights := lights_in(root)
	var best := ["", 0]
	for mi in meshes_in(root):
		var n := lights_touching(mi, lights).size()
		if n > int(best[1]):
			best = ["%s/%s" % [mi.get_parent().name, mi.name], n]
	return best


## 超过 LIMIT 的网格：[「父名/名：n 盏」……]（冒烟断言用）。
static func over_limit(root: Node) -> PackedStringArray:
	var lights := lights_in(root)
	var out := PackedStringArray()
	for mi in meshes_in(root):
		var n := lights_touching(mi, lights).size()
		if n > LIMIT:
			out.append("%s/%s：%d 盏" % [mi.get_parent().name, mi.name, n])
	return out
