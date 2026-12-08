extends RefCounted
## FormulaText：卡面公式文本。中文期望值按 data/cards.json 的当前数值写（数值以数据为准），
## 顺序同 data/cards.json；另有一条测试回读设计文档 3.1 节，确认每条期望的「公式形状」
## （数字抹成 #）以 `...` 形式出现在文档里——只核对结构，不核对数值，
## 所以调数值（batch1：批发 80、补贴 150、人头费 ×200、幽灵员工 ×600）不会因文档滞后而失败。

const DOC_PATH := "res://docs/design/cooked-books.md"

const ZH := {
	"retail": "=20",
	"wholesale": "=80",
	"subsidy": "=150",
	"markup": "=左格×2",
	"compound": "=上格×2",
	"diag": "=左上格×3",
	"best2": "=MAX(左格,上格)×2",
	"overtime": "=左格+30",
	"annual": "=上格+60",
	"tip": "=左上格+100",
	"rowsum": "=SUM(本行左侧)",
	"colsum": "=SUM(本列上方)",
	"bestitem": "=MAX(本行左侧)×2",
	"headcount": "=COUNT(本行左侧非空)×200",
	"tier": "=IF(左格>=100, 左格×3, 左格)",
	"fullrow": "=IF(本行左侧无空格, 300, 0)",
	"champ": "=IF(左格非空且左格>=上格, 左格×3, 0)",
	"fullcol": "=IF(本列上方无空格, SUM(本列上方)×2, 0)",
	"merge": "=左格+上格",
	"cross": "=左格×上格÷10",
	"related": "=左格+上格+左上格",
	"inflate": "=150",
	"phantom": "=左格×5",
	"overreport": "=SUM(本行左侧)×3",
	"ghost": "=COUNT(本行左侧非空)×600",
	"selfdeal": "=上格×上格",
	"charity": "=0",
	"auditfee": "=左格×0.5",
	"compliance": "=左格",
	"shredder": "=上格",
}

## 2026-10-17 规则扩展的 6 张新牌（单列只为好找）：与 ZH 一样参与快照与设计文档 3.1 的形状核对。
## The 6 cards of the 2026-10-17 rule extension; checked against the design doc like ZH.
const ZH_NEW := {
	"launder": "=MIN(嫌疑,30)×20",
	"bold": "=左格×(1+4×MIN(嫌疑/阈值,1))",
	"yearend": "=IF(审计季, SUM(本行左侧)×3, SUM(本行左侧))",
	"rollover": "=30×本格重算次数",
	"baddebt": "=-60",
	"losscarry": "=IF(左格<0, ABS(左格)×2.5, 0)",
}

## 英文：每个 op 至少一例（含 k==1 省略、0.5、div 省略、IF_FULL 两种 then）
const EN := {
	"retail": "=20",                                         # CONST
	"markup": "=LEFT×2",                                     # MUL
	"auditfee": "=LEFT×0.5",
	"compliance": "=LEFT",
	"diag": "=UP_LEFT×3",
	"overtime": "=LEFT+30",                                  # ADD
	"rowsum": "=SUM(ROW_LEFT)",                              # SUM
	"overreport": "=SUM(ROW_LEFT)×3",
	"bestitem": "=MAX(ROW_LEFT)×2",                          # MAX
	"headcount": "=COUNTA(ROW_LEFT)×200",                    # COUNT
	"best2": "=MAX(LEFT,UP)×2",                              # MAXN
	"tier": "=IF(LEFT>=100, LEFT×3, LEFT)",                   # IF_GE
	"fullrow": "=IF(NOBLANK(ROW_LEFT), 300, 0)",             # IF_FULL / CONST
	"fullcol": "=IF(NOBLANK(COL_UP), SUM(COL_UP)×2, 0)",     # IF_FULL / SUM
	"champ": "=IF(ISFILLED(LEFT) AND LEFT>=UP, LEFT×3, 0)",   # CHAMP
	"related": "=LEFT+UP+UP_LEFT",                           # LINK_ADD
	"cross": "=LEFT×UP÷10",                                  # LINK_MUL
	"selfdeal": "=UP×UP",
	"launder": "=MIN(SUSP,30)×20",                           # SUSP_MUL
	"bold": "=LEFT×(1+4×MIN(SUSP/LIMIT,1))",                # IF_SUSP（第 3 轮连续版）
	"yearend": "=IF(AUDIT, SUM(ROW_LEFT)×3, SUM(ROW_LEFT))",  # IF_AUDIT
	"rollover": "=30×RECALCS",                               # ACCUM
	"losscarry": "=IF(LEFT<0, ABS(LEFT)×2.5, 0)",             # IF_NEG
}

var db := CardDB.new()


func _init() -> void:
	db.load_file()


func test_zh_snapshot_all_cards(t) -> void:
	t.eq(ZH.size() + ZH_NEW.size(), db.count(), "期望表覆盖全部牌")
	var all := ZH.duplicate()
	all.merge(ZH_NEW)
	for id in all:
		var i := db.index_of(id)
		t.ok(i >= 0, "牌 %s 存在" % id)
		if i >= 0:
			t.eq(FormulaText.render(db, i, "zh"), all[id], "中文 " + id)
	t.done()


func test_zh_expectations_match_design_doc(t) -> void:
	var f := FileAccess.open(DOC_PATH, FileAccess.READ)
	t.ok(f != null, "能打开设计文档")
	if f == null:
		t.done()
		return
	# 卡面用 ASCII「>=」（像素字体没有 U+2265「≥」），设计文档仍写「≥」：比对前统一成 >=
	var doc := _mask_numbers(f.get_as_text().replace("≥", ">="))
	f.close()
	var all := ZH.duplicate()
	all.merge(ZH_NEW)
	for id in all:
		var shape := _mask_numbers(all[id])
		t.ok(doc.contains("`" + shape + "`"), "设计文档 3.1 含公式形状 `%s`（%s：%s）" % [shape, id, all[id]])
	t.done()


## 把数字（含小数）抹成 #：「=COUNT(本行左侧非空)×120」→「=COUNT(本行左侧非空)×#」。
static func _mask_numbers(s: String) -> String:
	var re := RegEx.new()
	re.compile("[0-9]+(\\.[0-9]+)?")
	return re.sub(s, "#", true)


func test_mask_numbers(t) -> void:
	t.eq(_mask_numbers("=IF(左格>=100, 左格×3, 左格)"), "=IF(左格>=#, 左格×#, 左格)", "整数")
	t.eq(_mask_numbers("=左格×0.5"), "=左格×#", "小数整体抹成一个 #")
	t.eq(_mask_numbers("=左格"), "=左格", "无数字不变")
	t.done()


func test_en_each_op(t) -> void:
	var seen := {}
	for id in EN:
		var i := db.index_of(id)
		t.eq(FormulaText.render(db, i, "en"), EN[id], "英文 " + id)
		seen[db.ops[i]] = true
	t.eq(seen.size(), CardDB.Op.size(), "英文用例覆盖全部 %d 个 op" % CardDB.Op.size())
	t.done()


func test_unknown_lang_falls_back_to_zh(t) -> void:
	var i := db.index_of("markup")
	t.eq(FormulaText.render(db, i, "fr"), "=左格×2", "非 en 一律中文（与 CardDB.name 一致）")
	t.done()


func test_num_format(t) -> void:
	t.eq(FormulaText.num(2.0), "2", "整数无小数点")
	t.eq(FormulaText.num(300.0), "300", "300")
	t.eq(FormulaText.num(0.5), "0.5", "0.5 不是 0.50")
	t.eq(FormulaText.num(1.25), "1.25", "1.25")
	t.eq(FormulaText.num(0.0), "0", "0")
	t.done()
