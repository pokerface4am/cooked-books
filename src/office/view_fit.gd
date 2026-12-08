class_name ViewFit
extends RefCounted
## 显示适配的纯计算（静态函数，无状态），OfficeView / GameRoot / Shell 共用。
## project.godot：canvas_items + expand + fractional。根画布 = 窗口按 k 倍（小数）缩放后的可见区：
## 一边是 960 或 540 基准，另一边按窗口比例伸长（16:10 → 960×600，21:9 → 1290×540，5:4 → 960×768），
## 所以 3D 画面任何比例都铺满窗口、不变形；需要「整数倍清晰」与「固定 16:9」的部分在这里各自修正：
##   · world_size：3D World SubViewport 分辨率。高 ≥ 目标高（540 / 低清 270），宽高比与**物理窗口**严格相等——
##     画布尺寸是取整过的（2560×1570 → 960×588，两轴倍数差千分之几），World → 画布 → 屏幕两次拉伸合起来必须等比，
##     否则 16:9 的屏幕面投影出来就不是 16:9，坐下时与 2D 层差 1~3 物理像素；
##   · seat_rect：坐下时 2D 游戏占的矩形 = 放进「物理窗口 × fill」的最大 16:9，取整到物理像素、居中，再换回画布坐标；
##   · fit_shell：外壳 CanvasLayer 把有效倍数修正成 floor(k)（Win95 像素字清晰），_ui 铺满整个窗口
##     （遮罩盖满全屏、CenterContainer 把窗口放正中，偏移取整到层像素 = 物理像素整数）。

const ASPECT := 16.0 / 9.0
## 精确比例的分辨率最多比目标高多少（画布宽高互质时精确解可能很大，超过就退回近似比例）
const MAX_OVER := 1.5


## 根画布尺寸（expand 后才是真画布，960×600 之类）。
static func canvas_size(vp: Viewport) -> Vector2:
	return vp.get_visible_rect().size


## 根视口每个画布像素对应的物理像素（各轴；画布取整后两轴会差千分之几）。无头启动时窗口是 64×64，会远小于 1。
static func pixel_scale(vp: Viewport) -> Vector2:
	return vp.get_final_transform().get_scale()


## 物理窗口尺寸（画布 × 各轴倍数，取整）。
static func physical_size(vp: Viewport) -> Vector2i:
	return Vector2i((canvas_size(vp) * pixel_scale(vp)).round())


## 3D SubViewport 尺寸：宽高比 = phys（物理窗口）比、高 ≥ target_h 的最小整数解（phys / gcd 的整数倍）；
## 精确解高度超过 target_h × MAX_OVER（宽高几乎互质）时退回「高 = target_h、宽向上取整」（比例误差 < 1 px）。
static func world_size(phys: Vector2i, target_h: int) -> Vector2i:
	if phys.x <= 0 or phys.y <= 0:
		return Vector2i(roundi(target_h * ASPECT), target_h)
	var unit := phys / _gcd(phys.x, phys.y)
	var m := maxi(1, ceili(float(target_h) / unit.y))
	if unit.y * m <= target_h * MAX_OVER:
		return unit * m
	return Vector2i(ceili(target_h * float(phys.x) / phys.y), target_h)


## 坐下时 2D 层的矩形（画布坐标）：物理窗口 × fill 里放得下的最大 16:9（宽屏按高算、窄屏按宽算），
## 尺寸与位置取整到物理像素（2D 贴图 1:1 落在像素格上），居中；k < 1（窗口比基准小）时按画布像素算。
static func seat_rect(canvas: Vector2, k: Vector2, fill: float) -> Rect2:
	var q := Vector2(maxf(k.x, 1.0), maxf(k.y, 1.0))
	var phys := canvas * q
	var box := phys * fill
	var sz := Vector2(box.y * ASPECT, box.y)
	if sz.x > box.x:
		sz = Vector2(box.x, box.x / ASPECT)
	sz = sz.round()
	var pos := ((phys - sz) * 0.5).round()
	return Rect2(pos / q, sz / q)


## 外壳层的缩放：根画布已被拉伸 k 倍，层再乘 floor(k) / k → 有效倍数 floor(k)。
## k < 1（窗口比 960×540 还小）时不修正（= 1，跟根画布一起缩小，免得窗口被裁掉）。
static func shell_scale(k: Vector2) -> Vector2:
	return Vector2(floorf(k.x) / k.x if k.x >= 1.0 else 1.0, floorf(k.y) / k.y if k.y >= 1.0 else 1.0)


## 外壳层对齐：层变换 = shell_scale（原点 0）；_ui 不用锚点，尺寸 = 画布 / 缩放（即整个窗口）。
## 窗口尺寸变化时由 Shell 经 root.size_changed 再调一次。
static func fit_shell(layer: CanvasLayer, ui: Control) -> void:
	var vp := layer.get_viewport()
	if vp == null:
		return
	var s := shell_scale(pixel_scale(vp))
	layer.transform = Transform2D(0.0, s, 0.0, Vector2.ZERO)
	ui.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ui.position = Vector2.ZERO
	ui.size = canvas_size(vp) / s


static func _gcd(a: int, b: int) -> int:
	while b != 0:
		var t := a % b
		a = b
		b = t
	return maxi(a, 1)
