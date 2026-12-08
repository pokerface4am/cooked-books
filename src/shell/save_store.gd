class_name SaveStore
extends RefCounted
## 存档文件：存「当前这一局」，每个上下文一个（档案位 user://slots/<n>/save.json、每日挑战那一局，见 SlotStore）。
## 外壳每步自动写、局终删除。写盘前自动建上级目录。
## One run save per context (a career slot, or the daily run; see SlotStore). Written every step, deleted at run end.
## 文件结构：{"v": 1, "run": <SaveCodec.encode(state)>, "world": {...}}
##   run    牌局状态，编解码与全部校验在 SaveCodec（牌按 id 存、带牌表指纹）；这里不重复检查。
##   world  剧情 / 世界状态：外壳的 daily / flags（flags 留给剧情）+ 3D 房间的 OfficeView.world_state()
##          （clues_seen / evidence / safe_open / safe_fails / safe_fail_season / wall_reports）。
##          读入时只做类型检查并补缺省键（未知键丢掉）；JSON 读回的整数是 float，整数字段按整数值收回。
##          wall_reports 的条目细节由 WallReports.restore 再校验（坏条目丢掉）。
##          daily（M6）：这局是哪天的每日挑战（"YYYY-MM-DD"；"" = 普通局）。不是合法日期的回 ""。
##          daily (M6): which day's daily challenge this run is ("" = a normal run); invalid dates become "".
## 写盘：先写 <path>.<pid>.tmp，写完关闭后 rename 到 path（Godot 4.7.2 在 Windows 上 rename 会覆盖已有文件，
## 实测可用；万一失败再「删旧 + rename」兜底）。临时文件名带进程号：两个进程同时写不会互相截断对方的临时文件，
## 最后完成 rename 的那个赢，文件始终是某一次完整的写入。
## 失败一律 push_warning 并返回 false，不影响游戏；读档失败的原因放在返回值的 error 里，由调用方决定怎么提示。
## path = "" 时整个存档关闭（不读不写，exists 为假）。

const VERSION := 1
const WORLD_DEFAULTS := {"flags": {}, "evidence": [], "clues_seen": [], "wall_reports": [], "daily": "",
	"safe_open": false, "safe_fails": 0, "safe_fail_season": -1}

var path: String


func _init(p_path: String = "") -> void:
	path = p_path


## 新局用的空 world（深拷贝，调用方可以随便改）。
static func empty_world() -> Dictionary:
	return WORLD_DEFAULTS.duplicate(true)


## world 只认 WORLD_DEFAULTS 里的键，类型要与缺省值相同（int 字段也收整数值的 float）；不对的回缺省。
## safe_fails < 0、safe_fail_season < -1 也回缺省。
static func normalize_world(v: Variant) -> Dictionary:
	var out := empty_world()
	if not (v is Dictionary):
		return out
	var d: Dictionary = v
	for k in WORLD_DEFAULTS:
		var x: Variant = d.get(k)
		if WORLD_DEFAULTS[k] is int and x is float and is_finite(x) and x == floorf(x) and absf(x) < 1e9:
			x = int(x)
		if d.has(k) and typeof(x) == typeof(WORLD_DEFAULTS[k]):
			out[k] = x.duplicate(true) if x is Dictionary or x is Array else x
	if not Daily.is_date(out["daily"]):
		out["daily"] = ""
	if int(out["safe_fails"]) < 0:
		out["safe_fails"] = 0
	if int(out["safe_fail_season"]) < -1:
		out["safe_fail_season"] = -1
	return out


func exists() -> bool:
	return path != "" and FileAccess.file_exists(path)


## 本进程的临时文件路径。
func tmp_path() -> String:
	return "%s.%d.tmp" % [path, OS.get_process_id()]


## 写当前这一局；state.data 必须已设置。成功返回 true。
func write(state: RunState, world: Dictionary) -> bool:
	if path == "":
		return false
	if state == null or state.data == null:
		push_warning("SaveStore：没有可存的状态（state 或 state.data 为空）")
		return false
	var doc := {"v": VERSION, "run": SaveCodec.encode(state), "world": normalize_world(world)}
	# 与 SaveCodec.to_json 同样的参数：不排序键、full_precision（SaveCodec 的 float 往返判断就是按它做的）
	var text := JSON.stringify(doc, "", false, true)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := tmp_path()
	if not _write_text(tmp, text):
		_remove(tmp)
		return false
	if _rename(tmp, path):
		return true
	push_warning("SaveStore：无法把 %s 换成新存档" % path)
	_remove(tmp)
	return false


## 读档。返回 {ok: bool, state: RunState 或 null, world: Dictionary, error: String}。
func read(data: GameData) -> Dictionary:
	var out := {"ok": false, "state": null, "world": empty_world(), "error": ""}
	if not exists():
		out["error"] = "没有存档"
		return out
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		out["error"] = "打不开存档文件（%s）" % error_string(FileAccess.get_open_error())
		return out
	var text := f.get_as_text()
	f.close()
	var doc := _parse_doc(text)
	if doc.has("error"):
		out["error"] = doc["error"]
		return out
	var s := SaveCodec.decode(doc["run"], data)
	if s == null:
		out["error"] = SaveCodec.last_error
		return out
	out["ok"] = true
	out["state"] = s
	out["world"] = normalize_world(doc.get("world"))
	return out


## 删存档（连同本进程可能残留的临时文件）。
func clear() -> void:
	if path == "":
		return
	_remove(path)
	_remove(tmp_path())


# ======================== 内部 ========================

## 外层结构检查：根是对象、v == VERSION、run 是对象。出错返回 {"error": 原因}。
static func _parse_doc(text: String) -> Dictionary:
	var j := JSON.new()
	if j.parse(text) != OK:
		return {"error": "存档不是合法的 JSON（第 %d 行：%s）" % [j.get_error_line(), j.get_error_message()]}
	if typeof(j.data) != TYPE_DICTIONARY:
		return {"error": "存档根节点必须是对象"}
	var d: Dictionary = j.data
	var v = d.get("v")
	if not (v is int or v is float) or float(v) != float(VERSION):
		return {"error": "存档版本不支持（%s，当前 %d）" % [str(v), VERSION]}
	if typeof(d.get("run")) != TYPE_DICTIONARY:
		return {"error": "存档缺少牌局数据（run）"}
	return d


static func _write_text(p: String, text: String) -> bool:
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f == null:
		push_warning("SaveStore：无法写 %s（%s）" % [p, error_string(FileAccess.get_open_error())])
		return false
	var ok := f.store_string(text)
	f.close()
	if not ok:
		push_warning("SaveStore：写 %s 没写完（磁盘满？）" % p)
	return ok


## rename 覆盖目标；失败时删掉目标再试一次（中间短暂没有存档文件，可接受）。
static func _rename(from: String, to: String) -> bool:
	var a := ProjectSettings.globalize_path(from)
	var b := ProjectSettings.globalize_path(to)
	if DirAccess.rename_absolute(a, b) == OK:
		return true
	if FileAccess.file_exists(to):
		DirAccess.remove_absolute(b)
	return DirAccess.rename_absolute(a, b) == OK


static func _remove(p: String) -> void:
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
