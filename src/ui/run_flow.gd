class_name RunFlow
extends RefCounted
## 一局的流程（从 GameController 抽出来，写法同 ShopFlow：持有控制器引用，状态仍放在控制器上）：
##   开局 / 读档 / 重开 / 同种子重玩、开局界面、重算（发命令 + 起动画）、动画放完后的阶段切换
##   （过季横幅 → 商店、局终 → 结算页并记上次成绩）、「进入下一季」、季初横幅，以及试玩日志（本类持有 PlaytestLog）。
## 控制器的公开接口（new_run / load_state / start_run_direct / show_start / start_from_screen / restart_run /
## replay_same_seed / shop_next / show_end）不变，只是转调这里。
## 横幅一律用 BannerQueue.push_fn（按当前语言出文案），切语言时正在显示的那条能按新语言重设。
## M6：开局池（pools_for）——普通局 = Profile 已解锁经 GameData.pool_cards / pool_macros 变成白名单（不能直接传
## Profile 的列表：空列表在 Run.start 里表示全开）；每日局 / 没有 Profile 时全开。结算页底部列出本局新成就
## （EndAchievements，悬停看卡面 / 宏说明），有新成就时在胜负音之后再发 shop_pick 当解锁音。
## M6: start pools (profile unlocks -> whitelist; daily or no profile -> all open); the end screen lists new achievements.
## 档案位（设计文档 11.0）：开局参数带生涯加码 params.quota_bonus = Profile.quota_bonus()（每日局 / 没接 Profile 时 0）；
## 「重开」= 确认「放弃这一局重来？」→ 同难度、新随机种子；开局界面不再选难度 / 种子（难度 = 控制器的 difficulty，
## 外壳按档案位设）；暂停菜单改难度经 set_pending_difficulty 记到状态里，下一季生效。每日局不能重开。
## 结算页（2026-10-17）：顶部「第 N 个周期结束」+「下个周期：……」（N = 开局 / 读档时的 Profile.cycles + 1，记在
## _run_cycle；每日局换成「每日挑战 · 日期」）；按钮见 end_buttons（回标题 / 继续生涯 / 同种子重玩，剧情按钮排最后）。
## Career slots: params carry the career quota bonus; Restart = confirm, then same difficulty with a new random seed;
## difficulty changes from the pause menu are stored as pending (next season). Daily runs cannot be restarted.

var restart_pending := false   ## 「重开」确认后开新局前置真：开局时先记一条 restart
var _preset_seed := -1         ## show_start 传进来的种子（开发用 --seed）；下一次「开始」用掉，-1 = 随机

var _c: GameController
var _animator: RecalcAnimator
var _start: StartScreen
var _log: PlaytestLog
var _ach: EndAchievements
var _turn_ready_ms: int = 0
var _run_cycle := 0   ## 本局是档案位的第几个周期（show_state 时 = Profile.cycles + 1；没接 Profile 时 0）


func _init(controller: GameController, animator: RecalcAnimator, start: StartScreen) -> void:
	_c = controller
	_animator = animator
	_start = start
	_log = PlaytestLog.new(controller.playtest_log_path)
	_ach = EndAchievements.new()
	controller.modal().host(_ach)


# ======================== 开局 / 读档 ========================

## 用指定种子、当前难度开新局；关掉任何弹窗（含开局界面）。daily 非空 = 那天的每日挑战（全开池）。
func new_run(seed: int, daily: String = "") -> void:
	if _c.data == null:
		push_error("GameController.new_run：节点还没 _ready（数据未加载）")
		return
	var pools := pools_for(daily)
	var r := Run.start(_c.data, seed, _c.difficulty, params_for(daily), pools[0], pools[1])
	if not r.ok:
		push_error("GameController：开局失败：" + r.error)
		_c.modal().open("error", UIStrings.t("load_error_title"), r.error, [])
		return
	show_state(r.state)
	_c.run_daily = daily
	var detail := "difficulty=" + _c.difficulty + (";daily=" + daily if daily != "" else "")
	_log.write(seed, "run_start", _c.state.season_idx, _c.state.turn, 0, detail)
	announce_season()
	_c.run_started.emit(_c.state)


## 开局用的 [牌池, 宏池]（Run.start 的白名单；空 = 全开）。每日局 / 没接 Profile 时全开。
## [card pool, macro pool] for Run.start; empty = all open (daily runs, or no profile attached).
func pools_for(daily: String) -> Array:
	var p := _c.profile
	if daily != "" or p == null:
		return [PackedStringArray(), PackedStringArray()]
	return [_c.data.pool_cards(p.unlocked_cards), _c.data.pool_macros(p.unlocked_macros)]


## 开局参数：数据里的 params，档案位局再带上生涯加码（Profile.quota_bonus；0 时不写，与旧局逐位一致）。
## Run params: the data's params plus the career quota bonus for slot runs (left out at 0).
func params_for(daily: String) -> Dictionary:
	var p: Dictionary = _c.data.params.duplicate()
	var prof := _c.profile
	if daily == "" and prof != null and prof.quota_bonus() > 0.0:
		p["quota_bonus"] = prof.quota_bonus()
	return p


## 读档：走与开局同一条初始化路径（show_state），再按阶段打开商店 / 结算弹窗。
## 不发 state_committed、不记日志、不播季初横幅。
func load_state(s: RunState) -> void:
	if _c.data == null or s == null:
		return
	if s.data != _c.data:
		push_warning("GameController.load_state：状态的 data 不是本控制器加载的 GameData")
	_c.difficulty = Run.next_difficulty(s)
	restart_pending = false
	show_state(s)
	if s.phase == RunState.Phase.SHOP:
		_c.show_shop()
	elif s.phase == RunState.Phase.END:
		show_end()


## 换上一个新状态并清掉界面上与旧状态相关的一切（动画、选中、悬停、横幅、弹窗），然后重画。
## 旧局的重算动画若还在播，先跳完（它的 finished 会改 state，必须在换状态之前收掉）。
func show_state(s: RunState) -> void:
	_c.skip_animation()
	_c.state = s
	_run_cycle = _c.profile.cycles + 1 if _c.profile != null else 0   # 局终结算前记下：结算会把 cycles +1
	_c.new_achievements = PackedStringArray()
	_c.end_story = {}
	_c.selected = -1
	_c.hovered = -1
	_c.mode = GameController.Mode.PLAY
	_c.tooltip().hide_tip()
	_c.banners().clear()
	_c.modal().close()
	turn_ready()
	_c.render()


## 指定种子与难度直接开局；从「重开」进来、且上一局还没结束时，先记一条 restart。
func start_run_direct(seed: int, diff: String = "", daily: String = "") -> void:
	if diff != "":
		_c.difficulty = diff
	var s := _c.state
	if restart_pending and s != null and s.phase != RunState.Phase.END:
		_log.write(s.seed, "restart", s.season_idx, s.turn, 0, "phase=%d" % s.phase)
	restart_pending = false
	new_run(seed, daily)


# ======================== 开局界面 / 重开 / 结算 ========================

## 开局界面：显示上次成绩；seed_text 是开发用的预设种子（--seed，空 / 不合法 = 随机），下一次「开始」用掉。
func show_start(seed_text: String = "") -> void:
	if _c.data == null or _c.is_animating():
		return
	_preset_seed = maxi(-1, StartScreen.parse_seed_text(seed_text))
	_start.prepare(_c.data, _c.settings.last_result)
	open_start()


## 开局界面的「开始」：控制器当前难度 + 预设种子（没有就随机）。
func start_from_screen() -> void:
	var seed := _preset_seed if _preset_seed >= 0 else randi() % GameController.SEED_MAX
	_preset_seed = -1
	start_run_direct(seed, _c.difficulty)


## 打开（或按新语言重开）开局界面弹窗；有一局还没结束时多一个「取消」回到原局。
func open_start() -> void:
	var buttons := [[UIStrings.t("btn_start"), start_from_screen]]
	var live := _c.state != null and _c.state.phase != RunState.Phase.END
	if live:
		buttons.append([UIStrings.t("btn_cancel"), Callable()])
	_c.modal().open("start", UIStrings.t("start_title"), "", buttons, 0, 1 if live else -1, _start, StartScreen.WIDTH)


## 「重开」：有一局在打 → 确认「放弃这一局重来？」→ 同难度、新随机种子开局（记一条 restart）；没有就回开局界面。
## 每日局不能重开（每天只能开一局）。Restart: confirm, then same difficulty with a new seed. Not for daily runs.
func restart_run() -> void:
	if _c.is_animating() or _c.data == null or _c.run_daily != "":
		return
	if _c.state == null or _c.state.phase == RunState.Phase.END:
		show_start()
		return
	_c.modal().open("restart", UIStrings.t("restart_title"), UIStrings.t("restart_body"),
		[[UIStrings.t("btn_yes_restart"), confirm_restart], [UIStrings.t("btn_cancel"), Callable()]], 0, 1)


## 「重开」确认后：同难度、新随机种子。After the restart confirmation.
func confirm_restart() -> void:
	restart_pending = true
	start_run_direct(randi() % GameController.SEED_MAX, _c.difficulty)


## 暂停菜单改难度：控制器难度立刻换（之后的新局用它）；有一局在打就记成 pending（下一季生效）、提交并存档。
## Pause-menu difficulty change: new runs use it at once; a live run gets it as pending (next season), committed.
func set_pending_difficulty(id: String) -> bool:
	if _c.data == null or not _c.data.difficulty.has(id):
		return false
	_c.difficulty = id
	if _c.state == null or _c.state.phase == RunState.Phase.END or _c.run_daily != "":
		return true
	_c.skip_animation()   # 动画放完才换 state：先落定，免得改动被动画结束时的旧结果盖掉
	var r := Run.set_pending_difficulty(_c.state, id)
	if not r.ok:
		return true
	_c.state = r.state
	_c.state_committed.emit(_c.state)
	if _c.modal_tag() == "shop":
		_c.shop_panel().render(_c.state)
	_c.render()
	return true


## 结算页「同种子重玩」：同种子重开，难度用控制器当前的（= 档案位的；局中改过难度的话是改后的那档）。
## Same-seed replay with the controller's (= the slot's) current difficulty.
func replay_same_seed() -> void:
	if _c.is_animating() or _c.state == null or _c.run_daily != "":
		return
	start_run_direct(_c.state.seed, _c.difficulty)


## 结算页「继续生涯」：同档案位立刻新开一局（新随机种子、难度不变；周期 +1 已在局终结算时记过）。
## Continue the career: a new run in the same slot right away (new seed, same difficulty).
func continue_career() -> void:
	if _c.is_animating() or _c.state == null or _c.state.phase != RunState.Phase.END or _c.run_daily != "":
		return
	start_run_direct(randi() % GameController.SEED_MAX, _c.difficulty)


## 结算页：顶部周期两行（end_head）、胜负、原因、统计；按钮见 end_buttons，剧情层的额外按钮（end_actions_fn，
## 如「递辞呈」）排在最后。剧情层给了结局文案（end_story，endings.json 的 title / body）时标题换成它、
## 正文是结局文案 + 原来的数据行。
## Story ending text (end_story) replaces the title and leads the body; story buttons (end_actions_fn) go last.
func show_end() -> void:
	var s := _c.state
	if s == null or s.phase != RunState.Phase.END:
		return
	_ach.render(_c.data, _c.new_achievements, _c.tooltip())
	var buttons := end_buttons()
	if _c.end_actions_fn.is_valid():
		buttons.append_array(_c.end_actions_fn.call())
	var title := ScreenText.end_title(s)
	var body := ScreenText.end_body(s)
	if not _c.end_story.is_empty():
		title = UIStrings.pick(_c.end_story.get("title", {}))
		body = UIStrings.pick(_c.end_story.get("body", {})) + "

" + body
	var head := end_head()
	if head != "":
		body = head + "

" + body
	_c.modal().open("end", title, body, buttons, 0, -1, _ach if not _c.new_achievements.is_empty() else null)
	_c.render()


## 结算页按钮（回车 = 第一个）。接了外壳（end_title_fn 有效）：回标题 / 继续生涯（第 N+1 周期）/ 同种子重玩，
## 每日局只有回标题；单独跑 2D（没有标题界面）：再来一局（开局界面）/ 同种子重玩，每日局只有关闭。
## End-screen buttons (Enter = the first): To title / Continue career / Replay seed; daily runs get To title only.
func end_buttons() -> Array:
	var shell := _c.end_title_fn.is_valid()
	if _c.run_daily != "":   # 每日局：每天一局，不能再来 / daily: one run per day
		return [[UIStrings.t("btn_yes_to_title"), _c.end_title_fn]] if shell else [[UIStrings.t("btn_close"), Callable()]]
	var same := [UIStrings.t("btn_same_seed"), replay_same_seed]
	if not shell:
		return [[UIStrings.t("btn_again"), show_start.bind("")], same]
	return [[UIStrings.t("btn_yes_to_title"), _c.end_title_fn],
		[UIStrings.t("btn_continue_career", [maxi(1, _run_cycle) + 1]), continue_career], same]


## 结算页顶部：档案位局「第 N 个周期结束」+ 下个周期预告（ScreenText.cycle_head）；每日局「每日挑战 · 日期」；
## 没接 Profile（单独跑 2D）时空。Top lines of the end screen: the cycle that ended + a teaser, or the daily date.
func end_head() -> String:
	if _c.run_daily != "":
		return UIStrings.t("title_daily") + UIStrings.t("tip_note_sep") + _c.run_daily
	if _c.profile == null or _run_cycle <= 0:
		return ""
	return ScreenText.cycle_head(_run_cycle, _c.profile.career_done != "")


## 玩家主动结束本局（剧情的生涯动作「把表格交给审计员」）：Run.end_run → 提交 → 局终流程（结算页）。
## Player-chosen run end (career action): Run.end_run, commit, then the usual run-end flow.
func end_run_by(reason: String) -> bool:
	if _c.state == null or _c.is_animating():
		return false
	var r := Run.end_run(_c.state, reason)
	if not r.ok:
		return false
	_c.state = r.state
	_c.state_committed.emit(_c.state)
	_end_run(_c.state)
	return true


# ======================== 重算与阶段切换 ========================

## 发重算命令、记日志、开始播动画（动画放完才换 state，见 on_anim_finished）。
func do_recalc() -> void:
	if not _c.can_act():
		return
	var think := Time.get_ticks_msec() - _turn_ready_ms
	var old := _c.state
	var r := Run.recalc(old)
	if not r.ok:
		_c.toast(r.error)
		return
	var n := r.state
	_c.state_committed.emit(n)
	_log.write(old.seed, "turn_recalc", old.season_idx, old.turn, think,
		"placed=%d;tick=%s;season_profit=%s;susp=%d" % [old.turn_placements.size(),
		str(n.last_tick), str(n.season_profit), n.suspicion])
	_c.selected = -1
	_c.hovered = -1
	_c.mode = GameController.Mode.ANIM
	_c.render()
	_animator.play(old, n)


func on_anim_finished(old: RunState, n: RunState) -> void:
	_c.state = n
	_c.mode = GameController.Mode.PLAY
	_c.sfx.emit("recalc_done")
	if n.phase == RunState.Phase.SHOP:
		_log.write(n.seed, "season_pass", old.season_idx, old.turn, 0,
			"season_profit=%s;susp=%d" % [str(n.season_profit), n.suspicion])
		_c.mode = GameController.Mode.BANNER
		_c.render()
		var key := "banner_audit" if Run.is_audit(old) else "banner_quota"
		_c.sfx.emit("season_pass")
		_c.banners().push_fn(func() -> String: return UIStrings.t(key), _c.banner_seconds, end_banner)
	elif n.phase == RunState.Phase.END:
		_end_run(n)
	else:
		turn_ready()
		_c.render()


## 局终：记日志与上次成绩、发胜负音效、弹结算页。
func _end_run(n: RunState) -> void:
	_log.write(n.seed, "run_end", n.season_idx, n.turn, 0, "reason=%s;won=%s;total_profit=%s" % [
		n.end_reason, str(n.won), str(n.stats["total_profit"])])
	_c.settings.last_result = UISettings.make_result(n)
	_c.settings.save_file()
	_c.sfx.emit("win" if n.won or n.end_reason == "hand_over" else "bust")
	if not _c.new_achievements.is_empty():
		_c.sfx.emit("shop_pick")   # 解锁音（没有专用音）/ unlock chime (no dedicated sound yet)
	_c.render()
	show_end()


## 过季横幅播完：进商店（期间若已开了新局 / 读了档，mode 不再是 BANNER，什么都不做）。
func end_banner() -> void:
	if _c.mode != GameController.Mode.BANNER:
		return
	_c.mode = GameController.Mode.PLAY
	_c.show_shop()


## 「进入下一季」：领的牌进弃牌堆、宏加入，开下一季。
func shop_next() -> void:
	var s := _c.state
	if s == null or s.phase != RunState.Phase.SHOP:
		return
	var r := Run.shop_next(s)
	if not r.ok:
		push_error("GameController：shop_next 失败：" + r.error)
		_c.toast(r.error)
		return
	_log.write(s.seed, "shop", s.season_idx, s.turn, 0, "card=%d;macro=%s;deleted=%d" % [
		int(s.shop["card_taken"]), String(s.shop["macro_taken"]), int(s.shop["deleted_uid"])])
	_c.modal().close()
	_c.state = r.state
	_c.state_committed.emit(_c.state)
	turn_ready()
	_c.render()
	announce_season()


## 季初公示：年初（季 1、季 4）横幅「本年审计规则」并让右栏规则面板闪一下；进入审计季横幅「审计季 · 规则：短说明」。
## 文案用函数排队（显示时 / 切语言时按当前语言取），捕获的是此刻的状态。
func announce_season() -> void:
	var s := _c.state
	if _c.data.is_year_start(s.season_idx) and s.audit_rule != "":
		_c.banners().push_fn(func() -> String: return AuditMarks.year_banner(s), _c.year_banner_seconds)
		_c.side_view().flash_audit()
	if AuditMarks.audit_banner(s) != "":
		_c.sfx.emit("audit_bell")
		_c.banners().push_fn(func() -> String: return AuditMarks.audit_banner(s), _c.audit_banner_seconds)


## 记下「这回合开始可操作」的时刻（日志里的思考时长从这里算）。
func turn_ready() -> void:
	_turn_ready_ms = Time.get_ticks_msec()
