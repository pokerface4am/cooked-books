class_name PlayFlow
extends RefCounted
## 出牌阶段的操作（从 GameController 抽出来，写法同 ShopFlow：状态仍在控制器上，这里只发命令、toast、重画）：
## 点手牌再点格（click_cell），或把手牌拖到格（drop_on_cell）；本回合刚放的牌可拖到别格
## （move_cell = take_back 再 place，两步都成功才生效）或拖回手牌区（= take_back）。拖放规则与数据格式在
## PlayMoves，张数上限等仍由 Run 命令判断，失败原因 toast 出来；上回合的牌按下即提示不能移动。
## 悬停预览（底部预览行 + 依赖箭头）也在这里：文字见 ScreenText.preview。
## 控制器的同名公开方法（select_hand / click_cell / press_cell / take_back_cell / *_drag_data / can_drop_* /
## drop_on_* / move_cell / hover_cell / unhover_cell）不变，只是转调这里。

var _c: GameController
var _preview: Label
var _sheet: SheetView


func _init(controller: GameController, preview: Label, sheet: SheetView) -> void:
	_c = controller
	_preview = preview
	_sheet = sheet


## 点手牌：选中 / 再点取消。
func select_hand(k: int) -> void:
	if not _c.can_act() or k < 0 or k >= _c.state.hand.size():
		return
	_c.selected = -1 if _c.selected == k else k
	_c.render()


## 点格（按下并在本格松开）：选着牌 → 放入（可覆盖）；没选牌且是本回合放的牌 → 拿回；否则只显示预览。
func click_cell(i: int) -> void:
	if not _c.can_act() or i < 0 or i >= _c.cells.size():
		return
	_c.hovered = i
	if _c.selected >= 0:
		place_from_hand(_c.selected, i)
	elif _c.state.placed_this_turn(i):
		take_back_cell(i)
	else:
		show_preview(i)


## 在格上按下鼠标：没选手牌、按在上回合留下的牌上 → 提示它不能移动（拖不动的原因）。
func press_cell(i: int) -> void:
	if not _c.can_act() or i < 0 or i >= _c.cells.size() or _c.selected >= 0:
		return
	if _c.state.board[i] >= 0 and not _c.state.placed_this_turn(i):
		_c.toast(UIStrings.t("toast_old_card"))


## 拿回本回合放在 i 的牌（点一下、或拖回手牌区）。
func take_back_cell(i: int) -> bool:
	var r := Run.take_back(_c.state, i)
	if not r.ok:
		_c.toast(r.error)
		return false
	_commit(r.state, "card_take", UIStrings.t("toast_taken_back"))
	return true


## 放第 k 张手牌到格 i（点选与拖放共用）；toast 说明换下 / 覆盖了什么。
func place_from_hand(k: int, i: int) -> bool:
	var old := _c.state
	var r := Run.place(old, k, i)
	if not r.ok:
		_c.toast(r.error)
		return false
	_c.selected = -1
	_commit(r.state, PlayMoves.place_sfx(old, i), PlayMoves.place_message(old, i))
	return true


## 把本回合放在 from 的牌移到 to（take_back 再 place，两步都成功才生效）。
func move_cell(from: int, to: int) -> bool:
	if not _c.can_act() or from == to:
		return false
	var old := _c.state
	var r := PlayMoves.move(old, from, to)
	if not r.ok:
		_c.toast(r.error)
		_c.render()   # 状态没变；重画一次，确保界面回到原状
		return false
	_c.selected = -1
	_commit(r.state, PlayMoves.place_sfx(old, to),
		PlayMoves.place_message(old, to, UIStrings.t("toast_moved", [UIStrings.cell_name(to)])))
	return true


## 命令成功：换状态、发 state_committed（外壳存档）、发音效、toast（空串不提示）、重画。
func _commit(s: RunState, sfx_id: String, msg: String) -> void:
	_c.state = s
	_c.state_committed.emit(s)
	_c.sfx.emit(sfx_id)
	if msg != "":
		_c.toast(msg)
	_c.render()


# ---------------- 拖拽（规则与数据格式见 PlayMoves；这里只管 can_act、toast） ----------------

func hand_drag_data(k: int) -> Variant:
	if not _c.can_act():
		return null
	_c.tooltip().hide_tip()
	return PlayMoves.hand_drag(_c.state, k)


## 只有本回合刚放的牌（非幻影）能拖；旧牌拖不动并提示原因。
func cell_drag_data(i: int) -> Variant:
	if not _c.can_act() or i < 0 or i >= _c.cells.size() or _c.state.board[i] < 0:
		return null
	var d: Variant = PlayMoves.cell_drag(_c.state, i)
	if d == null:
		_c.toast(UIStrings.t("toast_old_card"))
	else:
		_c.tooltip().hide_tip()
	return d


func can_drop_on_cell(d: Variant, i: int) -> bool:
	return _c.can_act() and PlayMoves.can_drop_on_cell(_c.state, d, i)


## 放到格：手牌 → 放入（可覆盖 / 换下）；本回合的格 → 移过去。返回是否改变了状态。
func drop_on_cell(d: Variant, i: int) -> bool:
	if not can_drop_on_cell(d, i):
		return false
	if String(d["kind"]) == "hand":
		return place_from_hand(PlayMoves.hand_index_of(_c.state, d), i)
	return move_cell(int(d["cell"]), i)


func can_drop_on_hand(d: Variant) -> bool:
	return _c.can_act() and PlayMoves.can_drop_on_hand(_c.state, d)


func drop_on_hand(d: Variant) -> bool:
	return can_drop_on_hand(d) and take_back_cell(int(d["cell"]))


# ---------------- 悬停预览 ----------------

func hover_cell(i: int) -> void:
	_c.hovered = i
	var s := _c.state
	if _c.mode == GameController.Mode.PLAY and s != null and s.phase == RunState.Phase.PLAY:
		show_preview(i)


func unhover_cell(i: int) -> void:
	if _c.hovered == i:
		_c.hovered = -1
		show_preview(-1)


## 悬停预览：该格当前值 + 它喂给哪些格（箭头）。不显示全表结果。i < 0 = 默认引导。
func show_preview(i: int) -> void:
	var p := ScreenText.preview(_c.state, i)
	_preview.text = p["text"]
	_sheet.mark(int(p["cell"]), p["deps"])
