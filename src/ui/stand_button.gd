class_name StandButton
extends Button
## 标题栏右端的「起身」按钮：主界面嵌在 3D 办公室根场景（GameRoot）里时由 GameRoot 设为可见并接上 pressed，
## 点了从电脑前起身回房间。单独跑 main.tscn（冒烟测试）时保持隐藏。
## 挂在 TitleBar（Label，不是容器）上、按锚点贴右，不参与任何容器排版，所以不改变现有布局。

const WIDTH := 44.0


static func attach(title_bar: Control) -> StandButton:
	var b := StandButton.new()
	b.name = "StandButton"
	UIStrings.keyed(b, "btn_stand")
	b.focus_mode = Control.FOCUS_NONE
	b.visible = false
	title_bar.add_child(b)
	b.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	b.offset_left = -WIDTH - 2.0
	b.grow_horizontal = Control.GROW_DIRECTION_BEGIN   # 英文「Stand up」比 WIDTH 宽时向左长，不出右边界
	b.offset_right = -2.0
	b.offset_top = 1.0
	b.offset_bottom = -1.0
	return b
