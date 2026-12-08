class_name ArchiveRecords
extends RefCounted
## 档案面板（M6）的两页：「成就」与「碎片」。只读 GameData / Profile / 碎片表，整页重建。
## Two Archive pages (M6): achievements and story fragments. Read-only; rebuilt whole.
##   成就：12 条按成就表顺序；达成的淡黄底高亮 + 「达成于 日期」+ 解锁了什么；未达成的灰显 + 「未达成」，
##         奖励只显示「???」个数（不剧透锁着的牌 / 宏）。
##   碎片：已解锁的是按钮，点了在页底的阅读区显示标题与正文；未解锁的是灰条「??? · 达成「X」后可读」。

const DONE_BG := UIPalette.TIP_BG
const TODO_ALPHA := 0.6


## 成就页。Achievements page.
static func achievements_page(data: GameData, profile: Profile) -> VBoxContainer:
	var page := ArchiveCards._page("Page_ach")
	var got := 0
	for id in data.achievement_ids:
		if profile.achievements.has(id):
			got += 1
	page.add_child(ShellWindow.note(UIStrings.t("archive_count", [got, data.achievement_ids.size()])))
	for id in data.achievement_ids:
		page.add_child(_achievement_row(data, profile, id))
	return page


static func _achievement_row(data: GameData, profile: Profile, id: String) -> PanelContainer:
	var l := UIStrings.lang
	var done := profile.achievements.has(id)
	var status := UIStrings.t("archive_ach_todo")
	if done:
		status = UIStrings.t("archive_ach_done", [String(profile.achieved_at.get(id, "?"))])
	var lines := PackedStringArray([data.achievement_desc(id, l), status])
	var rewards := _reward_names(data, id, done)
	if rewards != "":
		lines.append(UIStrings.t("archive_ach_rewards", [rewards]))
	var row := ArchiveCards.text_row(data.achievement_name(id, l), "\n".join(lines),
		DONE_BG if done else UIPalette.WHITE)
	row.name = ("Done_" if done else "Todo_") + id
	if not done:
		row.modulate = Color(1, 1, 1, TODO_ALPHA)
	return row


## 奖励名（达成的显示名字，未达成的每样一个「???」）；没有奖励返回 ""。
static func _reward_names(data: GameData, id: String, reveal: bool) -> String:
	var names := PackedStringArray()
	for item in EndAchievements.reward_items(data, id):
		names.append(String(item[0]) if reveal else UIStrings.t("archive_locked"))
	return UIStrings.t("end_ach_sep").join(names)


## 碎片页。items：StoryFragments.load_file 的 items。Fragments page.
static func fragments_page(items: Array, data: GameData, profile: Profile) -> VBoxContainer:
	var page := ArchiveCards._page("Page_frag")
	page.add_child(ShellWindow.note(UIStrings.t("archive_frag_hint" if not items.is_empty() else "archive_frag_none")))
	var reader := ArchiveCards.text_row(" ", "")
	reader.name = "Reader"
	reader.visible = false
	for item in items:
		if StoryFragments.is_open(item, profile.achievements):
			var b := ShellWindow.button(UIStrings.pick(item["title"]), ArchiveCards.ROW_WIDTH)
			b.name = "Frag_" + String(item["id"])
			b.pressed.connect(_read.bind(reader, item))
			page.add_child(b)
		else:
			var ach := data.achievement_name(String(item["unlock"]), UIStrings.lang)
			page.add_child(ArchiveCards.locked_row(UIStrings.t("archive_frag_locked", [ach])))
	page.add_child(reader)
	return page


## 在阅读区显示一条碎片（标题 + 正文）。Show one fragment in the reader.
static func _read(reader: PanelContainer, item: Dictionary) -> void:
	var v := reader.get_child(0) as VBoxContainer
	(v.get_child(0) as Label).text = UIStrings.pick(item["title"])
	var body: Label
	if v.get_child_count() > 1:
		body = v.get_child(1) as Label
	else:
		body = Label.new()
		body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.custom_minimum_size = Vector2(ArchiveCards.ROW_WIDTH - 10.0, 0)
		body.add_theme_color_override("font_color", UIPalette.INK)
		v.add_child(body)
	body.text = UIStrings.pick(item["body"])
	reader.visible = true
