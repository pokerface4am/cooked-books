class_name UIPalette
extends RefCounted
## 界面语义色（A 方向 Win95 皮）与 StyleBox 工具。
## 这些颜色表达的是游戏状态（假账 / 合规 / 大数 / 本回合 / 重算中），不随主题变，所以由代码直接设；
## 窗体、按钮、普通字体等通用外观交给 res://theme/win95.tres（不存在时用 fallback_theme()）。

const FACE := Color("#c3c7c3")        ## 窗体米灰
const NAVY := Color("#000080")        ## 标题栏 / 重算反白
const DESKTOP := Color("#008080")
const WHITE := Color("#ffffff")
const INK := Color("#101010")
const MUTED := Color("#5a5f5a")
const SHADOW := Color("#404040")
const FAKE_BG := Color("#ffe0e0")
const CLEAN_BG := Color("#e0f5e0")
const BIG_BG := Color("#fff6b8")      ## 值 ≥ BIG_VALUE
const SELECTED_BG := Color("#f6d98a") ## 选中的手牌
const THIS_TURN := Color("#ff8c00")   ## 本回合放的牌：橙色边
const FAKE_INK := Color("#b2452c")
const CLEAN_INK := Color("#2a7d4f")
const DANGER_BG := Color("#ffc8c0")
const DANGER := Color("#c00000")
const DEP_BORDER := Color("#008080")  ## 被悬停格喂给的格
const EMPTY_INK := Color("#9aa09a")
const GRID_LINE := Color("#808080")
const TIP_BG := Color("#ffffe1")      ## 卡面 tooltip（Win95 提示条的淡黄）
const HATCH := Color(0.35, 0.37, 0.35, 0.45)  ## 审计季不计入利润的格：灰色斜纹
const FLASH_BG := Color("#fff27a")    ## 年初公示时右栏规则面板闪一下的黄

const BIG_VALUE := 1000.0


## 纯色底 + 等宽边框。
static func box(bg: Color, border: Color = SHADOW, width: int = 1, pad: int = 3) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(width)
	sb.set_content_margin_all(pad)
	return sb


## 面板底：生效主题里有 variation 的 panel 样式（win95.tres 定义的 CellFake / HandCardFake 等）就切到该变体，
## 否则用 fallback（纯色 StyleBoxFlat）覆盖。ctrl 须已在场景树里（才能找到上层设的主题）。
static func apply_panel(ctrl: Control, variation: String, fallback: StyleBox) -> void:
	if ctrl.is_inside_tree() and ctrl.has_theme_stylebox("panel", variation):
		ctrl.theme_type_variation = variation
		ctrl.remove_theme_stylebox_override("panel")
	else:
		ctrl.theme_type_variation = ""
		ctrl.add_theme_stylebox_override("panel", fallback)


## 主题里 variation 的 panel 样式；没有则返回 fallback。用于把 PanelContainer 变体样式借给 Label（标题栏 / 表头）。
static func themed_box(ctrl: Control, variation: String, fallback: StyleBox) -> StyleBox:
	if ctrl.is_inside_tree() and ctrl.has_theme_stylebox("panel", variation):
		return ctrl.get_theme_stylebox("panel", variation)
	return fallback


## 主界面主题：path 存在且能加载就用它，否则用 fallback_theme()。
static func load_theme(path: String) -> Theme:
	if path != "" and ResourceLoader.exists(path):
		var th := load(path) as Theme
		if th != null:
			return th
		push_warning("UIPalette：%s 加载失败，用回退主题" % path)
	return fallback_theme()


## 从 ctrl 往上找第一个设了 theme 的祖先（拖拽预览不在主界面子树里，要手动把主题带过去）。
static func find_theme(ctrl: Node) -> Theme:
	var n := ctrl
	while n != null:
		if n is Control and (n as Control).theme != null:
			return (n as Control).theme
		n = n.get_parent()
	return null


## win95.tres 不存在时的最小主题：米灰窗体、黑字、小字号，保证默认主题下也读得清。
## 类型变体（主题文件可按名覆盖）：
##   SmallLabel  公式 / 角色 / 说明等小字
##   ValueLabel  格值
##   HeaderLabel 面板标题
static func fallback_theme() -> Theme:
	var th := Theme.new()
	th.default_font_size = 12
	th.set_stylebox("panel", "PanelContainer", box(FACE, SHADOW, 1, 4))
	th.set_color("font_color", "Label", INK)
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var bg := FACE.darkened(0.08) if state == "pressed" else FACE
		th.set_stylebox(state, "Button", box(bg, SHADOW, 1, 4))
	th.set_color("font_color", "Button", INK)
	th.set_color("font_hover_color", "Button", INK)
	th.set_color("font_pressed_color", "Button", INK)
	th.set_color("font_disabled_color", "Button", MUTED)
	th.set_stylebox("background", "ProgressBar", box(WHITE, SHADOW, 1, 0))
	th.set_stylebox("fill", "ProgressBar", box(NAVY, NAVY, 0, 0))
	th.set_type_variation("SmallLabel", "Label")
	th.set_font_size("font_size", "SmallLabel", 10)
	th.set_color("font_color", "SmallLabel", MUTED)
	th.set_type_variation("ValueLabel", "Label")
	th.set_font_size("font_size", "ValueLabel", 14)
	th.set_type_variation("HeaderLabel", "Label")
	th.set_font_size("font_size", "HeaderLabel", 12)
	th.set_color("font_color", "HeaderLabel", NAVY)
	return th
