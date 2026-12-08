class_name InputFlow
extends RefCounted
## 键盘与启动参数（从 GameController 抽出来，写法同 ShopFlow）。
## 键盘只认两个动作：confirm（回车，精确匹配：Alt+Enter 是切全屏，不算）与 pause（Esc）。
##   重算动画中：回车 = 跳到结束。
##   弹窗开着：回车 = 确认、Esc = 取消；商店 / 结算 / 开局界面刚出现的 MODAL_KEY_GUARD_MS 内不认
##   （玩家常连按回车跳动画，别让多出来的那一下直接跳过商店或重开一局）。
##   出牌中：Esc = 取消选中（发 ui_back），回车 = 重算（request_recalc）。
## 启动参数：-- --seed=123 预填开局界面的种子框；-- --difficulty=strict 预选难度。

var _c: GameController


func _init(controller: GameController) -> void:
	_c = controller


## 控制器 _unhandled_input 转来的按键。
func handle(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	var enter := k.is_action_pressed("confirm", false, true)
	var esc := k.is_action_pressed("pause")
	if not enter and not esc:
		return
	_c.get_viewport().set_input_as_handled()
	if _c.is_animating():
		if enter:
			_c.skip_animation()
		return
	var m := _c.modal()
	if m.is_open():
		if GameController.MODAL_GUARDED_TAGS.has(m.tag()) and m.open_age_ms() < GameController.MODAL_KEY_GUARD_MS:
			return
		if enter:
			m.accept()
		else:
			m.cancel()
		return
	if _c.mode != GameController.Mode.PLAY:
		return
	if esc:
		if _c.selected >= 0:
			_c.selected = -1
			_c.sfx.emit("ui_back")
			_c.render()
		return
	_c.request_recalc()


## 读启动参数：--difficulty 预选难度（不认识的警告并用当前值）；返回 --seed 的值（没有 / 不合法 = -1）。
func read_cmdline() -> int:
	var args := OS.get_cmdline_user_args()
	var arg_diff := StartScreen.parse_difficulty_arg(args)
	if arg_diff != "" and _c.data.difficulty.has(arg_diff):
		_c.difficulty = arg_diff
	elif arg_diff != "":
		push_warning("GameController：--difficulty 参数不认识「%s」，用标准" % arg_diff)
	return StartScreen.parse_seed_arg(args)
