extends RefCounted
## smoke_office.gd 的一部分（显示适配，ViewFit）：坐着（SEATED）时把根视口依次设成 1920×1080 / 2560×1600 /
## 3440×1440 / 1280×1024，外加 2560×1570 / 5120×1440 / 800×450（无头下改 root.size = 全屏切换 / 拖窗口的效果），每种都检查：
##   Display 铺满画布；World 宽高比 = 画布比（误差 1 px）、高约 540；坐着时镜头跟着跳到新坐下机位，
##   3D 屏幕投影与 seat_rect 误差 ≤ 0.5 px；seat_rect 16:9 且居中；feed_size = seat_rect × 物理倍数；2D 层 = seat_rect；
##   玻璃边 shader 的 canvas_size / rect 跟着变。另：低清模式 World 高约 270、比例同画布；16:10 下鼠标点手牌仍命中。
## 结束时恢复原窗口尺寸、关低清、清选中。数值打印到 stdout（交付报告用）。

const SIZES := [Vector2i(1920, 1080), Vector2i(2560, 1600), Vector2i(3440, 1440), Vector2i(1280, 1024),
	Vector2i(2560, 1570), Vector2i(5120, 1440), Vector2i(800, 450)]   ## 后三个：16:10 屏去掉任务栏的真实窗口 / 32:9 / 比基准小
const TOL := 0.5

var t: SceneTree   ## smoke_office.gd 本身（共享 _ok / _eq / _click_game）


func _init(tree: SceneTree) -> void:
	t = tree


func _ok(c: bool, m: String) -> void:
	t.call("_ok", c, m)


func _eq(a, b, m: String) -> void:
	t.call("_eq", a, b, m)


func run(gr: GameRoot, office: OfficeView) -> void:
	var old := t.root.size
	_ok(gr.mode == GameRoot.Mode.SEATED, "比例检查在坐下状态开始")
	for sz in SIZES:
		await _resize(sz)
		_size_checks(gr, office, sz)
	await _lowres_checks(gr, office)
	await _click_check(gr)
	await _resize(old)


func _resize(sz: Vector2i) -> void:
	t.root.size = sz
	await t.process_frame
	await t.process_frame


func _size_checks(gr: GameRoot, office: OfficeView, sz: Vector2i) -> void:
	var tag := "%d×%d" % [sz.x, sz.y]
	var cv := office.canvas_size()
	var disp := office.get_node("Display") as Control
	_ok(disp.size.distance_to(cv) < 0.01 and disp.position.length() < 0.01, "%s：Display 铺满画布 %s（%s）" % [tag, cv, disp.size])
	var w := Vector2(office.world_viewport().size)
	_ok(absf(w.x - w.y * sz.x / sz.y) <= 1.0, "%s：World %s 宽高比 = 窗口比" % [tag, w])
	_ok(w.y >= OfficeView.HIGH_HEIGHT and w.y <= OfficeView.HIGH_HEIGHT * ViewFit.MAX_OVER, "%s：World 高约 540（%d）" % [tag, w.y])
	var want := office.seat_rect()
	var k := ViewFit.pixel_scale(t.root).max(Vector2.ONE)
	var px := want.size * k   # 物理像素
	_ok(absf(px.x - px.y * 16.0 / 9.0) <= 1.0, "%s：seat_rect %s 是 16:9（物理 %s）" % [tag, want, px])
	_ok(want.get_center().distance_to(cv * 0.5) <= TOL, "%s：seat_rect 居中" % tag)
	var got := office.projected_screen_rect()
	_ok(_close(got, want, TOL), "%s：3D 屏幕投影 %s 与 seat_rect 对齐（≤ %.1f px）" % [tag, got, TOL])
	_eq(gr.feed_size(), Vector2i(px.round()), "%s：feed_size = seat_rect × 物理倍数 %s" % [tag, k])
	_eq(gr.game_viewport().size, gr.feed_size(), "%s：2D SubViewport = feed_size" % tag)
	_ok(_close(gr.screen_rect(), want, TOL), "%s：2D 层 = seat_rect（%s）" % [tag, gr.screen_rect()])
	var mat := (gr.get_node("GameLayer/Glass") as CanvasItem).material as ShaderMaterial
	_eq(mat.get_shader_parameter("canvas_size"), cv, "%s：玻璃边 canvas_size = 画布" % tag)
	_eq(mat.get_shader_parameter("rect"), Vector4(want.position.x, want.position.y, want.size.x, want.size.y),
		"%s：玻璃边 rect = seat_rect" % tag)
	print("smoke_office 比例 %s：画布 %s，倍数 %s，World %s，seat_rect %s，投影 %s，feed %s" % [tag, cv, k,
		office.world_viewport().size, want, got, gr.feed_size()])


static func _close(a: Rect2, b: Rect2, tol: float) -> bool:
	return a.position.distance_to(b.position) <= tol and a.end.distance_to(b.end) <= tol


## 21:9 下切低清：World 高约 270、比例同画布；关掉回高 540。
func _lowres_checks(gr: GameRoot, office: OfficeView) -> void:
	await _resize(Vector2i(3440, 1440))
	var cv := Vector2i(3440, 1440)
	gr.game.set_lowres(true)
	await t.process_frame
	var w := office.world_viewport().size
	_eq(w, ViewFit.world_size(cv, OfficeView.LOW_HEIGHT), "21:9 低清：World 跟窗口比例（%s）" % [w])
	_ok(absf(w.x - w.y * float(cv.x) / cv.y) <= 1.0 and w.y >= OfficeView.LOW_HEIGHT, "21:9 低清：%s 比例 = %s" % [w, cv])
	_ok(_close(office.projected_screen_rect(), office.seat_rect(), TOL), "21:9 低清：投影仍与 seat_rect 对齐")
	print("smoke_office 比例 21:9 低清：窗口 %s，World %s" % [cv, w])
	gr.game.set_lowres(false)
	await t.process_frame
	_eq(office.world_viewport().size, ViewFit.world_size(cv, OfficeView.HIGH_HEIGHT), "关低清回高 540")


## 16:10 下鼠标点第 1 张手牌（经容器转发进 2D）仍选中；Esc 取消选中。
func _click_check(gr: GameRoot) -> void:
	await _resize(Vector2i(2560, 1600))
	t.call("_click_game", gr, gr.game.card_view(1))
	await t.process_frame
	_eq(gr.game.selected, 1, "16:10：鼠标点第 1 张手牌命中")
	t.call("_key", KEY_ESCAPE)
	await t.process_frame
	await t.process_frame
	_eq(gr.game.selected, -1, "16:10：Esc 取消选中")
