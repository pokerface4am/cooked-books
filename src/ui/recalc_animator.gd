class_name RecalcAnimator
extends Node
## 逐格重算回放。逻辑层已经算完（Run.recalc 给出新状态），这里只负责「慢慢揭晓」：
## 按阅读顺序每 STEP 秒亮一格（反白一下并显示新值），本次利润同步累加，最后总值放大一下。
## - 按住回车 / 空格：4 倍速（_process 里每帧读键盘）。
## - skip()：custom_step 一步跳到结束（控制器在动画中再按一次回车时调用）。
## - 结束发 finished(old, new)；控制器再处理过季 / 结算。
## 累加值只用逻辑层的 Evaluator.profit（按前缀掩码求和），不在 UI 里重写利润口径：
## 「抽查首行」不计第 1 行、只算末行末列等规则自然生效；再乘 (1 + 新状态的评级)（规则扩展 A，乘法顺序同 Run.recalc），
## 最后一格的累计值 = new.last_tick。Running total = prefix profit × (1 + new rating) × last-recalc multiplier.
## 审计季「抽查首行」：不计入利润的那一行不亮、不停顿（开播时直接换上新值），免得玩家以为它算进去了。
## steps 记本次回放依次亮起的格（冒烟测试检查跳过了哪一行）。

signal tick_changed(tick: float, season_profit: float)
signal finished(old_state: RunState, new_state: RunState)
## 正常回放中每亮一格发一次（控制器转成音效 recalc_tick）；skip() 一步跳完时不发，免得同一帧连响二十下。
signal cell_lit(cell: int)

const STEP := 0.1
const FAST := 4.0
const SLAM_SCALE := Vector2(1.35, 1.35)

var cells: Array = []          ## Array[CellView]，下标 = 格号
var slam_target: Control = null
## 外部强制快进（设置里的「快速重算」以后接这里）
var fast := false
## 本次回放依次亮起的格号。
var steps := PackedInt32Array()

var _tween: Tween = null
var _old: RunState = null
var _new: RunState = null
var _lit: int = -1
var _skipping := false


func is_playing() -> bool:
	return _tween != null


## 正在回放的目标状态（重算后的新状态）；不在回放中为 null。顶栏动画中据此显示新评级。
func target() -> RunState:
	return _new if _tween != null else null


func play(old_state: RunState, new_state: RunState) -> void:
	if _tween != null:
		skip()
	_old = old_state
	_new = new_state
	_lit = -1
	var rules := Run.rules_for(old_state)
	var mul: float = rules.tick_mul_last if old_state.recalcs_used + 1 >= rules.recalcs_per_season else 1.0
	var rate: float = 1.0 + new_state.last_rating
	var marks := AuditMarks.of(old_state)
	var mask := PackedByteArray()
	mask.resize(Evaluator.N)
	steps = PackedInt32Array()
	_tween = create_tween()
	for i in Evaluator.N:
		if new_state.has[i] == 0:
			continue
		mask[i] = 1
		if AuditMarks.excluded(marks, i):
			(cells[i] as CellView).show_value(new_state.values[i], true, false)
			continue
		steps.append(i)
		var running := Evaluator.profit(new_state.values, mask, rules) * rate * mul
		_tween.tween_callback(_light.bind(i, running))
		_tween.tween_interval(STEP)
	_tween.tween_callback(_unlight_all)
	if slam_target != null:
		_tween.tween_callback(func() -> void: slam_target.pivot_offset = slam_target.size * 0.5)
		_tween.tween_property(slam_target, "scale", SLAM_SCALE, 0.08)
		_tween.tween_property(slam_target, "scale", Vector2.ONE, 0.18)
	_tween.tween_interval(0.2)
	_tween.finished.connect(_on_done, CONNECT_ONE_SHOT)
	_apply_speed()


## 立刻跳到结束（会同步发出 finished）。
func skip() -> void:
	if _tween != null and _tween.is_valid():
		_skipping = true
		_tween.custom_step(1.0e4)
		_skipping = false
	if _tween != null:
		# custom_step 后 finished 理应已触发；保险起见手动收尾
		_on_done()


func _process(_delta: float) -> void:
	if _tween != null:
		_apply_speed()


func _apply_speed() -> void:
	var held := Input.is_key_pressed(KEY_ENTER) or Input.is_key_pressed(KEY_KP_ENTER) \
		or Input.is_key_pressed(KEY_SPACE)
	_tween.set_speed_scale(FAST if (held or fast) else 1.0)


func _light(i: int, running: float) -> void:
	if _lit >= 0:
		(cells[_lit] as CellView).set_lit(false)
	var cv: CellView = cells[i]
	cv.show_value(_new.values[i], true, false)
	cv.set_lit(true)
	_lit = i
	tick_changed.emit(running, _old.season_profit + running)
	if not _skipping:
		cell_lit.emit(i)


func _unlight_all() -> void:
	if _lit >= 0:
		(cells[_lit] as CellView).set_lit(false)
	_lit = -1
	tick_changed.emit(_new.last_tick, _new.season_profit)


func _on_done() -> void:
	if _tween == null:
		return
	if _tween.is_valid() and _tween.is_running():
		_tween.kill()
	_tween = null
	if _lit >= 0:
		_unlight_all()
	if slam_target != null:
		slam_target.scale = Vector2.ONE
	var o := _old
	var n := _new
	_old = null
	_new = null
	finished.emit(o, n)
