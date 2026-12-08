class_name UIStrings
extends RefCounted
## 界面字符串（中 / 英两张表，M4a）。中文表在 strings_zh.gd（UIStringsZH.T），英文表在 strings_en.gd（UIStringsEN.T）；
## 查表 / 切语言 / 格式化在这里。UI strings: zh table in strings_zh.gd, en in strings_en.gd; lookup lives here.
## 带参数的串用 % 格式化：UIStrings.t("top_recalcs", [2, 4])；字面 % 写 %%。
## 当前语言是静态变量 lang（"zh" / "en"），只经 set_lang() 改。GameController.set_language 负责
## 存盘 → set_lang → 重画 → 发 language_changed（静态类不能发信号，信号挂在控制器上）。
## 逻辑层 Run 命令失败时的 error 文本（如「本回合最多放 2 张」）直接显示，不在这里重复（目前只有中文）。
## 数据里的 {zh, en} 字典（3D 层的 office_text.json 等）用 pick() 按当前语言取。

const LANGS := ["zh", "en"]
const T_EN := UIStringsEN.T

## 逻辑层 Run 命令的中文错误里玩家碰得到的几条：[正则, 键]；正则的捕获组按顺序当 %d 参数。
const RUN_ERRORS := [
	["^本回合最多放 ([0-9]+) 张$", "err_place_max"], ["^本回合至少放 ([0-9]+) 张$", "err_place_min"],
	["^只能拿回本回合放的牌$", "err_take_back"], ["^牌库不能少于 ([0-9]+) 张$", "err_deck_min"],
	["^本次商店已经删过牌$", "err_deleted"], ["^不在出牌阶段$", "err_not_play"], ["^不在商店阶段$", "err_not_shop"],
]

## 当前界面语言。
static var lang: String = "zh"
## 英文表缺键时只警告一次（键 → true）。
static var _warned := {}
static var _err_res: Array = []   ## RUN_ERRORS 编译好的 [RegEx, 键]

const T_ZH := UIStringsZH.T


## 取串；args 非空时用 % 格式化。当前语言缺键回退中文（警告一次）；两表都没有时原样返回键名（便于发现漏配）。
static func t(key: String, args: Array = []) -> String:
	var s: String = _raw(key)
	if args.is_empty():
		return s
	return s % args


## 切换语言；只接受 "zh" / "en"，其它值警告并返回 false（lang 不变）。
static func set_lang(l: String) -> bool:
	if not LANGS.has(l):
		push_warning("UIStrings.set_lang：不支持的语言「%s」" % l)
		return false
	lang = l
	return true


## {"zh": "...", "en": "..."} 按当前语言取；缺当前语言（或不是字符串 / 空串）回退 zh，再缺返回 ""。
## 3D 层（office_text.json）等数据文案用这个，签名固定。
static func pick(d: Dictionary) -> String:
	var v: Variant = d.get(lang)
	if v is String and v != "":
		return v
	var z: Variant = d.get("zh")
	return z if z is String else ""


## 逻辑层 Run 的错误文本（中文）→ 当前语言；认不出的原样返回（逻辑层的内部错误只给开发者看）。
## 控制器的 toast() 统一过一遍，已经是界面文案的串不会被误伤（正则整句匹配）。
static func run_error(msg: String) -> String:
	if lang == "zh":
		return msg
	if _err_res.is_empty():
		for e in RUN_ERRORS:
			var re := RegEx.new()
			re.compile(e[0])
			_err_res.append([re, e[1]])
	for e in _err_res:
		var m: RegExMatch = (e[0] as RegEx).search(msg)
		if m != null:
			var args: Array = []
			for g in range(1, m.get_group_count() + 1):
				args.append(int(m.get_string(g)))
			return t(e[1], args)
	return msg


## 当前语言的表里有没有这个键（回退前）。
static func has_key(key: String) -> bool:
	return _table().has(key)


## 只建一次的控件（按钮、标题、小节头）：设文本并记下键（meta "text_key"），切语言时 retext_tree 按键重设。
## 有 placeholder_text 的控件（LineEdit）用 placeholder = true，记在 meta "placeholder_key"。
static func keyed(c: Control, key: String, placeholder: bool = false) -> Control:
	c.set_meta("placeholder_key" if placeholder else "text_key", key)
	if placeholder:
		c.set("placeholder_text", t(key))
	else:
		c.set("text", t(key))
	return c


## 把 root 子树里所有 keyed() 过的控件按当前语言重设文本。
static func retext_tree(root: Node) -> void:
	if root.has_meta("text_key"):
		root.set("text", t(String(root.get_meta("text_key"))))
	if root.has_meta("placeholder_key"):
		root.set("placeholder_text", t(String(root.get_meta("placeholder_key"))))
	for c in root.get_children():
		retext_tree(c)


## 角色名（CardDB.Role 枚举值）。
static func role_name(role: int) -> String:
	return t("role_%d" % role)


## 难度显示名（loose → 宽松 / Loose）；没配的难度显示 id 本身。
static func difficulty_name(id: String) -> String:
	var key := "diff_" + id
	return t(key) if T_ZH.has(key) else id


## 格名：0 → "A1"，19 → "E4"。
static func cell_name(cell: int) -> String:
	@warning_ignore("integer_division")
	var r: int = cell / 5
	var c: int = cell % 5
	return "ABCDE"[c] + str(r + 1)


## 嫌疑角标文本：+6 / -6（ASCII 减号：像素字体没有 U+2212）；0 返回 ""。
static func susp_badge(v: int) -> String:
	if v > 0:
		return t("susp_badge_pos", [v])
	if v < 0:
		return t("susp_badge_neg", [-v])
	return ""


static func _table() -> Dictionary:
	return T_EN if lang == "en" else T_ZH


static func _raw(key: String) -> String:
	return resolve(key, lang, T_ZH, T_EN)


## 查表规则（纯函数，测试可传自造的表）：当前语言有就用；非中文缺键回退中文并警告一次；都没有返回键名。
static func resolve(key: String, l: String, zh: Dictionary, en: Dictionary) -> String:
	var tb := en if l == "en" else zh
	if tb.has(key):
		return tb[key]
	if l != "zh" and zh.has(key):
		if not _warned.has(key):
			_warned[key] = true
			push_warning("UIStrings：英文表缺键「%s」，回退中文" % key)
		return zh[key]
	return key
