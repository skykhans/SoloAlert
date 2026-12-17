class_name LobbyScreen
extends Control
## Red Alert Skirmish Lobby with faction crests, live tactical map preview, and briefing console.

signal start_game_requested(config: Dictionary)
signal load_save_requested(path: String)

var seats := [{"faction":"allied", "side":0, "spawn":0, "style":0}, {"faction":"soviet", "side":1, "spawn":1, "style":0}]
var _map_id: String = "twin_bridges"
var _ai_diff: String = "normal"
var _credits: int = 5000
var _fog_enabled: bool = true

var _p_fac_btns: Dictionary = {}
var _e_fac_btns: Dictionary = {}
var _map_btns: Dictionary = {}
var _diff_btns: Dictionary = {}
var _cred_btns: Dictionary = {}
var _fog_btn: Button
var _faction_desc: Label
var _map_desc: Label
var _map_preview_rect: TextureRect
var _map_preview_cache: Dictionary = {}
var _crest_player_rect: TextureRect
var _crest_enemy_rect: TextureRect
var _load_save_btn: Button
var _scan_angle: float = 0.0
var _bg_decor: Control

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_refresh_selection_states()

func _process(delta: float) -> void:
	_scan_angle = fmod(_scan_angle + delta * 0.45, TAU)
	if _bg_decor != null:
		_bg_decor.queue_redraw()

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.042, 0.052, 0.070)
	add_child(bg)

	# Atmospheric command console background with subtle tactical rings & grid
	_bg_decor = Control.new()
	_bg_decor.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg_decor.draw.connect(_draw_bg_decor)
	add_child(_bg_decor)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var main_panel := PanelContainer.new()
	main_panel.custom_minimum_size = Vector2(1140, 710)
	main_panel.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.078, 0.094, 0.122, 0.96), Color(0.36, 0.42, 0.52), 4))
	center.add_child(main_panel)

	var outer_vbox := VBoxContainer.new()
	outer_vbox.add_theme_constant_override("separation", 0)
	main_panel.add_child(outer_vbox)

	# Top Hazard & Command Banner Strip
	var banner := PanelContainer.new()
	banner.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.115, 0.055, 0.058), Color(0.75, 0.20, 0.18), 0))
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
	_crest_player_rect.custom_minimum_size = Vector2(48, 48)
	_crest_player_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	banner_hbox.add_child(_crest_player_rect)

	var title_vbox := VBoxContainer.new()
	title_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_vbox.add_theme_constant_override("separation", 2)
	banner_hbox.add_child(title_vbox)

	var title_lbl := Label.new()
	title_lbl.text = "SOLO ALERT · 孤军警戒"
	title_lbl.add_theme_font_size_override("font_size", 28)
	title_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.72))
	title_vbox.add_child(title_lbl)

	var sub_lbl := Label.new()
	sub_lbl.text = "单人遭遇战   /   1 名玩家对战 1～7 名本地 AI"
	sub_lbl.add_theme_font_size_override("font_size", 13)
	sub_lbl.add_theme_color_override("font_color", Color(0.85, 0.62, 0.52))
	title_vbox.add_child(sub_lbl)

	var vs_lbl := Label.new()
	vs_lbl.text = "VS"
	vs_lbl.add_theme_font_size_override("font_size", 22)
	vs_lbl.add_theme_color_override("font_color", Color(0.98, 0.78, 0.24))
	banner_hbox.add_child(vs_lbl)

	_crest_enemy_rect = TextureRect.new()
	_crest_enemy_rect.custom_minimum_size = Vector2(48, 48)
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
	left_vbox.add_theme_constant_override("separation", 10)
	body_hbox.add_child(left_vbox)

	left_vbox.add_child(_make_section_label("01 // 选择我方阵营"))
	var p_row := HBoxContainer.new()
	p_row.add_theme_constant_override("separation", 10)
	left_vbox.add_child(p_row)
	for fac_id in ["allied", "soviet"]:
		var b := Button.new()
		b.text = "  " + str(GameData.FACTIONS[fac_id]["name"])
		b.icon = SpriteAtlas.get_faction_crest(fac_id)
		b.expand_icon = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 48)
		b.toggle_mode = true
		var fid: String = fac_id
		b.pressed.connect(func() -> void:
			seats[0].faction = fid
			AudioSynth.play("click")
			_refresh_selection_states()
		)
		p_row.add_child(b)
		_p_fac_btns[fac_id] = b

	var fac_info_box := PanelContainer.new()
	fac_info_box.add_theme_stylebox_override("panel", UITheme.make_recessed_box())
	left_vbox.add_child(fac_info_box)
	var fi_m := MarginContainer.new()
	fi_m.add_theme_constant_override("margin_left", 10)
	fi_m.add_theme_constant_override("margin_right", 10)
	fi_m.add_theme_constant_override("margin_top", 6)
	fi_m.add_theme_constant_override("margin_bottom", 6)
	fac_info_box.add_child(fi_m)
	_faction_desc = Label.new()
	_faction_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_faction_desc.add_theme_font_size_override("font_size", 13)
	_faction_desc.add_theme_color_override("font_color", Color(0.68, 0.86, 1.0))
	fi_m.add_child(_faction_desc)

	left_vbox.add_child(_make_section_label("02 // 电脑阵营与难度"))
	var e_row := HBoxContainer.new()
	e_row.add_theme_constant_override("separation", 8)
	left_vbox.add_child(e_row)
	for fac_id in ["allied", "soviet"]:
		var b := Button.new()
		b.text = "电脑 1 · " + str(GameData.FACTIONS[fac_id]["short_name"])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 34)
		b.toggle_mode = true
		var fid: String = fac_id
		b.pressed.connect(func() -> void:
			seats[1].faction = fid
			AudioSynth.play("click")
			_refresh_selection_states()
		)
		e_row.add_child(b)
		_e_fac_btns[fac_id] = b

	var deployment := Button.new()
	deployment.text = "1 名本地 AI  ·  调整数量、国家与队伍"
	deployment.custom_minimum_size.y = 34
	left_vbox.add_child(deployment)
	deployment.pressed.connect(func():
		var dialog := preload("res://scripts/ui/deployment.gd").new()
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

	# Middle Column: Live Map Selector + Satellite Preview
	var mid_panel := PanelContainer.new()
	mid_panel.custom_minimum_size = Vector2(300, 0)
	mid_panel.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.068, 0.082, 0.106), Color(0.28, 0.34, 0.42), 3))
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

	mid_vbox.add_child(_make_section_label("04 // 战场卫星图预览"))

	var preview_frame := PanelContainer.new()
	preview_frame.add_theme_stylebox_override("panel", UITheme.make_recessed_box(Color(0.03, 0.04, 0.05), Color(0.26, 0.50, 0.66)))
	mid_vbox.add_child(preview_frame)

	var preview_center := CenterContainer.new()
	preview_frame.add_child(preview_center)

	_map_preview_rect = TextureRect.new()
	_map_preview_rect.custom_minimum_size = Vector2(228, 228)
	_map_preview_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_map_preview_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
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
	_map_desc.add_theme_font_size_override("font_size", 12)
	_map_desc.add_theme_color_override("font_color", Color(0.75, 0.82, 0.88))
	mid_vbox.add_child(_map_desc)

	# Right Column: Tactical Field Manual
	var right_panel := PanelContainer.new()
	right_panel.custom_minimum_size = Vector2(345, 0)
	right_panel.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.068, 0.082, 0.106), Color(0.28, 0.34, 0.42), 3))
	body_hbox.add_child(right_panel)

	var r_pad := MarginContainer.new()
	r_pad.add_theme_constant_override("margin_left", 14)
	r_pad.add_theme_constant_override("margin_right", 14)
	r_pad.add_theme_constant_override("margin_top", 12)
	r_pad.add_theme_constant_override("margin_bottom", 12)
	right_panel.add_child(r_pad)

	var r_vbox := VBoxContainer.new()
	r_vbox.add_theme_constant_override("separation", 8)
	r_pad.add_child(r_vbox)

	r_vbox.add_child(_make_section_label("作战指挥手册 · 操作指南"))

	var manual_box := PanelContainer.new()
	manual_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	manual_box.add_theme_stylebox_override("panel", UITheme.make_recessed_box())
	r_vbox.add_child(manual_box)

	var mb_pad := MarginContainer.new()
	mb_pad.add_theme_constant_override("margin_left", 10)
	mb_pad.add_theme_constant_override("margin_right", 10)
	mb_pad.add_theme_constant_override("margin_top", 8)
	mb_pad.add_theme_constant_override("margin_bottom", 8)
	manual_box.add_child(mb_pad)

	var manual_body := Label.new()
	manual_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	manual_body.add_theme_font_size_override("font_size", 12)
	manual_body.add_theme_color_override("font_color", Color(0.84, 0.89, 0.94))
	manual_body.text = (
		"【基础发育流程】\n" +
		"1. 优先建 [发电厂]，电力不足将拖慢建造并关闭雷达与防空/高级塔。\n" +
		"2. 建 [矿石精炼厂] 自动获赠采矿车，采集金矿与紫宝石。\n" +
		"3. 建造 [兵营] [战车工厂] [雷达站] [作战实验室] 解锁空军与超武。\n\n" +
		"【默认按键】\n" +
		"• 左键框选，Shift 加减选。双击或 T 选屏内同型，连按 T 选全图同型\n" +
		"• 左键移动、攻击、采矿或设集结点，右键取消指令或清除选择\n" +
		"• 方向键、贴边、中键或右键拖动平移视角，滚轮缩放\n" +
		"• [A] 强攻  [S] 停止  [D] 部署  [H] 基地  [B] 全军  [N] 矿车  [空格] 警报点\n" +
		"• [K] 维修  [L] 出售  [Ctrl+数字] 编队  [Shift+数字] 加选  [Q/W/E/R] 分页\n\n" +
		"【指挥与后勤】\n" +
		"• Shift 追加指令或批量生产，Ctrl+左键强制攻击，X 散开，Esc 取消或暂停。\n" +
		"• 左键上车/驻军；工程师占领敌方生产设施，可使用该设施的生产选项。\n" +
		"• [恐怖机器人] 可寄生敌方载具并脱壳重生，需 [工程师乘坐的多功能步兵车/维修中心] 清除。\n" +
		"• 单位击杀晋升 ★老兵/★★★精英；[光棱塔] 相邻增伤，[航空/船厂] 立体作战。"
	)
	mb_pad.add_child(manual_body)

	# Bottom Primary Launch + Load Save CTA Row
	var cta_row := HBoxContainer.new()
	cta_row.add_theme_constant_override("separation", 12)
	root_vbox.add_child(cta_row)

	var start_btn := Button.new()
	start_btn.text = "▶   立即出击"
	start_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	start_btn.custom_minimum_size = Vector2(0, 54)
	start_btn.add_theme_font_size_override("font_size", 20)
	UITheme.style_primary_cta(start_btn, Color(0.72, 0.16, 0.14))
	start_btn.pressed.connect(func() -> void:
		AudioSynth.play("ready")
		start_game_requested.emit({
			"seats": seats, "map_id": _map_id, "ai_difficulty": _ai_diff,
			"starting_credits": _credits, "fog_enabled": _fog_enabled, "seed": randi(),
		})
	)
	cta_row.add_child(start_btn)

	var settings := Button.new()
	settings.text = "画面与按键"
	settings.custom_minimum_size.x = 150
	settings.pressed.connect(func():
		var dialog := preload("res://scripts/ui/settings.gd").new()
		add_child(dialog)
		dialog.popup_centered()
	)
	cta_row.add_child(settings)
	_load_save_btn = Button.new()
	_load_save_btn.text = "读取战局"
	_load_save_btn.custom_minimum_size = Vector2(210, 54)
	_load_save_btn.add_theme_font_size_override("font_size", 16)
	_load_save_btn.pressed.connect(func() -> void:
		AudioSynth.play("ready")
		preload("res://scripts/ui/save_slots.gd").open(self, false, load_save_requested.emit)
	)
	cta_row.add_child(_load_save_btn)
	refresh_save_button()

func refresh_save_button() -> void:
	if _load_save_btn != null:
		_load_save_btn.disabled = not BattleWorld.SLOTS.keys().any(func(path): return FileAccess.file_exists(path))

func _draw_bg_decor() -> void:
	var s: Vector2 = _bg_decor.size
	for x in range(0, int(s.x), 64):
		_bg_decor.draw_line(Vector2(x, 0), Vector2(x, s.y), Color(0.11, 0.15, 0.21, 0.35), 1.0)
	for y in range(0, int(s.y), 64):
		_bg_decor.draw_line(Vector2(0, y), Vector2(s.x, y), Color(0.11, 0.15, 0.21, 0.35), 1.0)
	# Subtle radar sweep rings in corners
	var rc := Vector2(140.0, 140.0)
	_bg_decor.draw_arc(rc, 90.0, 0.0, TAU, 36, Color(0.18, 0.45, 0.65, 0.18), 1.5)
	_bg_decor.draw_arc(rc, 50.0, 0.0, TAU, 24, Color(0.18, 0.45, 0.65, 0.14), 1.0)
	_bg_decor.draw_line(rc, rc + Vector2.from_angle(_scan_angle) * 90.0, Color(0.25, 0.78, 0.95, 0.25), 2.0)

func _get_map_preview(mid: String) -> Texture2D:
	var key := mid + str(seats.map(func(seat): return seat.spawn))
	if _map_preview_cache.has(key):
		return _map_preview_cache[key]
	var bm := BattleMap.new()
	bm.setup_map(mid, 1337)
	var spots := bm.prepare_spawns(seats, 1337)
	var w: int = GameData.MAP_WIDTH
	var h: int = GameData.MAP_HEIGHT
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		for x in range(w):
			var t: int = bm.get_tile(Vector2i(x, y))
			var c := Color(0.15, 0.27, 0.13)
			match t:
				GameData.TileType.DIRT:
					c = Color(0.30, 0.25, 0.17)
				GameData.TileType.ROAD:
					c = Color(0.25, 0.27, 0.30)
				GameData.TileType.WATER:
					c = Color(0.08, 0.24, 0.44)
				GameData.TileType.BRIDGE:
					c = Color(0.55, 0.56, 0.60)
				GameData.TileType.CLIFF:
					c = Color(0.42, 0.38, 0.34)
				GameData.TileType.ORE:
					c = Color(0.95, 0.76, 0.16)
				GameData.TileType.GEM:
					c = Color(0.88, 0.34, 0.98)
				GameData.TileType.TREE:
					c = Color(0.08, 0.19, 0.08)
			img.set_pixel(x, y, c)
	for t in spots.size():
		for y in range(-2, 3):
			for x in range(-2, 3):
				var cell := spots[t] + Vector2i(x,y)
				img.set_pixel(cell.x,cell.y,GameData.COLORS[t])
	bm.free()
	var tex := ImageTexture.create_from_image(img)
	_map_preview_cache[key] = tex
	return tex

func _make_section_label(txt: String) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", Color(0.98, 0.80, 0.28))
	return l

func _refresh_selection_states() -> void:
	for seat in seats:
		var countries: Array = GameData.COUNTRIES[seat.faction]
		if seat.get("country") not in countries: seat.country = countries[0]
	for k: String in _p_fac_btns:
		(_p_fac_btns[k] as Button).button_pressed = (k == seats[0].faction)
	for k: String in _e_fac_btns:
		(_e_fac_btns[k] as Button).button_pressed = (k == seats[1].faction)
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
	_map_preview_rect.texture = _get_map_preview(_map_id)
	for m in GameData.MAPS:
		if str(m["id"]) == _map_id:
			_map_desc.text = str(m["desc"])
			break
