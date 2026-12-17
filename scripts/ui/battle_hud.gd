class_name BattleHUD
extends Control
## Red Alert metallic right-side command console, radial cameo progress, LED power meter, and tactical bar.

signal return_to_lobby_requested
signal restart_match_requested
signal next_requested(config: Dictionary)
var _next_btn: Button
var _next_config: Dictionary

var world_ref: BattleWorld = null
var active_tab: String = "main"
var _roster := {}

# Sidebar widgets
var _crest_rect: TextureRect
var _credits_label: Label
var _timer_label: Label
var _speed_btn: Button
var _mute_btn: Button
var _minimap: MinimapView
var _repair_btn: Button
var _sell_btn: Button
var _sw_btn: Button
var _support_btn: Button
var _power_led: Control
var _power_label: Label
var _tab_buttons: Dictionary = {}
var _grid_container: GridContainer
var _tooltip_label: Label

# Power state for custom LED bar
var _pow_prod: int = 30
var _pow_cons: int = 0

# Bottom selection / orders panel
var _selection_panel: PanelContainer
var _selection_title: Label
var _selection_detail: Label
var _cmd_deploy_btn: Button
var command_buttons := {}

# Top status alert & campaign objective
var _alert_panel: PanelContainer
var _alert_label: Label
var _alert_timer: float = 0.0
var _mission_panel: PanelContainer
var _mission_label: Label

# End-game & Pause modals
var _end_overlay: ColorRect
var _end_title: Label
var _end_stats: Label
var _pause_overlay: ColorRect
var _pause_speed_btns: Dictionary = {}
var _pause_edge_btn: Button
var _vol_slider: HSlider
var _game_speed: float = 1.0

var _item_slots: Array[Dictionary] = []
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
		command_buttons[action].text = "%s(%s)" % [Profile.COMMANDS[action], Profile.key_name(action)]
	w.camera.edge_scroll_enabled = _pause_edge_btn.button_pressed
	_minimap.set_world(w)
	_end_overlay.visible = false
	_set_paused(false)
	_set_game_speed(Engine.time_scale)
	var fac: String = world_ref.get_team_faction(GameData.Team.PLAYER)
	if _crest_rect != null:
		_crest_rect.texture = SpriteAtlas.get_faction_crest(fac)
	_roster.clear()
	_refresh_hud()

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

	_speed_btn = Button.new()
	_speed_btn.text = "1x"
	_speed_btn.custom_minimum_size = Vector2(34, 24)
	_speed_btn.add_theme_font_size_override("font_size", 11)
	_speed_btn.pressed.connect(func() -> void:
		var next_s: float = 1.5 if is_equal_approx(_game_speed, 1.0) else (2.0 if is_equal_approx(_game_speed, 1.5) else 1.0)
		_set_game_speed(next_s)
		AudioSynth.play("click")
	)
	top_row.add_child(_speed_btn)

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

	# Repair / Sell / Superweapon Tactical Strip
	var tools_row := HBoxContainer.new()
	tools_row.add_theme_constant_override("separation", 4)
	sb_vbox.add_child(tools_row)

	_repair_btn = Button.new()
	_repair_btn.text = "维修"
	_repair_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_repair_btn.custom_minimum_size = Vector2(0, 28)
	_repair_btn.toggle_mode = true
	_repair_btn.pressed.connect(func() -> void:
		if world_ref == null:
			return
		var on := _repair_btn.button_pressed
		world_ref.set_cursor_mode(BattleWorld.CursorMode.REPAIR if on else BattleWorld.CursorMode.NORMAL)
		_sell_btn.button_pressed = false
		AudioSynth.play("click")
	)
	tools_row.add_child(_repair_btn)

	_sell_btn = Button.new()
	_sell_btn.text = "变卖"
	_sell_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sell_btn.custom_minimum_size = Vector2(0, 28)
	_sell_btn.toggle_mode = true
	_sell_btn.pressed.connect(func() -> void:
		if world_ref == null:
			return
		var on := _sell_btn.button_pressed
		world_ref.set_cursor_mode(BattleWorld.CursorMode.SELL if on else BattleWorld.CursorMode.NORMAL)
		_repair_btn.button_pressed = false
		AudioSynth.play("click")
	)
	tools_row.add_child(_sell_btn)

	# Superweapon + Tactical Support Row
	var sw_row := HBoxContainer.new()
	sw_row.add_theme_constant_override("separation", 4)
	sb_vbox.add_child(sw_row)

	_sw_btn = Button.new()
	_sw_btn.text = "超武: 未建"
	_sw_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sw_btn.custom_minimum_size = Vector2(0, 26)
	_sw_btn.add_theme_font_size_override("font_size", 11)
	_sw_btn.disabled = true
	_sw_btn.pressed.connect(func() -> void:
		if world_ref != null and world_ref.get_ready_superweapon(GameData.Team.PLAYER) != "":
			world_ref.set_cursor_mode(BattleWorld.CursorMode.SUPERWEAPON)
			AudioSynth.play("click")
	)
	sw_row.add_child(_sw_btn)

	_support_btn = Button.new()
	_support_btn.text = "支援: 未建"
	_support_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_support_btn.custom_minimum_size = Vector2(0, 26)
	_support_btn.add_theme_font_size_override("font_size", 11)
	_support_btn.disabled = true
	_support_btn.pressed.connect(func() -> void:
		if world_ref != null and bool(world_ref.get_support_info(GameData.Team.PLAYER)["ready"]):
			world_ref.set_cursor_mode(BattleWorld.CursorMode.SUPPORT)
			AudioSynth.play("click")
	)
	sw_row.add_child(_support_btn)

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

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc_pad.add_child(scroll)

	_grid_container = GridContainer.new()
	_grid_container.columns = 2
	_grid_container.add_theme_constant_override("h_separation", 5)
	_grid_container.add_theme_constant_override("v_separation", 5)
	scroll.add_child(_grid_container)

	# Recessed Tactical Tooltip Terminal
	var tip_panel := PanelContainer.new()
	tip_panel.custom_minimum_size = Vector2(0, 62)
	tip_panel.add_theme_stylebox_override("panel", UITheme.make_recessed_box(Color(0.04, 0.05, 0.068), Color(0.26, 0.32, 0.40)))
	sb_vbox.add_child(tip_panel)
	var tip_margin := MarginContainer.new()
	tip_margin.add_theme_constant_override("margin_left", 7)
	tip_margin.add_theme_constant_override("margin_right", 7)
	tip_margin.add_theme_constant_override("margin_top", 5)
	tip_margin.add_theme_constant_override("margin_bottom", 5)
	tip_panel.add_child(tip_margin)
	_tooltip_label = Label.new()
	_tooltip_label.text = "左/右击生产或取消 (Shift x5) · 左键下令，右键取消。\nCtrl+左键强火，X 散开，P 巡逻，F 跟随。"
	_tooltip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tooltip_label.add_theme_font_size_override("font_size", 11)
	_tooltip_label.add_theme_color_override("font_color", Color(0.78, 0.86, 0.94))
	tip_margin.add_child(_tooltip_label)

	# 2. Bottom-Left Selection & Tactical Command Console
	_selection_panel = PanelContainer.new()
	_selection_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_selection_panel.offset_left = 12.0
	_selection_panel.offset_bottom = -12.0
	_selection_panel.offset_top = -129.0
	_selection_panel.offset_right = 786.0
	_selection_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_selection_panel.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.075, 0.090, 0.118, 0.95), Color(0.32, 0.38, 0.48), 4))
	add_child(_selection_panel)

	var sel_margin := MarginContainer.new()
	sel_margin.add_theme_constant_override("margin_left", 12)
	sel_margin.add_theme_constant_override("margin_right", 10)
	sel_margin.add_theme_constant_override("margin_top", 8)
	sel_margin.add_theme_constant_override("margin_bottom", 8)
	_selection_panel.add_child(sel_margin)

	var sel_hbox := HBoxContainer.new()
	sel_hbox.add_theme_constant_override("separation", 12)
	sel_margin.add_child(sel_hbox)

	var sel_info_box := PanelContainer.new()
	sel_info_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sel_info_box.add_theme_stylebox_override("panel", UITheme.make_recessed_box(Color(0.04, 0.05, 0.068), Color(0.22, 0.28, 0.36)))
	sel_hbox.add_child(sel_info_box)

	var si_pad := MarginContainer.new()
	si_pad.add_theme_constant_override("margin_left", 8)
	si_pad.add_theme_constant_override("margin_right", 8)
	si_pad.add_theme_constant_override("margin_top", 5)
	si_pad.add_theme_constant_override("margin_bottom", 5)
	sel_info_box.add_child(si_pad)

	var sel_info_vbox := VBoxContainer.new()
	sel_info_vbox.add_theme_constant_override("separation", 3)
	si_pad.add_child(sel_info_vbox)

	_selection_title = Label.new()
	_selection_title.text = "待命中  |  [Ctrl+1~9]编队  [1~9]选队"
	_selection_title.add_theme_font_size_override("font_size", 14)
	_selection_title.add_theme_color_override("font_color", Color(0.98, 0.86, 0.34))
	sel_info_vbox.add_child(_selection_title)

	_selection_detail = Label.new()
	_selection_detail.text = "框选己方部队后左键下令攻击/移动；采矿车会自动往返矿脉与精炼厂。"
	_selection_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_selection_detail.add_theme_font_size_override("font_size", 12)
	_selection_detail.add_theme_color_override("font_color", Color(0.78, 0.85, 0.92))
	sel_info_vbox.add_child(_selection_detail)

	var cmd_grid := GridContainer.new()
	cmd_grid.columns = 5
	cmd_grid.add_theme_constant_override("h_separation", 4)
	cmd_grid.add_theme_constant_override("v_separation", 4)
	sel_hbox.add_child(cmd_grid)

	for action in [KEY_A, KEY_S, KEY_D, KEY_G, KEY_H, KEY_P, KEY_F, KEY_V, KEY_C, KEY_X, KEY_B, KEY_N]:
		var button := Button.new()
		command_buttons[action] = button
		button.custom_minimum_size = Vector2(68, 28)
		button.add_theme_font_size_override("font_size", 12)
		button.pressed.connect(func(): world_ref.command(action))
		cmd_grid.add_child(button)
	_cmd_deploy_btn = command_buttons[KEY_D]

	var btn_clear := Button.new()
	btn_clear.text = "取消"
	btn_clear.custom_minimum_size = Vector2(68, 30)
	btn_clear.pressed.connect(func() -> void:
		if world_ref != null:
			world_ref.set_cursor_mode(BattleWorld.CursorMode.NORMAL)
	)
	cmd_grid.add_child(btn_clear)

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

	# 3b. Campaign Mission Objective Panel
	_mission_panel = PanelContainer.new()
	_mission_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_mission_panel.offset_left = 14.0
	_mission_panel.offset_top = 54.0
	_mission_panel.offset_right = 480.0
	_mission_panel.offset_bottom = 86.0
	_mission_panel.visible = false
	_mission_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mission_panel.add_theme_stylebox_override("panel", UITheme.make_bevel_panel(Color(0.05, 0.08, 0.12, 0.90), Color(0.28, 0.62, 0.88), 3))
	add_child(_mission_panel)

	_mission_label = Label.new()
	_mission_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_mission_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_mission_label.add_theme_font_size_override("font_size", 13)
	_mission_label.add_theme_color_override("font_color", Color(0.65, 0.92, 1.0))
	_mission_panel.add_child(_mission_label)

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

	_next_btn = Button.new()
	_next_btn.text = "下一关"
	_next_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_next_btn.pressed.connect(func(): next_requested.emit(_next_config))
	end_btns.add_child(_next_btn)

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

func _switch_tab(tab_id: String) -> void:
	active_tab = tab_id
	for k: String in _tab_buttons:
		(_tab_buttons[k] as Button).button_pressed = (k == active_tab)
	AudioSynth.play("tab")
	_roster.clear()
	_refresh_hud()

func _rebuild_grid_slots() -> void:
	for ch in _grid_container.get_children():
		ch.queue_free()
	_item_slots.clear()
	if world_ref == null or world_ref.team_state.is_empty():
		return

	var catalog: Dictionary = GameData.BUILDINGS if active_tab in ["main", "defense"] else GameData.UNITS
	var ids := _roster.keys()
	ids.sort_custom(func(a, b): return catalog[a].cost < catalog[b].cost)
	for id in ids:
		var item_def := GameData.faction_item(catalog[id], _roster[id], world_ref.team_state[0].country)
		var slot := _create_item_slot(item_def, _roster[id])
		_grid_container.add_child(slot["btn"])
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
	tex_rect.texture = SpriteAtlas.get_icon(item_id, fac)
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
	radial_ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	radial_ov.draw.connect(func() -> void:
		_draw_cameo_overlay(radial_ov, slot_state)
	)
	btn.add_child(radial_ov)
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
	btn.mouse_entered.connect(func() -> void:
		var p_delta: int = int(item_def.get("power", 0))
		var p_str: String = ""
		if p_delta > 0:
			p_str = " | 电力+%d" % p_delta
		elif p_delta < 0:
			p_str = " | 耗电%d" % (-p_delta)
		_tooltip_label.text = "%s ($%d%s): %s" % [str(item_def["name"]), int(item_def["cost"]), p_str, str(item_def["desc"])]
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

	# Classic RA2 clockwise radial sweep mask over remaining angle
	var prog: float = clampf(float(st["progress"]), 0.0, 1.0)
	var shade_col := Color(0.90, 0.68, 0.12, 0.38) if bool(st["paused"]) else Color(0.05, 0.10, 0.18, 0.56)
	if prog <= 0.01:
		ov.draw_rect(Rect2(Vector2.ZERO, s), shade_col)
	elif prog < 0.99:
		var center := s * 0.5
		var rad: float = s.length() * 0.62
		var start_ang: float = -PI * 0.5 + prog * TAU
		var end_ang: float = PI * 1.5
		if end_ang - start_ang > 0.05:
			var pts := PackedVector2Array()
			pts.append(center)
			var steps: int = maxi(3, int(ceil((end_ang - start_ang) / 0.28)))
			for i in range(steps + 1):
				var a: float = lerpf(start_ang, end_ang, float(i) / float(steps))
				pts.append(center + Vector2.from_angle(a) * rad)
			ov.draw_polygon(pts, PackedColorArray([shade_col]))
	ov.draw_rect(Rect2(1, 1, s.x - 2, s.y - 2), Color(0.35, 0.80, 1.0, 0.75), false, 1.5)

func _on_slot_left_click(item_id: String, shift_held: bool) -> void:
	if world_ref == null:
		return
	var track: String = world_ref.get_track_for_item(item_id)
	if track == "building" and world_ref.get_ready_building(GameData.Team.PLAYER) == item_id:
		world_ref.set_cursor_mode(BattleWorld.CursorMode.PLACE_BUILDING, item_id)
		AudioSynth.play("click")
		return
	var repeat: int = 5 if (shift_held and track != "building") else 1
	var queued_any: bool = false
	for _i in range(repeat):
		if world_ref.enqueue_item(GameData.Team.PLAYER, item_id):
			queued_any = true
	if not queued_any:
		AudioSynth.play("alert")
	_refresh_hud()

func _on_slot_right_click(item_id: String, shift_held: bool = false) -> void:
	if world_ref == null:
		return
	var repeat: int = 5 if (shift_held and world_ref.get_track_for_item(item_id) != "building") else 1
	for _i in range(repeat):
		world_ref.toggle_pause_or_cancel(GameData.Team.PLAYER, item_id)
	_refresh_hud()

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
	_game_speed = spd
	Engine.time_scale = spd
	if _speed_btn != null:
		_speed_btn.text = ("%.1fx" % spd) if not is_equal_approx(spd, 1.0) else "1x"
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
	_end_title.text = "战役胜利 · VICTORY!" if victory else "指挥官阵亡 · DEFEAT"
	_end_title.add_theme_color_override("font_color", Color(0.35, 0.96, 0.45) if victory else Color(0.96, 0.25, 0.25))
	_end_stats.text = (
		"交战时长: %02d:%02d   |   指挥评分: %d\n\n" % [mins, rem_s, score] +
		"建造建筑: %d   |   摧毁敌军建筑: %d\n" % [int(ps.get("buildings_built", 0)), int(ps.get("buildings_destroyed", 0))] +
		"训练单位: %d   |   歼敌数量: %d   |   战损: %d\n" % [int(ps.get("units_built", 0)), int(ps.get("units_killed", 0)), int(ps.get("units_lost", 0))] +
		"累计采集资金: $%d   |   敌方产出: $%d" % [int(ps.get("credits_earned", 0)), int(es.get("credits_earned", 0))]
	)
	_next_btn.visible = false
	if victory and world_ref.campaign_ctrl.active:
		var id := world_ref.campaign_ctrl.mission_id
		if id == "tutorial":
			_end_title.text = "新手训练完成"
		else:
			var diff := world_ref.ai_commander.difficulty
			Profile.record(id, diff, secs)
			for i in range(GameData.CAMPAIGNS.size() - 1):
				if GameData.CAMPAIGNS[i].id == id:
					_next_config = Profile.campaign_config(GameData.CAMPAIGNS[i + 1].id, diff)
					_next_btn.visible = true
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

	var sw := world_ref.get_superweapon_info(t)
	if not bool(sw["exists"]):
		_sw_btn.text = "超武: 未建"
		_sw_btn.disabled = true
	elif bool(sw["ready"]):
		_sw_btn.text = "发射" + str(sw["name"]) + "!"
		_sw_btn.disabled = false
	else:
		var rem: int = int(ceil(float(sw["timer"])))
		_sw_btn.text = "%s %02d:%02d" % [str(sw["name"]).substr(0, 2), rem / 60, rem % 60]
		_sw_btn.disabled = true

	var sup := world_ref.get_support_info(t)
	if not bool(sup["exists"]):
		_support_btn.text = "支援: 未建"
		_support_btn.disabled = true
	elif bool(sup["ready"]):
		_support_btn.text = str(sup["name"]) + "!"
		_support_btn.disabled = false
	else:
		var srem: int = int(ceil(float(sup["timer"])))
		_support_btn.text = "%s %02d:%02d" % [str(sup["name"]).substr(0, 2), srem / 60, srem % 60]
		_support_btn.disabled = true

	_mission_panel.visible = true
	_mission_label.text = world_ref.campaign_ctrl.get_objective_text() if world_ref.campaign_ctrl.active else world_ref.team_state[0].country

	_pow_prod = world_ref.get_power_produced(t)
	_pow_cons = world_ref.get_power_consumed(t)
	_power_label.text = "%d\n/%d" % [_pow_prod, _pow_cons]
	var p_col := Color(0.25, 0.92, 0.35) if _pow_prod >= _pow_cons + 20 else (Color(0.98, 0.78, 0.16) if _pow_prod >= _pow_cons else Color(0.96, 0.24, 0.20))
	_power_label.add_theme_color_override("font_color", p_col)
	_power_led.queue_redraw()

	var roster := world_ref.production_roster(t, active_tab)
	if roster != _roster:
		_roster = roster
		_rebuild_grid_slots()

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
			badge.text = "暂停" if bool(active_entry["paused"]) else ("x" + str(q_cnt) if q_cnt > 1 else "%d%%" % int(frac * 100.0))
		else:
			slot["ready"] = false
			slot["active"] = false
			slot["progress"] = 0.0
			badge.text = ("x" + str(q_cnt)) if q_cnt > 0 else ""
		ov.queue_redraw()

	_refresh_selection_panel()

func _refresh_selection_panel() -> void:
	var sel: Array[EntityBase] = []
	for e in world_ref.selected_entities:
		if is_instance_valid(e) and e.is_alive:
			sel.append(e)
	if sel.is_empty():
		_selection_title.text = "待命中  |  [Ctrl+1~9]编队  [1~9]选队"
		_selection_detail.text = "左键拖拽框选单位，左键移动、攻击或采矿，右键取消。选中生产建筑后左键设集结点。"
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
		_selection_title.text = "[%s] %s%s   HP: %d / %d" % [team_tag, e.display_name, vet_tag, int(ceil(e.hp)), int(e.max_hp)]
		if e.is_unit():
			var u := e as Unit
			if u.parasite_team >= 0:
				_selection_detail.text = "⚠ 遭到恐怖机器人寄生! 请派搭载工程师的多功能步兵车或前往维修中心清除! | " + str(u.def_data.get("desc", ""))
			elif u.is_repair_vehicle():
				_selection_detail.text = "工程维修模式 · 自动修复附近载具，部署键卸客"
			elif u.entity_id == "ifv" and not u.passengers.is_empty():
				var rider_name: String = str(GameData.UNITS[u.passengers[0].id].get("name", u.passengers[0].id))
				_selection_detail.text = "乘员模式: %s  |  按部署键卸客" % rider_name
			elif u.entity_id == "wing":
				_selection_detail.text = "%s · 续航 %d 秒 · 部署键返航" % ["停机补给" if u.landed else ("返航" if u.returning else "飞行中"), u.fuel]
			elif u.can_harvest:
				_selection_detail.text = "载矿量: $%d / $%d  |  左键矿区采矿或精炼厂卸矿" % [u.cargo, u.harvest_capacity]
			elif u.entity_id == "gi":
				_selection_detail.text = "状态: %s  |  按部署键部署/收起沙袋阵地" % ("沙袋部署中 (+射程+护甲)" if u.deployed else "机动行军")
			elif u.entity_id == "mcv":
				_selection_detail.text = "按部署键在平坦空地展开为建造厂"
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
			_cmd_deploy_btn.disabled = not (u.team == GameData.Team.PLAYER and (u.can_deploy or u.entity_id == "wing" or (u.capacity > 0 and not u.passengers.is_empty())))
		else:
			var b := e as Building
			var extra: String = "  (主要集结建筑)" if b.is_primary else ""
			_selection_detail.text = str(b.def_data.get("desc", "")) + extra
			_cmd_deploy_btn.disabled = b.team != 0 or (b.entity_id != "con_yard" and b.passengers.is_empty())
			if b.entity_id == "con_yard": _selection_detail.text += "  ·  部署键收起基地"
			elif b.capacity > 0 and not b.passengers.is_empty(): _selection_detail.text += "  ·  部署键卸载驻军"
		if e.capacity > 0: _selection_title.text += "   搭载 %d/%d" % [e.passengers.size(), e.capacity]
	else:
		var counts: Dictionary = {}
		var has_deployable: bool = false
		for e in sel:
			counts[e.display_name] = int(counts.get(e.display_name, 0)) + 1
			if e.is_unit():
				var su := e as Unit
				if su.can_deploy or su.entity_id == "wing" or (su.capacity > 0 and not su.passengers.is_empty()):
					has_deployable = true
		var parts: Array[String] = []
		for k: String in counts:
			parts.append("%s x%d" % [k, int(counts[k])])
		_selection_title.text = "已选中 %d 个单位 · %s" % [sel.size(), BattleWorld.FORMATIONS[world_ref.formation]]
		_selection_detail.text = "  |  ".join(parts)
		_cmd_deploy_btn.disabled = not has_deployable
