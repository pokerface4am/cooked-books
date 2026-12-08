extends RefCounted
## smoke_save.gd 的一部分（生涯：设计文档 11.0）：由 smoke_save.gd 构造并调用（共享它的 _ok / _eq / _click / _respawn；
## 重启后从它那里取新的 sh / main / gr）。用档案 2（建档宽松），不碰 smoke_save 前面用的档案 1。
## Part of smoke_save.gd (career): pause-menu difficulty change, pending in the save, debt quota bonus.
##   暂停 → 设置有「难度」→ 点严格：本季阈值 / 难度不变、state.pending = 严格、档案 Profile 难度 = 严格、存档带 pending、
##     面板写「下一季起：严格」；重启进档 → pending 读回；（摆到商店）离店进下一季 → 难度换成严格、阈值 / 目标按严格；
##   嫌疑出局一局（走真结算路径）→ 周期 1、debt 1；结算页「继续生涯」→ 新局 params.quota_bonus = 0.05、
##     目标 = 严格 × 1.05（第 1 季 378，不加码时 360）；选档页摘要「第 2 个周期 · 进行中」。

const SEED := 5
const SLOT := 2

var t: SceneTree   ## smoke_save.gd 本身


func _init(tree: SceneTree) -> void:
	t = tree


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func _sh() -> Shell:
	return t.get("sh")


func _main() -> GameController:
	return t.get("main")


func _root() -> String:
	return _sh().slots_root


func _profile() -> Profile:
	var p := Profile.new(SlotStore.profile_path(_root(), SLOT))
	p.load_file()
	return p


func _saved() -> RunState:
	var r := SaveStore.new(SlotStore.save_path(_root(), SLOT)).read(_main().data)
	return r["state"] if bool(r["ok"]) else null


func checks() -> void:
	await _pending_checks()
	await _pending_after_restart()
	await _debt_checks()


func _pending_checks() -> void:
	var sh := _sh()
	sh.back_to_title()
	sh.slots.bind_slot(SLOT, SlotStore.create(_root(), SLOT, "loose"))
	sh.start_new_run(SEED, "loose")
	var gr: GameRoot = t.get("gr")
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "档案 2 开局走到椅子")
	sh.pause()
	await t.process_frame   # 暂停菜单刚打开，等一帧排版再点
	t.call("_click", sh.pause_menu().button("settings"))
	await t.process_frame
	var sp := sh.settings_panel()
	_ok(sp.difficulty_shown() and sp.difficulty_picker().selected_difficulty() == "loose", "设置里有「难度」、选中宽松")
	_eq(sp.difficulty_pending_text(), "", "还没有待生效的")
	t.call("_click", sp.difficulty_picker().radio("strict"))
	await t.process_frame
	var s := _main().state
	_eq(s.pending_difficulty, "strict", "点严格 → state.pending = 严格")
	_eq(s.difficulty, "loose", "本季难度不变")
	_eq(Run.threshold(s), int(s.data.difficulty["loose"]["thr"]), "本季阈值不变（宽松）")
	_eq(_profile().difficulty, "strict", "档案 Profile 难度 = 严格（盘上）")
	var saved := _saved()
	_ok(saved != null and saved.pending_difficulty == "strict" and saved.hash() == s.hash(), "存档带 pending、hash 一致")
	_eq(sp.difficulty_pending_text(), UIStrings.t("settings_diff_pending", [UIStrings.difficulty_name("strict")]),
		"面板写「下一季起：严格」")
	_eq(_main().difficulty, "strict", "之后的新局用严格")
	sp.close()
	sh.resume()


## 重启进档：pending 读回；摆到商店后离店 → 下一季换成严格。
func _pending_after_restart() -> void:
	await _respawn()
	var sh := _sh()
	sh.slots.enter(SLOT)
	var main := _main()
	_eq(main.state.pending_difficulty, "strict", "重启进档：pending 读回")
	_eq(main.difficulty, "strict", "控制器难度 = 档案难度")
	var shop := main.state.clone()   # 摆到商店（只在测试里改字段；本季怎么打与 pending 无关，Run 测试里另有真流程）
	shop.phase = RunState.Phase.SHOP
	shop.discard.append_array(shop.hand)
	shop.hand = []
	shop.shop = {"cards": [], "card_taken": -1, "macros": [], "macro_taken": "", "deleted_uid": -1, "deleted_card": -1}
	main.load_state(shop)
	_eq(main.modal_tag(), "shop", "（摆好）商店")
	main.shop_next()
	var s := main.state
	_eq(s.season_idx, 1, "进第 2 季")
	_eq(s.difficulty, "strict", "下一季开始时换成严格")
	_eq(s.pending_difficulty, "", "pending 清空")
	_eq(Run.threshold(s), int(s.data.difficulty["strict"]["thr"]), "第 2 季阈值 = 严格")
	_eq(Run.quota(s), roundi(float(s.data.quotas[1]) * float(s.data.difficulty["strict"]["quota_mul"])), "第 2 季目标按严格")
	var saved := _saved()
	_ok(saved != null and saved.hash() == s.hash(), "离店后的存档一致")


## 嫌疑出局一局 → debt 1；「继续生涯」的新局目标 ×1.05。
func _debt_checks() -> void:
	var main := _main()
	var old := main.state
	var n := old.clone()
	n.phase = RunState.Phase.END
	n.won = false
	n.end_reason = "suspicion"
	main.state_committed.emit(n)   # 与 do_recalc 同序：先提交（外壳结算），动画放完再弹结算页
	main._run.on_anim_finished(old, n)
	var p := _profile()
	_ok(p.cycles == 1 and p.debt == 1 and p.last_result == "lose", "嫌疑出局：周期 1、debt 1、上局出局")
	_eq(main.modal_tag(), "end", "结算页")
	main.modal_button(1).pressed.emit()   # 继续生涯：同档案位立刻新开一局 / Continue career
	var s := main.state
	_ok(s != null and s.season_idx == 0 and s.difficulty == "strict", "新局：严格、第 1 季")
	_ok(s != null and is_equal_approx(float(s.params.get("quota_bonus", 0.0)), 0.05), "新局 params.quota_bonus = 0.05")
	var plain := RuleCompiler.quota_for(s.data, 0, s.macros, "strict")
	_eq(plain, 360, "（前提）严格第 1 季不加码 360")
	_eq(Run.quota(s), roundi(300.0 * 1.2 * 1.05), "加码后 = 378（×1.05）")
	var row := SlotListPage.row_text(SlotStore.summary(_root(), SLOT))
	_ok(row.contains("第 2 个周期") and row.contains(UIStrings.t("slot_result_live")), "选档页摘要：" + row)


## 重启（同 smoke_save._respawn，自己实现：经 call() 调协程不会等它跑完）。Restart with the same paths.
func _respawn() -> void:
	t.paused = false
	var old_sh := _sh()
	var main := _main()
	var keep := [main.settings_path, main.playtest_log_path, old_sh.slots_root, old_sh.daily_root, old_sh.daily_path,
		old_sh.save_path, old_sh.profile_path]
	(t.get("gr") as GameRoot).free()
	await t.process_frame
	var inst := (load("res://src/office/game_root.tscn") as PackedScene).instantiate() as GameRoot
	main = inst.get_node(GameRoot.GAME_PATH) as GameController
	main.settings_path = keep[0]
	main.playtest_log_path = keep[1]
	for k in ["banner_seconds", "year_banner_seconds", "audit_banner_seconds", "toast_seconds"]:
		main.set(k, 0.0)
	var shell := inst.get_node("Shell") as Shell
	shell.slots_root = keep[2]
	shell.daily_root = keep[3]
	shell.daily_path = keep[4]
	shell.save_path = keep[5]
	shell.profile_path = keep[6]
	t.root.add_child(inst)
	await t.process_frame
	await t.process_frame
	t.set("gr", inst)
	t.set("sh", inst.shell)
	t.set("main", main)


func _until(cond: Callable) -> bool:
	var waited := 0.0
	while waited < 5.0:
		if cond.call():
			return true
		await t.process_frame
		waited += t.root.get_process_delta_time()
	return false
