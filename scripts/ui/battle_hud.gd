class_name BattleHUD
extends Control
## Sidebar with radar, production, power and selected unit commands.

const BuildSidebar := preload("res://scripts/ui/hud/build_sidebar.gd")
const MatchOverlays := preload("res://scripts/ui/hud/match_overlays.gd")
const VEHICLE_GROUPS := {"vehicle": "BUILD_GROUP_LAND", "naval": "BUILD_GROUP_NAVAL", "air": "BUILD_GROUP_AIR"}

signal return_to_lobby_requested
signal restart_match_requested

var world_ref: BattleWorld = null
var active_tab: String = "main"
var _pages := {}

# Sidebar widgets
@onready var _sidebar: PanelContainer = %Sidebar
@onready var _header: PanelContainer = %Header
@onready var _radar_frame: PanelContainer = %Radar
@onready var _support_row: HBoxContainer = %Support
var _crest_rect: TextureRect
var _credits_label: Label
var _timer_label: Label
var _mute_btn: Button
var _minimap: MinimapView
var _repair_btn: Button
var _sell_btn: Button
var _power_buttons := {}
@onready var _power_meter: Control = %Meter
var _tab_buttons: Dictionary = {}
@onready var _vehicle_groups: HBoxContainer = %VehicleGroups
var _vehicle_buttons := {}
var _vehicle_track := "vehicle"
var _tooltip_label: Label

# Cached output and demand
var _pow_prod: int = 30
var _pow_cons: int = 0

# Selection and orders
var _groups := {}
var _stances := {}
var _selection_panel: PanelContainer
var _selection_portrait: Button
var _types := GridContainer.new()
var _type_counts := {}
var _assignment := Label.new()
var _portrait_overlay: ColorRect
var _selection_title: Label
var _selection_detail: Label
var _cmd_deploy_btn: Button

# Top status alert
var _alert_label: Label
var _eliminations := VBoxContainer.new()
var _log_toggle := Button.new()
var _log_list := ItemList.new()
var _threats := Label.new()
var _alert_timer: float = 0.0
var _country_label: Label

# End-game & Pause modals
var _end_overlay := preload("res://scripts/ui/hud/match_results.gd").new()
var _pause_overlay: ColorRect
var _pause_speed_btns: Dictionary = {}
var _pause_edge_btn: Button

var _item_slots: Array[Dictionary]:
	get: return _pages[active_tab].slots
var _refresh_accum: float = 0.0
var _ambient_timer := 0.0

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_ui()
	_disable_button_focus(self)

func _disable_button_focus(root: Node) -> void:
	for ch in root.get_children():
		if ch is Button:
			(ch as Button).focus_mode = Control.FOCUS_NONE
			UITheme.setup_button(ch)
		_disable_button_focus(ch)

func bind_world(w: BattleWorld) -> void:
	if _portrait_overlay: _close_portrait()
	world_ref = w
	AudioSynth.set_command_voice(w.get_team_faction(0))
	_ambient_timer = 0.0
	if not world_ref.hud_dirty.is_connected(_on_hud_dirty):
		world_ref.hud_dirty.connect(_on_hud_dirty)
		world_ref.production_finished.connect(_on_production_finished)
	if not world_ref.status_message.is_connected(_on_status_message):
		world_ref.status_message.connect(_on_status_message)
		world_ref.event_log_changed.connect(_refresh_log)
	_log_toggle.button_pressed = false
	_refresh_log()
	if not world_ref.match_finished.is_connected(_on_match_finished):
		world_ref.match_finished.connect(_on_match_finished)
		world_ref.commander_eliminated.connect(_on_commander_eliminated)
		world_ref.last_sale_requested.connect(_confirm_last_sale)
	_eliminations.anchor_right = 1.0
	_eliminations.offset_right = -RTSCamera.SIDEBAR_WIDTH
	for tab in _tab_buttons:
		var action: int = {"main":KEY_Q,"defense":KEY_W,"infantry":KEY_E,"vehicle":KEY_R}[tab]
		_tab_buttons[tab].text = tr(Profile.COMMANDS[action]) + " " + Profile.key_name(action).replace("Space", tr("HUD_SPACE"))
		_tab_buttons[tab].add_theme_font_size_override("font_size", 13 if _tab_buttons[tab].text.length() > 4 else 16)
	_repair_btn.text = tr("HUD_REPAIR") % Profile.key_name(KEY_K)
	_sell_btn.text = tr("HUD_SELL") % Profile.key_name(KEY_L)
	_cmd_deploy_btn.text = tr("HUD_DEPLOY") % Profile.key_name(KEY_D)
	w.camera.edge_scroll_enabled = _pause_edge_btn.button_pressed
	_minimap.set_world(w)
	_alert_timer = 0.0
	_alert_label.visible = false
	_end_overlay.visible = false
	_set_paused(false)
	_set_game_speed(Engine.time_scale)
	var fac: String = world_ref.get_team_faction(GameData.Team.PLAYER)
	_crest_rect.texture = SpriteAtlas.get_faction_crest(fac)
	BuildSidebar.apply_livery(self, fac)
	_pow_prod = -1
	_pow_cons = -1
	_switch_tab("main", true)

func _process(delta: float) -> void:
	if not visible:
		return
	_ambient_timer -= delta / Engine.time_scale
	if _ambient_timer <= 0 and world_ref != null:
		_ambient_timer = 0.6
		AudioSynth.update_ambience(world_ref)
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
			if kc == KEY_ESCAPE and _portrait_overlay:
				_close_portrait()
				get_viewport().set_input_as_handled()
			elif kc == KEY_ESCAPE and _pause_overlay.visible:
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
	_build_header(%TopRow)
	_minimap = MinimapView.new()
	_radar_frame.add_child(_minimap)
	_build_tools(%Tools)
	_build_production(%Tabs, %Production)
	_build_support()
	_build_readouts(%Readouts)
	add_child(_end_overlay)
	_eliminations.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_eliminations.offset_top = 68
	_eliminations.add_theme_constant_override("separation", 6)
	add_child(_eliminations)
	MatchOverlays.build_pause_overlay(self)

func _build_header(top_row: HBoxContainer) -> void:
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
	_timer_label.tooltip_text = tr("HUD_TIME_LIMIT")
	_timer_label.add_theme_font_size_override("font_size", 13)
	_timer_label.add_theme_color_override("font_color", Color(0.68, 0.78, 0.88))
	top_row.add_child(_timer_label)

	_mute_btn = BuildSidebar.header_button(top_row, BuildSidebar.draw_speaker)
	_mute_btn.tooltip_text = tr("HUD_UNMUTE") if AudioSynth.muted else tr("HUD_MUTE")
	_mute_btn.pressed.connect(func() -> void:
		AudioSynth.set_muted(not AudioSynth.muted)
		Profile.put("mute", AudioSynth.muted)
		_mute_btn.tooltip_text = tr("HUD_UNMUTE") if AudioSynth.muted else tr("HUD_MUTE")
		_mute_btn.queue_redraw()
	)

	var menu_btn := BuildSidebar.header_button(top_row, BuildSidebar.draw_pause)
	menu_btn.tooltip_text = tr("HUD_PAUSE")
	menu_btn.pressed.connect(func() -> void:
		_set_paused(not _pause_overlay.visible)
		AudioSynth.play("click")
	)

func _build_tools(tools_row: HBoxContainer) -> void:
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

	_power_meter.draw.connect(BuildSidebar.draw_power_meter.bind(self))
	_power_meter.tooltip_text = tr("HUD_POWER_HINT")

func _build_production(tab_row: HBoxContainer, production: PanelContainer) -> void:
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

	for track in VEHICLE_GROUPS:
		var button := Button.new()
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size.y = 30
		button.add_theme_font_size_override("font_size", 15)
		button.toggle_mode = true
		button.pressed.connect(func() -> void:
			if _vehicle_track != track:
				AudioSynth.play("tab")
				_vehicle_track = track
				_pages.vehicle.scroll.scroll_vertical = 0
				UITheme.reveal_panel(_pages.vehicle.grid)
			_refresh_hud()
		)
		_vehicle_groups.add_child(button)
		_vehicle_buttons[track] = button

	production.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.WELL))
	for tab in _tab_buttons:
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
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

func _build_support() -> void:
	for id in GameData.POWER_COOLDOWNS:
		var button := Button.new()
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 26)
		button.add_theme_font_size_override("font_size", 13)
		button.visible = false
		button.pressed.connect(func() -> void: world_ref.select_power(id))
		_support_row.add_child(button)
		_power_buttons[id] = button

func _build_readouts(readouts: MarginContainer) -> void:
	var reports := VBoxContainer.new()
	reports.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	reports.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	reports.mouse_filter = Control.MOUSE_FILTER_IGNORE
	readouts.add_child(reports)
	_log_toggle.toggle_mode = true
	_log_toggle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_log_toggle.custom_minimum_size.x = 92
	_log_toggle.tooltip_text = tr("LOG_HINT")
	_log_toggle.toggled.connect(func(open: bool):
		_log_list.visible = open
		if open: _refresh_log()
	)
	reports.add_child(_log_toggle)
	_log_list.custom_minimum_size = Vector2(300, 212)
	_log_list.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_log_list.focus_mode = Control.FOCUS_NONE
	_log_list.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.READOUT))
	_log_list.add_theme_font_size_override("font_size", 14)
	_log_list.add_theme_constant_override("v_separation", 7)
	_log_list.item_clicked.connect(func(index: int, _at: Vector2, button: int):
		if button != MOUSE_BUTTON_LEFT: return
		var point: Vector2 = world_ref.battle_log[index].pos
		world_ref.camera.jump_to(point)
		world_ref.fx.spawn_move_marker(point, false)
	)
	_log_list.hide()
	reports.add_child(_log_list)
	var banner := MarginContainer.new()
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.add_theme_constant_override("margin_left", 100)
	readouts.add_child(banner)
	_alert_label = Label.new()
	_alert_label.custom_maximum_size.x = 720
	_alert_label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_alert_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_alert_label.add_theme_font_override("font", UITheme.get_bold_font())
	_alert_label.add_theme_stylebox_override("normal", UITheme.plate(UITheme.Plate.READOUT))
	banner.add_child(_alert_label)
	_threats.size_flags_horizontal = Control.SIZE_SHRINK_END
	_threats.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_threats.add_theme_stylebox_override("normal", UITheme.plate(UITheme.Plate.READOUT))
	_threats.add_theme_color_override("font_color", Color("ffab82"))
	_threats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	readouts.add_child(_threats)
	_alert_label.hide()
	_selection_panel = PanelContainer.new()
	_selection_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_selection_panel.size_flags_vertical = Control.SIZE_SHRINK_END
	_selection_panel.custom_maximum_size.x = 478
	_selection_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_selection_panel.add_theme_stylebox_override("panel", UITheme.plate(UITheme.Plate.READOUT))
	var bottom := VBoxContainer.new()
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bottom.size_flags_vertical = Control.SIZE_SHRINK_END
	readouts.add_child(bottom)
	_types.columns = 8
	_types.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(_types)
	bottom.add_child(_selection_panel)
	var controls := HBoxContainer.new()
	controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(controls)
	for key in [KEY_S, KEY_G, KEY_Z, KEY_J, KEY_U]:
		var button := Button.new()
		button.add_theme_font_size_override("font_size", 14)
		button.pressed.connect(func(): world_ref.command(key))
		button.toggle_mode = key != KEY_U
		button.hide()
		controls.add_child(button)
		_stances[key] = button
	var groups := HBoxContainer.new()
	groups.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(groups)
	for i in 10:
		var number := (i + 1) % 10
		var button := Button.new()
		button.custom_minimum_size = Vector2(68, 36)
		button.add_theme_font_size_override("font_size", 14)
		button.pressed.connect(func(): world_ref.commands.select_control_group(number, Input.is_key_pressed(KEY_SHIFT)))
		var bar := ColorRect.new()
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		bar.offset_top = -4
		bar.offset_bottom = -1
		button.add_child(bar)
		button.hide()
		groups.add_child(button)
		_groups[number] = [button, bar]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_selection_panel.add_child(row)
	_selection_portrait = Button.new()
	_selection_portrait.custom_minimum_size = Vector2(88, 52)
	_selection_portrait.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_selection_portrait.expand_icon = true
	_selection_portrait.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_selection_portrait.tooltip_text = tr("SELECTION_INSPECT")
	_selection_portrait.pressed.connect(func():
		var unit := world_ref.selected_entities[0]
		show_portrait(unit.def_data, SpriteAtlas.portrait_key(unit.entity_id, unit.faction), unit.faction)
	)
	row.add_child(_selection_portrait)
	var info := VBoxContainer.new()
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.custom_maximum_size.x = 340
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(info)
	_selection_title = Label.new()
	_selection_title.add_theme_font_override("font", UITheme.get_bold_font())
	_selection_title.add_theme_color_override("font_color", Color("ffda86"))
	info.add_child(_selection_title)
	_selection_detail = Label.new()
	info.add_child(_selection_detail)
	_assignment.add_theme_color_override("font_color", Color("99dbc9"))
	info.add_child(_assignment)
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
	for label in [_alert_label, _selection_title, _selection_detail, _assignment, _tooltip_label]:
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_font_size_override("font_size", 14)
	_selection_panel.hide()
	_tooltip_label.hide()

func _switch_tab(tab_id: String, reset := false) -> void:
	if not reset and _tab_buttons[tab_id].disabled: return
	if reset:
		_vehicle_track = "vehicle"
		for page in _pages.values():
			page.scroll.scroll_vertical = 0
			page.roster = null
	elif active_tab != tab_id:
		AudioSynth.play("tab")
		UITheme.reveal_panel(_pages[tab_id].grid)
	_tooltip_label.hide()
	active_tab = tab_id
	_refresh_hud()

func _rebuild_grid_slots(roster: Dictionary) -> void:
	BuildSidebar.rebuild_grid_slots(self, roster)

func _create_item_slot(item_def: Dictionary, fac: String) -> Dictionary:
	return BuildSidebar.create_item_slot(self, item_def, fac)

func _on_slot_left_click(item_id: String, shift_held: bool) -> void:
	if world_ref == null:
		return
	var track := world_ref.get_track_for_item(item_id)
	if not shift_held and world_ref.get_ready_building(0, track) == item_id:
		world_ref.placement_track = track
		world_ref.set_cursor_mode(BattleWorld.CursorMode.PLACE_BUILDING)
		var action := tr("HUD_WALL_DRAG") if item_id == "wall" else tr("HUD_PLACE")
		world_ref.status_message.emit(action + tr("HUD_CANCEL_HINT"), Color.SKY_BLUE)
		AudioSynth.play("click")
		return
	if not world_ref.enqueue_item(GameData.Team.PLAYER, item_id, shift_held):
		var reason := tr("HUD_UNAVAILABLE")
		if track in GameData.STRUCTURE_TRACKS and not world_ref.can_queue_item(0, item_id):
			reason = BuildSidebar.building_hint(world_ref, item_id)
		world_ref.status_message.emit(reason, Color.ORANGE)
		AudioSynth.play("alert")

func _on_slot_right_click(item_id: String, shift_held: bool = false) -> void:
	world_ref.toggle_pause_or_cancel(GameData.Team.PLAYER, item_id, shift_held)

func _on_hud_dirty() -> void:
	_refresh_hud()

func _confirm_last_sale(site: Building) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = tr("SALE_LAST_TITLE")
	dialog.dialog_text = tr("SALE_LAST_WARNING") % [site.display_name, world_ref.sale_value(site)]
	dialog.ok_button_text = tr("SALE_LAST_CONFIRM")
	dialog.cancel_button_text = tr("SAVE_CANCEL")
	dialog.process_mode = Node.PROCESS_MODE_ALWAYS
	UITheme.attach_dialog(self, dialog)
	get_tree().paused = true
	dialog.confirmed.connect(world_ref.sell_building.bind(site))
	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			get_tree().paused = world_ref.match_ended
			dialog.queue_free()
	)
	dialog.popup_centered()

func _set_paused(paused: bool) -> void:
	_pause_overlay.visible = paused
	if paused: UITheme.reveal_panel(_pause_overlay)
	if get_tree() != null:
		get_tree().paused = paused

func _set_game_speed(spd: float) -> void:
	Engine.time_scale = spd
	for k: float in _pause_speed_btns:
		(_pause_speed_btns[k] as Button).button_pressed = is_equal_approx(k, spd)

func _on_production_finished(id: String) -> void:
	var item: Dictionary = GameData.BUILDINGS[id] if id in GameData.BUILDINGS else GameData.UNITS[id]
	var target: Control = _tab_buttons[item.tab]
	if item.tab == active_tab:
		if active_tab == "vehicle": target = _vehicle_buttons[GameData.production_track(id)]
		for slot in _item_slots:
			if slot.id == id:
				UITheme.illuminate(slot.icon, Color(1.06, 1.24, 1.12), 0.4)
				return
	UITheme.illuminate(target, Color(1.4, 2.2, 1.6), 0.52)

func _refresh_log() -> void:
	_log_toggle.text = tr("LOG_TITLE") % world_ref.battle_log.size()
	UITheme.set_button_disabled(_log_toggle, world_ref.battle_log.is_empty())
	if _log_toggle.disabled:
		_log_toggle.button_pressed = false
		for notice in _eliminations.get_children(): notice.free()
	_log_list.clear()
	if not _log_list.visible: return
	for event in world_ref.battle_log:
		var seconds := int(event.time)
		var index := _log_list.add_item("%02d:%02d   %s" % [seconds / 60, seconds % 60, event.text])
		_log_list.set_item_custom_fg_color(index, event.color)

func _on_status_message(text: String, color: Color) -> void:
	_alert_label.text = text
	_alert_label.add_theme_color_override("font_color", color.lightened(0.22))
	_alert_label.visible = true
	UITheme.reveal_panel(_alert_label)
	_alert_timer = 4.2

func _on_commander_eliminated(text: String, color: Color) -> void:
	var notice := Label.new()
	notice.text = text
	notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notice.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	notice.add_theme_font_override("font", UITheme.get_bold_font())
	notice.add_theme_font_size_override("font_size", 24)
	notice.add_theme_color_override("font_color", color.lightened(0.4))
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("08111bf2")
	panel.border_color = color
	panel.border_width_left = 5
	panel.border_width_right = 5
	panel.content_margin_left = 32
	panel.content_margin_right = 32
	panel.content_margin_top = 10
	panel.content_margin_bottom = 10
	notice.add_theme_stylebox_override("normal", panel)
	_eliminations.add_child(notice)
	var tween := notice.create_tween().set_ignore_time_scale(true)
	tween.tween_interval(5.0)
	tween.tween_property(notice, "modulate:a", 0.0, 0.35)
	tween.tween_callback(notice.queue_free)

func _on_match_finished(victory: bool, summary: Dictionary) -> void:
	_eliminations.anchor_right = _end_overlay.BANNER_WIDTH
	_eliminations.offset_right = 0
	_end_overlay.present(victory, summary)

func _power_status(team: int, remaining: float) -> String:
	if not world_ref.has_sufficient_power(team): return tr("HUD_OFFLINE")
	return tr("HUD_CHARGING") if remaining > 0 else tr("HUD_READY")

func _refresh_hud() -> void:
	if world_ref == null or world_ref.team_state.is_empty():
		return
	var t: int = GameData.Team.PLAYER
	_credits_label.text = "$ %d" % world_ref.get_credits(t)
	var secs := maxi(0, BattleWorld.MATCH_LIMIT - int(world_ref.elapsed_time))
	_timer_label.text = "%02d:%02d" % [secs / 60, secs % 60]

	_repair_btn.button_pressed = (world_ref.cursor_mode == BattleWorld.CursorMode.REPAIR)
	_sell_btn.button_pressed = (world_ref.cursor_mode == BattleWorld.CursorMode.SELL)

	var threats := PackedStringArray()
	if world_ref.spectating: threats.append(tr("HUD_SPECTATOR"))
	for enemy in world_ref.team_state:
		if world_ref.allied(0, enemy): continue
		var powers: Dictionary = world_ref.team_state[enemy].power_timers
		var entries := PackedStringArray()
		for id in powers:
			entries.append(tr("HUD_ENEMY_POWER") % [enemy, GameData.BUILDINGS[id].name, _power_status(enemy, powers[id])])
			if entries.size() == 2:
				threats.append("   ".join(entries))
				entries.clear()
		if not entries.is_empty(): threats.append(entries[0])
	_threats.text = "\n".join(threats)
	_threats.visible = not threats.is_empty()
	var timers: Dictionary = world_ref.team_state[t].power_timers
	_support_row.visible = not timers.is_empty()
	for id in _power_buttons:
		var button: Button = _power_buttons[id]
		button.visible = id in timers
		if not button.visible: continue
		var label: String = GameData.BUILDINGS[id].name
		UITheme.set_button_disabled(button, not world_ref.power_ready(t, id))
		var state := _power_status(t, timers[id])
		button.tooltip_text = label + " · " + state
		button.text = (label.get_slice(" ", 0) if id == "df5c" else label.left(2)) + ("\n" if timers.size() > 2 else " ") + state

	_country_label.text = world_ref.team_state[0].country
	_country_label.tooltip_text = GameData.country_description(_country_label.text)

	var new_prod: int = world_ref.get_power_produced(t)
	var new_cons: int = world_ref.get_power_consumed(t)
	if new_prod != _pow_prod or new_cons != _pow_cons:
		_pow_prod = new_prod
		_pow_cons = new_cons
		_power_meter.queue_redraw()

	BuildSidebar.refresh_tabs(self)
	if not _tab_buttons[active_tab].disabled:
		BuildSidebar.refresh_slots(self)
	_refresh_selection_panel()

func _refresh_selection_panel() -> void:
	var squad := world_ref.commands.get_selected_units()
	var stance := ""
	if not squad.is_empty() and squad.all(func(u): return u.stance == squad[0].stance):
		stance = Unit.STANCE_LABELS[squad[0].stance]
	for key in _stances:
		var button: Button = _stances[key]
		button.visible = not squad.is_empty()
		if not button.visible: continue
		button.text = tr(Profile.COMMANDS[key]) + " " + Profile.key_name(key)
		if key != KEY_U:
			button.set_pressed_no_signal(stance == Profile.COMMANDS[key])
	for number in _groups:
		var button: Button = _groups[number][0]
		var count := 0
		var hp := 0.0
		var total := 0.0
		for member in world_ref.control_groups.get(number, []):
			if not is_instance_valid(member) or not member.is_alive or member.team != 0: continue
			count += 1
			hp += member.hp
			total += member.max_hp
		button.visible = count > 0
		if count == 0: continue
		var ratio := hp / total
		button.text = "%d ×%d" % [number, count]
		button.tooltip_text = tr("HUD_GROUP_STRENGTH") % [number, count, ceili(hp), int(total)]
		var bar: ColorRect = _groups[number][1]
		bar.anchor_right = ratio
		bar.color = Color("ef684b") if ratio < 0.35 else (Color("ffbf4b") if ratio < 0.65 else Color("7bd784"))
	_selection_panel.visible = SelectionInspector.refresh(world_ref, _selection_title, _selection_detail, _cmd_deploy_btn)
	_cmd_deploy_btn.visible = not _cmd_deploy_btn.disabled
	var selected := world_ref.selected_entities
	_selection_portrait.visible = _selection_panel.visible and selected.size() == 1 and (selected[0] is Unit or SpriteAtlas.has_portrait(SpriteAtlas.portrait_key(selected[0].entity_id, selected[0].faction)))
	if _selection_portrait.visible:
		_selection_portrait.icon = SpriteAtlas.get_icon(selected[0].entity_id, selected[0].faction)

	_assignment.visible = squad.size() == 1 and selected.size() == 1
	if _assignment.visible: _assignment.text = SelectionInspector.assignment(squad[0])
	_refresh_types(squad)

func _refresh_types(squad: Array[Unit]) -> void:
	var counts := {}
	for u in squad:
		var id := u.entity_id + "/" + u.faction
		counts[id] = counts.get(id, 0) + 1
	if counts == _type_counts: return
	_type_counts = counts
	_types.visible = counts.size() > 1
	for button in _types.get_children():
		_types.remove_child(button)
		button.queue_free()
	if not _types.visible: return
	for key: String in counts:
		var id := key.get_slice("/", 0)
		var faction := key.get_slice("/", 1)
		var button := Button.new()
		button.custom_minimum_size = Vector2(85, 40)
		button.expand_icon = true
		button.icon = SpriteAtlas.get_icon(id, faction, world_ref.team_state[0].country)
		button.text = str(counts[key])
		button.tooltip_text = GameData.faction_item(GameData.UNITS[id], faction, world_ref.team_state[0].country).name
		button.pressed.connect(_filter_type.bind(id, faction))
		_types.add_child(button)

func _filter_type(id: String, faction: String) -> void:
	var members := world_ref._get_selected_units().filter(func(u: Unit): return u.entity_id == id and u.faction == faction)
	if members.is_empty(): return
	world_ref._clear_selection()
	for member in members: world_ref._add_to_selection(member)
	world_ref.hud_dirty.emit()

func show_portrait(item: Dictionary, portrait: String, faction: String) -> void:
	_tooltip_label.hide()
	get_tree().paused = true
	_portrait_overlay = ColorRect.new()
	_portrait_overlay.color = Color("091017f5")
	_portrait_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_portrait_overlay)
	var layout := VBoxContainer.new()
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 24)
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait_overlay.add_child(layout)
	var title := Label.new()
	title.text = item.name
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", Color("ffda86"))
	layout.add_child(title)
	var artwork := HBoxContainer.new()
	artwork.size_flags_vertical = Control.SIZE_EXPAND_FILL
	artwork.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_child(artwork)
	var image := TextureRect.new()
	image.texture = ImageTexture.create_from_image(SpriteAtlas.inspection_image(portrait, item.id, faction, world_ref.team_state[0].country))
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	image.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	image.size_flags_stretch_ratio = 2.5
	image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	artwork.add_child(image)
	if faction == "china" and item.id in ["carrier", "hainan", "air_base"]:
		var aircraft := TextureRect.new()
		var inset: Image
		if item.id == "carrier":
			var jet := SpriteAtlas.get_unit_hull("j35", faction).get_image()
			inset = jet.get_region(Rect2i(SpriteAtlas.fleet_frame(3, jet.get_width() / 8)))
		else:
			inset = SpriteAtlas.portrait_image("z18" if item.id == "hainan" else "y20")
		aircraft.texture = ImageTexture.create_from_image(inset)
		aircraft.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		aircraft.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		aircraft.mouse_filter = Control.MOUSE_FILTER_IGNORE
		aircraft.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		artwork.add_child(aircraft)
	var detail := Label.new()
	detail.text = item.get("desc", "") + "\n" + tr("INSPECT_CLOSE")
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	layout.add_child(detail)
	_portrait_overlay.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			_close_portrait()
	)

func _close_portrait() -> void:
	_portrait_overlay.hide()
	_portrait_overlay.queue_free()
	_portrait_overlay = null
	get_tree().paused = false
