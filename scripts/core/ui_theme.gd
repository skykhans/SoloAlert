class_name UITheme
extends RefCounted
## Shared lettering, metalwork and gauges for the command console.

const FONT := preload("res://art/fonts/Command.ttf")
const INSTRUMENTS := preload("res://art/instruments.png")
static var _bold_font: FontVariation = null
static var _display_font: FontVariation = null
const COMMAND := preload("res://art/command.png")
const CONSOLE := preload("res://art/console.png")
enum Plate { FRAME, WELL, BUTTON, HOVER, ACTIVE, DISABLED, PRIMARY, HOT, DOWN, HEADER, READOUT }
static var _plates: Dictionary = {}

static func illuminate(control: Control, start: Color, duration := 0.16) -> void:
	if control.has_meta(&"illumination"):
		control.get_meta(&"illumination").kill()
	control.modulate = start
	var tween := control.create_tween().set_ignore_time_scale(true)
	control.set_meta(&"illumination", tween)
	tween.tween_property(control, "modulate", Color.WHITE, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_callback(control.remove_meta.bind(&"illumination"))

static func setup_button(button: Button) -> void:
	set_button_disabled(button, button.disabled)
	button.button_down.connect(illuminate.bind(button, Color("a9b5c1")))

static func set_button_disabled(button: Button, disabled: bool) -> void:
	button.disabled = disabled
	button.mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN if disabled else Control.CURSOR_POINTING_HAND

static func reveal_panel(panel: Control) -> void:
	illuminate(panel, Color(0.79, 0.88, 0.96, 0.48))

static func get_bold_font() -> FontVariation:
	if _bold_font == null:
		var fv := FontVariation.new()
		fv.base_font = FONT
		fv.variation_embolden = 0.22
		_bold_font = fv
	return _bold_font

static func get_display_font() -> FontVariation:
	if _display_font == null:
		var fv := FontVariation.new()
		fv.base_font = FONT
		fv.spacing_glyph = 6
		_display_font = fv
	return _display_font

# Nine-slice the metalwork so rivets and edge highlights keep their size at any resolution.
static func plate(kind: Plate) -> StyleBoxTexture:
	if _plates.has(kind): return _plates[kind]
	var box: StyleBoxTexture
	if kind == Plate.FRAME:
		box = instrument(Rect2(0, 100, 160, 96), 16)
		box.texture_margin_left = 40
		box.texture_margin_right = 40
	elif kind == Plate.READOUT:
		box = instrument(Rect2(160, 100, 116, 48), 13)
		box.content_margin_left = 17
		box.content_margin_right = 17
		box.content_margin_top = 10
		box.content_margin_bottom = 10
	else:
		box = StyleBoxTexture.new()
		box.texture = CONSOLE
		box.region_rect = Rect2(0, 96, 384, 96) if kind == Plate.WELL else Rect2(0, 192 + (kind - 2) * 36, 384, 36)
		box.set_texture_margin_all(3 if kind == Plate.WELL else 12)
		box.set_content_margin_all(3 if kind == Plate.WELL else 6)
	box.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	if kind in [Plate.FRAME, Plate.WELL, Plate.READOUT]:
		box.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	_plates[kind] = box
	return box

static func attach_dialog(parent: Control, dialog: AcceptDialog) -> void:
	parent.add_child(dialog)
	dialog.visibility_changed.connect(func():
		parent.modulate = Color("505864") if dialog.visible else Color.WHITE
	)

static func style_primary_cta(btn: Button) -> void:
	btn.add_theme_stylebox_override("normal", plate(Plate.PRIMARY))
	btn.add_theme_stylebox_override("hover", plate(Plate.HOT))
	btn.add_theme_stylebox_override("pressed", plate(Plate.DOWN))
	btn.add_theme_color_override("font_color", Color("fff4dc"))
	btn.add_theme_font_override("font", get_bold_font())

static func _icon(region: Rect2) -> AtlasTexture:
	var icon := AtlasTexture.new()
	icon.atlas = INSTRUMENTS
	icon.region = region
	icon.filter_clip = true
	return icon

static func instrument(region: Rect2, margin: int) -> StyleBoxTexture:
	var box := StyleBoxTexture.new()
	box.texture = INSTRUMENTS
	box.region_rect = region
	box.set_texture_margin_all(margin)
	box.set_content_margin_all(margin)
	return box

static func create_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = FONT
	theme.default_font_size = 14
	for control in ["PanelContainer", "Panel"]:
		theme.set_stylebox("panel", control, plate(Plate.FRAME))
	for control in ["PopupPanel", "PopupMenu"]:
		theme.set_stylebox("panel", control, plate(Plate.READOUT))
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
	theme.set_icon("close", "Window", _icon(Rect2(199, 51, 20, 20)))
	theme.set_icon("close_pressed", "Window", _icon(Rect2(219, 51, 20, 20)))
	theme.set_constant("arrow_margin", "OptionButton", 10)
	theme.set_icon("arrow", "OptionButton", _icon(Rect2(150, 62, 13, 11)))
	theme.set_icon("checked", "CheckButton", _icon(Rect2(239, 28, 36, 22)))
	theme.set_icon("unchecked", "CheckButton", _icon(Rect2(239, 50, 36, 22)))
	# The slider itself indicates the state, leaving the switch caption on bare steel.
	theme.set_stylebox("pressed", "CheckButton", plate(Plate.BUTTON))
	theme.set_stylebox("hover_pressed", "CheckButton", plate(Plate.HOVER))
	theme.set_icon("grabber", "HSlider", _icon(Rect2(199, 28, 20, 22)))
	theme.set_icon("grabber_highlight", "HSlider", _icon(Rect2(219, 28, 20, 22)))
	theme.set_stylebox("slider", "HSlider", instrument(Rect2(0, 62, 150, 12), 6))
	var level := instrument(Rect2(0, 75, 150, 8), 4)
	level.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	for style in ["grabber_area", "grabber_area_highlight"]:
		theme.set_stylebox(style, "HSlider", level)
	theme.set_stylebox("scroll", "VScrollBar", instrument(Rect2(162, 28, 12, 44), 6))
	for state in ["grabber", "grabber_highlight", "grabber_pressed"]:
		var thumb := instrument(Rect2(174 if state == "grabber" else 186, 28, 12, 44), 5)
		thumb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
		theme.set_stylebox(state, "VScrollBar", thumb)
	theme.set_stylebox("panel", "TooltipPanel", plate(Plate.READOUT))
	theme.set_color("font_color", "TooltipLabel", Color("ffe6ab"))
	theme.set_stylebox("hover", "PopupMenu", plate(Plate.ACTIVE))
	theme.set_constant("v_separation", "PopupMenu", 10)
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = Color("ffd188")
	focus.set_border_width_all(1)
	for control in ["Button", "OptionButton"]:
		theme.set_font("font", control, get_bold_font())
		theme.set_stylebox("normal", control, plate(Plate.BUTTON))
		theme.set_stylebox("hover", control, plate(Plate.HOVER))
		theme.set_stylebox("pressed", control, plate(Plate.ACTIVE))
		theme.set_stylebox("hover_pressed", control, plate(Plate.ACTIVE))
		theme.set_stylebox("disabled", control, plate(Plate.DISABLED))
		theme.set_stylebox("focus", control, focus)
		theme.set_color("font_color", control, Color("fff0cf"))
		theme.set_color("font_hover_color", control, Color("ffda86"))
		theme.set_color("font_pressed_color", control, Color("ffdf91"))
		theme.set_color("font_disabled_color", control, Color("82908e"))
		theme.set_constant("outline_size", control, 2)
		theme.set_color("font_outline_color", control, Color("090d10e8"))
	theme.set_color("font_color", "Label", Color("eae5d5"))
	theme.set_color("font_shadow_color", "Label", Color("06090ad9"))
	theme.set_constant("shadow_offset_x", "Label", 1)
	theme.set_constant("shadow_offset_y", "Label", 1)
	return theme
