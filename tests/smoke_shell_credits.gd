extends RefCounted
## smoke_shell.gd 的一部分（M7）：由 smoke_shell.gd 在标题检查之后构造并调用（共享它的 _ok / _eq / _click / _key）。
##   致谢页：标题菜单「设置」后面是「致谢」；点开 → 标题窗口切到致谢页、条目 ≥ 5、每条 license / name / author 非空、
##   没有读取错误、底部「不含 AI 生成的可见美术素材」；展开第一条许可证全文（有字）；窗口在外壳里不越界；
##   切英文后窗口宽度不变、仍不越界、文字是英文；Esc 回菜单；再开 →「返回」回菜单。
##   生成脚本：data/credits.json 与 tools/gen_credits.gd 现扫的结果一致、扫描无错误；解析函数认得几种常见写法。
##   设置面板「重新显示新手提示」：勾选状态 = not guide_done，点一下 → guide_done = true，再点 → false 且 guide_seen 清零。
## Credits page, generator sync and the "show beginner tips again" checkbox.

const GEN := "res://tools/gen_credits.gd"
const MIN_ENTRIES := 5

var t: SceneTree   ## smoke_shell.gd 本身
var sh: Shell
var main: GameController


func _init(tree: SceneTree, shell: Shell, game: GameController) -> void:
	t = tree
	sh = shell
	main = game


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func checks() -> void:
	await _page_checks()
	_generator_checks()
	await _guide_box_checks()


func _page_checks() -> void:
	var title := sh.title_screen()
	var order: Array = TitleScreen.MENU.map(func(item: Array) -> String: return item[0])
	_eq(order.find("credits"), order.find("settings") + 1, "「致谢」紧跟在「设置」后面")
	var b := title.button("credits")
	_ok(b != null and not b.disabled, "「致谢」按钮可用")
	t.call("_click", b)
	await t.process_frame
	_ok(title.on_credits_page() and title.on_sub_page(), "点「致谢」→ 致谢页")
	_eq(title.window().title_text(), UIStrings.t("credits_title"), "窗口标题「致谢与许可证」")
	var page := title.credits_page()
	_eq(page.load_errors().size(), 0, "credits.json 读取无错误：" + ", ".join(page.load_errors()))
	_ok(page.entries().size() >= MIN_ENTRIES, "条目 ≥ %d（实际 %d）" % [MIN_ENTRIES, page.entries().size()])
	for e in page.entries():
		var lic := CreditsPage.text_of(e.get("license"))
		_ok(lic != "" and CreditsPage.text_of(e.get("name")) != "", "条目 %s 的 license / name 非空" % e.get("id"))
	_eq((page.get_node("NoAiNote") as Label).text, UIStrings.t("credits_no_ai"), "底部一行「不含 AI 生成的可见美术素材」")
	_eq(t.root.gui_get_focus_owner(), page.back_button(), "默认焦点在「返回」")
	var tg := page.toggle(0)
	_ok(tg != null, "第一条有「许可证全文」开关")
	if tg != null:
		t.call("_click", tg)
		await t.process_frame
		var te := page.find_child("LicenseText_0", true, false) as TextEdit
		_ok(te != null and te.visible and te.text.length() > 100, "展开第一条许可证全文")
	var zh_rect := title.window().get_global_rect()
	_ok(title.get_global_rect().encloses(zh_rect), "致谢窗口不越出外壳：%s" % zh_rect)
	main.set_language("en")
	await t.process_frame
	await t.process_frame
	var en_rect := title.window().get_global_rect()
	_ok(absf(en_rect.size.x - zh_rect.size.x) < 1.0, "英文下致谢窗口宽度不变（%s vs %s）" % [en_rect.size.x, zh_rect.size.x])
	_ok(title.get_global_rect().encloses(en_rect), "英文下致谢窗口不越出外壳：%s" % en_rect)
	_eq(title.window().title_text(), "Credits & Licenses", "英文窗口标题")
	_ok(page.find_child("LicenseText_0", true, false) != null and page.toggle(0).button_pressed, "切语言后展开状态保留")
	main.set_language("zh")
	await t.process_frame
	t.call("_key", KEY_ESCAPE)
	await t.process_frame
	_ok(not title.on_sub_page() and title.button("new").is_visible_in_tree(), "Esc 从致谢页回菜单")
	title.button("credits").pressed.emit()
	await t.process_frame
	t.call("_click", page.back_button())
	await t.process_frame
	_ok(not title.on_credits_page(), "「返回」回菜单")


func _generator_checks() -> void:
	var gen := load(GEN) as GDScript
	_ok(gen != null, "加载 " + GEN)
	if gen == null:
		return
	var errors := []
	var built: Array = gen.call("build", errors)
	_eq(errors.size(), 0, "生成脚本扫描无错误：" + ", ".join(PackedStringArray(errors)))
	var same := String(gen.call("to_json", built)) == FileAccess.get_file_as_string(CreditsPage.PATH)
	_ok(same, "data/credits.json 与扫描结果一致（不一致请重跑 tools\\gen_credits.cmd）")
	_eq(gen.call("parse_author", "Created/distributed by Kenney (www.kenney.nl)\n"), "Kenney", "解析作者：Created/distributed by")
	_eq(gen.call("parse_author", "Copyright (c) 2019–2025 Lee Minseo (x@y)\n"), "Lee Minseo", "解析作者：Copyright (c) 年份")
	_eq(gen.call("parse_license", "licensed under the SIL Open Font License"), "SIL Open Font License 1.1", "解析许可证：OFL")
	_eq(gen.call("parse_license", "All rights reserved"), "", "认不出的许可证 → 空（生成时算错误）")
	var missing := CreditsPage.load_entries("res://data/__missing_credits__.json")
	_ok(missing["items"].is_empty() and missing["errors"].size() == 1, "清单文件缺失：页面拿到一条错误、零条目（不崩）")


func _guide_box_checks() -> void:
	sh.title_screen().button("settings").pressed.emit()
	await t.process_frame
	var sp := sh.settings_panel()
	var box := sp.guide_box()
	_ok(sp.is_open() and box != null, "设置面板有「重新显示新手提示」")
	_eq(box.button_pressed, not main.settings.guide_done, "勾选状态 = not guide_done")
	main.settings.guide_seen = 2
	if box.button_pressed:
		t.call("_click", box)
		await t.process_frame
	_ok(main.settings.guide_done and not box.button_pressed, "取消勾选 → guide_done = true")
	t.call("_click", box)
	await t.process_frame
	_ok(not main.settings.guide_done and main.settings.guide_seen == 0, "勾选 → guide_done = false、guide_seen 清零")
	var cf := UISettings.new(main.settings_path)
	cf.load_file()
	_ok(not cf.guide_done and cf.guide_seen == 0, "已存盘")
	sp.close()
	await t.process_frame
