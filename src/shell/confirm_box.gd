class_name ConfirmBox
extends Control
## 外壳的二次确认框（局中「回标题」「退出」、标题「新游戏」时有没打完的一局、存档读不出来时问要不要删）：遮罩 + 小窗 + 「是」「取消」。
## 和 2D 游戏里的 ModalOverlay 是两套：那个活在 2D 的 SubViewport 里，这个在外壳的 CanvasLayer 上，互不复用实例。
## 默认焦点在「取消」（回车不会误确认）；Esc（Shell 转来）= 取消。按钮回调前先关框。
## inform()：只有一个「知道了」的提示框（M6 每日挑战被拒时用）；回车 / Esc 都关框。
## inform(): a one-button notice (used when a daily run is refused); Enter / Esc close it.

signal closed   ## 关框（确认或取消，确认回调之前发）；Shell 用来把焦点还给下面的窗口

const WIDTH := 300.0

var _win: ShellWindow
var _body: Label
var _yes: Button
var _no: Button
var _on_yes := Callable()


func _init() -> void:
	name = "ConfirmBox"
	ShellWindow.full_rect(self)
	visible = false
	add_child(ShellWindow.dim(0.3))
	_win = ShellWindow.new()
	_win.set_title_key("confirm_box_title")
	ShellWindow.center(self, _win)
	_body = Label.new()
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.custom_minimum_size = Vector2(WIDTH, 0)
	_win.body.add_child(_body)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 6)
	_win.body.add_child(row)
	_yes = ShellWindow.button("")
	_yes.pressed.connect(accept)
	row.add_child(_yes)
	_no = ShellWindow.button(UIStrings.t("btn_cancel"), 80.0, true)
	_no.pressed.connect(cancel)
	row.add_child(_no)


## 弹出确认：body 是问题，yes_text 是确认按钮的字，on_yes 在确认后调用；no_text 空 = 「取消」。
func ask(body: String, yes_text: String, on_yes: Callable, no_text: String = "") -> void:
	_body.text = body
	_yes.text = yes_text
	_no.text = no_text if no_text != "" else UIStrings.t("btn_cancel")
	_on_yes = on_yes
	_no.visible = true
	visible = true
	ShellWindow.chain_focus([_yes, _no], false)
	_no.grab_focus()


## 只读提示：一个按钮（默认「知道了」），不回调。A notice with a single button and no callback.
func inform(body: String, ok_text: String = "") -> void:
	_body.text = body
	_yes.text = ok_text if ok_text != "" else UIStrings.t("btn_close")
	_on_yes = Callable()
	_no.visible = false
	visible = true
	ShellWindow.chain_focus([_yes], false)
	_yes.grab_focus()


## 切语言：只重设窗口标题。正文与按钮是 ask() 时传进来的成品文字；确认框开着时到不了设置面板，不会过期。
func retext() -> void:
	UIStrings.retext_tree(_win)


func accept() -> void:
	if not visible:
		return
	var cb := _on_yes
	close()
	if cb.is_valid():
		cb.call()


func cancel() -> void:
	close()


func close() -> void:
	if not visible:
		return
	visible = false
	_on_yes = Callable()
	closed.emit()


func is_open() -> bool:
	return visible


func body_text() -> String:
	return _body.text


func yes_button() -> Button:
	return _yes


func no_button() -> Button:
	return _no
