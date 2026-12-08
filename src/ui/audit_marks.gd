class_name AuditMarks
extends RefCounted
## 审计规则在界面上的「可见标记」（纯函数）。起因：试玩者在审计季遇到「抽查首行」，第 1 行照常显示、
## 重算时也逐格亮起，但利润没算进去，以为是 bug。规则只在审计季生效，所以这里的标记也只在审计季出现；
## 非审计季 of() 返回 active = false，所有标记函数都返回空。
## 规则口径一律读逻辑层编译好的 RuleSet（Run.rules_for），这里只决定「怎么显示」：
##   row1  抽查首行：profit_exclude_row 那一行格底斜纹 + 「本季不计入」、行头删除线、重算动画跳过、详情 / 预览注明
##   check 账目核对：假账牌格角标「产值 ×<fake_value_mul>」、详情注明
##   tight 时间紧迫：顶栏剩余重算旁红色「紧迫」
##   rush  加急审计：嫌疑面板「按回车后将到 X」后加「（含加急 +<susp_flat_per_recalc>）」
## 另有两种横幅文案：年初公示（year_banner）与进入审计季（audit_banner）。



## {"active", "rule", "excluded_row", "fake_mul", "rush", "tight"}；非审计季 active = false、其余为关。
static func of(s: RunState) -> Dictionary:
	var m := {"active": false, "rule": "", "excluded_row": -1, "fake_mul": 1.0, "rush": 0, "tight": false}
	if s == null or s.audit_rule == "" or not Run.is_audit(s):
		return m
	var r := Run.rules_for(s)
	m["active"] = true
	m["rule"] = s.audit_rule
	m["excluded_row"] = r.profit_exclude_row
	m["fake_mul"] = r.fake_value_mul
	m["rush"] = r.susp_flat_per_recalc
	m["tight"] = s.audit_rule == "tight"
	return m


## 格 i 在不计入利润的行里（抽查首行）。
static func excluded(m: Dictionary, cell: int) -> bool:
	var row: int = m["excluded_row"]
	return row >= 0 and Evaluator.row_of(cell) == row


## 格 i 是假账牌且本季假账产值打折（账目核对）。
static func halved(m: Dictionary, s: RunState, cell: int) -> bool:
	var card: int = s.board[cell]
	return float(m["fake_mul"]) != 1.0 and card >= 0 and s.data.cards.is_fake[card] != 0


## 格右下角的小字：「本季不计入」/「产值 ×0.5」/ ""。
static func cell_note(m: Dictionary, s: RunState, cell: int) -> String:
	if excluded(m, cell):
		return UIStrings.t("audit_cell_excluded")
	if halved(m, s, cell):
		return UIStrings.t("audit_cell_fake_mul", [_mul_text(float(m["fake_mul"]))])
	return ""


## 悬停格时详情面板顶上那一行（审计季提示）；没有就返回 ""。
static func cell_notice(s: RunState, cell: int) -> String:
	var m := of(s)
	if not m["active"]:
		return ""
	var name := rule_name(s)
	if excluded(m, cell):
		return UIStrings.t("audit_notice_excluded", [name])
	if halved(m, s, cell):
		return UIStrings.t("audit_notice_fake_mul", [name, _mul_text(float(m["fake_mul"]))])
	return ""


## 年初横幅：「本年审计规则：<名字>」。没有规则返回 ""。
static func year_banner(s: RunState) -> String:
	if s == null or s.audit_rule == "":
		return ""
	return UIStrings.t("banner_year_rule", [rule_name(s)])


## 进入审计季的横幅：「审计季 · <名字>：<短说明>」。非审计季返回 ""。
static func audit_banner(s: RunState) -> String:
	if not of(s)["active"]:
		return ""
	return UIStrings.t("banner_audit_rule", [rule_name(s), short_desc(s)])


## 短说明：audits.json 的 desc 去掉开头的「审计季」（英文「Audit season: 」）；时间紧迫按实际重算次数写（宏加的次数照加）。
static func short_desc(s: RunState) -> String:
	if s.audit_rule == "tight":
		return UIStrings.t("audit_short_tight", [Run.recalcs_per_season(s)])
	var d := s.data.audit_desc(s.audit_rule, UIStrings.lang)
	var prefix := UIStrings.t("audit_desc_prefix")   # 「审计季」/「Audit season: 」
	if d.begins_with(prefix):
		d = d.substr(prefix.length())
	return d


static func rule_name(s: RunState) -> String:
	return s.data.audit_name(s.audit_rule, UIStrings.lang)


## 0.5 → "0.5"，2.0 → "2"。
static func _mul_text(v: float) -> String:
	return String.num(v, 2)
