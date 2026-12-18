class_name LobbyScreen
extends Control
## Main menu and skirmish setup with a live tactical map preview.

signal start_game_requested(config: Dictionary)
signal load_save_requested(path: String)

var seats := [{"faction":"allied", "side":0, "spawn":0, "style":0}, {"faction":"soviet", "side":1, "spawn":1, "style":0}]
var _map_id: String = "coral_sea"
var _ai_diff: String = "normal"
var _credits: int = 5000
var _fog_enabled: bool = true

var _menu := CenterContainer.new()
var _setup := CenterContainer.new()
var _countries: Array[OptionButton] = []
var _crests: Array[TextureRect] = []
var _deployment := Button.new()
var _map_picker := OptionButton.new()
var _map_size := Label.new()
var _map_desc := Label.new()
var _map_preview_rect: TextureRect
var _map_preview_cache: Dictionary = {}
var _load_save_btn: Button
var _backdrop := TextureRect.new()

const _BACKDROP_PATH := "res://art/armored_dawn.png"

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	set_backdrop_active(true)
	_refresh_selection_states()

func set_backdrop_active(active: bool) -> void:
	if active:
		if _backdrop.texture == null:
			_backdrop.texture = ResourceLoader.load(_BACKDROP_PATH, "", ResourceLoader.CACHE_MODE_IGNORE)
	else:
		_backdrop.texture = null
		if _map_preview_cache.size() > 1:
			var cur_tex := _map_preview_rect.texture
			_map_preview_cache.clear()
			if cur_tex != null:
				_map_preview_cache[_map_id + str(seats.map(func(seat): return seat.spawn))] = cur_tex

func _build_ui() -> void:
	_backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_backdrop.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_backdrop.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_backdrop)

	_menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.anchor_left = 0.54
	add_child(_menu)
	var actions := VBoxContainer.new()
	actions.custom_minimum_size.x = 416
	actions.add_theme_constant_override("separation", 14)
	var console := PanelContainer.new()
	_menu.add_child(console)
	var pad := MarginContainer.new()
	for margin in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		pad.add_theme_constant_override(margin, 28)
	console.add_child(pad)
	pad.add_child(actions)
	var title := Label.new()
	title.text = "孤军警戒"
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
	var skirmish := _menu_button(actions, "单人遭遇战", _show_setup.bind(true), 0)
	UITheme.style_primary_cta(skirmish)
	_load_save_btn = _menu_button(actions, "读取战局", func():
		preload("res://scripts/ui/dialogs/save_slots.gd").open(self, false, load_save_requested.emit)
	, 1)
	_menu_button(actions, "画面与按键", func():
		var dialog := preload("res://scripts/ui/dialogs/settings.gd").new()
		UITheme.attach_dialog(self, dialog)
		dialog.popup_centered()
	, 2)
	_menu_button(actions, "退出游戏", get_tree().quit, 3)
	refresh_save_button()
	_setup.set_anchors_preset(Control.PRESET_FULL_RECT)
	_setup.hide()
	add_child(_setup)
	_setup.anchor_left = 0.40
	var panel := PanelContainer.new()
	var casing: StyleBoxTexture = UITheme.plate(UITheme.Plate.FRAME).duplicate()
	casing.set_content_margin_all(32)
	panel.add_theme_stylebox_override("panel", casing)
	_setup.add_child(panel)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 32)
	panel.add_child(columns)

	var rules := VBoxContainer.new()
	rules.custom_minimum_size.x = 420
	rules.add_theme_constant_override("separation", 14)
	columns.add_child(rules)
	var heading := Label.new()
	heading.text = "单人遭遇战"
	heading.custom_minimum_size.y = 42
	heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	heading.add_theme_font_size_override("font_size", 30)
	heading.add_theme_color_override("font_color", Color("ffe4ac"))
	rules.add_child(heading)
	rules.add_spacer(false)
	_add_country(_rule_row(rules, "玩家"), 0)
	_add_country(_rule_row(rules, "电脑 1"), 1)
	_deployment.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rule_row(rules, "参战设置").add_child(_deployment)
	_deployment.pressed.connect(func():
		var dialog := preload("res://scripts/ui/dialogs/deployment.gd").new()
		dialog.map_id = _map_id
		dialog.seats = seats.duplicate(true)
		dialog.configured.connect(func(result):
			seats = result
			_refresh_selection_states()
		)
		UITheme.attach_dialog(self, dialog)
		dialog.popup_centered()
	)
	rules.add_spacer(false)
	_choices(_rule_row(rules, "电脑难度"), {"easy":"简单", "normal":"标准", "brutal":"残酷"}, _ai_diff, func(id): _ai_diff = id)
	_choices(_rule_row(rules, "初始资金"), {3000:"$3000", 5000:"$5000", 10000:"$10000"}, _credits, func(value): _credits = value)
	_choices(_rule_row(rules, "战争迷雾"), {true:"开启", false:"关闭"}, _fog_enabled, func(enabled): _fog_enabled = enabled)
	rules.add_spacer(false)

	var maps := VBoxContainer.new()
	maps.add_theme_constant_override("separation", 12)
	columns.add_child(maps)
	var selector := HBoxContainer.new()
	selector.add_theme_constant_override("separation", 16)
	maps.add_child(selector)
	_map_picker.custom_minimum_size.y = 42
	_map_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_picker.add_theme_font_size_override("font_size", 18)
	for battlefield in GameData.MAPS:
		_map_picker.add_item(battlefield.name.get_slice(" (", 0))
		if battlefield.id == _map_id: _map_picker.select(_map_picker.item_count - 1)
	_map_picker.item_selected.connect(func(index):
		_map_id = GameData.MAPS[index].id
		AudioSynth.play("click")
		_refresh_selection_states()
	)
	selector.add_child(_map_picker)
	_map_size.add_theme_color_override("font_color", Color("f2c883"))
	selector.add_child(_map_size)
	var preview_frame := PanelContainer.new()
	preview_frame.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
	maps.add_child(preview_frame)
	_map_preview_rect = TextureRect.new()
	_map_preview_rect.custom_minimum_size = Vector2(336, 336)
	_map_preview_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_map_preview_rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	preview_frame.add_child(_map_preview_rect)
	_map_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_desc.add_theme_font_size_override("font_size", 17)
	_map_desc.add_theme_color_override("font_color", Color("becdd2"))
	maps.add_child(_map_desc)

	var manual := AcceptDialog.new()
	manual.title = "操作指南"
	manual.ok_button_text = "关闭指南"
	UITheme.attach_dialog(self, manual)
	var guide := VBoxContainer.new()
	guide.add_theme_constant_override("separation", 10)
	manual.add_child(guide)
	_guide_section(guide, "开局",
		"1. 选中基地车，再点车身或按 D 展开，然后建造发电设施。\n" +
		"2. 建 [矿石精炼厂] 自动获赠采矿车，采集金矿与紫宝石。\n" +
		"3. 盟军建空指部，苏军建雷达站。配合战车工厂解锁作战实验室。")
	_guide_section(guide, "默认按键",
		"• 左键框选，Shift 加减选。双击或 T 选屏内同型，连按 T 选全图同型\n" +
		"• 左键移动、攻击、采矿或设集结点，右键取消指令或清除选择\n" +
		"• 再点选中的生产设施指定主厂，再点载人运输单位或驻军建筑卸载。\n" +
		"• 雷达图左键拖动视角，右键快速下令。瞄准时左键指定位置，右键取消。\n" +
		"• 方向键、贴边、中键或右键拖动平移视角，滚轮缩放\n" +
		"• [A] 强攻  [S] 停止  [D] 部署  [H] 基地  [B] 全军  [N] 矿车  [空格] 警报点\n" +
		"• [K] 维修  [L] 出售  [Ctrl+数字] 编队  [Shift+数字] 加选  [Q/W/E/R] 分页")
	_guide_section(guide, "指挥与后勤",
		"• Shift 追加指令或批量生产，Ctrl+左键强制攻击，X 散开，Esc 取消或暂停。\n" +
		"• 左键上车或驻军。工程师占领敌方生产设施，可使用该设施的生产选项。\n" +
		"• [恐怖机器人] 可寄生地面载具，可通过维修厂、科技前哨站或工程师步兵车清除。\n" +
		"• 单位击杀晋升 ★老兵/★★★精英。[光棱塔] 相邻增伤，[航空/船厂] 立体作战。"
	)

	var cta_row := HBoxContainer.new()
	cta_row.add_theme_constant_override("separation", 12)
	rules.add_child(cta_row)

	var start_btn := Button.new()
	start_btn.text = "立即出击"
	start_btn.custom_minimum_size.y = 50
	start_btn.add_theme_font_size_override("font_size", 20)
	UITheme.style_primary_cta(start_btn)
	start_btn.pressed.connect(func() -> void:
		AudioSynth.play("ready")
		start_game_requested.emit({
			"seats": seats, "map_id": _map_id, "mobile_start": true, "ai_difficulty": _ai_diff,
			"starting_credits": _credits, "fog_enabled": _fog_enabled, "seed": randi(),
		})
	)
	_menu_button(cta_row, "返回主菜单", _show_setup.bind(false)).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_menu_button(cta_row, "操作指南", manual.popup_centered).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	maps.add_child(start_btn)

func _guide_section(parent: Container, caption: String, text: String) -> void:
	var heading := Label.new()
	heading.text = caption
	heading.add_theme_font_size_override("font_size", 18)
	heading.add_theme_color_override("font_color", Color("ffda86"))
	parent.add_child(heading)
	var lines := Label.new()
	lines.text = text
	lines.add_theme_font_size_override("font_size", 15)
	lines.add_theme_constant_override("line_spacing", 5)
	parent.add_child(lines)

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

func _show_setup(open: bool) -> void:
	_backdrop.self_modulate = Color("a6b1bb") if open else Color.WHITE
	_menu.visible = not open
	_setup.visible = open

func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and _setup.visible and event.is_action_pressed("ui_cancel"):
		_show_setup(false)
		get_viewport().set_input_as_handled()

func _rule_row(parent: Container, caption: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.custom_minimum_size.y = 42
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)
	var label := Label.new()
	label.text = caption
	label.custom_minimum_size.x = 94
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

func _add_country(parent: Container, index: int) -> void:
	var crest := TextureRect.new()
	crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	crest.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	crest.custom_minimum_size.x = 42
	_crests.append(crest)
	parent.add_child(crest)
	var options := OptionButton.new()
	options.add_theme_font_size_override("font_size", 17)
	options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for faction in GameData.COUNTRIES:
		for country in GameData.COUNTRIES[faction]:
			options.add_item(GameData.FACTIONS[faction].short_name + " · " + country)
			options.set_item_metadata(options.item_count - 1, [country, faction])
			options.get_popup().set_item_tooltip(options.item_count - 1, GameData.country_description(country))
	options.item_selected.connect(func(i):
		var choice: Array = options.get_item_metadata(i)
		seats[index].country = choice[0]
		seats[index].faction = choice[1]
		_refresh_selection_states()
	)
	_countries.append(options)
	parent.add_child(options)

func refresh_save_button() -> void:
	if _load_save_btn != null:
		_load_save_btn.disabled = not BattleWorld.SLOTS.keys().any(func(path): return FileAccess.file_exists(path))

func _get_map_preview(mid: String) -> Texture2D:
	var key := mid + str(seats.map(func(seat): return seat.spawn))
	if _map_preview_cache.has(key):
		return _map_preview_cache[key]
	var bm := BattleMap.new()
	bm.setup_map(mid, 1337, false, BattleMap.size_for(mid, seats.size()))
	var spots := bm.prepare_spawns(seats, 1337, false)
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
			if t == GameData.TileType.WATER:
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
				var ink: Color = Color("111a25") if d > 8 else Color.WHITE if d > 6 else GameData.COLORS[t]
				img.set_pixel(center.x + x, center.y + y, ink)
	bm.free()
	var tex := ImageTexture.create_from_image(img)
	_map_preview_cache[key] = tex
	return tex

func _refresh_selection_states() -> void:
	for seat in seats:
		var countries: Array = GameData.COUNTRIES[seat.faction]
		if seat.get("country") not in countries: seat.country = countries[0]
	for i in _countries.size():
		var options := _countries[i]
		for j in options.item_count:
			if options.get_item_metadata(j)[0] == seats[i].country:
				options.select(j)
				break
		options.tooltip_text = GameData.country_description(seats[i].country)
		_crests[i].texture = SpriteAtlas.get_faction_crest(seats[i].faction)
		_crests[i].tooltip_text = GameData.FACTIONS[seats[i].faction].desc
	_deployment.text = "%d 名电脑    ·    调整数量与队伍" % (seats.size() - 1)
	var side := BattleMap.size_for(_map_id, seats.size())
	_map_size.text = "%d × %d   ·   %d 方" % [side, side, seats.size()]
	_map_preview_rect.texture = _get_map_preview(_map_id)
	_map_desc.text = GameData.MAPS[_map_picker.selected].desc
