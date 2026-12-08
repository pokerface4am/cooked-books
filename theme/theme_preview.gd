extends Control
## Standalone visual check of theme/win95.tres + CRT overlay.
##   tools\theme_preview.cmd            -> opens a window
##   tools\theme_preview.cmd -- --shot  -> saves res://theme/preview.png and quits
##
## Note: variations change the node they are applied to. Put text-bearing
## variations (TitleBar, CellLit, ...) on the Label/Button itself; a Label
## inside a PanelContainer keeps the plain Label colors.

const THEME_PATH := "res://theme/win95.tres"
const CRT_MATERIAL_PATH := "res://theme/crt_material.tres"
const SHOT_PATH := "res://theme/preview.png"

const CELL_SIZE := Vector2(84, 22)
## 4 rows x 5 cols: [variation, text]
const GRID := [
	[["CellPanel", "营业收入"], ["CellPanel", "12,400"], ["CellFake", "+3,000"], ["CellPanel", "=B1+C1"], ["CellBig", "15,400"]],
	[["CellPanel", "营业成本"], ["CellClean", "-6,200"], ["CellPanel", "0"], ["CellLit", "=B2+C2"], ["CellPanel", "-6,200"]],
	[["CellPanel", "存货"], ["CellPanel", "4,800"], ["CellFake", "+1,250"], ["CellPanel", "=B3*1.1"], ["CellClean", "6,655"]],
	[["CellPanel", "净利润"], ["CellBig", "11,000"], ["CellPanel", ""], ["CellFake", "审计?"], ["CellLit", "9,200"]],
]


func _ready() -> void:
	theme = load(THEME_PATH)
	# Pixel art: inherit NEAREST to every child (fonts and nine-patch textures).
	# `--linear` keeps the engine default, to check the theme survives it.
	if not "--linear" in OS.get_cmdline_user_args():
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var bg := Panel.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	margin.add_child(col)

	col.add_child(_label("▣ 表格做账 — Q3_账本.xls", "TitleBar"))
	col.add_child(_label("第 5 天 · 审计倒计时 3 天", "TitleLarge"))
	col.add_child(_label("默认 Label：营业收入 12,400  ABCabc 0123456789 ¥$%"))
	col.add_child(_buttons_row())
	col.add_child(_inputs_row())
	col.add_child(_grid())
	col.add_child(_cards_row())
	col.add_child(_scroll_demo())

	var crt := ColorRect.new()
	crt.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	crt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crt.material = load(CRT_MATERIAL_PATH)
	add_child(crt)

	if "--shot" in OS.get_cmdline_user_args():
		_save_shot.call_deferred()


func _label(text: String, variation: String = "") -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variation
	return l


func _buttons_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var b1 := Button.new()
	b1.text = "提交审计"
	row.add_child(b1)
	var b2 := Button.new()
	b2.text = "按下态 (toggle)"
	b2.toggle_mode = true
	b2.button_pressed = true
	row.add_child(b2)
	var b3 := Button.new()
	b3.text = "禁用"
	b3.disabled = true
	row.add_child(b3)
	var b4 := Button.new()
	b4.text = "Button+CellFake"
	b4.theme_type_variation = "CellFake"
	row.add_child(b4)
	var cb := CheckBox.new()
	cb.text = "显示公式"
	cb.button_pressed = true
	row.add_child(cb)
	return row


func _inputs_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var e1 := LineEdit.new()
	e1.placeholder_text = "备注……"
	e1.custom_minimum_size.x = 140
	row.add_child(e1)
	var e2 := LineEdit.new()
	e2.text = "=B1+C1"
	e2.custom_minimum_size.x = 140
	row.add_child(e2)
	for v in [[63.0, ""], [85.0, "ProgressRed"]]:
		var pb := ProgressBar.new()
		pb.value = v[0]
		pb.theme_type_variation = v[1]
		pb.show_percentage = false
		pb.custom_minimum_size = Vector2(180, 20)
		row.add_child(pb)
	return row


func _grid() -> Control:
	var frame := PanelContainer.new()
	frame.theme_type_variation = "CellPanel"
	frame.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 1)
	grid.add_theme_constant_override("v_separation", 1)
	frame.add_child(grid)
	for h in ["", "A", "B", "C", "D", "E"]:
		grid.add_child(_cell(h, "CellHeader", Vector2(CELL_SIZE.x if h != "" else 24, CELL_SIZE.y)))
	for r in GRID.size():
		grid.add_child(_cell(str(r + 1), "CellHeader", Vector2(24, CELL_SIZE.y)))
		for c: Array in GRID[r]:
			grid.add_child(_cell(c[1], c[0], CELL_SIZE))
	return frame


func _cell(text: String, variation: String, min_size: Vector2) -> Label:
	var l := _label(text, variation)
	l.custom_minimum_size = min_size
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if variation != "CellHeader" else HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return l


func _cards_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var specs := [
		["CardPanel", "补记收入", "B1 += 3,000"],
		["CardSelected", "选中卡", "C3 × 1.1"],
		["HandCardFake", "手牌·造假", "存货 +1,250"],
		["HandCardClean", "手牌·干净", "冲销 -200"],
	]
	for s: Array in specs:
		var card := PanelContainer.new()
		card.theme_type_variation = s[0]
		card.custom_minimum_size = Vector2(120, 72)
		var v := VBoxContainer.new()
		card.add_child(v)
		v.add_child(_label(s[1]))
		v.add_child(_label(s[2]))
		v.add_child(_label(s[0]))
		row.add_child(card)
	return row


func _scroll_demo() -> Control:
	var frame := PanelContainer.new()
	frame.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var sc := ScrollContainer.new()
	sc.custom_minimum_size = Vector2(320, 64)
	frame.add_child(sc)
	var v := VBoxContainer.new()
	sc.add_child(v)
	for i in 8:
		v.add_child(_label("审计日志 #%d：第 %d 行的数字看起来有点可疑……" % [i + 1, i + 3]))
	return frame


func _save_shot() -> void:
	for i in 3:
		await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(SHOT_PATH)
	print("preview shot ", SHOT_PATH, " -> ", error_string(err), " ", img.get_size())
	get_tree().quit(0 if err == OK else 1)
