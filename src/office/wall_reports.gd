class_name WallReports
extends Node3D
## 窗边墙面（后墙门洞与窗洞之间）的打印报表：最多 MAX 张，从左到右按时间排，新来的挤掉最旧的。
## 每张 = A4 横版比例的 Quad（贴本季表格快照）+ 下方一个 Label3D「Q%d · 利润」+ 一个交互区（id "report_i"，
## 第 i 个槽位；没贴报表的槽位停用）。Quad / Label3D 只是贴在墙面前 1~2 cm 的网格，没有碰撞体；交互区在 Interactable
## 专用层（第 8 层），玩家胶囊只碰第 1 层，所以和墙 / 家具的碰撞互不影响。
## 记录 records：[{season: int（season_idx）, profit: float, path: "user://reports/q{季号}.png"}]，季号 = season_idx + 1。
## pin() 把贴图存成 PNG（宽 ≤ MAX_W）再贴；restore() 读档时按记录重载 PNG，缺文件 / 坏文件时贴一张空白纸并 push_warning，
## 记录（季号与利润，保险柜密码来源）照样保留。
## 挂在 World 下（ClueDirector 建），坐标是世界坐标。

signal slot_interacted(slot: int)

const MAX := 4
const MAX_W := 512
const SIZE := Vector2(0.36, 0.255)        ## A4 横版（1.414 : 1）
const SLOT_X: Array[float] = [-1.51, -1.07, -0.63, -0.19]
const Y := 1.64
const Z := -3.832                         ## 后墙内表面 z = -3.85，纸贴在墙前 1.8 cm（软木板前面）
const LABEL_DY := -0.17
const DEFAULT_DIR := "user://reports/"

var dir := DEFAULT_DIR   ## PNG 存放目录（冒烟测试改到别处，不碰真实数据）
var records: Array[Dictionary] = []
var textures: Array[Texture2D] = []      ## 与 records 一一对应
var zones: Array[Interactable] = []

var _quads: Array[MeshInstance3D] = []
var _labels: Array[Label3D] = []


func _ready() -> void:
	name = "WallReports"
	var font := load("res://fonts/fusion-pixel-12px-monospaced-zh_hans.ttf") as Font
	for i in MAX:
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = SIZE
		q.mesh = qm
		q.position = Vector3(SLOT_X[i], Y, Z)
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		q.material_override = _paper_mat(null)
		q.visible = false
		add_child(q)
		_quads.append(q)
		_labels.append(_make_label(font, Vector3(SLOT_X[i], Y + LABEL_DY, Z + 0.002)))
		var box := AABB(Vector3(SLOT_X[i] - SIZE.x * 0.5, Y - SIZE.y * 0.5 - 0.05, Z - 0.03), Vector3(SIZE.x, SIZE.y + 0.05, 0.08))
		var it := Interactable.make("report_%d" % i, "prompt_report", box, false)
		it.interacted.connect(func() -> void: slot_interacted.emit(i))
		add_child(it)
		zones.append(it)


func _make_label(font: Font, pos: Vector3) -> Label3D:
	var l := Label3D.new()
	l.font = font
	l.font_size = 12
	l.pixel_size = 0.0035
	l.modulate = Color("e8e2cc")
	l.outline_size = 0
	l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	l.no_depth_test = false
	l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	l.position = pos
	l.visible = false
	add_child(l)
	return l


## 贴一张：存 PNG（宽缩到 ≤ MAX_W），同季已有就替换，超过 MAX 张挤掉最旧的。返回存盘路径（失败为 ""）。
func pin(img: Image, season_idx: int, profit: float) -> String:
	var im := fit(img)
	var path := dir.path_join("q%d.png" % (season_idx + 1))
	DirAccess.make_dir_recursive_absolute(dir)
	var err := im.save_png(path)
	if err != OK:
		push_warning("WallReports：存报表 PNG 失败 %s（%s）" % [path, error_string(err)])
		path = ""
	for i in range(records.size() - 1, -1, -1):
		if int(records[i]["season"]) == season_idx:
			records.remove_at(i)
			textures.remove_at(i)
	records.append({"season": season_idx, "profit": profit, "path": path})
	textures.append(_mip_texture(im))
	while records.size() > MAX:
		records.pop_front()
		textures.pop_front()
	_layout()
	return path


## 读档恢复：按记录重载 PNG（最多保留最后 MAX 条）；缺文件时贴空白纸。
func restore(recs: Array) -> void:
	records.clear()
	textures.clear()
	for r in recs:
		if not (r is Dictionary) or not (r as Dictionary).has("season"):
			continue
		var d: Dictionary = r
		var rec := {"season": int(d["season"]), "profit": float(d.get("profit", 0.0)), "path": str(d.get("path", ""))}
		records.append(rec)
		textures.append(_load_png(rec["path"]))
	while records.size() > MAX:
		records.pop_front()
		textures.pop_front()
	_layout()


func clear() -> void:
	records.clear()
	textures.clear()
	_layout()


func count() -> int:
	return records.size()


## 第 slot 个槽位的世界坐标中心（查看时镜头对准它）。
func focus_point(slot: int) -> Vector3:
	return Vector3(SLOT_X[clampi(slot, 0, MAX - 1)], Y, Z)


func label_text(slot: int) -> String:
	return _labels[slot].text if slot < _labels.size() else ""


## 换语言 / 贴新报表后重设标签与槽位。
func _layout() -> void:
	for i in MAX:
		var on := i < records.size()
		_quads[i].visible = on
		_labels[i].visible = on
		zones[i].enabled = on
		if on:
			(_quads[i].material_override as StandardMaterial3D).albedo_texture = textures[i]
			_labels[i].text = "Q%d · %s" % [int(records[i]["season"]) + 1, NumberFormat.fmt(float(records[i]["profit"]))]


## 缩到宽 ≤ MAX_W（等比），返回副本。
static func fit(img: Image) -> Image:
	var im := img.duplicate() as Image
	if im.is_compressed():
		im.decompress()
	if im.get_width() > MAX_W:
		var h := maxi(1, roundi(im.get_height() * float(MAX_W) / im.get_width()))
		im.resize(MAX_W, h, Image.INTERPOLATE_BILINEAR)
	return im


static func _load_png(path: String) -> Texture2D:
	var img: Image = null
	if path != "" and FileAccess.file_exists(path):
		img = Image.load_from_file(path)
	if img == null or img.is_empty():
		push_warning("WallReports：报表图读不到（%s），贴空白纸" % path)
		return ClueProps.paper_texture("report")
	return _mip_texture(img)


## 贴到墙上的贴图带 mipmap（512 宽缩到 30 来像素宽时不闪）；查看大图用同一张。
static func _mip_texture(img: Image) -> ImageTexture:
	var im := img.duplicate() as Image
	im.generate_mipmaps()
	return ImageTexture.create_from_image(im)


static func _paper_mat(tex: Texture2D) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.albedo_color = Color(0.92, 0.92, 0.9)
	m.roughness = 0.95
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return m
