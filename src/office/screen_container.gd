class_name GameScreen
extends SubViewportContainer
## 2D 游戏的显示容器（GameRoot 的 GameLayer/Screen）。不拉伸（stretch = false），由 GameRoot 设 size 与 scale；
## 每个输入事件是否转发给里面的 SubViewport 由 gate 决定（房间模式 / 过渡中一律不转发，坐下时 Esc 可能被拦下来起身）。

var gate: Callable


func _propagate_input_event(e: InputEvent) -> bool:
	return gate.is_valid() and bool(gate.call(e))
