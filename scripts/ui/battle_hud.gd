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
var _sidebar: PanelContainer
var _header: PanelContainer
var _radar_frame: PanelContainer
var _support_row: HBoxContainer
var _crest_rect: TextureRect
var _credits_label: Label
var _timer_label: Label
var _mute_btn: Button
var _minimap: MinimapView
var _repair_btn: Button
var _sell_btn: Button
var _power_buttons := {}
var _power_meter: Control
var _tab_buttons: Dictionary = {}
var _tooltip_label: Label

# Cached output and demand
var _pow_prod: int = 30
var _pow_cons: int = 0

# Selection and orders
var _selection_panel: PanelContainer
var _selection_title: Label
var _selection_detail: Label
var _cmd_deploy_btn: Button

# Top status alert
var _alert_label: Label
var _alert_timer: float = 0.0
var _country_label: Label

# End-game & Pause modals
var _end_overlay: ColorRect
var _end_title: Label
var _end_stats: Array[Label] = []
var _pause_overlay: ColorRect
var _pause_speed_btns: Dictionary = {}
var _pause_edge_btn: Button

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
		_tab_buttons[tab].text = Profile.COMMANDS[action] + " " + Profile.key_name(action).replace("Space", "空格")
		_tab_buttons[tab].add_theme_font_size_override("font_size", 13 if _tab_buttons[tab].text.length() > 4 else 16)
	_repair_btn.text = "维修  %s" % Profile.key_name(KEY_K)
	_sell_btn.text = "出售  %s" % Profile.key_name(KEY_L)
	_cmd_deploy_btn.text = "部署  %s" % Profile.key_name(KEY_D)
	w.camera.edge_scroll_enabled = _pause_edge_btn.button_pressed
	_minimap.set_world(w)
	_alert_timer = 0.0
	_alert_label.visible = false
	_end_overlay.visible = false
	_set_paused(false)
	_set_game_speed(Engine.time_scale)
	var fac: String = world_ref.get_team_faction(GameData.Team.PLAYER)
	AudioSynth.start_battle_bgm(fac)
	_crest_rect.texture = SpriteAtlas.get_faction_crest(fac)
	BuildSidebar.apply_livery(self, fac)
	_pow_prod = -1
	_pow_cons = -1
	_switch_tab("main", true)

func _process(delta: float) -> void:
	if not visible:
		return
	if _alert_timer > 0.0:
		_alert_timer -= delta
		if _alert_timer <= 0.0:
			_alert_label.visible = false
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
	_sidebar = PanelContainer.new()
	_sidebar.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	_sidebar.offset_left = -RTSCamera.SIDEBAR_WIDTH
	_sidebar.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_sidebar)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 0)
	_sidebar.add_child(stack)
	_header = PanelContainer.new()
	stack.add_child(_header)
	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 5)
	_header.add_child(top_row)
	_crest_rect = TextureRect.new()
	_crest_rect.custom_minimum_size = Vector2(44, 44)
	_crest_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_crest_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	top_row.add_child(_crest_rect)
	var gap := Control.new()
	gap.custom_minimum_size.x = 3
	top_row.add_child(gap)
	_credits_label = Label.new()
	_credits_label.clip_text = true
	_credits_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_credits_label.add_theme_font_size_override("font_size", 20)
	_credits_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.24))
	top_row.add_child(_credits_label)

	_timer_label = Label.new()
	_timer_label.text = "00:00"
	_timer_label.add_theme_font_size_override("font_size", 13)
	_timer_label.add_theme_color_override("font_color", Color(0.68, 0.78, 0.88))
	top_row.add_child(_timer_label)

	_mute_btn = Button.new()
	_mute_btn.text = "静" if AudioSynth.muted else "声"
	_mute_btn.custom_minimum_size = Vector2(28, 24)
	_mute_btn.add_theme_font_size_override("font_size", 13)
	_mute_btn.pressed.connect(func() -> void:
		AudioSynth.set_muted(not AudioSynth.muted)
		Profile.put("mute", AudioSynth.muted)
		_mute_btn.text = "静" if AudioSynth.muted else "声"
	)
	top_row.add_child(_mute_btn)

	var menu_btn := Button.new()
	menu_btn.text = "暂停"
	menu_btn.custom_minimum_size = Vector2(40, 24)
	menu_btn.add_theme_font_size_override("font_size", 13)
	menu_btn.pressed.connect(func() -> void:
		_set_paused(not _pause_overlay.visible)
		AudioSynth.play("click")
	)
	top_row.add_child(menu_btn)

	_radar_frame = PanelContainer.new()
	stack.add_child(_radar_frame)
	_minimap = MinimapView.new()
	_radar_frame.add_child(_minimap)
	var inset := MarginContainer.new()
	inset.size_flags_vertical = Control.SIZE_EXPAND_FILL
	inset.add_theme_constant_override("margin_left", 14)
	inset.add_theme_constant_override("margin_right", 14)
	inset.add_theme_constant_override("margin_bottom", 8)
	stack.add_child(inset)
	var sb_vbox := VBoxContainer.new()
	sb_vbox.add_theme_constant_override("separation", 4)
	inset.add_child(sb_vbox)

	# Repair and sell
	var tools_row := HBoxContainer.new()
	tools_row.add_theme_constant_override("separation", 4)
	sb_vbox.add_child(tools_row)

	_country_label = Label.new()
	_country_label.custom_minimum_size.x = 62
	_country_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_country_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_country_label.add_theme_font_size_override("font_size", 16)
	_country_label.add_theme_font_override("font", UITheme.get_bold_font())
	_country_label.add_theme_stylebox_override("normal", UITheme.instrument(Rect2(151, 73, 62, 26), 4))
	tools_row.add_child(_country_label)
	for action in [KEY_K, KEY_L]:
		var tool := Button.new()
		tool.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tool.custom_minimum_size.y = 36
		tool.add_theme_font_size_override("font_size", 16)
		tool.toggle_mode = true
		tool.pressed.connect(func():
			world_ref.command(action)
			AudioSynth.play("click")
		)
		tools_row.add_child(tool)
		if action == KEY_K: _repair_btn = tool
		else: _sell_btn = tool

	_power_meter = Control.new()
	_power_meter.custom_minimum_size.y = 28
	_power_meter.draw.connect(BuildSidebar.draw_power_meter.bind(self))
	_power_meter.tooltip_text = "用电 / 发电  ·  指针标示用电，亮格标示发电"
	sb_vbox.add_child(_power_meter)

	# 4 Classic Production Tabs
	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 3)
	sb_vbox.add_child(tab_row)
	for t_id in ["main", "defense", "infantry", "vehicle"]:
		var tb := Button.new()
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tb.custom_minimum_size = Vector2(0, 36)
		tb.toggle_mode = true
		tb.button_pressed = (t_id == active_tab)
		tb.pressed.connect(func() -> void:
			_switch_tab(t_id)
		)
		tab_row.add_child(tb)
		_tab_buttons[t_id] = tb

	var production := PanelContainer.new()
	production.size_flags_vertical = Control.SIZE_EXPAND_FILL
	production.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
	sb_vbox.add_child(production)
	for tab in _tab_buttons:
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.visible = tab == active_tab
		production.add_child(scroll)
		var grid := GridContainer.new()
		grid.columns = 2
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_theme_constant_override("h_separation", 5)
		grid.add_theme_constant_override("v_separation", 4)
		scroll.add_child(grid)
		var slots: Array[Dictionary] = []
		_pages[tab] = {"scroll": scroll, "grid": grid, "slots": slots, "roster": null}

	# Superweapon + Tactical Support Row
	_support_row = HBoxContainer.new()
	_support_row.custom_minimum_size.y = 42
	_support_row.add_theme_constant_override("separation", 4)
	sb_vbox.add_child(_support_row)

	for id in GameData.POWER_COOLDOWNS:
		var button := Button.new()
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 26)
		button.add_theme_font_size_override("font_size", 13)
		button.visible = false
		button.pressed.connect(func() -> void: world_ref.select_power(id))
		_support_row.add_child(button)
		_power_buttons[id] = button

	# Let the container shrink each readout to its text and keep it inside the battlefield.
	var readouts := MarginContainer.new()
	readouts.set_anchors_preset(Control.PRESET_FULL_RECT)
	readouts.offset_left = 14
	readouts.offset_right = -RTSCamera.SIDEBAR_WIDTH - 14
	readouts.offset_top = 12
	readouts.offset_bottom = -14
	readouts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(readouts)
	_alert_label = Label.new()
	_alert_label.custom_maximum_size.x = 720
	_alert_label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_alert_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_alert_label.add_theme_font_override("font", UITheme.get_bold_font())
	_alert_label.add_theme_stylebox_override("normal", UITheme.plate(UITheme.Plate.READOUT))
	readouts.add_child(_alert_label)
	_alert_label.hide()
	_selection_panel = PanelContainer.new()
	_selection_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_selection_panel.size_flags_vertical = Control.SIZE_SHRINK_END
	_selection_panel.custom_maximum_size.x = 478
	_selection_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_selection_panel.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.READOUT))
	readouts.add_child(_selection_panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_selection_panel.add_child(row)
	var info := VBoxContainer.new()
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(info)
	_selection_title = Label.new()
	_selection_title.add_theme_font_override("font", UITheme.get_bold_font())
	_selection_title.add_theme_color_override("font_color", Color("ffda86"))
	info.add_child(_selection_title)
	_selection_detail = Label.new()
	info.add_child(_selection_detail)
	_cmd_deploy_btn = Button.new()
	_cmd_deploy_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_cmd_deploy_btn.custom_minimum_size = Vector2(82, 36)
	_cmd_deploy_btn.pressed.connect(func(): world_ref.command(KEY_D))
	row.add_child(_cmd_deploy_btn)
	_tooltip_label = Label.new()
	_tooltip_label.size_flags_horizontal = Control.SIZE_SHRINK_END
	_tooltip_label.size_flags_vertical = Control.SIZE_SHRINK_END
	_tooltip_label.custom_maximum_size.x = 310
	_tooltip_label.add_theme_stylebox_override("normal", UITheme.plate(UITheme.Plate.READOUT))
	readouts.add_child(_tooltip_label)
	for label in [_alert_label, _selection_title, _selection_detail, _tooltip_label]:
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_font_size_override("font_size", 14)
	_selection_panel.hide()
	_tooltip_label.hide()

	# End-game and pause dialogs
	MatchOverlays.build_all(self)

func _switch_tab(tab_id: String, reset := false) -> void:
	if reset:
		for page in _pages.values():
			page.scroll.scroll_vertical = 0
			page.roster = null
	elif active_tab != tab_id:
		AudioSynth.play("tab")
	_tooltip_label.hide()
	active_tab = tab_id
	for tab in _tab_buttons:
		_tab_buttons[tab].button_pressed = tab == active_tab
		_pages[tab].scroll.visible = tab == active_tab
	_refresh_hud()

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
	_alert_label.visible = true
	_alert_timer = 4.2

func _on_match_finished(victory: bool, summary: Dictionary) -> void:
	MatchOverlays.show_match_finished(self, victory, summary)

func _refresh_hud() -> void:
	if world_ref == null or world_ref.team_state.is_empty():
		return
	var t: int = GameData.Team.PLAYER
	_credits_label.text = "$ %d" % world_ref.get_credits(t)
	var secs := maxi(0, BattleWorld.MATCH_LIMIT - int(world_ref.elapsed_time))
	_timer_label.text = "%02d:%02d" % [secs / 60, secs % 60]

	_repair_btn.button_pressed = (world_ref.cursor_mode == BattleWorld.CursorMode.REPAIR)
	_sell_btn.button_pressed = (world_ref.cursor_mode == BattleWorld.CursorMode.SELL)

	var timers: Dictionary = world_ref.team_state[t].power_timers
	_support_row.visible = not timers.is_empty()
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
		_power_meter.queue_redraw()

	BuildSidebar.refresh_slots(self)
	_refresh_selection_panel()

func _refresh_selection_panel() -> void:
	_selection_panel.visible = SelectionInspector.refresh(world_ref, _selection_title, _selection_detail, _cmd_deploy_btn)
	_cmd_deploy_btn.visible = not _cmd_deploy_btn.disabled
