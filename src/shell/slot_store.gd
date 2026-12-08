class_name SlotStore
extends RefCounted
## 档案位（= 一段职业生涯，设计文档 11.0）的目录约定与文件操作。纯静态；root = "" 时一切不读不写（冒烟测试用）。
## Career slots (design doc 11.0): directory layout and file operations. Static only; root "" disables all disk access.
##
## 目录 / Layout（root 默认 user://slots）：
##   <root>/<n>/profile.cfg   元进度 + 生涯字段（Profile）；**这个文件存在 = 档案位被占用**
##   <root>/<n>/save.json     进行中的那一局（SaveStore）；局终删除
##   <root>/<n>/reports/      墙上报表 PNG（WallReports.dir，进档时由 Shell 指过来）
##   n = 1..COUNT。全局文件不归档案位：user://settings.cfg（设置）、user://daily.cfg（每日挑战记录）、
##   每日挑战那一局的存档在 DAILY_ROOT（save.json + reports/，见 Shell）。
##   Global files stay outside slots: settings.cfg, daily.cfg, and the daily run's own folder (DAILY_ROOT).
## 迁移 / Migration：旧版（单档案）的 user://profile.cfg + user://save.json + user://reports/ 若存在、且 root 目录
##   还不存在，启动时搬进档案位 1（profile 里的每日记录拆到 daily.cfg）。root 已存在就不动旧文件（只迁一次）。

const COUNT := 3
const DEFAULT_ROOT := "user://slots"
const DAILY_ROOT := "user://daily_run"
const LEGACY_PROFILE := "user://profile.cfg"
const LEGACY_SAVE := "user://save.json"
const PROFILE_FILE := "profile.cfg"
const SAVE_FILE := "save.json"
const REPORTS_DIR := "reports/"


static func dir_of(root: String, n: int) -> String:
	return "" if root == "" or n < 1 or n > COUNT else root.path_join(str(n))


static func profile_path(root: String, n: int) -> String:
	var d := dir_of(root, n)
	return "" if d == "" else d.path_join(PROFILE_FILE)


static func save_path(root: String, n: int) -> String:
	var d := dir_of(root, n)
	return "" if d == "" else d.path_join(SAVE_FILE)


## 报表目录（带结尾斜杠，WallReports.dir 的格式）。Reports folder with a trailing slash.
static func reports_dir(dir: String) -> String:
	return "" if dir == "" else dir.path_join(REPORTS_DIR)


static func is_used(root: String, n: int) -> bool:
	var p := profile_path(root, n)
	return p != "" and FileAccess.file_exists(p)


## 第一个空位（1..COUNT；全满 / 关盘 = 0）。First empty slot, 0 if all used (or root disabled).
static func first_empty(root: String) -> int:
	if root == "":
		return 0
	for n in range(1, COUNT + 1):
		if not is_used(root, n):
			return n
	return 0


## 建档：建目录并写一个只有难度的 Profile。成功返回那个 Profile（path 已指向档案位）；root 关盘时返回内存里的。
## Create a slot (folder + a Profile holding the difficulty). Returns the Profile; in-memory when root is "".
static func create(root: String, n: int, difficulty: String) -> Profile:
	var p := Profile.new(profile_path(root, n))
	p.difficulty = difficulty
	if p.path != "":
		DirAccess.make_dir_recursive_absolute(dir_of(root, n))
		p.save_file()
	return p


## 一行摘要（选档页用）：{slot, used, difficulty, cycles, debt, last_result, last_played, live, career_done}。
## career_done = 达成的生涯结局（"" / hand_over / resign；非空 = 已完结）。
## live = 档案位里有进行中的存档（不解码，只看文件在不在）。
## One row for the slot list; live = a run save file exists (not decoded here).
static func summary(root: String, n: int) -> Dictionary:
	var out := {"slot": n, "used": is_used(root, n), "difficulty": "", "cycles": 0, "debt": 0,
		"last_result": "", "last_played": "", "live": false, "career_done": ""}
	if not out["used"]:
		return out
	var p := Profile.new(profile_path(root, n))
	p.load_file()
	out.merge({"difficulty": p.difficulty, "cycles": p.cycles, "debt": p.debt, "last_result": p.last_result,
		"last_played": p.last_played, "live": FileAccess.file_exists(save_path(root, n)), "career_done": p.career_done}, true)
	return out


## 删档案位（整个目录递归删除）。返回是否删干净。Delete a slot folder recursively.
static func delete(root: String, n: int) -> bool:
	var d := dir_of(root, n)
	return d != "" and remove_tree(d)


## 递归删目录（DirAccess.remove_absolute 只删空目录 / 单个文件）。不存在算成功。只接受 user:// 下的路径。
## Recursive delete (remove_absolute only handles files / empty folders). Missing = success. user:// only.
static func remove_tree(dir: String) -> bool:
	if not dir.begins_with("user://") or dir.contains(".."):
		return false
	var da := DirAccess.open(dir)
	if da == null:
		return not DirAccess.dir_exists_absolute(dir)
	da.include_hidden = true
	for f in da.get_files():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(dir.path_join(f)))
	for sub in da.get_directories():
		remove_tree(dir.path_join(sub))
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(dir)) == OK


## 旧版单档案迁移进档案位 1（条件见文件头）。daily：每日记录的新家（DailyRecords，已 load_file 过）。
## 返回是否迁移了。旧文件搬走（rename），报表 PNG 一起搬，存档 world 里的报表路径改成新目录。
## Move the legacy single profile / save / reports into slot 1 (see header). Returns whether anything moved.
static func migrate_legacy(root: String, old_profile: String, old_save: String, daily: DailyRecords) -> bool:
	if root == "" or DirAccess.dir_exists_absolute(root):
		return false
	var has_p := old_profile != "" and FileAccess.file_exists(old_profile)
	var has_s := old_save != "" and FileAccess.file_exists(old_save)
	if not has_p and not has_s:
		return false
	var dir := dir_of(root, 1)
	DirAccess.make_dir_recursive_absolute(dir)
	if has_p:
		_split_daily(old_profile, daily)
		_move(old_profile, profile_path(root, 1))
	else:
		Profile.new(profile_path(root, 1)).save_file()   # 只有存档也要占住档案位 / a save alone still claims the slot
	if has_s:
		_move(old_save, save_path(root, 1))
		_move_reports(save_path(root, 1), reports_dir(dir))
		_adopt_difficulty(root)
	return true


## 旧档没有档案位难度：取存档里那一局的难度当档案难度（之后重开 / 新局用它）。
## Legacy profiles have no career difficulty: adopt the saved run's difficulty.
static func _adopt_difficulty(root: String) -> void:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(save_path(root, 1)))
	var run: Variant = (doc as Dictionary).get("run") if doc is Dictionary else null
	var d: Variant = (run as Dictionary).get("difficulty") if run is Dictionary else null
	if not (d is String) or d == "":
		return
	var p := Profile.new(profile_path(root, 1))
	p.load_file()
	p.difficulty = d
	p.save_file()


## 旧 profile 的 [daily] 段并进 DailyRecords（已有的日期不覆盖）。Merge the legacy [daily] section into daily.cfg.
static func _split_daily(old_profile: String, daily: DailyRecords) -> void:
	var cf := ConfigFile.new()
	if daily == null or cf.load(old_profile) != OK:
		return
	var old := DailyRecords.normalize(cf.get_value(DailyRecords.SECTION, DailyRecords.KEY, {}))
	if old.is_empty():
		return
	for date in old:
		if not daily.records.has(date):
			daily.records[date] = old[date]
	daily.save_file()


## 存档 world.wall_reports 记的 PNG 搬到新报表目录，并把存档里的路径改过去（读不出 JSON 就只搬文件不改）。
## Move the wall-report PNGs listed in the save and rewrite their paths (files only if the JSON is unreadable).
static func _move_reports(save: String, new_dir: String) -> void:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(save))
	if not (doc is Dictionary) or not ((doc as Dictionary).get("world") is Dictionary):
		return
	var recs: Variant = doc["world"].get("wall_reports", [])
	if not (recs is Array) or (recs as Array).is_empty():
		return
	DirAccess.make_dir_recursive_absolute(new_dir)
	for r in recs:
		var p := str((r as Dictionary).get("path", "")) if r is Dictionary else ""
		if _is_report(p) and FileAccess.file_exists(p):
			var to := new_dir.path_join(p.get_file())
			_move(p, to)
			r["path"] = to
	var f := FileAccess.open(save, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(doc, "", false, true))
		f.close()


## 报表 PNG 的路径：user:// 下、不含 ..、文件名 q<数字>.png（同 RunPersistence.delete_reports 的限制）。
static func _is_report(p: String) -> bool:
	var f := p.get_file()
	if not p.begins_with("user://") or p.contains("..") or not f.begins_with("q") or not f.ends_with(".png"):
		return false
	return f.trim_prefix("q").trim_suffix(".png").is_valid_int()


static func _move(from: String, to: String) -> void:
	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(from), ProjectSettings.globalize_path(to))
	if err != OK:
		push_warning("SlotStore：搬 %s → %s 失败（%s）" % [from, to, error_string(err)])
