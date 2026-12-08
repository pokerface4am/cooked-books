extends RefCounted
## smoke_shell.gd 的一部分（档案位 = 职业生涯，设计文档 11.0，外壳侧）：由 smoke_shell.gd 构造并调用
## （共享它的 _ok / _eq / _click / _key / _until / _sfx；重启时把新实例写回它的 gr / sh / main）。
## Part of smoke_shell.gd (career slots, shell side).
##   有对局时「新游戏」不再确认（建档页、档案 1 灰）；退出确认；窗口尺寸变化后坐下仍对齐（从 smoke_shell 挪来）；
##   选档页：三行摘要（档案 N · 难度 · 第 X 个周期 · 上局 · 日期）、空位灰显；再建档案 2（严格）/ 3（标准）；
##   三位全满点「新游戏」→ 只读提示；切档：进档案 2 读的是盘上那局；删除：二次确认、取消不删、确认删目录、列表刷新；
##   删正在玩的档案：文案多一句、解绑（内存里的旧局不再写盘、不能继续）、回档案 1 照常；
##   迁移（最后跑，换一套路径重启）：旧 profile.cfg + save.json + 报表 PNG → slots/1/（成就、存档、报表路径都跟过去，
##   每日记录拆到 daily.cfg）；slots 目录已存在时不迁移、旧文件不动。

const MIG_ROOT := "user://slots_smoke_migrate"
const MIG_PROFILE := "user://profile_smoke_migrate.cfg"
const MIG_SAVE := "user://save_smoke_migrate.json"
const MIG_REPORTS := "user://reports_smoke_migrate/"
const MIG_DAILY := "user://daily_smoke_migrate.cfg"

var t: SceneTree   ## smoke_shell.gd 本身


func _init(tree: SceneTree) -> void:
	t = tree


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func _click(c: Control) -> void:
	t.call("_click", c)


func _sh() -> Shell:
	return t.get("sh")


func _main() -> GameController:
	return t.get("main")


func _gr() -> GameRoot:
	return t.get("gr")


func _root() -> String:
	return _sh().slots_root


func checks() -> void:
	await _confirm_checks()
	await _resize_checks()
	await _list_checks()
	await _create_more()
	await _full_and_switch()
	await _delete_checks()


# ======================== 从 smoke_shell 挪来的 ========================

func _confirm_checks() -> void:
	var sh := _sh()
	sh.back_to_title()
	await t.process_frame
	var title := sh.title_screen()
	var cb := sh.confirm_box()
	_click(title.button("new"))
	await t.process_frame
	_ok(not cb.is_open() and title.on_new_page(), "有对局时「新游戏」也不确认（新档进空位，不覆盖）")
	_ok(title.new_page().slot_box(1).disabled and title.new_page().selected_slot() == 2, "档案 1 灰、默认选档案 2")
	_eq(title.new_page().slot_box(1).text, UIStrings.t("slot_used", [1]), "已占用文字")
	_ok(_main().state != null and _main().state.phase != RunState.Phase.END, "旧局还在")
	t.call("_key", KEY_ESCAPE)
	await t.process_frame
	_click(title.button("quit"))
	await t.process_frame
	_ok(cb.is_open() and cb.body_text() == UIStrings.t("confirm_quit"), "标题退出时有没打完的一局 → 确认框")
	_eq(t.root.gui_get_focus_owner(), cb.no_button(), "确认框焦点默认在「取消」")
	var backs := int(t.call("_sfx", "ui_back"))
	var clicks := int(t.call("_sfx", "ui_click"))
	_click(cb.no_button())
	await t.process_frame
	_eq(int(t.call("_sfx", "ui_back")), backs + 1, "确认框「取消」发 ui_back")
	_eq(int(t.call("_sfx", "ui_click")), clicks, "……不发 ui_click")
	_ok(not cb.is_open() and title.is_visible_in_tree(), "取消 → 留在菜单")


## 窗口尺寸变化（全屏切换的效果）：2D 渲染尺寸跟着重算，坐下后 2D 层仍正好是 seat_rect、投影误差 0。
func _resize_checks() -> void:
	var gr := _gr()
	var old := t.root.size
	t.root.size = Vector2i(1920, 1080)
	await t.process_frame
	_sh().continue_run()
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.ROOM), "放大窗口后继续")
	gr.sit_down()
	_ok(await _until(func() -> bool: return gr.mode == GameRoot.Mode.SEATED), "放大窗口后坐下")
	var want := gr.office.seat_rect()
	_eq(gr.game_viewport().size, gr.feed_size(), "2D 渲染尺寸 = feed_size（%s）" % [gr.feed_size()])
	_ok(_rect_close(gr.screen_rect(), want, 0.5), "2D 层 = seat_rect：%s vs %s" % [gr.screen_rect(), want])
	var got := gr.office.projected_screen_rect()
	_ok(_rect_close(got, want, 1.0), "3D 屏幕投影与 seat_rect 对齐：%s vs %s" % [got, want])
	t.root.size = old
	await t.process_frame


static func _rect_close(a: Rect2, b: Rect2, tol: float) -> bool:
	return a.position.distance_to(b.position) <= tol and a.size.distance_to(b.size) <= tol


# ======================== 选档页 / 建档 ========================

func _list_checks() -> void:
	var sh := _sh()
	sh.back_to_title()
	await t.process_frame
	var title := sh.title_screen()
	_click(title.button("continue"))
	await t.process_frame
	var lp := title.list_page()
	_ok(title.on_list_page(), "「继续」→ 选档页")
	var row := lp.row_button(1).text
	_eq(row, UIStrings.t("slot_row", [1, UIStrings.difficulty_name("loose"), 1, UIStrings.t("slot_result_live"),
		Daily.today()]), "档案 1 摘要：难度 · 第 1 个周期 · 进行中 · 今天")
	_ok(row.begins_with("档案 1 · 宽松 · 第 1 个周期 · 上局：进行中"), "摘要文字：" + row)
	for n in [2, 3]:
		_ok(lp.row_button(n).disabled and lp.delete_button(n).disabled, "档案 %d 空：整行灰显" % n)
		_eq(lp.row_button(n).text, UIStrings.t("slot_empty", [n]), "档案 %d 空位文字" % n)
	_ok(not lp.delete_button(1).disabled, "档案 1 可删")
	t.call("_key", KEY_ESCAPE)
	await t.process_frame
	_ok(not title.on_sub_page(), "Esc 从选档页回菜单")


## 再建档案 2（严格）与档案 3（标准）；每建一个都进那个档案开新局。
func _create_more() -> void:
	for want in [[2, "strict"], [3, "standard"]]:
		var sh := _sh()
		var title := sh.title_screen()
		_click(title.button("new"))
		await t.process_frame
		var np := title.new_page()
		_eq(np.selected_slot(), want[0], "默认选第一个空位：档案 %d" % want[0])
		_click(np.picker().radio(want[1]))
		_click(np.start_button())
		await t.process_frame
		_eq(sh.state, Shell.AppState.PLAYING, "建档案 %d 开局" % want[0])
		_eq(sh.slots.active, want[0], "当前档案 = %d" % want[0])
		_eq(_main().state.difficulty, want[1], "档案 %d 的局难度 = %s" % want)
		_ok(SlotStore.is_used(_root(), want[0]), "档案 %d 目录与 profile.cfg 建好" % want[0])
		_ok(await _until(func() -> bool: return _gr().mode == GameRoot.Mode.ROOM), "走到椅子")
		sh.back_to_title()
		await t.process_frame


## 三位全满：「新游戏」只读提示；切档：进档案 2 → 读盘上那局（内存里是档案 3 的局）。
func _full_and_switch() -> void:
	var sh := _sh()
	var title := sh.title_screen()
	var cb := sh.confirm_box()
	var mem3 := _main().state
	_click(title.button("new"))
	await t.process_frame
	_ok(cb.is_open() and cb.body_text() == UIStrings.t("slot_full") and not cb.no_button().visible,
		"三位全满：只读提示先删除")
	_ok(not title.on_sub_page(), "……不进建档页")
	cb.accept()
	await t.process_frame
	var saved2: RunState = SaveStore.new(SlotStore.save_path(_root(), 2)).read(_main().data)["state"]
	_click(title.button("continue"))
	await t.process_frame
	_click(title.list_page().row_button(2))
	await t.process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "进档案 2")
	_ok(_main().state != mem3 and saved2 != null and _main().state.hash() == saved2.hash(), "读的是档案 2 盘上那局")
	_eq(_main().difficulty, "strict", "控制器难度跟档案走")
	_ok(await _until(func() -> bool: return _gr().mode == GameRoot.Mode.ROOM), "走到椅子")
	sh.back_to_title()
	await t.process_frame


# ======================== 删除 ========================

func _delete_checks() -> void:
	var sh := _sh()
	var title := sh.title_screen()
	var cb := sh.confirm_box()
	_click(title.button("continue"))
	await t.process_frame
	var lp := title.list_page()
	_click(lp.delete_button(3))
	await t.process_frame
	_eq(cb.body_text(), UIStrings.t("confirm_slot_delete", [3]), "删除要二次确认")
	_eq(t.root.gui_get_focus_owner(), cb.no_button(), "焦点在「取消」")
	cb.cancel()
	_ok(SlotStore.is_used(_root(), 3), "取消 → 档案 3 还在")
	_click(lp.delete_button(3))
	await t.process_frame
	_click(cb.yes_button())
	await t.process_frame
	_ok(not DirAccess.dir_exists_absolute(SlotStore.dir_of(_root(), 3)), "确认 → 档案 3 整个目录删掉")
	_ok(title.on_list_page() and lp.row_button(3).disabled, "列表刷新：档案 3 空")
	await _delete_active()


## 删正在玩的档案 2（内存里那局属于它）：解绑、旧局不再写盘也不能继续；档案 1 照常进。
func _delete_active() -> void:
	var sh := _sh()
	var title := sh.title_screen()
	var cb := sh.confirm_box()
	_ok(sh.slots.active == 2 and sh.has_live_run(), "（前提）内存里是档案 2 的局")
	_click(title.list_page().delete_button(2))
	await t.process_frame
	_eq(cb.body_text(), UIStrings.t("confirm_slot_delete_live", [2]), "删正在玩的档案：文案多一句")
	_click(cb.yes_button())
	await t.process_frame
	_ok(not DirAccess.dir_exists_absolute(SlotStore.dir_of(_root(), 2)), "档案 2 目录删掉")
	_eq(sh.slots.active, ShellSlots.NONE, "解绑")
	_ok(not sh.has_live_run(), "内存里的旧局不再算可继续")
	var main := _main()
	main.state_committed.emit(main.state)
	sh.persistence.flush()
	_ok(not DirAccess.dir_exists_absolute(SlotStore.dir_of(_root(), 2)), "旧局再提交 / 房间 flush 也不会把档案 2 写回来")
	_ok(not title.button("continue").disabled or title.on_list_page(), "还有档案 1：「继续」可用")
	_click(title.list_page().row_button(1))
	await t.process_frame
	_eq(sh.state, Shell.AppState.PLAYING, "进档案 1")
	_eq(_main().state.difficulty, "loose", "档案 1 的局（宽松）从盘上读回")
	_ok(await _until(func() -> bool: return _gr().mode == GameRoot.Mode.ROOM), "走到椅子")


# ======================== 迁移 ========================

## 换一套路径重启：旧单档案 → slots/1/；再重启（slots 已存在）不重复迁移。
func migration_checks() -> void:
	_clean_migration()
	var data := _main().data
	var cf := ConfigFile.new()
	cf.set_value("achievements", "ids", PackedStringArray(["first_win"]))
	cf.set_value("unlocks", "cards", PackedStringArray(["cross"]))
	cf.set_value("daily", "records", {"2026-10-01": {"started": true, "season": 2, "won": false, "profit": 5.0, "done": true}})
	cf.save(MIG_PROFILE)
	DirAccess.make_dir_recursive_absolute(MIG_REPORTS)
	var png := FileAccess.open(MIG_REPORTS + "q1.png", FileAccess.WRITE)
	png.store_string("png")
	png.close()
	var s := Run.new_run(data, 99, "strict", {})
	var w := SaveStore.empty_world()
	w["wall_reports"] = [{"season": 0, "profit": 1.0, "path": MIG_REPORTS + "q1.png"}]
	SaveStore.new(MIG_SAVE).write(s, w)
	await _respawn(MIG_ROOT, MIG_SAVE, MIG_PROFILE)
	var sh := _sh()
	var p := Profile.new(SlotStore.profile_path(MIG_ROOT, 1))
	p.load_file()
	_ok(p.achievements.has("first_win") and p.unlocked_cards.has("cross"), "迁移：成就与解锁进档案 1")
	_eq(p.difficulty, "strict", "旧档没有档案难度：取存档那一局的难度")
	_ok(not FileAccess.file_exists(MIG_PROFILE) and not FileAccess.file_exists(MIG_SAVE), "旧 profile / save 搬走了")
	var r := SaveStore.new(SlotStore.save_path(MIG_ROOT, 1)).read(data)
	_ok(bool(r["ok"]) and (r["state"] as RunState).hash() == s.hash(), "存档搬进档案 1、读回一致")
	var moved := SlotStore.reports_dir(SlotStore.dir_of(MIG_ROOT, 1)) + "q1.png"
	_ok(bool(r["ok"]) and String(r["world"]["wall_reports"][0]["path"]) == moved and FileAccess.file_exists(moved),
		"报表 PNG 搬进 slots/1/reports/、存档里的路径跟着改")
	_ok(not sh.persistence.daily.get_record("2026-10-01").is_empty(), "旧 profile 的每日记录拆到 daily.cfg")
	_ok(not sh.title_screen().button("continue").disabled, "迁移后「继续」可用")
	cf.save(MIG_PROFILE)   # 再放一份旧文件：slots 目录已存在 → 不迁移
	await _respawn(MIG_ROOT, MIG_SAVE, MIG_PROFILE)
	_ok(FileAccess.file_exists(MIG_PROFILE), "档案位目录已存在：旧文件不动（只迁一次）")
	p = Profile.new(SlotStore.profile_path(MIG_ROOT, 1))
	p.load_file()
	_ok(p.achievements.has("first_win"), "档案 1 没被覆盖")
	_clean_migration()


func _clean_migration() -> void:
	SlotStore.remove_tree(MIG_ROOT)
	SlotStore.remove_tree(MIG_REPORTS.trim_suffix("/"))
	for f in [MIG_PROFILE, MIG_SAVE, MIG_DAILY]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(f))


## 重启（释放整个 GameRoot 再实例化），外壳路径换成迁移用的那套。
func _respawn(slots_root: String, legacy_save: String, legacy_profile: String) -> void:
	t.paused = false
	var main := _main()
	var paths := [main.settings_path, main.playtest_log_path]
	_gr().free()
	await t.process_frame
	var inst := (load("res://src/office/game_root.tscn") as PackedScene).instantiate() as GameRoot
	main = inst.get_node(GameRoot.GAME_PATH) as GameController
	main.settings_path = paths[0]
	main.playtest_log_path = paths[1]
	var shell := inst.get_node("Shell") as Shell
	t.call("configure", shell)
	shell.slots_root = slots_root
	shell.daily_path = MIG_DAILY
	shell.save_path = legacy_save
	shell.profile_path = legacy_profile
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
