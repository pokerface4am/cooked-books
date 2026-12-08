class_name ShopFlow
extends RefCounted
## 季末商店的界面流程（从 GameController 抽出来）：建 ShopPanel、打开商店弹窗、三步（领牌 / 领宏 / 删牌）的命令。
## 每步只发 Run.shop_* 命令（经 ShopPanel 的纯函数），成功就把新 RunState 写回控制器、发控制器的 state_committed
## （外壳自动存档）并重画面板；失败 toast 原因。
## 「进入下一季」（Run.shop_next + 日志 + 开下一季）留在控制器里：它是阶段切换，要排横幅、记日志。
## 控制器的公开接口（shop_pick_card / shop_pick_macro / shop_delete_card / show_shop / shop_panel）不变，只是转调这里。

const WIDTH := 640.0

var panel: ShopPanel

var _c: GameController


func _init(controller: GameController, tooltip: CardTooltip) -> void:
	_c = controller
	panel = ShopPanel.new()
	panel.card_clicked.connect(pick_card)
	panel.macro_clicked.connect(pick_macro)
	panel.delete_clicked.connect(delete_card)
	panel.set_tooltip(tooltip)


## 三选一：点未选的 = 领它，点已选的 = 取消（ShopPanel.pick_card）。
func pick_card(index: int) -> void:
	if _in_shop():
		_apply(ShopPanel.pick_card(_c.state, index))


## 宏二选一：同上。
func pick_macro(id: String) -> void:
	if _in_shop():
		_apply(ShopPanel.pick_macro(_c.state, id))


## 删 1 张（立即生效，逻辑层没有撤销）。can_delete 为假时逻辑层会拒绝，这里只把错误 toast 出来。
func delete_card(uid: int) -> void:
	if _in_shop():
		_apply(Run.shop_delete(_c.state, uid))


## 打开商店弹窗（按钮「进入下一季」= 控制器的 shop_next）。收音机调过台（RunItems.can_reroll）时多一个「换一批」。
func open() -> void:
	var s := _c.state
	if s == null or s.phase != RunState.Phase.SHOP:
		return
	var buttons := [[UIStrings.t("btn_next_season"), _c.shop_next]]
	if RunItems.can_reroll(s):
		buttons.append([UIStrings.t("btn_item_reroll"), reroll])
	_c.modal().open("shop", ShopPanel.title(s), "", buttons, 0, -1, panel, WIDTH)
	panel.render(s)
	_c.render()


## 「换一批」（道具收音机，一次）：RunItems.reroll_shop 用 RunState 的 rng 重发三选一与宏，提交后重开商店
## （弹窗按钮回调前弹窗已关）。Radio re-deal: commit, then reopen the shop (the modal closed before this callback).
func reroll() -> void:
	var s := _c.state
	if s == null or s.phase != RunState.Phase.SHOP:
		return
	var r := RunItems.reroll_shop(s)
	if r.ok:
		_c.state = r.state
		_c.state_committed.emit(_c.state)
		_c.sfx.emit("shop_pick")
	else:
		_c.toast(DrawerPanel.error_text(r.error))
	open()


func _in_shop() -> bool:
	var s := _c.state
	return s != null and s.phase == RunState.Phase.SHOP and _c.modal().tag() == "shop"


func _apply(r: Run.RunResult) -> void:
	if not r.ok:
		_c.toast(r.error)
		return
	_c.state = r.state
	_c.state_committed.emit(_c.state)
	_c.sfx.emit("shop_pick")
	panel.render(_c.state)
