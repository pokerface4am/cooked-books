extends RefCounted
## capture.gd 的商店截图机位（2026-10-17）：局中满盘表格、来件列表、结算页（通关 / 听证会）。
## 由 capture.gd 在主流程最后调（坐着、出牌阶段）；截图 / 等待借 capture.gd 的 _shot / _wait（文件名按 --lang 映射）。
##   seated_4_busy   满盘：用 BotGreedy 的决策经控制器真实放牌、重算（跳过动画），过季时按 bot 的商店选择领牌 / 宏；
##                   到 TARGET_SEASON 后，下一次重算会过季（Run.recalc 试算）或只剩一次时，放完这回合的牌就停（停在出牌阶段）；
##                   悬停「喂给别的格最多」的一格出依赖箭头与底部预览。
##   inbox_3_list    来件列表弹窗：这几季里剧情层真实发出的来件。
##   end_1_clear     结算页 · 通关：构造审计季 2 的 END 状态（won、季利润过目标）+ StoryDirector.ending("run_landing")
##                   （带管理建议书的通关；表上有假账牌，用「一张假账都没放」的 run_clean 会与背景矛盾）。
##   end_2_hearing   结算页 · 听证会：第 5 季嫌疑超阈值的 END 状态 + ending("run_hearing")。
## 结算页的 END 状态只赋给控制器、不发 state_committed：不写存档 / 档案、不触发剧情 tick；跑完这局就废了（capture 最后一步）。
## Store shots: a busy mid-run sheet (driven by BotGreedy through the real controller), the mail list, and two end
## screens built from hand-made END states (never committed, so nothing is saved).

const TARGET_SEASON := 6   ## 打到第 6 季（下标 6）：数字够大、宏攒满、表上牌够多
const MAX_STEPS := 120

var t: SceneTree   ## capture.gd 本身
var gr: GameRoot


func _init(tree: SceneTree, root_node: GameRoot) -> void:
	t = tree
	gr = root_node


func run() -> void:
	var main: GameController = gr.game
	await _play_busy(main)
	_hover_busiest(main)
	await t.call("_wait", 0.4)
	await t.call("_shot", "seated_4_busy.png")
	main.hover_cell(-1)
	gr.shell.persistence.story.open_inbox()
	await t.call("_wait", 0.3)
	await t.call("_shot", "inbox_3_list.png")
	main.modal().close()
	var base: RunState = main.state.clone()
	await _end_shot(main, _clear_state(base), "run_landing", "end_1_clear.png")
	await _end_shot(main, _hearing_state(base), "run_hearing", "end_2_hearing.png")


## 按 BotGreedy 打到 TARGET_SEASON、剩一次重算（或打不动了）为止。
func _play_busy(main: GameController) -> void:
	var bot := BotGreedy.new()
	bot.begin_run(main.state)
	for step in MAX_STEPS:
		await _settle(main)
		var s: RunState = main.state
		if s.phase == RunState.Phase.END:
			push_warning("[capture] 满盘局打到了结算（%s），截图用当前表" % s.end_reason)
			return
		if main.modal_tag() == "shop":
			_shop(main, bot)
			continue
		if s.phase != RunState.Phase.PLAY:
			continue
		for p in bot.decide_turn(s):
			main.select_hand(BotBase._hand_index(main.state, p))
			main.click_cell(int(p["cell"]))
		if s.season_idx >= TARGET_SEASON and _last_turn(main.state):
			break
		main.request_recalc()
		if main.modal_tag() == "confirm":   # 嫌疑预警：不冒险，撤回这回合的重算请求
			main.modal_cancel()
			break
		main.skip_animation()
	await _settle(main)
	print("[capture] 满盘：%s 第 %d 回合，表上 %d 张，季利润 %s" % [Run.season_name(main.state, "zh"), main.state.turn,
		_filled(main.state), NumberFormat.fmt(main.state.season_profit)])


## 这一回合重算后会离开出牌阶段（过季 / 出局 / 通关），或本季只剩这一次重算。
static func _last_turn(s: RunState) -> bool:
	var r := Run.recalc(s)
	return not r.ok or r.state.phase != RunState.Phase.PLAY or Run.recalcs_per_season(s) - s.recalcs_used <= 1


## 等横幅播完（直接跳过）、动画结束。
func _settle(main: GameController) -> void:
	for k in 20:
		if main.banners().is_showing():
			main.banners().skip()
		if main.is_animating():
			main.skip_animation()
		await t.process_frame
		if not main.banners().is_showing() and not main.is_animating():
			return


func _shop(main: GameController, bot: BotGreedy) -> void:
	var d: Dictionary = bot.decide_shop(main.state)
	if int(d.get("card_index", -1)) >= 0:
		main.shop_pick_card(int(d["card_index"]))
	if String(d.get("macro_id", "")) != "":
		main.shop_pick_macro(String(d["macro_id"]))
	main.modal_accept()   # 进入下一季


## 悬停「喂给别的格最多」的那一格：出依赖箭头。
func _hover_busiest(main: GameController) -> void:
	var best := -1
	var most := -1
	for i in RunState.N:
		if main.state.board[i] < 0:
			continue
		var deps: PackedInt32Array = ScreenText.preview(main.state, i)["deps"]
		if deps.size() > most:
			most = deps.size()
			best = i
	if best >= 0:
		main.hover_cell(best)


func _clear_state(base: RunState) -> RunState:
	var st := base.clone()
	st.season_idx = st.data.season_count() - 1
	st.season_profit = roundf(Run.quota(st) * 1.08)   # 顶栏季利润过目标（背景与「通关」一致）
	st.stats["total_profit"] = 128450.0
	st.stats["max_cell"] = 18400.0
	st.stats["fakes_placed"] = 6
	st.suspicion = 0
	return _ended(st, "win")


func _hearing_state(base: RunState) -> RunState:
	var st := base.clone()
	st.season_idx = 5
	st.stats["total_profit"] = 31720.0
	st.stats["max_cell"] = 9600.0
	st.stats["fakes_placed"] = 14
	st.suspicion = Run.threshold(st) + 9
	return _ended(st, "suspicion")


static func _ended(st: RunState, reason: String) -> RunState:
	st.phase = RunState.Phase.END
	st.end_reason = reason
	st.won = reason == "win"
	return st


func _end_shot(main: GameController, st: RunState, ending: String, file: String) -> void:
	main.modal().close()
	main.state = st
	main.end_story = gr.shell.persistence.story.director.ending(ending)
	main.show_end()
	await t.call("_wait", 0.4)
	print("[capture] 结算页：%s" % main.modal_title())
	await t.call("_shot", file)


static func _filled(s: RunState) -> int:
	var n := 0
	for i in RunState.N:
		if s.board[i] >= 0:
			n += 1
	return n
