class_name DetailPanel
extends PanelContainer
## 右栏固定位置的「详情」面板（第二轮试玩反馈：浮窗遮挡视野，主界面改成固定详情区）。
## 主界面上手牌、表格的格、右栏宏 / 审计、牌堆图标的悬停一律写进这里，不再弹浮窗；
## 弹窗（商店、牌库）里仍用 CardTooltip。
## 显示内容与 CardTooltip 同一种 payload：
##   {"card": 牌索引, "note": 可选附注} → 名字 + 嫌疑角标、公式、角色 · 稀有度、人话解释
##   {"title": "...", "body": "..."}   → 标题 + 完整解释
##   {} / 没有悬停                      → 「详情」+ 一句引导
##   以上任一种可带 "audit": "..."       → 第一行先写这句红字审计季提示（如「审计季 · 抽查首行：本格值不计入本季利润」）
##   牌可带 "extra": "..."              → 写在人话解释前面（格子的「已重算 N 次」、读环境牌的「按当前嫌疑 …」完整说明）
## 内容区最少 LINES 行（最小高度，内容超出时裁掉、不把右栏撑高），所以文字都按 ≤ 7 行写；
## main.tscn 里 size_flags_vertical = EXPAND_FILL：右栏其余面板高度固定，剩下的竖向空间都给详情（960×540 下通常 8~12 行）。
## 用法：attach(控件, provider)；provider 无参、返回 payload。鼠标进入立即显示（不遮挡，不需要延迟），
## 离开恢复引导。控制器每次 render() 后调 refresh()：悬停中的控件内容变了（手牌放出去、格子换了牌）
## 就重新取一次，控件被隐藏 / 释放就恢复引导。

const LINES := 7
const FALLBACK_LINE_HEIGHT := 15.0

var db: CardDB = null
var help: UIHelp = null

var _clip: Control
var _notice: Label
var _name: Label
var _badge: Label
var _formula: Label
var _meta: Label
var _help: Label
var _anchor: Control = null
var _provider := Callable()


func _init() -> void:
	name = "DetailPanel"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clip = Control.new()
	_clip.name = "Clip"
	_clip.clip_contents = true
	_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clip.custom_minimum_size = Vector2(0, LINES * FALLBACK_LINE_HEIGHT)
	add_child(_clip)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 1)
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	_clip.add_child(v)
	_notice = _label(v, "SmallLabel", true)
	_notice.name = "AuditNotice"
	_notice.add_theme_color_override("font_color", UIPalette.DANGER)
	_notice.visible = false
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	_name = _label(top, "HeaderLabel", false)
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_badge = _label(top, "SmallLabel", false)
	# 角标要完整显示（会截断的 Label 最小宽度≈0，挤在 EXPAND 的牌名旁边就看不见了）
	_badge.clip_text = false
	_badge.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_formula = _label(v, "", true)
	_meta = _label(v, "SmallLabel", false)
	_help = _label(v, "", true)
	clear()


func _ready() -> void:
	_fit_height()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_inside_tree():
		_fit_height()


## 给控件挂详情。同一个控件只挂一次（重复调用忽略）。
func attach(ctrl: Control, provider: Callable) -> void:
	if ctrl.has_meta("detail_panel"):
		return
	ctrl.set_meta("detail_panel", true)
	ctrl.mouse_entered.connect(_on_enter.bind(ctrl, provider))
	ctrl.mouse_exited.connect(_on_exit.bind(ctrl))


## 立即对 ctrl 显示 provider 的内容（鼠标进入、冒烟测试都走这里）。
func show_for(ctrl: Control, provider: Callable) -> void:
	_anchor = ctrl
	_provider = provider
	refresh()


## 重新取悬停中控件的内容；控件已不在（隐藏 / 释放 / 排队释放）就恢复引导。
func refresh() -> void:
	if _anchor == null:
		return
	if not is_instance_valid(_anchor) or _anchor.is_queued_for_deletion() or not _anchor.is_visible_in_tree():
		clear()
		return
	var payload: Variant = _provider.call() if _provider.is_valid() else {}
	_fill(payload if payload is Dictionary else {})


## 恢复引导文字（没有悬停）。
func clear() -> void:
	_anchor = null
	_provider = Callable()
	_fill({})


## 切语言：悬停中就按新语言重取内容，否则重设引导文字。
func retext() -> void:
	if _anchor == null:
		_fill({})
	else:
		refresh()


func anchor() -> Control:
	return _anchor


func is_idle() -> bool:
	return not _formula.visible and _name.text == UIStrings.t("detail_title")


func title_text() -> String:
	return _name.text


func badge_text() -> String:
	return _badge.text if _badge.visible else ""


## 角标实际排版宽度（冒烟测试防止它被挤成 0 宽看不见）。
func badge_width() -> float:
	return _badge.size.x if _badge.visible else 0.0


## 第一行的审计季提示（没有就是 ""）。
func notice_text() -> String:
	return _notice.text if _notice.visible else ""


func formula_text() -> String:
	return _formula.text if _formula.visible else ""


func meta_text() -> String:
	return _meta.text if _meta.visible else ""


func help_text() -> String:
	return _help.text if _help.visible else ""


## 固定的内容区高度（冒烟测试检查面板没被内容撑高）。
func content_height() -> float:
	return _clip.custom_minimum_size.y


# ---------------- 内部 ----------------

func _on_enter(ctrl: Control, provider: Callable) -> void:
	show_for(ctrl, provider)


func _on_exit(ctrl: Control) -> void:
	if _anchor == ctrl:
		clear()


func _fill(payload: Dictionary) -> void:
	_notice.text = String(payload.get("audit", ""))
	_notice.visible = _notice.text != ""
	if payload.has("card"):
		_fill_card(int(payload["card"]), String(payload.get("note", "")), String(payload.get("extra", "")))
	elif payload.has("title"):
		_fill_text(String(payload["title"]), String(payload.get("body", "")))
	else:
		_fill_text(UIStrings.t("detail_title"), UIStrings.t("detail_idle"))


func _fill_card(card: int, note: String, extra: String = "") -> void:
	if db == null or card < 0 or card >= db.count():
		_fill({})
		return
	_name.text = db.name(card, UIStrings.lang)
	_badge.text = UIStrings.susp_badge(db.susp(card))
	_badge.visible = _badge.text != ""
	_badge.add_theme_color_override("font_color", UIPalette.FAKE_INK if db.susp(card) > 0 else UIPalette.CLEAN_INK)
	_formula.text = FormulaText.render(db, card, UIStrings.lang)
	_formula.visible = true
	_meta.text = UIStrings.t("card_meta", [UIStrings.role_name(db.role(card)), db.rarity_letter(card)])
	if note != "":
		_meta.text += UIStrings.t("tip_note_sep") + note
	_meta.visible = true
	var h := help.card(db.id_of(card)) if help != null else ""
	if extra != "":
		h = extra if h == "" else extra + "\n" + h
	_help.text = h
	_help.visible = h != ""


func _fill_text(title: String, body: String) -> void:
	_name.text = title
	_badge.visible = false
	_formula.visible = false
	_meta.visible = false
	_help.text = body
	_help.visible = body != ""


## 高度 = LINES 行字（按主题字体量），加上行间距。
func _fit_height() -> void:
	var font := get_theme_font("font", "Label")
	var fs := get_theme_font_size("font_size", "Label")
	var lh := FALLBACK_LINE_HEIGHT
	if font != null and fs > 0:
		lh = font.get_height(fs) + 1.0
	_clip.custom_minimum_size = Vector2(0, ceilf(lh * LINES))


func _label(parent: Control, variation: String, wrap: bool) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if variation != "":
		l.theme_type_variation = variation
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	else:
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.add_theme_color_override("font_color",
		UIPalette.NAVY if variation == "HeaderLabel" else (UIPalette.MUTED if variation == "SmallLabel" else UIPalette.INK))
	parent.add_child(l)
	return l
