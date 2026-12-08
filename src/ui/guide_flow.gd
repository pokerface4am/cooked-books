class_name GuideFlow
extends PanelContainer
## 首局引导（M7）：第 1 季前 3 回合在底部提示行（HintLabel）正上方浮一条淡黄提示条（Win95 提示条的样式，同卡面 tooltip），
## 每条显示 seconds（6 s）秒、右端「×」可关。三条按回合出（回合 1 = state.turn 0）：
##   0 guide_place   拖一张来源牌到 A 列，再把乘数牌放它右边
##   1 guide_recalc  回车重算，看本次利润；一季最多 N 次（N = 本季重算次数，按规则取）
##   2 guide_susp    嫌疑条旁是按回车后的值，到阈值会出局
## First-run guide (M7): a pale-yellow tip strip floating just above the bottom hint line during the first three
## turns of quarter 1; one tip per turn, 6 s each, closable with ×.
##
## 进度存在全局设置（UISettings.guide_done / guide_seen）：出一条就把 guide_seen 记到 n + 1 并存盘，读档继续的局
## 不会重复已出过的条；三条都出过、或玩家过了第 1 季（season_idx > 0 或进了商店）即 guide_done = true 存盘。
## 每日挑战局不出引导、也不推进进度。设置面板「重新显示新手提示」把 guide_done 置回 false、guide_seen 清零。
## Progress lives in UISettings (guide_done / guide_seen), saved as soon as a tip shows; daily runs never show tips.
##
## 只读控制器状态、不发任何 Run 命令；每帧 check()：
##   - 只在能出牌（can_act）且 2D 层收输入时出新条（嵌在 GameRoot 里时 = 坐下了；没坐下 GameScreen 关了视口输入）；
##   - 倒计时只在收输入、没有弹窗时走（树暂停时 _process 也停）；回合 / 局变了、过季、进每日局 → 收起。
## 节点挂在 Main 下、Modal 之前（弹窗的遮罩盖住它）；整条不接鼠标，只有「×」接。
## Read-only: polls the controller each frame; never issues Run commands. Sits under Modal so modal dims cover it.

const TIPS := ["guide_place", "guide_recalc", "guide_susp"]
const SECONDS := 6.0
const GAP := 1.0   ## 提示条底边与提示行顶边的间距（像素）/ gap above the hint line

## 每条显示的秒数（冒烟测试改小）。Seconds each tip stays up (smoke tests shorten it).
var seconds := SECONDS
## 出过的提示序号（按出现顺序，冒烟测试检查）。Indices of tips shown, in order (for smoke tests).
var history := PackedInt32Array()

var _c: GameController
var _hint: Control
var _label: Label
var _close: Button
var _tip := -1        ## 正在显示的提示序号；-1 = 没有 / index of the tip on screen, -1 = none
var _left := 0.0      ## 剩余秒数 / seconds left
var _run_seed := -1   ## 显示时那一局的种子 + 季，用来判断「局变了」/ run identity when the tip appeared


## 建好并挂到控制器下（Modal 之前），接上切语言。Build and mount under the controller, below the modal.
static func attach(c: GameController, hint: Control) -> GuideFlow:
	var g := GuideFlow.new()
	g._c = c
	g._hint = hint
	c.add_child(g)
	c.move_child(g, c.modal().get_index())
	c.language_changed.connect(func(_l: String) -> void: g.retext())
	return g


func _init() -> void:
	name = "Guide"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_stylebox_override("panel", UIPalette.box(UIPalette.TIP_BG, UIPalette.INK, 1, 2))   # 一行高，不压到表格 / one line
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 8)
	add_child(row)
	_label = Label.new()
	_label.name = "GuideLabel"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_color_override("font_color", UIPalette.INK)
	_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_label)
	_close = Button.new()
	_close.name = "GuideClose"
	_close.focus_mode = Control.FOCUS_NONE
	_close.flat = true
	_close.custom_minimum_size = Vector2(14, 0)
	for st in ["normal", "hover", "pressed", "focus"]:
		_close.add_theme_stylebox_override(st, StyleBoxEmpty.new())   # 无边距：整条只有一行字高 / no margins
	_close.add_theme_color_override("font_color", UIPalette.INK)
	_close.add_theme_color_override("font_hover_color", UIPalette.DANGER)
	_close.pressed.connect(dismiss)
	row.add_child(_close)


func _process(delta: float) -> void:
	check(delta)


## 每帧：维护正在显示的那条（倒计时 / 该收起就收起），再看要不要出新的一条。delta = 0 只判断不计时。
## Per frame: keep / time out / drop the current tip, then maybe show the next one.
func check(delta: float = 0.0) -> void:
	if _c == null or _c.settings == null:
		return
	var s := _c.state
	if _tip >= 0 and not _still_valid(s):
		dismiss()
	if _tip >= 0:
		_tick(delta)
	if s == null or _c.run_daily != "":
		return
	if s.season_idx > 0 or s.phase == RunState.Phase.SHOP:
		_finish()
		return
	if _tip < 0 and _can_show(s):
		_show(s.turn, s)


## 收起正在显示的那条（「×」、超时、局 / 回合变了）。进度不回退。Hide the current tip; progress is kept.
func dismiss() -> void:
	_tip = -1
	visible = false


## 切语言：正在显示的那条按新语言重写。Rewrite the current tip in the new language.
func retext() -> void:
	_close.text = UIStrings.t("guide_close")
	if _tip >= 0:
		_label.text = tip_text_for(_tip, _c.state)
		reset_size()


## 第 n 条提示的文字（第 2 条带本季重算次数）。Text of tip n (tip 1 carries this quarter's recalc count).
static func tip_text_for(n: int, s: RunState) -> String:
	if n == 1:
		var per := Run.rules_for(s).recalcs_per_season if s != null else 4
		return UIStrings.t(TIPS[n], [per])
	return UIStrings.t(TIPS[n])


func _can_show(s: RunState) -> bool:
	var st := _c.settings
	if st.guide_done or s.turn >= TIPS.size() or s.turn < st.guide_seen:
		return false
	return s.phase == RunState.Phase.PLAY and _c.can_act() and _input_live()


func _still_valid(s: RunState) -> bool:
	return s != null and _c.run_daily == "" and s.phase == RunState.Phase.PLAY and s.season_idx == 0 \
		and s.turn == _tip and s.seed == _run_seed


func _show(n: int, s: RunState) -> void:
	var st := _c.settings
	_tip = n
	_left = seconds
	_run_seed = s.seed
	history.append(n)
	st.guide_seen = maxi(st.guide_seen, n + 1)
	if st.guide_seen >= TIPS.size():
		st.guide_done = true
	st.save_file()
	_close.text = UIStrings.t("guide_close")
	_label.text = tip_text_for(n, s)
	visible = true
	reset_size()
	_place()


## 过了第 1 季（或进了第 1 次商店）：引导算完成，存盘一次。Past quarter 1: the guide counts as done.
func _finish() -> void:
	var st := _c.settings
	if st.guide_done:
		return
	st.guide_done = true
	st.guide_seen = TIPS.size()
	st.save_file()


## 倒计时：只在 2D 收输入、没有弹窗时走；弹窗开着时整条藏起来（弹窗遮罩本来也盖着它）。
func _tick(delta: float) -> void:
	var blocked := _c.modal().is_open()
	visible = not blocked
	if blocked or not _input_live():
		return
	_place()
	_left -= delta
	if _left <= 0.0:
		dismiss()


## 2D 层收输入：单独跑 main.tscn 时总是真；嵌在 GameRoot 里时只有坐下（SEATED）才真。
func _input_live() -> bool:
	var vp := get_viewport()
	return vp != null and not vp.gui_disable_input


## 贴在提示行正上方、左对齐。Pin just above the hint line, left-aligned.
func _place() -> void:
	if _hint == null or not _hint.is_inside_tree():
		return
	var r := _hint.get_global_rect()
	var parent := get_parent() as Control
	var origin := parent.get_global_rect().position if parent != null else Vector2.ZERO
	position = Vector2(r.position.x, r.position.y - size.y - GAP) - origin


# ---------------- 冒烟测试用 ----------------

## 正在显示的提示序号（-1 = 没有）。Index of the tip on screen (-1 = none).
func current_tip() -> int:
	return _tip if visible else -1


func tip_text() -> String:
	return _label.text if _tip >= 0 else ""


func close_button() -> Button:
	return _close


func seconds_left() -> float:
	return _left
