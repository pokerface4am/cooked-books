class_name EvalEnv
extends RefCounted
## 求值环境（2026-10-17 规则扩展 B / C）：Evaluator.evaluate 的可选参数，给读「表外状态」的 op 用。
##   susp   当前嫌疑（本次重算加嫌疑之前的值）——SUSP_MUL、IF_SUSP 读
##   thr    当季嫌疑阈值——IF_SUSP 读（比例 = 嫌疑 / thr，第 3 轮起连续）
##   audit  当季是否审计季——IF_AUDIT 读
##   ticks  每格「含本次在内的重算次数」，长度 20（或空 = 全 0）——ACCUM 读
## 求值器在循环外把这几个字段读成局部变量，热路径不查字典、不分配。
## 不传（null）时等价于 EvalEnv.new()：嫌疑 0、阈值无穷大、非审计季、次数 0——旧牌表的结果与黄金用例逐位一致。
## Evaluation environment for ops that read off-board state (suspicion, threshold, audit flag, per-cell recalc count).

## 「阈值无穷大」：没有环境时 IF_SUSP 永远走 else 分支
const NO_THRESHOLD := 1e300

var susp: float = 0.0
var thr: float = NO_THRESHOLD
var audit: bool = false
var ticks := PackedInt32Array()


## 一局当前状态下「下一次重算」用的环境：ticks = 已有次数 + 1（空格 0）。
## Run.recalc / 预览 / bot 枚举都用它，所以预览值 == 回车后的真实值。
## Environment for the next recalc of s: ticks = stored count + 1 for occupied cells (0 for empty ones).
static func for_state(s: RunState, rules: RuleSet) -> EvalEnv:
	var e := EvalEnv.new()
	e.susp = float(s.suspicion)
	e.thr = float(rules.susp_threshold)
	e.audit = s.data.is_audit_season(s.season_idx)
	e.ticks = next_ticks(s.board, s.board_ticks)
	return e


## board_ticks 推进一次：有牌的格 +1，空格 0（新数组，不改入参）。
static func next_ticks(board: PackedInt32Array, stored: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(board.size())
	for i in board.size():
		if board[i] >= 0:
			out[i] = (stored[i] if i < stored.size() else 0) + 1
	return out
