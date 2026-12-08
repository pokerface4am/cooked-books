class_name SideView
extends VBoxContainer
## 主界面右栏（main.tscn 的 Side 节点）：审计嫌疑、详情（DetailPanel）、本年审计规则、宏、来件、抽屉、牌库。
## 竖向预算（2026-10-17 英文溢出修复）：960×540 下右栏只有约 381 px。除详情面板外每块高度都固定（单行截断、不自动换行），
## 详情面板 size_flags_vertical = EXPAND_FILL 吸收余量（最少 DetailPanel.LINES 行）；最坏情况（英文、4 个宏、交账按钮、
## 嫌疑超阈值 + 加急）也放得下，smoke_lang 量整窗与每块面板。嫌疑面板的通用说明（susp_note）改在悬停详情里。
## 只读状态：render(state)。从 GameController 拆出来，控制器只负责调用 render 和接 deck_clicked。
## 审计规则（标题带规则名 + 一行短说明）与宏（每个一行「名字：短说明」，过长截断）都压成单行，
## 给详情面板腾高度；悬停把完整解释（data/*_help.json）写进详情面板。
## 牌库面板整块可点（deck_clicked），打开牌库弹窗（四组全显示）。
## 审计季「加急审计」：「按回车后将到 X」后加「（含加急 +5）」（数字已含在 suspicion_preview 里，这里只注明）。
## 年初公示本年审计规则时 flash_audit() 让规则面板底色短暂变黄。
## 宏面板下方是「来件」面板（InboxPanel，_ready 时建，内容由剧情层 StoryRunner 经 inbox_panel() 填）；
## 再下方是道具「抽屉」（DrawerPanel，GameController 经 mount_drawer 挂进来）。

signal deck_clicked

const FLASH_SECONDS := 0.8

var _detail: DetailPanel = null
var _state: RunState = null
var _macro_sig := ""
var _flash_id := 0
var _inbox: InboxPanel

@onready var _susp_panel: PanelContainer = %SuspPanel
@onready var _susp_title: Label = %SuspTitle
@onready var _susp_nums: Label = %SuspNums
@onready var _susp_bar: ProgressBar = %SuspBar
@onready var _susp_next: Label = %SuspNext
@onready var _audit_panel: PanelContainer = %AuditPanel
@onready var _audit_title: Label = %AuditTitle
@onready var _audit_desc: Label = %AuditDesc
@onready var _macro_title: Label = %MacroTitle
@onready var _macro_list: Label = %MacroList
@onready var _macro_box: VBoxContainer = %MacroVBox
@onready var _deck_panel: PanelContainer = %DeckPanel
@onready var _deck_title: Label = %DeckTitle
@onready var _deck_counts: Label = %DeckCounts


func _ready() -> void:
	UIStrings.keyed(_susp_title, "susp_title")
	_susp_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_audit_title.text = UIStrings.t("audit_title")
	UIStrings.keyed(_deck_title, "deck_title")
	_audit_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_deck_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_deck_panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_deck_panel.gui_input.connect(_on_deck_input)
	_inbox = InboxPanel.new()
	add_child(_inbox)
	move_child(_inbox, _macro_box.get_parent().get_index() + 1)


## 悬停审计嫌疑 / 审计规则 / 宏 / 牌库面板 → 详情面板。
func set_detail(d: DetailPanel) -> void:
	_detail = d
	d.attach(_susp_panel, func() -> Dictionary:
		return {"title": UIStrings.t("susp_tip_title"), "body": UIStrings.t("susp_note")})
	d.attach(_audit_panel, _audit_tip)
	d.attach(_deck_panel, func() -> Dictionary:
		return {"title": UIStrings.t("deck_panel_tip_title"), "body": UIStrings.t("deck_panel_tip_body")})
	_inbox.set_detail(d)


## 切语言：重设只建一次的标题，并让宏列表下次 render 时按新语言重建。
func retext() -> void:
	UIStrings.retext_tree(self)
	_macro_sig = ""
	_inbox.retext()


func inbox_panel() -> InboxPanel:
	return _inbox


## 道具抽屉面板的挂点（GameController 建好交过来）：放在「来件」下方。Mount point for the item drawer, under the inbox.
func mount_drawer(p: Control) -> void:
	add_child(p)
	move_child(p, _inbox.get_index() + 1)
	if _detail != null and p.has_method("set_detail"):
		p.call("set_detail", _detail)


func susp_panel() -> Control:
	return _susp_panel


func deck_panel() -> Control:
	return _deck_panel


func audit_panel() -> Control:
	return _audit_panel


## 宏面板里每个宏一行（Label，悬停出完整解释）。
func macro_labels() -> Array:
	var out: Array = []
	for c in _macro_box.get_children():
		if c is Label and c.has_meta("macro_id") and not c.is_queued_for_deletion():
			out.append(c)
	return out


func audit_desc_text() -> String:
	return _audit_desc.text


func audit_title_text() -> String:
	return _audit_title.text


func render(s: RunState) -> void:
	_state = s
	var data: GameData = s.data
	_render_susp(s)
	# 本年审计规则：标题带规则名（审计季加「本季生效」），下面一行短说明；通用说明在悬停详情里
	if s.audit_rule != "":
		var title := UIStrings.t("audit_title_named", [data.audit_name(s.audit_rule, UIStrings.lang)])
		if Run.is_audit(s):
			title += UIStrings.t("audit_title_active")
		_audit_title.text = title
		_audit_desc.text = data.audit_desc(s.audit_rule, UIStrings.lang)
	else:
		_audit_title.text = UIStrings.t("audit_title_named", [UIStrings.t("audit_none")])
		_audit_desc.text = UIStrings.t("audit_note")
	_render_macros(s)
	var on_board := 0
	for i in Evaluator.N:
		if s.board[i] >= 0:
			on_board += 1
	_deck_counts.text = UIStrings.t("deck_counts", [s.deck.size(), s.discard.size(), on_board])


func _render_susp(s: RunState) -> void:
	var thr := Run.threshold(s)
	var nxt := Run.suspicion_preview(s)
	var red := s.phase == RunState.Phase.PLAY and nxt >= thr
	_susp_nums.text = UIStrings.t("susp_nums", [s.suspicion, thr])
	_susp_bar.max_value = maxf(1.0, float(thr))
	_susp_bar.value = mini(s.suspicion, thr)
	# 「按回车后将到」只在出牌阶段有意义（商店 / 结算时表格即将清空或已结束）
	if s.phase == RunState.Phase.PLAY:
		var rush: int = AuditMarks.of(s)["rush"]
		var extra := UIStrings.t("susp_next_rush", [rush]) if rush > 0 else ""
		_susp_next.text = UIStrings.t("susp_next_red" if red else "susp_next", [nxt, extra])
	else:
		_susp_next.text = ""
	if red:
		_susp_panel.add_theme_stylebox_override("panel", UIPalette.box(UIPalette.DANGER_BG, UIPalette.DANGER, 2, 4))
		_susp_next.add_theme_color_override("font_color", UIPalette.DANGER)
		if has_theme_stylebox("fill", "ProgressRed"):
			_susp_bar.theme_type_variation = "ProgressRed"
		else:
			_susp_bar.add_theme_stylebox_override("fill", UIPalette.box(UIPalette.DANGER, UIPalette.DANGER, 0, 0))
	else:
		_susp_panel.remove_theme_stylebox_override("panel")
		_susp_next.remove_theme_color_override("font_color")
		_susp_bar.theme_type_variation = ""
		_susp_bar.remove_theme_stylebox_override("fill")


## 宏列表只在拥有的宏变了时重建（避免每次 render 都把悬停中的 Label 换掉）。
## 每个宏一行、不换行（过长截断），完整解释在悬停详情里。
func _render_macros(s: RunState) -> void:
	_macro_title.text = UIStrings.t("macro_title", [s.macros.size()])
	_macro_list.visible = s.macros.is_empty()
	_macro_list.text = UIStrings.t("macro_none")
	var sig := ",".join(s.macros)
	if sig == _macro_sig:
		return
	_macro_sig = sig
	for c in macro_labels():
		_macro_box.remove_child(c)
		c.queue_free()
	for id in s.macros:
		var l := Label.new()
		l.theme_type_variation = "SmallLabel"
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		l.set_meta("macro_id", id)
		l.text = UIStrings.t("macro_line", [s.data.macro_name(id, UIStrings.lang), s.data.macro_desc(id, UIStrings.lang)])
		_macro_box.add_child(l)
		if _detail != null:
			_detail.attach(l, _macro_tip.bind(id))


## 规则面板底色短暂变黄（年初公示）。连着调用以最后一次为准。
func flash_audit() -> void:
	_flash_id += 1
	_audit_panel.add_theme_stylebox_override("panel", UIPalette.box(UIPalette.FLASH_BG, UIPalette.SHADOW, 1, 4))
	if is_inside_tree():
		get_tree().create_timer(FLASH_SECONDS, false).timeout.connect(_end_flash.bind(_flash_id))


func audit_flashing() -> bool:
	return _audit_panel.has_theme_stylebox_override("panel")


func susp_next_text() -> String:
	return _susp_next.text


func _end_flash(id: int) -> void:
	if id == _flash_id:
		_audit_panel.remove_theme_stylebox_override("panel")


func _audit_tip() -> Dictionary:
	if _state == null or _state.audit_rule == "":
		return {}
	var id := _state.audit_rule
	var body := UIHelp.shared().audit(id)
	if Run.is_audit(_state):
		body += UIStrings.t("audit_this_season")
	return {"title": _state.data.audit_name(id, UIStrings.lang), "body": body + "\n" + UIStrings.t("audit_note")}


func _macro_tip(id: String) -> Dictionary:
	if _state == null:
		return {}
	return {"title": _state.data.macro_name(id, UIStrings.lang), "body": UIHelp.shared().macro(id)}


func _on_deck_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		_deck_panel.accept_event()
		deck_clicked.emit()
