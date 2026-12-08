class_name StoryFragments
extends RefCounted
## 剧情碎片表（M6，data/story/fragments.json）：档案面板「碎片」页读它。
## Story fragments (M6): read by the Archive panel's Fragments page.
## 文件结构：顶层数组 [{id, unlock: 成就 id, title: {zh, en}, body: {zh, en}}, ...]，按数组顺序显示。
## File: a top-level array of {id, unlock: achievement id, title: {zh, en}, body: {zh, en}}, shown in order.
## 达成 unlock 那条成就后可读。坏条目（缺字段 / id 重复 / unlock 不是已知成就）跳过并记进 errors，不影响其它条目。
## Readable once the unlock achievement is earned. Bad entries are skipped and reported; the rest still load.

const PATH := "res://data/story/fragments.json"


## 读文件。返回 {items: Array[Dictionary], errors: PackedStringArray}；文件不存在 = 空表、无错误。
## Read the file -> {items, errors}; a missing file is an empty list without errors.
static func load_file(achievement_ids: PackedStringArray, path: String = PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"items": [], "errors": PackedStringArray()}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"items": [], "errors": PackedStringArray(["打不开 " + path])}
	var text := f.get_as_text()
	f.close()
	return parse(text, achievement_ids)


## 解析 JSON 文本（纯函数，单测直接喂字符串）。Parse JSON text (pure; unit tests feed strings).
static func parse(text: String, achievement_ids: PackedStringArray) -> Dictionary:
	var items: Array = []
	var errors := PackedStringArray()
	var root: Variant = JSON.parse_string(text)
	if not (root is Array):
		errors.append("fragments.json：根节点须是数组")
		return {"items": items, "errors": errors}
	var seen := {}
	for i in (root as Array).size():
		var e: Variant = root[i]
		var why := _check(e, achievement_ids, seen)
		if why != "":
			errors.append("fragments.json[%d]：%s" % [i, why])
			continue
		seen[e["id"]] = true
		items.append({"id": e["id"], "unlock": e["unlock"], "title": _text(e["title"]), "body": _text(e["body"])})
	return {"items": items, "errors": errors}


## 已解锁（成就达成）？Is the fragment unlocked by the given achieved ids?
static func is_open(item: Dictionary, achieved: PackedStringArray) -> bool:
	return achieved.has(String(item["unlock"]))


static func _check(e: Variant, achievement_ids: PackedStringArray, seen: Dictionary) -> String:
	if not (e is Dictionary):
		return "不是对象"
	var d: Dictionary = e
	if not (d.get("id") is String) or d["id"] == "":
		return "缺少 id"
	if seen.has(d["id"]):
		return "id 重复 " + d["id"]
	if not (d.get("unlock") is String) or not achievement_ids.has(d["unlock"]):
		return "unlock 不是已知成就：%s" % str(d.get("unlock"))
	for k in ["title", "body"]:
		var v: Variant = d.get(k)
		if not (v is Dictionary) or not (v.get("zh") is String) or v["zh"] == "":
			return "%s 须是 {zh, en}（至少有 zh）" % k
	return ""


## {zh, en}：en 缺 / 不是字符串时回退 zh（显示时用 UIStrings.pick）。
static func _text(v: Dictionary) -> Dictionary:
	var en: Variant = v.get("en")
	return {"zh": v["zh"], "en": en if en is String and en != "" else v["zh"]}
