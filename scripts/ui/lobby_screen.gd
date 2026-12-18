class_name LobbyScreen
extends Control
## Red Alert Skirmish Lobby with faction crests, live tactical map preview, and briefing console.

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
var _map_btns: Dictionary = {}
var _diff_btns: Dictionary = {}
var _cred_btns: Dictionary = {}
var _fog_btn: Button
var _faction_desc: Label
var _map_heading: Label
var _map_desc: Label
var _map_preview_rect: TextureRect
var _map_preview_cache: Dictionary = {}
var _crest_player_rect: TextureRect
var _crest_enemy_rect: TextureRect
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
	var bold := UITheme.get_bold_font()
	var display := UITheme.get_display_font()
	title.text = "孤军警戒"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", display)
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
	subtitle.add_theme_font_override("font", bold)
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
		add_child(dialog)
		dialog.popup_centered()
	, 2)
	_menu_button(actions, "退出游戏", get_tree().quit, 3)
	refresh_save_button()
	_setup.set_anchors_preset(Control.PRESET_FULL_RECT)
	_setup.hide()
	add_child(_setup)
	var main_panel := PanelContainer.new()
	main_panel.custom_minimum_size = Vector2(1024, 720)
	var casing: StyleBoxTexture = UITheme.plate(UITheme.Plate.FRAME).duplicate()
	casing.set_content_margin_all(12)
	main_panel.add_theme_stylebox_override("panel", casing)
	_setup.add_child(main_panel)

	var outer_vbox := VBoxContainer.new()
	outer_vbox.add_theme_constant_override("separation", 0)
	main_panel.add_child(outer_vbox)

	# Top Hazard & Command Banner Strip
	var banner := PanelContainer.new()
	banner.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.HEADER))
	outer_vbox.add_child(banner)

	var banner_pad := MarginContainer.new()
	banner_pad.add_theme_constant_override("margin_left", 24)
	banner_pad.add_theme_constant_override("margin_right", 24)
	banner_pad.add_theme_constant_override("margin_top", 12)
	banner_pad.add_theme_constant_override("margin_bottom", 12)
	banner.add_child(banner_pad)

	var banner_hbox := HBoxContainer.new()
	banner_hbox.add_theme_constant_override("separation", 16)
	banner_pad.add_child(banner_hbox)

	_crest_player_rect = TextureRect.new()
	_crest_player_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_crest_player_rect.custom_minimum_size = Vector2(58, 58)
	_crest_player_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	banner_hbox.add_child(_crest_player_rect)

	var title_vbox := VBoxContainer.new()
	title_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_vbox.add_theme_constant_override("separation", 2)
	banner_hbox.add_child(title_vbox)

	var title_lbl := Label.new()
	title_lbl.text = "单人遭遇战"
	title_lbl.add_theme_font_size_override("font_size", 28)
	title_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.72))
	title_vbox.add_child(title_lbl)

	var sub_lbl := Label.new()
	sub_lbl.text = "1 名玩家对战 1～7 名本地 AI"
	sub_lbl.add_theme_font_size_override("font_size", 13)
	sub_lbl.add_theme_color_override("font_color", Color(0.72, 0.78, 0.82))
	title_vbox.add_child(sub_lbl)

	var vs_lbl := Label.new()
	vs_lbl.text = "VS"
	vs_lbl.add_theme_font_size_override("font_size", 22)
	vs_lbl.add_theme_color_override("font_color", Color(0.98, 0.78, 0.24))
	banner_hbox.add_child(vs_lbl)

	_crest_enemy_rect = TextureRect.new()
	_crest_enemy_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_crest_enemy_rect.custom_minimum_size = Vector2(58, 58)
	_crest_enemy_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	banner_hbox.add_child(_crest_enemy_rect)

	# Body Content
	var body_pad := MarginContainer.new()
	body_pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_pad.add_theme_constant_override("margin_left", 24)
	body_pad.add_theme_constant_override("margin_right", 24)
	body_pad.add_theme_constant_override("margin_top", 16)
	body_pad.add_theme_constant_override("margin_bottom", 18)
	outer_vbox.add_child(body_pad)

	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 16)
	body_pad.add_child(root_vbox)

	var body_hbox := HBoxContainer.new()
	body_hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_hbox.add_theme_constant_override("separation", 20)
	root_vbox.add_child(body_hbox)

	# Local skirmish settings
	var left_vbox := VBoxContainer.new()
	left_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_vbox.add_theme_constant_override("separation", 16)
	body_hbox.add_child(left_vbox)

	left_vbox.add_child(_make_section_label("01 // 玩家国家"))
	_add_country(left_vbox, 0)

	var fac_info_box := PanelContainer.new()
	fac_info_box.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
	left_vbox.add_child(fac_info_box)
	var fi_m := MarginContainer.new()
	fi_m.add_theme_constant_override("margin_left", 10)
	fi_m.add_theme_constant_override("margin_right", 10)
	fi_m.add_theme_constant_override("margin_top", 6)
	fi_m.add_theme_constant_override("margin_bottom", 6)
	fac_info_box.add_child(fi_m)
	_faction_desc = Label.new()
	_faction_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_faction_desc.add_theme_font_size_override("font_size", 15)
	_faction_desc.add_theme_color_override("font_color", Color(0.68, 0.86, 1.0))
	fi_m.add_child(_faction_desc)

	left_vbox.add_spacer(false)
	left_vbox.add_child(_make_section_label("02 // 电脑 1 国家与全局难度"))
	_add_country(left_vbox, 1)

	var deployment := Button.new()
	deployment.text = "1 名本地 AI  ·  调整数量、国家与队伍"
	deployment.custom_minimum_size.y = 34
	left_vbox.add_child(deployment)
	deployment.pressed.connect(func():
		var dialog := preload("res://scripts/ui/dialogs/deployment.gd").new()
		dialog.map_id = _map_id
		dialog.seats = seats.duplicate(true)
		dialog.configured.connect(func(result):
			seats = result
			deployment.text = "%d 名本地 AI  ·  调整数量、国家与队伍" % (seats.size() - 1)
			_refresh_selection_states()
		)
		add_child(dialog)
		dialog.popup_centered()
	)
	var d_row := HBoxContainer.new()
	d_row.add_theme_constant_override("separation", 8)
	left_vbox.add_child(d_row)
	for pair in [["easy", "简单 AI"], ["normal", "标准 AI"], ["brutal", "残酷 AI"]]:
		var b := Button.new()
		b.text = pair[1]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 34)
		b.toggle_mode = true
		var did: String = pair[0]
		b.pressed.connect(func() -> void:
			_ai_diff = did
			AudioSynth.play("click")
			_refresh_selection_states()
		)
		d_row.add_child(b)
		_diff_btns[did] = b

	left_vbox.add_spacer(false)
	left_vbox.add_child(_make_section_label("03 // 初始资金与视野规则"))
	var opt_row := HBoxContainer.new()
	opt_row.add_theme_constant_override("separation", 8)
	left_vbox.add_child(opt_row)
	for c_val in [3000, 5000, 10000]:
		var b := Button.new()
		b.text = "$" + str(c_val)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 36)
		b.toggle_mode = true
		var cv: int = c_val
		b.pressed.connect(func() -> void:
			_credits = cv
			AudioSynth.play("click")
			_refresh_selection_states()
		)
		opt_row.add_child(b)
		_cred_btns[cv] = b

	_fog_btn = Button.new()
	_fog_btn.text = "战争迷雾: 开启"
	_fog_btn.custom_minimum_size = Vector2(138, 36)
	_fog_btn.toggle_mode = true
	_fog_btn.button_pressed = true
	_fog_btn.pressed.connect(func() -> void:
		_fog_enabled = _fog_btn.button_pressed
		AudioSynth.play("click")
		_refresh_selection_states()
	)
	opt_row.add_child(_fog_btn)

	# Right Column: Live Map Selector + Satellite Preview
	var mid_panel := PanelContainer.new()
	mid_panel.custom_minimum_size = Vector2(410, 0)
	mid_panel.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
	body_hbox.add_child(mid_panel)

	var mid_pad := MarginContainer.new()
	mid_pad.add_theme_constant_override("margin_left", 14)
	mid_pad.add_theme_constant_override("margin_right", 14)
	mid_pad.add_theme_constant_override("margin_top", 12)
	mid_pad.add_theme_constant_override("margin_bottom", 12)
	mid_panel.add_child(mid_pad)

	var mid_vbox := VBoxContainer.new()
	mid_vbox.add_theme_constant_override("separation", 8)
	mid_pad.add_child(mid_vbox)

	_map_heading = _make_section_label("")
	mid_vbox.add_child(_map_heading)

	var preview_frame := PanelContainer.new()
	preview_frame.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
	mid_vbox.add_child(preview_frame)

	var preview_center := CenterContainer.new()
	preview_frame.add_child(preview_center)

	_map_preview_rect = TextureRect.new()
	_map_preview_rect.custom_minimum_size = Vector2(272, 272)
	_map_preview_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_map_preview_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_map_preview_rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	preview_center.add_child(_map_preview_rect)

	var map_grid := GridContainer.new()
	map_grid.columns = 2
	mid_vbox.add_child(map_grid)
	for m_info in GameData.MAPS:
		var b := Button.new()
		b.text = str(m_info["name"]).get_slice(" (", 0)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 32)
		b.toggle_mode = true
		var mid: String = str(m_info["id"])
		b.pressed.connect(func() -> void:
			_map_id = mid
			AudioSynth.play("click")
			_refresh_selection_states()
		)
		map_grid.add_child(b)
		_map_btns[mid] = b

	_map_desc = Label.new()
	_map_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_desc.add_theme_font_size_override("font_size", 14)
	_map_desc.add_theme_color_override("font_color", Color(0.75, 0.82, 0.88))
	mid_vbox.add_child(_map_desc)

	var manual := AcceptDialog.new()
	manual.title = "操作指南"
	manual.ok_button_text = "关闭指南"
	add_child(manual)
	var manual_body := Label.new()
	manual_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	manual_body.add_theme_font_size_override("font_size", 12)
	manual_body.add_theme_color_override("font_color", Color(0.84, 0.89, 0.94))
	manual_body.text = (
		"【基础发育流程】\n" +
		"1. 选中基地车，再点车身或按 D 展开，然后建造发电设施。\n" +
		"2. 建 [矿石精炼厂] 自动获赠采矿车，采集金矿与紫宝石。\n" +
		"3. 盟军建空指部，苏军建雷达站。配合战车工厂解锁作战实验室。\n\n" +
		"【默认按键】\n" +
		"• 左键框选，Shift 加减选。双击或 T 选屏内同型，连按 T 选全图同型\n" +
		"• 左键移动、攻击、采矿或设集结点，右键取消指令或清除选择\n" +
		"• 再点选中的生产设施指定主厂，再点载人运输单位或驻军建筑卸载。\n" +
		"• 雷达图左键拖动视角，右键快速下令。瞄准时左键指定位置，右键取消。\n" +
		"• 方向键、贴边、中键或右键拖动平移视角，滚轮缩放\n" +
		"• [A] 强攻  [S] 停止  [D] 部署  [H] 基地  [B] 全军  [N] 矿车  [空格] 警报点\n" +
		"• [K] 维修  [L] 出售  [Ctrl+数字] 编队  [Shift+数字] 加选  [Q/W/E/R] 分页\n\n" +
		"【指挥与后勤】\n" +
		"• Shift 追加指令或批量生产，Ctrl+左键强制攻击，X 散开，Esc 取消或暂停。\n" +
		"• 左键上车/驻军；工程师占领敌方生产设施，可使用该设施的生产选项。\n" +
		"• [恐怖机器人] 可寄生地面载具，可通过维修厂、科技前哨站或工程师步兵车清除。\n" +
		"• 单位击杀晋升 ★老兵/★★★精英；[光棱塔] 相邻增伤，[航空/船厂] 立体作战。"
	)
	manual.add_child(manual_body)

	var cta_row := HBoxContainer.new()
	cta_row.add_theme_constant_override("separation", 12)
	root_vbox.add_child(cta_row)

	var start_btn := Button.new()
	start_btn.text = "▶   立即出击"
	start_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	start_btn.custom_minimum_size = Vector2(0, 54)
	start_btn.add_theme_font_size_override("font_size", 20)
	UITheme.style_primary_cta(start_btn)
	start_btn.pressed.connect(func() -> void:
		AudioSynth.play("ready")
		start_game_requested.emit({
			"seats": seats, "map_id": _map_id, "mobile_start": true, "ai_difficulty": _ai_diff,
			"starting_credits": _credits, "fog_enabled": _fog_enabled, "seed": randi(),
		})
	)
	_menu_button(cta_row, "返回主菜单", _show_setup.bind(false)).custom_minimum_size.x = 180
	_menu_button(cta_row, "操作指南", func(): manual.popup_centered(Vector2i(720, 520))).custom_minimum_size.x = 160
	cta_row.add_child(start_btn)

func _menu_button(parent: Container, caption: String, action: Callable, emblem := -1) -> Button:
	var button := Button.new()
	button.text = caption
	button.custom_minimum_size.y = 58
	button.add_theme_font_size_override("font_size", 21)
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
	_backdrop.self_modulate = Color("474952") if open else Color.WHITE
	_menu.visible = not open
	_setup.visible = open

func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and _setup.visible and event.is_action_pressed("ui_cancel"):
		_show_setup(false)
		get_viewport().set_input_as_handled()

func _add_country(parent: Container, index: int) -> void:
	var options := OptionButton.new()
	options.custom_minimum_size.y = 38
	for faction in GameData.COUNTRIES:
		for country in GameData.COUNTRIES[faction]:
			options.add_item(GameData.FACTIONS[faction].name + " · " + country)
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

func _make_section_label(txt: String) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_override("font", UITheme.get_bold_font())
	l.add_theme_font_size_override("font_size", 16)
	l.add_theme_color_override("font_color", Color(0.98, 0.80, 0.28))
	return l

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
	for k: String in _map_btns:
		(_map_btns[k] as Button).button_pressed = (k == _map_id)
	for k: String in _diff_btns:
		(_diff_btns[k] as Button).button_pressed = (k == _ai_diff)
	for k: int in _cred_btns:
		(_cred_btns[k] as Button).button_pressed = (k == _credits)

	_fog_btn.button_pressed = _fog_enabled
	_fog_btn.text = "战争迷雾: 开启" if _fog_enabled else "战争迷雾: 关闭"

	_faction_desc.text = "%s · %s" % [seats[0].country, GameData.country_description(seats[0].country)]
	_faction_desc.tooltip_text = GameData.FACTIONS[seats[0].faction].desc
	_crest_player_rect.texture = SpriteAtlas.get_faction_crest(seats[0].faction)
	_crest_enemy_rect.texture = SpriteAtlas.get_faction_crest(seats[1].faction)
	var side := BattleMap.size_for(_map_id, seats.size())
	_map_heading.text = "04 // 战场卫星图       %d × %d  ·  %d 方" % [side, side, seats.size()]
	_map_preview_rect.texture = _get_map_preview(_map_id)
	for m in GameData.MAPS:
		if str(m["id"]) == _map_id:
			_map_desc.text = str(m["desc"])
			break
