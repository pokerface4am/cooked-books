class_name ShellSlots
extends RefCounted
## 外壳的档案位流程（设计文档 11.0，从 Shell 拆出来，写法同 ShellMeta：持有 Shell 引用）：
## Career-slot flows of the shell (design doc 11.0), split out of Shell.
##   上下文 active：0 = 没有（冒烟测试直接开局）/ 1..3 = 档案位 / DAILY = 每日挑战那一局（DAILY_ROOT，不占档案位）。
##     bind_* 把 RunPersistence 的存档 / Profile 换过去、把墙上报表目录指到那里、按档案位设 GameController.difficulty。
##   run_owner：内存里那一局属于哪个上下文（开局 / 读档时记）；Shell.has_live_run 只认 run_owner == active 的局，
##     所以换了档案位、或删了正在玩的档案位后，内存里的旧局不会被「继续」回去，也不会再写盘。
##   新游戏   三位全满 → 只读提示先删除；否则建档页（空位 + 难度）→ create：建目录与 Profile → 新开一局。
##   继续     选档页 → enter(n)：内存里正是这个档案的局 → 直接回；否则读档（坏档问删不删）→ 有局就继续、没有就新开一局。
##   删除     二次确认（删的是正在玩的档案位时文案多一句）→ 整个目录递归删除；之后回选档页（一个都不剩就回菜单）。
##   难度     暂停菜单的设置里改 → Profile.difficulty + GameController.set_pending_difficulty（对局里下一季生效）。
##   迁移     启动时旧的单档案（user://profile.cfg + save.json + reports/）搬进档案位 1（SlotStore.migrate_legacy）。

const NONE := 0
const DAILY := -1
const NO_OWNER := -99

var active := NONE
var run_owner := NO_OWNER

var _sh: Shell


func _init(shell: Shell) -> void:
	_sh = shell


func root() -> String:
	return _sh.slots_root


## 启动：迁移旧存档（条件见 SlotStore），之后只读不写。Startup: migrate the legacy single profile once.
func startup() -> void:
	SlotStore.migrate_legacy(root(), _sh.profile_path, _sh.save_path, _sh.persistence.daily)


func any_used() -> bool:
	for n in range(1, SlotStore.COUNT + 1):
		if SlotStore.is_used(root(), n):
			return true
	return false


func summaries() -> Array:
	var out := []
	for n in range(1, SlotStore.COUNT + 1):
		out.append(SlotStore.summary(root(), n))
	return out


# ======================== 绑定上下文 ========================

func bind_slot(n: int, p: Profile) -> void:
	var dir := SlotStore.dir_of(root(), n)
	_sh.persistence.bind(SlotStore.save_path(root(), n), p, false)
	active = n
	_set_reports(SlotStore.reports_dir(dir))
	if _sh.game.data != null and _sh.game.data.difficulty.has(p.difficulty):
		_sh.game.difficulty = p.difficulty


func bind_daily() -> void:
	var dir := _sh.daily_root
	_sh.persistence.bind(dir.path_join(SlotStore.SAVE_FILE) if dir != "" else "", Profile.new(""), true)
	active = DAILY
	_set_reports(SlotStore.reports_dir(dir))


func unbind() -> void:
	_sh.persistence.bind("", Profile.new(""), false)
	active = NONE


func _set_reports(dir: String) -> void:
	if dir != "" and _sh.root != null and _sh.root.office != null:
		_sh.root.office.clues().reports.dir = dir


## GameController.run_started：新局属于当前上下文。A new run belongs to the active context.
func on_run_started(_s: RunState) -> void:
	run_owner = active


# ======================== 新游戏 / 建档 ========================

## 标题「新游戏」：三位全满 → 只读提示；否则建档页。The title's New game.
func open_new_page() -> void:
	if root() != "" and SlotStore.first_empty(root()) == 0:
		_sh.confirm_box().inform(UIStrings.t("slot_full"))
		return
	var used := []
	for n in range(1, SlotStore.COUNT + 1):
		used.append(SlotStore.is_used(root(), n))
	_sh.title_screen().show_new_page(used, _sh.game.difficulty)


## 建档并开局（种子：开发用 --seed 参数，否则随机）。位已被占用（别处刚建过）时只刷新页面。
## Create the slot and start its first run. A slot taken meanwhile just refreshes the page.
func create(n: int, difficulty: String) -> void:
	var g := _sh.game
	if g.data == null or not g.data.difficulty.has(difficulty) or SlotStore.is_used(root(), n):
		open_new_page()
		return
	bind_slot(n, SlotStore.create(root(), n, difficulty))
	var arg_seed := StartScreen.parse_seed_arg(OS.get_cmdline_user_args())
	_sh.start_new_run(arg_seed, difficulty)


# ======================== 继续 / 进档 ========================

## 标题「继续」：有档案 → 选档页；没有档案但内存里有一局（不落盘的上下文）→ 直接回那局。
func open_list_page() -> void:
	if not any_used():
		_sh.continue_run()
		return
	_sh.title_screen().show_list_page(summaries())


## 进档案位 n（见文件头）。Enter slot n.
func enter(n: int) -> void:
	if not SlotStore.is_used(root(), n) or _sh.game.data == null:
		return
	if active == n and _sh.has_live_run():
		_sh.continue_run()
		return
	var p := Profile.new(SlotStore.profile_path(root(), n))
	p.load_file()
	bind_slot(n, p)
	p.touch()
	var err := _sh.persistence.read_pending(_sh.game.data)
	if err != "":
		_sh.confirm_box().ask(UIStrings.t("confirm_bad_save", [err]), UIStrings.t("btn_delete_save"),
			_restart_after_bad_save.bind(n), UIStrings.t("btn_keep_save"))
		return
	if _sh.persistence.has_pending():
		_sh.continue_run()
	else:
		_sh.start_new_run(-1, _sh.game.difficulty)


func _restart_after_bad_save(n: int) -> void:
	if active != n:
		return
	_sh.persistence.delete_save()
	_sh.start_new_run(-1, _sh.game.difficulty)


# ======================== 删除 ========================

func ask_delete(n: int) -> void:
	if not SlotStore.is_used(root(), n):
		return
	var playing := active == n and _sh.has_live_run()
	_sh.confirm_box().ask(UIStrings.t("confirm_slot_delete_live" if playing else "confirm_slot_delete", [n]),
		UIStrings.t("btn_yes_delete"), delete.bind(n))


## 删档案位 n（确认后）。删的是当前上下文：先解绑（内存里的局不再属于任何上下文，不会再写盘、也回不去）。
## Delete slot n. Deleting the active slot unbinds first, so the in-memory run is orphaned (no writes, no continue).
func delete(n: int) -> void:
	if active == n:
		unbind()
		run_owner = NO_OWNER
	SlotStore.delete(root(), n)
	if any_used():
		_sh.title_screen().show_list_page(summaries())
	else:
		_sh.reopen_title()


# ======================== 每日挑战 / 难度 ========================

## 每日挑战「继续」：已在每日上下文且内存里有那局 → 直接回；否则读每日那局的存档。
func resume_daily() -> void:
	if active == DAILY and _sh.has_live_run():
		_sh.continue_run()
		return
	bind_daily()
	if _sh.persistence.read_pending(_sh.game.data) == "" and _sh.persistence.has_pending():
		_sh.continue_run()


## 盘上 / 内存里「可继续的每日局」是哪天的（"" = 没有）。Date of the resumable daily run ("" if none).
func live_daily_date() -> String:
	if active == DAILY and _sh.has_live_run():
		return String(_sh.persistence.world.get("daily", ""))
	if _sh.daily_root == "" or _sh.game.data == null:
		return ""
	var r := SaveStore.new(_sh.daily_root.path_join(SlotStore.SAVE_FILE)).read(_sh.game.data)
	return String(r["world"]["daily"]) if bool(r["ok"]) else ""


## 档案面板显示谁的解锁 / 成就：当前档案位；没进过档（刚启动 / 在每日局里）就用最近玩过的那个档案位。
## Whose unlocks the archive shows: the active slot, else the most recently played one.
func archive_profile() -> Profile:
	if active > NONE:
		return _sh.persistence.profile
	var best: Profile = null
	for n in range(1, SlotStore.COUNT + 1):
		if not SlotStore.is_used(root(), n):
			continue
		var p := Profile.new(SlotStore.profile_path(root(), n))
		p.load_file()
		if best == null or p.last_played > best.last_played:
			best = p
	return best if best != null else _sh.persistence.profile


## 设置面板（暂停中）改难度：只对档案位生效（每日局固定标准档）。Difficulty change from the pause-menu settings.
func change_difficulty(id: String) -> void:
	if active <= NONE or _sh.game.data == null or not _sh.game.data.difficulty.has(id):
		return
	_sh.persistence.profile.set_difficulty(id)
	_sh.game.set_pending_difficulty(id)


## 设置面板的「难度」一节：只在对局里（非标题）、且是档案位的局时显示；写上待生效的那档。
## Show the settings' difficulty section only during a slot run, with the pending level.
func sync_settings(panel: SettingsPanel) -> void:
	var on := _sh.state != Shell.AppState.TITLE and active > NONE
	var s := _sh.game.state
	var pend := s.pending_difficulty if s != null and _sh.has_live_run() else ""
	panel.show_difficulty(on, _sh.game.data, _sh.persistence.profile.difficulty, pend)
