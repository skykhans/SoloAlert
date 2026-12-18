class_name BattleHUD
extends Control
## Sidebar with radar, production, power and selected unit commands.

const BuildSidebar := preload("res://scripts/ui/hud/build_sidebar.gd")
const MatchOverlays := preload("res://scripts/ui/hud/match_overlays.gd")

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
	_pow_prod = -1
	_pow_cons = -1
	_switch_tab("main", true)

func _process(delta: float) -> void:
	if not visible:
		return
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
	sidebar.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.FRAME))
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
	top_box.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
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
	radar_frame.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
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
	p_frame.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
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
	scroll_bg.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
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
	info.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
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

	# 3-5. Alert Banner, End-Game Modal & Tactical Pause Modal
	MatchOverlays.build_all(self)

func _draw_power_led() -> void:
	BuildSidebar.draw_power_led(self)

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
	BuildSidebar.rebuild_grid_slots(self, roster)

func _create_item_slot(item_def: Dictionary, fac: String) -> Dictionary:
	return BuildSidebar.create_item_slot(self, item_def, fac)

func _draw_cameo_overlay(ov: Control, st: Dictionary) -> void:
	BuildSidebar.draw_cameo_overlay(ov, st)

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
	_alert_label.add_theme_color_override("font_color", color.lightened(0.22))
	_alert_panel.visible = true
	_alert_timer = 4.2

func _on_match_finished(victory: bool, summary: Dictionary) -> void:
	MatchOverlays.show_match_finished(self, victory, summary)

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

	var new_prod: int = world_ref.get_power_produced(t)
	var new_cons: int = world_ref.get_power_consumed(t)
	if new_prod != _pow_prod or new_cons != _pow_cons:
		_pow_prod = new_prod
		_pow_cons = new_cons
		_power_label.text = "%d\n/%d" % [_pow_prod, _pow_cons]
		var p_col := Color(0.25, 0.92, 0.35) if _pow_prod >= _pow_cons + 20 else (Color(0.98, 0.78, 0.16) if _pow_prod >= _pow_cons else Color(0.96, 0.24, 0.20))
		_power_label.add_theme_color_override("font_color", p_col)
		_power_led.queue_redraw()

	BuildSidebar.refresh_slots(self)
	_refresh_selection_panel()

func _refresh_selection_panel() -> void:
	SelectionInspector.refresh(world_ref, _selection_title, _selection_detail, _cmd_deploy_btn)
