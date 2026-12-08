class_name OfficeText
extends RefCounted
## 3D 办公室层的文案（data/story/office_text.json）：提示、准星提示、老板台词、交互区 prompt。
## 文件结构：{"_doc": …, "键": {"zh": …, "en": …}, "台词键": [{"zh", "en"}, …]}。
## 读一次缓存在静态变量里（OfficeView._ready 调 load_file）；显示时 text / lines 经 pick 按当前语言取：
## UIStrings.pick(d)（2D 层本地化模块提供，按 UIStrings.lang 取、缺则回退 zh）存在就用它，否则直接取 zh。
## 缺文件 / 坏 JSON / 缺键：push_error（每个键只报一次），并用键名兜底显示，不崩。

const PATH := "res://data/story/office_text.json"

static var _data := {}
static var _reported := {}
static var _pick_fn := Callable()
static var _pick_checked := false


## 读文案文件；失败返回 false（之后 text() 一律返回键名）。
static func load_file(path := PATH) -> bool:
	_data = {}
	_reported = {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("OfficeText：读不到 %s（%s），文案用键名兜底" % [path, error_string(FileAccess.get_open_error())])
		return false
	var v: Variant = JSON.parse_string(f.get_as_text())
	if not (v is Dictionary):
		push_error("OfficeText：%s 不是合法的 JSON 对象，文案用键名兜底" % path)
		return false
	_data = v
	return true


static func loaded() -> bool:
	return not _data.is_empty()


## 单条文案（当前语言）；缺键返回键名。
static func text(key: String) -> String:
	var v: Variant = _data.get(key)
	if v is Dictionary:
		return pick(v)
	if v is String:
		return v
	_report(key)
	return key


## 台词数组（当前语言）；缺键返回 [键名]。
static func lines(key: String) -> PackedStringArray:
	var out := PackedStringArray()
	var v: Variant = _data.get(key)
	if v is Array:
		for item in v:
			out.append(pick(item) if item is Dictionary else str(item))
	if out.is_empty():
		_report(key)
		out.append(key)
	return out


## 台词数组的原始 {zh, en} 条目（不按语言取，给要在切语言时重取的调用方，如老板字幕）；缺键返回 [{zh: 键名, en: 键名}]。
## Raw {zh, en} entries of a line array; missing key -> one entry holding the key name.
static func raw_lines(key: String) -> Array:
	var out: Array = []
	var v: Variant = _data.get(key)
	if v is Array:
		for item in v:
			out.append(item if item is Dictionary else {"zh": str(item), "en": str(item)})
	if out.is_empty():
		_report(key)
		out.append({"zh": key, "en": key})
	return out


## {zh, en} 按当前语言取：有 UIStrings.pick 就交给它，否则取 zh（再缺取 en）。
static func pick(d: Dictionary) -> String:
	var fn := _ui_pick()
	if fn.is_valid():
		return str(fn.call(d))
	return str(d.get("zh", d.get("en", "")))


## UIStrings.pick 存在（2D 本地化模块已合入）时返回它的 Callable，否则无效 Callable。只查一次。
static func _ui_pick() -> Callable:
	if not _pick_checked:
		_pick_checked = true
		var s: Script = load("res://src/ui/strings.gd") as Script
		if s != null:
			for m in s.get_script_method_list():
				if m["name"] == "pick":
					_pick_fn = Callable(s, "pick")
					break
	return _pick_fn


static func _report(key: String) -> void:
	if _reported.has(key):
		return
	_reported[key] = true
	push_error("OfficeText：文案缺键 " + key)
