class_name ArchiveCards
extends RefCounted
## 档案面板（M6）的两页：「牌图鉴」与「宏与规则」，外加各页共用的小部件（灰卡、说明行、解锁条件文字）。
## Two Archive pages (M6): card gallery and macros & audit rules, plus shared widgets (locked tile, text row, hint).
## 只读 GameData 与 Profile，每次切页 / 切语言整页重建（30 张牌 + 16 条规则，重建很便宜）。
##   牌图鉴：按角色分组（CardDB.Role 顺序），已解锁 = 卡面（CardView，悬停出原生 tooltip 看公式与人话解释），
##           未解锁 = 灰卡「???」+「达成「成就名」解锁」。「已解锁」= 开局池里有（初始可用 + Profile 已解锁）。
##   宏与规则：12 个宏同样处理（解锁的显示名字、短说明、完整解释）；4 条审计规则没有解锁条件，一律显示。

const TILE := Vector2(128, 72)
const ROW_WIDTH := 600.0
const LOCKED_BG := Color("#a9ada9")


## 牌图鉴页。Card gallery page.
static func cards_page(data: GameData, profile: Profile) -> VBoxContainer:
	var page := _page("Page_cards")
	var db := data.cards
	var pool := data.pool_cards(profile.unlocked_cards)
	page.add_child(ShellWindow.note(UIStrings.t("archive_count", [pool.size(), db.count()])))
	for role in CardDB.Role.values():
		var idx := PackedInt32Array()
		for i in db.count():
			if db.role(i) == role:
				idx.append(i)
		if idx.is_empty():
			continue
		page.add_child(ShellWindow.header(UIStrings.role_name(role)))
		var flow := HFlowContainer.new()
		flow.name = "Role_%d" % role
		flow.add_theme_constant_override("h_separation", 4)
		flow.add_theme_constant_override("v_separation", 4)
		flow.custom_minimum_size = Vector2(ROW_WIDTH, 0)
		page.add_child(flow)
		for i in idx:
			var open := pool.has(db.id_of(i))
			flow.add_child(card_tile(db, i) if open else locked_tile(unlock_hint(data, db.unlocks[i])))
	return page


## 宏与规则页。Macros & audit rules page.
static func rules_page(data: GameData, profile: Profile) -> VBoxContainer:
	var page := _page("Page_rules")
	var help := UIHelp.shared()
	var pool := data.pool_macros(profile.unlocked_macros)
	var l := UIStrings.lang
	page.add_child(ShellWindow.header(UIStrings.t("archive_head_macros", [pool.size(), data.macro_ids.size()])))
	for id in data.macro_ids:
		if pool.has(id):
			page.add_child(text_row(data.macro_name(id, l), _join(data.macro_desc(id, l), help.macro(id))))
		else:
			page.add_child(locked_row(unlock_hint(data, String(data.macros[id]["unlock"]))))
	page.add_child(ShellWindow.header(UIStrings.t("archive_head_audits", [data.audit_ids.size()])))
	for id in data.audit_ids:
		page.add_child(text_row(data.audit_name(id, l), _join(data.audit_desc(id, l), help.audit(id))))
	return page


## 已解锁的牌：卡面（CardView）；悬停出 Godot 原生 tooltip（公式 + 人话解释）。
static func card_tile(db: CardDB, i: int) -> Control:
	var cv := CardView.new()
	cv.name = "Card_" + db.id_of(i)
	cv.custom_minimum_size = TILE
	cv.mouse_default_cursor_shape = Control.CURSOR_ARROW
	cv.render_card(db, i)
	cv.tooltip_text = _join(FormulaText.render(db, i, UIStrings.lang), UIHelp.shared().card(db.id_of(i)))
	return cv


## 未解锁：灰卡「???」+ 一行解锁条件。Locked: grey "???" tile plus the unlock condition.
static func locked_tile(hint: String) -> Control:
	var p := PanelContainer.new()
	p.name = "Locked"
	p.custom_minimum_size = TILE
	p.add_theme_stylebox_override("panel", UIPalette.box(LOCKED_BG, UIPalette.GRID_LINE, 1, 4))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	p.add_child(v)
	var q := Label.new()
	q.text = UIStrings.t("archive_locked")
	q.add_theme_color_override("font_color", UIPalette.WHITE)
	v.add_child(q)
	var h := ShellWindow.note(hint)
	h.theme_type_variation = "SmallLabel"
	h.add_theme_color_override("font_color", UIPalette.INK)
	h.custom_minimum_size = Vector2(TILE.x - 10.0, 0)
	v.add_child(h)
	return p


## 一行文字条目：名字（藏青）+ 正文（自动换行）。A text entry: navy name + wrapped body.
static func text_row(title: String, body: String, bg: Color = UIPalette.WHITE) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", UIPalette.box(bg, UIPalette.GRID_LINE, 1, 4))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	p.add_child(v)
	v.add_child(ShellWindow.header(title))
	if body != "":
		var b := Label.new()
		b.text = body
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size = Vector2(ROW_WIDTH - 10.0, 0)
		b.add_theme_color_override("font_color", UIPalette.INK)
		v.add_child(b)
	return p


## 未解锁的文字条目：「??? · 达成「X」解锁」。A locked text entry.
static func locked_row(hint: String) -> PanelContainer:
	var p := text_row(UIStrings.t("archive_locked"), hint, LOCKED_BG)
	p.name = "Locked"
	return p


## 解锁条件文字：「达成「成就名」解锁」；成就 id 为空（初始可用）返回 ""。
static func unlock_hint(data: GameData, ach_id: String) -> String:
	if ach_id == "":
		return ""
	return UIStrings.t("archive_unlock_by", [data.achievement_name(ach_id, UIStrings.lang)])


static func _page(node_name: String) -> VBoxContainer:
	var page := VBoxContainer.new()
	page.name = node_name
	page.add_theme_constant_override("separation", 4)
	page.custom_minimum_size = Vector2(ROW_WIDTH, 0)
	return page


static func _join(a: String, b: String) -> String:
	if b == "" or b == a:
		return a
	if a == "":
		return b
	return a + "\n" + b
