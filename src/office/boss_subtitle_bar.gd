class_name BossSubtitleBar
extends CanvasLayer
## 坐着时的老板字幕条（2026-10-17「3D 事件在 2D 上有脚印」）：玩家坐在电脑前（GameRoot SITTING / SEATED / STANDING）
## 而老板正在说话（OfficeBossEvent.active）时，在 2D 界面（seat_rect）正下方的 3D 边框里显示一条 Win95 窄条：
##   「方总：……」+ 右端「E / 空格 继续」。不挡 2D 界面、不接鼠标（mouse_filter IGNORE）。
## Seated boss subtitle: a thin Win95 strip right below the 2D screen while the boss talks; E / Space advances.
## 层级：layer = LAYER（GameLayer = 1 之上、Shell = 10 之下）；process_mode PAUSABLE，外壳暂停时随树停（字幕留着、不推进）。
## 按键：GameRoot._gate_input 在把事件交给 2D 之前先问 handle(e)（与 Esc 链同一处），E / 空格 → advance_dialog；
##   Esc 不归这里管（照旧：弹窗 / 选中 / 暂停菜单）。
## 内容每帧按事件状态与当前语言重取（只在文字 / 位置变了时才改控件），所以换语言、起身 / 坐下、窗口尺寸变化都不用另接信号。
## 站着时 3D 层 Office/UI/Subtitle 显示同一句（OfficeBossEvent 管下标），起身时没说完的那句接着在 3D 字幕里。

const LAYER := 2
const GAP := 4.0          ## 与 seat_rect 下沿的距离（画布像素）
const MIN_HEIGHT := 20.0
const MAX_HEIGHT := 28.0  ## 窄条：一行字（台词一行放得下：中文 ≤ 40 字、英文 ≤ 100 字符；再长省略号截断）
const THEME_PATH := "res://theme/win95.tres"
const SHOW_MODES: Array[int] = [GameRoot.Mode.SITTING, GameRoot.Mode.SEATED, GameRoot.Mode.STANDING]

var _root: GameRoot
var _event: OfficeBossEvent
var _panel: PanelContainer
var _line: Label
var _more: Label
var _key := ""   ## 上次排版用的 文字 + 位置；没变就不动控件


func setup(root: GameRoot, event: OfficeBossEvent) -> void:
	name = "BossSubtitle"
	layer = LAYER
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_root = root
	_event = event
	_panel = PanelContainer.new()
	_panel.name = "Bar"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ResourceLoader.exists(THEME_PATH):
		_panel.theme = load(THEME_PATH) as Theme
	_panel.add_theme_stylebox_override("panel", UIPalette.box(UIPalette.FACE, UIPalette.SHADOW, 2, 4))
	add_child(_panel)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 10)
	_panel.add_child(row)
	_line = _label(UIPalette.INK)
	_line.name = "Line"
	_line.clip_text = true   # 不用 autowrap：自动换行的最小高按 0 宽算，会把窄条撑高
	_line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_line)
	_more = _label(UIPalette.MUTED)
	_more.name = "More"
	row.add_child(_more)
	_panel.visible = false


func _process(_delta: float) -> void:
	refresh()


## 该不该显示：老板正在说话，且玩家在电脑前（坐下中 / 坐着 / 起身中）。
func shown() -> bool:
	return _event != null and _event.active() and SHOW_MODES.has(_root.mode)


## 按当前状态重设（测试与语言切换后也可直接调）。
func refresh() -> void:
	var on := shown()
	_panel.visible = on
	if not on:
		_key = ""
		return
	var rect := _root.office.seat_rect()
	var text := UIStrings.t("sub_line", [OfficeText.pick(_event.current_line())])
	var more := UIStrings.t("sub_more")
	var key := "%s|%s|%s" % [text, more, rect]
	if key == _key:
		return
	_key = key
	_line.text = text
	_more.text = more
	var bottom := _root.office.canvas_size().y - rect.end.y
	_panel.position = Vector2(rect.position.x, rect.end.y + GAP)
	_panel.size = Vector2(rect.size.x, clampf(bottom - GAP * 2.0, MIN_HEIGHT, MAX_HEIGHT))


## GameRoot._gate_input 先问这里：坐着、字幕在显示时 E / 空格推进一句并吞掉按键（返回 true）。
## 重算动画中空格不归这里（按住空格是 4 倍速，RecalcAnimator 轮询按键；免得一按就跳过一句台词），E 照常。
func handle(e: InputEvent) -> bool:
	if _root.mode != GameRoot.Mode.SEATED or not shown() or not _is_advance(e):
		return false
	if not e.is_action_pressed("interact") and _root.game != null and _root.game.is_animating():
		return false
	_root.office.advance_dialog()
	refresh()
	return true


func line_text() -> String:
	return _line.text if _panel.visible else ""


func more_text() -> String:
	return _more.text if _panel.visible else ""


func bar() -> PanelContainer:
	return _panel


static func _is_advance(e: InputEvent) -> bool:
	if e.is_action_pressed("interact"):
		return true
	var k := e as InputEventKey
	return k != null and k.pressed and not k.echo and (k.keycode == KEY_SPACE or k.physical_keycode == KEY_SPACE)


static func _label(color: Color) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_color_override("font_color", color)
	return l
