extends RefCounted
## smoke_shell.gd 的一部分（显示适配，ViewFit.fit_shell）：标题界面上把根视口依次设成 1920×1080 / 2560×1600 /
## 3440×1440 / 1280×1024，外加 2560×1570 / 5120×1440 / 800×450（无头下改 root.size），每种都检查：
##   外壳层有效倍数（层缩放 × 根倍数）是整数 floor(k)；_ui 铺满整个窗口（画布坐标）；标题的 Win95 窗口居中、
##   左上角落在整数物理像素上；16:10 下按物理像素坐标点「设置」按钮能打开设置面板（鼠标经层变换命中）。
## 结束时 Esc 关设置、恢复原窗口尺寸。数值打印到 stdout（交付报告用）。

const SIZES := [Vector2i(1920, 1080), Vector2i(2560, 1600), Vector2i(3440, 1440), Vector2i(1280, 1024),
	Vector2i(2560, 1570), Vector2i(5120, 1440), Vector2i(800, 450)]   ## 后三个：16:10 屏去掉任务栏的真实窗口 / 32:9 / 比基准小

var t: SceneTree   ## smoke_shell.gd 本身（共享 _ok / _eq / _key）
var sh: Shell


func _init(tree: SceneTree, shell: Shell) -> void:
	t = tree
	sh = shell


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func checks() -> void:
	var old := t.root.size
	for sz in SIZES:
		await _resize(sz)
		_size_checks(sz)
	await _click_check()
	await _resize(old)


func _resize(sz: Vector2i) -> void:
	t.root.size = sz
	await t.process_frame
	await t.process_frame


func _size_checks(sz: Vector2i) -> void:
	var tag := "%d×%d" % [sz.x, sz.y]
	var layer := sh.layer()
	var ui := layer.get_node("UI") as Control
	var k := ViewFit.pixel_scale(t.root)
	var eff := layer.transform.get_scale() * k
	var want := Vector2(floorf(k.x) if k.x >= 1.0 else k.x, floorf(k.y) if k.y >= 1.0 else k.y)   # 比基准小时不修正
	_ok(eff.distance_to(want) < 1e-3, "%s：外壳有效倍数 %s = %s（k ≥ 1 时为整数）" % [tag, eff, want])
	var cv := ViewFit.canvas_size(t.root)
	var r := layer.transform * Rect2(ui.position, ui.size)
	_ok(r.position.length() < 0.01 and r.end.distance_to(cv) < 0.5, "%s：_ui 铺满画布 %s（%s）" % [tag, cv, r])
	var win := _window_of(sh.title_screen().button("settings"))
	_ok(win != null and win.is_visible_in_tree(), "%s：标题窗口可见" % tag)
	if win == null:
		return
	var wr := Rect2(win.get_global_transform_with_canvas().origin, win.size * layer.transform.get_scale())
	_ok(wr.get_center().distance_to(cv * 0.5) <= 1.0,
		"%s：标题窗口居中（中心 %s，画布中心 %s）" % [tag, wr.get_center(), cv * 0.5])
	var phys := t.root.get_final_transform() * wr.position
	_ok(k.x < 1.0 or phys.distance_to(phys.round()) < 0.01, "%s：窗口左上角在整数物理像素 %s" % [tag, phys])
	print("smoke_shell 比例 %s：画布 %s，根倍数 %.3f，外壳层缩放 %.4f，有效倍数 %.3f，_ui %s，窗口物理左上 %s" % [tag, cv,
		k.x, layer.transform.get_scale().x, eff.x, ui.size, phys])


## 16:10：按物理像素（窗口坐标，push_input 非本地坐标）点「设置」→ 设置面板打开；Esc 关回标题。
func _click_check() -> void:
	await _resize(Vector2i(2560, 1600))
	var b := sh.title_screen().button("settings")
	var canvas_pos := b.get_global_transform_with_canvas() * (b.size * 0.5)
	var phys := t.root.get_final_transform() * canvas_pos
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = down
		ev.position = phys
		ev.global_position = phys
		t.root.push_input(ev, false)
	await t.process_frame
	_ok(sh.settings_panel().is_open(), "16:10：物理坐标 %s 点「设置」命中，设置面板打开" % phys)
	t.call("_key", KEY_ESCAPE)
	await t.process_frame
	await t.process_frame
	_ok(not sh.settings_panel().is_open() and sh.title_screen().is_visible_in_tree(), "16:10：Esc 关设置回标题")


static func _window_of(c: Control) -> ShellWindow:
	var n: Node = c
	while n != null and not (n is ShellWindow):
		n = n.get_parent()
	return n as ShellWindow
