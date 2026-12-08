extends RefCounted
## smoke_ui.gd 的一部分（M4a）：运行时切换界面语言 + 音效事件（GameController.sfx）。
## 由 smoke_ui.gd 构造并调用（共享它的 _ok / _eq 计数）。
## 语言：出牌中 / 规则弹窗开着 / 牌库弹窗 / 开局界面（保留种子框输入）/ 商店阶段 切到英文，
##   遍历所有可见 Label / Button / RichTextLabel / LineEdit（含占位文字）不得含中文；
##   英文下跑一遍 smoke_round2 的布局检查（整窗不超出 960×540）；同种子重玩仍是英文；重算动画中切语言先跳完动画；
##   竖向布局（_fit_checks，英文 / 中文各一次）：无头根窗口默认 64×64、视口被 expand 拉成 960×960，round2 的检查量不出竖向溢出，
##   所以这里临时把根窗口设成 1920×1080（视口 960×540），在最坏右栏（4 个宏、交账按钮、12 条长来件、抽屉满、嫌疑超阈值）下
##   量 Window.get_rect() 在 960×540 内、标题栏顶 ≥ 0、手牌区底 ≤ 540、右栏每块面板在右栏内且内容没被压扁、详情面板不低于固定行数；
##   逻辑层的中文错误（超张数）经 toast 显示为英文；
##   切回中文再扫一遍：不得出现 t() 的「未知键原样返回」（形如 snake_case 键名）。设置文件里 language 读回一致。
##   横幅显示中切语言：正在显示的过季横幅换成新语言、不提前结束，done 回调（进商店）照常且只触发一次；
##   独立 BannerQueue 用真计时器验证 retext 后计时器到点仍只调一次 done；嫌疑预警确认框切语言重开不再发 susp_warn。
## 音效：连 sfx 信号计数，一局打到过季（不跳动画，让逐格回调真的跑）后 card_place / recalc_tick / season_pass > 0。

const SEED := 2   ## 与 smoke_ui 同（M5 审计规则开局连抽两条后由 12345 重挑）
const MAX_STEPS := 400

var t: SceneTree   ## smoke_ui.gd 本身（extends SceneTree）
var counts := {}   ## sfx id → 次数

var _key_re := RegEx.new()


func _init(tree: SceneTree) -> void:
	t = tree
	_key_re.compile("^[a-z][a-z0-9]*(_[a-z0-9]+)+$")


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


# ======================== 音效事件 ========================

func watch_sfx(main) -> void:
	main.sfx.connect(func(id: String) -> void: counts[id] = int(counts.get(id, 0)) + 1)


## 一局打到第一次商店：每回合把手牌放进空格、重算后等动画自己播完。
func sfx_checks(main) -> void:
	counts.clear()
	main.new_run(SEED)
	for step in MAX_STEPS:
		var tag: String = main.modal_tag()
		if tag == "shop" or tag == "end":
			break
		if main.is_animating() or main.mode != GameController.Mode.PLAY:
			await t.process_frame
			continue
		var st: RunState = main.state
		var empty := st.board.find(-1)
		if st.hand.size() > 0 and empty >= 0:
			main.select_hand(0)
			main.click_cell(empty)
		main.request_recalc()
		if main.modal_tag() == "confirm":
			main.modal_accept()
	_eq(main.modal_tag(), "shop", "音效测试一局打到过季")
	for id in ["card_place", "recalc_tick", "recalc_done", "season_pass"]:
		_ok(int(counts.get(id, 0)) > 0, "sfx「%s」发过（%d 次）" % [id, int(counts.get(id, 0))])
	var before := int(counts.get("shop_pick", 0))
	main.shop_pick_card(0)
	_eq(int(counts.get("shop_pick", 0)), before + 1, "商店领牌发 shop_pick")
	main.modal_cancel()   # 商店没有取消键：Esc 无效
	_eq(main.modal_tag(), "shop", "商店里 Esc 不关")
	var clicks := int(counts.get("ui_click", 0))
	main.modal_accept()
	_eq(int(counts.get("ui_click", 0)), clicks + 1, "弹窗按钮（进入下一季）发 ui_click")
	main.select_hand(0)
	var backs := int(counts.get("ui_back", 0))
	t.call("_key", KEY_ESCAPE)
	_eq(int(counts.get("ui_back", 0)), backs + 1, "Esc 取消选中发 ui_back")


# ======================== 语言 ========================

func lang_checks(main, settings_path: String) -> void:
	await _modal_checks(main, settings_path)
	_start_checks(main)
	await t.get("_r2").layout_checks(main)   # 英文下整窗不超出 960×540
	_shop_checks(main)
	_anim_checks(main)
	_banner_checks(main)
	await _banner_timer_checks()
	_confirm_reopen_checks(main)
	await _fit_checks(main, "英文")
	_back_to_zh(main, settings_path)
	await _fit_checks(main, "中文")


## 出牌中、规则弹窗开着时切英文；牌库弹窗；设置文件。
func _modal_checks(main, settings_path: String) -> void:
	main.new_run(SEED)
	main.select_hand(0)
	main.click_cell(0)
	main.click_cell(0)   # 拿回 → 留下一条中文 toast，切语言要清掉
	main.select_hand(0)
	main.click_cell(0)
	main.hover_cell(0)
	# ---- 规则弹窗开着时切英文 ----
	main.show_rules()
	main.set_language("en")
	await t.process_frame
	_eq(UIStrings.lang, "en", "set_language(en) → UIStrings.lang")
	_eq(main.modal_tag(), "rules", "切语言后规则弹窗仍开着")
	_eq(main.modal_title(), "Rules", "规则弹窗标题换成英文")
	_no_cjk(main, "英文 · 规则弹窗")
	main.modal_cancel()
	_no_cjk(main, "英文 · 出牌中")
	_ok(main.title_text().ends_with(" - Cooked Books"), "标题栏英文：" + main.title_text())
	_eq(main.header_text(0), "A Vouchers", "列头英文")
	var cf := ConfigFile.new()
	cf.load(settings_path)
	_eq(cf.get_value(UISettings.SEC_GENERAL, UISettings.KEY_LANGUAGE, ""), "en", "语言写进设置文件")
	main.show_deck()
	_no_cjk(main, "英文 · 牌库弹窗")
	main.modal_cancel()


## 开局界面 / 重开确认框开着时来回切：仍开着、文字换成英文。
func _start_checks(main) -> void:
	main.show_start("")
	main.set_language("zh")
	main.set_language("en")
	_eq(main.modal_tag(), "start", "开局界面开着切语言仍开着")
	_eq(main.modal_title(), UIStrings.t("start_title"), "开局界面标题英文")
	_no_cjk(main, "英文 · 开局界面")
	main.modal_cancel()
	main.restart_run()
	main.set_language("zh")
	main.set_language("en")
	_eq(main.modal_tag(), "restart", "重开确认框开着切语言仍开着")
	_eq(main.modal_body(), UIStrings.t("restart_body"), "重开确认文案英文")
	_no_cjk(main, "英文 · 重开确认")
	main.modal_cancel()


## 商店阶段切语言（已领的牌不丢、删牌按钮重建）；进下一季；同种子重玩仍是英文。
func _shop_checks(main) -> void:
	main.new_run(SEED)
	t.call("_play_to_shop", main)
	_eq(main.modal_tag(), "shop", "打到商店")
	main.set_language("zh")
	main.shop_pick_card(0)
	main.set_language("en")
	_eq(main.modal_tag(), "shop", "商店开着切语言仍开着")
	_eq(int(main.state.shop["card_taken"]), 0, "切语言不丢已领的牌")
	_ok(main.shop_panel().delete_buttons().size() > 0, "删牌按钮按新语言重建")
	_no_cjk(main, "英文 · 商店")
	main.modal_accept()
	_no_cjk(main, "英文 · 第 2 季")
	# ---- 同种子重玩：新开的局也是英文 ----
	main.replay_same_seed()
	_no_cjk(main, "英文 · 同种子重玩")


## 重算动画中切语言（暂停后进设置就会这样）：先跳完动画，重算照常生效。
func _anim_checks(main) -> void:
	var cap: int = Run.rules_for(main.state).place_max
	for k in cap + 1:   # 多放一张：逻辑层的中文错误经 toast 换成英文
		main.select_hand(0)
		main.click_cell(main.state.board.find(-1))
	_ok(main.hint_text().begins_with("You can place at most"), "超张数的错误 toast 是英文：" + main.hint_text())
	main.selected = -1
	var used: int = main.state.recalcs_used
	main.request_recalc()
	if main.modal_tag() == "confirm":
		main.modal_accept()
	_ok(main.is_animating(), "重算动画开始")
	main.set_language("en")
	_ok(not main.is_animating(), "动画中切语言 → 先跳到结束")
	_eq(main.state.recalcs_used, used + 1, "……重算照常生效")
	if main.modal_tag() == "shop":
		main.modal_accept()


## 过季横幅显示中切语言：文字换成新语言、横幅不提前结束；之后 done（进商店）照常，且只触发一次。
func _banner_checks(main) -> void:
	main.set_language("zh")
	main.banner_seconds = 30.0
	main.new_run(SEED)
	t.call("_play_to_shop", main)
	var q: BannerQueue = main.banners()
	_ok(q.is_showing() and main.modal_tag() == "", "过季横幅在显示，商店还没开")
	var zh_text := q.current_text()
	_ok(_has_cjk(zh_text), "横幅先是中文：" + zh_text)
	var opens := [0]
	var count_open := func(_tag: String) -> void: opens[0] += 1
	main.modal().opened.connect(count_open)
	main.set_language("en")
	_ok(q.is_showing() and main.modal_tag() == "", "切语言不打断横幅（不提前进商店）")
	var en_text := q.current_text()
	_ok(en_text != zh_text and not _has_cjk(en_text), "横幅换成英文：" + en_text)
	_eq((main.find_child("BannerLabel", true, false) as Label).text, en_text, "横幅标签显示英文")
	_eq(opens[0], 0, "切语言时 done 没被调（弹窗没开过）")
	q.skip()
	_eq(main.modal_tag(), "shop", "横幅播完 → done → 商店")
	_eq(opens[0], 1, "done 只触发一次（商店只开一次）")
	q.skip()
	_eq(opens[0], 1, "再 skip 不会再调 done")
	main.modal().opened.disconnect(count_open)
	main.banner_seconds = 0.0
	main.modal_accept()


## 独立 BannerQueue + 真计时器：显示中 retext，计时器到点仍调 done，且只调一次。
func _banner_timer_checks() -> void:
	var q := BannerQueue.new()
	var p := PanelContainer.new()
	var l := Label.new()
	p.add_child(l)
	t.root.add_child(p)
	t.root.add_child(q)
	q.setup(p, l)
	var word := ["甲"]
	var done := [0]
	q.push_fn(func() -> String: return word[0], 0.1, func() -> void: done[0] += 1)
	_eq(l.text, "甲", "push_fn：显示时取文字")
	word[0] = "B"
	q.retext()
	_eq(l.text, "B", "retext：正在显示的横幅重取文字")
	_ok(q.is_showing() and done[0] == 0, "retext 不结束横幅、不调 done")
	await t.create_timer(0.3).timeout
	_eq(done[0], 1, "retext 后计时器到点仍调 done，只调一次")
	_ok(not q.is_showing(), "播完隐藏")
	q.queue_free()
	p.queue_free()


## 嫌疑预警确认框开着时切语言：确认框按新语言重开，但不再发 susp_warn。
## 为了稳定触发预警，测试直接把新局的嫌疑值抬到阈值以上（只此一处改状态，下一项检查会重开新局）。
func _confirm_reopen_checks(main) -> void:
	main.new_run(SEED)
	main.state.suspicion = Run.threshold(main.state) + 5
	var warns := int(counts.get("susp_warn", 0))
	main.request_recalc()
	_eq(main.modal_tag(), "confirm", "嫌疑预警确认框")
	_eq(int(counts.get("susp_warn", 0)), warns + 1, "打开确认框发一次 susp_warn")
	main.set_language("zh")
	_eq(main.modal_tag(), "confirm", "切语言后确认框仍开着")
	_eq(main.modal_title(), UIStrings.t("confirm_title"), "确认框标题换成中文")
	_eq(int(counts.get("susp_warn", 0)), warns + 1, "切语言重开确认框不再发 susp_warn")
	main.modal_cancel()
	main.set_language("en")
	main.new_run(SEED)


## 切回中文：没有残留的英文键名，设置文件跟着改。
func _back_to_zh(main, settings_path: String) -> void:
	main.show_rules()
	main.set_language("zh")
	_eq(main.modal_title(), "规则", "切回中文：规则弹窗标题")
	_no_raw_keys(main, "中文 · 规则弹窗")
	main.modal_cancel()
	_no_raw_keys(main, "中文 · 出牌中")
	_eq(main.header_text(0), "A 凭证", "切回中文：列头")
	var cf := ConfigFile.new()
	cf.load(settings_path)
	_eq(cf.get_value(UISettings.SEC_GENERAL, UISettings.KEY_LANGUAGE, ""), "zh", "切回中文写进设置文件")


# ======================== 竖向布局 ========================

const VIEW := Vector2(960, 540)
const FIT_WINDOW := Vector2i(1920, 1080)


## 最坏右栏下量整窗与右栏每块面板（见文件头）。量完恢复根窗口尺寸、新开一局。
func _fit_checks(main, where: String) -> void:
	var old_size: Vector2i = t.root.size
	t.root.size = FIT_WINDOW
	main.new_run(SEED)
	_worst_side(main)
	await t.process_frame
	await t.process_frame
	_ok(main.get_viewport_rect().size.is_equal_approx(VIEW), "%s：视口 960×540（实际 %s）" % [where, main.get_viewport_rect().size])
	var view := Rect2(Vector2.ZERO, VIEW)
	var win: Control = main.get_node("%Window")
	var wr := win.get_global_rect()
	_ok(view.grow(0.5).encloses(wr), "%s：主窗口 %s 完全在 960×540 内（最小尺寸 %s）" % [where, wr, win.get_combined_minimum_size()])
	var title: Control = main.get_node("%TitleBar")
	_ok(title.get_global_rect().position.y >= 0.0, "%s：标题栏顶边 %.1f ≥ 0" % [where, title.get_global_rect().position.y])
	var hand_bar: Control = (main.get_node("%Hand") as Control).get_parent()
	_ok(hand_bar.get_global_rect().end.y <= VIEW.y + 0.5, "%s：手牌区底边 %.1f ≤ 540" % [where, hand_bar.get_global_rect().end.y])
	_side_checks(main, where)
	t.root.size = old_size
	main.new_run(SEED)
	await t.process_frame


## 右栏塞满：4 个宏、12 条长来件 + 交账按钮、抽屉 2 格放名字最长的道具、嫌疑超阈值（回车后红字）。
func _worst_side(main) -> void:
	var st: RunState = main.state.clone()
	st.macros = PackedStringArray(main.data.macro_ids.slice(0, 4))
	var ids := Array(Items.shared().ids)
	ids.sort_custom(func(a: String, b: String) -> bool:
		return Items.shared().item_name(a, "en").length() > Items.shared().item_name(b, "en").length())
	st.items = PackedStringArray(ids.slice(0, RunItems.DRAWER_CAP))
	st.suspicion = Run.threshold(st) + 5
	main.state = st
	var long := "This is a deliberately long fax from the auditor so the line has to be cut. 这是一条故意写长的来件，用来量截断。"
	var mail: Array = []
	for k in 12:
		mail.append({"id": "fit_%d" % k, "season": k % 8, "text": {"zh": long, "en": long}})
	var inbox: InboxPanel = main.side_view().inbox_panel()
	inbox.set_items(mail, main.data)
	inbox.set_action(true)
	main.render()


## 右栏每块面板：在右栏矩形内、高度不小于内容最小高度（没被压扁）；详情面板不低于固定行数；右栏不超出 Body。
func _side_checks(main, where: String) -> void:
	var side: Control = main.get_node("%Side")
	var sr := side.get_global_rect()
	var body := side.get_parent() as Control
	_ok(body.get_global_rect().grow(0.5).encloses(sr), "%s：右栏 %s 在 Body %s 内" % [where, sr, body.get_global_rect()])
	var bad := PackedStringArray()
	for c in side.get_children():
		if not (c is Control) or not (c as Control).visible:
			continue
		var r := (c as Control).get_global_rect()
		var need := (c as Control).get_combined_minimum_size().y
		if not sr.grow(0.5).encloses(r) or r.size.y + 0.5 < need:
			bad.append("%s %s（需 %.0f）" % [c.name, r, need])
	_ok(bad.is_empty(), "%s：右栏每块面板都在右栏内、没被压扁：%s" % [where, "; ".join(bad)])
	var det: DetailPanel = main.get_node("%DetailPanel")
	_ok(det.get_node("Clip").size.y + 0.5 >= det.content_height(), "%s：详情面板内容区 %.0f ≥ 固定 %.0f" % [where,
		det.get_node("Clip").size.y, det.content_height()])
	_ok(main.side_view().macro_labels().size() == 4, "%s：4 个宏各一行" % where)


# ======================== 扫描 ========================

func _no_cjk(main, where: String) -> void:
	var bad := PackedStringArray()
	_scan(main, bad, func(s: String) -> bool: return _has_cjk(s))
	_ok(bad.is_empty(), "%s：可见文字不含中文，实际 %d 处：%s" % [where, bad.size(), "; ".join(bad.slice(0, 6))])


func _no_raw_keys(main, where: String) -> void:
	var bad := PackedStringArray()
	_scan(main, bad, func(s: String) -> bool: return UIStrings.T_ZH.has(s) or _key_re.search(s) != null)
	_ok(bad.is_empty(), "%s：没有未翻译的键名，实际：%s" % [where, "; ".join(bad.slice(0, 6))])


func _scan(n: Node, out: PackedStringArray, bad: Callable) -> void:
	if n is CanvasItem and not (n as CanvasItem).is_visible_in_tree():
		return
	var texts := PackedStringArray()
	if n is Label or n is Button:
		texts.append(String(n.text))
	elif n is RichTextLabel:
		texts.append((n as RichTextLabel).get_parsed_text())
	elif n is LineEdit:
		texts.append_array([(n as LineEdit).text, (n as LineEdit).placeholder_text])
	for s in texts:
		if s != "" and bad.call(s):
			out.append("%s「%s」" % [n.name, s.left(40)])
	for c in n.get_children():
		_scan(c, out, bad)


static func _has_cjk(s: String) -> bool:
	for k in s.length():
		var c := s.unicode_at(k)
		if (c >= 0x4E00 and c <= 0x9FFF) or (c >= 0x3000 and c <= 0x303F) or (c >= 0xFF00 and c <= 0xFFEF):
			return true
	return false
