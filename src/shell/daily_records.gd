class_name DailyRecords
extends RefCounted
## 每日挑战记录（ConfigFile，默认 user://daily.cfg）：全局，不归档案位（每日挑战不占档案位，见设计文档 11.0）。
## Daily challenge records (ConfigFile, user://daily.cfg). Global: dailies do not belong to a career slot.
##   daily/records  {日期: {started, season, won, profit, done}}（见 Daily.status；season = 走到的季下标）
##                  {date: {...}}; season = furthest season index reached.
## M6 时这些记录在 profile.cfg 的 daily 段；档案位迁移时（SlotStore.migrate_legacy）搬到这里。
## Until the slot model these lived in profile.cfg's [daily] section; the legacy migration moves them here.
## 读失败一律空记录；写失败只 push_warning。path = "" 时不读不写。record_* 改完立刻存盘。

const DEFAULT_PATH := "user://daily.cfg"
const SECTION := "daily"
const KEY := "records"

var path: String
var records := {}


func _init(p_path: String = DEFAULT_PATH) -> void:
	path = p_path


## 读；文件不存在 / 损坏都按空记录（损坏时返回 false）。Missing or corrupt file -> empty records.
func load_file() -> bool:
	records = {}
	if path == "" or not FileAccess.file_exists(path):
		return true
	var cf := ConfigFile.new()
	if cf.load(path) != OK:
		push_warning("DailyRecords：读取 %s 失败，按没有记录处理" % path)
		return false
	records = normalize(cf.get_value(SECTION, KEY, {}))
	return true


func save_file() -> bool:
	if path == "":
		return false
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var cf := ConfigFile.new()
	cf.set_value(SECTION, KEY, records)
	var err := cf.save(path)
	if err != OK:
		push_warning("DailyRecords：写入 %s 失败（%s）" % [path, error_string(err)])
		return false
	return true


## 某天的记录副本（没有 = {}）。A copy of one day's record ({} if none).
func get_record(date: String) -> Dictionary:
	var r: Variant = records.get(date, {})
	return (r as Dictionary).duplicate() if r is Dictionary else {}


## 开了这天的每日局（从此这天不能再开）。Started this day's run (the day is now used up).
func record_start(date: String, season: int) -> void:
	records[date] = {"started": true, "season": season, "won": false, "profit": 0.0, "done": false}
	save_file()


## 走到了新的一季：只在季数变大时存盘。Reached a later season; saved only when it grows.
func record_progress(date: String, season: int) -> void:
	var r := get_record(date)
	if r.is_empty() or bool(r["done"]) or season <= int(r["season"]):
		return
	r["season"] = season
	records[date] = r
	save_file()


## 打完（state.phase == END）；已记过完成的不再改。Finished; a day already marked done is never rewritten.
func record_end(date: String, state: RunState) -> void:
	if state == null or state.phase != RunState.Phase.END or bool(get_record(date).get("done", false)):
		return
	var profit := float(state.stats.get("total_profit", 0.0))
	records[date] = {"started": true, "season": state.season_idx, "won": state.won,
		"profit": profit if is_finite(profit) else 0.0, "done": true}
	save_file()


## 键须是日期；值不是字典的按「已打完」处理（宁可多挡一次也不让坏值变成能重开）。
## Keys must be dates; a non-dictionary value counts as finished (junk must not reopen the day).
static func normalize(v: Variant) -> Dictionary:
	var out := {}
	if not (v is Dictionary):
		return out
	for k in v:
		if not Daily.is_date(k):
			continue
		var r: Dictionary = v[k] if v[k] is Dictionary else {"done": true}
		out[k] = {"started": true, "season": Profile.as_count(r.get("season", 0)),
			"won": _as_bool(r.get("won")), "profit": Profile.as_finite(r.get("profit", 0.0)),
			"done": _as_bool(r.get("done"))}
	return out


static func _as_bool(v: Variant) -> bool:
	return v is bool and v
