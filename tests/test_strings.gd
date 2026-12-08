extends RefCounted
## 界面字符串中英两表（M4a）：键集合相同、无空串、% 占位符逐个对得上、英文表不含中文、
## pick() / resolve() 的回退规则、set_lang 只收 zh / en；help 三件每条都有英文。
## 每个测试结束都把 UIStrings.lang 复原成 "zh"（同进程里后面的测试默认中文）。

const SPEC := "%[-+ 0#]*[0-9]*(\\.[0-9]+)?[sdifxXoc%]"


func test_same_keys(t) -> void:
	var zh: Dictionary = UIStrings.T_ZH
	var en: Dictionary = UIStrings.T_EN
	var only_zh := PackedStringArray()
	var only_en := PackedStringArray()
	for k in zh:
		if not en.has(k):
			only_zh.append(k)
	for k in en:
		if not zh.has(k):
			only_en.append(k)
	t.eq(only_zh.size(), 0, "英文表缺键：" + ", ".join(only_zh))
	t.eq(only_en.size(), 0, "英文表多出键：" + ", ".join(only_en))
	t.done()


func test_no_empty(t) -> void:
	var bad := PackedStringArray()
	for tb in [UIStrings.T_ZH, UIStrings.T_EN]:
		for k in tb:
			if String(tb[k]).strip_edges() == "" and k != "tip_note_sep" and k != "toast_join":
				bad.append(k)
	t.eq(bad.size(), 0, "空串：" + ", ".join(bad))
	t.done()


## 占位符序列（%d / %s / %%……）两表逐个相同：个数不同或类型不同，切到英文时 % 格式化会报错或串位。
func test_placeholders_match(t) -> void:
	var bad := PackedStringArray()
	for k in UIStrings.T_ZH:
		if not UIStrings.T_EN.has(k):
			continue
		var a := specs(String(UIStrings.T_ZH[k]))
		var b := specs(String(UIStrings.T_EN[k]))
		if a != b:
			bad.append("%s（zh %s / en %s）" % [k, str(a), str(b)])
	t.eq(bad.size(), 0, "占位符不一致：" + "; ".join(bad))
	t.done()


## 英文表里不该有中文（「中文」这个语言名本身除外）。
func test_english_has_no_cjk(t) -> void:
	var bad := PackedStringArray()
	for k in UIStrings.T_EN:
		if k != "settings_lang_zh" and has_cjk(String(UIStrings.T_EN[k])):
			bad.append(k)
	t.eq(bad.size(), 0, "英文表含中文：" + ", ".join(bad))
	t.ok(not String(UIStrings.T_EN["rules_body"]).contains("!"), "英文不用感叹号（抽查 rules_body）")
	t.done()


func test_pick_fallback(t) -> void:
	UIStrings.set_lang("en")
	t.eq(UIStrings.pick({"zh": "中", "en": "E"}), "E", "en 下取 en")
	t.eq(UIStrings.pick({"zh": "中"}), "中", "缺 en 回退 zh")
	t.eq(UIStrings.pick({"zh": "中", "en": ""}), "中", "en 空串回退 zh")
	t.eq(UIStrings.pick({"zh": "中", "en": 3}), "中", "en 不是字符串回退 zh")
	t.eq(UIStrings.pick({}), "", "两种都没有返回空串")
	UIStrings.set_lang("zh")
	t.eq(UIStrings.pick({"zh": "中", "en": "E"}), "中", "zh 下取 zh")
	t.eq(UIStrings.pick({"en": "E"}), "", "zh 下缺 zh 返回空串（不取英文）")
	t.done()


func test_resolve_and_set_lang(t) -> void:
	print("       [预期] 下面 2 条 WARNING（英文表缺键 b、不支持的语言 fr）是本测试故意触发的")
	var zh := {"a": "甲", "b": "乙"}
	var en := {"a": "A"}
	t.eq(UIStrings.resolve("a", "en", zh, en), "A", "英文表有就用")
	t.eq(UIStrings.resolve("b", "en", zh, en), "乙", "英文表缺键回退中文")
	t.eq(UIStrings.resolve("zz", "en", zh, en), "zz", "两表都没有返回键名")
	t.eq(UIStrings.resolve("a", "zh", zh, en), "甲", "中文")
	t.ok(not UIStrings.set_lang("fr"), "set_lang 不收 fr")
	t.eq(UIStrings.lang, "zh", "lang 不变")
	t.ok(UIStrings.set_lang("en"), "set_lang en")
	t.eq(UIStrings.t("btn_rules"), "Rules", "t() 按 lang 取英文")
	t.eq(UIStrings.t("top_recalcs", [3, 4]), "Recalcs 3/4", "英文带参数")
	t.eq(UIStrings.difficulty_name("strict"), "Strict", "难度名英文")
	t.eq(UIStrings.difficulty_name("nightmare"), "nightmare", "没配的难度显示 id")
	t.eq(UIStrings.role_name(CardDB.Role.FAKE), "Cooked", "角色名英文")
	UIStrings.set_lang("zh")
	t.eq(UIStrings.t("btn_rules"), "规则", "切回中文")
	t.done()


## 每个带占位符的键用造出来的参数格式化一遍（两种语言），确认不报错、没有残留占位符。
func test_format_all(t) -> void:
	var bad := PackedStringArray()
	for l in ["zh", "en"]:
		UIStrings.set_lang(l)
		for k in UIStrings.T_ZH:
			var sp := specs(String(UIStrings.T_ZH[k]))
			var args: Array = []
			for c in sp:
				if c != "%":
					args.append(7 if c == "d" else "x")
			if args.is_empty():
				continue
			var out := UIStrings.t(k, args)
			if out.contains("%s") or out.contains("%d"):
				bad.append("%s/%s" % [l, k])
	UIStrings.set_lang("zh")
	t.eq(bad.size(), 0, "格式化后仍有占位符：" + ", ".join(bad))
	t.done()


## 逻辑层 Run 的中文错误：英文下换成英文（带数字参数），认不出的原样；中文下原样。
func test_run_error(t) -> void:
	t.eq(UIStrings.run_error("本回合最多放 2 张"), "本回合最多放 2 张", "中文下原样")
	UIStrings.set_lang("en")
	t.eq(UIStrings.run_error("本回合最多放 2 张"), "You can place at most 2 cards per turn", "最多放 N 张")
	t.eq(UIStrings.run_error("牌库不能少于 5 张"), "Your deck cannot drop below 5 cards", "牌库下限")
	t.eq(UIStrings.run_error("只能拿回本回合放的牌"), "You can only take back cards placed this turn", "拿回")
	t.eq(UIStrings.run_error("格 99 越界"), "格 99 越界", "内部错误原样")
	t.eq(UIStrings.run_error("Moved to A1"), "Moved to A1", "界面文案不误伤")
	UIStrings.set_lang("zh")
	# 键与逻辑层原文一致：zh 表的 err_* 格式化后就是 Run 给的串
	t.eq(UIStrings.t("err_place_max", [2]), "本回合最多放 2 张", "zh 表与 Run 原文一致")
	t.done()


## help 三件：每条都有 zh 与 en，英文 ≤ 72 字符、不含中文。
func test_help_has_english(t) -> void:
	var h := UIHelp.load_dir(UIHelp.DEFAULT_DIR)
	t.eq(h.warnings.size(), 0, "help / company 读取无警告：" + ", ".join(h.warnings))
	for m in [h.cards_by_lang, h.macros_by_lang, h.audits_by_lang]:
		var zh: Dictionary = m["zh"]
		var en: Dictionary = m["en"]
		for id in zh:
			var e := String(en.get(id, ""))
			t.ok(e != "" and e.length() <= 72 and not has_cjk(e), "help「%s」英文：%s" % [id, e])
	UIStrings.set_lang("en")
	t.eq(h.card("retail"), String(h.cards_by_lang["en"]["retail"]), "UIHelp 按当前语言取")
	t.ok(h.sheet_title.ends_with(".ldg") and not has_cjk(h.sheet_title), "英文标题栏文件名：" + h.sheet_title)
	t.ok(not has_cjk(h.col_label(3)) and not has_cjk(h.row_label(1)), "英文表头")
	UIStrings.set_lang("zh")
	t.eq(h.card("retail"), String(h.cards_by_lang["zh"]["retail"]), "切回中文")
	t.done()


## 字符串里的格式说明符（只留类型字母；%% 记成 "%"）。
static func specs(s: String) -> PackedStringArray:
	var re := RegEx.new()
	re.compile(SPEC)
	var out := PackedStringArray()
	for m in re.search_all(s):
		var g := m.get_string()
		out.append(g.substr(g.length() - 1))
	return out


## 含 CJK 统一汉字（U+4E00~U+9FFF）或全角标点（U+3000~U+303F、U+FF00~U+FFEF）。
static func has_cjk(s: String) -> bool:
	for k in s.length():
		var c := s.unicode_at(k)
		if (c >= 0x4E00 and c <= 0x9FFF) or (c >= 0x3000 and c <= 0x303F) or (c >= 0xFF00 and c <= 0xFFEF):
			return true
	return false
