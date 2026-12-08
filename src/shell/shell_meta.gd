class_name ShellMeta
extends RefCounted
## 外壳里和每日挑战有关的标题流程（M6，从 Shell 拆出来，写法同 RunFlow：持有 Shell 引用，状态在 Shell / DailyRecords）：
## Title flows for the daily challenge (M6), split out of Shell.
##   每日挑战   标题按钮下一行写今日日期与状态（Daily.status）；点按钮：
##                未玩 → 确认（说明规则；盘上还有别的日子没打完的每日局时多一句会被覆盖）→ 标准难度 + 今日种子 + 全开池开局；
##                进行中 → 提示并可直接「继续」（ShellSlots.resume_daily）；
##                已完成 / 已中断 → 只读提示「每天只能开一局」。
##   Daily: not played -> confirm and start (Standard, today's seed, all unlocked); in progress -> offer to resume;
##   finished / abandoned -> refuse with a notice. One run per day (DailyRecords, global).
## 每日挑战不占档案位（设计文档 11.0）：那一局存在 Shell.daily_root（ShellSlots.bind_daily），记录在 user://daily.cfg，
## 不计任何档案位的周期 / 成就 / 解锁。Dailies use no career slot and touch no career's progress.

var _sh: Shell


func _init(shell: Shell) -> void:
	_sh = shell


## 这天的状态（Daily.NONE / LIVE / DONE / ABANDONED）。
func daily_status(date: String) -> String:
	var rec := _sh.persistence.daily.get_record(date)
	return Daily.status(rec, _sh.slots.live_daily_date() == date)


## 标题按钮下那行字。The status line under the Daily button.
func daily_status_text(date: String) -> String:
	var rec := _sh.persistence.daily.get_record(date)
	var reached := ""
	if not rec.is_empty() and _sh.game.data != null:
		reached = _sh.game.data.season_name(int(rec["season"]), UIStrings.lang)
	match daily_status(date):
		Daily.LIVE:
			return UIStrings.t("daily_status_live", [date])
		Daily.DONE:
			if bool(rec["won"]):
				return UIStrings.t("daily_status_won", [date])
			return UIStrings.t("daily_status_lost", [date, reached])
		Daily.ABANDONED:
			return UIStrings.t("daily_status_abandoned", [date, reached])
	return UIStrings.t("daily_status_none", [date])


## 重填标题上的动态文字（回标题 / 切语言 / 局终后）。Refill the title's dynamic lines.
func refresh_title() -> void:
	var title := _sh.title_screen()
	title.set_daily_status(daily_status_text(Daily.today()) if _sh.game.data != null else "")


## 标题「每日挑战」。date 空 = 今天（测试可传别的日期模拟换日）。The title's Daily button.
func press_daily(date: String = "") -> void:
	if date == "":
		date = Daily.today()
	var cb := _sh.confirm_box()
	match daily_status(date):
		Daily.LIVE:
			cb.ask(UIStrings.t("daily_refused_live"), UIStrings.t("btn_continue_daily"), _sh.slots.resume_daily)
		Daily.DONE, Daily.ABANDONED:
			cb.inform(UIStrings.t("daily_refused_done"))
		_:
			var key := "daily_confirm_overwrite" if _sh.slots.live_daily_date() != "" else "daily_confirm"
			cb.ask(UIStrings.t(key, [date]), UIStrings.t("btn_yes_daily"), start_daily.bind(date))


## 开这天的每日局（确认后）。再查一次状态：确认框开着时别处可能已经开过（双保险，每天只能一局）。
func start_daily(date: String) -> void:
	if daily_status(date) != Daily.NONE or _sh.game.data == null:
		refresh_title()
		return
	_sh.start_new_run(Daily.seed_for(date), Daily.DIFFICULTY, date)
