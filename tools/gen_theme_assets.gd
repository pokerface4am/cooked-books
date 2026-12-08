extends SceneTree
## Win95 theme generator for "Cooked Books".
##
## Usage (run through tools\gen_theme.cmd, which calls the steps in order):
##   godot --headless --path <repo> -s res://tools/gen_theme_assets.gd -- pngs
##   godot --headless --path <repo> -s res://tools/gen_theme_assets.gd -- fontcfg
##   godot --headless --path <repo> -s res://tools/gen_theme_assets.gd -- theme
##
##   pngs    : draw every theme/*.png from code (pure color blocks, no art files)
##   fontcfg : force pixel-crisp import params into fonts/<font>.ttf.import
##   theme   : build theme/win95.tres + theme/crt_material.tres from the
##             imported PNGs and font (needs `--import` to have run first)
##
## Re-runnable: everything is overwritten from the constants below, so to
## change a color or font size edit this file and run tools\gen_theme.cmd.

# ---------------------------------------------------------------- palette
const FACE := Color("#c3c7c3")       # window / button face
const WHITE := Color("#ffffff")
const DARK := Color("#404040")       # outer shadow
const LIGHT := Color("#dfdfdf")      # inner highlight
const SHADOW := Color("#808080")     # inner shadow
const NAVY := Color("#000080")
const RED := Color("#cc0000")
const GRID := Color("#c9c9c9")       # cell hairline
const INK := Color("#101010")        # default text
const INK_DISABLED := Color("#808080")
const CLEAR := Color(0, 0, 0, 0)

const C_FAKE := Color("#ffe0e0")
const C_CLEAN := Color("#e0f5e0")
const C_BIG := Color("#fff6b8")
const C_SELECTED := Color("#f6d98a")
const C_TOOLTIP := Color("#ffffe1")

# ---------------------------------------------------------------- sizes
const FONT_PATH := "res://fonts/fusion-pixel-12px-monospaced-zh_hans.ttf"
const FONT_SIZE := 12
const FONT_SIZE_LARGE := 24          # 2x of the 12px grid, stays pixel-perfect
const BEVEL_TEX := 8                 # bevel textures are 8x8
# 2px bevel + 1px of center color inside the fixed border region, so that
# linear texture filtering never blends the bevel into the stretched center.
const BEVEL_MARGIN := 3
const PROGRESS_PAD := 3              # transparent inset around the progress blocks

const DIR := "res://theme/"
const THEME_PATH := "res://theme/win95.tres"
const SHADER_PATH := "res://theme/crt.gdshader"
const CRT_MATERIAL_PATH := "res://theme/crt_material.tres"

## Defaults written into crt_material.tres (keep in sync with crt.gdshader).
const CRT_PARAMS := {
	"line_strength": 0.10,
	"line_period": 3.0,
	"use_screen_pixels": true,
	"vignette_strength": 0.25,
	"vignette_inner": 0.55,
	"vignette_outer": 0.95,
	"vignette_color": Color(0.0, 0.0, 40.0 / 255.0),
	"green_tint": 0.0,
	"tint_color": Color(0.2, 1.0, 0.4),
}

## Theme type variations the game UI references by exact name.
const VARIATION_BASE := "PanelContainer"

## State stylebox names set on every "box" variation, so the variation works
## whether the UI applies it to a PanelContainer/Panel ("panel"),
## a Label ("normal") or a Button (normal/hover/pressed/...).
const BOX_STATES := ["panel", "normal", "hover", "pressed", "hover_pressed", "disabled"]
const FONT_COLOR_NAMES := [
	"font_color", "font_hover_color", "font_pressed_color",
	"font_hover_pressed_color", "font_focus_color",
]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var mode: String = args[0] if args.size() > 0 else ""
	var ok := false
	match mode:
		"pngs":
			ok = _make_pngs()
		"fontcfg":
			ok = _patch_font_import()
		"theme":
			ok = _make_theme() and _make_crt_material()
		_:
			push_error("gen_theme_assets: mode must be one of pngs | fontcfg | theme, got '%s'" % mode)
	quit(0 if ok else 1)


# ================================================================= PNGs

## Returns {file_name: Image} for every generated texture.
func _png_specs() -> Dictionary:
	return {
		# Raised: outer TL white / BR #404040, inner TL #dfdfdf / BR #808080.
		"raised.png": _bevel(BEVEL_TEX, WHITE, DARK, LIGHT, SHADOW, FACE),
		# Sunken (Win95 field style): outer TL #808080, inner TL #404040,
		# inner BR #dfdfdf, outer BR white.
		"sunken.png": _bevel(BEVEL_TEX, SHADOW, WHITE, DARK, LIGHT, FACE),
		"field.png": _bevel(BEVEL_TEX, SHADOW, WHITE, DARK, LIGHT, WHITE),
		# Pressed button: the raised bevel mirrored (dark outside TL).
		"pressed.png": _bevel(BEVEL_TEX, DARK, WHITE, SHADOW, LIGHT, FACE),
		"titlebar.png": _flat(4, 4, NAVY),
		# Raised cards with colored faces.
		"card.png": _bevel(BEVEL_TEX, WHITE, DARK, LIGHT, SHADOW, WHITE),
		"card_selected.png": _bevel(BEVEL_TEX, WHITE, DARK, LIGHT, SHADOW, C_SELECTED),
		"card_fake.png": _bevel(BEVEL_TEX, WHITE, DARK, LIGHT, SHADOW, C_FAKE),
		"card_clean.png": _bevel(BEVEL_TEX, WHITE, DARK, LIGHT, SHADOW, C_CLEAN),
		# Column/row header: 1px raised (white TL, #404040 BR).
		"header.png": _bevel1(4, WHITE, DARK, FACE),
		# Win95 progress: 8px block + 2px gap (10x8 tile), tiled horizontally,
		# wrapped in a transparent PROGRESS_PAD border (-> 16x14 PNG).
		"progress_fill.png": _blocks(10, 8, 8, PROGRESS_PAD, NAVY),
		"progress_fill_red.png": _blocks(10, 8, 8, PROGRESS_PAD, RED),
		# Win95 scrollbar track: 1px checker of white / face.
		"scroll_track.png": _checker(2, WHITE, FACE),
	}


func _make_pngs() -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var specs := _png_specs()
	for file_name: String in specs:
		var img: Image = specs[file_name]
		var path := DIR + file_name
		var err := img.save_png(path)
		if err != OK:
			push_error("save_png failed: %s (%s)" % [path, error_string(err)])
			return false
		print("png  ", path, "  ", img.get_width(), "x", img.get_height())
	return true


func _new_image(w: int, h: int) -> Image:
	return Image.create(w, h, false, Image.FORMAT_RGBA8)


func _flat(w: int, h: int, c: Color) -> Image:
	var img := _new_image(w, h)
	img.fill(c)
	return img


## Two-ring Win95 bevel. Bottom/right colors win at the off-diagonal corners,
## exactly like the classic 3D border.
func _bevel(n: int, outer_tl: Color, outer_br: Color, inner_tl: Color,
		inner_br: Color, center: Color) -> Image:
	var img := _new_image(n, n)
	for y in n:
		for x in n:
			var c := center
			if x == n - 1 or y == n - 1:
				c = outer_br
			elif x == 0 or y == 0:
				c = outer_tl
			elif x == n - 2 or y == n - 2:
				c = inner_br
			elif x == 1 or y == 1:
				c = inner_tl
			img.set_pixel(x, y, c)
	return img


func _bevel1(n: int, tl: Color, br: Color, center: Color) -> Image:
	var img := _new_image(n, n)
	for y in n:
		for x in n:
			var c := center
			if x == n - 1 or y == n - 1:
				c = br
			elif x == 0 or y == 0:
				c = tl
			img.set_pixel(x, y, c)
	return img


func _blocks(w: int, h: int, block_w: int, pad: int, c: Color) -> Image:
	var img := _new_image(w + pad * 2, h + pad * 2)
	img.fill(CLEAR)
	img.fill_rect(Rect2i(pad, pad, block_w, h), c)
	return img


func _checker(n: int, a: Color, b: Color) -> Image:
	var img := _new_image(n, n)
	for y in n:
		for x in n:
			img.set_pixel(x, y, a if (x + y) % 2 == 0 else b)
	return img


# ================================================================= font import

## Import params forced onto the pixel font (Godot defaults are
## antialiasing=1, hinting=3, subpixel_positioning=4).
const FONT_IMPORT_PARAMS := {
	"antialiasing": "0",          # none
	"hinting": "0",               # none
	"subpixel_positioning": "0",  # disabled
	"generate_mipmaps": "false",
}


func _patch_font_import() -> bool:
	var import_path := ProjectSettings.globalize_path(FONT_PATH + ".import")
	if not FileAccess.file_exists(import_path):
		push_error("missing %s - run `godot --headless --import` first" % import_path)
		return false
	var text := FileAccess.get_file_as_string(import_path)
	var lines := text.split("\n")
	var seen := {}
	var changed := false
	var in_params := false
	for i in lines.size():
		var line := lines[i]
		if line.begins_with("["):
			in_params = line.strip_edges() == "[params]"
			continue
		if not in_params:
			continue
		var eq := line.find("=")
		if eq < 0:
			continue
		var key := line.substr(0, eq)
		if FONT_IMPORT_PARAMS.has(key):
			seen[key] = true
			var want: String = "%s=%s" % [key, FONT_IMPORT_PARAMS[key]]
			if line != want:
				print("font import: ", line, "  ->  ", want)
				lines[i] = want
				changed = true
	for key: String in FONT_IMPORT_PARAMS:
		if not seen.has(key):
			lines.append("%s=%s" % [key, FONT_IMPORT_PARAMS[key]])
			print("font import: add ", key, "=", FONT_IMPORT_PARAMS[key])
			changed = true
	if changed:
		var f := FileAccess.open(import_path, FileAccess.WRITE)
		if f == null:
			push_error("cannot write %s" % import_path)
			return false
		f.store_string("\n".join(lines))
		f.close()
	print("font import params ", "patched" if changed else "already ok")
	return true


# ================================================================= theme

func _make_theme() -> bool:
	var font: FontFile = load(FONT_PATH)
	if font == null:
		push_error("cannot load font %s (import it first)" % FONT_PATH)
		return false
	var t := Theme.new()
	t.default_font = font
	t.default_font_size = FONT_SIZE

	_setup_basic_text(t)
	_setup_panels(t)
	_setup_buttons(t)
	_setup_line_edit(t)
	_setup_progress(t)
	_setup_scroll(t)
	_setup_popups(t)
	_setup_variations(t)

	var err := ResourceSaver.save(t, THEME_PATH)
	if err != OK:
		push_error("save theme failed: %s" % error_string(err))
		return false
	print("theme ", THEME_PATH, " saved")
	return true


func _tex(file_name: String) -> Texture2D:
	var tex: Texture2D = load(DIR + file_name)
	assert(tex != null, "texture %s not imported" % file_name)
	return tex


## Nine-patch box from one of the generated textures.
func _sbt(file_name: String, margin: int, pad_h: float, pad_v: float) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	sb.texture = _tex(file_name)
	sb.texture_margin_left = margin
	sb.texture_margin_top = margin
	sb.texture_margin_right = margin
	sb.texture_margin_bottom = margin
	_pad(sb, pad_h, pad_v)
	return sb


func _pad(sb: StyleBox, h: float, v: float) -> void:
	sb.content_margin_left = h
	sb.content_margin_right = h
	sb.content_margin_top = v
	sb.content_margin_bottom = v


func _bevel_box(file_name: String, pad_h: float = 4, pad_v: float = 4) -> StyleBoxTexture:
	return _sbt(file_name, BEVEL_MARGIN, pad_h, pad_v)


## Flat spreadsheet cell: solid fill + 1px hairline.
func _cell_box(bg: Color, border: Color = GRID) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.anti_aliasing = false
	_pad(sb, 3, 2)
	return sb


func _empty(pad_h: float = 0, pad_v: float = 0) -> StyleBoxEmpty:
	var sb := StyleBoxEmpty.new()
	_pad(sb, pad_h, pad_v)
	return sb


func _set_font_colors(t: Theme, type: String, c: Color, disabled: Color = INK_DISABLED) -> void:
	for n: String in FONT_COLOR_NAMES:
		t.set_color(n, type, c)
	t.set_color("font_disabled_color", type, disabled)


func _setup_basic_text(t: Theme) -> void:
	t.set_color("font_color", "Label", INK)
	t.set_color("default_color", "RichTextLabel", INK)
	var line := StyleBoxLine.new()
	line.color = SHADOW
	line.thickness = 1
	t.set_stylebox("separator", "HSeparator", line)
	var vline := StyleBoxLine.new()
	vline.color = SHADOW
	vline.thickness = 1
	vline.vertical = true
	t.set_stylebox("separator", "VSeparator", vline)


func _setup_panels(t: Theme) -> void:
	var raised := _bevel_box("raised.png")
	t.set_stylebox("panel", "Panel", raised)
	t.set_stylebox("panel", "PanelContainer", raised)
	t.set_stylebox("panel", "ScrollContainer", _empty())


func _setup_buttons(t: Theme) -> void:
	var normal := _bevel_box("raised.png", 6, 3)
	var pressed := _bevel_box("pressed.png", 6, 3)
	# Win95 nudges the caption 1px down-right while pressed.
	pressed.content_margin_left = 7
	pressed.content_margin_top = 4
	pressed.content_margin_right = 5
	pressed.content_margin_bottom = 2
	for type: String in ["Button"]:
		t.set_stylebox("normal", type, normal)
		t.set_stylebox("hover", type, normal)
		t.set_stylebox("disabled", type, normal)
		t.set_stylebox("pressed", type, pressed)
		t.set_stylebox("hover_pressed", type, pressed)
		t.set_stylebox("focus", type, _empty())
		_set_font_colors(t, type, INK)
	# CheckBox / CheckButton inherit Button in the lookup chain; keep them flat
	# so they don't render as raised buttons (their icons come from the default theme).
	for type: String in ["CheckBox", "CheckButton"]:
		for s: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
			t.set_stylebox(s, type, _empty(2, 2))
		t.set_stylebox("focus", type, _empty())
		_set_font_colors(t, type, INK)


func _setup_line_edit(t: Theme) -> void:
	var field := _bevel_box("field.png", 4, 3)
	var read_only := _bevel_box("sunken.png", 4, 3)
	for type: String in ["LineEdit", "TextEdit"]:
		t.set_stylebox("normal", type, field)
		t.set_stylebox("focus", type, _empty())
		t.set_stylebox("read_only", type, read_only)
		t.set_color("font_color", type, INK)
		t.set_color("font_readonly_color", type, INK_DISABLED)
		t.set_color("font_placeholder_color", type, INK_DISABLED)
		t.set_color("font_selected_color", type, WHITE)
		t.set_color("selection_color", type, NAVY)
		t.set_color("caret_color", type, INK)


func _progress_fill(file_name: String) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	sb.texture = _tex(file_name)
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	# ProgressBar draws `fill` over the whole bar (including the field bevel)
	# with width = min_width + ratio * (bar_width - min_width). The transparent
	# PROGRESS_PAD border as texture margin insets the blocks (2px bevel + 1px
	# white gap like Win95) and keeps the rect from ever going negative
	# (negative expand margins drew a stray block at ~1%).
	sb.texture_margin_left = PROGRESS_PAD
	sb.texture_margin_top = PROGRESS_PAD
	sb.texture_margin_right = PROGRESS_PAD
	sb.texture_margin_bottom = PROGRESS_PAD
	# content_margin_* stay at -1 so get_minimum_size() falls back to the
	# texture margins (6px wide); ProgressBar then fills linearly from 0.
	return sb


func _setup_progress(t: Theme) -> void:
	t.set_stylebox("background", "ProgressBar", _bevel_box("field.png", 3, 3))
	t.set_stylebox("fill", "ProgressBar", _progress_fill("progress_fill.png"))
	t.set_color("font_color", "ProgressBar", INK)
	t.set_constant("outline_size", "ProgressBar", 0)
	# Red gauge variant (prototype `.gauge.red`).
	t.set_type_variation("ProgressRed", "ProgressBar")
	t.set_stylebox("fill", "ProgressRed", _progress_fill("progress_fill_red.png"))


func _setup_scroll(t: Theme) -> void:
	var track := StyleBoxTexture.new()
	track.texture = _tex("scroll_track.png")
	track.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	track.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	_pad(track, 8, 8)  # 16px thick scrollbars, as in Win95
	var grab := _bevel_box("raised.png", 4, 4)
	for type: String in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", type, track)
		t.set_stylebox("scroll_focus", type, track)
		t.set_stylebox("grabber", type, grab)
		t.set_stylebox("grabber_highlight", type, grab)
		t.set_stylebox("grabber_pressed", type, grab)


func _setup_popups(t: Theme) -> void:
	t.set_stylebox("panel", "PopupMenu", _bevel_box("raised.png", 3, 3))
	var hover := StyleBoxFlat.new()
	hover.bg_color = NAVY
	hover.anti_aliasing = false
	t.set_stylebox("hover", "PopupMenu", hover)
	t.set_color("font_color", "PopupMenu", INK)
	t.set_color("font_hover_color", "PopupMenu", WHITE)
	t.set_color("font_disabled_color", "PopupMenu", INK_DISABLED)
	var tip := StyleBoxFlat.new()
	tip.bg_color = C_TOOLTIP
	tip.border_color = Color.BLACK
	tip.set_border_width_all(1)
	tip.anti_aliasing = false
	_pad(tip, 4, 2)
	t.set_stylebox("panel", "TooltipPanel", tip)
	t.set_color("font_color", "TooltipLabel", INK)


## A variation usable on PanelContainer/Panel/Label/Button alike.
func _add_box_variation(t: Theme, name: String, box: StyleBox, text: Color,
		disabled_text: Color = INK_DISABLED) -> void:
	t.set_type_variation(name, VARIATION_BASE)
	for s: String in BOX_STATES:
		t.set_stylebox(s, name, box)
	t.set_stylebox("focus", name, _empty())
	_set_font_colors(t, name, text, disabled_text)


func _setup_variations(t: Theme) -> void:
	# Window title bar: navy flat, white text.
	_add_box_variation(t, "TitleBar", _sbt("titlebar.png", 0, 4, 2), WHITE, LIGHT)
	# Spreadsheet cells.
	_add_box_variation(t, "CellPanel", _cell_box(WHITE), INK)
	_add_box_variation(t, "CellFake", _cell_box(C_FAKE), INK)
	_add_box_variation(t, "CellClean", _cell_box(C_CLEAN), INK)
	_add_box_variation(t, "CellBig", _cell_box(C_BIG), INK)
	_add_box_variation(t, "CellLit", _cell_box(NAVY), WHITE, LIGHT)
	_add_box_variation(t, "CellHeader", _sbt("header.png", 2, 3, 2), INK)
	# Cards.
	_add_box_variation(t, "CardPanel", _bevel_box("card.png", 5, 4), INK)
	_add_box_variation(t, "CardSelected", _bevel_box("card_selected.png", 5, 4), INK)
	_add_box_variation(t, "HandCardFake", _bevel_box("card_fake.png", 5, 4), INK)
	_add_box_variation(t, "HandCardClean", _bevel_box("card_clean.png", 5, 4), INK)
	# Large heading text (24px = 2x pixel grid).
	t.set_type_variation("TitleLarge", "Label")
	t.set_font_size("font_size", "TitleLarge", FONT_SIZE_LARGE)
	t.set_color("font_color", "TitleLarge", INK)


# ================================================================= CRT material

func _make_crt_material() -> bool:
	var shader: Shader = load(SHADER_PATH)
	if shader == null:
		push_error("cannot load %s" % SHADER_PATH)
		return false
	var mat := ShaderMaterial.new()
	mat.shader = shader
	# Write concrete values (otherwise ResourceSaver stores `null` per uniform).
	for key: String in CRT_PARAMS:
		mat.set_shader_parameter(key, CRT_PARAMS[key])
	var err := ResourceSaver.save(mat, CRT_MATERIAL_PATH)
	if err != OK:
		push_error("save crt material failed: %s" % error_string(err))
		return false
	print("material ", CRT_MATERIAL_PATH, " saved")
	return true
