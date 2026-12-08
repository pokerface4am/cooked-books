class_name CaptureRatio
extends RefCounted
## capture.gd 的显示适配模式（-- --size=WxH）：标题一张、开局坐下一张，存成 ratio_<比例>_title.png / ratio_<比例>_seated.png，
## 打印画布 / 根倍数 / 外壳层缩放 / World / seat_rect / 投影 / feed，然后退出。比例名按宽高比取最近的常见比例。
## --size 等于屏幕尺寸时切真全屏。截图、等待、失败退出都借 capture.gd 的 _shot / _wait / _wait_until / _fail。

const SEED := 2024
const RATIOS := {"16x9": 16.0 / 9.0, "16x10": 1.6, "21x9": 21.0 / 9.0, "32x9": 32.0 / 9.0, "4x3": 4.0 / 3.0, "5x4": 1.25}

var t: SceneTree   ## capture.gd 本身
var gr: GameRoot


func _init(tree: SceneTree, root_node: GameRoot) -> void:
	t = tree
	gr = root_node


func run() -> void:
	var want: Vector2i = t.get("_size")
	if DisplayServer.get_name() != "headless" and want == DisplayServer.screen_get_size():
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)   # 等于屏幕尺寸：真全屏（窗口会被任务栏挤矮）
	await t.call("_wait", 1.5)
	var tag := ratio_tag(t.root.size)
	var o := gr.office
	print("[capture] 比例 %s：窗口 %s，画布 %s，根倍数 %.3f，外壳层缩放 %s，World %s" % [tag, t.root.size, o.canvas_size(),
		t.root.get_final_transform().get_scale().x, gr.shell.layer().transform.get_scale(), o.world_viewport().size])
	await t.call("_shot", "ratio_%s_title.png" % tag)
	gr.shell.start_new_run(SEED, "standard")
	if not await t.call("_wait_until", func() -> bool: return gr.mode == GameRoot.Mode.ROOM):
		t.call("_fail", "没走到椅子")
		return
	gr.sit_down()
	if not await t.call("_wait_until", func() -> bool: return gr.mode == GameRoot.Mode.SEATED):
		t.call("_fail", "没坐下")
		return
	await t.call("_wait", 0.4)
	print("[capture] seat_rect %s，投影 %s，feed %s" % [o.seat_rect(), o.projected_screen_rect(), gr.feed_size()])
	await t.call("_shot", "ratio_%s_seated.png" % tag)
	t.quit(0)


## 按宽高比（对数距离）取最近的常见比例名：3440×1440 ≈ 2.39 → 21x9，1280×1024 → 5x4。
static func ratio_tag(sz: Vector2i) -> String:
	var r := float(sz.x) / maxf(sz.y, 1.0)
	var best := "16x9"
	for tag in RATIOS:
		if absf(log(r / RATIOS[tag])) < absf(log(r / RATIOS[best])):
			best = tag
	return best
