extends RefCounted
## 像素字体覆盖检查（M4a 英文本地化）：fusion-pixel 12px 必须含全部可打印 ASCII（32~126），
## 以及中英两种界面里用到的每个字符（UIStrings 两张表、*_help.json、牌 / 宏 / 审计 / 季名 / 表头）。
## 缺字时 Godot 会退回系统字体或画豆腐块，像素风就破了，所以在单测里拦住。

const FONT_PATH := "res://fonts/fusion-pixel-12px-monospaced-zh_hans.ttf"


func test_ascii_printable(t) -> void:
	var f := load(FONT_PATH) as FontFile
	t.ok(f != null, "加载字体 " + FONT_PATH)
	if f == null:
		t.done()
		return
	var missing := PackedStringArray()
	for c in range(32, 127):
		if not f.has_char(c):
			missing.append("U+%04X" % c)
	t.eq(missing.size(), 0, "ASCII 32~126 全有，缺：" + ", ".join(missing))
	t.done()


func test_english_text_chars(t) -> void:
	_check_lang(t, "en", PackedStringArray(UIStrings.T_EN.values()))
	t.done()


func test_chinese_text_chars(t) -> void:
	_check_lang(t, "zh", PackedStringArray(UIStrings.T_ZH.values()))
	t.done()


func _check_lang(t, lang: String, table: PackedStringArray) -> void:
	var f := load(FONT_PATH) as FontFile
	if f == null:
		t.ok(false, "加载字体")
		return
	var texts := table
	texts.append_array(_data_texts(lang))
	var missing := {}
	for s in texts:
		for k in s.length():
			var c := s.unicode_at(k)
			if c >= 32 and not f.has_char(c):
				missing["U+%04X「%s」" % [c, String.chr(c)]] = true
	t.eq(missing.size(), 0, "%s 文案的字符字体里都有，缺：%s" % [lang, ", ".join(PackedStringArray(missing.keys()))])


## 数据文件里该语言的文案：help 三件、牌名、宏 / 审计名与说明、季名、表头、标题栏文件名、坐标轴说明。
static func _data_texts(lang: String) -> PackedStringArray:
	var out := PackedStringArray()
	var h := UIHelp.load_dir(UIHelp.DEFAULT_DIR)
	for m in [h.cards_by_lang, h.macros_by_lang, h.audits_by_lang]:
		out.append_array(PackedStringArray((m[lang] as Dictionary).values()))
	out.append_array(h.col_names_by_lang.get(lang, PackedStringArray()))
	out.append_array(h.row_names_by_lang.get(lang, PackedStringArray()))
	out.append(String(h.sheet_titles.get(lang, "")))
	out.append(String(h.axis_helps.get(lang, "")))
	var d := GameData.new()
	if d.load_dir():
		for i in d.cards.count():
			out.append(d.cards.name(i, lang))
			out.append(FormulaText.render(d.cards, i, lang))
		for id in d.macro_ids:
			out.append(d.macro_name(id, lang))
			out.append(d.macro_desc(id, lang))
		for id in d.audit_ids:
			out.append(d.audit_name(id, lang))
			out.append(d.audit_desc(id, lang))
		for k in d.season_count():
			out.append(d.season_name(k, lang))
	return out
