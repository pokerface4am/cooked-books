extends SceneTree
## Headless sanity check for the Win95 theme.
##   tools\godot.cmd --headless --path <repo> -s res://theme/theme_check.gd
## Exit 0 = all checks passed, 1 = at least one failed.

const THEME_PATH := "res://theme/win95.tres"
const FONT_PATH := "res://fonts/fusion-pixel-12px-monospaced-zh_hans.ttf"

const PNGS := [
	"raised", "sunken", "field", "titlebar", "pressed", "progress_fill",
	"progress_fill_red", "card", "card_selected", "card_fake", "card_clean",
	"header", "scroll_track",
]

## Variations the game UI references by exact name.
const BOX_VARIATIONS := [
	"TitleBar", "CellPanel", "CellFake", "CellClean", "CellBig", "CellLit",
	"CardPanel", "CardSelected", "HandCardFake", "HandCardClean", "CellHeader",
]

## [stylebox name, theme type]
const STYLEBOXES := [
	["panel", "Panel"], ["panel", "PanelContainer"],
	["normal", "Button"], ["hover", "Button"], ["pressed", "Button"], ["disabled", "Button"],
	["normal", "LineEdit"], ["background", "ProgressBar"], ["fill", "ProgressBar"],
	["fill", "ProgressRed"], ["scroll", "VScrollBar"], ["grabber", "VScrollBar"],
	["panel", "ScrollContainer"],
]

var _fails := 0


func _initialize() -> void:
	var theme: Theme = load(THEME_PATH)
	_check(theme != null, "load " + THEME_PATH)
	if theme == null:
		quit(1)
		return
	_check(theme.default_font != null, "default_font set")
	_check(theme.default_font != null and theme.default_font.resource_path == FONT_PATH,
		"default_font is " + FONT_PATH)
	_check(theme.default_font_size == 12, "default_font_size == 12")
	_check_font_import(theme.default_font as FontFile)
	_check(theme.get_color("font_color", "Label") == Color("#101010"), "Label font_color #101010")
	_check(theme.get_color("font_disabled_color", "Button") == Color("#808080"), "Button font_disabled_color #808080")
	_check(theme.get_font_size("font_size", "TitleLarge") == 24, "TitleLarge font_size 24")

	for v: String in BOX_VARIATIONS:
		_check(theme.is_type_variation(v, "PanelContainer"), "variation %s -> PanelContainer" % v)
		for s: String in ["panel", "normal", "hover", "pressed", "disabled"]:
			_check(theme.has_stylebox(s, v), "stylebox %s/%s" % [v, s])
		_check(theme.has_color("font_color", v), "color %s/font_color" % v)
	_check(theme.get_color("font_color", "TitleBar") == Color.WHITE, "TitleBar white text")
	_check(theme.get_color("font_color", "CellLit") == Color.WHITE, "CellLit white text")
	_check((theme.get_stylebox("panel", "CellFake") as StyleBoxFlat).bg_color == Color("#ffe0e0"), "CellFake #ffe0e0")
	_check((theme.get_stylebox("panel", "CellClean") as StyleBoxFlat).bg_color == Color("#e0f5e0"), "CellClean #e0f5e0")
	_check((theme.get_stylebox("panel", "CellBig") as StyleBoxFlat).bg_color == Color("#fff6b8"), "CellBig #fff6b8")
	_check((theme.get_stylebox("panel", "CellLit") as StyleBoxFlat).bg_color == Color("#000080"), "CellLit #000080")

	for pair: Array in STYLEBOXES:
		_check(theme.has_stylebox(pair[0], pair[1]), "stylebox %s/%s" % [pair[1], pair[0]])

	for p: String in PNGS:
		var path := "res://theme/%s.png" % p
		_check(FileAccess.file_exists(path), "file " + path)
		_check(ResourceLoader.exists(path), "imported " + path)
	_check(ResourceLoader.exists("res://theme/crt_material.tres"), "crt_material.tres")
	var mat: ShaderMaterial = load("res://theme/crt_material.tres")
	_check(mat != null and mat.shader != null, "crt material has shader")
	_check(FileAccess.file_exists("res://fonts/OFL.txt"), "fonts/OFL.txt present")

	print("theme_check: %s (%d failed)" % ["PASS" if _fails == 0 else "FAIL", _fails])
	quit(0 if _fails == 0 else 1)


func _check_font_import(font: FontFile) -> void:
	if font == null:
		_check(false, "font is FontFile")
		return
	_check(font.antialiasing == TextServer.FONT_ANTIALIASING_NONE, "font antialiasing = none")
	_check(font.hinting == TextServer.HINTING_NONE, "font hinting = none")
	_check(font.subpixel_positioning == TextServer.SUBPIXEL_POSITIONING_DISABLED, "font subpixel = disabled")
	_check(not font.generate_mipmaps, "font mipmaps off")


func _check(cond: bool, what: String) -> void:
	if cond:
		print("  ok   ", what)
	else:
		_fails += 1
		printerr("  FAIL ", what)
