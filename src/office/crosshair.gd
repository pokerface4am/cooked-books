extends Control
## 房间模式的准星（office.tscn 的 UI/Crosshair）：hot = 对着可交互的东西时变绿、变大一点。
## OfficeView 只改 hot，绘制在这里。

const DIM := Color(0.93, 0.92, 0.88, 0.55)
const HOT := Color(0.498, 0.878, 0.627, 1.0)

var hot := false:
	set(v):
		if v != hot:
			hot = v
			queue_redraw()


func _draw() -> void:
	var c := size * 0.5
	var col := HOT if hot else DIM
	var gap := 3.0 if hot else 2.0
	var arm := 4.0 if hot else 3.0
	for d in [Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN, Vector2.UP]:
		draw_line(c + d * gap, c + d * (gap + arm), Color(0, 0, 0, 0.6), 3.0)
		draw_line(c + d * gap, c + d * (gap + arm), col, 1.0)
	draw_rect(Rect2(c - Vector2(0.5, 0.5), Vector2(1, 1)), col)
