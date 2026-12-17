class_name BattleHUD
extends Control
## Sidebar with radar, production, power and selected unit commands.

signal return_to_lobby_requested
signal restart_match_requested

var world_ref: BattleWorld = null
var active_tab: String = "main"
var _pages := {}

# Sidebar widgets
var _crest_rect: TextureRect
var _credits_label: Label
var _timer_label: Label
var _mute_btn: Button
var _minimap: MinimapView
var _repair_btn: Button
var _sell_btn: Button
var _power_buttons := {}
var _power_led: Control
var _power_label: Label
var _tab_buttons: Dictionary = {}
var _tooltip_label: Label

# Power state for custom LED bar
var _pow_prod: int = 30
var _pow_cons: int = 0

# Selection and orders
var _selection_panel: VBoxContainer
var _selection_title: Label
var _selection_detail: Label
var _cmd_deploy_btn: Button
var command_buttons := {}

# Top status alert
var _alert_panel: PanelContainer
var _alert_label: Label
var _alert_timer: float = 0.0
var _country_label: Label

# End-game & Pause modals
var _end_overlay: ColorRect
var _end_title: Label
var _end_stats: Label
var _pause_overlay: ColorRect
var _pause_speed_btns: Dictionary = {}
var _pause_edge_btn: Button
var _vol_slider: HSlider

var _item_slots: Array[Dictionary]:
	get: return _pages[active_tab].slots
var _refresh_accum: float = 0.0

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_ui()
	_disable_button_focus(self)

func _disable_button_focus(root: Node) -> void:
	for ch in root.get_children():
		if ch is Button:
			(ch as Button).focus_mode = Control.FOCUS_NONE
		_disable_button_focus(ch)

func bind_world(w: BattleWorld) -> void:
	world_ref = w
	if not world_ref.hud_dirty.is_connected(_on_hud_dirty):
		world_ref.hud_dirty.connect(_on_hud_dirty)
	if not world_ref.status_message.is_connected(_on_status_message):
		world_ref.status_message.connect(_on_status_message)
	if not world_ref.match_finished.is_connected(_on_match_finished):
		world_ref.match_finished.connect(_on_match_finished)
	if not world_ref.pause_requested.is_connected(_on_pause_requested):
		world_ref.pause_requested.connect(_on_pause_requested)
	for tab in _tab_buttons:
		var action: int = {"main":KEY_Q,"defense":KEY_W,"infantry":KEY_E,"vehicle":KEY_R}[tab]
		_tab_buttons[tab].text = Profile.COMMANDS[action] + " " + Profile.key_name(action)
	for action in command_buttons:
		var key := Profile.key_name(action)
		command_buttons[action].text = "%s(%s)" % [Profile.COMMANDS[action], "空格" if key == "Space" else key]
	w.camera.edge_scroll_enabled = _pause_edge_btn.button_pressed
	_minimap.set_world(w)
	_alert_timer = 0.0
	_alert_panel.visible = false
	_end_overlay.visible = false
	_set_paused(false)
	_set_game_speed(Engine.time_scale)
	var fac: String = world_ref.get_team_faction(GameData.Team.PLAYER)
	if _crest_rect != null:
		_crest_rect.texture = SpriteAtlas.get_faction_crest(fac)
	_switch_tab("main", true)

func _process(delta: float) -> void:
	if _alert_timer > 0.0:
		_alert_timer -= delta
		if _alert_timer <= 0.0:
			_alert_panel.visible = false
	_refresh_accum += delta
	if _refresh_accum >= 0.08:
		_refresh_accum = 0.0
		_refresh_hud()

func _unhandled_key_input(event: InputEvent) -> void:
	if world_ref == null or not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var kc: int = Profile.command(event.keycode)
		if get_tree().paused:
			if kc == KEY_ESCAPE and _pause_overlay.visible:
				_set_paused(false)
				get_viewport().set_input_as_handled()
			return
		match kc:
			KEY_Q:
				_switch_tab("main")
			KEY_W:
				_switch_tab("defense")
			KEY_E:
				_switch_tab("infantry")
			KEY_R:
				_switch_tab("vehicle")

func _build_ui() -> void:
	# 1. Right Command Sidebar
	var sidebar := PanelContainer.new()
	sidebar.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	sidebar.offset_left = -RTSCamera.SIDEBAR_WIDTH
	sidebar.offset_right = 0.0
	sidebar.mouse_filter = Control.MOUSE_FILTER_STOP
	sidebar.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.082, 0.098, 0.125, 0.98), Color(0.36, 0.42, 0.52), 0))
	add_child(sidebar)

	var sb_pad := MarginContainer.new()
	sb_pad.add_theme_constant_override("margin_left", 8)
	sb_pad.add_theme_constant_override("margin_right", 8)
	sb_pad.add_theme_constant_override("margin_top", 8)
	sb_pad.add_theme_constant_override("margin_bottom", 8)
	sidebar.add_child(sb_pad)

	var sb_vbox := VBoxContainer.new()
	sb_vbox.add_theme_constant_override("separation", 6)
	sb_pad.add_child(sb_vbox)

	# Top Crest + Recessed Digital Credits Display + Menu
	var top_box := PanelContainer.new()
	top_box.add_theme_stylebox_override("panel", UITheme.make_recessed_box(Color(0.04, 0.05, 0.07), Color(0.28, 0.34, 0.42)))
	sb_vbox.add_child(top_box)

	var top_pad := MarginContainer.new()
	top_pad.add_theme_constant_override("margin_left", 6)
	top_pad.add_theme_constant_override("margin_right", 6)
	top_pad.add_theme_constant_override("margin_top", 4)
	top_pad.add_theme_constant_override("margin_bottom", 4)
	top_box.add_child(top_pad)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 5)
	top_pad.add_child(top_row)

	_crest_rect = TextureRect.new()
	_crest_rect.custom_minimum_size = Vector2(26, 26)
	_crest_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_crest_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	top_row.add_child(_crest_rect)

	_credits_label = Label.new()
	_credits_label.text = "$ 5000"
	_credits_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_credits_label.add_theme_font_size_override("font_size", 19)
	_credits_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.24))
	top_row.add_child(_credits_label)

	_timer_label = Label.new()
	_timer_label.text = "00:00"
	_timer_label.add_theme_font_size_override("font_size", 11)
	_timer_label.add_theme_color_override("font_color", Color(0.68, 0.78, 0.88))
	top_row.add_child(_timer_label)

	_mute_btn = Button.new()
	_mute_btn.text = "静" if AudioSynth.muted else "声"
	_mute_btn.custom_minimum_size = Vector2(28, 24)
	_mute_btn.add_theme_font_size_override("font_size", 11)
	_mute_btn.pressed.connect(func() -> void:
		AudioSynth.set_muted(not AudioSynth.muted)
		Profile.put("mute", AudioSynth.muted)
		_mute_btn.text = "静" if AudioSynth.muted else "声"
	)
	top_row.add_child(_mute_btn)

	var menu_btn := Button.new()
	menu_btn.text = "暂停"
	menu_btn.custom_minimum_size = Vector2(40, 24)
	menu_btn.add_theme_font_size_override("font_size", 11)
	menu_btn.pressed.connect(func() -> void:
		_set_paused(not _pause_overlay.visible)
		AudioSynth.play("click")
	)
	top_row.add_child(menu_btn)

	# Framed Radar Monitor
	var radar_frame := PanelContainer.new()
	radar_frame.add_theme_stylebox_override("panel", UITheme.make_recessed_box(Color(0.03, 0.04, 0.05), Color(0.28, 0.36, 0.46)))
	sb_vbox.add_child(radar_frame)

	var map_center := CenterContainer.new()
	radar_frame.add_child(map_center)
	_minimap = MinimapView.new()
	map_center.add_child(_minimap)

	# Repair and sell
	var tools_row := HBoxContainer.new()
	tools_row.add_theme_constant_override("separation", 4)
	sb_vbox.add_child(tools_row)

	_country_label = Label.new()
	_country_label.custom_minimum_size.x = 56
	_country_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_country_label.add_theme_font_size_override("font_size", 13)
	_country_label.add_theme_color_override("font_color", Color(0.65, 0.92, 1.0))
	tools_row.add_child(_country_label)
	for action in [KEY_K, KEY_L]:
		var tool := Button.new()
		tool.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tool.custom_minimum_size.y = 28
		tool.toggle_mode = true
		tool.pressed.connect(func():
			world_ref.command(action)
			AudioSynth.play("click")
		)
		tools_row.add_child(tool)
		command_buttons[action] = tool
	_repair_btn = command_buttons[KEY_K]
	_sell_btn = command_buttons[KEY_L]

	# 4 Classic Production Tabs
	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 3)
	sb_vbox.add_child(tab_row)
	for t_id in ["main", "defense", "infantry", "vehicle"]:
		var tb := Button.new()
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tb.custom_minimum_size = Vector2(0, 30)
		tb.add_theme_font_size_override("font_size", 12)
		tb.toggle_mode = true
		tb.button_pressed = (t_id == active_tab)
		tb.pressed.connect(func() -> void:
			_switch_tab(t_id)
		)
		tab_row.add_child(tb)
		_tab_buttons[t_id] = tb

	# Segmented Power Bar + 2-Col Cameo Build Grid
	var build_area := HBoxContainer.new()
	build_area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	build_area.add_theme_constant_override("separation", 6)
	sb_vbox.add_child(build_area)

	var p_frame := PanelContainer.new()
	p_frame.custom_minimum_size = Vector2(36, 0)
	p_frame.add_theme_stylebox_override("panel", UITheme.make_recessed_box(Color(0.035, 0.045, 0.06), Color(0.24, 0.30, 0.38)))
	build_area.add_child(p_frame)

	var p_vbox := VBoxContainer.new()
	p_vbox.add_theme_constant_override("separation", 2)
	p_frame.add_child(p_vbox)

	_power_led = Control.new()
	_power_led.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_power_led.custom_minimum_size = Vector2(32, 180)
	_power_led.draw.connect(_draw_power_led)
	p_vbox.add_child(_power_led)

	_power_label = Label.new()
	_power_label.text = "30\n/0"
	_power_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_power_label.add_theme_font_size_override("font_size", 10)
	p_vbox.add_child(_power_label)

	var scroll_bg := PanelContainer.new()
	scroll_bg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll_bg.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll_bg.add_theme_stylebox_override("panel", UITheme.make_recessed_box(Color(0.045, 0.055, 0.072), Color(0.24, 0.29, 0.36)))
	build_area.add_child(scroll_bg)

	var sc_pad := MarginContainer.new()
	sc_pad.add_theme_constant_override("margin_left", 4)
	sc_pad.add_theme_constant_override("margin_right", 4)
	sc_pad.add_theme_constant_override("margin_top", 4)
	sc_pad.add_theme_constant_override("margin_bottom", 4)
	scroll_bg.add_child(sc_pad)

	for tab in _tab_buttons:
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.visible = tab == active_tab
		sc_pad.add_child(scroll)
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 5)
		grid.add_theme_constant_override("v_separation", 5)
		scroll.add_child(grid)
		var slots: Array[Dictionary] = []
		_pages[tab] = {"scroll": scroll, "grid": grid, "slots": slots, "roster": null}

	# Superweapon + Tactical Support Row
	var sw_row := HBoxContainer.new()
	sw_row.custom_minimum_size.y = 42
	sw_row.add_theme_constant_override("separation", 4)
	sb_vbox.add_child(sw_row)

	for id in GameData.POWER_COOLDOWNS:
		var button := Button.new()
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 26)
		button.add_theme_font_size_override("font_size", 11)
		button.visible = false
		button.pressed.connect(func() -> void: world_ref.select_power(id))
		sw_row.add_child(button)
		_power_buttons[id] = button

	# Hover details temporarily replace selection information without moving the grid.
	var info := PanelContainer.new()
	info.custom_minimum_size.y = 88
	info.add_theme_stylebox_override("panel", UITheme.make_recessed_box())
	sb_vbox.add_child(info)
	var padding := MarginContainer.new()
	for edge in ["left", "right", "top", "bottom"]:
		padding.add_theme_constant_override("margin_" + edge, 5)
	info.add_child(padding)
	_selection_panel = VBoxContainer.new()
	padding.add_child(_selection_panel)
	_selection_title = Label.new()
	_selection_title.add_theme_color_override("font_color", Color(0.98, 0.86, 0.34))
	_selection_panel.add_child(_selection_title)
	_selection_detail = Label.new()
	_selection_panel.add_child(_selection_detail)
	_tooltip_label = Label.new()
	padding.add_child(_tooltip_label)
	for label in [_selection_title, _selection_detail, _tooltip_label]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_font_size_override("font_size", 12)
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_selection_title.max_lines_visible = 2
	_selection_detail.max_lines_visible = 2
	_tooltip_label.max_lines_visible = 4

	var cmd_grid := GridContainer.new()
	cmd_grid.columns = 4
	sb_vbox.add_child(cmd_grid)
	for action in [KEY_A, KEY_S, KEY_D, KEY_G, KEY_P, KEY_F, KEY_V, KEY_X, KEY_T, KEY_B, KEY_N, KEY_H]:
		var button := Button.new()
		command_buttons[action] = button
		button.toggle_mode = action in [KEY_A, KEY_P, KEY_F]
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size.y = 26
		button.add_theme_font_size_override("font_size", 11)
		button.pressed.connect(func(): world_ref.command(action))
		cmd_grid.add_child(button)
	_cmd_deploy_btn = command_buttons[KEY_D]

	# 3. Top Tactical Broadcast Alert Banner
	_alert_panel = PanelContainer.new()
	_alert_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_alert_panel.offset_left = 14.0
	_alert_panel.offset_top = 12.0
	_alert_panel.offset_right = 560.0
	_alert_panel.offset_bottom = 48.0
	_alert_panel.visible = false
	_alert_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_alert_panel.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.08, 0.05, 0.05, 0.94), Color(0.85, 0.32, 0.24), 3))
	add_child(_alert_panel)

	_alert_label = Label.new()
	_alert_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_alert_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_alert_label.add_theme_font_size_override("font_size", 14)
	_alert_panel.add_child(_alert_label)

	# 4. End Match Modal
	_end_overlay = ColorRect.new()
	_end_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_end_overlay.color = Color(0.02, 0.03, 0.05, 0.80)
	_end_overlay.visible = false
	_end_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_end_overlay)

	var end_center := CenterContainer.new()
	end_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_end_overlay.add_child(end_center)

	var end_panel := PanelContainer.new()
	end_panel.custom_minimum_size = Vector2(510, 365)
	end_panel.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.08, 0.095, 0.125, 0.98), Color(0.86, 0.65, 0.25), 5))
	end_center.add_child(end_panel)

	var end_pad := MarginContainer.new()
	end_pad.add_theme_constant_override("margin_left", 26)
	end_pad.add_theme_constant_override("margin_right", 26)
	end_pad.add_theme_constant_override("margin_top", 22)
	end_pad.add_theme_constant_override("margin_bottom", 22)
	end_panel.add_child(end_pad)

	var end_vbox := VBoxContainer.new()
	end_vbox.add_theme_constant_override("separation", 16)
	end_pad.add_child(end_vbox)

	_end_title = Label.new()
	_end_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_title.add_theme_font_size_override("font_size", 28)
	end_vbox.add_child(_end_title)

	var stats_box := PanelContainer.new()
	stats_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stats_box.add_theme_stylebox_override("panel", UITheme.make_recessed_box())
	end_vbox.add_child(stats_box)

	_end_stats = Label.new()
	_end_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_stats.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_end_stats.add_theme_font_size_override("font_size", 15)
	stats_box.add_child(_end_stats)

	var end_btns := HBoxContainer.new()
	end_btns.add_theme_constant_override("separation", 14)
	end_vbox.add_child(end_btns)

	var replay_btn := Button.new()
	replay_btn.text = "▶ 再来一局"
	replay_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	replay_btn.custom_minimum_size = Vector2(0, 44)
	UITheme.style_primary_cta(replay_btn, Color(0.18, 0.50, 0.24))
	replay_btn.pressed.connect(func() -> void:
		_end_overlay.visible = false
		restart_match_requested.emit()
	)
	end_btns.add_child(replay_btn)

	var lobby_btn := Button.new()
	lobby_btn.text = "返回主界面"
	lobby_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lobby_btn.custom_minimum_size = Vector2(0, 44)
	lobby_btn.pressed.connect(func() -> void:
		_end_overlay.visible = false
		return_to_lobby_requested.emit()
	)
	end_btns.add_child(lobby_btn)

	# 5. Pause & Tactical Settings Modal
	_pause_overlay = ColorRect.new()
	_pause_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.color = Color(0.02, 0.03, 0.05, 0.76)
	_pause_overlay.visible = false
	_pause_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_pause_overlay)

	var p_center := CenterContainer.new()
	p_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.add_child(p_center)

	var p_panel := PanelContainer.new()
	p_panel.custom_minimum_size = Vector2(440, 445)
	p_panel.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.08, 0.095, 0.125, 0.98), Color(0.45, 0.52, 0.62), 5))
	p_center.add_child(p_panel)

	var p_pad := MarginContainer.new()
	p_pad.add_theme_constant_override("margin_left", 24)
	p_pad.add_theme_constant_override("margin_right", 24)
	p_pad.add_theme_constant_override("margin_top", 20)
	p_pad.add_theme_constant_override("margin_bottom", 20)
	p_panel.add_child(p_pad)

	var pause_vbox := VBoxContainer.new()
	pause_vbox.add_theme_constant_override("separation", 12)
	p_pad.add_child(pause_vbox)

	var p_title := Label.new()
	p_title.text = "战局暂停 · TACTICAL PAUSE"
	p_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p_title.add_theme_font_size_override("font_size", 22)
	p_title.add_theme_color_override("font_color", Color(0.98, 0.84, 0.28))
	pause_vbox.add_child(p_title)

	var spd_lbl := Label.new()
	spd_lbl.text = "游戏倍速:"
	pause_vbox.add_child(spd_lbl)

	var spd_row := HBoxContainer.new()
	spd_row.add_theme_constant_override("separation", 8)
	pause_vbox.add_child(spd_row)
	for sp_val in [1.0, 1.5, 2.0]:
		var sb := Button.new()
		sb.text = "%.1fx" % sp_val
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sb.toggle_mode = true
		var sv: float = sp_val
		sb.pressed.connect(func() -> void:
			_set_game_speed(sv)
			AudioSynth.play("click")
		)
		spd_row.add_child(sb)
		_pause_speed_btns[sp_val] = sb

	var vol_lbl := Label.new()
	vol_lbl.text = "音效音量:"
	pause_vbox.add_child(vol_lbl)

	_vol_slider = HSlider.new()
	_vol_slider.min_value = 0.0
	_vol_slider.max_value = 1.0
	_vol_slider.step = 0.05
	_vol_slider.value = Profile.option("volume", 0.75)
	_vol_slider.value_changed.connect(func(v: float) -> void:
		AudioSynth.set_volume_linear(v)
		Profile.put("volume", v)
		Profile.put("mute", AudioSynth.muted)
		_mute_btn.text = "静" if AudioSynth.muted else "声"
	)
	pause_vbox.add_child(_vol_slider)

	_pause_edge_btn = Button.new()
	_pause_edge_btn.text = "鼠标贴边滚屏: 开启"
	_pause_edge_btn.toggle_mode = true
	_pause_edge_btn.button_pressed = Profile.option("edge", true)
	if not _pause_edge_btn.button_pressed:
		_pause_edge_btn.text = "鼠标贴边滚屏: 关闭"
	_pause_edge_btn.pressed.connect(func() -> void:
		if world_ref != null and world_ref.camera != null:
			world_ref.camera.edge_scroll_enabled = _pause_edge_btn.button_pressed
			Profile.put("edge", _pause_edge_btn.button_pressed)
		_pause_edge_btn.text = "鼠标贴边滚屏: 开启" if _pause_edge_btn.button_pressed else "鼠标贴边滚屏: 关闭"
		AudioSynth.play("click")
	)
	pause_vbox.add_child(_pause_edge_btn)

	var p_bgm_btn := Button.new()
	p_bgm_btn.text = "背景音乐: 开启" if AudioSynth.bgm_enabled else "背景音乐: 关闭"
	p_bgm_btn.toggle_mode = true
	p_bgm_btn.button_pressed = AudioSynth.bgm_enabled
	p_bgm_btn.pressed.connect(func() -> void:
		AudioSynth.set_bgm_enabled(p_bgm_btn.button_pressed)
		Profile.put("music", p_bgm_btn.button_pressed)
		p_bgm_btn.text = "背景音乐: 开启" if p_bgm_btn.button_pressed else "背景音乐: 关闭"
		AudioSynth.play("click")
	)
	pause_vbox.add_child(p_bgm_btn)

	var sl_row := HBoxContainer.new()
	sl_row.add_theme_constant_override("separation", 10)
	pause_vbox.add_child(sl_row)

	for saving in [true, false]:
		var button := Button.new()
		button.text = "保存战局" if saving else "读取战局"
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 34)
		button.pressed.connect(func():
			preload("res://scripts/ui/save_slots.gd").open(self, saving, func(path):
				var ok := world_ref.save_match(path) if saving else world_ref.load_match(path)
				if ok:
					if not saving:
						bind_world(world_ref)
					_set_paused(false)
					AudioSynth.play("ready")
				else:
					_on_status_message("存档操作失败" if saving else world_ref.load_error, Color.ORANGE_RED)
			)
		)
		sl_row.add_child(button)

	var resume_btn := Button.new()
	resume_btn.text = "▶ 继续战斗 (Esc)"
	resume_btn.custom_minimum_size = Vector2(0, 40)
	UITheme.style_primary_cta(resume_btn, Color(0.18, 0.50, 0.24))
	resume_btn.pressed.connect(func() -> void:
		_set_paused(false)
		AudioSynth.play("click")
	)
	pause_vbox.add_child(resume_btn)

	var p_act_row := HBoxContainer.new()
	p_act_row.add_theme_constant_override("separation", 10)
	pause_vbox.add_child(p_act_row)

	var p_restart := Button.new()
	p_restart.text = "重新开局"
	p_restart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_restart.custom_minimum_size = Vector2(0, 36)
	p_restart.pressed.connect(func() -> void:
		_set_paused(false)
		restart_match_requested.emit()
	)
	p_act_row.add_child(p_restart)

	var p_lobby := Button.new()
	p_lobby.text = "返回主界面"
	p_lobby.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_lobby.custom_minimum_size = Vector2(0, 36)
	p_lobby.pressed.connect(func() -> void:
		_set_paused(false)
		return_to_lobby_requested.emit()
	)
	p_act_row.add_child(p_lobby)

func _draw_power_led() -> void:
	var s: Vector2 = _power_led.size
	if s.y < 20.0:
		return
	var segs: int = 20
	var pad_x: float = 5.0
	var pad_y: float = 4.0
	var seg_h: float = (s.y - pad_y * 2.0) / float(segs)
	var max_scale: float = maxf(140.0, float(maxi(_pow_prod, _pow_cons)) * 1.15)
	var lit_segs: int = int(round(clampf(float(_pow_prod) / max_scale, 0.0, 1.0) * float(segs)))
	var cons_y: float = s.y - pad_y - clampf(float(_pow_cons) / max_scale, 0.0, 1.0) * (s.y - pad_y * 2.0)

	var low_pow: bool = _pow_prod < _pow_cons
	for i in range(segs):
		var y_top: float = s.y - pad_y - float(i + 1) * seg_h + 1.0
		var r := Rect2(pad_x, y_top, s.x - pad_x * 2.0, maxf(2.0, seg_h - 2.0))
		var col := Color(0.12, 0.14, 0.17)
		if i < lit_segs:
			if low_pow:
				col = Color(0.95, 0.24, 0.20)
			elif _pow_prod < _pow_cons + 25:
				col = Color(0.98, 0.78, 0.18)
			else:
				var frac: float = float(i) / float(segs)
				col = Color(0.20, 0.92, 0.36).lerp(Color(0.55, 0.98, 0.42), frac)
		_power_led.draw_rect(r, col)

	# Demand threshold marker line
	_power_led.draw_line(Vector2(2.0, cons_y), Vector2(s.x - 2.0, cons_y), Color(1.0, 0.95, 0.95), 2.0)

func _switch_tab(tab_id: String, reset := false) -> void:
	if reset:
		for page in _pages.values():
			page.scroll.scroll_vertical = 0
			page.roster = null
	elif active_tab != tab_id:
		AudioSynth.play("tab")
	_show_item_info(false)
	active_tab = tab_id
	for tab in _tab_buttons:
		_tab_buttons[tab].button_pressed = tab == active_tab
		_pages[tab].scroll.visible = tab == active_tab
	_refresh_hud()

func _show_item_info(show_item: bool) -> void:
	_tooltip_label.visible = show_item
	_selection_panel.visible = not show_item

func _rebuild_grid_slots(roster: Dictionary) -> void:
	_show_item_info(false)
	var page: Dictionary = _pages[active_tab]
	page.roster = roster
	for ch in page.grid.get_children():
		ch.hide()
		ch.queue_free()
	_item_slots.clear()

	var catalog: Dictionary = GameData.BUILDINGS if active_tab in ["main", "defense"] else GameData.UNITS
	var ids := roster.keys()
	ids.sort_custom(func(a, b): return catalog[a].cost < catalog[b].cost)
	for id in ids:
		var item_def := GameData.faction_item(catalog[id], roster[id], world_ref.team_state[0].country)
		var slot := _create_item_slot(item_def, roster[id])
		page.grid.add_child(slot.btn)
		_item_slots.append(slot)

func _create_item_slot(item_def: Dictionary, fac: String) -> Dictionary:
	var item_id: String = str(item_def["id"])
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(96, 80)
	btn.clip_contents = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_stylebox_override("normal", UITheme.make_button_style(Color(0.11, 0.13, 0.17), Color(0.32, 0.38, 0.48), 1))
	btn.add_theme_stylebox_override("hover", UITheme.make_button_style(Color(0.16, 0.20, 0.26), Color(0.98, 0.80, 0.24), 2))
	btn.add_theme_stylebox_override("disabled", UITheme.make_button_style(Color(0.06, 0.07, 0.09, 0.92), Color(0.18, 0.20, 0.24), 1))

	var tex_rect := TextureRect.new()
	tex_rect.set_anchors_preset(Control.PRESET_TOP_WIDE)
	tex_rect.offset_left = 3.0
	tex_rect.offset_right = -3.0
	tex_rect.offset_top = 3.0
	tex_rect.offset_bottom = 59.0
	tex_rect.texture = SpriteAtlas.get_icon(item_id, fac, world_ref.team_state[0].country)
	tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_rect.stretch_mode = TextureRect.STRETCH_SCALE
	tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(tex_rect)

	# Bottom dark nameplate strip
	var plate := ColorRect.new()
	plate.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	plate.offset_top = -20.0
	plate.color = Color(0.05, 0.06, 0.08, 0.94)
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(plate)

	var name_lbl := Label.new()
	name_lbl.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	name_lbl.offset_top = -20.0
	name_lbl.text = str(item_def["name"])
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_lbl.add_theme_font_size_override("font_size", 11)
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(name_lbl)

	# Top-left gold cost tag
	var cost_lbl := Label.new()
	cost_lbl.set_anchors_preset(Control.PRESET_TOP_LEFT)
	cost_lbl.offset_left = 5.0
	cost_lbl.offset_top = 3.0
	cost_lbl.text = "$" + str(item_def["cost"])
	cost_lbl.add_theme_font_size_override("font_size", 10)
	cost_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.28))
	cost_lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.9))
	cost_lbl.add_theme_constant_override("shadow_offset_x", 1)
	cost_lbl.add_theme_constant_override("shadow_offset_y", 1)
	cost_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(cost_lbl)

	# Custom Clockwise Radial Progress Overlay
	var slot_state := {
		"id": item_id,
		"def": item_def,
		"btn": btn,
		"progress": 0.0,
		"active": false,
		"ready": false,
		"paused": false,
	}
	var radial_ov := Control.new()
	radial_ov.set_anchors_preset(Control.PRESET_FULL_RECT)
	radial_ov.offset_bottom = -20
	radial_ov.clip_contents = true
	radial_ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	radial_ov.draw.connect(func() -> void:
		_draw_cameo_overlay(radial_ov, slot_state)
	)
	btn.add_child(radial_ov)
	btn.move_child(radial_ov, 1)
	slot_state["overlay"] = radial_ov

	var badge_lbl := Label.new()
	badge_lbl.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	badge_lbl.offset_left = -56.0
	badge_lbl.offset_top = 3.0
	badge_lbl.offset_right = -4.0
	badge_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	badge_lbl.add_theme_font_size_override("font_size", 11)
	badge_lbl.add_theme_color_override("font_color", Color(0.40, 1.0, 0.50))
	badge_lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.95))
	badge_lbl.add_theme_constant_override("shadow_offset_x", 1)
	badge_lbl.add_theme_constant_override("shadow_offset_y", 1)
	badge_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(badge_lbl)
	slot_state["badge"] = badge_lbl

	btn.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed:
			var mb := ev as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT:
				_on_slot_left_click(item_id, mb.shift_pressed)
			elif mb.button_index == MOUSE_BUTTON_RIGHT:
				_on_slot_right_click(item_id, mb.shift_pressed)
	)
	btn.mouse_exited.connect(_show_item_info.bind(false))
	btn.mouse_entered.connect(func() -> void:
		_show_item_info(true)
		var p_delta: int = int(item_def.get("power", 0))
		var p_str: String = ""
		if p_delta > 0:
			p_str = " | 电力+%d" % p_delta
		elif p_delta < 0:
			p_str = " | 耗电%d" % (-p_delta)
		_tooltip_label.text = "%s ($%d%s): %s" % [str(item_def["name"]), int(item_def["cost"]), p_str, str(item_def["desc"])]
		if item_id in world_ref.team_state[0].stolen_plans:
			_tooltip_label.text += "\n实验室蓝图 · 任意己方兵营均可训练"
	)

	return slot_state

func _draw_cameo_overlay(ov: Control, st: Dictionary) -> void:
	var s: Vector2 = ov.size
	if s.x < 4.0 or s.y < 4.0:
		return
	if bool(st["ready"]):
		var pulse: float = 0.22 + 0.16 * sin(Time.get_ticks_msec() * 0.01)
		ov.draw_rect(Rect2(Vector2.ZERO, s), Color(0.25, 0.98, 0.45, pulse))
		ov.draw_rect(Rect2(1, 1, s.x - 2, s.y - 2), Color(0.35, 1.0, 0.55, 0.95), false, 2.0)
		return
	if not bool(st["active"]):
		return

	# Reveal the portrait clockwise while keeping the price and name readable.
	var prog: float = clampf(float(st["progress"]), 0.0, 1.0)
	var shade_col := Color(0.90, 0.68, 0.12, 0.38) if bool(st["paused"]) else Color(0.05, 0.10, 0.18, 0.56)
	if prog <= 0.0:
		ov.draw_rect(Rect2(Vector2.ZERO, s), shade_col)
	elif prog < 1.0:
		var center := s * 0.5
		var rad: float = s.length() * 0.62
		var start_ang: float = -PI * 0.5 + prog * TAU
		var end_ang: float = PI * 1.5
		if end_ang > start_ang:
			var pts := PackedVector2Array()
			pts.append(center)
			var steps: int = maxi(3, int(ceil((end_ang - start_ang) / 0.28)))
			for i in range(steps + 1):
				var a: float = lerpf(start_ang, end_ang, float(i) / float(steps))
				pts.append(center + Vector2.from_angle(a) * rad)
			ov.draw_polygon(pts, PackedColorArray([shade_col]))
	var accent := Color.GOLD if st.paused else Color.SKY_BLUE
	ov.draw_rect(Rect2(1, 1, s.x - 2, s.y - 2), accent, false, 1.5)
	ov.draw_rect(Rect2(1, s.y - 4, (s.x - 2) * prog, 3), accent)

func _on_slot_left_click(item_id: String, shift_held: bool) -> void:
	if world_ref == null:
		return
	if world_ref.get_ready_building(GameData.Team.PLAYER) == item_id:
		world_ref.set_cursor_mode(BattleWorld.CursorMode.PLACE_BUILDING)
		var action := "左键拖动铺设围墙" if item_id == "wall" else "左键放置建筑"
		world_ref.status_message.emit(action + "，右键退出并保留成品", Color.SKY_BLUE)
		AudioSynth.play("click")
		return
	if not world_ref.enqueue_item(GameData.Team.PLAYER, item_id, shift_held):
		var track := world_ref.get_track_for_item(item_id)
		var reason := "生产条件未满足"
		if track == "building" and not world_ref.get_ready_building(0).is_empty():
			reason = "请先放置或取消已完成的建筑"
		elif item_id == "wing" and world_ref.has_building_type(0, "airfield") and world_ref._free_air_slots(0) <= 0:
			reason = "没有空闲机位"
		elif world_ref.can_queue_item(0, item_id):
			reason = "已有建筑正在建造" if track == "building" else "生产队列已满"
		world_ref.status_message.emit(reason, Color.ORANGE)
		AudioSynth.play("alert")

func _on_slot_right_click(item_id: String, shift_held: bool = false) -> void:
	world_ref.toggle_pause_or_cancel(GameData.Team.PLAYER, item_id, shift_held)

func _on_hud_dirty() -> void:
	_refresh_hud()

func _on_pause_requested() -> void:
	if _end_overlay.visible:
		return
	_set_paused(not _pause_overlay.visible)

func _set_paused(paused: bool) -> void:
	_pause_overlay.visible = paused
	if get_tree() != null:
		get_tree().paused = paused

func _set_game_speed(spd: float) -> void:
	Engine.time_scale = spd
	for k: float in _pause_speed_btns:
		(_pause_speed_btns[k] as Button).button_pressed = is_equal_approx(k, spd)

func _on_status_message(text: String, color: Color) -> void:
	_alert_label.text = text
	_alert_label.add_theme_color_override("font_color", color)
	_alert_panel.visible = true
	_alert_timer = 4.2

func _on_match_finished(victory: bool, summary: Dictionary) -> void:
	var ps: Dictionary = summary.get("ally_stats", summary["player_stats"])
	var es: Dictionary = summary.get("opponent_stats", summary.get("enemy_stats", {}))
	var secs: int = int(summary["elapsed"])
	var mins: int = secs / 60
	var rem_s: int = secs % 60
	var score: int = int(ps.get("units_killed", 0)) * 40 + int(ps.get("buildings_destroyed", 0)) * 250 + int(ps.get("credits_earned", 0)) / 25
	_end_title.text = "对战胜利 · VICTORY!" if victory else "对战失败 · DEFEAT"
	_end_title.add_theme_color_override("font_color", Color(0.35, 0.96, 0.45) if victory else Color(0.96, 0.25, 0.25))
	_end_stats.text = (
		"交战时长: %02d:%02d   |   指挥评分: %d\n\n" % [mins, rem_s, score] +
		"建造建筑: %d   |   摧毁敌军建筑: %d\n" % [int(ps.get("buildings_built", 0)), int(ps.get("buildings_destroyed", 0))] +
		"训练单位: %d   |   歼敌数量: %d   |   战损: %d\n" % [int(ps.get("units_built", 0)), int(ps.get("units_killed", 0)), int(ps.get("units_lost", 0))] +
		"累计收入 $%d   |   敌方收入 $%d" % [int(ps.get("credits_earned", 0)), int(es.get("credits_earned", 0))]
	)
	_end_overlay.visible = true
	get_tree().paused = true

func _refresh_hud() -> void:
	if world_ref == null or world_ref.team_state.is_empty():
		return
	var t: int = GameData.Team.PLAYER
	_credits_label.text = "$ %05d" % world_ref.get_credits(t)
	var secs: int = int(world_ref.elapsed_time)
	_timer_label.text = "%02d:%02d" % [secs / 60, secs % 60]

	_repair_btn.button_pressed = (world_ref.cursor_mode == BattleWorld.CursorMode.REPAIR)
	_sell_btn.button_pressed = (world_ref.cursor_mode == BattleWorld.CursorMode.SELL)
	command_buttons[KEY_A].button_pressed = world_ref.cursor_mode == BattleWorld.CursorMode.ATTACK_MOVE
	command_buttons[KEY_P].button_pressed = world_ref.cursor_mode == BattleWorld.CursorMode.PATROL
	command_buttons[KEY_F].button_pressed = world_ref.cursor_mode == BattleWorld.CursorMode.FOLLOW

	var timers: Dictionary = world_ref.team_state[t].power_timers
	for id in _power_buttons:
		var button: Button = _power_buttons[id]
		button.visible = id in timers
		if not button.visible: continue
		var rem := ceili(timers[id])
		var label: String = GameData.BUILDINGS[id].name
		button.disabled = not world_ref.power_ready(t, id)
		var state := "%02d:%02d" % [rem / 60, rem % 60] if rem > 0 else "就绪"
		if not world_ref.has_sufficient_power(t): state = "断电"
		button.tooltip_text = label + " · " + state
		button.text = label.left(2) + ("\n" if timers.size() > 2 else " ") + state

	_country_label.text = world_ref.team_state[0].country
	_country_label.tooltip_text = GameData.country_description(_country_label.text)

	_pow_prod = world_ref.get_power_produced(t)
	_pow_cons = world_ref.get_power_consumed(t)
	_power_label.text = "%d\n/%d" % [_pow_prod, _pow_cons]
	var p_col := Color(0.25, 0.92, 0.35) if _pow_prod >= _pow_cons + 20 else (Color(0.98, 0.78, 0.16) if _pow_prod >= _pow_cons else Color(0.96, 0.24, 0.20))
	_power_label.add_theme_color_override("font_color", p_col)
	_power_led.queue_redraw()

	var roster := world_ref.production_roster(t, active_tab)
	if roster != _pages[active_tab].roster:
		_rebuild_grid_slots(roster)

	var ready_b: String = world_ref.get_ready_building(t)
	for slot in _item_slots:
		var item_id: String = str(slot["id"])
		var btn: Button = slot["btn"]
		var badge: Label = slot["badge"]
		var ov: Control = slot["overlay"]
		var unlocked: bool = world_ref.can_queue_item(t, item_id)
		var q_cnt: int = world_ref.get_item_queue_count(t, item_id)
		var track: String = world_ref.get_track_for_item(item_id)
		var active_entry: Dictionary = world_ref.get_active_queue_entry(t, track)

		btn.disabled = not unlocked and q_cnt == 0
		if ready_b == item_id:
			slot["ready"] = true
			slot["active"] = false
			slot["progress"] = 1.0
			badge.text = "就绪!"
		elif not active_entry.is_empty() and str(active_entry["id"]) == item_id:
			var frac: float = clampf(float(active_entry["progress"]), 0.0, 1.0)
			slot["ready"] = false
			slot["active"] = true
			slot["progress"] = frac
			slot["paused"] = bool(active_entry["paused"])
			if slot.paused: badge.text = "暂停"
			elif frac >= 1.0: badge.text = "待出港"
			elif world_ref.get_credits(t) == 0: badge.text = "缺资金"
			elif _pow_prod < _pow_cons: badge.text = "低电力"
			else: badge.text = "x" + str(q_cnt) if q_cnt > 1 else "%d%%" % int(frac * 100.0)
		else:
			slot["ready"] = false
			slot["active"] = false
			slot["progress"] = 0.0
			badge.text = ("x" + str(q_cnt)) if q_cnt > 0 else ""
			if q_cnt == 0 and item_id in world_ref.team_state[t].stolen_plans:
				badge.text = "蓝图"
			elif q_cnt == 0 and GameData.producer_for(slot.def) in world_ref.team_state[t].training_sites and slot.def.has("weapon"):
				badge.text = "老兵"
			if item_id == "wing" and q_cnt == 0 and world_ref.has_building_type(t, "airfield") and world_ref._free_air_slots(t) <= 0:
				badge.text = "满机位"
		ov.queue_redraw()

	_refresh_selection_panel()

func _refresh_selection_panel() -> void:
	var sel: Array[EntityBase] = []
	for e in world_ref.selected_entities:
		if is_instance_valid(e) and e.is_alive:
			sel.append(e)
	if sel.is_empty():
		_selection_title.text = "Ctrl + 数字编队 · 双按数字定位"
		_selection_detail.text = "左键选择或下令，右键取消或拖动视角。生产图标左键排队，右键暂停或取消，Shift 批量生产。"
		_cmd_deploy_btn.disabled = true
		return

	if sel.size() == 1:
		var e: EntityBase = sel[0]
		var team_tag: String = "中立" if e.team == GameData.Team.NEUTRAL else "己方" if e.team == 0 else ("盟友" if world_ref.allied(e.team, 0) else "敌方")
		var vet_tag: String = ""
		if e.vet_rank == 1:
			vet_tag = " [★ 老兵]"
		elif e.vet_rank >= 2:
			vet_tag = " [★★★ 精英]"
		_selection_title.text = "[%s] %s%s  %d/%d" % [team_tag, e.display_name, vet_tag, int(ceil(e.hp)), int(e.max_hp)]
		if not e.demolition.is_empty():
			var action := "派工程师拆除" if e.is_building() else "立即维修拆除"
			_selection_detail.text = "定时装置 %.1f 秒 · %s" % [e.demolition.left, action]
			_cmd_deploy_btn.disabled = true
		elif e.is_unit():
			var u := e as Unit
			if u.controlled_unit != null:
				_selection_detail.text = "已接管%s · 部署键解除控制" % u.controlled_unit.display_name
			elif u.chrono_primed:
				_selection_detail.text = "时空冻结 · 再次命中将被抹除" if u.chrono_lock > 0.0 else "时空标记 %.1f 秒 · 再次命中将被抹除" % u.chrono_slow_timer
			elif u.chrono_lock > 0.0:
				_selection_detail.text = "时空冻结 · 解除后继续执行指令"
			elif u.controller != null:
				_selection_detail.text = "受心灵控制 · 离开控制者的视野距离后解除"
			elif u.is_parachuting():
				_selection_detail.text = "正在空降 · 着陆后执行指令"
			elif u.order_mode == Unit.OrderMode.SERVICE and is_instance_valid(u.target_entity):
				var working := u.position.distance_to(u.target_entity.position) <= EntityBase.Logistics.VEHICLE_RANGE
				_selection_detail.text = "%s%s · 目标耐久 %d%%" % ["正在维修" if working else "正在跟随", u.target_entity.display_name, ceili(u.target_entity.get_hp_ratio() * 100)]
			elif u.order_mode == Unit.OrderMode.SEEK_SERVICE and is_instance_valid(u.target_entity):
				var arrived := EntityBase.Logistics.at_facility(u.target_entity, u)
				var activity := "治疗中" if u.is_infantry else "维修中"
				if arrived and u.target_entity.entity_id != "depot" and u.target_entity.servicing_unit != u: activity = "入口排队中"
				_selection_detail.text = "%s%s · %s" % ["寄生待清除 · " if u.parasite_team >= 0 else "", u.target_entity.display_name, activity if arrived else "前往途中"]
			elif u.parasite_team >= 0:
				_selection_detail.text = "遭到恐怖机器人寄生 · 按 %s 后点击载具安排维修" % Profile.key_name(KEY_K)
			elif u.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and is_instance_valid(u.target_entity):
				var action := "修复" if world_ref.allied(u.team, u.target_entity.team) else "占领"
				if u.entity_id == "spy": action = "渗透"
				_selection_detail.text = "前往%s%s" % [action, u.target_entity.display_name]
				if u.entity_id == "spy" and u.target_entity.entity_id == "tech_center":
					var blueprint: String = GameData.LAB_BLUEPRINTS[u.target_entity.faction]
					_selection_detail.text += " · 可解锁%s" % GameData.UNITS[blueprint].name
			elif u.entity_id == "spy":
				_selection_detail.text = "点选敌方地面步兵伪装" if u.disguise.is_empty() else "伪装为%s · 点选敌方电厂、雷达或生产设施渗透" % GameData.UNITS[u.disguise.id].name
			elif u.grip_left > 0.0:
				_selection_detail.text = "触手缠绕 · 航速下降"
			elif u.def_data.get("submerged", false):
				var exposed := u._fire_cd > 0.0 or u.sonar_mark > 0.0
				_selection_detail.text = ("暂时暴露" if exposed else "潜航中") + " · " + u.def_data.desc
			elif u.entity_id == "carrier":
				match world_ref.fx.sortie_phase(u):
					"air_strike": _selection_detail.text = "舰载机出击中 · 耐久 %d · 停止可召回" % world_ref.fx.planes[u].hp
					"air_return": _selection_detail.text = "舰载机返航中 · 耐久 %d · 等待回收" % world_ref.fx.planes[u].hp
					_: _selection_detail.text = u.def_data.desc
			elif u.order_mode == Unit.OrderMode.REPAIR_BRIDGE:
				_selection_detail.text = "正在前往断桥维修点"
			elif u.order_mode == Unit.OrderMode.CHARGE:
				var action := "协同射击" if world_ref.has_sufficient_power(u.team) else "供电"
				_selection_detail.text = "正在为线圈%s · 停止或移动可中断" % action if u.charging_in_range() else "正在前往线圈"
			elif u.is_repair_vehicle():
				_selection_detail.text = "左键指定受损载具 · Shift 追加维修 · 部署键卸客"
			elif u.entity_id == "ifv" and not u.passengers.is_empty():
				var rider_name: String = str(GameData.UNITS[u.passengers[0].id].get("name", u.passengers[0].id))
				var weapon_names := {"bullet":"狙击枪" if u.passengers[0].id == "sniper" else "机枪", "rocket":"导弹", "tesla":"电弧", "chrono_beam":"时空射线", "charge":"定时爆破", "detonate":"近身自爆", "control":"心灵控制", "radiation":"辐射射线"}
				var mount: String = "高射炮" if u.passengers[0].id == "flak_trooper" else weapon_names[u.get_active_weapon().proj_type]
				if u.passengers[0].id == "guard_dog": mount += "、识破伪装"
				if u.passengers[0].id == "spy": mount += "、视野+3"
				_selection_detail.text = "%s · %s · 部署键卸客" % [rider_name, mount]
			elif u.entity_id == "wing":
				var phase := ("待命" if u.ready_for_orders() else "停机补给") if u.landed else ("返航" if u.returning else "飞行中")
				_selection_detail.text = "%s · 续航 %d 秒 · %s" % [phase, u.fuel, "导弹就绪" if u._fire_cd <= 0.0 else ("装填 %.1f 秒" % u._fire_cd if u.landed else "已发射")]
				if not u.has_air_slot(): _selection_detail.text += " · 无可用机位"
				elif u.landed and not u.ready_for_orders() and not u.airfield.is_powered(): _selection_detail.text += " · 断电暂停"
				elif not u.landed and not u.returning: _selection_detail.text += " · 部署键返航"
			elif u.can_harvest:
				_selection_detail.text = "%s · 载矿 $%d / $%d" % [u.harvest_status(), u.cargo, u.harvest_capacity]
			elif u.entity_id == "desolator":
				_selection_detail.text = "辐射区已展开 · 移动收起" if u.deployed else "辐射射线 · 按部署键展开辐射区"
			elif u.entity_id == "gi":
				_selection_detail.text = "状态: %s  |  按部署键部署/收起沙袋阵地" % ("沙袋部署中 (+射程+护甲)" if u.deployed else "机动行军")
			elif u.entity_id == "mcv":
				_selection_detail.text = "再点车身或按部署键，在平坦空地展开建造厂"
			elif u.can_cloak:
				_selection_detail.text = "状态: %s  |  %s" % ["已伪装成松树 (静止隐蔽)" if u.cloaked else "未伪装 (静止1.25秒后伪装)", str(u.def_data.get("desc", ""))]
			elif u.can_chrono_blink:
				var cd_txt: String = "就绪" if u._blink_cd <= 0.0 else ("冷却 %.1f 秒" % u._blink_cd)
				_selection_detail.text = "时空闪现: %s  |  %s" % [cd_txt, str(u.def_data.get("desc", ""))]
			elif u.entity_id == "tanya":
				var c4_txt: String = "就绪" if u._fire_cd <= 0.0 else ("冷却 %.1f 秒" % u._fire_cd)
				_selection_detail.text = "C4 爆破: %s  |  %s" % [c4_txt, str(u.def_data.get("desc", ""))]
			else:
				_selection_detail.text = str(u.def_data.get("desc", ""))
			_cmd_deploy_btn.disabled = u.team != GameData.Team.PLAYER or not u.deployment_available()
		else:
			var b := e as Building
			_selection_detail.text = str(b.def_data.get("desc", ""))
			_cmd_deploy_btn.disabled = b.team != 0 or (b.entity_id != "con_yard" and b.passengers.is_empty())
			if b.entity_id == "barracks" and b.team == 0 and not world_ref.team_state[0].stolen_plans.is_empty():
				var specialists := PackedStringArray()
				for id in world_ref.team_state[0].stolen_plans: specialists.append(GameData.UNITS[id].name)
				_selection_detail.text = "已获取蓝图 · " + "、".join(specialists)
			elif b.entity_id in EntityBase.Logistics.FACILITIES and b.team == 0:
				var operation := "治疗步兵" if b.entity_id == "hospital" else "维修载具并清除寄生"
				var status := "空闲 · 派伤员到入口" if b.entity_id == "hospital" else "空闲 · 派车辆到入口"
				if b.entity_id == "depot":
					operation = "防空对地导弹 · 范围维修"
					status = "范围内无受损载具"
				elif b.entity_id == "dock":
					operation = "舰船生产与维修"
					status = "空闲 · 派舰艇回港"
				if b.servicing_count > 0: status = "服务中 %d" % b.servicing_count
				_selection_detail.text = "%s · %s" % [operation, status]
			elif b.entity_id == "airstrip" and b.team == GameData.Team.PLAYER:
				_cmd_deploy_btn.disabled = b.drop_left > 0
				_selection_detail.text = "空降准备中 · 还需 %d 秒" % ceili(b.drop_left) if b.drop_left > 0 else "空降就绪 · 按 %s 选择 %d 人落区" % [Profile.key_name(KEY_D), b.def_data.squad_size]
			elif b.entity_id == "refinery" and b.team == GameData.Team.PLAYER:
				var trucks := b.unload_queue()
				_selection_detail.text = "卸矿位空闲" if trucks.is_empty() else "正在卸矿 $%d · 排队 %d 辆" % [trucks[0].cargo, trucks.size() - 1]
			elif b.entity_id == "airfield" and b.team == 0:
				var radar := "雷达在线" if world_ref.is_radar_online(0) else "雷达离线"
				_selection_detail.text = "已分配机位 %d/%d · 排队 %d 架 · %s" % [world_ref.occupied_air_slots(b).size(), GameData.AIR_SLOTS, world_ref.get_item_queue_count(0, "wing"), radar + " · 可补给" if b.is_powered() else "断电暂停"]
				if b.offers_drop():
					_cmd_deploy_btn.disabled = not b.drop_ready()
					if b.is_powered():
						_selection_detail.text += " · %s 空降" % Profile.key_name(KEY_D) if b.drop_ready() else " · 空降 %d 秒" % ceili(b.drop_remaining())
			elif b.team == GameData.Team.PLAYER and b.entity_id in ["sensor", "shroud_generator", "cloning_center", "ore_purifier"]:
				_selection_detail.text = b.def_data.desc if b.is_powered() else "供电不足 · 功能暂停"
				if b.entity_id == "ore_purifier" and b.is_powered():
					_selection_detail.text = "卸矿增收 %d%% · 本队累计精炼加成 $%d" % [roundi(b.def_data.ore_bonus * 100), world_ref.team_state[0].stats.get("ore_bonus", 0)]
				if b.entity_id == "cloning_center" and b.is_powered(): _selection_detail.text = "每笔兵营订单额外复制一人 · 点击空地设置独立集结点"
				if b.entity_id == "sensor" and b.is_powered(): _selection_detail.text = "来袭目标点 %d · 橙色箭头指向目标位置" % world_ref.incoming_orders(b).size()
			elif b.entity_id == "tesla_coil" and b.team == 0:
				if not world_ref.has_sufficient_power(0):
					_selection_detail.text = "磁暴步兵正在供电" if b.is_powered() else "停电 · 选中磁暴步兵后点击线圈供电"
				elif b.charging_trooper() != null:
					_selection_detail.text = "已接入磁暴步兵 · 协同射击"
			elif b.entity_id == "con_yard": _selection_detail.text += "  ·  部署键收起基地"
			if b.team == GameData.Team.PLAYER and (b.supports_rally() or b.entity_id == "con_yard"):
				_selection_title.text += " · 主厂" if b.is_primary else " · 再点设为主厂"

		if e is Unit and e.team == GameData.Team.PLAYER:
			if e.order_mode == Unit.OrderMode.PATROL:
				_selection_title.text += " · 巡逻中" if e.orders.is_empty() else " · 到点后接续"
			elif e.order_mode == Unit.OrderMode.FOLLOW and is_instance_valid(e.leader):
				_selection_title.text += " · 跟随" + e.leader.display_name
			elif e.order_mode == Unit.OrderMode.BOARD and is_instance_valid(e.target_entity):
				_selection_title.text += " · 前往" + e.target_entity.display_name
			if not e.orders.is_empty(): _selection_title.text += " · 待执行 %d" % e.orders.size()
		if e.capacity > 0:
			_selection_title.text += "   %s %d/%d" % ["驻军" if e.is_building() else "搭载", e.passengers.size(), e.capacity]
			if e.team == GameData.Team.PLAYER or e.team == GameData.Team.NEUTRAL:
				var inbound := EntityBase.Logistics.incoming(e, GameData.Team.PLAYER).size()
				if inbound > 0: _selection_title.text += " · 在途 %d" % inbound
			if e.team == GameData.Team.PLAYER and e.capacity > 1 and not e.passengers.is_empty():
				var counts := {}
				for rider in e.passengers:
					var label: String = GameData.faction_item(GameData.UNITS[rider.id], rider.get("faction", e.faction), world_ref.team_state[0].country).name
					counts[label] = counts.get(label, 0) + 1
				var manifest := PackedStringArray()
				for label in counts: manifest.append("%s×%d" % [label, counts[label]])
				_selection_detail.text = "、".join(manifest) + " · 部署键卸载"
	else:
		var counts: Dictionary = {}
		var has_deployable: bool = false
		var patrols := 0
		var followers := 0
		var boarding := 0
		for e in sel:
			counts[e.display_name] = int(counts.get(e.display_name, 0)) + 1
			if e.is_unit():
				var su := e as Unit
				match su.order_mode:
					Unit.OrderMode.PATROL: patrols += 1
					Unit.OrderMode.FOLLOW: followers += 1
					Unit.OrderMode.BOARD: boarding += 1
				if su.team == GameData.Team.PLAYER and su.deployment_available(): has_deployable = true
		var parts: Array[String] = []
		for k: String in counts:
			parts.append("%s x%d" % [k, int(counts[k])])
		_selection_title.text = "已选中 %d 个单位 · %s" % [sel.size(), BattleWorld.FORMATIONS[world_ref.formation]]
		if patrols: _selection_title.text += " · 巡逻 %d" % patrols
		if followers: _selection_title.text += " · 跟随 %d" % followers
		if boarding: _selection_title.text += " · 登乘 %d" % boarding
		_selection_detail.text = "  |  ".join(parts)
		_cmd_deploy_btn.disabled = not has_deployable
