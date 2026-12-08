class_name Params
extends RefCounted
## 灰盒参数（data/params.json）：设计文档第 9 节开放问题 + 10.1 结构改动的开关，供 bot 对照跑。
## load_file() 总是返回「默认值 + 文件里合法的覆盖」的完整 Dictionary；
## 非法值 / 未知键 / 文件问题：调用方传了 errors（PackedStringArray）就追加进去，没传就 push_error；
## 对应键保持默认值（不会因一个错字整体失败，但错误一定可见）。
##
## 键                取值                          默认       写进 RuleSet
## board_keep       "season" | "year"             "season"   board_keep_year
## profit_scope     "all" | "last_row_col"        "all"      profit_scope
## place_min        整数 0~2                       0          place_min
## clean_mode       "global" | "by_ref"           "global"   clean_mode
## noref_clean      "flat" | "none"               "flat"     noref_clean_flat
## susp_value_div   数字 ≥ 0（0 = 关）             0          susp_value_div
## greedy_margin    数字 ≥ 0                       10         （bot 用，不进 RuleSet）
## quota_bonus      数字 0~1                       0          董事会目标 ×(1 + quota_bonus)（生涯加码：Run.quota →
##                                                            RuleCompiler.quota_for）。可选键（OPTIONAL）：等于默认值时
##                                                            不出现在结果里，所以 bot / 仿真 / 旧存档的 params 逐位不变。
##                  Career target bonus. Optional key: omitted from the result at its default, so params of bots,
##                  sims and old saves stay bit-identical.

const DEFAULT_PATH := "res://data/params.json"

const DEFAULTS := {
	"board_keep": "season",
	"profit_scope": "all",
	"place_min": 0,
	"clean_mode": "global",
	"noref_clean": "flat",
	"susp_value_div": 0.0,
	"greedy_margin": 10.0,
}

## 可选键：认、校验，但等于默认值时不写进结果（见上表 quota_bonus）。Optional keys, omitted at their default.
const OPTIONAL := {"quota_bonus": 0.0}

const QUOTA_BONUS_MAX := 1.0

const _ENUMS := {
	"board_keep": ["season", "year"],
	"profit_scope": ["all", "last_row_col"],
	"clean_mode": ["global", "by_ref"],
	"noref_clean": ["flat", "none"],
}


static func defaults() -> Dictionary:
	return DEFAULTS.duplicate()


## 认识的键（DEFAULTS 或 OPTIONAL）。Known key (DEFAULTS or OPTIONAL).
static func known(key: Variant) -> bool:
	return DEFAULTS.has(key) or OPTIONAL.has(key)


## 读文件。errors：null 或 PackedStringArray（按引用传递，错误追加进去）。
static func load_file(path: String = DEFAULT_PATH, errors = null) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		_err(errors, "Params：无法打开 %s，全部用默认值" % path)
		return defaults()
	var text := f.get_as_text()
	f.close()
	return parse_text(text, errors)


static func parse_text(text: String, errors = null) -> Dictionary:
	var out := defaults()
	var json := JSON.new()
	if json.parse(text) != OK:
		_err(errors, "Params：JSON 解析失败，第 %d 行：%s；全部用默认值" % [json.get_error_line(), json.get_error_message()])
		return out
	if typeof(json.data) != TYPE_DICTIONARY:
		_err(errors, "Params：根节点必须是对象；全部用默认值")
		return out
	var src: Dictionary = json.data
	for key in src:
		if not known(key):
			_err(errors, "Params：未知参数 %s（忽略）" % str(key))
			continue
		var v = src[key]
		if _ENUMS.has(key):
			if typeof(v) == TYPE_STRING and (_ENUMS[key] as Array).has(v):
				out[key] = v
			else:
				_err(errors, "Params：%s 必须是 %s 之一，实际 %s；用默认值" % [key, str(_ENUMS[key]), str(v)])
		elif key == "place_min":
			if _is_num(v) and float(v) == floorf(float(v)) and float(v) >= 0.0 and float(v) <= 2.0:
				out[key] = int(v)
			else:
				_err(errors, "Params：place_min 必须是 0~2 的整数，实际 %s；用默认值" % str(v))
		elif key == "quota_bonus":
			if _is_num(v) and float(v) >= 0.0 and float(v) <= QUOTA_BONUS_MAX:
				out[key] = float(v)
			else:
				_err(errors, "Params：quota_bonus 必须是 0~1 的数字，实际 %s；用默认值" % str(v))
		else:
			if _is_num(v) and float(v) >= 0.0:
				out[key] = float(v)
			else:
				_err(errors, "Params：%s 必须是 ≥ 0 的数字，实际 %s；用默认值" % [key, str(v)])
	for key in OPTIONAL:
		if out.has(key) and out[key] == OPTIONAL[key]:
			out.erase(key)
	return out


## 把参数写进 RuleSet 对应字段（就地修改 rules）。params 缺的键按默认值。
static func apply_to(rules: RuleSet, params: Dictionary) -> void:
	var p := defaults()
	p.merge(params, true)
	rules.board_keep_year = p["board_keep"] == "year"
	rules.profit_scope = RuleSet.PROFIT_LAST_ROW_COL if p["profit_scope"] == "last_row_col" else RuleSet.PROFIT_ALL
	rules.place_min = int(p["place_min"])
	rules.clean_mode = RuleSet.CLEAN_BY_REF if p["clean_mode"] == "by_ref" else RuleSet.CLEAN_GLOBAL
	rules.noref_clean_flat = p["noref_clean"] != "none"
	rules.susp_value_div = float(p["susp_value_div"])


static func _is_num(v) -> bool:
	return typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT


static func _err(errors, msg: String) -> void:
	if errors is PackedStringArray:
		errors.append(msg)
	else:
		push_error(msg)
