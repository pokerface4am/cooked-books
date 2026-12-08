class_name ReportCapture
extends RefCounted
## 季末「打印报表」的截图：从 2D 游戏的 SubViewport 贴图里裁出表格区（SheetView，main.tscn 里节点名是 SheetArea），
## 缩到宽 ≤ WallReports.MAX_W，返回 ImageTexture（GameRoot 再交给 OfficeView.pin_report）。
## 必须在这一帧渲染完之后调（调用方先 await RenderingServer.frame_post_draw），否则读到的是上一帧或空图。
## 表格区矩形：SheetView.get_global_rect() 是 2D 游戏 960×540 基准坐标（SubViewport 的 size_2d_override），
## 换算到贴图像素要乘 vp.size / base。找不到表格区 / 读不到图（无头模式的 dummy 渲染器）时返回 null，
## pin_report 会改贴一张程序生成的空白报表纸。

const NAMES: Array[String] = ["SheetView", "SheetArea"]


## 返回裁好的贴图；失败返回 null。
static func grab(vp: SubViewport, game: Node, base: Vector2) -> Texture2D:
	var img := vp.get_texture().get_image() if vp != null else null
	if img == null or img.is_empty():
		return null
	var sheet := find_sheet(game)
	var px := Rect2i(Vector2i.ZERO, img.get_size())
	if sheet != null:
		var r := sheet.get_global_rect()
		var k := Vector2(vp.size) / base
		var want := Rect2i(Vector2i((r.position * k).floor()), Vector2i((r.size * k).ceil()))
		px = want.intersection(px)
	if px.size.x < 4 or px.size.y < 4:
		return null
	var crop := WallReports.fit(img.get_region(px))
	return ImageTexture.create_from_image(crop)


## 表格区控件：先按名字找，再找类型是 SheetView 的节点。
static func find_sheet(game: Node) -> Control:
	if game == null:
		return null
	for n in NAMES:
		var c := game.find_child(n, true, false) as Control
		if c != null:
			return c
	return _find_type(game)


static func _find_type(n: Node) -> Control:
	if n is SheetView:
		return n as Control
	for c in n.get_children():
		var hit := _find_type(c)
		if hit != null:
			return hit
	return null
