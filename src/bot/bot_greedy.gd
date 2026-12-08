class_name BotGreedy
extends BotBase
## 贪心 bot（设计文档 6 节）。
##
## 放牌：Enumerator 枚举本回合 0~2 张牌的全部落点，每个候选得到 {tick, susp_after}。
##   1. 达标优先：若存在候选使 season_profit + tick ≥ 本季目标 且 susp_after < 阈值（≥ 阈值会先判出局），
##      在这些里选 susp_after 最小、再 tick 最大的。
##   2. 否则在硬约束 susp_after ≤ 计划阈值 − greedy_margin（params，默认 10）的候选里选
##      评分 = tick × 本季剩余重算次数（含本次）最大的。
##      计划阈值（审计感知，batch1 起）= 本年剩余季（当前季 → 本年审计季，含两端）里最低的嫌疑阈值，
##      见 plan_threshold()。嫌疑只在通过审计季时清零，普通季攒下的嫌疑会原样带进审计季，
##      而审计季阈值 = 普通阈值 × audit_mul（标准 0.8、严格 0.7；有外部审计师时不打折）。
##      batch1 前这里只看当季阈值，诊断报告 2026-10-16 第 5 节的「审计断崖」主要就是这个短视造成的。
##      达标判断（第 1 条）仍用当季真实阈值：那是「本次重算会不会出局」，与计划无关。
##   3. 若没有候选满足约束：选 susp_after 最小、再 tick 最大的。
##   第 2 条的评分（2026-10-17 收尾）= tick × (剩余重算次数 + 跨季乘数) + 滚存增长：
##   - 跨季乘数 = CARRY_DISCOUNT × 下季重算次数，只在整年保留（长期挂账）且下季仍在本年时 > 0：
##     季末表上的牌下季还在、按本次 tick 估下季产值、打 0.5 折。它对所有候选是同一个乘数，单独看不改变选择，
##     作用是和下面的滚存增长项保持同一量纲（跨季时滚存不再被「本季剩几次」低估）。
##   - 滚存增长 = Enumerator.bonus = 盘面上滚存的 k 之和 × ACCUM_DISCOUNT × 之后的剩余重算次数
##     （本季剩余 − 1，整年保留时再加下季的次数）：滚存每次重算 +k，当前 tick 看不到这部分。
##   平手一律取枚举顺序靠前者（不放 < 单放 < 双放，见 Enumerator），结果完全确定。
##
## 商店：
##   - 三选一：按稀有度 R > U > C 取，同稀有度取靠前的；若提供的牌全是合规牌且已拥有 ≥ 2 张合规牌则不拿。
##   - 宏：按 MACRO_PREF 取第一个本次提供的。
##   - 删牌：拥有「公益捐赠」(charity) 就删一张，否则不删（且须 Run.can_delete）。
##
## 诚实变体（BotHonest）覆盖 _skip_fake / _card_allowed / _delete_pref。

## 宏偏好（靠前优先）
## carry（长期挂账）2026-10-17 从末尾提到 offshore 之后：放在末尾时 3000 局 0 次拿到，跨季流派测不到。
const MACRO_PREF := ["offshore", "carry", "sprint", "windows", "overtime", "condfmt", "mergecell", "autofill",
	"hiderow", "taxadv", "freeze", "round10", "extaudit"]
const DEFAULT_MARGIN := 10.0
## 跨季预期折扣 / 滚存未来增长折扣（见文件头第 2 条）
const CARRY_DISCOUNT := 0.5
const ACCUM_DISCOUNT := 0.5

var enumerator := Enumerator.new()
## 最近一次 decide_turn 的候选数与选中下标（测试 / 调试用）
var last_count: int = 0
var last_choice: int = -1


func bot_name() -> String:
	return "greedy"


func decide_turn(s: RunState) -> Array:
	var rules := Run.rules_for(s)
	var remaining: int = rules.recalcs_per_season - s.recalcs_used
	var next_r := carry_next_recalcs(s, rules)
	enumerator.accum_weight = ACCUM_DISCOUNT * float(maxi(0, remaining - 1) + next_r)
	var n := enumerator.run(s, rules, _skip_fake())
	if n == 0 and _skip_fake():
		n = enumerator.run(s, rules, false)   # 手里只剩假账牌且必须放牌时才会发生
	last_count = n
	last_choice = choose(enumerator, n, s.season_profit, float(Run.quota(s)), rules.susp_threshold,
		float(s.params.get("greedy_margin", DEFAULT_MARGIN)), remaining,
		plan_threshold(s, rules), CARRY_DISCOUNT * float(next_r))
	if last_choice < 0:
		return []
	return enumerator.placements_of(last_choice, s)


## 本年剩余季（当前季到本年审计季，含两端）里最低的嫌疑阈值。按当前已有的宏与本年审计规则编译，
## 不预测以后才拿到的宏（如离岸账户）。当前季就是审计季时等于当季阈值。
static func plan_threshold(s: RunState, rules: RuleSet) -> int:
	var thr: int = rules.susp_threshold
	var k: int = s.season_idx
	while not s.data.is_audit_season(k) and k + 1 < s.data.season_count():
		k += 1
		var rk := RuleCompiler.compile(s.data, s.difficulty, s.macros, k, s.audit_rule, s.params)
		thr = mini(thr, rk.susp_threshold)
	return thr


## 整年保留（长期挂账）且下季仍在本年时，下季的重算次数；否则 0（季末清表，表上的牌带不到下季）。
static func carry_next_recalcs(s: RunState, rules: RuleSet) -> int:
	var k: int = s.season_idx
	if not rules.board_keep_year or s.data.is_audit_season(k) or k + 1 >= s.data.season_count():
		return 0
	return RuleCompiler.compile(s.data, s.difficulty, s.macros, k + 1, s.audit_rule, s.params).recalcs_per_season


## 选择规则（静态，便于在构造数据上测试）。没有候选返回 -1。
## plan_thr：第 2 条约束用的计划阈值（< 0 表示与 threshold 相同）。threshold 只用于第 1 条的出局判断。
## extra_mult：跨季乘数（加在剩余重算次数上）；第 2 条评分另加 e.bonus[i]（滚存增长）。
static func choose(e: Enumerator, n: int, season_profit: float, quota: float, threshold: int,
		margin: float, remaining: int, plan_thr: int = -1, extra_mult: float = 0.0) -> int:
	var ticks: PackedFloat64Array = e.ticks
	var susp: PackedInt32Array = e.susp_after
	# 1. 达标且不出局
	var best := -1
	for i in n:
		if season_profit + ticks[i] >= quota and susp[i] < threshold:
			if best < 0 or susp[i] < susp[best] or (susp[i] == susp[best] and ticks[i] > ticks[best]):
				best = i
	if best >= 0:
		return best
	# 2. 约束内评分最大
	var limit := float(plan_thr if plan_thr >= 0 else threshold) - margin
	var mult := float(maxi(1, remaining)) + extra_mult
	var bonus: PackedFloat64Array = e.bonus
	var best_score := 0.0
	for i in n:
		if float(susp[i]) <= limit:
			var sc := ticks[i] * mult + bonus[i]
			if best < 0 or sc > best_score:
				best = i
				best_score = sc
	if best >= 0:
		return best
	# 3. 没有候选满足约束：嫌疑最小，再 tick 最大
	for i in n:
		if best < 0 or susp[i] < susp[best] or (susp[i] == susp[best] and ticks[i] > ticks[best]):
			best = i
	return best


func decide_shop(s: RunState) -> Dictionary:
	return {"card_index": _pick_card(s), "macro_id": _pick_macro(s), "delete_uid": _pick_delete(s)}


# ---------------- 可覆盖的策略点 ----------------

func _skip_fake() -> bool:
	return false


func _card_allowed(_card: int, _db: CardDB) -> bool:
	return true


## 删牌偏好（牌 id，靠前优先；拥有就删第一张）
func _delete_pref() -> PackedStringArray:
	return PackedStringArray(["charity"])


# ---------------- 商店 ----------------

func _pick_card(s: RunState) -> int:
	var db: CardDB = s.data.cards
	var offered: Array = s.shop.get("cards", [])
	var idx := PackedInt32Array()
	for k in offered.size():
		if _card_allowed(int(offered[k]), db):
			idx.append(k)
	if idx.is_empty():
		return -1
	var all_clean := true
	for k in idx:
		if db.role(int(offered[k])) != CardDB.Role.CLEAN:
			all_clean = false
			break
	if all_clean and owned_count_of_role(s, CardDB.Role.CLEAN) >= 2:
		return -1
	var best := -1
	for k in idx:
		if best < 0 or db.rarity(int(offered[k])) > db.rarity(int(offered[best])):
			best = k
	return best


func _pick_macro(s: RunState) -> String:
	var offered: Array = s.shop.get("macros", [])
	for id in MACRO_PREF:
		if offered.has(id):
			return id
	return ""


func _pick_delete(s: RunState) -> int:
	if not Run.can_delete(s):
		return -1
	for id in _delete_pref():
		var uid := owned_uid_of(s, id)
		if uid >= 0:
			return uid
	return -1
