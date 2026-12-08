extends RefCounted
## smoke_ui.gd 的一部分：第二轮试玩反馈（开局界面、难度说明、牌堆图标、上次成绩、布局）的界面检查。
## 档案位改造后：开局界面不再有难度 / 种子（DifficultyPicker 单独测），「重开」= 确认后同难度新种子。
## 由 smoke_ui.gd 构造并调用（共享它的 _ok / _eq 计数与鼠标事件注入）。
## start_checks 必须在 main 刚 _ready、开局界面还开着时调用；结束时留下一局「标准」难度的对局，
## 后面的 new_run(seed) 都沿用标准难度（与旧检查的期望一致）。

const LANG := "zh"

var t: SceneTree   ## smoke_ui.gd 本身（extends SceneTree）
var _fb = null     ## 借 smoke_feedback.gd 的 move()


func _init(tree: SceneTree) -> void:
	t = tree
	_fb = (load("res://tests/smoke_feedback.gd") as GDScript).new(tree)


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func _click(c: Control) -> void:
	t.call("_click", c)


# ======================== 开局界面 ========================

func start_checks(main) -> void:
	var data: GameData = main.data
	var ss: StartScreen = main.modal().find_child("StartScreen", true, false)
	_eq(main.modal_tag(), "start", "启动先显示开局界面（不自动开局）")
	_ok(main.state == null, "开局界面上还没有对局")
	_ok(ss != null and ss.is_visible_in_tree(), "开局界面内容可见")
	if ss == null:
		return
	_eq(main.modal_button(0).text, UIStrings.t("btn_start"), "开局界面「开始」按钮")
	_ok(main.modal_button(1) == null, "启动时没有「取消」（没有可回去的对局）")
	_eq(ss.last_text(), UIStrings.t("start_last_none"), "没有上次成绩时的提示")
	_ok(ss.find_child("SeedEdit", true, false) == null and ss.find_child("Diff_standard", true, false) == null,
		"开局界面不再有种子框与难度（档案位改造：难度归档案位，种子只内部用）")
	_picker_checks(data)
	# 控制器难度 = 严格（外壳按档案位设）+ 开发用预设种子 → 开始
	main.difficulty = "strict"
	main.show_start("4242")
	main.modal_accept()
	var s: RunState = main.state
	_ok(s != null and s.difficulty == "strict", "开局用控制器的难度：严格")
	if s == null:
		return
	_eq(s.seed, 4242, "预设种子生效")
	_eq(main.modal_tag(), "", "开局后开局界面关闭")
	_eq(Run.threshold(s), int(data.difficulty["strict"]["thr"]), "严格档第 1 季阈值")
	_ok(main.get_node("%DiffLabel").text.contains(UIStrings.difficulty_name("strict")), "顶栏显示难度")
	_restart_checks(main, s)
	await t.process_frame


## 重开 → 确认「放弃这一局重来？」→ 取消回原局；确认 → 同难度、新随机种子；局中改难度（pending）。
func _restart_checks(main, s: RunState) -> void:
	var data: GameData = main.data
	main.restart_run()
	_eq(main.modal_tag(), "restart", "重开先确认")
	_eq(main.modal_body(), UIStrings.t("restart_body"), "确认文案「放弃这一局重来？」")
	main.modal_cancel()
	_ok(main.state == s and main.modal_tag() == "", "取消回到原局，状态不变")
	main.restart_run()
	main.modal_accept()
	_ok(main.state != s and main.state.season_idx == 0, "确认 → 开了新局")
	_eq(main.state.difficulty, "strict", "重开保留难度")
	_ok(main.state.seed >= 0 and main.state.seed < GameController.SEED_MAX, "重开用随机种子：%d" % main.state.seed)
	# 控制器难度换成宽松（= 档案位改了难度）后重开
	main.difficulty = "loose"
	main.restart_run()
	main.modal_accept()
	_eq(main.state.difficulty, "loose", "重开用当前难度：宽松")
	_eq(Run.threshold(main.state), int(data.difficulty["loose"]["thr"]), "宽松档阈值")
	# 局中改难度：本季不变（pending），之后的新局立刻用新难度
	_ok(main.set_pending_difficulty("standard"), "改难度：标准")
	_eq(main.state.pending_difficulty, "standard", "对局里记成 pending")
	_eq(main.state.difficulty, "loose", "本季难度不变")
	_eq(main.difficulty, "standard", "控制器难度立刻换（之后的新局用）")
	_ok(not main.set_pending_difficulty("nightmare"), "未知难度被拒")
	main.restart_run()
	main.modal_accept()
	_eq(main.state.difficulty, "standard", "重开 → 标准")
	# 预设种子后取消（有对局时开局界面有「取消」）
	main.show_start("123")
	_ok(main.modal_button(1) != null and main.modal_button(1).text == UIStrings.t("btn_cancel"), "对局中开局界面有「取消」")
	main.modal_cancel()
	_eq(main.modal_tag(), "", "预设后取消")


## DifficultyPicker（标题建档页 / 暂停设置用；从开局界面挪过去的三档说明与严格档锁）。
func _picker_checks(data: GameData) -> void:
	var dp := DifficultyPicker.new(true)
	dp.setup(data)
	for id in ["loose", "standard", "strict"]:
		var d: Dictionary = data.difficulty[id]
		_ok(dp.radio(id) != null and not dp.radio(id).disabled, "难度 %s 可选（灰盒阶段三档都开）" % id)
		var line := dp.line_text(id)
		_eq(line, DifficultyPicker.difficulty_line(data, id), "难度 %s 的说明行" % id)
		_ok(line.contains(str(int(d["thr"]))) and line.contains(String.num(float(d["audit_mul"]), 2)),
			"难度 %s 说明行的数字来自 quotas.json：%s" % [id, line])
	var strict_fake := String.num(float(data.difficulty["strict"]["fake_mul"]), 2)
	_ok(dp.line_text("strict").contains(strict_fake), "严格档显示假账嫌疑 ×%s（来自 quotas.json）" % strict_fake)
	dp.select("strict")
	_eq(dp.selected_difficulty(), "strict", "选严格")
	dp.set_strict_locked(true)
	_ok(dp.radio("strict").disabled and dp.radio("strict").text.contains(UIStrings.t("start_locked")), "严格档锁住时不可选")
	_eq(dp.selected_difficulty(), "standard", "锁住时选中的严格退回标准")
	dp.set_strict_locked(false)
	_ok(not dp.radio("strict").disabled, "解锁后可选")
	dp.free()


## 结算后「再来一局」回到开局界面时：上次成绩已写进设置文件，并显示在界面上。
func result_checks(main, end_state: RunState, settings_path: String) -> void:
	var want := UISettings.make_result(end_state)
	var cf := ConfigFile.new()
	_eq(cf.load(settings_path), OK, "结算后设置文件存在")
	var got := UISettings.as_result(cf.get_value(UISettings.SEC_STATS, UISettings.KEY_LAST, {}))
	_eq(got, want, "stats/last_result 写入本局成绩")
	var ss: StartScreen = main.modal().find_child("StartScreen", true, false)
	var txt := ss.last_text()
	_eq(txt, StartScreen.last_result_text(main.data, want), "开局界面显示上次成绩")
	_ok(txt.contains(UIStrings.difficulty_name(end_state.difficulty)) and txt.contains(str(end_state.seed)),
		"上次成绩含难度与种子：" + txt)
	if not end_state.won:
		_ok(txt.contains(main.data.season_name(end_state.season_idx, LANG)), "出局时显示第几季")
	_eq(main.difficulty, end_state.difficulty, "再来一局保留难度")
	_ok(main.modal_button(1) == null, "对局已结束：开局界面没有「取消」")
	_ok(UISettings.as_result({"season": "x"}).is_empty(), "形状不对的成绩记录当没有")


## 新实例（读同一个设置文件）：开局界面读回上次成绩。
func bare_checks(bare) -> void:
	_eq(bare.modal_tag(), "start", "新实例也先到开局界面")
	_ok(not bare.settings.last_result.is_empty(), "新实例读回上次成绩")
	var ss: StartScreen = bare.modal().find_child("StartScreen", true, false)
	_ok(ss != null and ss.last_text().begins_with("上次"), "新实例开局界面显示上次成绩：" + (ss.last_text() if ss else ""))


# ======================== 牌堆图标 ========================

func pile_checks(main) -> void:
	main.new_run(12345)
	await t.process_frame
	var dp: PileIcon = main.get_node("%DrawPile")
	var xp: PileIcon = main.get_node("%DiscardPile")
	var s: RunState = main.state
	_eq(dp.count, s.deck.size(), "抽牌堆图标数字 = state.deck.size()")
	_eq(xp.count, s.discard.size(), "弃牌堆图标数字 = state.discard.size()")
	_eq(dp.count_text(), str(s.deck.size()), "抽牌堆数字文本")
	# 位置：抽牌堆在手牌左边，弃牌堆在手牌右边、回车按钮左边
	var first: Rect2 = main.card_view(0).get_global_rect()
	var last: Rect2 = main.card_view(s.hand.size() - 1).get_global_rect()
	var recalc: Button = main.get_node("%RecalcButton")
	_ok(dp.get_global_rect().end.x <= first.position.x, "抽牌堆图标在手牌左端")
	_ok(xp.get_global_rect().position.x >= last.end.x and xp.get_global_rect().end.x <= recalc.get_global_rect().position.x,
		"弃牌堆图标在手牌右边、回车按钮左边")
	# 一回合后：没打出的手牌进弃牌堆，数字跟着变
	main.select_hand(0)
	main.click_cell(0)
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	main.skip_animation()
	s = main.state
	_ok(s.discard.size() > 0, "一回合后弃牌堆有牌")
	_eq(dp.count, s.deck.size(), "重算后抽牌堆数字实时更新")
	_eq(xp.count, s.discard.size(), "重算后弃牌堆数字实时更新")
	# 悬停 → 详情面板
	var det: DetailPanel = main.get_node("%DetailPanel")
	_fb.move(dp.get_global_rect().get_center())
	_eq(det.title_text(), UIStrings.t("pile_draw_title", [s.deck.size()]), "悬停抽牌堆：详情标题含张数")
	_eq(det.help_text(), UIStrings.t("pile_draw_body"), "悬停抽牌堆：详情说明洗回规则")
	_fb.move(xp.get_global_rect().get_center())
	_eq(det.title_text(), UIStrings.t("pile_discard_title", [s.discard.size()]), "悬停弃牌堆：详情标题含张数")
	_ok(not main.tooltip().is_shown(), "悬停牌堆图标不弹浮窗")
	_fb.move(Vector2(4, 4))
	# 点击 → 牌库弹窗只显示那一组
	for pair in [[dp, "deck", s.deck.size()], [xp, "discard", s.discard.size()]]:
		var g: String = pair[1]
		_click(pair[0])
		_eq(main.modal_tag(), "deck", "点%s图标打开牌库弹窗" % g)
		_eq(main.modal_title(), UIStrings.t("deck_modal_title_" + g), "弹窗标题是这一堆")
		var dbr: DeckBrowser = main.deck_browser()
		var only_ok := true
		for other in DeckBrowser.GROUPS:
			only_ok = only_ok and dbr.group_visible(other) == (other == g)
		_ok(only_ok, "点%s图标只显示这一组" % g)
		var total := 0
		for c in dbr.chips(g):
			total += int(c.get_meta("count"))
		_eq(total, int(pair[2]), "%s组小卡张数之和 = 图标数字" % g)
		main.modal_cancel()
	_eq(main.modal_tag(), "", "关闭牌库弹窗")


# ======================== 布局 ========================

## 4 个宏 + 详情面板，整窗最小尺寸仍在 960×540 以内；详情面板紧跟在审计嫌疑下面。
func layout_checks(main) -> void:
	main.new_run(12345)
	var st: RunState = main.state.clone()
	var ids: Array = main.data.macro_ids.slice(0, 4)
	st.macros = PackedStringArray(ids)
	main.state = st
	main.render()
	await t.process_frame
	await t.process_frame
	var vp: Vector2 = main.get_viewport_rect().size
	var win: Control = main.get_node("%Window")
	var need: Vector2 = win.get_combined_minimum_size()
	_ok(need.x <= vp.x - 12.0 + 0.5 and need.y <= vp.y - 12.0 + 0.5, "4 个宏时整窗最小尺寸 %s 不超出 960×540" % str(need))
	var det: DetailPanel = main.get_node("%DetailPanel")
	_eq(det.get_index(), 1, "详情面板在审计嫌疑下面")
	_ok(det.get_global_rect().end.y <= vp.y, "详情面板在视口内")
	var ml: Array = main.side_view().macro_labels()
	_eq(ml.size(), ids.size(), "4 个宏各一行")
	if not ml.is_empty():
		var panel: Control = (ml[0] as Control).get_parent().get_parent()
		var lastr: Rect2 = (ml[ml.size() - 1] as Control).get_global_rect()
		_ok(lastr.end.y <= panel.get_global_rect().end.y + 0.5, "4 个宏都在宏面板里，没被裁掉")


# ======================== 试玩日志 ========================

func log_checks(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		_ok(false, "读不到试玩日志 " + path)
		return
	var lines := f.get_as_text().strip_edges().split("\n")
	f.close()
	var starts := 0
	var with_diff := 0
	var strict_4242 := false
	var restarts := 0
	for k in range(1, lines.size()):
		var cols := lines[k].split(",")
		if cols.size() < 7:
			continue
		if cols[2] == "run_start":
			starts += 1
			if cols[6].begins_with("difficulty="):
				with_diff += 1
			if cols[1] == "4242" and cols[6] == "difficulty=strict":
				strict_4242 = true
		elif cols[2] == "restart":
			restarts += 1
	_ok(starts > 0 and with_diff == starts, "每条 run_start 的 extra 都带难度（%d/%d）" % [with_diff, starts])
	_ok(strict_4242, "run_start 记下严格难度")
	_eq(restarts, 3, "重开后真开了新局才记 restart（取消不记）")
