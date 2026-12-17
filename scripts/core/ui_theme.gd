class_name UITheme
extends RefCounted
## Builds the Red Alert metallic command-console UI Theme, 3D bevel styles, and CJK SystemFont.

static func get_system_font() -> SystemFont:
	var sys_font := SystemFont.new()
	sys_font.font_names = PackedStringArray([
		"Microsoft YaHei UI",
		"Microsoft YaHei",
		"PingFang SC",
		"Noto Sans CJK SC",
		"SimHei",
		"Segoe UI",
		"Arial"
	])
	sys_font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	sys_font.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	return sys_font

static func make_bevel_panel(bg: Color = Color(0.095, 0.112, 0.140, 0.97), border: Color = Color(0.34, 0.40, 0.48), radius: int = 3) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.border_width_left = 2
	sb.border_width_top = 2
	sb.border_width_right = 2
	sb.border_width_bottom = 3
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.55)
	sb.shadow_size = 5
	sb.shadow_offset = Vector2(0, 2)
	return sb

static func make_recessed_box(bg: Color = Color(0.045, 0.055, 0.072, 0.98), border: Color = Color(0.20, 0.25, 0.32)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.border_width_left = 2
	sb.border_width_top = 2
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.set_corner_radius_all(2)
	return sb

static func make_button_style(bg: Color, border: Color, border_w: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.border_width_left = border_w
	sb.border_width_top = border_w
	sb.border_width_right = border_w
	sb.border_width_bottom = border_w + 1
	sb.set_corner_radius_all(1)
	sb.set_content_margin_all(6)
	return sb

static func style_primary_cta(btn: Button, base_col: Color = Color("c13920")) -> void:
	btn.add_theme_stylebox_override("normal", make_button_style(base_col, base_col.lightened(0.38), 1))
	btn.add_theme_stylebox_override("hover", make_button_style(base_col.lightened(0.14), Color(1.0, 0.82, 0.28), 2))
	btn.add_theme_stylebox_override("pressed", make_button_style(base_col.darkened(0.20), Color(1.0, 0.88, 0.35), 2))
	btn.add_theme_color_override("font_color", Color(1.0, 0.96, 0.88))
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.65))

static func create_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = get_system_font()
	theme.default_font_size = 14

	var panel_sb := make_bevel_panel()
	theme.set_stylebox("panel", "PanelContainer", panel_sb)
	theme.set_stylebox("panel", "Panel", panel_sb)

	var btn_normal := make_button_style(Color(0.145, 0.175, 0.225), Color(0.32, 0.38, 0.47))
	var btn_hover := make_button_style(Color(0.21, 0.26, 0.34), Color(0.92, 0.72, 0.24))
	var btn_pressed := make_button_style(Color(0.32, 0.18, 0.12), Color(0.98, 0.82, 0.28), 2)
	var btn_disabled := make_button_style(Color(0.085, 0.095, 0.115, 0.88), Color(0.19, 0.21, 0.25, 0.8))

	theme.set_stylebox("normal", "Button", btn_normal)
	theme.set_stylebox("hover", "Button", btn_hover)
	theme.set_stylebox("pressed", "Button", btn_pressed)
	theme.set_stylebox("disabled", "Button", btn_disabled)
	var focus := make_button_style(Color.TRANSPARENT, Color("ffcb72"), 2)
	focus.draw_center = false
	theme.set_stylebox("focus", "Button", focus)

	theme.set_color("font_color", "Button", Color(0.92, 0.94, 0.98))
	theme.set_color("font_hover_color", "Button", Color(1.0, 0.92, 0.60))
	theme.set_color("font_pressed_color", "Button", Color(1.0, 0.86, 0.32))
	theme.set_color("font_disabled_color", "Button", Color(0.42, 0.45, 0.50))
	theme.set_color("font_color", "Label", Color(0.90, 0.93, 0.97))

	return theme
