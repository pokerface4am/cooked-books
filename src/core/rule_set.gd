class_name RuleSet
extends RefCounted
## 规则「扁平字段表」。求值器 / 嫌疑计算 / 季流程只读这里的字段，热路径不调用回调。
## 第 3 天由 RuleCompiler 从「难度 + 已选宏 + 本年审计规则 + params.json」填充；
## 全部默认值 = 无宏、无审计、标准难度、现方案口径（黄金用例 tests/golden/eval.json 的语义）。
## 新增字段只要声明成 var 就会被 duplicate() 自动复制。

## 利润口径
const PROFIT_ALL := 0            ## 全表 20 格求和（现方案）
const PROFIT_LAST_ROW_COL := 1   ## 只算第 4 行 + E 列（E4 只算一次；设计文档 9.2）

## 合规牌减免方式
const CLEAN_GLOBAL := 0          ## 放哪都一样：直接从总嫌疑里减（现方案）
const CLEAN_BY_REF := 1          ## 只抵消它引用的格里那张假账牌的嫌疑（设计文档 10.1）

# ---------------- 求值（Evaluator，每格求值后、钳位前按此顺序应用） ----------------
## 假账牌产值倍率。审计规则「账目核对」= 0.5。
var fake_value_mul: float = 1.0
## 值 ≥ 阈值的格 ×系数（宏「条件格式」：阈值 1000、系数 1.2）。阈值 < 0 表示关。
var post_mul_ge_threshold: float = -1.0
var post_mul_ge_factor: float = 1.2
## 左邻是同角色牌时本格 ×此值（宏「合并单元格」= 2）。1.0 表示关。
var merge_same_role_mul: float = 1.0
## 每格值向上取到此数的倍数（宏「四舍五入」= 100）。0 表示关。
var round_up_to: float = 0.0

# ---------------- 利润（Evaluator.profit） ----------------
## PROFIT_ALL / PROFIT_LAST_ROW_COL。
var profit_scope: int = PROFIT_ALL
## 不计入利润的行（0 起）。审计规则「抽查首行」= 0。-1 表示关。
var profit_exclude_row: int = -1
## 每季最后一次重算的利润倍率（宏「期末冲刺」= 2）。由调用方在最后一次重算时乘，profit() 不读。
var tick_mul_last: float = 1.0

# ---------------- 评级（Evaluator.rating；2026-10-17 规则扩展 A，数值 [假设] 由 bot 调） ----------------
## 本次利润 = Σ产值 × (1 + 评级)。评级 = 合规牌张数 × rating_clean + 填满整行数 × rating_row
## + 「同名牌 ≥ rating_set_min 张」的种数 × rating_set，封顶 rating_cap。全部置 0 = 关闭评级（旧口径）。
var rating_clean: float = 0.10
var rating_row: float = 0.15
var rating_set: float = 0.20
var rating_set_min: int = 3
## 封顶 2026-10-17 收尾 1.0 → 0.8：bot 仿真里 0.8 / 1.0 胜率与流派分布相同（封顶几乎不触发），0.8 只压人类刻意堆评级的上限
var rating_cap: float = 0.8

# ---------------- 嫌疑（Suspicion.gain） ----------------
## 假账牌嫌疑倍率，向上取整（难度「严格」= 1.25）。
var fake_susp_mul: float = 1.0
## 假账嫌疑随产值走：s += floor(min(产值, 5e5) / 此值)（设计文档 10.1 的 500）。0 表示关。
var susp_value_div: float = 0.0
## 该行（0 起）的假账牌嫌疑归零（宏「隐藏行」= 3，即第 4 行；batch1 前是「减半向下取整」）。-1 表示关。
var hide_row: int = -1
## 合规牌减免倍率（宏「税务顾问」= 2）。
var clean_bonus_mul: float = 1.0
## CLEAN_GLOBAL / CLEAN_BY_REF。
var clean_mode: int = CLEAN_GLOBAL
## CLEAN_BY_REF 下不引用任何格的合规牌（如公益捐赠）：true = 全局减免，false = 不减。
var noref_clean_flat: bool = true
## 单张假账牌每次重算嫌疑上限（钳在倍率、隐藏行之后）。
var susp_card_cap: int = 999
## 每次重算额外嫌疑（审计规则「加急审计」= 5）。
var susp_flat_per_recalc: int = 0
## 出局阈值（难度：宽松 130 / 标准 100 / 严格 80；审计季另乘倍率，由 RuleCompiler 算好写进来）。
var susp_threshold: int = 100

# ---------------- 季参数（季流程） ----------------
## 每季重算次数（宏「加班文化」+1；审计规则「时间紧迫」= 3）。
var recalcs_per_season: int = 4
## 每回合抽牌数（宏「多开窗口」= 4）。
var draw_count: int = 3
## 每回合放牌数下限 / 上限（设计文档 9.3：下限 0 或 1 待 bot 定）。
var place_min: int = 0
var place_max: int = 2
## 表格保留到年末（true）还是季末清表（false，现方案；设计文档 9.1）。
var board_keep_year: bool = false
## 季末清表时保留的格（0~19，阅读顺序）（宏「冻结窗格」= [0]，即只留 A1）。空表示关。
## batch1 前是 freeze_row（整行保留），已删除。注意 Packed 数组在 Godot 4 里赋值即共享，duplicate() 单独深拷。
var freeze_cells := PackedInt32Array()
## 每季开始时自动放进 A1 的牌 id（宏「自动填充」= "retail"）。"" 表示关。
var autofill_card_id: String = ""


## 深拷贝：逐个复制脚本变量。标量赋值即复制；Packed 数组赋值是共享引用，要 duplicate()。
func duplicate() -> RuleSet:
	var r := RuleSet.new()
	for p in get_property_list():
		if p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
			var v = get(p["name"])
			if typeof(v) == TYPE_PACKED_INT32_ARRAY:
				v = (v as PackedInt32Array).duplicate()
			r.set(p["name"], v)
	return r
