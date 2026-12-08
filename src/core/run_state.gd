class_name RunState
extends RefCounted
## 一局的全部可变状态（纯数据）。所有修改都通过 Run 的静态命令进行：命令先 clone() 再改副本，
## 入参永远不变，所以 UI 可以保留旧状态做撤销 / 回放，bot 可以从同一状态分叉试探。
##
## data 是共享的只读静态数据（GameData），clone() 不复制它，hash() 不计入它。
## 牌实例：{uid:int, card:int}，card 是 CardDB 牌索引；uid 在一局内唯一（next_uid 递增分配）。

enum Phase { PLAY, SHOP, END }

const N := 20

var data: GameData = null

var seed: int = 0
var rng_state: int = 0
var difficulty: String = "standard"
## 下一季起生效的难度（暂停菜单的设置里改；"" = 没有待生效的）。Run 在季开始编译 RuleSet 前换上并清空。
## Difficulty that takes effect from the next season ("" = none); Run swaps it in at season start, then clears it.
var pending_difficulty: String = ""
var params: Dictionary = {}
var season_idx: int = 0
var turn: int = 0
var recalcs_used: int = 0
var season_profit: float = 0.0
var suspicion: int = 0
var phase: int = Phase.PLAY
var won: bool = false
## "" | "win" | "suspicion" | "quota" | "hand_over"（把表格交给审计员，Run.end_run）
var end_reason: String = ""

var deck: Array = []
var discard: Array = []
var hand: Array = []

var board := PackedInt32Array()
var board_uid := PackedInt32Array()
## 放置时的 turn；-1 = 上季遗留 / 冻结 / 幻影
var board_turn := PackedInt32Array()
## 1 = 幻影牌（「自动填充」放的，不属于牌库，被覆盖或季末直接消失）
var board_phantom := PackedByteArray()
## 每格当前这张牌已经历的重算次数（牌「滚存」= k × 次数，2026-10-17 规则扩展 C）。放牌 / 覆盖 / 清表归零，
## 季末留在表上的牌（长期挂账 / 冻结窗格）照常累加；拿回本回合的牌时被覆盖的牌连次数一起复原。UI 可显示。
## Recalcs the card in each cell has been through (0 when placed / covered / cleared; kept cards keep counting).
var board_ticks := PackedInt32Array()

var values := PackedFloat64Array()
var has := PackedByteArray()
## 本季是否已重算过（UI：未重算时格值显示「待重算」）
var revealed: bool = false
## 最近一次重算的本次利润（已含「期末冲刺」倍率）
var last_tick: float = 0.0
## 最近一次重算的评级（0 ~ rating_cap；本次利润 = Σ产值 × (1 + 评级)；季初归零）。UI 可显示。
## Rating of the last recalc (tick = sum of cells × (1 + rating); reset at season start).
var last_rating: float = 0.0

var macros := PackedStringArray()
## 本年审计规则 id（年初公示）= audit_rules[本年]
var audit_rule: String = ""
## 各年的审计规则 id（下标 = GameData.year_of；开局一次抽好，传真线索据此提前揭示第 2 年的规则）。
## 旧存档（没有这个字段）读入时只有当年那条或为空，缺的年份到年初再抽（见 Run._draw_rules）。
var audit_rules := PackedStringArray()

## 商店（非商店阶段为空）：
## {cards:[牌索引], card_taken:int(cards 的下标，-1 未选), macros:[宏 id], macro_taken:String,
##  deleted_uid:int(-1 未删), deleted_card:int(-1)}
var shop: Dictionary = {}

## 本回合放的牌（新回合 / 新季清空）：
## {card, cell, covered:bool, uid, src_uid（整年保留模式下原牌 uid，否则 -1）,
##  cov:{uid, card, turn, phantom, discarded:bool}（被覆盖的牌，拿回时复原；未覆盖为 {}）}
var turn_placements: Array = []

## max_susp_ratio：本局每次重算后「嫌疑 / 当季阈值」的最大值（成就 susp_ratio_win 用；出局那次也算）
## arch：按机制归因的累计利润，7 个 float，下标见 Archetype（基础 / 乘数链 / 条件 / 评级 / 嫌疑花费 / 跨季 / 负值），
##   每次重算由 Archetype.split 拆分后累加；七项之和 = total_profit（浮点误差内）。
var stats: Dictionary = {"total_profit": 0.0, "max_cell": 0.0, "fakes_placed": 0, "max_susp_ratio": 0.0,
	"arch": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]}
var next_uid: int = 1
## 解锁池（开局时定，整局不变）：商店可出现的牌 / 宏 id，按数据文件顺序；空 = 全部可用。见 UnlockData。
var card_pool := PackedStringArray()
var macro_pool := PackedStringArray()
## 本局已显示过的剧情事件 id（StoryRunner 写，随局存档；读档继续时恢复，免得同一局重播）。只是表现层的记账，
## 不影响任何 Run 命令，所以不计入 hash()（老板台词是异步显示的，计入的话「存档 hash == 内存 hash」会随时序漂）。
## Story event ids already shown this run (written by StoryRunner, saved with the run). Presentation bookkeeping only:
## no Run command reads it, so hash() leaves it out.
var story_fired := PackedStringArray()
## 道具（2026-10-17 道具系统，见 RunItems）：抽屉里的道具 id（最多 RunItems.DRAWER_CAP 件，按拿到的顺序）。
## Items in the drawer (ids, pick order; at most RunItems.DRAWER_CAP).
var items := PackedStringArray()
## 道具记账（键固定、顺序固定——hash() 对字典键顺序敏感，存档读回按同一顺序新建）：
##   picked_season      本轮已拿过道具的「刷新轮次」（= 刷出它们的那季季号；-1 = 没拿过）
##   suppressed_rule    印章暂存的审计规则 id（"" = 没盖章）；suppressed_season 盖章的季号（-1）
##   reroll_shop        收音机已调台：本季商店可「换一批」一次
##   disabled           本局不刷道具（bot 对照组 / 调试用；每日局默认允许）
## Item bookkeeping; fixed keys in a fixed order (hash() is key-order sensitive).
const ITEM_FLAGS_DEFAULT := {"picked_season": -1, "suppressed_rule": "", "suppressed_season": -1,
	"reroll_shop": false, "disabled": false}
var item_flags: Dictionary = ITEM_FLAGS_DEFAULT.duplicate()


func _init() -> void:
	board.resize(N)
	board.fill(-1)
	board_uid.resize(N)
	board_uid.fill(-1)
	board_turn.resize(N)
	board_turn.fill(-1)
	board_phantom.resize(N)
	board_ticks.resize(N)
	values.resize(N)
	has.resize(N)


## 深拷贝（data 共享）。
func clone() -> RunState:
	var s := RunState.new()
	s.data = data
	s.seed = seed
	s.rng_state = rng_state
	s.difficulty = difficulty
	s.pending_difficulty = pending_difficulty
	s.params = params.duplicate(true)
	s.season_idx = season_idx
	s.turn = turn
	s.recalcs_used = recalcs_used
	s.season_profit = season_profit
	s.suspicion = suspicion
	s.phase = phase
	s.won = won
	s.end_reason = end_reason
	s.deck = deck.duplicate(true)
	s.discard = discard.duplicate(true)
	s.hand = hand.duplicate(true)
	s.board = board.duplicate()
	s.board_uid = board_uid.duplicate()
	s.board_turn = board_turn.duplicate()
	s.board_phantom = board_phantom.duplicate()
	s.board_ticks = board_ticks.duplicate()
	s.values = values.duplicate()
	s.has = has.duplicate()
	s.revealed = revealed
	s.last_tick = last_tick
	s.last_rating = last_rating
	s.macros = macros.duplicate()
	s.audit_rule = audit_rule
	s.audit_rules = audit_rules.duplicate()
	s.shop = shop.duplicate(true)
	s.turn_placements = turn_placements.duplicate(true)
	s.stats = stats.duplicate(true)
	s.next_uid = next_uid
	s.card_pool = card_pool.duplicate()
	s.macro_pool = macro_pool.duplicate()
	s.story_fired = story_fired.duplicate()
	s.items = items.duplicate()
	s.item_flags = item_flags.duplicate(true)
	return s


## 全部可变字段的哈希（确定性测试 / bot 去重用；同一进程内稳定）。
func hash() -> int:
	return [seed, rng_state, difficulty, params, season_idx, turn, recalcs_used, season_profit,
		suspicion, phase, won, end_reason, deck, discard, hand, board, board_uid, board_turn,
		board_phantom, values, has, revealed, last_tick, macros, audit_rule, audit_rules, shop, turn_placements,
		stats, next_uid, card_pool, macro_pool, pending_difficulty, board_ticks, last_rating,
		items, item_flags].hash()


## 新牌实例。
func new_card(card: int) -> Dictionary:
	var c := {"uid": next_uid, "card": card}
	next_uid += 1
	return c


func clear_cell(cell: int) -> void:
	board[cell] = -1
	board_uid[cell] = -1
	board_turn[cell] = -1
	board_phantom[cell] = 0
	board_ticks[cell] = 0


## 放一张牌（重算次数从 0 起；复原被覆盖的牌时由调用方再写回原次数）。
func set_cell(cell: int, card: int, uid: int, turn_placed: int, phantom: bool) -> void:
	board[cell] = card
	board_uid[cell] = uid
	board_turn[cell] = turn_placed
	board_phantom[cell] = 1 if phantom else 0
	board_ticks[cell] = 0


## 本格是不是本回合放的（幻影永远不是）。
func placed_this_turn(cell: int) -> bool:
	return board[cell] >= 0 and board_phantom[cell] == 0 and board_turn[cell] == turn
