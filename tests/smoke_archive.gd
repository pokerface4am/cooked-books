extends RefCounted
## smoke_shell.gd 的一部分（M6：解锁池 / 成就结算 / 档案面板 / 每日挑战，外壳侧）：由 smoke_shell.gd 构造并调用
## （共享它的 _ok / _eq / _click / _key / _until；「重启」时把新实例写回它的 gr / sh / main）。
## Part of smoke_shell.gd (M6 meta progress, shell side).
##   档案 1（smoke_slots 留下的当前档案）：标题「每日挑战」「档案」可用、每日状态「未玩」；开局池 18 / 7；
##   构造一局通关态走真结算路径 → 档案 1 的 Profile 有 first_win、achieved_at = 今天、解锁 cross / related / offshore、
##   周期 +1；结算页底部列出新成就、悬停解锁物出卡面、发 win + shop_pick；
##   档案面板四页都能打开（显示当前档案位的）：未解锁 ???、已解锁卡面 / 宏说明、成就达成日期、碎片可读；英文下不出视口；
##   每日（不占档案位，设计文档 11.0）：确认 → 标准档 + 今日种子 + 全开池、存档在每日目录；同日再点被拒（进行中 → 问继续）；
##   重启后「每日挑战」→ 继续仍是那局；打完 → 已完成、只记 daily.cfg，不计档案位的周期 / 成就；
##   换日种子不同；另一天的每日局开局时覆盖了没打完的那局 → 已中断、不能重开。

var t: SceneTree   ## smoke_shell.gd 本身
var sh: Shell
var main: GameController
var gr: GameRoot
var today := Daily.today()


func _init(tree: SceneTree) -> void:
	t = tree
	sh = tree.get("sh")
	main = tree.get("main")
	gr = tree.get("gr")


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func _click(c: Control) -> void:
	t.call("_click", c)


## 档案 1 盘上的 Profile。Slot 1's profile on disk.
func _profile() -> Profile:
	var p := Profile.new(SlotStore.profile_path(sh.slots_root, 1))
	p.load_file()
	return p


func _daily() -> DailyRecords:
	var d := DailyRecords.new(sh.daily_path)
	d.load_file()
	return d


func _sfx(id: String) -> int:
	return int(t.call("_sfx", id))


func checks() -> void:
	await _pool_checks()
	await _win_checks()
	await _archive_checks()
	await _archive_english()
	await _daily_checks()
	await _daily_restart_and_finish()
	await _daily_other_day()


# ======================== 解锁池 ========================

func _pool_checks() -> void:
	sh.back_to_title()
	await t.process_frame
	var title := sh.title_screen()
	_ok(not title.button("daily").disabled and not title.button("archive").disabled, "M6：「每日挑战」「档案」可用")
	_ok(title.daily_status_text().contains(today) and title.daily_status_text().contains("未玩"),
		"每日状态：今日未玩：" + title.daily_status_text())
	_eq(sh.slots.active, 1, "（前提）当前是档案 1")
	sh.start_new_run(4242, "standard")
	_eq(main.state.card_pool.size(), 18, "新档开局牌池 18（game.state.card_pool）")
	_eq(main.state.macro_pool.size(), 7, "新档开局宏池 7")
	_eq(sh.persistence.world["daily"], "", "普通局 world.daily 为空")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "走到椅子")


# ======================== 成就结算 ========================

func _win_checks() -> void:
	gr.sit_down()
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.SEATED), "坐下看结算页")
	main.tooltip().delay_scale = 0.0
	var wins := _sfx("win")
	var picks := _sfx("shop_pick")
	var old := main.state
	var n := old.clone()
	n.phase = RunState.Phase.END
	n.won = true
	n.end_reason = "win"
	n.season_idx = main.data.season_count() - 1
	main.state_committed.emit(n)   # 与 do_recalc 同序：先提交（外壳结算），动画放完再弹结算页
	main._run.on_anim_finished(old, n)
	var p := _profile()
	_ok(p.achievements.has("first_win"), "通关后 Profile 有 first_win：%s" % p.achievements)
	_eq(String(p.achieved_at.get("first_win", "")), today, "达成日期 = 今天")
	_ok(p.unlocked_cards.has("cross") and p.unlocked_cards.has("related"), "解锁 first_win 的牌：%s" % p.unlocked_cards)
	_ok(p.unlocked_macros.has("offshore"), "解锁 first_win 的宏")
	_ok(p.cycles == 1 and p.last_result == "win" and p.debt == 0, "生涯：周期 1、上局通关、debt 0")
	_ok(not p.achievements.has("first_bust"), "通关不算 first_bust")
	_eq(main.modal_tag(), "end", "弹结算页")
	_eq(_sfx("win"), wins + 1, "发 win")
	_eq(_sfx("shop_pick"), picks + 1, "有新成就再发 shop_pick（解锁音）")
	var list: EndAchievements = null
	for c in main.modal().find_children("EndAchievements", "EndAchievements", true, false):
		list = c
	_ok(list != null and list.is_visible_in_tree(), "结算页底部有新成就列表")
	if list == null:
		return
	var name := main.data.achievement_name("first_win")
	var cross := main.data.cards.name(main.data.cards.index_of("cross"))
	var line := ""
	for l in list.lines():
		if l.begins_with(name):
			line = l
	_ok(line.contains("解锁") and line.contains(cross), "列出「%s — 解锁 …」：%s" % [name, line])
	await _hover_reward(list)
	sh.persistence.profile.load_file()
	_eq(sh.persistence.profile.achievements, p.achievements, "内存里的 Profile 与盘上一致")
	main.load_state(n)
	_eq(_profile().achievements.size(), p.achievements.size(), "重新打开结算页不重复记成就")


func _hover_reward(list: EndAchievements) -> void:
	var k := -1
	var ls := list.lines()
	for i in ls.size():
		if ls[i].begins_with(main.data.achievement_name("first_win")):
			k = i
	var lbl := list.hover_label(k, 1)
	_ok(lbl != null, "第一个解锁物可悬停")
	if lbl == null:
		return
	lbl.mouse_entered.emit()
	await t.process_frame
	var tip := main.tooltip()
	_ok(tip.is_shown(), "悬停解锁物出 tooltip")
	_eq(tip.title_text(), lbl.text.trim_suffix(UIStrings.t("end_ach_sep")), "tooltip 是那张牌 / 那个宏")
	lbl.mouse_exited.emit()
	tip.hide_tip()


# ======================== 档案面板 ========================

func _archive_checks() -> void:
	sh.back_to_title()
	await t.process_frame
	var title := sh.title_screen()
	_ok(not title.button("continue").disabled, "局终后「继续」仍可用（档案位还在，进去开新一局）")
	_click(title.button("archive"))
	await t.process_frame
	var ap := sh.archive_panel()
	_ok(ap.is_open() and not title.visible, "「档案」打开面板（标题藏起来）")
	_click(ap.tab_button("cards"))
	await t.process_frame
	_eq(ap.current_tab(), "cards", "牌图鉴页")
	_ok(ap.page().find_child("Card_cross", true, false) is CardView, "已解锁的 cross 显示卡面")
	_ok(ap.page().find_child("Card_retail", true, false) is CardView, "初始牌显示卡面")
	var txt := ap.page_text()
	_ok(txt.contains("???"), "未解锁显示 ???")
	_ok(txt.contains(UIStrings.t("archive_unlock_by", [main.data.achievement_name("first_bust")])), "灰卡写解锁条件")
	_click(ap.tab_button("rules"))
	await t.process_frame
	txt = ap.page_text()
	_ok(txt.contains(main.data.macro_name("offshore")) and txt.contains("???"), "宏页：解锁的宏有名字、未解锁 ???")
	_ok(txt.contains(main.data.audit_name(main.data.audit_ids[0])), "宏页：审计规则一律显示")
	_click(ap.tab_button("ach"))
	await t.process_frame
	_ok(ap.page().find_child("Done_first_win", true, false) != null, "成就页：first_win 高亮")
	_ok(ap.page().find_child("Todo_first_bust", true, false) != null, "成就页：first_bust 灰显")
	_ok(ap.page_text().contains(UIStrings.t("archive_ach_done", [today])), "成就页：达成日期")
	_click(ap.tab_button("frag"))
	await t.process_frame
	var b := ap.page().find_child("Frag_frag_singapore", true, false) as Button
	_ok(b != null, "碎片页：first_win 的碎片可点")
	_ok(ap.page_text().contains("???"), "碎片页：未解锁的 ???")
	if b != null:
		_click(b)
		await t.process_frame
		_ok(ap.page_text().contains("新加坡那边的户头"), "点开读到正文")
	t.call("_key", KEY_ESCAPE)
	await t.process_frame
	_ok(not ap.is_open() and title.visible, "Esc 关档案、标题回来")


func _archive_english() -> void:
	main.set_language("en")
	await t.process_frame
	var ap := sh.archive_panel()
	sh.open_archive()
	var vp := Rect2(Vector2.ZERO, Vector2(sh.layer().get_viewport().get_visible_rect().size))
	for id in ["cards", "rules", "ach", "frag"]:
		ap.show_tab(id)
		await t.process_frame
		await t.process_frame
		var r := ap.window().get_global_rect()
		_ok(vp.encloses(r), "英文 %s 页窗口在视口内：%s ⊂ %s" % [id, r, vp])
	_eq(ap.tab_button("rules").text, "Macros & Rules", "页签英文")
	_ok(ap.page_text().contains("A text message nobody deleted"), "碎片标题英文")
	_ok(sh.title_screen().daily_status_text().begins_with("Today "), "每日状态英文")
	ap.close()
	main.set_language("zh")
	await t.process_frame
	_ok(sh.title_screen().daily_status_text().begins_with("今日"), "切回中文")


# ======================== 每日挑战 ========================

func _daily_checks() -> void:
	var title := sh.title_screen()
	var cb := sh.confirm_box()
	_click(title.button("daily"))
	await t.process_frame
	_eq(cb.body_text(), UIStrings.t("daily_confirm", [today]), "每日：确认框说明规则")
	_click(cb.yes_button())
	await t.process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "每日开局")
	_eq(main.state.seed, Daily.seed_for(today), "今日种子")
	_eq(main.state.difficulty, "standard", "标准档")
	_eq(main.state.card_pool.size(), 0, "全开池（规范化为空 = 全部可用）")
	_eq(main.state.macro_pool.size(), 0, "宏也全开")
	_eq(sh.persistence.world["daily"], today, "world.daily = 今天")
	_eq(sh.slots.active, ShellSlots.DAILY, "每日局不占档案位（每日上下文）")
	_ok(FileAccess.file_exists(sh.daily_root.path_join("save.json")), "存档在每日目录")
	_ok(not _daily().get_record(today).is_empty(), "daily.cfg 记下今天开过")
	_eq(_profile().runs_started, 2, "档案 1 的开局数不变（每日局不算）")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "走到椅子")
	sh.back_to_title()
	await t.process_frame
	_ok(title.daily_status_text().contains("进行中"), "回标题：进行中：" + title.daily_status_text())
	var s0 := main.state
	_click(title.button("daily"))
	await t.process_frame
	_ok(cb.is_open() and cb.body_text() == UIStrings.t("daily_refused_live"), "同日第二次点被拒（提示进行中）")
	cb.cancel()
	_ok(main.state == s0 and sh.state == Shell.AppState.TITLE, "……没有开新局")


## 重启（释放整个 GameRoot 再实例化）：「继续」仍是每日局；打完 → 已完成，再点只读提示。
func _daily_restart_and_finish() -> void:
	var h := main.state.hash()
	await _respawn()
	var title := sh.title_screen()
	_ok(title.daily_status_text().contains("进行中"), "重启后每日状态仍是进行中：" + title.daily_status_text())
	_click(title.button("daily"))
	await t.process_frame
	sh.confirm_box().accept()   # 「进行中，要接着玩吗？」→ 继续
	await t.process_frame
	_ok(main.state != null and main.state.hash() == h, "继续的是那局每日")
	_eq(sh.persistence.world["daily"], today, "继续后 world.daily 仍是今天")
	_eq(main.run_daily, today, "GameController.run_daily 按存档设回")
	_eq(main.state.card_pool.size(), 0, "继续的每日局仍是全开池")
	var old := main.state
	var n := old.clone()
	n.phase = RunState.Phase.END
	n.won = false
	n.end_reason = "suspicion"
	n.season_idx = 3
	main.state_committed.emit(n)
	main._run.on_anim_finished(old, n)
	var rec := _daily().get_record(today)
	_ok(bool(rec.get("done", false)) and not bool(rec["won"]) and int(rec["season"]) == 3, "每日局终记结果：%s" % rec)
	_ok(not _profile().achievements.has("first_bust") and main.new_achievements.is_empty(),
		"每日局不计档案位成就（与档案位互不影响）")
	_ok(_profile().cycles == 1 and _profile().debt == 0, "每日局嫌疑出局不算档案的周期 / debt")
	_eq(main.modal_button(0).text, UIStrings.t("btn_yes_to_title"), "每日结算页只有「回标题」（每天一局）")
	_ok(main.modal_button(1) == null, "……没有「同种子重玩」")
	sh.back_to_title()
	await t.process_frame
	_ok(title.daily_status_text().contains("已完成"), "已完成：" + title.daily_status_text())
	var cb := sh.confirm_box()
	_click(title.button("daily"))
	await t.process_frame
	_ok(cb.is_open() and cb.body_text() == UIStrings.t("daily_refused_done") and not cb.no_button().visible,
		"打完后再点：只读提示（一个按钮）")
	_click(cb.yes_button())
	await t.process_frame
	_ok(not cb.is_open() and sh.state == Shell.AppState.TITLE, "知道了 → 留在标题")


## 换日：种子不同；那天的每日局没打完时又开了另一天的 → 覆盖、已中断、不能重开。普通局不碰每日那一局。
func _daily_other_day() -> void:
	var other := "2099-01-01"
	var cb := sh.confirm_box()
	sh.meta.press_daily(other)
	_ok(cb.is_open() and cb.body_text() == UIStrings.t("daily_confirm", [other]), "换日：确认框写那天的日期")
	cb.accept()
	await t.process_frame
	_eq(main.state.seed, Daily.seed_for(other), "换日种子")
	_ok(main.state.seed != Daily.seed_for(today), "换日种子与今天不同")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "走到椅子")
	sh.back_to_title()
	await t.process_frame
	sh.slots.enter(1)   # 进档案 1 开普通局：每日那一局不受影响
	await t.process_frame
	_eq(sh.persistence.world["daily"], "", "档案 1 的局是普通局")
	sh.back_to_title()
	await t.process_frame
	_eq(sh.meta.daily_status(other), Daily.LIVE, "普通局不覆盖每日局：那天仍是进行中")
	sh.meta.press_daily("2099-01-02")
	_ok(cb.is_open() and cb.body_text() == UIStrings.t("daily_confirm_overwrite", ["2099-01-02"]), "另一天：提示会覆盖没打完的每日局")
	cb.accept()
	await t.process_frame
	sh.back_to_title()
	await t.process_frame
	_eq(sh.meta.daily_status(other), Daily.ABANDONED, "被覆盖的那天：已中断")
	sh.meta.press_daily(other)
	_ok(cb.is_open() and cb.body_text() == UIStrings.t("daily_refused_done"), "已中断的那天不能重开")
	cb.cancel()
	_ok(sh.meta.daily_status_text(other).contains("已中断"), "状态文字：" + sh.meta.daily_status_text(other))


func _respawn() -> void:
	t.paused = false
	var paths := [main.settings_path, main.playtest_log_path]
	gr.free()
	await t.process_frame
	var inst := (load("res://src/office/game_root.tscn") as PackedScene).instantiate() as GameRoot
	main = inst.get_node(GameRoot.GAME_PATH) as GameController
	main.settings_path = paths[0]
	main.playtest_log_path = paths[1]
	main.banner_seconds = 0.0
	main.year_banner_seconds = 0.0
	main.audit_banner_seconds = 0.0
	main.toast_seconds = 0.0
	t.call("configure", inst.get_node("Shell") as Shell)
	t.root.add_child(inst)
	gr = inst
	await t.process_frame
	await t.process_frame
	sh = inst.shell
	t.set("gr", gr)
	t.set("sh", sh)
	t.set("main", main)
	main.sfx.connect(func(id: String) -> void: t.get("sfx_counts")[id] = _sfx(id) + 1)


func _until(cond: Callable) -> bool:
	var waited := 0.0
	while waited < 5.0:
		if cond.call():
			return true
		await t.process_frame
		waited += t.root.get_process_delta_time()
	return false
