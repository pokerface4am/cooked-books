extends SceneTree
## 主界面无头冒烟测试：tools\godot.cmd --headless --path <repo> -s res://tests/smoke_ui.gd
## 实例化 main.tscn，通过控制器的公开方法模拟玩家操作：
##   选第 0 张手牌 → 放 A1 → 悬停预览 → 放 B1 再拿回 → 重算（custom_step 跳完动画）
##   → 检查 recalcs_used == 1、A1 格显示了数值；
##   然后每回合放 1 张一直打到结算（经过嫌疑确认框的取消 / 确定、过季横幅、季末商店），
##   第 1 次商店三步都走（领牌 / 领宏 / 删牌，含 can_delete 为假时按钮禁用）；
##   之后同种子再打到第 1 次商店，三步全跳过；
##   结算页检查文案与两个按钮（同种子重玩 / 再来一局），最后检查试玩日志、设置（扫描线 / 快速重算）读写
##   （设置界面在外壳，见 smoke_shell.gd）。
## 试玩反馈轮的检查（详情面板 / 弹窗 tooltip、长描述换行、拖拽、牌库弹窗、表头、help 数据）在 smoke_feedback.gd；
## 第二轮（开局界面 / 难度、牌堆图标、上次成绩、布局不超出 960×540）在 smoke_round2.gd。
## 审计规则可见化（4 条规则的审计季标记、动画跳过抽查行、横幅排队与文案）在 smoke_audit.gd。
## 运行时切语言与音效事件（M4a）在 smoke_lang.gd。
## M7 首局引导（三条按序、存盘、读档不重复、每日局不出、过季完成）在 smoke_ui_guide.gd。
## 规则扩展 ABCF 的界面（顶栏评级、×N 重算次数、负值红字、读环境牌的说明、新牌公式、结算页流派）在 smoke_ui_abcf.gd。
## 横幅时长全设 0（流程同步）；smoke_audit 临时把年初横幅设长来测排队。
## 启动先到开局界面：开头经开局界面开一局，之后用 new_run(seed)（沿用当前难度）跳过界面。
## 设置写到 SETTINGS_PATH，不碰真实的 user://settings.cfg。
## 退出码：0 通过；1 有断言失败；2 超时（多半是脚本运行时错误让协程中止了）。

const MAIN := "res://src/ui/main.tscn"
const LOG_PATH := "user://playtest_smoke.csv"
const TIMEOUT_S := 60.0
const MAX_STEPS := 300
const SEED := 2   ## 按本套打法第 1 季能过、进商店（M5 审计规则改为开局连抽两条后 RNG 变了，由 12345 重挑）
const SETTINGS_PATH := "user://settings_smoke.cfg"
const REAL_SETTINGS := "user://settings.cfg"

var _fails := PackedStringArray()
var _checks := 0
var _fb = null   ## smoke_feedback.gd
var _r2 = null   ## smoke_round2.gd
var _au = null   ## smoke_audit.gd
var _lang = null ## smoke_lang.gd（M4a：切语言 + 音效事件）
var _abcf = null ## smoke_ui_abcf.gd（2026-10-17 规则扩展的界面）


func _initialize() -> void:
	create_timer(TIMEOUT_S).timeout.connect(_on_timeout)
	_run()


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	for f in [LOG_PATH, SETTINGS_PATH]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	var real_mtime := _mtime(REAL_SETTINGS)
	_parse_seed_checks()
	var packed := load(MAIN) as PackedScene
	_ok(packed != null, "加载 main.tscn")
	if packed == null:
		_finish(t0)
		return
	var main = packed.instantiate()
	_ok(main is GameController, "根节点是 GameController")
	if not (main is GameController):
		_finish(t0)
		return
	main.playtest_log_path = LOG_PATH
	main.settings_path = SETTINGS_PATH
	main.banner_seconds = 0.0
	main.year_banner_seconds = 0.0
	main.audit_banner_seconds = 0.0
	main.toast_seconds = 0.0
	root.add_child(main)
	_fb = (load("res://tests/smoke_feedback.gd") as GDScript).new(self)
	_r2 = (load("res://tests/smoke_round2.gd") as GDScript).new(self)
	_au = (load("res://tests/smoke_audit.gd") as GDScript).new(self)
	_lang = (load("res://tests/smoke_lang.gd") as GDScript).new(self)
	_abcf = (load("res://tests/smoke_ui_abcf.gd") as GDScript).new(self)
	_lang.watch_sfx(main)
	await process_frame
	await process_frame

	# ---- 开局界面（第二轮）：启动不自动开局；三档选择、种子框、重开回界面 ----
	await _r2.start_checks(main)
	_ok(main.state != null, "经开局界面开局成功")
	_ok(not main.scanlines_on(), "默认关扫描线（CRT 叠层隐藏）")
	_ok(not main.animator_fast(), "默认不快速重算")
	main.new_run(SEED)   # 固定种子，结果可复现
	var s: RunState = main.state
	_ok(s != null, "开局成功")
	_eq(s.seed, SEED, "种子")
	if s == null:
		_finish(t0)
		return
	_eq(s.phase, RunState.Phase.PLAY, "开局在出牌阶段")
	_ok(s.hand.size() > 0, "开局有手牌")
	_eq(main.hand_view_count(), s.hand.size(), "手牌 CardView 数 = 手牌数")
	_eq(main.modal_tag(), "", "开局没有弹窗")

	# ---- 选第 0 张 → 放 A1 ----
	var card0: int = s.hand[0]["card"]
	var hand_n: int = s.hand.size()
	main.select_hand(0)
	_eq(main.selected, 0, "选中第 0 张")
	main.click_cell(0)
	s = main.state
	_eq(s.board[0], card0, "A1 放入了第 0 张手牌")
	_eq(s.hand.size(), hand_n - 1, "手牌少 1 张")
	_eq(main.selected, -1, "放完取消选中")
	_eq(main.cell_view(0).name_text(), s.data.cards.name(card0, "zh"), "A1 显示牌名")
	_eq(main.cell_view(0).value_text(), UIStrings.t("cell_pending"), "A1 未重算显示「待重算」")

	# ---- 悬停预览与箭头 ----
	main.hover_cell(0)
	_ok(main.preview_text().begins_with("A1 · "), "悬停 A1 预览文本：" + main.preview_text())
	var deps: PackedInt32Array = Run.preview_cell(s, 0)["dependents"]
	_eq(main.arrow_count(), deps.size(), "箭头数 = 依赖格数")
	main.unhover_cell(0)
	_eq(main.preview_text(), UIStrings.t("preview_default"), "移开后预览复位")

	# ---- 放 B1 再拿回 ----
	if s.hand.size() > 0:
		var n_before: int = s.hand.size()
		main.select_hand(0)
		main.click_cell(1)
		_ok(main.state.board[1] >= 0, "B1 放入")
		main.click_cell(1)
		_eq(main.state.board[1], -1, "点本回合放的 B1 = 拿回")
		_eq(main.state.hand.size(), n_before, "拿回后手牌数复原")

	# ---- 重算 ----
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	_ok(main.is_animating(), "重算后进入动画")
	await process_frame
	main.skip_animation()
	_ok(not main.is_animating(), "custom_step 跳完动画")
	s = main.state
	_eq(s.recalcs_used, 1, "recalcs_used == 1")
	var txt: String = main.cell_view(0).value_text()
	_ok(_looks_like_number(txt), "A1 显示数值：「%s」" % txt)
	_eq(txt, NumberFormat.fmt(s.values[0]), "A1 显示的值 = state.values[0]")

	# ---- 一直打到结算 ----
	var steps := 0
	var saw_cancel := false
	var shops := 0
	while steps < MAX_STEPS:
		steps += 1
		var tag: String = main.modal_tag()
		if tag == "end":
			break
		if tag == "shop":
			shops += 1
			if shops == 1:
				await _shop_full(main)
			else:
				main.modal_accept()
			continue
		s = main.state
		if s.phase != RunState.Phase.PLAY:
			await process_frame
			continue
		if s.hand.size() > 0:
			main.select_hand(0)
			main.click_cell(steps % 20)
		main.request_recalc()
		if main.modal_tag() == "confirm":
			if not saw_cancel:
				saw_cancel = true
				main.modal_cancel()
				_ok(not main.is_animating(), "确认框取消后不重算")
				main.request_recalc()
			main.modal_accept()
		if main.is_animating():
			main.skip_animation()
			_check_values_shown(main)
	_eq(main.modal_tag(), "end", "打到结算页（%d 步，经过 %d 次商店）" % [steps, shops])
	_eq(main.state.phase, RunState.Phase.END, "状态为 END")
	_ok(shops >= 1, "至少经过 1 次商店，实际 %d" % shops)
	print("  打到结算：%d 步，%d 次商店，结局 %s" % [steps, shops, main.state.end_reason])

	# ---- 结算页 ----
	await _end_page(main)

	# ---- 再来一局：回开局界面（显示刚写入的上次成绩），再点「开始」 ----
	var old_seed: int = main.state.seed
	var end_state: RunState = main.state
	main.modal_accept()
	_eq(main.modal_tag(), "start", "再来一局回到开局界面")
	_r2.result_checks(main, end_state, SETTINGS_PATH)
	main.modal_accept()
	s = main.state
	_eq(s.phase, RunState.Phase.PLAY, "再来一局回到出牌阶段")
	_eq(s.recalcs_used, 0, "新局 recalcs_used == 0")
	_eq(main.modal_tag(), "", "新局没有弹窗")
	print("  旧种子 %d → 新种子 %d" % [old_seed, s.seed])

	# ---- 同种子再打到第 1 次商店：三步全跳过 ----
	main.new_run(SEED)
	_play_to_shop(main)
	_eq(main.modal_tag(), "shop", "同种子再次到达商店")
	if main.modal_tag() == "shop":
		_shop_skip(main)

	# ---- 真实鼠标事件：点手牌 → 点 A2（走 GUI 输入路径，而不是直接调控制器方法） ----
	main.new_run(SEED)   # 回到固定种子的第 0 回合，下面的操作结果可复现
	await process_frame   # 等容器重新排版（新加的 CardView 下一帧才有位置）
	s = main.state
	_ok(s.hand.size() > 0 and s.board[5] < 0, "鼠标测试前置条件")
	if s.hand.size() > 0 and s.board[5] < 0:
		var card_k: int = s.hand[0]["card"]
		var cv: Control = main.card_view(0)
		_click(cv)
		_eq(main.selected, 0, "鼠标点第 0 张手牌 = 选中")
		_click(main.cell_view(5))
		_eq(main.state.board[5], card_k, "鼠标点 A2 = 放入")
		_click(main.cell_view(5))
		_eq(main.state.board[5], -1, "再点 A2 = 拿回")

	# ---- 键盘：Esc 取消选中、回车重算、动画中再按回车跳到结束 ----
	main.select_hand(0)
	_key(KEY_ESCAPE)
	_eq(main.selected, -1, "Esc 取消选中")
	_key(KEY_ENTER)
	if main.modal_tag() == "confirm":
		_key(KEY_ENTER)
	_ok(main.is_animating(), "回车触发重算动画")
	await process_frame
	_key(KEY_ENTER)
	_ok(not main.is_animating(), "动画中再按回车跳到结束")
	_eq(main.state.recalcs_used, 1, "键盘重算后 recalcs_used == 1")

	# ---- 规则面板 + 设置 ----
	main.show_rules()
	_eq(main.modal_tag(), "rules", "规则面板打开")
	await _settings_checks(main)
	main.modal_cancel()
	_eq(main.modal_tag(), "", "Esc 关闭规则面板")

	# ---- 试玩反馈轮：表头 / help 数据、tooltip、拖拽、牌库弹窗 ----
	_fb.data_checks(main)
	await _fb.detail_checks(main)
	await _fb.drag_checks(main)
	await _fb.deck_checks(main)

	# ---- 第二轮：牌堆图标、布局、试玩日志里的难度 ----
	await _r2.pile_checks(main)
	await _r2.layout_checks(main)
	_r2.log_checks(LOG_PATH)

	# ---- 试玩日志 ----
	_check_log()

	# ---- 审计规则可见化：斜纹 / 角标 / 紧迫 / 加急 / 详情提示、动画跳过抽查行、横幅 ----
	await _au.checks(main)

	# ---- 规则扩展 ABCF：评级 / 重算次数 / 负值 / 读环境的牌 / 新牌公式 / 结算流派（含英文与宽度） ----
	await _abcf.checks(main)

	# ---- M4a：音效事件；运行时切语言（弹窗 / 开局界面 / 商店里切、英文布局、切回中文） ----
	await _lang.sfx_checks(main)
	await _lang.lang_checks(main, SETTINGS_PATH)

	main.queue_free()
	await process_frame
	await (load("res://tests/smoke_ui_guide.gd") as GDScript).new(self).checks()   # M7 首局引导（自建实例）

	# ---- 主题文件缺失时回退到代码主题，照样能玩 ----
	var bare = packed.instantiate()
	bare.theme_path = "res://theme/__missing__.tres"
	bare.playtest_log_path = ""
	bare.settings_path = SETTINGS_PATH
	root.add_child(bare)
	await process_frame
	_r2.bare_checks(bare)
	_ok(bare.theme != null and bare.theme.has_stylebox("panel", "PanelContainer"), "缺主题时用回退主题")
	_ok(bare.scanlines_on(), "新实例读回设置：扫描线开")
	_ok(bare.animator_fast(), "新实例读回设置：快速重算开")
	bare.new_run(SEED)
	bare.select_hand(0)
	bare.click_cell(0)
	bare.request_recalc()
	if bare.modal_tag() == "confirm":
		bare.modal_accept()
	bare.skip_animation()
	_eq(bare.state.recalcs_used, 1, "回退主题下重算一次")
	_ok(_looks_like_number(bare.cell_view(0).value_text()), "回退主题下 A1 显示数值")
	bare.queue_free()
	await process_frame
	_eq(_mtime(REAL_SETTINGS), real_mtime, "没碰真实设置文件 " + REAL_SETTINGS)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS_PATH))
	_finish(t0)


# ======================== 商店 ========================

## 第 1 次商店：三步都走一遍（鼠标点牌 / 宏 / 删牌按钮，最后点「进入下一季」）。
func _shop_full(main) -> void:
	await process_frame
	await process_frame   # 等弹窗与流式容器排版
	var s: RunState = main.state
	var sp: ShopPanel = main.shop_panel()
	_ok(sp != null and sp.is_visible_in_tree(), "商店面板可见")
	await _fb.shop_checks(main)
	_ok(main.modal_title().begins_with(Run.season_name(s)), "商店标题：" + main.modal_title())
	var owned0 := Run.owned_count(s)
	var macros0: int = s.macros.size()
	var season0: int = s.season_idx
	var offer: Array = s.shop["cards"]
	_eq(offer.size(), 3, "三选一供应 3 张")
	_ok(sp.next_hint_text().contains(NumberFormat.fmt(float(RuleCompiler.quota_for(s.data, season0 + 1,
		s.macros, s.difficulty)))), "下一季提示含目标：" + sp.next_hint_text())

	# can_delete 为假：注入一个只剩 deck_min 张牌的商店状态，按钮应全部禁用并提示
	await _shop_cannot_delete(main)
	s = main.state

	# 1 · 三选一：点第 2 张 → 选中；再点 → 取消；点第 1 张 → 选中
	_click(sp.card_view(1))
	_eq(int(main.state.shop["card_taken"]), 1, "鼠标点商店第 2 张 = 领它")
	_click(sp.card_view(1))
	_eq(int(main.state.shop["card_taken"]), -1, "再点 = 取消")
	main.shop_pick_card(0)
	_eq(int(main.state.shop["card_taken"]), 0, "改领第 1 张")
	# 2 · 宏
	var mo: Array = s.shop["macros"]
	if mo.is_empty():
		_ok(not sp.macro_view(0).visible, "本季不供应宏时不显示宏卡")
	else:
		_click(sp.macro_view(0))
		_eq(String(main.state.shop["macro_taken"]), String(mo[0]), "鼠标点宏卡 = 领宏")
		main.shop_pick_macro(String(mo[0]))
		_eq(String(main.state.shop["macro_taken"]), "", "再点宏卡 = 取消")
		main.shop_pick_macro(String(mo[mo.size() - 1]))
	# 3 · 删牌
	var btns: Array = sp.delete_buttons()
	_eq(btns.size(), owned0, "删牌按钮数 = 拥有牌数")
	_ok(btns.size() > 0 and not (btns[0] as Button).disabled, "可删时按钮可用")
	var list: Array = ShopPanel.deletable_cards(main.state)
	var del_card: int = list[0]["card"]
	_click(btns[0])
	_eq(int(main.state.shop["deleted_card"]), del_card, "鼠标点第 1 个删牌按钮 = 删掉它")
	_eq(Run.owned_count(main.state), owned0 - 1, "删后拥有牌数 -1")
	_ok(not sp.delete_list_visible(), "删后按钮排隐藏")
	_ok(sp.delete_head_text().contains(main.state.data.cards.name(del_card, "zh")), "显示已删：" + sp.delete_head_text())
	main.shop_delete_card(int(list[1]["uid"]))
	_eq(Run.owned_count(main.state), owned0 - 1, "每次商店只能删 1 张")
	# 回车防误触：刚打开的商店里马上按回车不应跳过
	main.show_shop()
	_key(KEY_ENTER)
	_eq(main.modal_tag(), "shop", "商店刚打开时回车被挡住（防连按跳过）")
	await process_frame
	# 进入下一季（点真按钮）
	var taken_card: int = offer[0]
	var with_macro: bool = String(main.state.shop["macro_taken"]) != ""
	_click(main.modal_button(0))
	var n: RunState = main.state
	_eq(n.phase, RunState.Phase.PLAY, "进入下一季后回到出牌阶段")
	_eq(n.season_idx, season0 + 1, "季 +1")
	_eq(main.modal_tag(), "", "商店关闭")
	_eq(Run.owned_count(n), owned0, "领 1 删 1 后拥有牌数不变")
	_eq(n.macros.size(), macros0 + (1 if with_macro else 0), "领的宏已加入")
	var found := false
	for pile in [n.deck, n.discard, n.hand]:
		for e in pile:
			if int(e["card"]) == taken_card and int(e["uid"]) >= s.next_uid:
				found = true
	_ok(found, "领的新牌进了牌堆（新 uid）")


## 注入一个只剩 deck_min 张牌的商店状态（拷贝），检查删牌按钮禁用；再把原状态放回去。
func _shop_cannot_delete(main) -> void:
	var orig: RunState = main.state
	var st: RunState = orig.clone()
	var keep: int = st.data.deck_min
	st.deck = (st.deck + st.discard + st.hand).slice(0, keep)
	st.discard = []
	st.hand = []
	for i in st.board.size():
		if st.board[i] >= 0:
			st.clear_cell(i)
	main.state = st
	main.show_shop()
	await process_frame
	var sp: ShopPanel = main.shop_panel()
	_ok(not Run.can_delete(st), "注入状态 can_delete 为假")
	var btns: Array = sp.delete_buttons()
	_eq(btns.size(), keep, "注入状态的删牌按钮数")
	var all_disabled := true
	for b in btns:
		all_disabled = all_disabled and (b as Button).disabled
	_ok(all_disabled, "can_delete 为假时删牌按钮全部禁用")
	_eq(sp.delete_note_text(), UIStrings.t("shop_delete_min", [keep]), "提示牌库不能少于 N 张")
	main.shop_delete_card(int(st.deck[0]["uid"]))
	_eq(Run.owned_count(main.state), keep, "can_delete 为假时删牌命令被拒")
	# 审计季相关文案：把季号挪到第 3 季（下一季是审计季 1）和审计季 1（审计通过）看提示
	var st2: RunState = orig.clone()
	st2.season_idx = 2
	_ok(ShopPanel.next_season_hint(st2).contains("审计季阈值"), "下一季是审计季时提示阈值降低")
	st2.season_idx = 3
	main.state = st2
	main.show_shop()
	_ok(main.modal_title().ends_with(UIStrings.t("shop_title_audit")), "审计季通过时标题加「审计通过」")
	main.state = orig
	main.show_shop()
	await process_frame
	_eq(sp.delete_buttons().size(), Run.owned_count(orig), "放回原状态后删牌按钮重建")


## 每回合放 1 张、重算，直到出现商店或结算页（确认框一律确定）。
func _play_to_shop(main) -> void:
	for step in MAX_STEPS:
		var tag: String = main.modal_tag()
		if tag == "shop" or tag == "end":
			return
		var st: RunState = main.state
		if st.hand.size() > 0:
			main.select_hand(0)
			main.click_cell((step + 1) % 20)
		main.request_recalc()
		if main.modal_tag() == "confirm":
			main.modal_accept()
		if main.is_animating():
			main.skip_animation()


## 商店三步全跳过，直接进入下一季。
func _shop_skip(main) -> void:
	var s: RunState = main.state
	var owned0 := Run.owned_count(s)
	var macros0: int = s.macros.size()
	main.modal_accept()
	var n: RunState = main.state
	_eq(n.season_idx, s.season_idx + 1, "跳过商店：季 +1")
	_eq(Run.owned_count(n), owned0, "跳过商店：拥有牌数不变")
	_eq(n.macros.size(), macros0, "跳过商店：宏数不变")


# ======================== 结算页 ========================

func _end_page(main) -> void:
	var end_state: RunState = main.state
	var body: String = main.modal_body()
	_ok(main.modal_title() == UIStrings.t("end_win") or main.modal_title() == UIStrings.t("end_lose"),
		"结算标题：" + main.modal_title())
	_ok(body.contains(UIStrings.t("end_seed", [end_state.seed])), "结算页含种子")
	_ok(body.contains(NumberFormat.fmt(float(end_state.stats["total_profit"]))), "结算页含总利润")
	match end_state.end_reason:
		"suspicion":
			_ok(body.contains("阈值 %d" % Run.threshold(end_state)), "出局原因含阈值：" + body)
		"quota":
			_ok(body.contains(NumberFormat.fmt(float(Run.quota(end_state)))), "出局原因含目标：" + body)
	_eq(main.modal_button(0).text, UIStrings.t("btn_again"), "结算按钮 1「再来一局」")
	_eq(main.modal_button(1).text, UIStrings.t("btn_same_seed"), "结算按钮 2「同种子重玩」")
	_key(KEY_ENTER)
	_eq(main.modal_tag(), "end", "结算页刚打开时回车被挡住")
	# 同种子重玩（点真按钮）：开局手牌与直接 Run.start 同种子一致
	await process_frame
	_click(main.modal_button(1))
	var s: RunState = main.state
	_eq(s.seed, end_state.seed, "同种子重玩：种子不变")
	_eq(s.phase, RunState.Phase.PLAY, "同种子重玩：回到出牌阶段")
	_eq(s.season_idx, 0, "同种子重玩：第 1 季")
	_eq(s.difficulty, end_state.difficulty, "同种子重玩：难度不变")
	var fresh: RunState = Run.start(main.data, end_state.seed, end_state.difficulty, main.data.params).state
	_eq(_hand_cards(s), _hand_cards(fresh), "同种子重玩：开局手牌一致")
	# 放回结算状态，留给后面的「再来一局」
	main.state = end_state
	main.show_end()
	_eq(main.modal_tag(), "end", "重新打开结算页")


# ======================== 设置 ========================

## 设置的界面在外壳的设置面板（smoke_shell.gd 测）；这里只测控制器的 setter、存盘与应用。
func _settings_checks(main) -> void:
	await process_frame
	_ok(main.modal().find_child("SettingsBox", true, false) == null, "规则面板里不再有设置区（统一走外壳设置面板）")
	_ok(not main.modal().find_child("ContentSlot", true, false).visible, "规则面板没有内容区")
	_ok(main.stand_button() != null and not main.stand_button().visible, "单独跑 main.tscn 时「起身」按钮隐藏")
	main.set_scanlines(true)
	_ok(main.scanlines_on(), "set_scanlines(true) → 扫描线开")
	main.set_fast_recalc(true)
	_ok(main.animator_fast(), "set_fast_recalc(true) → 快速重算开（RecalcAnimator.fast）")
	var cf := ConfigFile.new()
	_eq(cf.load(SETTINGS_PATH), OK, "设置写到 " + SETTINGS_PATH)
	_eq(cf.get_value(UISettings.SEC_DISPLAY, UISettings.KEY_SCANLINES, false), true, "文件里扫描线 = true")
	_eq(cf.get_value(UISettings.SEC_GAMEPLAY, UISettings.KEY_FAST, false), true, "文件里快速重算 = true")
	main.set_scanlines(false)
	_ok(not main.scanlines_on(), "set_scanlines(false) 关闭")
	main.set_scanlines(true)   # 留给下面的新实例读回（与默认值相反，才验证得了读回）
	_ok(main.scanlines_on(), "set_scanlines(true) 打开")


func _parse_seed_checks() -> void:
	_eq(StartScreen.parse_seed_arg(PackedStringArray(["--seed=123"])), 123, "--seed=123")
	_eq(StartScreen.parse_seed_arg(PackedStringArray(["--seed", "77"])), 77, "--seed 77")
	_eq(StartScreen.parse_seed_arg(PackedStringArray(["--seed=abc"])), -1, "--seed=abc 不合法")
	_eq(StartScreen.parse_seed_arg(PackedStringArray(["--seed=-5"])), -1, "负种子不合法")
	_eq(StartScreen.parse_seed_arg(PackedStringArray([])), -1, "没有 --seed")
	_eq(StartScreen.parse_difficulty_arg(PackedStringArray(["--seed=1", "--difficulty=strict"])), "strict",
		"--difficulty=strict")
	_eq(StartScreen.parse_difficulty_arg(PackedStringArray(["--difficulty", "Loose"])), "loose", "--difficulty Loose")
	_eq(StartScreen.parse_difficulty_arg(PackedStringArray(["--seed=1"])), "", "没有 --difficulty")


static func _hand_cards(s: RunState) -> Array:
	return s.hand.map(func(e: Dictionary) -> int: return int(e["card"]))


static func _mtime(path: String) -> int:
	return FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else -1


## 重算动画结束后（无论进下一回合、过季还是结算），表上每张牌都应显示数值而不是「待重算」。
func _check_values_shown(main) -> void:
	var st: RunState = main.state
	for i in st.board.size():
		if st.board[i] < 0:
			continue
		var t: String = main.cell_view(i).value_text()
		if not _looks_like_number(t):
			_ok(false, "重算后 %s 应显示数值（phase=%d），实际「%s」" % [UIStrings.cell_name(i), st.phase, t])
			return
	_checks += 1


func _check_log() -> void:
	var f := FileAccess.open(LOG_PATH, FileAccess.READ)
	_ok(f != null, "试玩日志已写出 " + LOG_PATH)
	if f == null:
		return
	var lines := f.get_as_text().strip_edges().split("\n")
	f.close()
	_eq(lines[0], PlaytestLog.HEADER, "日志表头")
	var events := {}
	for k in range(1, lines.size()):
		var cols := lines[k].split(",")
		_ok(cols.size() >= 7, "日志行至少 7 列：" + lines[k])
		if cols.size() >= 3:
			events[cols[2]] = true
	for e in ["run_start", "turn_recalc", "run_end"]:
		_ok(events.has(e), "日志含 " + e)


## 模拟一次鼠标左键点击控件中心（视口坐标）。
func _click(c: Control) -> void:
	var pos := c.get_global_rect().get_center()
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = pos
		ev.global_position = pos
		root.push_input(ev, true)


## 模拟一次按键（按下 + 松开），走控制器的 _unhandled_input。
func _key(code: Key) -> void:
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.pressed = down
		root.push_input(ev)


static func _looks_like_number(t: String) -> bool:
	if t == "" or t == UIStrings.t("cell_pending"):
		return false
	return t == NumberFormat.OVERFLOW_TEXT or t.replace(",", "").is_valid_float()


func _ok(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_fails.append(msg)


func _eq(a, b, msg: String) -> void:
	_checks += 1
	if not (typeof(a) == typeof(b) and a == b):
		_fails.append("%s：期望 %s，实际 %s" % [msg, str(b), str(a)])


func _finish(t0: int) -> void:
	for m in _fails:
		print("[FAIL] smoke_ui：" + m)
	print("smoke_ui：%d 项检查，%d 失败，%d ms" % [_checks, _fails.size(), Time.get_ticks_msec() - t0])
	quit(0 if _fails.is_empty() else 1)


func _on_timeout() -> void:
	print("[FAIL] smoke_ui：超时 %d 秒（协程可能因运行时错误中止）" % int(TIMEOUT_S))
	quit(2)
