extends RefCounted
## smoke_ui.gd 的一部分（M7 首局引导 GuideFlow）：由 smoke_ui.gd 在主实例释放后构造并调用（共享它的 _ok / _eq 计数）。
## 自己实例化 main.tscn、用独立的设置文件（新文件 = guide_done false），按玩家路径走：
##   开局界面开着时不出 → 开局回合 1 出第 1 条（文案、贴在提示行上方、不超出主界面、出一条即存盘）→「×」收起 →
##   读档继续同一回合不重复 → 重算到回合 2 出第 2 条（带本季重算次数；剩 6 s；切英文即换英文、切回中文）→
##   回合 3 出第 3 条、guide_done = true 存盘、超时自动收起、出现顺序 0/1/2 →
##   新实例读回 guide_done，新局不再出 → 重置后每日局不出也不推进 → 读档到第 2 季（过季）即 guide_done = true。
## Smoke checks for the first-run guide: order, placement, persistence, reload, timeout, language, daily, quarter pass.

const MAIN := "res://src/ui/main.tscn"
const SETTINGS := "user://settings_guide_smoke.cfg"
const SEED := 2
const DAILY := "2026-10-17"

var t: SceneTree


func _init(tree: SceneTree) -> void:
	t = tree


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func checks() -> void:
	_rm()
	var main = await _spawn()
	var guide := main.get_node_or_null("Guide") as GuideFlow
	_ok(guide != null, "主界面挂了引导节点 Guide")
	if guide == null:
		main.queue_free()
		return
	_ok(not main.settings.guide_done and main.settings.guide_seen == 0, "新设置文件：guide_done = false、guide_seen = 0")
	_eq(guide.current_tip(), -1, "开局界面开着时不出提示")
	main.new_run(SEED)
	await t.process_frame
	await _first_tip(main, guide)
	await _second_and_third(main, guide)
	main.queue_free()
	await t.process_frame
	await _after_done()
	_rm()


func _first_tip(main, guide: GuideFlow) -> void:
	_eq(guide.current_tip(), 0, "回合 1：出第 1 条")
	_eq(guide.tip_text(), UIStrings.t("guide_place"), "第 1 条文案")
	_eq(main.settings.guide_seen, 1, "guide_seen = 1")
	var cf := UISettings.new(SETTINGS)
	cf.load_file()
	_eq(cf.guide_seen, 1, "出一条即存盘（新 UISettings 读回 1）")
	var r := guide.get_global_rect()
	var hint: Control = main.get_node("%HintLabel")
	_ok(r.end.y <= hint.get_global_rect().position.y + 0.5, "提示条在底部提示行上方")
	_ok(main.get_global_rect().encloses(r), "提示条不超出主界面：%s" % r)
	var sheet: Control = main.get_node("%SheetArea")
	_ok(r.position.y >= sheet.get_global_rect().end.y - 0.5, "提示条不压到表格：%s / 表格 %s" % [r, sheet.get_global_rect()])
	_eq(guide.mouse_filter, Control.MOUSE_FILTER_IGNORE, "提示条本身不接鼠标（只有 × 接）")
	guide.close_button().pressed.emit()
	_eq(guide.current_tip(), -1, "点「×」收起")
	main.load_state(main.state.clone())
	await t.process_frame
	_eq(guide.current_tip(), -1, "读档继续同一回合：不重复第 1 条")


func _second_and_third(main, guide: GuideFlow) -> void:
	await _recalc(main)
	_eq(main.state.turn, 1, "重算一次到回合 2")
	_eq(guide.current_tip(), 1, "回合 2：出第 2 条")
	var per: int = Run.rules_for(main.state).recalcs_per_season
	_eq(guide.tip_text(), UIStrings.t("guide_recalc", [per]), "第 2 条带本季重算次数 %d" % per)
	_ok(guide.seconds_left() > 5.0 and guide.seconds_left() <= GuideFlow.SECONDS, "每条显示 6 秒")
	main.set_language("en")
	await t.process_frame
	_eq(guide.tip_text(), UIStrings.t("guide_recalc", [per]), "切英文：提示条换英文")
	_ok(guide.tip_text().begins_with("Tip:"), "英文文案：" + guide.tip_text())
	_ok(main.get_global_rect().encloses(guide.get_global_rect()), "英文提示条不超出主界面：%s" % guide.get_global_rect())
	main.set_language("zh")
	await t.process_frame
	guide.seconds = 0.05
	await _recalc(main)
	_eq(guide.current_tip(), 2, "回合 3：出第 3 条")
	_eq(guide.tip_text(), UIStrings.t("guide_susp"), "第 3 条文案")
	_ok(main.settings.guide_done, "三条都出过 → guide_done = true")
	await t.create_timer(0.3).timeout
	_eq(guide.current_tip(), -1, "超时自动收起")
	_eq(Array(guide.history), [0, 1, 2], "三条按序出现")
	var cf := UISettings.new(SETTINGS)
	cf.load_file()
	_ok(cf.guide_done and cf.guide_seen == 3, "guide_done 已存盘")


func _after_done() -> void:
	var main = await _spawn()
	var guide := main.get_node("Guide") as GuideFlow
	_ok(main.settings.guide_done, "新实例读回 guide_done = true")
	main.new_run(SEED)
	await t.process_frame
	await t.process_frame
	_eq(guide.current_tip(), -1, "guide_done 后新局不再出提示")
	main.settings.set_guide_done(false)
	main.start_run_direct(SEED, "", DAILY)
	await t.process_frame
	await t.process_frame
	_eq(guide.current_tip(), -1, "每日局不出引导")
	_eq(main.settings.guide_seen, 0, "每日局不推进引导进度")
	_ok(not main.settings.guide_done, "每日局不把引导记成完成")
	main.new_run(SEED)
	await t.process_frame
	_eq(guide.current_tip(), 0, "重置后普通局又出第 1 条")
	var s: RunState = main.state.clone()
	s.season_idx = 1
	main.load_state(s)
	await t.process_frame
	_eq(guide.current_tip(), -1, "到第 2 季：提示收起")
	_ok(main.settings.guide_done and main.settings.guide_seen == 3, "玩家过季 → guide_done = true")
	main.queue_free()
	await t.process_frame


func _spawn():
	var main = (load(MAIN) as PackedScene).instantiate()
	main.playtest_log_path = ""
	main.settings_path = SETTINGS
	main.banner_seconds = 0.0
	main.year_banner_seconds = 0.0
	main.audit_banner_seconds = 0.0
	main.toast_seconds = 0.0
	t.root.add_child(main)
	await t.process_frame
	await t.process_frame
	return main


func _recalc(main) -> void:
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	main.skip_animation()
	await t.process_frame
	await t.process_frame


func _rm() -> void:
	if FileAccess.file_exists(SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS))
