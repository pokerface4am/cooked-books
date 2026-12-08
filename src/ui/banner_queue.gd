class_name BannerQueue
extends Node
## 屏幕中央横幅（main.tscn 的 Banner / BannerLabel）的排队播放。从 GameController 拆出来。
## 横幅有三种：过季横幅（0.9 s，播完进商店）、年初「本年审计规则」（1.2 s）、进入审计季（1.5 s）。
## 同一时刻只显示一条，后来的排在后面，前一条播完才出（不会叠在一起）。
## 每条可带 done 回调（过季横幅用它进商店）；clear() 丢掉当前与排队的全部横幅且不调回调（新开一局时）。
## seconds <= 0 或不在场景树里：同步播完（冒烟测试把时长设 0，流程保持同步）。
## history 记下出现过的文案（冒烟测试检查「横幅文案出现过」）。
## 文案可以是成品字符串（push），也可以是「出文案的函数」（push_fn）：后者在真正显示时才取文字，
## 切语言时 retext() 再取一次重设正在显示的那条（不动计时、不调 done），排队中的轮到时自然是新语言。
## veil(true)：面板暂时不画（队列、计时、done 照常）；季末截表格贴墙时用一帧（RoomSync.capture_report）。

signal shown(text: String)

var history := PackedStringArray()

var _panel: Control = null
var _label: Label = null
var _queue: Array = []        ## [{text, make, seconds, done}]；make 有效时显示时用 make.call() 取文字
var _current: Dictionary = {}
var _id := 0
var _veiled := false


func setup(panel: Control, label: Label) -> void:
	_panel = panel
	_label = label
	_panel.visible = false
	_panel.add_theme_stylebox_override("panel", UIPalette.box(UIPalette.NAVY, UIPalette.WHITE, 2, 10))
	_label.add_theme_color_override("font_color", UIPalette.WHITE)


## 排一条横幅；前面没有在播的就立刻显示。
func push(text: String, seconds: float, done: Callable = Callable()) -> void:
	_enqueue(text, Callable(), seconds, done)


## 排一条按当前语言出文案的横幅：make() -> String 在显示时调用，切语言时 retext() 再调一次。
func push_fn(make: Callable, seconds: float, done: Callable = Callable()) -> void:
	_enqueue("", make, seconds, done)


## 切语言：正在显示的那条（若是 push_fn 排的）按当前语言重取文字。不重置计时、不调 done、不发 shown；
## 文字变了才记进 history。
func retext() -> void:
	if _current.is_empty():
		return
	var make: Callable = _current["make"]
	if not make.is_valid():
		return
	var text := String(make.call())
	if text == String(_current["text"]):
		return
	_current["text"] = text
	history.append(text)
	if _label != null:
		_label.text = text


func _enqueue(text: String, make: Callable, seconds: float, done: Callable) -> void:
	_queue.append({"text": text, "make": make, "seconds": seconds, "done": done})
	if _current.is_empty():
		_next()


## 丢掉当前与排队的横幅（不调 done）。
func clear() -> void:
	_queue.clear()
	_current = {}
	_id += 1
	if _panel != null:
		_panel.visible = false


## 立刻播完当前这条（调它的 done），接着出下一条。
func skip() -> void:
	if not _current.is_empty():
		_finish(_id)


## 面板暂时不画 / 恢复（恢复时正在播的那条照常显示）。
func veil(on: bool) -> void:
	_veiled = on
	if _panel != null:
		_panel.visible = not on and not _current.is_empty()


func is_showing() -> bool:
	return not _current.is_empty()


func current_text() -> String:
	return String(_current.get("text", ""))


func pending_count() -> int:
	return _queue.size()


func _next() -> void:
	if _queue.is_empty():
		_current = {}
		if _panel != null:
			_panel.visible = false
		return
	_current = _queue.pop_front()
	_id += 1
	var make: Callable = _current["make"]
	if make.is_valid():
		_current["text"] = String(make.call())
	var text := String(_current["text"])
	history.append(text)
	if _label != null:
		_label.text = text
	if _panel != null:
		_panel.visible = not _veiled
	shown.emit(text)
	var secs := float(_current["seconds"])
	if secs <= 0.0 or not is_inside_tree():
		_finish(_id)
	else:
		get_tree().create_timer(secs, false).timeout.connect(_finish.bind(_id))


func _finish(id: int) -> void:
	if id != _id or _current.is_empty():
		return
	var done: Callable = _current["done"]
	_current = {}
	if _panel != null:
		_panel.visible = false
	if done.is_valid():
		done.call()
	# done 里可能又排了横幅（已经在播）或 clear() 了；只有空闲时才出下一条
	if _current.is_empty():
		_next()
