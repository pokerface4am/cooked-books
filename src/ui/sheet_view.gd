class_name SheetView
extends MarginContainer
## 表格区（main.tscn 的 SheetArea 节点）：表头 + 4×5 个 CellView + 依赖箭头层。从 GameController 拆出来。
## 表头：列头「A 凭证」…、行头「1 零售」…（文字见 data/company.json，读不到时回退成 A~E / 1~4）；
## 空格里的占位文字仍是 A1 这种坐标（CellView 负责）。
## 格子的鼠标信号原样转发；拖拽 / 放下 / 悬停详情的规则由 build() 传入的 Callable 决定。
## 审计季标记（AuditMarks）：不计入利润的行，格子加斜纹与「本季不计入」，行头加红色删除线、字变灰。
## 重算次数角标（规则扩展 C）：每次 render 编译一次规则看「长期挂账」是否生效，再按 AbcfText.ticks_shown 设各格。

signal cell_pressed(cell: int)
signal cell_down(cell: int)
signal cell_hovered(cell: int)
signal cell_unhovered(cell: int)

const ROW_HEADER_WIDTH := 44.0
const COL_HEADER_HEIGHT := 16.0

var cells: Array = []   ## Array[CellView]，下标 = 格号

@onready var _sheet: GridContainer = %Sheet
@onready var _arrows: ArrowOverlay = %ArrowOverlay


## tip(cv) -> payload（写进详情面板）；drag(cell) -> 数据或 null；can_drop(data, cell) -> bool；drop(data, cell)。
## 悬停格：详情面板显示完整卡面，PreviewLabel 与箭头显示当前值 / 喂给哪些格（都立刻出，不遮挡）。
func build(help: UIHelp, detail: DetailPanel, tip: Callable, drag: Callable, can_drop: Callable,
		drop: Callable) -> void:
	_sheet.add_child(Control.new())
	for c in Evaluator.COLS:
		_sheet.add_child(_header(help.col_label(c), Vector2(0, COL_HEADER_HEIGHT)))
	for r in Evaluator.ROWS:
		var rh := _header(help.row_label(r), Vector2(ROW_HEADER_WIDTH, 0))
		rh.draw.connect(_draw_strike.bind(rh))
		_sheet.add_child(rh)
		for c in Evaluator.COLS:
			var cv := CellView.new()
			cv.setup(r * Evaluator.COLS + c)
			cv.cell_pressed.connect(func(i: int) -> void: cell_pressed.emit(i))
			cv.cell_down.connect(func(i: int) -> void: cell_down.emit(i))
			cv.cell_hovered.connect(func(i: int) -> void: cell_hovered.emit(i))
			cv.cell_unhovered.connect(func(i: int) -> void: cell_unhovered.emit(i))
			cv.drag_source = drag
			cv.drop_can = can_drop
			cv.drop_do = drop
			detail.attach(cv, tip.bind(cv))
			_sheet.add_child(cv)
			cells.append(cv)
	_arrows.cells = cells


func render(s: RunState, targeting: bool) -> void:
	var m := AuditMarks.of(s)
	var keep_year := Run.rules_for(s).board_keep_year
	for c in cells:
		var cv := c as CellView
		cv.render(s, targeting)
		cv.set_ticks(AbcfText.ticks_shown(s, cv.cell, keep_year))
		cv.set_audit(AuditMarks.cell_note(m, s, cv.cell), AuditMarks.excluded(m, cv.cell))
	for r in Evaluator.ROWS:
		var struck := r == int(m["excluded_row"])
		var l := _row_header(r)
		if bool(l.get_meta("struck", false)) != struck:
			l.set_meta("struck", struck)
			l.add_theme_color_override("font_color", UIPalette.MUTED if struck else UIPalette.INK)
			l.queue_redraw()


## 第 row 行（0 起）的行头有没有删除线（本季不计入利润）。
func header_struck(row: int) -> bool:
	return bool(_row_header(row).get_meta("struck", false))


## 悬停标记：i 是悬停格（HOVER），deps 是它喂给的格（DEP，并画箭头）；i < 0 清空。
func mark(i: int, deps: PackedInt32Array = PackedInt32Array()) -> void:
	for c in cells:
		(c as CellView).set_mark(CellView.Mark.NONE)
	if i < 0:
		_arrows.clear()
		return
	(cells[i] as CellView).set_mark(CellView.Mark.HOVER)
	for j in deps:
		(cells[j] as CellView).set_mark(CellView.Mark.DEP)
	if deps.is_empty():
		_arrows.clear()
	else:
		_arrows.set_arrows(i, deps)


func arrow_count() -> int:
	return _arrows.arrow_count()


## 表头文字：col >= 0 取列头，否则取第 row 行（0 起）的行头。
func header_text(col: int, row: int = -1) -> String:
	var k := 1 + col if col >= 0 else (1 + Evaluator.COLS) * (row + 1)
	return (_sheet.get_child(k) as Label).text


## 切语言：表头按当前语言重取（UIHelp 已按 UIStrings.lang 选）；格子由下一次 render 重写。
func retext(help: UIHelp) -> void:
	for c in Evaluator.COLS:
		(_sheet.get_child(1 + c) as Label).text = help.col_label(c)
	for r in Evaluator.ROWS:
		var l := _row_header(r)
		l.text = help.row_label(r)
		l.queue_redraw()


func _row_header(row: int) -> Label:
	return _sheet.get_child((1 + Evaluator.COLS) * (row + 1)) as Label


## 行头删除线：红色横线穿过文字中部（字体没有 ✗ 字形，用画线）。
func _draw_strike(l: Label) -> void:
	if not bool(l.get_meta("struck", false)):
		return
	var font := l.get_theme_font("font")
	var fs := l.get_theme_font_size("font_size")
	var tw := font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x if font != null else l.size.x
	var x0 := maxf(0.0, (l.size.x - tw) * 0.5 - 1.0)
	var y := roundf(l.size.y * 0.5)
	l.draw_line(Vector2(x0, y), Vector2(minf(l.size.x, x0 + tw + 2.0), y), UIPalette.DANGER, 1.0)


func _header(text: String, min_size: Vector2) -> Label:
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = min_size
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.theme_type_variation = "SmallLabel"
	l.add_theme_stylebox_override("normal",
		UIPalette.themed_box(self, "CellHeader", UIPalette.box(UIPalette.FACE, UIPalette.GRID_LINE, 1, 1)))
	l.add_theme_color_override("font_color", UIPalette.INK)
	return l
