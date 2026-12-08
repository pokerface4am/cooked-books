extends SceneTree
## 生成致谢 / 许可证清单 data/credits.json（M7，无头）：tools\gen_credits.cmd（= godot --headless -s res://tools/gen_credits.gd）
##   tools\gen_credits.cmd            扫描并写 data/credits.json；有任何错误时**不写文件**、退出码 1
##   tools\gen_credits.cmd --check    只比较：扫描结果与现有 data/credits.json 不一致（或有错误）时退出码 1
## Generates data/credits.json (headless). Any error = nothing written, exit 1. --check only compares.
##
## 扫描范围：res://assets/** 下文件名以 LICENSE 开头（不分大小写，License.txt / LICENSE.md 都算）的文件、
## res://fonts/OFL.txt、res://fonts/LICENSES/*/*。每个文件的全文进条目的 text（OFL / MIT 要求随游戏分发许可证全文，
## 导出只打包 data/*.json，所以全文必须写进 credits.json）。作者 / 许可证 / 网址先从文件里解析，KNOWN 里登记的字段覆盖。
## Scans license files; full texts go into the JSON (OFL / MIT require shipping them; export only packs data/*.json).
##
## 防漏（对抗审查）：
##   - KNOWN 里登记了但文件不见了 → 错误（不会悄悄少一条致谢）；
##   - 扫到没登记的许可证文件 → 照样出条目（名字 = 所在目录名）并警告，解析不出作者或许可证 → 错误；
##   - assets/ 下有素材文件、但本目录及上级（到 assets/ 为止）都没有许可证文件的目录 → 错误（新加素材忘了登记许可证）；
##   - STATIC 条目（自制模型等）的 requires 文件缺失 → 错误。
## Safeguards: missing registered files, unparseable new licenses and asset folders without a license are errors.
##
## 条目：{id, name, author, license, url, files_hint, text}；name / author / license 可以是 {zh, en}（界面用 UIStrings.pick）。

const OUT := "res://data/credits.json"
const ASSETS := "res://assets"
const FONT_DIR := "res://fonts"
const FONT_OFL := "res://fonts/OFL.txt"
const FONT_LICENSES := "res://fonts/LICENSES"
## 不算「素材文件」的扩展名 / 文件名前缀（导入元数据、说明文档、许可证本身）。
const NON_ASSET_EXT := ["import", "uid", "md", "txt"]

## 已登记的许可证文件 → 覆盖字段（文件里读不出、或读出来不适合显示的）。顺序即清单顺序。
const KNOWN := {
	"res://assets/3d/furniture/License.txt": {"id": "kenney_furniture", "name": "Furniture Kit 2.0",
		"url": "https://kenney.nl/assets/furniture-kit", "files_hint": "assets/3d/furniture/*.glb"},
	"res://assets/3d/characters/License.txt": {"id": "quaternius_man_in_suit", "name": "Man in Suit (animated, low poly)",
		"url": "https://poly.pizza/m/mQnGoME1ez", "files_hint": "assets/3d/characters/man_in_suit.glb"},
	"res://fonts/OFL.txt": {"id": "fusion_pixel", "name": "Fusion Pixel Font (12px monospaced, zh_hans)",
		"files_hint": "fonts/fusion-pixel-12px-monospaced-zh_hans.ttf"},
	"res://fonts/LICENSES/ark-pixel/OFL.txt": {"id": "ark_pixel", "name": "Ark Pixel Font",
		"files_hint": "fonts/LICENSES/ark-pixel/ (Fusion Pixel source / 字体来源)"},
	"res://fonts/LICENSES/cubic-11/OFL.txt": {"id": "cubic_11", "name": "Cubic 11", "author": "ACh-K (based on M+ FONTS PROJECT / COZ)",
		"url": "https://github.com/ACh-K/Cubic-11", "files_hint": "fonts/LICENSES/cubic-11/ (Fusion Pixel source / 字体来源)"},
	"res://fonts/LICENSES/galmuri/LICENSE.txt": {"id": "galmuri", "name": "Galmuri",
		"url": "https://github.com/quiple/galmuri", "files_hint": "fonts/LICENSES/galmuri/ (Fusion Pixel source / 字体来源)"},
	"res://assets/audio/LICENSE.md": {"id": "synth_audio",
		"name": {"zh": "程序合成的音效、环境音与音乐", "en": "Synthesized sound effects, ambience and music"},
		"author": {"zh": "本项目作者（tools/gen_sfx.gd）", "en": "The developer (tools/gen_sfx.gd)"},
		"license": {"zh": "作者放弃权利，等同 CC0 1.0", "en": "Author waiver, equivalent to CC0 1.0"},
		"files_hint": "assets/audio/"},
}

## 不来自许可证文件的条目（自制内容）。requires = 必须存在的文件（缺了就是错误）。
const STATIC := [
	{"id": "boss_model", "requires": ["res://assets/3d/characters/boss.glb", "res://assets/3d/characters/boss_README.md"],
		"name": {"zh": "老板角色模型（程序化建模）", "en": "Boss character model (procedural)"},
		"author": {"zh": "本项目作者（tools/model_boss.py）", "en": "The developer (tools/model_boss.py)"},
		"license": {"zh": "MIT（见仓库 LICENSE）", "en": "MIT (see LICENSE in the repository)"},
		"url": "https://github.com/pokerface4am/cooked-books", "files_hint": "assets/3d/characters/boss.glb", "text": ""},
	{"id": "own_code", "requires": ["res://src/ui/game_controller.gd", "res://tools/gen_theme_assets.gd"],
		"name": {"zh": "游戏代码、Win95 界面主题（代码生成）与文案", "en": "Game code, Win95 UI theme (code-generated) and text"},
		"author": {"zh": "本项目作者", "en": "The developer"},
		"license": {"zh": "MIT（见仓库 LICENSE）", "en": "MIT (see LICENSE in the repository)"},
		"url": "https://github.com/pokerface4am/cooked-books", "files_hint": "src/, theme/, data/", "text": ""},
]

const KEYS := ["id", "name", "author", "license", "url", "files_hint", "text"]


func _initialize() -> void:
	var check := OS.get_cmdline_user_args().has("--check")
	var errors := []
	var entries := build(errors)
	for e in errors:
		printerr("gen_credits：错误 / error：", e)
	if not errors.is_empty():
		print("gen_credits：有 %d 个错误，未写 %s" % [errors.size(), OUT])
		quit(1)
		return
	var text := to_json(entries)
	if check:
		var same := FileAccess.get_file_as_string(OUT) == text
		print("gen_credits --check：%s（%d 条）" % ["一致" if same else "不一致，请重跑 tools\\gen_credits.cmd", entries.size()])
		quit(0 if same else 1)
		return
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	if f == null:
		printerr("gen_credits：写入失败 ", OUT, " ", error_string(FileAccess.get_open_error()))
		quit(1)
		return
	f.store_string(text)
	f.close()
	print("gen_credits：写入 %s（%d 条）" % [OUT, entries.size()])
	quit(0)


## 扫描并组装全部条目；errors 收集错误（非空 = 清单不完整，调用方不应写盘）。Build all entries; errors collects problems.
static func build(errors: Array) -> Array:
	var found := scan_license_files()
	var out := []
	for path in KNOWN:
		if not found.has(path):
			errors.append("登记的许可证文件不存在 / registered license file missing: " + path)
			continue
		out.append(_file_entry(path, KNOWN[path], errors))
	for path in found:
		if not KNOWN.has(path):
			push_warning("gen_credits：未登记的许可证文件 %s，按目录名出条目，请在 KNOWN 里补显示名" % path)
			out.append(_file_entry(path, {"id": path.get_base_dir().get_file(), "name": path.get_base_dir().get_file(),
				"files_hint": path.get_base_dir().trim_prefix("res://") + "/"}, errors))
	_check_asset_dirs(ASSETS, false, errors)
	if not FileAccess.file_exists(FONT_OFL) and _has_assets(FONT_DIR):
		errors.append("fonts/ 下有字体但没有 OFL.txt / fonts without OFL.txt")
	for e in STATIC:
		for req in e["requires"]:
			if not FileAccess.file_exists(req):
				errors.append("%s 需要的文件不存在 / required file missing: %s" % [e["id"], req])
		out.append(_pick_keys(e))
	out.append_array(_godot_entries())
	return out


## 稳定的 JSON 文本（键排序、两格缩进、末尾换行）。Stable JSON text.
static func to_json(entries: Array) -> String:
	return JSON.stringify(entries, "  ", true) + "\n"


## 扫到的许可证文件路径（res://），按路径排序。License files found, sorted.
static func scan_license_files() -> PackedStringArray:
	var out := PackedStringArray()
	_walk(ASSETS, out)
	if FileAccess.file_exists(FONT_OFL):
		out.append(FONT_OFL)
	for d in DirAccess.get_directories_at(FONT_LICENSES):
		for f in DirAccess.get_files_at(FONT_LICENSES.path_join(d)):
			out.append(FONT_LICENSES.path_join(d).path_join(f))
	out.sort()
	return out


static func _walk(dir: String, out: PackedStringArray) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.to_lower().begins_with("license") and not f.ends_with(".import"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_walk(dir.path_join(d), out)


## 一个许可证文件 → 条目：先解析全文，再用 meta 覆盖；作者或许可证仍为空 → 错误。
static func _file_entry(path: String, meta: Dictionary, errors: Array) -> Dictionary:
	var text := FileAccess.get_file_as_string(path).replace("\r\n", "\n").strip_edges() + "\n"
	var e := {"id": "", "name": "", "author": parse_author(text), "license": parse_license(text),
		"url": parse_url(text), "files_hint": "", "text": text}
	for k in meta:
		e[k] = meta[k]
	for k in ["name", "author", "license"]:
		if _empty(e[k]):
			errors.append("%s：读不出 %s / cannot parse %s" % [path, k, k])
	return e


## 作者：Created by X / Created/distributed by X / Copyright (c) 年份, X —— 取第一处。Author from common header lines.
static func parse_author(text: String) -> String:
	var pats := ["Created(?:/distributed)? by ([^()\\n]+?)\\s*(?:\\(|\\n)",
		"Copyright\\s*\\([cC]\\)\\s*[0-9][0-9\\s,\\-–]*,?\\s*([^()\\n]+?)\\s*(?:\\(|\\n)"]
	for p in pats:
		var m := RegEx.create_from_string(p).search(text)
		if m != null:
			return m.get_string(1).strip_edges().trim_suffix(".")
	return ""


## 许可证：认 OFL 与 CC0 两种（本项目只用到这两种）；都不是返回 ""（→ 错误，人工登记）。
static func parse_license(text: String) -> String:
	if text.contains("Open Font License"):
		return "SIL Open Font License 1.1"
	if text.contains("CC0") or text.contains("Creative Commons Zero"):
		return "CC0 1.0 Universal"
	return ""


## 网址：文件前 6 行里第一个 http(s) 链接（字体说明头的项目主页）。First http(s) link in the header lines.
static func parse_url(text: String) -> String:
	var head := "\n".join(text.split("\n").slice(0, 6))
	var m := RegEx.create_from_string("https?://[^\\s)]+").search(head)
	return m.get_string() if m != null else ""


## 有素材文件的目录必须在本目录或上级（到 assets/ 为止）有许可证文件。covered = 上级已有。
static func _check_asset_dirs(dir: String, covered: bool, errors: Array) -> void:
	var here := covered
	for f in DirAccess.get_files_at(dir):
		if f.to_lower().begins_with("license") and not f.ends_with(".import"):
			here = true
	if not here and _has_assets(dir):
		errors.append("素材目录没有许可证文件 / asset folder without a license file: " + dir)
	for d in DirAccess.get_directories_at(dir):
		_check_asset_dirs(dir.path_join(d), here, errors)


static func _has_assets(dir: String) -> bool:
	for f in DirAccess.get_files_at(dir):
		if not NON_ASSET_EXT.has(f.get_extension().to_lower()):
			return true
	return false


## 引擎两条：Godot 本体（MIT 全文）+ 引擎内含的第三方组件（清单 + 各许可证全文）。都取自运行中的引擎。
static func _godot_entries() -> Array:
	var info := Engine.get_copyright_info()
	var core: Dictionary = info[0] if not info.is_empty() else {}
	var authors := PackedStringArray()
	for part in core.get("parts", []):
		for c in part.get("copyright", []):
			authors.append(String(c))
	var godot := {"id": "godot", "name": "Godot Engine " + String(Engine.get_version_info()["string"]),
		"author": "; ".join(authors), "license": "MIT (Expat)", "url": "https://godotengine.org/license",
		"files_hint": {"zh": "引擎本体（随可执行文件分发）", "en": "The engine (ships with the executable)"},
		"text": Engine.get_license_text().strip_edges() + "\n"}
	return [godot, _third_party(info.slice(1))]


static func _third_party(components: Array) -> Dictionary:
	var lines := PackedStringArray()
	var ids := PackedStringArray()
	for comp in components:
		for part in comp.get("parts", []):
			var lic := String(part.get("license", ""))
			lines.append("%s — %s — %s" % [comp.get("name", ""), "; ".join(part.get("copyright", [])), lic])
			for id in lic.replace("(", " ").replace(")", " ").replace(" or ", " ").replace(" and ", " ").split(" ", false):
				if not ids.has(id):
					ids.append(id)
	ids.sort()
	var texts := PackedStringArray()
	var lic_info := Engine.get_license_info()
	for id in lic_info:
		texts.append("==== %s ====\n%s" % [id, String(lic_info[id]).strip_edges()])
	return {"id": "godot_third_party",
		"name": {"zh": "Godot 引擎内含的第三方组件", "en": "Third-party components in Godot Engine"},
		"author": {"zh": "各组件作者（见全文）", "en": "Their respective authors (see full text)"},
		"license": ", ".join(ids), "url": "https://godotengine.org/license",
		"files_hint": {"zh": "引擎本体（随可执行文件分发）", "en": "The engine (ships with the executable)"},
		"text": "\n".join(lines) + "\n\n" + "\n\n".join(texts) + "\n"}


static func _pick_keys(e: Dictionary) -> Dictionary:
	var out := {}
	for k in KEYS:
		out[k] = e.get(k, "")
	return out


static func _empty(v: Variant) -> bool:
	if v is Dictionary:
		return String(v.get("zh", "")) == "" and String(v.get("en", "")) == ""
	return String(v).strip_edges() == ""
