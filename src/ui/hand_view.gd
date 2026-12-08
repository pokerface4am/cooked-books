class_name HandView
extends HBoxContainer
## 手牌区（main.tscn 的 Hand 节点）：一排 CardView。从 GameController 拆出来。
## 点牌发 card_pressed(k)；手牌可拖出（drag 回调生成数据）；整个手牌区（含牌和空白处）接住从格子
## 拖回来的牌（can_drop / drop 回调）。悬停每张牌把完整卡面写进右栏详情面板（DetailPanel）。

signal card_pressed(k: int)

var _detail: DetailPanel = null
var _drag := Callable()
var _can_drop := Callable()
var _drop := Callable()


## drag(k) -> 数据或 null；can_drop(data) -> bool；drop(data)。
func setup(detail: DetailPanel, drag: Callable, can_drop: Callable, drop: Callable) -> void:
	_detail = detail
	_drag = drag
	_can_drop = can_drop
	_drop = drop


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return _can_drop.is_valid() and bool(_can_drop.call(data))


func _drop_data(_at: Vector2, data: Variant) -> void:
	if _drop.is_valid():
		_drop.call(data)


## 复用已有 CardView，只增删差额。点手牌时（选中 / 取消）数量不变，不会在被点的那张自己的
## _gui_input 回调里把它移出场景树。show_empty：出牌阶段没牌时显示「没有手牌了」。
func render(s: RunState, n: int, selected: int, enabled: bool, show_empty: bool) -> void:
	var views: Array = []
	for c in get_children():
		if c is CardView and views.size() < n:
			views.append(c)
		else:
			remove_child(c)
			c.queue_free()
	while views.size() < n:
		views.append(_new_view(views.size()))
	if n == 0 and show_empty:
		var l := Label.new()
		l.text = UIStrings.t("hand_empty")
		add_child(l)
	for k in n:
		(views[k] as CardView).render(s, k == selected, enabled)


## 第 k 张牌的 CardView；越界返回 null。
func view(k: int) -> CardView:
	var views: Array = []
	for c in get_children():
		if c is CardView and not c.is_queued_for_deletion():
			views.append(c)
	return views[k] if k >= 0 and k < views.size() else null


func view_count() -> int:
	var n := 0
	for c in get_children():
		if c is CardView and not c.is_queued_for_deletion():
			n += 1
	return n


func _new_view(k: int) -> CardView:
	var cv := CardView.new()
	cv.setup(k)
	cv.card_pressed.connect(func(i: int) -> void: card_pressed.emit(i))
	cv.drag_source = _drag
	cv.drop_can = _can_drop
	cv.drop_do = _drop
	if _detail != null:
		_detail.attach(cv, func() -> Dictionary: return {"card": cv.card()} if cv.card() >= 0 else {})
	add_child(cv)
	return cv
