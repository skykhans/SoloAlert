extends ColorRect

const GOLD := Color("ffd181")
const MUTED := Color("a5b7c2")
const LIGHT := Color("edf4f5")
const BANNER_WIDTH := 0.44
const HEADERS := ["MATCH_RANK", "SEAT_COMMANDER", "SEAT_TEAM", "MATCH_POINTS", "MATCH_TOTAL", "MATCH_MINING", "MATCH_KILLED", "MATCH_DEMOLISHED", "MATCH_LOST"]
const METRICS := ["MATCH_SCORE", "MATCH_KILLS", "MATCH_DESTROYED", "MATCH_LOSSES", "MATCH_INCOME", "MATCH_ENEMY_INCOME", "MATCH_BUILDINGS", "MATCH_UNITS"]

var title: Label
var subtitle: Label
var ranking := GridContainer.new()
var _backdrop := TextureRect.new()
var _banner := VBoxContainer.new()
var _report := VBoxContainer.new()
var _badge := Control.new()
var _embers := CPUParticles2D.new()
var _duration: Label
var _numbers: Array[Label] = []
var _accent := GOLD
var _intro: Tween
@onready var hud: BattleHUD = get_parent()

func _ready() -> void:
	hide()
	color = Color("08111b")
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_backdrop.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_backdrop.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	add_child(_backdrop)
	_backdrop.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_shade(Vector2.RIGHT, [0.0, 0.29, 0.47, 1.0], ["08111b00", "08111b16", "08111bef", "08111bfa"])
	_shade(Vector2.DOWN, [0.0, 0.36, 0.72, 1.0], ["080d181a", "080d1800", "070d16be", "070d16f0"])
	_build_embers()
	_build_banner()
	_build_report()
	visibility_changed.connect(func():
		if not is_visible_in_tree():
			if _intro: _intro.kill()
			_embers.emitting = false
			_backdrop.texture = null
	)

func _shade(axis: Vector2, stops: Array, colors: Array) -> void:
	var gradient := GradientTexture2D.new()
	gradient.fill_to = axis
	gradient.gradient = Gradient.new()
	gradient.gradient.offsets = PackedFloat32Array(stops)
	gradient.gradient.colors = PackedColorArray(colors.map(func(hex): return Color(hex)))
	var shade := TextureRect.new()
	shade.texture = gradient
	shade.texture_filter = TEXTURE_FILTER_LINEAR
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	add_child(shade)
	shade.set_anchors_and_offsets_preset(PRESET_FULL_RECT)

func _build_embers() -> void:
	_embers.emitting = false
	_embers.amount = 86
	_embers.lifetime = 4.0
	_embers.preprocess = 3.0
	_embers.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	_embers.direction = Vector2(0.27, -1)
	_embers.spread = 24
	_embers.initial_velocity_min = 70
	_embers.initial_velocity_max = 175
	_embers.gravity = Vector2(4, -8)
	_embers.scale_amount_min = 1
	_embers.scale_amount_max = 3
	_embers.color_ramp = Gradient.new()
	_embers.color_ramp.offsets = PackedFloat32Array([0, 0.35, 1])
	_embers.color_ramp.colors = PackedColorArray([Color("ff6224"), Color("ffcb70"), Color("f34e1600")])
	add_child(_embers)

func _label(parent: Control, text: String, pixels: int, tint: Color, bold := false) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", pixels)
	label.add_theme_color_override("font_color", tint)
	if bold: label.add_theme_font_override("font", UITheme.get_bold_font())
	parent.add_child(label)
	return label

func _build_banner() -> void:
	add_child(_banner)
	_banner.anchor_top = 0.42
	_banner.anchor_bottom = 0.98
	_banner.anchor_right = BANNER_WIDTH
	_banner.alignment = BoxContainer.ALIGNMENT_CENTER
	_banner.add_theme_constant_override("separation", 0)
	_badge.custom_minimum_size.y = 102
	_badge.draw.connect(_draw_badge)
	_banner.add_child(_badge)
	title = _label(_banner, "", 94, LIGHT, true)
	var foil := ShaderMaterial.new()
	foil.shader = Shader.new()
	foil.shader.code = """
		shader_type canvas_item;
		uniform float shine;
		varying vec2 pos;
		void vertex() { pos = VERTEX; }
		void fragment() {
			float band = 1.0 - smoothstep(0.0, 75.0, abs(pos.x + pos.y * 0.45 - shine));
			COLOR.rgb *= mix(vec3(1.2), vec3(0.96, 0.73, 0.5), smoothstep(18.0, 88.0, pos.y)) + band;
		}
	"""
	title.material = foil
	title.add_theme_color_override("font_shadow_color", Color("130906e0"))
	title.add_theme_constant_override("shadow_offset_y", 6)
	title.add_theme_constant_override("outline_size", 4)
	title.add_theme_color_override("font_outline_color", Color("1c100ba0"))
	subtitle = _label(_banner, "", 27, GOLD)
	subtitle.add_theme_font_override("font", UITheme.get_display_font())
	subtitle.draw.connect(func():
		var center := subtitle.size * 0.5
		for side in [-1, 1]:
			subtitle.draw_line(center + Vector2(side * 107, 0), center + Vector2(side * 204, 0), _accent, 1.5, true)
	)

func _draw_badge() -> void:
	var center := _badge.size * 0.5
	for side in [-1, 1]:
		for i in 3:
			var inner := center + Vector2(48 * side, -25 + i * 16)
			var tip := inner + Vector2((156 - 34 * i) * side, -14)
			var wing := PackedVector2Array([inner, tip, tip + Vector2(-20 * side, 15), inner + Vector2(0, 12)])
			_badge.draw_colored_polygon(wing, _accent.darkened(i * 0.16))
			_badge.draw_line(inner, tip, _accent.lightened(0.55), 1.5, true)
	_badge.draw_circle(center, 49, Color("0c1724"))
	_badge.draw_arc(center, 49, 0, TAU, 96, _accent, 3, true)
	_badge.draw_arc(center, 43, 0, TAU, 96, _accent.darkened(0.45), 1, true)
	var crest := SpriteAtlas.get_faction_crest(hud.world_ref.get_team_faction(0))
	_badge.draw_texture_rect(crest, Rect2(center - Vector2.ONE * 39, Vector2.ONE * 78), false)

func _section(key: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	_report.add_child(row)
	_label(row, tr(key), 23, LIGHT, true)
	var rule := ColorRect.new()
	rule.color = Color("52616a")
	rule.size_flags_horizontal = SIZE_EXPAND_FILL
	rule.size_flags_vertical = SIZE_SHRINK_CENTER
	rule.custom_minimum_size.y = 1
	row.add_child(rule)
	return row

func _build_report() -> void:
	add_child(_report)
	_report.anchor_left = 0.455
	_report.anchor_right = 0.96
	_report.anchor_bottom = 1
	_report.alignment = BoxContainer.ALIGNMENT_CENTER
	_report.add_theme_constant_override("separation", 22)
	_duration = _label(_section("MATCH_SUMMARY"), "", 17, MUTED)
	var stats := GridContainer.new()
	stats.columns = 4
	stats.add_theme_constant_override("h_separation", 2)
	stats.add_theme_constant_override("v_separation", 2)
	_report.add_child(stats)
	for i in METRICS.size():
		var cell := PanelContainer.new()
		cell.size_flags_horizontal = SIZE_EXPAND_FILL
		var style := StyleBoxFlat.new()
		style.bg_color = Color("20313fc0") if i < 4 else Color("172732b0")
		style.content_margin_top = 10
		style.content_margin_bottom = 10
		cell.add_theme_stylebox_override("panel", style)
		stats.add_child(cell)
		var pair := VBoxContainer.new()
		cell.add_child(pair)
		_label(pair, tr(METRICS[i]), 16, MUTED)
		_numbers.append(_label(pair, "", 34 if i < 4 else 23, LIGHT, true))
	_section("MATCH_STANDINGS")
	ranking.columns = HEADERS.size()
	ranking.add_theme_constant_override("h_separation", 0)
	ranking.add_theme_constant_override("v_separation", 2)
	_report.add_child(ranking)
	var actions := HBoxContainer.new()
	actions.custom_minimum_size.y = 54
	actions.add_theme_constant_override("separation", 12)
	_report.add_child(actions)
	for key in ["REPORT_TITLE", "MATCH_LOBBY", "MATCH_REPLAY"]:
		var button := Button.new()
		button.text = tr(key)
		button.size_flags_horizontal = SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 19)
		actions.add_child(button)
		match key:
			"REPORT_TITLE": button.pressed.connect(func(): preload("res://scripts/ui/dialogs/match_report.gd").open(hud))
			"MATCH_LOBBY": button.pressed.connect(hud.return_to_lobby_requested.emit)
			"MATCH_REPLAY":
				UITheme.style_primary_cta(button)
				button.pressed.connect(hud.restart_match_requested.emit)

func present(victory: bool, summary: Dictionary) -> void:
	var draw_match: bool = summary.get("draw", false)
	_accent = Color("a1dfff") if draw_match else GOLD if victory else Color("ff8863")
	var heading := "MATCH_VICTORY" if victory else "MATCH_DEFEAT"
	if summary.get("timed", false): heading = "MATCH_POINTS_WIN" if victory else "MATCH_POINTS_LOSS"
	title.text = tr("MATCH_POINTS_DRAW" if draw_match else heading)
	title.add_theme_color_override("font_color", _accent.lightened(0.45))
	subtitle.text = "DRAW" if draw_match else "VICTORY" if victory else "DEFEAT"
	subtitle.add_theme_color_override("font_color", _accent)
	_badge.queue_redraw()
	var country: String = hud.world_ref.team_state[0].country
	_backdrop.texture = load("res://art/armored_sunset.png") if draw_match else SpriteAtlas.outcome_texture(country, victory)
	_backdrop.self_modulate = Color("8d99a7") if draw_match else Color.WHITE
	_embers.position = Vector2(size.x * 0.2, size.y)
	_embers.emission_rect_extents = Vector2(size.x * 0.22, 35)
	_embers.emitting = victory
	var seconds := int(summary.elapsed)
	_duration.text = "%s   %02d:%02d" % [tr("MATCH_DURATION"), seconds / 60, seconds % 60]
	var stats: Dictionary = summary.ally_stats
	var values := [BattleWorld.score(stats), stats.units_killed, stats.buildings_destroyed, stats.units_lost,
		"$%d" % stats.credits_earned, "$%d" % summary.opponent_stats.credits_earned, stats.buildings_built, stats.units_built]
	for i in values.size():
		_numbers[i].text = str(values[i])
	_numbers[0].add_theme_color_override("font_color", _accent)
	for cell in ranking.get_children(): cell.free()
	_rank_row(HEADERS.map(func(key): return tr(key)), MUTED, Color("263946cb"))
	var rank := 0
	var previous := -1
	for i in summary.standings.size():
		var row: Dictionary = summary.standings[i]
		if row.points != previous: rank = i + 1
		previous = row.points
		var st: Dictionary = row.stats
		var commander := tr("SEAT_PLAYER") if row.seat == 0 else tr("SEAT_AI") % row.seat
		var team := str(row.side + 1)
		if row.eliminated: team += " · " + tr("MATCH_ELIMINATED")
		var bg := Color(_accent, 0.15) if row.seat == 0 else Color("172935ad") if i % 2 == 0 else Color("111e28bc")
		_rank_row([rank, commander + " · " + row.country, team, row.points, int(st.credits_earned), int(st.get("ore_delivered", 0)), int(st.units_killed), int(st.buildings_destroyed), int(st.units_lost)], LIGHT, bg, row.color)
	show()
	get_tree().paused = true
	if _intro: _intro.kill()
	_intro = create_tween().set_parallel().set_ignore_time_scale(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_intro.tween_property(self, "modulate:a", 1.0, 0.35).from(0.0)
	_banner.pivot_offset = _banner.size * 0.5
	_intro.tween_property(_banner, "scale", Vector2.ONE, 0.55).from(Vector2.ONE * 1.3)
	_intro.tween_method(func(x): title.material.set_shader_parameter("shine", x), -100.0, _banner.size.x + 100, 0.68).set_delay(0.32).set_trans(Tween.TRANS_LINEAR)
	_intro.tween_property(_report, "modulate:a", 1.0, 0.45).from(0.0).set_delay(0.15)
	_intro.tween_property(_report, "offset_top", 0.0, 0.5).from(60.0).set_delay(0.12)

func _rank_row(values: Array, tint: Color, bg: Color, player_color := -1) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.content_margin_right = 6
	style.content_margin_left = 6
	for i in values.size():
		var label := _label(ranking, str(values[i]), 15, tint)
		label.add_theme_stylebox_override("normal", style)
		label.custom_minimum_size.y = 34
		label.size_flags_horizontal = SIZE_EXPAND_FILL
		if i == 1:
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			if player_color >= 0: label.add_theme_color_override("font_color", GameData.COLORS[player_color].lightened(0.35))
