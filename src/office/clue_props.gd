class_name ClueProps
extends RefCounted
## 线索物件的 3D 小道具与「纸」纹理（程序生成，不要求真能读）：
##   纸 = PlaneMesh（默认法线朝上，平放在桌面 / 柜子上；竖着的绕 x 转 90° 朝 +z）贴 paper_texture(kind)：
##        底色按种类（便签黄、传真热敏纸灰白、信纸白、合同白 + 红章），顶部一条深色标题带 + 几条灰线当正文。
##   收音机 = 一颗红色发光的小指示灯（有新闻时亮）；保险柜 = SafeBox 本体（常在，只启用交互区）；墙上报表由 WallReports 管。
## PROPS：锚点（交互区名）→ [位置, 尺寸 Vector2, 欧拉角, 种类]。FOCUS：查看时镜头对准的点（世界坐标），
## DIST：镜头停在离它多远（米）。坐标都是世界坐标，量自 room_builder.gd 的摆位。

const PROPS := {
	"desk_note": [Vector3(0.27, 0.7715, -0.24), Vector2(0.075, 0.075), Vector3(0.0, 0.35, 0.0), "note"],
	"trashcan": [Vector3(0.95, 0.44, -0.15), Vector2(0.12, 0.085), Vector3(0.55, 0.7, 0.25), "note"],
	"cabinet": [Vector3(3.05, 0.83, -3.283), Vector2(0.16, 0.11), Vector3(PI / 2.0 - 0.12, 0.0, 0.04), "fax"],
	"cabinet_lower": [Vector3(3.17, 0.462, -3.27), Vector2(0.22, 0.06), Vector3(0.0, 0.05, 0.0), "contract"],
	"colleague_desk": [Vector3(2.55, 0.7712, -1.86), Vector2(0.21, 0.29), Vector3(0.0, -0.35, 0.0), "letter"],
}
const RADIO_LED := Vector3(3.02, 1.47, -3.36)
const FOCUS := {
	"desk_note": Vector3(0.27, 0.77, -0.24),
	"trashcan": Vector3(0.95, 0.42, -0.15),
	"cabinet": Vector3(3.05, 0.83, -3.28),
	"cabinet_lower": Vector3(3.15, 0.45, -3.27),
	"colleague_desk": Vector3(2.55, 0.77, -1.86),
	"radio": Vector3(3.15, 1.5, -3.45),
}
const DIST := {"desk_note": 0.45, "trashcan": 0.5, "colleague_desk": 0.6, "radio": 0.7, "safe": 0.85,
	"wall_reports": 0.75}
const DEFAULT_DIST := 0.55
const TEX_SIZE := Vector2i(48, 64)
const BASE_COLORS := {"note": Color("f2dc6e"), "fax": Color("e4e1d6"), "letter": Color("f1eee4"),
	"contract": Color("efe8d2"), "report": Color("f1eee4")}

static var _tex_cache := {}


## 建全部线索道具（挂到 p 下，初始隐藏），返回 锚点 → Node3D。
static func build(p: Node) -> Dictionary:
	var out := {}
	for anchor in PROPS:
		var d: Array = PROPS[anchor]
		out[anchor] = paper(p, d[0], d[1], d[2], d[3])
	var led := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = Vector3(0.018, 0.018, 0.01)
	led.mesh = b
	var m := StandardMaterial3D.new()
	m.albedo_color = Color("ff3020")
	m.emission_enabled = true
	m.emission = Color("ff2a1a")
	m.emission_energy_multiplier = 3.0
	led.material_override = m
	led.position = RADIO_LED
	led.name = "Clue_radio"
	p.add_child(led)
	out["radio"] = led
	for k in out:
		(out[k] as Node3D).visible = false
	return out


## 一张纸：PlaneMesh（size = 宽 × 长），欧拉角 rot，贴 kind 的纸纹理、双面、不投影。
static func paper(p: Node, pos: Vector3, size: Vector2, rot: Vector3, kind: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = size
	mi.mesh = pm
	var m := StandardMaterial3D.new()
	m.albedo_texture = paper_texture(kind)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.roughness = 0.95
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = pos
	mi.rotation = rot
	mi.name = "Clue_" + kind
	p.add_child(mi)
	return mi


## 程序生成的纸纹理（按种类缓存）：底色 + 标题带 + 正文灰线（便签只有几行手写线）+ 合同的红章。
static func paper_texture(kind: String) -> ImageTexture:
	if _tex_cache.has(kind):
		return _tex_cache[kind]
	var img := paper_image(kind, TEX_SIZE)
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[kind] = tex
	return tex


static func paper_image(kind: String, sz: Vector2i) -> Image:
	var img := Image.create(sz.x, sz.y, false, Image.FORMAT_RGBA8)
	var base: Color = BASE_COLORS.get(kind, Color("f1eee4"))
	img.fill(base)
	var ink := Color("2c2a30")
	var line := base.darkened(0.35)
	var margin := maxi(3, sz.x / 10)
	if kind != "note":
		img.fill_rect(Rect2i(margin, margin, sz.x - margin * 2, maxi(2, sz.y / 14)), ink)
	var y := margin + sz.y / 8
	var i := 0
	while y < sz.y - margin:
		var w := sz.x - margin * 2 - (i * 7 % 11) * sz.x / 40
		img.fill_rect(Rect2i(margin, y, w, 1), ink if kind == "note" else line)
		y += maxi(3, sz.y / 12) if kind == "note" else maxi(3, sz.y / 16)
		i += 1
	if kind == "contract":
		_stamp(img, Vector2i(sz.x - margin * 3, sz.y - margin * 3), maxi(4, sz.x / 7))
	return img


## 红色圆章（空心圆环）。
static func _stamp(img: Image, c: Vector2i, r: int) -> void:
	var red := Color("b02a24")
	for yy in range(-r, r + 1):
		for xx in range(-r, r + 1):
			var d := sqrt(float(xx * xx + yy * yy))
			var p := c + Vector2i(xx, yy)
			if d <= r and d >= r - 1.6 and Rect2i(Vector2i.ZERO, img.get_size()).has_point(p):
				img.set_pixelv(p, red)


static func focus_of(anchor: String) -> Vector3:
	return FOCUS.get(anchor, Vector3.ZERO)


static func dist_of(anchor: String) -> float:
	return float(DIST.get(anchor, DEFAULT_DIST))
