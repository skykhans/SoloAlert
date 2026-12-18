class_name UITheme
extends RefCounted
## Builds the Red Alert metallic command-console UI Theme, 3D bevel styles, and shared CJK SystemFont.

static var _shared_font: SystemFont = null
static var _bold_font: FontVariation = null
static var _display_font: FontVariation = null
const COMMAND := preload("res://art/command.png")
const CONSOLE := preload("res://art/console.png")
enum Plate { FRAME, WELL, BUTTON, HOVER, ACTIVE, DISABLED, PRIMARY, HOT, DOWN, HEADER }
static var _plates: Dictionary = {}

static func get_system_font() -> SystemFont:
	if _shared_font == null:
		var sys_font := SystemFont.new()
		sys_font.font_names = PackedStringArray([
			"Microsoft YaHei UI",
			"PingFang SC",
			"Noto Sans CJK SC",
			"Segoe UI",
		])
		sys_font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
		sys_font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
		_shared_font = sys_font
	return _shared_font

static func get_bold_font() -> FontVariation:
	if _bold_font == null:
		var fv := FontVariation.new()
		fv.base_font = get_system_font()
		fv.variation_embolden = 0.25
		_bold_font = fv
	return _bold_font

static func get_display_font() -> FontVariation:
	if _display_font == null:
		var fv := FontVariation.new()
		fv.base_font = get_system_font()
		fv.variation_embolden = 0.35
		fv.spacing_glyph = 6
		_display_font = fv
	return _display_font

# Nine-slice the metalwork so rivets and edge highlights keep their size at any resolution.
static func plate(kind: Plate) -> StyleBoxTexture:
	if _plates.has(kind): return _plates[kind]
	var box := StyleBoxTexture.new()
	box.texture = CONSOLE
	var edge := 14 if kind == Plate.FRAME else 3 if kind == Plate.WELL else 12
	box.region_rect = Rect2(0, kind * 96, 384, 96) if kind <= Plate.WELL else Rect2(0, 192 + (kind - 2) * 36, 384, 36)
	box.set_texture_margin_all(edge)
	box.set_content_margin_all(3 if kind <= Plate.WELL else 6)
	box.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	if kind <= Plate.WELL:
		box.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	_plates[kind] = box
	return box

static func style_primary_cta(btn: Button) -> void:
	btn.add_theme_stylebox_override("normal", plate(Plate.PRIMARY))
	btn.add_theme_stylebox_override("hover", plate(Plate.HOT))
	btn.add_theme_stylebox_override("pressed", plate(Plate.DOWN))
	btn.add_theme_color_override("font_color", Color("fff4dc"))
	btn.add_theme_font_override("font", get_bold_font())

static func create_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = get_system_font()
	theme.default_font_size = 14
	for control in ["PanelContainer", "Panel", "PopupPanel", "PopupMenu"]:
		theme.set_stylebox("panel", control, plate(Plate.FRAME))
	var dialog: StyleBoxTexture = plate(Plate.FRAME).duplicate()
	dialog.set_content_margin_all(18)
	theme.set_stylebox("panel", "AcceptDialog", dialog)
	var title_bar: StyleBoxTexture = plate(Plate.HEADER).duplicate()
	title_bar.expand_margin_top = 36
	theme.set_stylebox("embedded_border", "Window", title_bar)
	theme.set_color("title_color", "Window", Color("ffdc91"))
	theme.set_font("title_font", "Window", get_bold_font())
	theme.set_font_size("title_font_size", "Window", 17)
	theme.set_constant("title_height", "Window", 36)
	theme.set_constant("close_h_offset", "Window", 28)
	theme.set_constant("buttons_separation", "AcceptDialog", 16)
	theme.set_constant("buttons_min_width", "AcceptDialog", 156)
	theme.set_constant("buttons_min_height", "AcceptDialog", 40)
	for style in ["slider", "grabber_area", "grabber_area_highlight"]:
		var rail := StyleBoxFlat.new()
		rail.set_content_margin_all(4)
		rail.bg_color = Color("0e181b") if style == "slider" else Color("efa643")
		rail.border_color = Color("080e10")
		rail.set_border_width_all(1)
		theme.set_stylebox(style, "HSlider", rail)
	theme.set_stylebox("hover", "PopupMenu", plate(Plate.ACTIVE))
	theme.set_constant("v_separation", "PopupMenu", 10)
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = Color("ffd188")
	focus.set_border_width_all(1)
	for control in ["Button", "OptionButton"]:
		theme.set_stylebox("normal", control, plate(Plate.BUTTON))
		theme.set_stylebox("hover", control, plate(Plate.HOVER))
		theme.set_stylebox("pressed", control, plate(Plate.ACTIVE))
		theme.set_stylebox("hover_pressed", control, plate(Plate.ACTIVE))
		theme.set_stylebox("disabled", control, plate(Plate.DISABLED))
		theme.set_stylebox("focus", control, focus)
		theme.set_color("font_color", control, Color("eee9d9"))
		theme.set_color("font_hover_color", control, Color("ffda86"))
		theme.set_color("font_pressed_color", control, Color("ffdf91"))
		theme.set_color("font_disabled_color", control, Color("82908e"))
		theme.set_constant("outline_size", control, 2)
		theme.set_color("font_outline_color", control, Color("0b1013b0"))
	theme.set_color("font_color", "Label", Color("e3e5db"))
	return theme
