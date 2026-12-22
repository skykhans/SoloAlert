class_name LobbyScreen
extends Control
## Main menu and skirmish setup with a live tactical map preview.

signal start_game_requested(config: Dictionary)
signal load_save_requested(path: String)

var _roster := preload("res://scripts/ui/skirmish_roster.gd").new()
var _start_btn := Button.new()
var _map_id: String = "coral_sea"
var _rules := {"superweapons":true, "crates":true, "repack":true, "coalition":true, "weather":false}
var _troops := 3
var _credits: int = 5000
var _fog_enabled: bool = true

@onready var _menu: CenterContainer = %Menu
@onready var _setup: CenterContainer = %Setup
var _map_picker := OptionButton.new()
var _map_size := Label.new()
var _map_desc := Label.new()
@onready var _map_preview_rect: TextureRect = %Preview
var _map_preview_cache: Dictionary = {}
var _map_seed: int
var _seed_input := LineEdit.new()
var _copy_seed := Button.new()
var _load_save_btn: Button
@onready var _backdrop: TextureRect = %Backdrop

const _MENU_BACKDROP := "res://art/armored_sunset.png"
const _SETUP_BACKDROP := "res://art/armored_dawn.png"

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var last: Dictionary = Profile.option("skirmish", {})
	if not last.is_empty():
		_map_id = last.map_id
		_credits = last.starting_credits
		_fog_enabled = last.fog_enabled
		_troops = last.troops
		_rules.merge(last.rules, true)
	_build_ui(last.get("seats", []))
	for button in find_children("*", "Button", true, false):
		UITheme.setup_button(button)
	set_backdrop_active(true)
	_refresh_selection_states()

func set_backdrop_active(active: bool) -> void:
	if active:
		if _backdrop.texture == null:
			_set_seed(randi())
			_refresh_backdrop()
	else:
		_backdrop.texture = null
		_map_preview_cache.clear()

func _build_ui(saved: Array) -> void:
	var casing: StyleBoxTexture = UITheme.plate(UITheme.Plate.FRAME).duplicate()
	casing.set_content_margin_all(32)
	%Frame.add_theme_stylebox_override("panel", casing)
	_build_menu(%Actions)
	_build_rules(%Rules, saved)
	_build_map_selector(%Maps)
	_build_actions(%Rules, %Maps, _build_manual())

func _build_menu(actions: VBoxContainer) -> void:
	var title := Label.new()
	title.text = tr("MENU_TITLE")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", UITheme.get_display_font())
	title.add_theme_font_size_override("font_size", 86)
	title.add_theme_constant_override("outline_size", 5)
	title.add_theme_color_override("font_outline_color", Color("171b1c"))
	title.add_theme_color_override("font_color", Color("fff2d8"))
	title.add_theme_color_override("font_shadow_color", Color("080d10c0"))
	title.add_theme_constant_override("shadow_offset_y", 5)
	actions.add_child(title)
	var subtitle := Label.new()
	subtitle.text = "S O L O   A L E R T"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_override("font", UITheme.get_bold_font())
	subtitle.add_theme_font_size_override("font_size", 23)
	subtitle.add_theme_color_override("font_color", Color("ffb45f"))
	subtitle.draw.connect(func():
		var mid := subtitle.size * 0.5
		for side in [-1, 1]:
			var dir := Vector2(side, 0)
			subtitle.draw_line(mid + dir * 112, mid + dir * (mid.x - 30), Color("ffae58"), 2)
			for i in 3:
				var pos := mid + dir * (mid.x - 22 + i * 8)
				subtitle.draw_line(pos - Vector2(3, -7), pos + Vector2(3, -7), Color("f45432"), 4, true)
	)
	actions.add_child(subtitle)
	actions.add_spacer(false).custom_minimum_size.y = 10
	var skirmish := _menu_button(actions, tr("MENU_SKIRMISH"), _show_setup.bind(true), 0)
	UITheme.style_primary_cta(skirmish)
	_load_save_btn = _menu_button(actions, tr("MENU_LOAD"), func():
		preload("res://scripts/ui/dialogs/save_slots.gd").open(self, false, load_save_requested.emit)
	, 1)
	_menu_button(actions, tr("MENU_SETTINGS"), func():
		var dialog := preload("res://scripts/ui/dialogs/settings.gd").new()
		UITheme.attach_dialog(self, dialog)
		dialog.popup_centered()
	, 2)
	_menu_button(actions, tr("MENU_EXIT"), get_tree().quit, 3)
	refresh_save_button()

func _build_rules(rules: VBoxContainer, saved: Array) -> void:
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	top.custom_minimum_size.y = 42
	rules.add_child(top)
	var heading := Label.new()
	heading.text = tr("MENU_SKIRMISH")
	heading.custom_minimum_size.x = 202
	heading.add_theme_font_size_override("font_size", 28)
	heading.add_theme_color_override("font_color", Color("ffe4ac"))
	top.add_child(heading)
	var count_label := Label.new()
	count_label.text = tr("MENU_OPPONENTS")
	count_label.custom_minimum_size.x = 78
	count_label.add_theme_font_size_override("font_size", 16)
	top.add_child(count_label)
	_choices(top, {1:"1", 2:"2", 3:"3", 4:"4", 5:"5", 6:"6", 7:"7"}, maxi(1, saved.size() - 1), _roster.set_opponents)
	rules.add_spacer(false)
	rules.add_child(_roster)
	if not saved.is_empty(): _roster.restore(saved)
	_roster.set_coalition(_rules.coalition)
	_roster.set_map(_map_id)
	_roster.changed.connect(_refresh_selection_states)
	rules.add_spacer(false)
	_choices(_rule_row(rules, tr("MENU_TROOPS")), {0:tr("MENU_NONE"), 3:tr("MENU_THREE"), 6:tr("MENU_SIX")}, _troops, func(n): _troops = n)
	var toggles := _rule_row(rules, tr("MENU_RULES"))
	var labels := {"superweapons":tr("MENU_SUPERWEAPONS"), "crates":tr("MENU_CRATES"), "repack":tr("MENU_REPACK"), "coalition":"电脑联军"}
	for key in labels:
		var toggle := CheckBox.new()
		toggle.text = labels[key]
		toggle.button_pressed = _rules[key]
		toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		toggle.toggled.connect(func(on): _rules[key] = on)
		if key == "coalition":
			toggle.tooltip_text = "玩家独占 1 队。电脑统一为 2 队，共享视野、协同进攻。关闭后可为电脑分队。"
			toggle.toggled.connect(_roster.set_coalition)
		toggles.add_child(toggle)
	_choices(_rule_row(rules, tr("MENU_FUNDS")), {3000:"$3000", 5000:"$5000", 10000:"$10000"}, _credits, func(value): _credits = value)
	var vision := _rule_row(rules, tr("MENU_FOG"))
	_choices(vision, {true:tr("MENU_ON"), false:tr("MENU_OFF")}, _fog_enabled, func(enabled): _fog_enabled = enabled)
	var weather := CheckBox.new()
	weather.text = "动态天气"
	weather.tooltip_text = "天气交替影响双方视野和车辆速度。关闭战争迷雾时仅影响机动。"
	weather.button_pressed = _rules.weather
	weather.toggled.connect(func(on): _rules.weather = on)
	vision.add_child(weather)
	rules.add_spacer(false)

func _build_map_selector(maps: VBoxContainer) -> void:
	var selector: HBoxContainer = %Selector
	_map_picker.custom_minimum_size.y = 42
	_map_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_picker.add_theme_font_size_override("font_size", 18)
	for battlefield in GameData.MAPS:
		_map_picker.add_item(battlefield.name.get_slice(" (", 0))
		if battlefield.id == _map_id: _map_picker.select(_map_picker.item_count - 1)
	_map_picker.item_selected.connect(func(index):
		_map_id = GameData.MAPS[index].id
		_roster.set_map(_map_id)
		AudioSynth.play("click")
		_refresh_selection_states()
	)
	selector.add_child(_map_picker)
	_map_size.add_theme_color_override("font_color", Color("f2c883"))
	selector.add_child(_map_size)
	%PreviewFrame.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
	_map_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_desc.add_theme_font_size_override("font_size", 17)
	_map_desc.add_theme_color_override("font_color", Color("becdd2"))
	maps.add_child(_map_desc)
	maps.add_spacer(false)
	var row := HBoxContainer.new()
	maps.add_child(row)
	var caption := Label.new()
	caption.text = tr("SEED_TITLE")
	row.add_child(caption)
	_seed_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_input.tooltip_text = tr("SEED_HINT")
	_seed_input.placeholder_text = "0 – 4294967295"
	_seed_input.text_changed.connect(_validate_seed)
	_seed_input.text_submitted.connect(func(_text): _seed_input.release_focus())
	_seed_input.focus_exited.connect(_apply_seed)
	row.add_child(_seed_input)
	_copy_seed.text = tr("SEED_COPY")
	_copy_seed.pressed.connect(func():
		_apply_seed()
		DisplayServer.clipboard_set(str(_map_seed))
		_copy_seed.text = tr("SEED_COPIED")
	)
	row.add_child(_copy_seed)
	var reroll := Button.new()
	reroll.text = tr("SEED_REROLL")
	reroll.pressed.connect(func():
		_set_seed(randi())
		_refresh_selection_states()
	)
	row.add_child(reroll)

func _validate_seed(value: String) -> void:
	var valid := value.length() <= 10 and value.is_valid_int() and value.to_int() >= 0 and value.to_int() <= 0xffffffff
	UITheme.set_button_disabled(_start_btn, not valid)
	UITheme.set_button_disabled(_copy_seed, not valid)
	_seed_input.self_modulate = Color.WHITE if valid else Color.SALMON
	_copy_seed.text = tr("SEED_COPY")

func _set_seed(value: int) -> void:
	_map_seed = value
	_seed_input.text = str(value)
	_validate_seed(_seed_input.text)
	_map_preview_cache.clear()

func _apply_seed() -> void:
	if _start_btn.disabled or _seed_input.text == str(_map_seed): return
	_set_seed(_seed_input.text.to_int())
	_refresh_selection_states()

func _build_manual() -> AcceptDialog:
	var manual := AcceptDialog.new()
	manual.title = tr("MENU_GUIDE")
	manual.ok_button_text = tr("MENU_CLOSE_GUIDE")
	UITheme.attach_dialog(self, manual)
	var guide := VBoxContainer.new()
	guide.add_theme_constant_override("separation", 10)
	manual.add_child(guide)
	var intro := _guide_section(guide, tr("MENU_GETTING_STARTED"))
	var keys := _guide_section(guide, tr("MENU_KEYS"))
	var logistics := _guide_section(guide, tr("MENU_LOGISTICS"))
	manual.about_to_popup.connect(func():
		intro.text = tr("MENU_GUIDE_DEPLOY") % _keys([KEY_D]) + tr("MENU_GUIDE_MINING") + tr("MENU_GUIDE_TECH")
		keys.text = (tr("MENU_GUIDE_SELECT") % _keys([KEY_T, KEY_T]) +
			tr("MENU_GUIDE_RIGHT" if Profile.option("right_click_orders", false) else "MENU_GUIDE_ORDERS") +
			tr("MENU_GUIDE_PRIMARY") + tr("MENU_GUIDE_RADAR") + tr("MENU_GUIDE_CAMERA") +
			tr("MENU_GUIDE_KEYS") % _keys([KEY_A, KEY_S, KEY_D, KEY_H, KEY_B, KEY_N, KEY_SPACE]) +
			tr("MENU_GUIDE_GROUPS") % _keys([KEY_K, KEY_L, KEY_Q, KEY_W, KEY_E, KEY_R, KEY_R]))
		logistics.text = (tr("MENU_GUIDE_QUEUE") % _keys([KEY_X, KEY_A]) +
			tr("MENU_GUIDE_BOARD") % _keys([KEY_D]) + tr("MENU_GUIDE_PARASITE") + tr("MENU_GUIDE_VETERANCY"))
	)
	return manual

func _keys(actions: Array) -> Array:
	return actions.map(func(key): return Profile.key_name(key).replace("Space", tr("HUD_SPACE")))

func _build_actions(rules: VBoxContainer, maps: VBoxContainer, manual: AcceptDialog) -> void:
	var cta_row := HBoxContainer.new()
	cta_row.add_theme_constant_override("separation", 12)
	rules.add_child(cta_row)

	_start_btn.text = tr("MENU_START")
	_start_btn.custom_minimum_size.y = 50
	_start_btn.add_theme_font_size_override("font_size", 20)
	UITheme.style_primary_cta(_start_btn)
	_start_btn.pressed.connect(func() -> void:
		_apply_seed()
		AudioSynth.play("ready")
		var config := {"seats": _roster.seats, "map_id": _map_id, "mobile_start": true, "troops": _troops,
			"starting_credits": _credits, "fog_enabled": _fog_enabled, "rules": _rules.duplicate()}
		Profile.put("skirmish", config.duplicate(true))
		config.seats = _roster.resolved_seats()
		config.seed = _map_seed
		_show_deployment(config.seats[0])
		start_game_requested.emit(config)
	)
	_menu_button(cta_row, tr("MENU_BACK"), _show_setup.bind(false)).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_menu_button(cta_row, tr("TECH_TITLE"), func():
		preload("res://scripts/ui/dialogs/tech_tree.gd").new().open(self, _roster.seats[0].country)
	).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_menu_button(cta_row, tr("MENU_GUIDE"), manual.popup_centered).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	maps.add_child(_start_btn)

func _guide_section(parent: Container, caption: String) -> Label:
	var heading := Label.new()
	heading.text = caption
	heading.add_theme_font_size_override("font_size", 18)
	heading.add_theme_color_override("font_color", Color("ffda86"))
	parent.add_child(heading)
	var lines := Label.new()
	lines.add_theme_font_size_override("font_size", 15)
	lines.add_theme_constant_override("line_spacing", 5)
	parent.add_child(lines)
	return lines

func _menu_button(parent: Container, caption: String, action: Callable, emblem := -1) -> Button:
	var button := Button.new()
	button.text = caption
	button.custom_minimum_size.y = 58 if emblem >= 0 else 50
	button.add_theme_font_size_override("font_size", 21 if emblem >= 0 else 17)
	if emblem >= 0:
		button.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		button.add_theme_font_override("font", UITheme.get_bold_font())
		button.draw.connect(func():
			var tint := Color("89949d") if button.disabled else Color("fff0d8")
			var center := Vector2(button.size.x - 39, button.size.y / 2)
			button.draw_texture_rect_region(UITheme.CONSOLE, Rect2(20, center.y - 20, 40, 40),
					Rect2(192 + 48 * emblem, 480, 48, 48), Color("777f87") if button.disabled else Color.WHITE)
			for i in 2:
				var v := center + Vector2(i * 8, 0)
				button.draw_polyline([v - Vector2(6, 7), v, v - Vector2(6, -7)], tint, 2, true)
		)
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _deployment_art(faction: String) -> Texture2D:
	if faction == "china": return SpriteAtlas.outcome_texture("中国", true)
	return load(_MENU_BACKDROP if faction == "soviet" else _SETUP_BACKDROP)

func _show_deployment(seat: Dictionary) -> void:
	if DisplayServer.get_name() == "headless": return
	_setup.hide()
	_backdrop.texture = _deployment_art(seat.faction)
	_backdrop.self_modulate = Color.WHITE
	var label := Label.new()
	label.text = "%s  ·  %s" % [seat.country, GameData.MAPS[_map_picker.selected].name]
	label.add_theme_color_override("font_color", GameData.FACTIONS[seat.faction].accent)
	label.add_theme_font_size_override("font_size", 30)
	label.add_theme_constant_override("outline_size", 7)
	add_child(label)
	label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	label.position.x -= 96
	RenderingServer.force_draw()
	label.free()
	_setup.show()

func _refresh_backdrop() -> void:
	_backdrop.texture = _deployment_art(_roster.seats[0].faction) if _setup.visible else load(_MENU_BACKDROP)
	_backdrop.self_modulate = Color("a6b1bb") if _setup.visible else Color.WHITE

func _show_setup(open: bool) -> void:
	_menu.visible = not open
	_setup.visible = open
	_refresh_backdrop()
	UITheme.reveal_panel(_setup if open else _menu)

func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and _setup.visible and event.is_action_pressed("ui_cancel"):
		_show_setup(false)
		get_viewport().set_input_as_handled()

func _rule_row(parent: Container, caption: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.custom_minimum_size.y = 38
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)
	var label := Label.new()
	label.text = caption
	label.custom_minimum_size.x = 78
	label.add_theme_font_size_override("font_size", 17)
	row.add_child(label)
	return row

func _choices(row: HBoxContainer, values: Dictionary, current: Variant, select: Callable) -> void:
	var group := ButtonGroup.new()
	for key in values:
		var button := Button.new()
		button.text = values[key]
		button.toggle_mode = true
		button.button_group = group
		button.button_pressed = key == current
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 16)
		button.pressed.connect(func():
			AudioSynth.play("click")
			select.call(key)
		)
		row.add_child(button)

func refresh_save_button() -> void:
	if _load_save_btn != null:
		UITheme.set_button_disabled(_load_save_btn, not BattleWorld.SLOTS.keys().any(func(path): return FileAccess.file_exists(path)))

func _get_map_preview(mid: String) -> Texture2D:
	var key := mid + str(_roster.seats.map(func(seat): return [seat.spawn,seat.color]))
	if _map_preview_cache.has(key):
		return _map_preview_cache[key]
	var bm := BattleMap.new()
	bm.setup_map(mid, _map_seed, false, BattleMap.size_for(mid, _roster.seats.size()))
	var fixed := _roster.seats.filter(func(seat): return seat.spawn != _roster.RANDOM_SPAWN)
	var spots := bm.prepare_spawns(fixed, _map_seed, false)
	var w := bm.side
	var h := bm.side
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var colors := MinimapView.terrain_colors(mid)
	var shoal: Color = GameData.WorldDefs.LANDSCAPES[mid][3]
	for y in range(h):
		for x in range(w):
			var cell := Vector2i(x, y)
			var t := bm.get_tile(cell)
			var color := colors[t]
			if t == GameData.TileType.WATER or t == GameData.TileType.POOL:
				for step in BattleMap.CARDINALS:
					if bm.in_bounds(cell + step) and bm.get_tile(cell + step) != t:
						color = shoal
						break
			img.set_pixel(x, y, color)
	var scale := 336 / w
	img.resize(336, 336, Image.INTERPOLATE_BILINEAR)
	# Raking light across the terrain, before applying the tactical grid and spawns.
	var relief: Image = img.duplicate()
	var grain := FastNoiseLite.new()
	grain.frequency = 0.09
	var grain_img := grain.get_image(336, 336)
	for y in range(1, 336 - 1):
		for x in range(1, 336 - 1):
			var slope := relief.get_pixel(x + 1, y + 1).g - relief.get_pixel(x - 1, y - 1).g
			var light := 0.82 + grain_img.get_pixel(x, y).r * 0.45 + slope * 1.6
			img.set_pixel(x, y, Color(img.get_pixel(x, y) * light, 1.0))
	for i in range(0, 336, 48):
		for j in range(336):
			img.set_pixel(i, j, img.get_pixel(i, j).lightened(0.11))
			img.set_pixel(j, i, img.get_pixel(j, i).lightened(0.11))
	for t in spots.size():
		var center := spots[t] * scale + Vector2i.ONE * (scale / 2)
		for y in range(-10, 11):
			for x in range(-10, 11):
				var d := absi(x) + absi(y)
				if d > 10: continue
				var ink: Color = Color("111a25") if d > 8 else Color.WHITE if d > 6 else GameData.COLORS[fixed[t].color]
				img.set_pixel(center.x + x, center.y + y, ink)
	bm.free()
	var tex := ImageTexture.create_from_image(img)
	if _map_preview_cache.size() >= 12: _map_preview_cache.erase(_map_preview_cache.keys()[0])
	_map_preview_cache[key] = tex
	return tex

func _refresh_selection_states() -> void:
	if _setup.visible: _refresh_backdrop()
	var seats := _roster.seats
	var side := BattleMap.size_for(_map_id, seats.size())
	_map_size.text = tr("MENU_DIMENSIONS") % [side, side, seats.size()]
	_map_preview_rect.texture = _get_map_preview(_map_id)
	_map_desc.text = GameData.MAPS[_map_picker.selected].desc
