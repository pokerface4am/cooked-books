class_name PileIcon
extends Control
## 手牌区两端的牌堆小图标（杀戮尖塔式）：左端抽牌堆、右端弃牌堆，右下角一个数字角标。
## 第二轮试玩反馈：右栏「牌库 7 · 弃牌 0」不直观，想一眼看到两堆各剩多少。
## 图标用 _draw() 画：三张错位叠放的小卡（抽牌堆白底、弃牌堆灰底，黑边），整体约 28×36 逻辑像素；
## 数字 12 号字放在藏青角标里。点一下发 pressed（控制器打开牌库弹窗并只显示这一堆）；
## 悬停说明由控制器挂到详情面板（DetailPanel.attach）。

signal pressed

enum Kind { DRAW, DISCARD }

const CARD := Vector2(22, 30)
const STEP := Vector2(3, -3)     ## 每往上一张错开的偏移
const STACK := 3
const FONT_SIZE := 12
const BADGE_MIN := Vector2(16, 14)
const SIZE := Vector2(40, 46)

@export var kind: Kind = Kind.DRAW
var count: int = 0


func _init() -> void:
	custom_minimum_size = SIZE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func setup(p_kind: Kind) -> void:
	kind = p_kind
	queue_redraw()


func set_count(n: int) -> void:
	if n == count:
		return
	count = n
	queue_redraw()


func count_text() -> String:
	return str(count)


func _gui_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		pressed.emit()


func _draw() -> void:
	# 叠放的牌：最底下一张在左下，往右上错开；空堆只画一张虚的轮廓
	var base := Vector2(2, SIZE.y - CARD.y - 8)
	var face := UIPalette.WHITE if kind == Kind.DRAW else UIPalette.FACE.darkened(0.12)
	var n := STACK if count > 0 else 1
	for k in n:
		var r := Rect2(base + STEP * k, CARD)
		if count > 0:
			draw_rect(r, face, true)
			draw_rect(r, UIPalette.INK, false, 1.0)
		else:
			draw_rect(r, UIPalette.EMPTY_INK, false, 1.0)
	if count > 0:
		# 顶上那张画两道短横线，像牌面上的字
		var top := Rect2(base + STEP * (n - 1), CARD)
		for j in 2:
			var y := top.position.y + 7.0 + j * 5.0
			draw_line(Vector2(top.position.x + 4, y), Vector2(top.end.x - 4 - j * 5, y), UIPalette.GRID_LINE, 1.0)
	# 数字角标（右下）
	var font := get_theme_default_font()
	if font == null:
		return
	var txt := count_text()
	var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	var bw := maxf(BADGE_MIN.x, tw + 6.0)
	var badge := Rect2(Vector2(SIZE.x - bw, SIZE.y - BADGE_MIN.y), Vector2(bw, BADGE_MIN.y))
	draw_rect(badge, UIPalette.NAVY, true)
	var asc := font.get_ascent(FONT_SIZE)
	var fh := font.get_height(FONT_SIZE)
	var baseline := badge.position.y + (badge.size.y - fh) * 0.5 + asc
	draw_string(font, Vector2(badge.position.x, baseline), txt, HORIZONTAL_ALIGNMENT_CENTER, bw, FONT_SIZE,
		UIPalette.WHITE)
