class_name PlaytestLog
extends RefCounted
## 试玩日志：追加写 CSV（默认 user://playtest.csv），给第 2 周末止损门「每季平均思考 ≤ 3 分钟」用。
## 表头 ts,seed,event,season,turn,think_ms,extra；event ∈ run_start / turn_recalc / season_pass / shop / run_end / restart。
## shop 的 extra：card=领的商店牌下标（-1 跳过）;macro=宏 id（空 = 跳过）;deleted=删的 uid（-1 跳过）。
## think_ms：从本回合可操作到按回车的毫秒（非 turn_recalc 事件为 0 或空）。
## 写失败只 push_warning（每个实例只警告一次），不影响游戏。

const HEADER := "ts,seed,event,season,turn,think_ms,extra"
const DEFAULT_PATH := "user://playtest.csv"

var path: String
var enabled := true
var _warned := false


func _init(p_path: String = DEFAULT_PATH) -> void:
	path = p_path


func write(seed: int, event: String, season: int, turn: int, think_ms: int = 0, extra: String = "") -> void:
	if not enabled or path == "":
		return
	var line := ",".join(PackedStringArray([
		Time.get_datetime_string_from_system(false, false), str(seed), event, str(season), str(turn),
		str(think_ms), _csv(extra)]))
	var f: FileAccess
	if FileAccess.file_exists(path):
		f = FileAccess.open(path, FileAccess.READ_WRITE)
		if f != null:
			f.seek_end()
	else:
		f = FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_line(HEADER)
	if f == null:
		if not _warned:
			push_warning("PlaytestLog：无法写 %s（%s），本局不记日志" % [path, error_string(FileAccess.get_open_error())])
			_warned = true
		return
	f.store_line(line)
	f.close()


## CSV 字段转义：含逗号 / 引号 / 换行时加引号，内部引号双写。
static func _csv(s: String) -> String:
	if s.contains(",") or s.contains("\"") or s.contains("\n"):
		return "\"" + s.replace("\"", "\"\"") + "\""
	return s
