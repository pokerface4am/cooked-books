class_name ArrowOverlay
extends Control
## 覆盖在表格上的箭头层：从悬停格指向它喂给的格（线 + 三角）。
## 坐标取各 CellView 的 get_global_rect()，再换算到本控件的本地坐标。不接收鼠标。

const COLOR := Color("#000080")
const WIDTH := 2.0
const HEAD_LEN := 9.0
const HEAD_HALF := 5.0
## 起点 / 终点从格中心往外缩的距离，避免箭头压住牌名和值
const TRIM_FROM := 14.0
const TRIM_TO := 18.0

var cells: Array = []   ## Array[CellView]，下标 = 格号

var _from: int = -1
var _deps := PackedInt32Array()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_arrows(from_cell: int, dependents: PackedInt32Array) -> void:
	_from = from_cell
	_deps = dependents
	queue_redraw()


func clear() -> void:
	set_arrows(-1, PackedInt32Array())


func arrow_count() -> int:
	return _deps.size() if _from >= 0 else 0


func _draw() -> void:
	if _from < 0 or _from >= cells.size():
		return
	var inv := get_global_transform().affine_inverse()
	var a: Vector2 = inv * (cells[_from] as Control).get_global_rect().get_center()
	for j in _deps:
		if j < 0 or j >= cells.size():
			continue
		var b: Vector2 = inv * (cells[j] as Control).get_global_rect().get_center()
		var d := b - a
		var len := d.length()
		if len < TRIM_FROM + TRIM_TO + HEAD_LEN:
			continue
		var u := d / len
		var p0 := a + u * TRIM_FROM
		var tip := b - u * TRIM_TO
		var base := tip - u * HEAD_LEN
		draw_line(p0, base, COLOR, WIDTH, true)
		var n := Vector2(-u.y, u.x) * HEAD_HALF
		draw_colored_polygon(PackedVector2Array([tip, base + n, base - n]), COLOR)
