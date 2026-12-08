extends RefCounted
## smoke_story.gd 的「结算页周期行与按钮」部分（2026-10-17）：断言 / 等待转调测试主体 t（同 smoke_story_room.gd）。
## End screen: cycle lines, To title / Continue career / Replay seed, daily end, English width.
##   before_resign()：档案 2 清白通关的结算页（还没递辞呈）——顶部「第 1 个周期结束」+「下个周期：碎纸篓……」，
##     按钮 回标题 / 继续生涯（第 2 周期）/ 同种子重玩 / 递辞呈（剧情按钮排最后）；切英文四个按钮也放得下（≤ 视口宽）。
##   after_resign()：递辞呈后顶部换成「生涯已完结……」→ 点「继续生涯」= 同档案位新局（cycles 1、周期 2、难度不变、
##     有新存档）→ 这局局终：「第 2 个周期结束」、cycles 2、存档已删 → 点「回标题」→ 标题、选档摘要（第 2 个周期 · 出局，
##     不是进行中）→ 进档 = 新开一局（周期 3）。
##   daily_end()：每日局局终只有「回标题」，顶部「每日挑战 · 日期」、没有周期行；点它回标题。
## 前提：主体刚在档案 2 打开清白通关的结算页（before_resign）/ 递辞呈之后（after_resign）/ 每日局进行中（daily_end）。

const SLOT := 2

var t   ## tests/smoke_story.gd 的实例


func _init(test) -> void:
	t = test


func before_resign() -> void:
	var main: GameController = t.main
	t._ok(main.modal_body().begins_with(ScreenText.cycle_head(1, false)), "结算页顶部：第 1 个周期结束 + 下个周期预告（%s）"
		% main.modal_body().get_slice("\n", 0))
	t._ok(main.modal_body().contains("碎纸篓和文件柜会多出东西"), "周期 1 的预告")
	t._eq(_texts(), ["回标题", "继续生涯（第 2 周期）", "同种子重玩", "递辞呈"], "结算页按钮（剧情按钮排最后）")
	main.set_language("en")
	await t.process_frame
	var w := main.modal().window().get_combined_minimum_size().x
	var vw := main.get_viewport_rect().size.x
	t._ok(w <= vw, "英文结算页四个按钮放得下：窗宽 %d ≤ 视口 %d（%s）" % [w, vw, str(_texts())])
	t._ok(main.modal_body().begins_with(ScreenText.cycle_head(1, false)) and main.modal_body().begins_with("Cycle 1"),
		"英文：周期行英文")
	main.set_language("zh")


func after_resign() -> void:
	var main: GameController = t.main
	t._ok(main.modal_body().begins_with(ScreenText.cycle_head(1, true)), "递辞呈后顶部：生涯已完结，可继续无尽模式")
	t._eq(_texts(), ["回标题", "继续生涯（第 2 周期）", "同种子重玩"], "递辞呈后：三个按钮")
	var diff := main.state.difficulty
	main.modal_button(1).pressed.emit()
	var s := main.state
	t._ok(s.phase == RunState.Phase.PLAY and s.season_idx == 0, "继续生涯：新局第 1 季")
	t._eq(s.difficulty, diff, "继续生涯：难度不变")
	t._eq(t._profile(SLOT).cycles, 1, "继续生涯：Profile.cycles = 1（上一局局终 +1）")
	t._eq(t._story().cycle(), 2, "继续生涯：周期 2")
	t._eq(t._saved(SLOT).season_idx, 0, "继续生涯：同档案位写了新存档")
	t._eq(t.sh.slots.run_owner, SLOT, "新局属于档案 2")
	_fake_end("quota")
	t._eq(main.modal_tag(), "end", "第 2 局局终 → 结算页")
	t._ok(main.modal_body().begins_with(ScreenText.cycle_head(2, true)), "第 2 个周期结束（生涯已完结的预告）")
	t._eq(t._profile(SLOT).cycles, 2, "局终 cycles 2")
	t._ok(not FileAccess.file_exists(SlotStore.save_path(t.SLOTS_ROOT, SLOT)), "局终已删档")
	t._eq(main.modal_button(1).text, "继续生涯（第 3 周期）", "按钮写下一个周期")
	main.modal_button(0).pressed.emit()
	t._eq(t.sh.state, Shell.AppState.TITLE, "回标题：外壳回到标题")
	t._ok(await t._until(func() -> bool: return t.gr.mode == GameRoot.Mode.TITLE), "镜头回标题")
	var row := SlotListPage.row_text(SlotStore.summary(t.SLOTS_ROOT, SLOT))
	t._ok(row.contains("第 2 个周期") and row.contains("上局：出局") and not row.contains("进行中"), "选档摘要：" + row)
	t.sh.slots.enter(SLOT)
	t._ok(await t._until(func() -> bool: return t.gr.mode == GameRoot.Mode.ROOM), "进档：新开一局走到椅子")
	t._eq(t._story().cycle(), 3, "进档新局：周期 3")


func daily_end() -> void:
	var main: GameController = t.main
	_fake_end("suspicion")
	t._eq(main.modal_tag(), "end", "每日局局终 → 结算页")
	t._eq(main.modal_button(0).text if main.modal_button(0) != null else "", "回标题", "每日结算页：回标题")
	t._ok(main.modal_button(1) == null, "……只有这一个按钮")
	t._ok(main.modal_body().begins_with("每日挑战 · " + Daily.today()), "顶部：每日挑战 · 日期")
	t._ok(not main.modal_body().contains("周期"), "每日局没有周期行")
	main.modal_button(0).pressed.emit()
	t._eq(t.sh.state, Shell.AppState.TITLE, "每日局回标题")
	await t._until(func() -> bool: return t.gr.mode == GameRoot.Mode.TITLE)


## 当前局直接局终（与 do_recalc 同序：先提交、再走动画放完后的局终流程）。
func _fake_end(reason: String) -> void:
	var main: GameController = t.main
	var old := main.state
	var n := old.clone()
	n.phase = RunState.Phase.END
	n.won = false
	n.end_reason = reason
	main.state_committed.emit(n)
	main._run.on_anim_finished(old, n)


func _texts() -> Array:
	var out := []
	for k in 6:
		var b: Button = t.main.modal_button(k)
		if b != null:
			out.append(b.text)
	return out
