extends Node

var failures := 0
var main: MainController
var w: BattleWorld
var hud: BattleHUD

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)
	else:
		print("[PASS] ", label)

func _ready() -> void:
	call_deferred("run")

func run() -> void:
	if not OS.get_user_data_dir().replace("\\", "/").contains("/.godot/test-profile/"):
		printerr("Use the isolated test profile in tests/verify_features.ps1")
		get_tree().quit(2)
		return
	AudioSynth.set_muted(true)
	Profile.config.clear()
	Profile.bindings.clear()
	main = preload("res://scenes/main.tscn").instantiate()
	add_child(main)
	w = main._battle_world
	hud = main._battle_hud
	await get_tree().process_frame
	var lobby := main._lobby_screen
	await get_tree().process_frame
	check(controls_fit(lobby), "Lobby fits design viewport")
	lobby._show_setup(true)
	var roster := lobby._roster
	var rows := roster.rows
	await get_tree().process_frame
	var panel_rect: Rect2 = lobby._setup.get_child(0).get_global_rect()
	_select(rows[1].team, 0)
	check(lobby._start_btn.disabled, "A single team cannot start a skirmish")
	_select(rows[1].team, 1)
	_set_opponents(lobby, 7)
	await get_tree().process_frame
	await get_tree().process_frame
	check(controls_fit(lobby) and rows[7].row.is_visible_in_tree() and rows[7].row.get_viewport() == lobby.get_viewport(), "Eight seats fit directly on the skirmish page")
	check(roster.seats.size() == 8 and not lobby._start_btn.disabled, "Eight seats configurable")
	_select(rows[2].spawn, 1)
	check(roster.seats[1].spawn == 2 and roster.seats[2].spawn == 1 and rows[1].spawn.selected == 2, "Occupied spawns swap without duplicates")
	_select(rows[2].spawn, 2)
	_select(rows[2].team, 0)
	_select(rows[7].style, 2)
	_select(lobby._map_picker, 2)
	await get_tree().process_frame
	check(rows[7].spawn.text == "南岸偏东" and lobby._setup.get_child(0).get_global_rect() == panel_rect, "Changing map and count keeps the roster in place and updates spawn names")
	_select(lobby._map_picker, 0)
	_select(rows[0].country, 4)
	_select(rows[1].country, 6)
	check(rows[0].country.tooltip_text.contains("黑鹰战机") and rows[1].country.tooltip_text.contains("辐射工兵") and rows[0].country.get_popup().get_item_tooltip(5).contains("磁暴坦克"), "Roster shows national specialties")
	var seats := roster.seats.duplicate(true)
	_set_opponents(lobby, 1)
	_set_opponents(lobby, 7)
	check(roster.seats == seats, "Reducing then restoring the roster keeps every seat's choices")
	_select(rows[0].country, 0)
	_select(rows[1].country, 5)
	_select(rows[2].team, 2)
	_select(rows[7].style, 1)
	_set_opponents(lobby, 1)
	lobby._show_setup(false)
	var dialog := preload("res://scripts/ui/dialogs/settings.gd").new()
	lobby.add_child(dialog)
	dialog.popup_centered()
	var key_button: Button = dialog.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("action", 0) == KEY_A)[0]
	key_button.pressed.emit()
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_S
	dialog._input(key)
	check(dialog.waiting == key_button and not dialog.draft.has(KEY_A), "Reject conflicting key assignments")
	var free_key: int = range(KEY_A, KEY_Z + 1).filter(func(k): return not Profile.COMMANDS.has(k))[0]
	key.keycode = free_key
	dialog._input(key)
	dialog.confirmed.emit()
	dialog.hide()
	var disk := ConfigFile.new()
	check(disk.load(Profile.FILE) == OK and disk.get_value("options", "keys")[KEY_A] == free_key and Profile.command(free_key) == KEY_A and Profile.command(KEY_A) == 0, "Key reassignment persists")
	for map in GameData.MAPS:
		main._start_match({"map_id":map.id, "seed":7331, "seats":seats, "ai_difficulty":"brutal"})
		await get_tree().process_frame
		check(w.commanders.size() == 7 and w.buildings.size() == 13 and w.units.size() == 24 and w.count_building_type(8, "airstrip") == 1, "Eight bases and a neutral airstrip · " + map.id)
		check(w.allied(0, 2) and w.fog_of_war.is_cell_visible(w.spawn_points[2]), "Allied vision · " + map.id)
		verify_large_map(map.id)
	check(BattleMap.size_for("ring_road", 4) == 84 and BattleMap.size_for("ring_road", 5) == 168 and BattleMap.size_for("coral_sea", 2) == 168, "Map scale follows game size and naval layout")
	check(controls_fit(hud) and hud._repair_btn.text.contains(Profile.key_name(KEY_K)), "Battle HUD fits and shows the repair shortcut")
	var left_edge := hud.get_viewport_rect().size.x - RTSCamera.SIDEBAR_WIDTH
	check(hud._sidebar.global_position.x == left_edge and hud._pages.main.scroll.get_global_rect().end.y >= hud.size.y - 15 and not hud._selection_panel.visible, "Production runs to the bottom with no idle command block")
	hud._on_status_message("雷达系统已上线".repeat(20), Color.WHITE)
	await get_tree().process_frame
	var banner := hud._alert_label
	check(banner.get_line_count() > 1 and banner.get_global_rect().end.x < left_edge, "Long reports wrap before the sidebar")
	hud._on_status_message("雷达系统已上线", Color.WHITE)
	await get_tree().process_frame
	var ink := banner.get_theme_font("font").get_string_size(banner.text, HORIZONTAL_ALIGNMENT_LEFT, -1, banner.get_theme_font_size("font_size"))
	check(banner.get_line_count() == 1 and absf(banner.size.x - ink.x - banner.get_theme_stylebox("normal").get_minimum_size().x) <= 1, "Short reports shrink back to text and frame padding")
	var icon: Button = hud._item_slots[0].btn
	icon.mouse_entered.emit()
	check(hud._tooltip_label.visible and not hud._selection_panel.visible, "Build details appear on hover")
	icon.mouse_exited.emit()
	check(not hud._tooltip_label.visible and not hud._selection_panel.visible, "Leaving a build icon clears the hover readout")
	w.selected_entities.assign([w.get_team_units(0)[0]])
	hud._refresh_hud()
	check(hud._selection_panel.visible and hud._cmd_deploy_btn.visible, "Selected infantry expose their deploy action")
	w.selected_entities.clear()
	hud._refresh_hud()
	var power: Button = hud._item_slots.filter(func(slot): return slot.id == "power_plant")[0].btn
	var point := power.get_global_rect().get_center()
	var cash := w.get_credits(0)
	mouse_at_pixel(point)
	w._process_queues(0.5)
	var paid := cash - w.get_credits(0)
	check(paid > 0 and w.get_item_queue_count(0, "power_plant") == 1 and not w._box_selecting, "Sidebar click queues production without selecting the field")
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT)
	w._process_queues(0.5)
	check(w.get_active_queue_entry(0, "building").get("paused", false) and w.get_credits(0) == cash - paid, "First right click holds production and spending")
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT)
	check(w.get_queue_size(0, "building") == 0 and w.get_credits(0) == cash, "Second right click cancels and refunds paid credits")
	mouse_at_pixel(hud._repair_btn.get_global_rect().get_center())
	check(w.cursor_mode == BattleWorld.CursorMode.REPAIR, "Repair button and hotkey activate the same tool")
	mouse_at_pixel(hud._sell_btn.get_global_rect().get_center())
	check(w.cursor_mode == BattleWorld.CursorMode.SELL and not hud._repair_btn.button_pressed, "Sell button replaces repair without issuing a map order")
	w.cancel_action()
	var friend := w.get_team_units(2)[0]
	friend.take_damage(100, "siege", 0)
	check(friend.hp == friend.max_hp and w.find_best_target(friend.position, 100, 0, true) == null, "No targeting or damage across alliance")
	var ai := w.commanders[3] as SkirmishAI
	ai._observe()
	check(ai._contacts.is_empty(), "Unscouted bases hidden from AI")
	var scout := w.get_team_units(3)[0]
	scout.position = w.buildings[0].position + Vector2(70, 0)
	ai._observe()
	check(w.buildings[0] in ai._contacts, "Scout reveals enemy")
	for controller in w.commanders.values(): controller._tick_ai()
	w._process_queues(10.0)
	for controller in w.commanders.values(): controller._tick_ai()
	check(w.get_team_buildings(7).size() > 1, "Last AI can build")
	var squad := w.get_team_units(0)
	var tank := w.spawn_unit(0, "ifv", squad[0].position + Vector2(0, 64))
	squad.append(tank)
	w.control_groups[1] = squad
	w._select_control_group(1)
	w.formation = 3
	w.handle_click(Vector2(1300, 1150))
	w.handle_click(Vector2(1450, 1150), true)
	check(tank.pace == squad[0].move_speed and tank.orders.size() == 1 and tank.target_pos - squad[0].target_pos == tank.position - squad[0].position, "Mixed formation and queued waypoint")
	squad[1].issue(Unit.OrderMode.FOLLOW, tank)
	squad[2].issue(Unit.OrderMode.PATROL, squad[2].position + Vector2(90, 0))
	var engineer := w.spawn_unit(0, "engineer", tank.position)
	engineer.order_attack(w.buildings[1])
	tank.iron_curtain_timer = 8.0
	w.fx.launch_weather_storm(friend.position, 1)
	w._next_autosave = 0.0
	w._process(0.01)
	check(FileAccess.file_exists(w.AUTO_PATH), "Automatic save")
	check(w.save_match(w.SAVE_PATH) and w.save_match(w.SAVE_PATH), "Manual slot can be overwritten")
	main._start_match({"seed": 111})
	hud._set_paused(true)
	await get_tree().process_frame
	check(get_tree().paused and controls_fit(hud), "Pause menu fits viewport")
	verify_audio_controls()
	var load_button: Button = hud._pause_overlay.find_children("*", "Button", true, false).filter(func(b): return b.text == "读取战局")[0]
	load_button.pressed.emit()
	var picker := hud.get_child(-1) as AcceptDialog
	var auto_slot: Button = picker.find_children("*", "Button", true, false).filter(func(b): return b.text.begins_with("自动存档"))[0]
	check(picker.visible and not auto_slot.disabled and auto_slot.text.contains("$"), "Save previews open while paused")
	auto_slot.pressed.emit()
	check(not get_tree().paused and not hud._pause_overlay.visible, "Loading from pause resumes battle")
	check(w.team_state[0].country == "韩国" and w.team_state[1].country == "伊拉克", "Countries and standard rules persist")
	check(w.commanders.size() == 7 and w.control_groups[1].size() == 4 and w.selected_entities.size() == 4, "Restores all seats and groups")
	squad = w.get_team_units(0)
	check(squad[1].leader == squad[3] and squad[3].orders.size() == 1 and squad[2].order_mode == Unit.OrderMode.PATROL, "Restores patrol, follow and queue")
	check(squad[4].target_entity == w.buildings[1] and squad[3].iron_curtain_timer == 8.0 and w.fx._storms.size() == 1, "Restores engineer, shield and active effects")
	main._restart_match()
	check(w.match_config.seed == 7331 and w.commanders.size() == 7 and w.elapsed_time == 0, "Restart uses loaded setup")
	for b in w.buildings.duplicate():
		if b.team != 2: b.take_damage(99999, "siege", 2 if b.team != 0 else 1)
	w._check_win_loss()
	check(w.match_ended and hud._end_title.text.contains("VICTORY"), "Living ally can win")
	verify_skirmish()
	verify_orders()
	verify_group_orders()
	verify_combat_orders()
	verify_column_and_mining()
	verify_standard_rules()
	verify_catalog()
	verify_country_rosters()
	verify_national_support()
	verify_infiltration()
	verify_sabotage_and_lock()
	verify_special_power_access()
	verify_specialist_weapons()
	verify_prism_targets()
	verify_specialist_transfers()
	verify_specialist_unload()
	verify_naval_weapons()
	verify_fleet_screen()
	verify_shipyard()
	verify_airlift()
	verify_special_buildings()
	verify_ground_production()
	verify_producer_capture()
	verify_placement()
	verify_wall_line()
	verify_cannon_range()
	verify_backup_power()
	verify_service_orders()
	verify_mining_routes()
	verify_refinery_queue()
	verify_ai_economy()
	verify_ai_tactics()
	verify_passengers()
	verify_boarding_slots()
	verify_partial_unload()
	verify_producer_loss()
	verify_airfields()
	verify_sortie_orders()
	verify_aircraft_reload()
	verify_airdrop()
	verify_legacy_save()
	await verify_sidebar()
	verify_controls()
	await verify_frame_input()
	verify_timing()
	await verify_field()
	main.queue_free()
	await get_tree().process_frame
	print("Feature failures: ", failures)
	get_tree().quit(int(failures > 0))

func verify_audio_controls() -> void:
	var music: HSlider = hud._pause_overlay.find_child("music_volume", true, false)
	var sfx: HSlider = hud._pause_overlay.find_child("sfx_volume", true, false)
	var music_switch: CheckButton = music.get_parent().get_child(0)
	var sfx_switch: CheckButton = sfx.get_parent().get_child(0)
	var player := AudioSynth._bgm_player
	music.value = 0.25
	sfx.value = 0.5
	check(AudioSynth.muted and not player.playing, "Channel sliders respect master mute")
	hud._mute_btn.pressed.emit()
	check(player.playing and player.stream == AudioSynth._ensure_stream("bgm_allied"), "Unmuting a match started muted plays its faction track")
	var bgm := AudioServer.get_bus_index("BGM")
	var effects := AudioServer.get_bus_index("SFX")
	check(is_equal_approx(AudioServer.get_bus_volume_db(bgm), linear_to_db(0.25) - 7.0) and is_equal_approx(AudioServer.get_bus_volume_db(effects), linear_to_db(0.5)), "Music and effects have independent levels")
	sfx_switch.button_pressed = false
	check(player.playing and ["SFX", "UI", "EVA"].all(func(bus): return AudioServer.is_bus_mute(AudioServer.get_bus_index(bus))), "Disabling effects silences combat, clicks and speech only")
	var disk := ConfigFile.new()
	check(disk.load(Profile.FILE) == OK and disk.get_value("options", "music_volume") == 0.25 and disk.get_value("options", "sfx_volume") == 0.5 and not disk.get_value("options", "sfx"), "Channel levels and switches persist independently")
	sfx_switch.button_pressed = true
	music_switch.button_pressed = false
	check(not player.playing and not AudioServer.is_bus_mute(effects), "Disabling music leaves effects on")
	music_switch.button_pressed = true
	check(player.playing and music.value == 0.25 and sfx.value == 0.5, "Re-enabling audio retains both levels")
	hud._mute_btn.pressed.emit()

func verify_large_map(id: String) -> void:
	var map := w.battle_map
	var min_distance := INF
	var served := true
	for c in w.spawn_points:
		for other in w.spawn_points:
			if c != other: min_distance = minf(min_distance, c.distance_to(other))
		var mine := map.find_nearest_ore_cell(map.cell_to_world(c), 15)
		served = served and mine.x >= 0 and map.can_walk_between(map.find_nearest_walkable(c), mine)
	check(map.side == 168 and min_distance >= 45 and served, "Separated bases with accessible ore · " + id)
	if id not in ["coral_sea", "polar_sound", "split_coast", "tidal_bay"]: return
	if id in ["coral_sea", "polar_sound"]:
		check(map.grid.count(GameData.TileType.WATER) > map.grid.size() / 2, "Open sea covers most of the map · " + id)
	var exits: Array[Vector2] = []
	for t in 8:
		var base := w.spawn_points[t]
		for dy in range(-10,11):
			for dx in range(-10,11):
				var p := base + Vector2i(dx,dy)
				if w.can_place_building(t, "dock", p):
					exits.append(map.cell_to_world(map.water_exit(p)))
					break
			if exits.size() > t: break
		if exits.size() <= t: break
	var connected := exits.size() == 8
	for dest in exits.slice(1):
		var route := map.water_route(exits[0], dest, false)
		connected = connected and not route.is_empty() and route[-1] == dest
	check(connected, "All eight starting docks share a navigable sea · " + id)

func controls_fit(root: Control) -> bool:
	for button in root.find_children("*", "BaseButton", true, false):
		if not button.is_visible_in_tree() or button.get_viewport() != root.get_viewport(): continue
		if button.find_parent("*ScrollContainer*") != null: continue
		if not root.get_viewport_rect().encloses(button.get_global_rect()):
			print(button.get_path(), " ", button.get_global_rect(), " outside ", root.get_viewport_rect())
			return false
	return true

func _select(option: OptionButton, index: int) -> void:
	option.select(index)
	option.item_selected.emit(index)

func _set_opponents(lobby: LobbyScreen, count: int) -> void:
	var button: Button = lobby._setup.find_children("*", "Button", true, false).filter(func(b): return b.text == str(count) and not b is OptionButton)[0]
	button.button_pressed = true
	button.pressed.emit()

func verify_skirmish() -> void:
	main._show_lobby()
	var lobby := main._lobby_screen
	var buttons := lobby.find_children("*", "Button", true, false)
	var skirmish: Button = buttons.filter(func(b): return b.text == "单人遭遇战")[0]
	var play: Button = buttons.filter(func(b): return b.text.contains("立即出击"))[0]
	lobby._show_setup(false)
	check(skirmish.is_visible_in_tree() and not play.is_visible_in_tree(), "Main menu precedes match configuration")
	skirmish.pressed.emit()
	check(play.is_visible_in_tree() and lobby._roster.rows[0].country.item_count == 9, "Skirmish opens setup with nine countries")
	for n in range(1, 8):
		_set_opponents(lobby, n)
		check(not play.disabled and lobby._roster.seats.size() == n + 1, "Configure %d local AI" % n)
		play.pressed.emit()
		check(w.count_unit_type(0, "mcv") == 1 and not w.can_queue_item(0, "power_plant"), "New skirmish starts with a mobile base")
		var start := w.battle_map.cell_to_world(w.spawn_points[0])
		w.handle_click(start)
		check(w.selected_entities.size() == 1 and w.selected_entities[0].entity_id == "mcv", "First click selects the mobile base")
		w.handle_click(start)
		check(w.has_building_type(0, "con_yard") and w.can_queue_item(0, "power_plant") and w.selected_entities == [w.find_first_building(0, "con_yard")], "Second click deploys and selects the yard")
		for commander in w.commanders.values(): commander._tick_ai()
		check(range(1, n + 1).all(func(t): return w.has_building_type(t, "con_yard")), "Each AI deploys its starting base")
		check(w.commanders.size() == n and not w.commanders.has(0) and range(1, n + 1).all(func(i): return w.commanders[i].team == i and w.commanders[i].difficulty == w.match_config.ai_difficulty), "Only seat zero is human with %d AI" % n)
		check(w.save_match() and w.load_match() and w.commanders.size() == n, "Load %d local AI" % n)
		main._restart_match()
		check(w.count_unit_type(0, "mcv") == 1 and not w.has_building_type(0, "con_yard"), "Restart restores mobile deployment")
		check(w.team_state.size() == n + 1 and w.commanders.size() == n, "Restart with %d local AI" % n)
		hud.return_to_lobby_requested.emit()
	main._start_match({"map_id":"tidal_bay", "seed":7331, "mobile_start":true, "seats":[
		{"faction":"allied", "side":0, "spawn":0}, {"faction":"soviet", "side":1, "spawn":4}]})
	check(w.has_building_type(8, "depot") and w.units.all(func(u): return w.battle_map.is_walkable_tile(w.battle_map.world_to_cell(u.position))), "Tidal Bay outpost leaves the southern starting squad free")
	main._start_match({"map_id":"twin_bridges", "seed":2026})
	var bridge: Dictionary = w.battle_map.bridges.front()
	w.battle_map.damage_bridge_near(bridge.center, 100, 2000)
	var engineer := w.spawn_unit(0, "engineer", bridge.center + Vector2(0, 90))
	engineer.issue(Unit.OrderMode.REPAIR_BRIDGE, bridge.id)
	w.elapsed_time = 36
	w.save_match()
	w.load_match()
	engineer = w.units.back()
	engineer._physics_process(0.1)
	check(w.battle_map.bridges.front().intact and not engineer.is_alive and w.elapsed_time == 36, "Bridge repair and battle clock resume after loading")
	w.place_building(1, "wall", Vector2i(45, 10), true)
	for b in w.get_team_buildings(1):
		if b.entity_id != "wall": b.take_damage(99999, "siege", 0)
	w._check_win_loss()
	check(w.match_ended and hud._end_title.text.contains("VICTORY"), "Walls alone cannot prevent victory")
	main._restart_match()
	for b in w.get_team_buildings(0): b.take_damage(99999, "siege", 1)
	w._check_win_loss()
	check(w.match_ended and hud._end_title.text.contains("DEFEAT"), "Losing all bases ends battle")

func verify_orders() -> void:
	main._start_match({"seed": 512})
	var home := w.buildings[0].position
	var start := home + Vector2(-128, -128)
	var dest := start + Vector2(224, 0)
	var runner := w.spawn_unit(0, "gi", start)
	runner.issue(Unit.OrderMode.PATROL, dest)
	for i in 120:
		runner._physics_process(0.05)
		if runner.target_pos == start: break
	check(runner.target_pos == start and runner.position.distance_to(dest) < 30, "Patrol reverses at destination")
	runner.issue(Unit.OrderMode.MOVE, dest, true)
	for i in 240: runner._physics_process(0.05)
	check(runner.order_mode == Unit.OrderMode.IDLE and runner.orders.is_empty() and runner.position.distance_to(dest) < 30, "Queued movement executes after patrol leg")
	var leader := w.spawn_unit(0, "gi", start)
	runner.issue(Unit.OrderMode.FOLLOW, leader)
	for i in 100: runner._physics_process(0.05)
	check(runner.position.distance_to(leader.position) < 65, "Follower closes distance")
	leader.position = dest
	for i in 100: runner._physics_process(0.05)
	check(runner.position.distance_to(dest) < 65, "Follower adapts to leader movement")
	var ai := w.ai_commander
	var group := w.get_team_units(1)
	var base := w.buildings[1].position
	ai._observe()
	check(w.find_best_target(home, 150, 1, true) == null and w.find_best_target(base, 150, 0, true) == null, "Fog prevents automatic targeting on both sides")
	ai._coordinate_army()
	check(group[0].order_mode == Unit.OrderMode.ATTACK_MOVE, "AI sends a scout")
	group[0].position = home + Vector2(0, -96)
	ai._observe()
	ai._coordinate_army()
	check(group[1].order_mode == Unit.OrderMode.ATTACK_MOVE and group[2].order_mode == Unit.OrderMode.ATTACK_MOVE, "AI reinforces a visible advance")
	group[0].hp = 1
	ai._coordinate_army()
	check(group[0].order_mode == Unit.OrderMode.MOVE and group[0].target_pos.distance_to(base) < 120, "Wounded scout retreats to base")
	group[0].position = base
	ai._observe()
	check(ai._contacts.is_empty() and ai._memory_time > 0 and not w.spotted(runner, 1), "AI retains location but loses target after withdrawal")
	w.place_building(1, "power_plant", w.spawn_points[1] + Vector2i(4, 4), true)
	w.place_building(1, "iron_curtain", w.spawn_points[1] + Vector2i(4, 0), true)
	w.team_state[1].power_timers.iron_curtain = 0.0
	runner.position = base + Vector2(110,0)
	ai._observe()
	ai._coordinate_army()
	check(w.buildings[1].iron_curtain_timer > 0 and not w.power_ready(1, "iron_curtain"), "AI uses available support when threatened")

func verify_column_and_mining() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var map := w.battle_map
	for x in range(18, 62):
		for y in range(34, 47):
			map.set_tile(Vector2i(x,y), GameData.TileType.WATER if x in range(34, 40) and y != 40 else GameData.TileType.DIRT)
	var column: Array[Unit] = []
	for i in 16:
		column.append(w.spawn_unit(0, "grizzly_tank", map.cell_to_world(Vector2i(33 - i, 40))))
	w.formation = 0
	w._formation_order(column, map.cell_to_world(Vector2i(49,40)), Unit.OrderMode.MOVE, false)
	var slots := {}
	for tank in column: slots[map.world_to_cell(tank.target_pos)] = true
	check(slots.size() == column.size(), "Large formation reserves distinct destinations")
	for tick in 450:
		for tank in column: tank._physics_process(0.05)
	check(column.all(func(tank): return map.world_to_cell(tank.position).x >= 40), "Entire column clears a single-tile passage")
	var ore := Vector2i(26, 40)
	map.set_tile(ore, GameData.TileType.ORE)
	map.set_tile(ore + Vector2i.RIGHT, GameData.TileType.ORE)
	var a := w.spawn_unit(0, "harvester", map.cell_to_world(ore))
	var b := w.spawn_unit(0, "harvester", a.position)
	a._physics_process(0.05)
	b._physics_process(0.05)
	check(a.target_ore_cell == ore and b.target_ore_cell == ore + Vector2i.RIGHT, "Automatic miners split adjacent ore cells")
	b.order_harvest_cell(ore)
	b._physics_process(0.5)
	check(b.target_ore_cell == ore and b.cargo > 0, "Manual mining can share an occupied patch")

func verify_combat_orders() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var map := w.battle_map
	for x in range(24, 46):
		for y in range(38, 43): map.set_tile(Vector2i(x, y), GameData.TileType.DIRT)
	var start := map.cell_to_world(Vector2i(25, 40))
	var dest := map.cell_to_world(Vector2i(35, 40))
	var a := w.spawn_unit(0, "grizzly_tank", start)
	var b := w.spawn_unit(0, "grizzly_tank", start)
	var squad: Array[Unit] = [a, b]
	b.position += Vector2(24, 0)
	a._move_direct(Vector2.RIGHT, 0.05)
	check(a.position.x > start.x and a.position.y != start.y, "A vehicle steers around a head-on obstruction")
	a.position = start
	b.position = start
	a._scan_timer = 0.2
	a.order_attack_move(dest)
	check(a._scan_timer == 0.0, "Attack move immediately checks for nearby targets")
	w.formation = 3
	w.place_building(0, "wall", Vector2i(35, 40), true)
	w._formation_order(squad, dest, Unit.OrderMode.MOVE, false)
	check(a.can_travel_to(a.target_pos) and b.can_travel_to(b.target_pos) and map.world_to_cell(a.target_pos) != map.world_to_cell(b.target_pos), "Blocked formation slots resolve to distinct accessible cells")
	var enemy := w.spawn_unit(1, "conscript", start + Vector2(96, 0))
	w._clear_selection()
	for u in squad: w._add_to_selection(u)
	w._try_order(enemy.position, enemy, false)
	check(a.target_entity == enemy and b.target_entity == enemy, "Both tanks focus the selected target")
	check(a.path.is_empty() and b.path.is_empty(), "In-range focus fire does not route the squad into the target")
	a.issue(Unit.OrderMode.MOVE, start + Vector2(32, 0), true)
	w._remove_entity(enemy)
	a._physics_process(0.05)
	check(a.order_mode == Unit.OrderMode.MOVE and a.orders.is_empty(), "A removed target yields to the queued command")
	var distant := w.spawn_unit(1, "conscript", start + Vector2(600, 0))
	b.order_attack_move(start + Vector2(128, 0))
	b.target_entity = distant
	b._physics_process(0.05)
	check(b.target_entity == null and b.order_mode == Unit.OrderMode.ATTACK_MOVE, "Attack move drops a fleeing target and resumes its route")
	var dog := w.spawn_unit(0, "guard_dog", start)
	dog.order_guard()
	dog.position += Vector2(192, 0)
	distant.position = dog.position + Vector2(96, 0)
	dog.target_entity = distant
	dog._physics_process(0.05)
	check(dog.target_entity == null and dog._path_goal == start, "Guard dog returns to its post beyond the pursuit limit")
	dog.order_stop()
	var stopped := dog.position
	for tick in 10: dog._physics_process(0.05)
	check(dog.position == stopped and dog.target_entity == null, "Stop prevents an idle dog from chasing beyond melee range")
	dog.order_attack(distant)
	dog.issue(Unit.OrderMode.MOVE, start)
	dog._physics_process(0.05)
	check(dog.target_entity == null and dog.position.x < stopped.x, "A retreat immediately replaces pursuit despite a visible enemy")

func verify_group_orders() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var map := w.battle_map
	var start := map.cell_to_world(Vector2i(35, 54))
	var end := map.cell_to_world(Vector2i(42, 54))
	var across := map.cell_to_world(Vector2i(42, 30))
	var runner := w.spawn_unit(0, "gi", start)
	var scout := w.spawn_unit(0, "sky_trooper", start)
	var leader := w.spawn_unit(0, "gi", end)
	runner.issue(Unit.OrderMode.MOVE, end)
	runner.issue(Unit.OrderMode.MOVE, start, true)
	w._clear_selection()
	w._add_to_selection(runner)
	w._add_to_selection(scout)
	w._formation_order(w._get_selected_units(), across, Unit.OrderMode.PATROL, false)
	hud._refresh_hud()
	check(runner.order_mode == Unit.OrderMode.MOVE and runner.target_pos == end and runner.orders.size() == 1 and runner.orders[0].value == start, "Unreachable patrol preserves the original route and queue")
	check(scout.order_mode == Unit.OrderMode.PATROL and scout.pace == scout.move_speed and hud._selection_title.text.contains("巡逻 1") and hud._alert_label.text.contains("无法到达 1"), "Only the reachable patrol contributes to speed and order feedback")
	w._clear_selection()
	w._add_to_selection(runner)
	w._follow_order(leader, false)
	runner.issue(Unit.OrderMode.MOVE, start, true)
	runner._physics_process(0.05)
	hud._refresh_hud()
	check(runner.order_mode == Unit.OrderMode.FOLLOW and runner.orders.size() == 1 and hud._selection_title.text.contains("跟随") and hud._selection_title.text.contains("待执行 1"), "Queued move waits for the follower to catch up")
	w._clear_selection()
	w._add_to_selection(leader)
	w._follow_order(runner, false)
	check(leader.order_mode == Unit.OrderMode.IDLE and runner.leader == leader, "Reciprocal follow would create a cycle")
	w._clear_selection()
	w._add_to_selection(runner)
	check(w.save_match() and w.load_match(), "Save following with a queued return")
	runner = w.selected_entities[0]
	check(is_instance_valid(runner.leader) and runner.leader.position == end, "Following still points at the same leader")
	for tick in 160:
		runner._physics_process(0.05)
		if runner.order_mode == Unit.OrderMode.MOVE: break
	check(runner.order_mode == Unit.OrderMode.MOVE and runner.target_pos == start and runner.position.distance_to(end) < 70 and runner.orders.is_empty(), "Following hands off once in range")

func verify_field() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "starting_credits":20000, "fog_enabled":false})
	await get_tree().process_frame
	var map := w.battle_map
	var base := w.buildings[0]
	var bay := Vector2i(12,54)
	check(w.can_place_building(0,"dock",bay) and not w.can_place_building(0,"dock", Vector2i(16,60)), "Shore placement checks water")
	w.place_building(0, "power_plant", Vector2i(8,60), true)
	w.place_building(0, "refinery", Vector2i(15,60), true)
	w.enqueue_item(0, "dock")
	w._process_queues(60)
	var dock := w.place_building(0,"dock",bay)
	check(dock != null and w.enqueue_item(0,"cutter"), "Shipyard accepts patrol boat")
	w._process_queues(12.0)
	var ship: Unit = w.units.back()
	ship.order_move(map.cell_to_world(Vector2i(22,42)))
	check(ship.entity_id == "cutter" and ship.path.size() > 8, "Boat launches on navigable water")
	for i in 120: ship._physics_process(0.05)
	check(map.get_tile(map.world_to_cell(ship.position)) == GameData.TileType.WATER and ship.position.distance_to(ship.target_pos) < 35, "Boat follows water route")
	w.enqueue_item(0,"ferry")
	w._process_queues(12)
	var ferry: Unit = w.units.back()
	var car := w.spawn_unit(0, "grizzly_tank", ferry.position + Vector2(0, 32))
	car.hp -= 20
	var car_hp := car.hp
	w._clear_selection()
	w._add_to_selection(car)
	car.parasite_team = 1
	check(not EntityBase.Logistics.accepts(ferry, car), "Boarding cannot clear an infestation")
	car.parasite_team = -1
	w.handle_click(ferry.position)
	car._physics_process(0.1)
	check(ferry.passengers.size() == 1 and car not in w.units, "Vehicle boards amphibious ferry by click")
	ferry.order_move(map.cell_to_world(Vector2i(15,28)))
	for i in 230: ferry._physics_process(0.05)
	w._clear_selection()
	w.handle_click(ferry.position)
	w.handle_click(ferry.position)
	check(ferry.passengers.is_empty() and w.units.back().entity_id == "grizzly_tank" and w.units.back().hp == car_hp and ferry.position.y < 960, "Ferry unloads vehicle on opposite shore")
	w._clear_selection()
	var station := w.place_building(0, "outpost", Vector2i(19,58), true)
	var soldier := w.spawn_unit(0, "gi", station.position + Vector2(56,0))
	soldier.issue(Unit.OrderMode.BOARD, station)
	soldier._physics_process(0.1)
	var foe := w.spawn_unit(1,"conscript", station.position + Vector2(95,0))
	station._process(1.0)
	w.fx._process(1.0)
	check(station.passengers.size() == 1 and foe.hp < foe.max_hp, "Garrison defends occupied structure")
	w.handle_click(station.position)
	w.handle_click(station.position)
	check(station.passengers.is_empty() and w.units.back().entity_id == "gi", "Garrison evacuation")
	var carrier := w.spawn_unit(0, "ifv", Vector2(710,1920))
	var infantry := w.spawn_unit(0, "gi", carrier.position + Vector2(24,0))
	infantry.issue(Unit.OrderMode.BOARD, carrier)
	infantry._physics_process(0.1)
	carrier.trigger_deploy()
	check(carrier.passengers.is_empty() and w.units.back().entity_id == "gi" and infantry not in w.units, "Infantry enters and exits transport")
	var wall_cell := Vector2i(9,57)
	w.place_building(0,"wall",wall_cell,true)
	check(not map.is_walkable_tile(wall_cell), "Wall obstructs paths")
	w._clear_selection()
	w._add_to_selection(base)
	w.command(KEY_D)
	var truck: Unit = w.units.back()
	check(truck.entity_id == "mcv" and truck.trigger_deploy() and w.has_building_type(0, "con_yard"), "Pack and redeploy base")
	var airport := w.place_building(0,"airfield", Vector2i(6,68),true)
	check(w.is_radar_online(0) and w.enqueue_item(0,"wing"), "Air command provides radar and aircraft production")
	w._process_queues(30)
	var plane: Unit = w.units.back()
	for i in 20: plane._physics_process(0.05)
	check(plane.entity_id == "wing" and plane.landed and plane.fuel == 30 and plane.airfield == airport and plane.position == plane.parking_position(), "Plane waits at airport for orders")
	check(not EntityBase.Logistics.accepts(ferry, plane), "Parked aircraft cannot board ferries")
	plane.order_move(airport.position + Vector2(320, 0))
	for i in 20: plane._physics_process(0.05)
	check(plane.is_air and plane.fuel < 30 and plane.position.distance_to(airport.position) > 80, "Takeoff consumes fuel")
	plane.fuel = 0.05
	for i in 180: plane._physics_process(0.05)
	check(plane.landed and plane.fuel == 30.0 and plane.airfield == airport and plane.position == plane.parking_position(), "Low fuel triggers landing and resupply")
	airport.rally_point = airport.position + Vector2(180, 0)
	w.enqueue_item(0,"wing")
	w._process_queues(30)
	var second_plane: Unit = w.units.back()
	second_plane._physics_process(0.05)
	check(second_plane.is_air and second_plane.target_pos == airport.rally_point, "Explicit airport rally launches new aircraft")
	second_plane.trigger_deploy()
	for i in 30: second_plane._physics_process(0.05)
	check(second_plane.landed and second_plane.fuel == 30, "Manual return lands and refuels")
	for id in ["hospital", "depot", "oil"]:
		var site := w.find_first_building(8,id)
		var eng := w.spawn_unit(0,"engineer",site.position + Vector2(50,0))
		eng.order_attack(site)
		eng._physics_process(0.1)
		check(site.team == 0, "Engineer captures " + id)
	var before := w.get_credits(0)
	w.find_first_building(0,"oil")._process(5.0)
	check(w.get_credits(0) == before + 100, "Oil well generates income")
	for id in ["service","hospital","depot"]:
		var source: EntityBase
		if id == "service": source = w.place_building(0,id, Vector2i(31,67), true)
		else: source = w.find_first_building(0,id)
		var patient := w.spawn_unit(0,"gi" if id == "hospital" else "ifv",source.position + Vector2(48,0))
		patient.hp -= 50
		if id != "depot": patient.issue(Unit.OrderMode.SEEK_SERVICE, source)
		EntityBase.Logistics.service(source,1.0)
		check(patient.hp > patient.max_hp - 50, "Recovery by " + id)
	w.place_building(0,"power_plant",Vector2i(8,78),true)
	w.place_building(0,"tech_center",Vector2i(12,75),true)
	w.place_building(0,"barracks",Vector2i(19,75),true)
	w.elapsed_time = 65.0
	w.events.tick(1.0)
	hud._refresh_hud()
	var item: Dictionary = w.events.crates[0]
	w.spawn_unit(0,"gi",item.pos)
	w.events.tick(1.0)
	check(w.events.crates.is_empty(), "Ground pickup consumes crate")
	var forest := Vector2i(8,18)
	map.set_tile(forest, GameData.TileType.TREE)
	w.apply_area_damage(map.cell_to_world(forest), 50.0, 30.0, "siege", 0)
	check(map.is_walkable_tile(forest), "Terrain destruction opens path")
	var passenger := w.spawn_unit(0,"gi",carrier.position + Vector2(40,0))
	passenger.issue(Unit.OrderMode.BOARD, carrier)
	passenger._physics_process(0.1)
	plane.order_move(airport.position + Vector2(180, 0))
	plane._physics_process(0.1)
	var fuel := plane.fuel
	var miner: Unit = w.get_team_units(0).filter(func(u): return u.can_harvest)[0]
	miner.cargo = 200
	miner.order_return_refinery()
	miner.issue(Unit.OrderMode.MOVE, Vector2(500,2000),true)
	miner.position = miner.target_refinery.position + Vector2(60,0)
	w.save_match()
	w.load_match()
	var fleet := w.get_team_units(0)
	check(fleet.any(func(u): return u.entity_id == "wing" and u.is_air and u.fuel == fuel) and fleet.any(func(u): return u.entity_id == "ifv" and u.passengers.size() == 1), "Flight and transport states survive load")
	check(map.is_walkable_tile(forest) and not map.is_walkable_tile(wall_cell), "Terrain and walls survive load")
	miner = fleet.filter(func(u): return u.can_harvest)[0]
	before = w.get_credits(0)
	miner._physics_process(0.4)
	miner._physics_process(0.05)
	check(w.get_credits(0) == before + 200 and miner.order_mode == Unit.OrderMode.MOVE, "Miner resumes unloading and follows queued order")
	w.enqueue_item(0, "cutter")
	w.enqueue_item(0, "wing")
	w._process_queues(1)
	w.find_first_building(0, "dock").take_damage(99999, "siege", 1)
	w._process_queues(1)
	check(w.get_queue_size(0,"vehicle") == 1 and w.team_state[0].queues.vehicle[0].id == "wing", "Losing shipyard preserves aircraft production")

func verify_standard_rules() -> void:
	var seats := [{"country":"韩国", "faction":"allied", "side":0, "spawn":0}, {"country":"伊拉克", "faction":"soviet", "side":1, "spawn":1}]
	main._start_match({"seed":7331, "map_id":"tidal_bay", "seats":seats, "ai_difficulty":"brutal", "fog_enabled":false})
	check(not w.can_queue_item(0,"gate") and not w.can_queue_item(0,"institute"), "Standard rules exclude optional systems")
	check(not w.roster_allows(1, GameData.UNITS.tesla_tank) and not w.roster_allows(0,GameData.BUILDINGS.outpost), "Country and neutral roster gates")
	for t in 2:
		var cash := w.get_credits(t)
		w.enqueue_item(t,"power_plant")
		w._process_queues(2)
		w.toggle_pause_or_cancel(t,"power_plant")
		var entry := w.get_active_queue_entry(t,"building")
		var paid: int = entry.paid
		check(entry.paused and w.enqueue_item(t,"power_plant") and not entry.paused and entry.paid == paid, "Resume paid production")
		w._process_queues(20)
		w.cancel_queue(t,"building")
		check(w.get_credits(t) == cash and w.team_state[t].stats.credits_earned == 0, "Refund restores exact balance without income")
	var initial := w.get_credits(0)
	w.team_state[0].credits = 17
	w.enqueue_item(0, "power_plant")
	w._process_queues(20)
	var partial := w.get_active_queue_entry(0, "building")
	check(partial.paid == 17 and is_equal_approx(partial.progress, 17.0 / partial.cost) and w.get_credits(0) == 0, "Production stops at the paid fraction")
	w._process_queues(20)
	check(w.get_ready_building(0) == "" and partial.paid == 17, "No construction while broke")
	w.refund_credits(0, initial - 17)
	w._process_queues(20)
	check(w.get_ready_building(0) == "power_plant" and w.get_credits(0) == initial - partial.cost, "Resuming charges only the outstanding amount")
	w.cancel_queue(0, "building")
	var house := w.find_first_building(8,"outpost")
	var soldier := w.spawn_unit(0,"gi",house.position + Vector2(55,0))
	w._add_to_selection(soldier)
	w.handle_click(house.position)
	soldier._physics_process(0.1)
	check(house.team == 0 and house.passengers.size() == 1, "Click occupies civilian building")
	house.activate()
	check(house.team == 8 and house.passengers.is_empty(), "Evacuation returns building to neutral")
	var car := w.spawn_unit(0,"ifv",Vector2(515,1890))
	EntityBase.Logistics.board(w.spawn_unit(0,"engineer",car.position),car)
	check(car.is_repair_vehicle() and car.get_active_weapon().is_empty(), "Engineer changes vehicle role")
	car.trigger_deploy()
	check(not car.is_repair_vehicle() and not car.get_active_weapon().is_empty(), "Unload restores default role")
	var track := w.spawn_unit(1,"flak_track",Vector2(2000,670))
	for i in 5: EntityBase.Logistics.board(w.spawn_unit(1,"conscript",track.position),track)
	check(track.passengers.size() == 5 and not EntityBase.Logistics.accepts(track,w.get_team_units(1)[0]), "Transport capacity enforced")
	w.place_building(0,"airfield",Vector2i(6,68),true)
	for i in 4: w.enqueue_item(0,"wing")
	check(w.get_queue_size(0,"vehicle") == 4 and not w.enqueue_item(0,"wing"), "Queued aircraft reserve the available slots")
	w._process_queues(60)
	check(w.units.back().display_name == "黑鹰战机", "Country variant used at production")
	w.place_building(0,"refinery",Vector2i(15,60),true)
	var miner: Unit = w.units.back()
	miner.position = Vector2(1200, 2100)
	miner.cargo = 100
	miner.order_return_refinery()
	miner._physics_process(0.5)
	check(miner.cargo == 0 and w.team_state[0].stats.ore_delivered == 100, "Allied miner returns cargo across the map")

func mouse_order(pos: Vector2, button := MOUSE_BUTTON_LEFT, drag := Vector2.ZERO, shift := false, ctrl := false) -> void:
	mouse_at_pixel(w.get_canvas_transform() * pos, button, drag, shift, ctrl)

func mouse_at_pixel(pixel: Vector2, button := MOUSE_BUTTON_LEFT, drag := Vector2.ZERO, shift := false, ctrl := false) -> void:
	var mb := InputEventMouseButton.new()
	mb.position = pixel
	mb.button_index = button
	mb.shift_pressed = shift
	mb.ctrl_pressed = ctrl
	mb.pressed = true
	mb.button_mask = 1 << (button - 1)
	get_viewport().push_input(mb, true)
	if drag != Vector2.ZERO:
		var motion := InputEventMouseMotion.new()
		motion.relative = drag
		motion.position = mb.position + drag
		motion.button_mask = mb.button_mask
		get_viewport().push_input(motion, true)
	mb.position += drag
	mb.pressed = false
	mb.button_mask = 0
	get_viewport().push_input(mb, true)

func press_key(code: Key, ctrl := false, shift := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	for down in [true, false]:
		event.pressed = down
		get_viewport().push_input(event, true)

func verify_sidebar() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	w.place_building(0, "power_plant", Vector2i(6, 62), true)
	w.place_building(0, "barracks", Vector2i(12, 62), true)
	# A captured second yard expands the roster beyond the five visible rows.
	w.place_building(0, "con_yard", Vector2i(25, 62), true, "soviet")
	await get_tree().process_frame
	await get_tree().process_frame
	var scroll: ScrollContainer = hud._pages.main.scroll
	var zoom := w.camera.zoom
	mouse_at_pixel(hud._item_slots[2].btn.get_global_rect().get_center(), MOUSE_BUTTON_WHEEL_DOWN)
	var offset := scroll.scroll_vertical
	var first: Button = hud._item_slots.front().btn
	press_key(KEY_Q)
	check(offset > 0 and scroll.scroll_vertical == offset and hud._item_slots.front().btn == first and w.camera.zoom == zoom, "Scroll over icons stays in sidebar and same tab keeps position")
	press_key(KEY_E)
	await get_tree().process_frame
	check(hud.active_tab == "infantry" and hud._pages.infantry.scroll.scroll_vertical == 0, "Infantry starts at its own top row")
	press_key(KEY_Q)
	await get_tree().process_frame
	check(hud.active_tab == "main" and scroll.scroll_vertical == offset and hud._item_slots.front().btn == first, "Returning to a longer tab restores its scroll offset")
	press_key(KEY_R)
	press_key(KEY_W)
	press_key(KEY_E)
	await get_tree().process_frame
	check(hud.active_tab == "infantry" and hud._pages.infantry.scroll.scroll_vertical == 0 and hud._item_slots.all(func(slot): return slot.def.tab == "infantry"), "Rapid tab changes keep only the last category")
	var icon: Dictionary = hud._item_slots.filter(func(slot): return slot.id == "gi")[0]
	var point: Vector2 = icon.btn.get_global_rect().get_center()
	var cash := w.get_credits(0)
	mouse_at_pixel(point, MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(w.get_item_queue_count(0, "gi") == 5 and icon.badge.text == "x5", "Shift click queues five and shows one batch count")
	w._process_queues(0.3)
	var paid := cash - w.get_credits(0)
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT)
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT, Vector2.ZERO, true)
	var active := w.get_active_queue_entry(0, "infantry")
	check(paid > 0 and active.get("paused", false) and w.get_queue_size(0, "infantry") == 1 and icon.badge.text == "暂停" and w.get_credits(0) == cash - paid, "Short batch stops at paid order without cancelling it")
	mouse_at_pixel(point, MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(not active.get("paused", true) and w.get_queue_size(0, "infantry") == 1 and active.get("paid") == paid, "Shift resume does not append unintended orders")
	w.enqueue_item(0, "engineer")
	w.enqueue_item(0, "gi")
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT, Vector2.ZERO, true)
	check(w.get_queue_size(0, "infantry") == 2 and w.get_item_queue_count(0, "engineer") == 1 and active.get("paused", false), "Bulk cancellation skips other unit types")
	w._add_to_selection(w.get_team_units(0)[0])
	press_key(KEY_0, true)
	check(w.save_match() and w.load_match(), "Paused mixed queue and group zero round trip")
	hud.bind_world(w)
	check(hud.active_tab == "main" and scroll.scroll_vertical == 0, "Binding a loaded match resets the sidebar")
	press_key(KEY_E)
	await get_tree().process_frame
	await get_tree().process_frame
	w._clear_selection()
	press_key(KEY_0)
	var soldier := w.get_team_units(0)[0]
	var dest := soldier.position + Vector2(120, 0)
	w.handle_click(dest)
	check(w.selected_entities == [soldier] and soldier.order_mode == Unit.OrderMode.MOVE, "Restored group can receive commands immediately")
	w._process_queues(2)
	check(w.get_credits(0) == cash - paid and w.get_active_queue_entry(0, "infantry").get("paused", false), "Paused batch stays frozen after load")
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT, Vector2.ZERO, true)
	check(w.get_credits(0) == cash and w.get_active_queue_entry(0, "infantry").get("id") == "engineer", "Next batch gesture refunds once and preserves unrelated order")
	w.enqueue_item(0, "gi", true)
	w.enqueue_item(0, "gi", true)
	w.enqueue_item(0, "gi", true)
	check(w.get_queue_size(0, "infantry") == 12 and not w.enqueue_item(0, "gi", true), "Bulk production respects remaining queue capacity")
	w.place_building(0, "airfield", Vector2i(18, 62), true)
	check(w.enqueue_item(0, "wing", true) and w.get_item_queue_count(0, "wing") == GameData.AIR_SLOTS and not w.enqueue_item(0, "wing", true), "Batch cannot reserve more than available aircraft slots")

	w.enqueue_item(0, "power_plant")
	w.team_state[0].credits = 37
	w._process_queues(1.0)
	var payments := 0
	for track in ["building", "infantry", "vehicle"]:
		payments += int(w.get_active_queue_entry(0, track).paid)
	check(payments == 37 and w.get_credits(0) == 0, "Three concurrent queues never overdraw the available balance")
	var engineer: Dictionary = hud._item_slots.filter(func(slot): return slot.id == "engineer")[0]
	check(engineer.badge.text == "缺资金", "Empty balance shows a production warning")
	w.add_credits(0, 1000)
	w._process_queues(0.5)
	var spent := 0
	for track in ["building", "infantry", "vehicle"]:
		var entry := w.get_active_queue_entry(0, track)
		spent += int(entry.paid)
		check(entry.paid > 0, "Queue resumes when funded · " + track)
	check(spent + w.get_credits(0) == 1037, "Resumed orders conserve total credits")
	for track in ["building", "infantry", "vehicle"]: w.cancel_queue(0, track)
	check(w.get_credits(0) == 1037, "All tracks refund only the amounts paid")

func verify_controls() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var center := Vector2(1344,1344)
	var cam := w.camera
	cam.jump_to(center)
	var anchor := center + Vector2(-180, 80)
	var pixel := w.get_canvas_transform() * anchor
	mouse_order(anchor, MOUSE_BUTTON_WHEEL_UP)
	check(cam.zoom.x > 1 and pixel.distance_to(w.get_canvas_transform() * anchor) < 0.1, "Zoom holds cursor anchor")
	var a := w.spawn_unit(0, "gi", center)
	var b := w.spawn_unit(0, "gi", center + Vector2(60, 0))
	var remote := w.spawn_unit(0, "gi", Vector2(120, 120))
	mouse_order(a.position)
	check(w.selected_entities == [a], "Mouse event position selects one unit after zoom")
	mouse_order(a.position)
	check(w.selected_entities.size() == 2 and b.selected and not remote.selected, "Double click selects only on-screen peers")
	mouse_order(b.position, MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(w.selected_entities == [a], "Shift removes selected unit")
	mouse_order(b.position, MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(a.selected and b.selected, "Shift adds an unselected peer")
	press_key(KEY_1, true)
	mouse_order(a.position)
	press_key(KEY_0, true)
	press_key(KEY_T)
	check(a.selected and b.selected and not remote.selected, "Type key selects on-screen peers")
	press_key(KEY_T)
	check(a.selected and b.selected and remote.selected, "Double type key extends to map")
	press_key(KEY_0)
	check(w.selected_entities == [a], "Group zero recalls original selection")
	hud._switch_tab("vehicle")
	var key := InputEventKey.new()
	key.keycode = KEY_Q
	key.physical_keycode = KEY_D
	key.pressed = true
	get_viewport().push_input(key, true)
	check(hud.active_tab == "main" and not a.deployed, "Logical Q opens construction without also executing physical D")
	press_key(KEY_1, false, true)
	check(w.selected_entities == [a,b], "Shift group adds members without duplicates")
	press_key(KEY_K)
	check(w.cursor_mode == BattleWorld.CursorMode.REPAIR and hud._repair_btn.button_pressed, "Repair shortcut activates sidebar tool")
	press_key(KEY_L)
	check(w.cursor_mode == BattleWorld.CursorMode.SELL and hud._sell_btn.button_pressed and not hud._repair_btn.button_pressed, "Sell replaces repair")
	press_key(KEY_L)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and not hud._sell_btn.button_pressed, "Repeated tool key cancels mode")
	mouse_order(anchor, MOUSE_BUTTON_RIGHT)
	cam.jump_to(center + Vector2(160, 0))
	press_key(KEY_1)
	check(a.selected and b.selected and cam.position == center + Vector2(160, 0), "Control group recall leaves camera in place")
	press_key(KEY_1)
	check(cam.position == (a.position + b.position) / 2.0, "Double tap centers on the group midpoint")
	mouse_order(anchor)
	mouse_order(anchor + Vector2(0, 100), MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(a.orders.size() == 1 and b.orders.size() == 1, "Shift queues a second move for both units")
	press_key(KEY_S)
	check(a.orders.is_empty() and b.orders.is_empty() and b.order_mode == Unit.OrderMode.IDLE, "Stop clears pending orders")
	mouse_order(a.position)
	mouse_order(anchor)
	check(a.order_mode == Unit.OrderMode.MOVE and a.selected, "Left click issues move without deselecting")
	mouse_order(center - Vector2(15, 15), MOUSE_BUTTON_LEFT, Vector2(115, 35))
	check(a.selected and b.selected and b.order_mode == Unit.OrderMode.IDLE, "Dragging selects without issuing a move")
	var opponent := w.spawn_unit(1, "conscript", center + Vector2(120, 0))
	mouse_order(opponent.position)
	check(a.target_entity == opponent and b.target_entity == opponent, "Left click issues group attack")
	mouse_order(anchor, MOUSE_BUTTON_LEFT, Vector2.ZERO, false, true)
	check(a.order_mode == Unit.OrderMode.ATTACK_GROUND, "Control click forces ground attack")
	w.command(KEY_A)
	mouse_order(anchor, MOUSE_BUTTON_RIGHT)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and a.selected, "Right click cancels targeting first")
	mouse_order(anchor, MOUSE_BUTTON_RIGHT)
	check(w.selected_entities.is_empty() and not a.selected, "Right click clears selection")
	var overlapping := w.spawn_unit(0, "engineer", center + Vector2(9,0))
	mouse_order(overlapping.position)
	check(w.selected_entities == [overlapping], "Nearest unit wins overlapping selection circles")
	var edge := Vector2(get_viewport().get_visible_rect().size.x - RTSCamera.SIDEBAR_WIDTH, 300)
	var inverse := w.get_canvas_transform().affine_inverse()
	var visible_unit := w.spawn_unit(0, "engineer", inverse * (edge - Vector2(35,0)))
	var hidden_unit := w.spawn_unit(0, "engineer", inverse * (edge + Vector2(35,0)))
	mouse_order(inverse * (edge - Vector2(55,15)), MOUSE_BUTTON_LEFT, Vector2(128,30))
	check(visible_unit.selected and not hidden_unit.selected and not w._box_selecting, "Drag ends at the sidebar without selecting obscured units")
	var drag := Vector2(55, -34)
	var drag_start := cam.position
	mouse_order(center, MOUSE_BUTTON_MIDDLE, drag)
	check((cam.position - drag_start).is_equal_approx(-drag / cam.zoom) and not cam._middle_dragging, "Middle drag follows screen pixels at zoom")
	cam.jump_to(center)
	mouse_order(center, MOUSE_BUTTON_RIGHT, drag)
	check((cam.position - center).is_equal_approx(-drag / cam.zoom) and visible_unit.selected, "Right drag pans without losing selection")
	mouse_order(center, MOUSE_BUTTON_RIGHT, Vector2(2, 1))
	check(w.selected_entities.is_empty(), "Right click tolerates small pointer motion")
	press_key(KEY_H)
	var yard := w.find_first_building(0, "con_yard")
	check(w.selected_entities == [yard] and Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size - Vector2(RTSCamera.SIDEBAR_WIDTH,0)).has_point(w.get_canvas_transform() * yard.position) and cam.position != center, "Home selects and moves to construction yard")
	cam.jump_to(center)
	w.enqueue_item(0, "power_plant")
	w._process_queues(30)
	w.set_cursor_mode(BattleWorld.CursorMode.PLACE_BUILDING)
	mouse_order(anchor, MOUSE_BUTTON_RIGHT)
	check(w.get_ready_building(0) == "power_plant" and w.cursor_mode == BattleWorld.CursorMode.NORMAL, "Cancel placement retains fully paid building")
	w.cancel_queue(0, "building")
	press_key(KEY_P)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL, "A building alone does not enter patrol targeting")
	w._clear_selection()
	w._add_to_selection(a)
	var held := InputEventMouseButton.new()
	held.button_index = MOUSE_BUTTON_LEFT
	held.position = w.get_canvas_transform() * anchor
	held.pressed = true
	get_viewport().push_input(held, true)
	press_key(KEY_P)
	held.pressed = false
	get_viewport().push_input(held, true)
	check(w.cursor_mode == BattleWorld.CursorMode.PATROL and not w._box_selecting and a.selected, "Mode switch cancels unfinished drag")
	press_key(KEY_G)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and a.order_mode == Unit.OrderMode.GUARD, "Guard exits patrol targeting")
	press_key(KEY_C)
	press_key(KEY_S)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and a.order_mode == Unit.OrderMode.IDLE, "Stop exits forced fire targeting")
	var plant := w.place_building(0, "power_plant", Vector2i(6, 62), true)
	w.place_building(0, "airfield", Vector2i(12, 62), true)
	w.place_building(0, "barracks", Vector2i(16, 62), true)
	var radar := hud._minimap
	var point := radar.get_global_rect().get_center() + Vector2(22, 12)
	var pan := Vector2(-16, 7)
	mouse_order(w.get_canvas_transform().affine_inverse() * point, MOUSE_BUTTON_LEFT, pan)
	check(cam.position.distance_to(radar._local_to_world(point + pan - radar.global_position)) < 1 and not radar._dragging, "Powered minimap drag pans and releases")
	mouse_order(w.get_canvas_transform().affine_inverse() * point, MOUSE_BUTTON_RIGHT)
	check(a.order_mode == Unit.OrderMode.MOVE and a.selected, "Minimap right click issues an order")
	var before_target := cam.position
	w.set_cursor_mode(BattleWorld.CursorMode.ATTACK_MOVE)
	mouse_at_pixel(point)
	check(a.order_mode == Unit.OrderMode.ATTACK_MOVE and cam.position == before_target and not radar._dragging, "Minimap targets attack move without panning")
	w.set_cursor_mode(BattleWorld.CursorMode.PATROL)
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and a.order_mode == Unit.OrderMode.ATTACK_MOVE and a.selected, "Radar right click cancels targeting only")
	press_key(KEY_S)
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
		held.button_index = button
		held.pressed = true
		get_viewport().push_input(held, true)
		check({MOUSE_BUTTON_LEFT:w._box_selecting, MOUSE_BUTTON_MIDDLE:cam._middle_dragging, MOUSE_BUTTON_RIGHT:cam._right_down}[button], "Drag starts before pause %d" % button)
		hud._set_paused(true)
		var tab_before := hud.active_tab
		press_key(KEY_Q if tab_before != "main" else KEY_R)
		check(hud.active_tab == tab_before and not w._box_selecting and not cam._middle_dragging and not cam._right_down, "Pause clears pointer gestures and locks production tabs %d" % button)
		hud._set_paused(false)
		held.pressed = false
		get_viewport().push_input(held, true)
		check(a.selected and a.order_mode == Unit.OrderMode.IDLE, "Releasing after resume issues no order %d" % button)
	held.button_index = MOUSE_BUTTON_LEFT
	held.position = point
	held.pressed = true
	get_viewport().push_input(held, true)
	check(radar._dragging, "Radar drag starts before pause")
	hud._set_paused(true)
	check(not radar._dragging, "Pause ends radar drag")
	hud._set_paused(false)
	held.pressed = false
	get_viewport().push_input(held, true)
	var old_position := cam.position
	w.sell_building(plant)
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]: mouse_order(w.get_canvas_transform().affine_inverse() * point, button)
	check(not w.is_radar_online(0) and cam.position == old_position and a.order_mode == Unit.OrderMode.IDLE, "Offline radar ignores movement and orders")
	cam.edge_scroll_enabled = false
	Input.action_press("cam_right")
	for speed in [1.0, 1.5, 2.0]:
		Engine.time_scale = speed
		cam.jump_to(center)
		cam._process(0.1 * speed)
		check(is_equal_approx((cam.position.x - center.x) * cam.zoom.x, 0.1 * RTSCamera.PAN_SPEED), "Real-time pan at %sx" % speed)
	Input.action_release("cam_right")
	cam.edge_scroll_enabled = true
	Engine.time_scale = 1.0
	for size in [Vector2(1280, 720), Vector2(1600, 900), Vector2(2560, 1080)]:
		var mid: Vector2 = size / 2
		var valid := true
		for dir in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN, Vector2.ONE]:
			var border: Vector2 = mid + dir * mid
			valid = valid and RTSCamera.edge_direction(border, size) == dir and RTSCamera.edge_direction(border + dir, size) == Vector2.ZERO and RTSCamera.edge_direction(border - dir * RTSCamera.EDGE_MARGIN, size) == Vector2.ZERO
		var view := SubViewport.new()
		view.size = Vector2i(size)
		add_child(view)
		var camera := RTSCamera.new()
		view.add_child(camera)
		camera.configure_bounds(w.battle_map.get_world_size())
		camera.jump_to(Vector2.ZERO)
		valid = valid and camera.position.is_equal_approx(mid)
		camera.jump_to(camera.world_bounds)
		valid = valid and (view.canvas_transform * camera.world_bounds).is_equal_approx(size - Vector2(RTSCamera.SIDEBAR_WIDTH, 0))
		camera.zoom = Vector2.ONE * RTSCamera.MIN_ZOOM
		camera.jump_to(Vector2.ZERO)
		if size.x - RTSCamera.SIDEBAR_WIDTH > camera.world_bounds.x * camera.zoom.x:
			valid = valid and is_equal_approx((view.canvas_transform * (camera.world_bounds / 2)).x, (size.x - RTSCamera.SIDEBAR_WIDTH) / 2)
		view.free()
		check(valid, "Scroll margins, map corners and zoom bounds at %s" % size)
	verify_move_timing()

func verify_move_timing() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	for y in range(45, 49):
		for x in range(28, 41): w.battle_map.set_tile(Vector2i(x, y), GameData.TileType.DIRT)
	var start := w.battle_map.cell_to_world(Vector2i(30, 47))
	var target := start + Vector2(256, 0)
	w.camera.jump_to(start)
	var unit := w.spawn_unit(0, "grizzly_tank", start)
	unit._hull_angle = PI / 2
	mouse_order(start)
	mouse_order(target)
	check(not w.fx._move_markers.is_empty() and w.fx._move_markers.back().pos.is_equal_approx(target), "Move marker in same input dispatch")
	unit._physics_process(1.0 / 60)
	check(unit.position.x > start.x, "Movement starts in first physics step")
	var ticks := 1
	while ticks < 60 and absf(unit._hull_angle) > 0.001:
		unit._physics_process(1.0 / 60)
		ticks += 1
	var stopped := unit.position
	press_key(KEY_S)
	for i in 12: unit._physics_process(1.0 / 60)
	check(ticks == 11 and unit.position == stopped, "Quarter turn and zero stopping drift")
	print("TIMING turn_ticks=", ticks, " drift=", stopped.distance_to(unit.position))

func verify_frame_input() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var start := w.battle_map.cell_to_world(Vector2i(30, 47))
	for x in range(28, 41): w.battle_map.set_tile(Vector2i(x,47), GameData.TileType.DIRT)
	w.camera.edge_scroll_enabled = false
	w.camera.jump_to(start)
	var unit := w.spawn_unit(0, "grizzly_tank", start)
	mouse_order(start)
	var speed := Engine.time_scale
	for factor in [1.0, 1.5, 2.0]:
		Engine.time_scale = factor
		await get_tree().physics_frame
		var before := unit.position
		mouse_order(start + Vector2(128, 0))
		mouse_order(start + Vector2(192, 0))
		await get_tree().physics_frame
		check(unit.position.x > before.x and unit.target_pos.is_equal_approx(start + Vector2(192, 0)) and unit.orders.is_empty(), "Latest click moves on the next engine physics frame at %sx" % factor)
		var stop := unit.position
		press_key(KEY_S)
		await get_tree().physics_frame
		check(unit.position == stop and unit.order_mode == Unit.OrderMode.IDLE, "Stop has no extra engine frame of movement at %sx" % factor)
	Engine.time_scale = speed

func verify_timing() -> void:
	for fps in [20, 30, 60, 120]:
		main._start_match({"map_id":"ore_valley", "seed":2026})
		var yard := w.find_first_building(0, "con_yard")
		var cash := w.get_credits(0)
		yard.hp -= 48.0
		yard.is_repairing = true
		for frame in fps: yard._process(1.0 / fps)
		check(w.get_credits(0) == cash - 12 and yard.hp == yard.max_hp and not yard.is_repairing, "Equal repair cost at %d Hz" % fps)
		var soldier := w.spawn_unit(0, "gi", Vector2(1200, 1100))
		soldier.order_attack_ground(soldier.position + Vector2(80, 0))
		for frame in 10 * fps: soldier._physics_process(1.0 / fps)
		check(w.fx._projectiles.size() == ceili(10.0 / soldier.get_active_weapon().cooldown), "Sustained attack cadence at %d Hz" % fps)
	var hq := w.find_first_building(0, "con_yard")
	var before := w.get_credits(0)
	hq.hp -= 4.0
	hq.is_repairing = true
	hq._process(1.0 / 48)
	w.save_match()
	w.load_match()
	hq = w.find_first_building(0, "con_yard")
	hq._process(3.0 / 48)
	check(hq.hp == hq.max_hp and w.get_credits(0) == before - 1, "Load preserves prepaid repair amount")
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	saved.units[0].id = "obsolete_unit"
	var file := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(saved))
	file.close()
	check(not w.load_match() and w.find_first_building(0, "con_yard") == hq and not hq.is_queued_for_deletion(), "Incompatible roster leaves current match intact")

func verify_catalog() -> void:
	const EXPECTED := {
		"both": {"main":"power_plant refinery barracks war_factory tech_center service dock", "defense":"wall", "none":"con_yard", "neutral":"oil hospital depot outpost airstrip", "infantry":"engineer guard_dog", "vehicle":"harvester mcv ferry cutter"},
		"allied": {"main":"airfield spy_satellite ore_purifier", "defense":"pillbox patriot prism_tower weather_controller chronosphere shroud_generator grand_cannon", "infantry":"gi sky_trooper tanya chrono_legion spy sniper", "vehicle":"ifv grizzly_tank mirage_tank prism_tank wing transport_heli aa_cruiser dolphin carrier tank_destroyer"},
		"soviet": {"main":"nuclear_reactor radar cloning_center", "defense":"sentry_gun flak_cannon tesla_coil nuclear_silo iron_curtain sensor", "infantry":"conscript flak_trooper tesla_trooper demolition psion desolator terrorist", "vehicle":"terror_drone flak_track rhino_tank v3_launcher tesla_tank apocalypse_tank kirov submarine squid missile_ship demo_truck"}
	}
	var seen := []
	var errors := []
	for faction in EXPECTED:
		for tab in EXPECTED[faction]:
			var catalog := GameData.UNITS if tab in ["infantry", "vehicle"] else GameData.BUILDINGS
			for id in EXPECTED[faction][tab].split(" "):
				var d: Dictionary = catalog.get(id, {})
				if id in seen or d.is_empty() or d.id != id or d.tab != tab or d.faction != faction:
					errors.append(id)
					continue
				seen.append(id)
				var producer := "con_yard"
				if tab == "infantry": producer = "barracks"
				if tab == "vehicle": producer = "airfield" if id == "wing" else "war_factory"
				if id in ["cutter", "ferry", "carrier", "submarine", "aa_cruiser", "dolphin", "squid", "missile_ship"]: producer = "dock"
				if GameData.producer_for(d) != producer: errors.append(id)
	check(errors.is_empty() and seen.size() == GameData.UNITS.size() + GameData.BUILDINGS.size(), "Exact catalog with one producer per ID %s" % [errors])
	check(GameData.COUNTRIES == {"allied":["美国", "英国", "法国", "德国", "韩国"], "soviet":["苏联", "伊拉克", "古巴", "利比亚"]}, "Nine countries mapped to their factions")

func verify_country_rosters() -> void:
	var all_items := GameData.BUILDINGS.values() + GameData.UNITS.values()
	for faction in GameData.COUNTRIES:
		for country in GameData.COUNTRIES[faction]:
			var seats := [{"country":country, "faction":faction, "side":0, "spawn":0}, {"faction":"soviet", "side":1, "spawn":1}]
			main._start_match({"map_id":"tidal_bay", "seed":2026, "seats":seats})
			var errors := []
			var starter := "gi" if faction == "allied" else "conscript"
			if not w.get_team_units(0).all(func(u): return u.entity_id == starter and u.faction == faction): errors.append("starting units")
			for d in all_items:
				if w.can_queue_item(0, d.id) != (d.id in ["power_plant", "wall"]): errors.append("start " + d.id)
			var cell := Vector2i(16, 61)
			for id in ["power_plant", "barracks", "refinery", "war_factory", "airfield" if faction == "allied" else "radar", "tech_center"]:
				w.place_building(0, id, cell, true)
				cell.x += 4
			w.place_building(0, "dock", Vector2i(12,54), true)
			var shown := []
			for tab in ["main", "defense", "infantry", "vehicle"]:
				hud._switch_tab(tab)
				for slot in hud._item_slots:
					if slot.id in shown or slot.btn.disabled: errors.append("slot " + slot.id)
					if slot.btn.get_child(0).texture != SpriteAtlas.get_icon(slot.id, faction, country): errors.append("icon " + slot.id)
					shown.append(slot.id)
			for d in all_items:
				var allowed: bool = d.tab not in ["none", "neutral"] and d.faction in ["both", faction] and d.get("country", country) == country
				if allowed != (d.id in shown) or allowed != w.can_queue_item(0, d.id): errors.append("available " + d.id)
				if not allowed and w.enqueue_item(0, d.id): errors.append("bypass " + d.id)
			var ai := SkirmishAI.new()
			ai.setup(w, 0, faction, "normal")
			for i in 12:
				for id in [ai._pick_infantry(), ai._pick_vehicle()]:
					if not w.can_queue_item(0, id): errors.append("AI " + id)
			ai.free()
			var advanced := "prism_tank" if faction == "allied" else "apocalypse_tank"
			w.enqueue_item(0, advanced)
			var lab := w.find_first_building(0, "tech_center")
			var before := w.get_credits(0)
			w._process_queues(1)
			w.sell_building(lab)
			if w.get_item_queue_count(0, advanced) != 0 or w.get_credits(0) != before + lab.cost / 2: errors.append("sold lab refund")
			for d in all_items:
				if "tech_center" in d.requires and w.enqueue_item(0, d.id): errors.append("lost tech " + d.id)
			check(errors.is_empty(), "%s roster, sidebar, national restrictions and prerequisites %s" % [country, errors])

func verify_infiltration() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false, "starting_credits":4000})
	var pos := Vector2(1104, 1440)
	var spy := w.spawn_unit(0, "spy", pos)
	var soldier := w.spawn_unit(1, "conscript", pos + Vector2(64, 0))
	var vehicle := w.spawn_unit(1, "rhino_tank", pos + Vector2(0, 64))
	w._clear_selection()
	w._add_to_selection(spy)
	w.handle_click(soldier.position)
	w.ai_commander._observe()
	check(not spy.can_target(vehicle) and spy.hidden_from(1) and spy not in w.ai_commander._contacts, "Disguise conceals a spy from regular troops and AI contacts")
	var heli := w.spawn_unit(0, "transport_heli", pos)
	w.battle_map.set_tile(w.battle_map.world_to_cell(pos), GameData.TileType.DIRT)
	check(EntityBase.Logistics.board(spy, heli) and w.save_match() and w.load_match(), "Save a disguised passenger")
	heli = w.get_team_units(0).filter(func(u): return u.entity_id == "transport_heli")[0]
	heli.trigger_deploy()
	spy = w.get_team_units(0).filter(func(u): return u.entity_id == "spy")[0]
	check(spy.disguise.id == "conscript" and spy.hidden_from(1), "Disguise survives transport and reload")
	var patrol := w.spawn_unit(1, "ifv", spy.position + Vector2(42, 0))
	check(EntityBase.Logistics.board(w.spawn_unit(1, "guard_dog", patrol.position), patrol) and not spy.hidden_from(1) and patrol.get_active_weapon().proj_type == "rocket", "Mounted dog detects disguises without losing missiles")
	patrol.trigger_deploy()
	w._remove_entity(w.get_team_units(1).filter(func(u): return u.entity_id == "guard_dog")[0])
	check(spy.hidden_from(1), "Detection ends after the dog leaves")
	check(EntityBase.Logistics.board(w.spawn_unit(1, "spy", patrol.position), patrol) and patrol.sight_range == 11, "Spy extends IFV sight")
	patrol.trigger_deploy()
	check(patrol.sight_range == 8, "IFV returns to normal sight on unload")
	var dog := w.spawn_unit(1, "guard_dog", spy.position - Vector2(18, 0))
	w.ai_commander._observe()
	check(spy in w.ai_commander._contacts and dog.can_target(spy) and not dog.can_target(heli) and not dog.can_target(w.buildings[0]), "Guard dog sees the spy and only attacks ground infantry")
	dog.order_attack(spy)
	dog._physics_process(0.05)
	check(not spy.is_alive and w.fx._projectiles.is_empty(), "Bite is a direct melee hit")
	var mine := w.place_building(1, "refinery", Vector2i(47, 22), true)
	var thief := w.spawn_unit(0, "spy", mine.position + Vector2(60, 0))
	var cash := w.get_credits(0)
	w.team_state[1].credits = 123
	thief.order_attack(mine)
	thief._physics_process(0.05)
	check(mine.team == 1 and not thief.is_alive and w.get_credits(0) == cash + 123 and w.get_credits(1) == 0, "Refinery infiltration transfers only available cash and never changes ownership")
	var lab := w.place_building(1, "tech_center", Vector2i(54, 22), true)
	var scout := w.spawn_unit(0, "spy", lab.position + Vector2(100, 0))
	scout.order_attack(lab)
	w.capture_building(lab, 0)
	scout._physics_process(0.1)
	check(scout.is_alive and scout.order_mode == Unit.OrderMode.IDLE and w.team_state[0].stolen_plans.is_empty(), "Friendly takeover cancels pending infiltration")
	w.capture_building(lab, 1)
	w.place_building(0, "barracks", Vector2i(20, 61), true)
	check(not w.can_queue_item(0, "chrono_legion") and not w.can_queue_item(0, "psion"), "No premature intelligence unlock")
	var backup := w.spawn_unit(0, "spy", pos)
	var duplicate_lab := w.place_building(1, "tech_center", Vector2i(59, 22), true)
	backup.issue(Unit.OrderMode.ATTACK_TARGET, duplicate_lab)
	backup.issue(Unit.OrderMode.ATTACK_TARGET, lab, true)
	backup.issue(Unit.OrderMode.MOVE, pos, true)
	scout.position = lab.position + Vector2(58, 0)
	scout.order_attack(lab)
	scout._physics_process(0.1)
	check(backup.is_alive and backup.order_mode == Unit.OrderMode.IDLE and backup.orders.size() == 1 and backup.orders[0].mode == Unit.OrderMode.MOVE, "A stolen blueprint cancels duplicate visits across labs and preserves movement")
	check(not scout.is_alive and w.can_queue_item(0, "psion") and not w.can_queue_item(0, "chrono_legion") and not w.can_infiltrate(0, lab), "One laboratory unlocks its own specialist once")
	check(w.enqueue_item(0, "psion") and w.save_match() and w.load_match() and w.can_queue_item(0, "psion"), "Foreign blueprint order survives reload")
	w._process_queues(30.0)
	check(w.count_unit_type(0, "psion") == 1 and w.get_item_queue_count(0, "psion") == 0, "A local barracks can train a foreign specialist")
	var other_lab := w.place_building(1, "tech_center", Vector2i(25, 65), true, "allied")
	var agent := w.spawn_unit(0, "spy", other_lab.position + Vector2(58, 0))
	agent.order_attack(other_lab)
	agent._physics_process(0.1)
	check(w.can_queue_item(0, "chrono_legion") and w.can_queue_item(0, "psion") and not w.can_queue_item(0, "prism_tank"), "The other laboratory unlocks its own infantry without granting all technology")
	var barracks := w.place_building(1, "barracks", Vector2i(32, 61), true)
	var trainer := w.spawn_unit(0, "spy", barracks.position + Vector2(0, barracks.radius + 12))
	trainer.order_attack(barracks)
	trainer._physics_process(0.1)
	check(not trainer.is_alive and not w.can_infiltrate(0, barracks), "A training blueprint can only be acquired once")
	check(w.save_match() and w.load_match() and w.enqueue_item(0, "gi"), "Training survives reload")
	w._process_queues(30.0)
	var recruit: Unit = w.units.back()
	check(recruit.entity_id == "gi" and recruit.vet_rank == 1 and recruit.xp == GameData.VETERAN_XP, "New combat infantry start as veterans")
	w.sell_building(w.find_first_building(0, "barracks"))
	check(not w.can_queue_item(0, "psion"), "Stolen plans do not replace a barracks")

func verify_sabotage_and_lock() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026})
	var plant := w.place_building(1, "power_plant", Vector2i(42, 61), true)
	var radar := w.place_building(1, "radar", Vector2i(46, 61), true)
	w.ai_commander._known_bases[Vector2(64, 64)] = 100
	check(w.is_radar_online(1) and w.can_infiltrate(0, radar), "Enemy radar is operational before infiltration")
	var reserve := w.spawn_unit(0, "spy", radar.position + Vector2(0, 48))
	reserve.issue(Unit.OrderMode.ATTACK_TARGET, radar)
	reserve.issue(Unit.OrderMode.ATTACK_TARGET, plant, true)
	reserve.issue(Unit.OrderMode.MOVE, reserve.position, true)
	w.infiltrate(w.spawn_unit(0, "spy", radar.position), radar)
	check(reserve.order_mode == Unit.OrderMode.IDLE and reserve.orders.size() == 2, "Radar sabotage cancels duplicate infiltration but keeps the power mission")
	check(not w.is_radar_online(1) and w.has_sufficient_power(1) and w.ai_commander._known_bases.is_empty(), "Radar infiltration clears intelligence without cutting power")
	w._tick_sabotage(2.0)
	w.infiltrate(w.spawn_unit(0, "spy", plant.position), plant)
	check(reserve.orders.size() == 1 and reserve.orders[0].mode == Unit.OrderMode.MOVE, "Blackout removes the queued power mission and preserves movement")
	check(not w.has_sufficient_power(1) and not w.can_infiltrate(0, plant), "Blackout cannot be extended by another spy")
	var legion := w.spawn_unit(0, "chrono_legion", Vector2(800, 800))
	legion._blink_cd = 0.5
	legion.chrono_lock = 0.2
	legion._physics_process(0.1)
	check(legion._blink_cd == 0.5, "Frozen troops cannot recharge their blink")
	legion._physics_process(0.1)
	var tank := w.spawn_unit(1, "rhino_tank", Vector2(900, 800))
	tank.order_move(Vector2(1024, 800))
	w.fire_weapon(legion, tank, legion.get_active_weapon(), legion.position)
	check(tank.chrono_slow_timer > 0 and tank.chrono_lock == 0, "Initial beam slows only")
	w.fire_weapon(legion, tank, legion.get_active_weapon(), legion.position)
	check(tank.chrono_lock > 0 and w.save_match() and w.load_match(), "Repeated hits lock the target and can be saved")
	tank = w.get_team_units(1).filter(func(u): return u.entity_id == "rhino_tank")[0]
	var before := tank.position
	tank._physics_process(0.1)
	check(tank.position == before and tank.chrono_lock > 0 and tank.order_mode == Unit.OrderMode.MOVE, "Frozen unit retains its movement order after reload")
	legion = w.get_team_units(0).filter(func(u): return u.entity_id == "chrono_legion")[0]
	var kills: int = w.team_state[0].stats.units_killed
	w.fire_weapon(legion, tank, legion.get_active_weapon(), legion.position)
	check(not tank.is_alive and w.team_state[0].stats.units_killed == kills + 1, "Third hit after reload erases the tank exactly once")
	tank = w.spawn_unit(1, "apocalypse_tank", before)
	for i in 2: w.fire_weapon(legion, tank, legion.get_active_weapon(), legion.position)
	tank._process(2.5)
	tank._physics_process(2.5)
	w.fire_weapon(legion, tank, legion.get_active_weapon(), legion.position)
	check(tank.is_alive and not tank.chrono_primed, "An expired mark restarts the sequence")
	w.fire_weapon(legion, tank, legion.get_active_weapon(), legion.position)
	check(tank.chrono_primed and w._apply_support(1, "iron_curtain", tank.position, []) and not tank.chrono_primed and tank.chrono_slow_timer == 0, "Iron curtain removes erasure marks")
	w._tick_sabotage(GameData.SABOTAGE_DURATION - 2.0)
	check(w.team_state[1].radar_jam == 0 and not w.is_radar_online(1), "Blackout outlasts the radar timer")
	w._tick_sabotage(2.0)
	check(w.is_radar_online(1), "Radar returns after both effects expire")

func verify_special_power_access() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026})
	var silo := w.place_building(1, "nuclear_silo", Vector2i(60, 20), true)
	w.place_building(1, "iron_curtain", Vector2i(65, 20), true)
	w.team_state[1].power_timers.nuclear_silo = 0.0
	w.team_state[1].power_timers.iron_curtain = 0.0
	check(not w.fire_power(1, "nuclear_silo", silo.position) and not w.fire_power(1, "iron_curtain", silo.position), "Offline powers keep their charge but cannot fire")
	w.place_building(1, "nuclear_reactor", Vector2i(60, 25), true)
	check(w.power_ready(1, "nuclear_silo") and w.power_ready(1, "iron_curtain"), "Power restoration exposes both stored charges")
	w.infiltrate(w.spawn_unit(0, "spy", silo.position), silo)
	check(not w.can_infiltrate(0, silo) and not w.power_ready(1, "nuclear_silo") and w.power_ready(1, "iron_curtain"), "Infiltrating a silo resets only the strike")
	w.place_building(0, "power_plant", Vector2i(16, 61), true)
	w.place_building(0, "chronosphere", Vector2i(20, 61), true)
	w.team_state[0].power_timers.chronosphere = 0.0
	w._clear_selection()
	var sea := w.battle_map.cell_to_world(Vector2i(35, 42))
	var cruiser := w.spawn_unit(0, "aa_cruiser", sea)
	w._add_to_selection(cruiser)
	check(not w.fire_power(0, "chronosphere", w.battle_map.cell_to_world(Vector2i(25, 64))) and w.power_ready(0, "chronosphere"), "A ship cannot warp inland")
	check(w.fire_power(0, "chronosphere", sea + Vector2(128, 0)) and cruiser.position != sea, "A surface ship can warp to open water")

	w.place_building(0, "nuclear_reactor", Vector2i(10, 54), true, "soviet")
	w.place_building(0, "nuclear_reactor", Vector2i(14, 54), true, "soviet")
	w.place_building(0, "weather_controller", Vector2i(18, 54), true)
	w.capture_building(silo, 0)
	w.capture_building(w.find_first_building(1, "iron_curtain"), 0)
	var extra := w.place_building(0, "nuclear_silo", Vector2i(22, 54), true, "soviet")
	w._process_superweapons(10.0)
	check(w.team_state[0].power_timers.nuclear_silo == GameData.SUPERWEAPON_COOLDOWN - 10, "Duplicate silos do not accelerate charging")
	w._process_superweapons(GameData.SUPERWEAPON_COOLDOWN)
	w.select_power("iron_curtain")
	w.infiltrate(w.spawn_unit(1, "spy", silo.position), silo)
	check(w.selected_power == "iron_curtain" and w.power_ready(0, "weather_controller") and not w.power_ready(0, "nuclear_silo"), "Silo sabotage preserves other targeting and strike")
	check(w.fire_power(0, "iron_curtain", silo.position) and w.power_ready(0, "chronosphere"), "Only the chosen support is consumed")
	w._process_superweapons(5.0)
	w.capture_building(extra, 1)
	check(w.team_state[0].power_timers.nuclear_silo == GameData.SUPERWEAPON_COOLDOWN - 5 and not w.power_ready(1, "nuclear_silo"), "Remaining silo keeps progress, captured silo starts empty")
	var timers: Dictionary = w.team_state[0].power_timers.duplicate()
	check(timers.size() == 4 and w.save_match() and w.load_match() and w.team_state[0].power_timers == timers, "All four independent timers survive save and load")

func verify_prism_targets() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var center := Vector2(1120, 1456)
	var source := w.spawn_unit(0, "prism_tank", center + Vector2(-220, 0))
	var target := w.spawn_unit(1, "rhino_tank", center)
	var far := w.spawn_unit(1, "rhino_tank", center + Vector2(105, 0))
	var hidden := w.spawn_unit(1, "mirage_tank", center + Vector2(-55, 0))
	hidden._set_cloaked(true)
	var friendly := w.spawn_unit(0, "grizzly_tank", center + Vector2(60, 0))
	var close: Array[Unit] = []
	for offset in [Vector2(0, 70), Vector2(0, -76), Vector2(60, 60)]:
		close.append(w.spawn_unit(1, "rhino_tank", center + offset))
	w.fire_weapon(source, target, source.def_data.weapon, source.position)
	check(target.hp < target.max_hp and close.all(func(u): return u.hp < u.max_hp), "Prism splits hit the three closest visible enemies")
	check(far.hp == far.max_hp and hidden.hp == hidden.max_hp and friendly.hp == friendly.max_hp, "Earlier spawns, hidden units and allies do not displace valid prism targets")

func verify_specialist_weapons() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var pos := Vector2(1120, 1456)
	var psion := w.spawn_unit(1, "psion", pos)
	var tank := w.spawn_unit(0, "grizzly_tank", pos + Vector2(80, 0))
	var heli := w.spawn_unit(0, "transport_heli", pos + Vector2(105, 0))
	var yard := w.find_first_building(0, "con_yard")
	w._add_to_selection(tank)
	w.control_groups[3] = [tank]
	tank.issue(Unit.OrderMode.MOVE, pos)
	check(not psion.can_target(heli) and not psion.can_target(yard) and not GameData.can_force_fire(psion.def_data.weapon), "Control excludes aircraft, ground fire and buildings")
	psion.order_attack(tank)
	psion._physics_process(0.1)
	check(tank.team == 1 and tank.controller == psion and tank.original_team == 0 and tank.faction == "allied", "Control changes allegiance and preserves production faction")
	check(tank.order_mode == Unit.OrderMode.IDLE and tank not in w.selected_entities and w.control_groups[3].is_empty(), "Transfer clears former orders, selection and groups")
	var transport := w.spawn_unit(1, "flak_track", pos)
	check(not EntityBase.Logistics.accepts(transport, psion), "A controller must release the victim before boarding")
	var demo := w.spawn_unit(1, "demolition", pos + Vector2(0, 220))
	var truck := w.spawn_unit(0, "harvester", demo.position + Vector2(26, 0))
	check(not demo.can_target(heli) and not demo.can_target(psion) and not GameData.can_force_fire(demo.def_data.weapon), "Demolition requires a ground vehicle or structure")
	demo.order_attack(truck)
	demo._physics_process(0.1)
	truck._process(0.6)
	check(truck.hp == truck.max_hp and not demo.can_target(truck) and EntityBase.Logistics.needs_service(truck), "Timed charges delay damage and cannot stack")
	check(w.save_match() and w.load_match(), "Save control link and live charge together")
	psion = w.get_team_units(1).filter(func(u): return u.entity_id == "psion")[0]
	tank = psion.controlled_unit
	demo = w.get_team_units(1).filter(func(u): return u.entity_id == "demolition")[0]
	truck = w.get_team_units(0).filter(func(u): return u.entity_id == "harvester")[0]
	check(tank.controller == psion and truck.demolition.attacker == demo and is_equal_approx(truck.demolition.left, GameData.UNITS.demolition.weapon.fuse - 0.6), "Restore both sides of control and remaining fuse")
	var bay := w.place_building(0, "service", Vector2i(37, 52), true)
	truck.position = bay.position + Vector2(48, 0)
	truck.issue(Unit.OrderMode.SEEK_SERVICE, bay)
	bay._process(0.1)
	check(truck.demolition.is_empty() and truck.hp == truck.max_hp, "Repair bay disarms a vehicle with full health")
	var site := w.place_building(0, "power_plant", Vector2i(42, 52), true)
	w.fire_weapon(demo, site, demo.def_data.weapon, demo.position)
	var engineer := w.spawn_unit(0, "engineer", site.position + Vector2(48, 0))
	engineer.order_attack(site)
	engineer._physics_process(0.1)
	check(site.demolition.is_empty() and not engineer.is_alive, "Engineer can disarm an undamaged building")
	w.fire_weapon(demo, site, demo.def_data.weapon, demo.position)
	demo.take_damage(1000, "siege", 0)
	site._process(GameData.UNITS.demolition.weapon.fuse)
	check(site.demolition.is_empty() and site.hp < site.max_hp, "Charge detonates after the planter dies")
	check(psion.trigger_deploy() and tank.team == 0 and tank.controller == null, "Voluntary release returns control to the original team")
	w.fire_weapon(psion, tank, psion.def_data.weapon, psion.position)
	tank.position += Vector2(400, 0)
	psion._physics_process(0.1)
	check(psion.controlled_unit == null and tank.team == 0, "Control ends at the signal range")
	tank.position = pos + Vector2(80, 0)
	w.fire_weapon(psion, tank, psion.def_data.weapon, psion.position)
	var pair: Array[Unit] = [psion, tank]
	check(w._apply_support(1, "chronosphere", pos + Vector2(512, 0), pair) and tank.controller == psion, "A joint transfer checks control only after both units arrive")
	var solo: Array[Unit] = [tank]
	check(w._apply_support(1, "chronosphere", pos, solo) and tank.team == 0 and psion.controlled_unit == null, "A separate transfer releases a distant victim immediately")
	psion.position = tank.position + Vector2(80, 0)
	w.fire_weapon(psion, tank, psion.def_data.weapon, psion.position)
	psion.take_damage(1000, "siege", 0)
	check(tank.team == 0 and tank.controller == null and tank.original_team == -1, "Killing the controller releases its victim")

func verify_specialist_transfers() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var pos := Vector2(1120, 1456)
	var spy := w.spawn_unit(0, "spy", pos)
	var lab := w.place_building(1, "tech_center", Vector2i(54, 22), true)
	var soldier := w.spawn_unit(1, "conscript", pos + Vector2(32, 0))
	spy.order_attack(lab)
	spy.order_attack(soldier)
	check(spy.disguise.id == "conscript" and spy.target_entity == null and spy.order_mode == Unit.OrderMode.IDLE, "Changing disguise cancels the previous infiltration")
	spy.issue(Unit.OrderMode.MOVE, pos + Vector2(96, 0))
	spy.issue(Unit.OrderMode.ATTACK_TARGET, lab, true)
	spy.issue(Unit.OrderMode.MOVE, pos, true)
	w.capture_building(lab, 0)
	check(spy.orders.size() == 1 and spy.orders[0].mode == Unit.OrderMode.MOVE and spy.is_alive, "Capture removes only the stale infiltration from the spy queue")
	var psion := w.spawn_unit(1, "psion", pos)
	var tank := w.spawn_unit(0, "grizzly_tank", pos + Vector2(80, 0))
	psion.take_control(tank)
	var drone := w.spawn_unit(0, "terror_drone", tank.position)
	drone.xp = 50.0
	drone.hp = 12.0
	check(tank.infest_with(drone) and w.save_match() and w.load_match(), "Save a controlled vehicle carrying a drone from its original team")
	psion = w.get_team_units(1).filter(func(u): return u.entity_id == "psion")[0]
	tank = psion.controlled_unit
	psion.release_control()
	var returned := w.get_team_units(0).filter(func(u): return u.entity_id == "terror_drone")
	check(tank.team == 0 and tank.parasite_team == -1 and returned.size() == 1 and returned[0].xp == 50.0 and returned[0].hp == 12.0, "Friendly drone separates without gaining health or a kill bonus")
	var car := w.spawn_unit(0, "ifv", pos)
	EntityBase.Logistics.board(w.spawn_unit(0, "chrono_legion", pos), car)
	var victim := w.spawn_unit(1, "rhino_tank", pos + Vector2(120, 0))
	check(victim.infest_with(returned[0]), "Detached drone can enter a hostile tank again")
	w.fire_weapon(car, victim, car.get_active_weapon(), car.position, 9999.0)
	check(not victim.is_alive and victim.parasite_team == -1 and w.count_unit_type(0, "terror_drone") == 0, "Mounted chrono beam removes both host and parasite")

func verify_specialist_unload() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var cell := Vector2i(35, 45)
	for x in range(-1, 2):
		for y in range(-1, 2): w.battle_map.set_tile(cell + Vector2i(x, y), GameData.TileType.DIRT)
	var pos := w.battle_map.cell_to_world(cell)
	var car := w.spawn_unit(0, "ifv", pos)
	var tank := w.spawn_unit(1, "rhino_tank", pos + Vector2(96, 0))
	check(EntityBase.Logistics.board(w.spawn_unit(0, "psion", pos), car), "Control specialist boards the vehicle")
	car.take_control(tank)
	check(tank.controller == car and tank.team == 0, "Mounted control takes a hostile tank")
	EntityBase.Logistics.unload(car)
	var riders := w.get_team_units(0).filter(func(u): return u.entity_id == "psion")
	check(tank.team == 1 and tank.controller == null and car.get_active_weapon().proj_type == "rocket", "Unloading restores the tank and the original launcher")
	check(riders.size() == 1 and car._fire_cd > 0 and is_equal_approx(riders[0]._fire_cd, car._fire_cd), "Control release cooldown follows the dismounted passenger")
	var demo := w.spawn_unit(0, "demolition", pos)
	var drone := w.spawn_unit(1, "terror_drone", pos)
	var truck := w.spawn_unit(0, "mcv", pos)
	w.fire_weapon(demo, truck, demo.def_data.weapon, demo.position)
	check(truck.demolition.is_empty(), "A friendly vehicle cannot receive a timed charge")
	drone.plant_charge(demo, demo.def_data.weapon.damage)
	check(not truck.infest_with(drone) and not drone.demolition.is_empty(), "Infestation cannot discard a timed charge")
	drone.disarm()
	drone._fire_cd = drone.def_data.weapon.cooldown
	check(not truck.infest_with(drone) and drone.is_alive, "A drone cannot infest while its attack is cooling down")
	drone._fire_cd = 0.0
	check(truck.infest_with(drone) and not truck.deployment_available(), "An infested construction vehicle cannot evade its parasite by deploying")
	EntityBase.Logistics.board(w.spawn_unit(0, "engineer", pos), car)
	car.issue(Unit.OrderMode.SERVICE, truck)
	car._physics_process(0.05)
	check(truck.parasite_team < 0 and truck.deployment_available(), "Repair vehicle clears the parasite and restores deployment")
	var site := w.place_building(1, "power_plant", Vector2i(52, 24), true)
	site.plant_charge(demo, demo.def_data.weapon.damage)
	w.capture_building(site, 0)
	check(site.demolition.is_empty(), "A charge is disarmed immediately when its team captures the site")

func verify_naval_weapons() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var sea := w.battle_map.cell_to_world(Vector2i(35, 42))
	var sub := w.spawn_unit(1, "submarine", sea)
	var air_defense := w.spawn_unit(0, "aa_cruiser", sea + Vector2(80, 0))
	var carrier := w.spawn_unit(0, "carrier", sea + Vector2(170, 0))
	var aircraft := w.spawn_unit(1, "kirov", sea)
	check(sub.hidden_from(0) and not air_defense.can_target(sub) and air_defense.can_target(aircraft), "Ordinary surface ships cannot detect submarines and air defense is air-only")
	check(not sub.can_travel_to(w.battle_map.cell_to_world(Vector2i(35, 60))) and not EntityBase.Logistics.can_carry("ferry", sub.def_data), "Submarines cannot drive over land or board a transport")
	var destroyer := w.spawn_unit(0, "cutter", sea - Vector2(96, 0))
	check(not sub.hidden_from(0) and destroyer.can_target(sub) and not carrier.can_target(sub), "Sonar reveals a contact but only anti-submarine weapons engage")
	destroyer.chrono_lock = 1.0
	check(sub.hidden_from(0), "A frozen detector loses sonar contact")
	destroyer.chrono_lock = 0.0
	destroyer.order_attack(sub)
	destroyer._physics_process(0.05)
	check(w.fx._projectiles.size() == 1 and w.fx._projectiles[0].type == "depth_charge", "Destroyer switches from shell to depth charge")
	w.fx._update_projectiles(1.0)
	var health := sub.hp
	w.apply_area_damage(sea, 60, 200, "cannon", 0)
	check(health < sub.max_hp and sub.hp == health, "Ordinary splash does not bypass underwater targeting")
	w.fire_weapon(destroyer, sub, destroyer.get_active_weapon(sub), destroyer.position)
	w.fx._update_projectiles(0.1)
	check(w.fx._projectiles.size() == 1 and is_equal_approx(w.fx._projectiles[0].pos.distance_to(destroyer.position), GameData.UNITS.cutter.depth_charge.speed * 0.1), "Depth charges travel at the configured underwater speed")
	destroyer.chrono_lock = 1.0
	w.fx._update_projectiles(1.0)
	check(w.fx._projectiles.is_empty() and sub.hp == health, "A submerged contact lost before impact cannot be tracked through concealment")
	destroyer.chrono_lock = 0.0
	check(sub.can_target(destroyer) and not sub.can_target(aircraft) and not sub.can_target(w.buildings[0]), "Torpedoes require a naval target")
	var beached := w.spawn_unit(0, "ferry", w.battle_map.cell_to_world(Vector2i(35, 60)))
	check(not sub.can_target(beached), "A beached amphibious transport cannot be hit by a torpedo")
	var shore := beached.position
	beached.position = sea + Vector2(50, 0)
	w.fire_weapon(sub, beached, sub.get_active_weapon(), sea)
	beached.position = sea + Vector2(120, 0)
	w.fx._update_projectiles(0.2)
	check(w.fx._projectiles.size() == 1 and is_equal_approx(w.fx._projectiles[0].pos.distance_to(sea), GameData.UNITS.submarine.weapon.speed * 0.2), "Torpedo follows a receding ship at its configured speed")
	beached.position = shore
	w.fx._update_projectiles(1.0)
	check(beached.hp == beached.max_hp, "A transport that beaches before impact escapes an incoming torpedo")
	var dolphin := w.spawn_unit(0, "dolphin", sea - Vector2(40, 0))
	var squid := w.spawn_unit(1, "squid", air_defense.position - Vector2(20, 0))
	dolphin.order_attack(sub)
	dolphin._physics_process(0.05)
	squid.order_attack(air_defense)
	squid._physics_process(0.05)
	check(sub.sonar_mark > 0 and air_defense.get_speed_mult() < 1.0, "Sonar marks a submerged target and tentacles slow a ship")
	squid.order_stop()
	check(air_defense.gripped_by == null and air_defense.grip_left == 0.0, "Stopping the squid releases its victim before the next physics tick")
	squid.order_attack(air_defense)
	squid._fire_cd = 0.0
	squid._physics_process(0.05)
	destroyer.position -= Vector2(512, 0)
	dolphin.position -= Vector2(512, 0)
	check(not sub.hidden_from(0) and w.save_match() and w.load_match(), "Mark keeps a contact after the detector leaves")
	sub = w.get_team_units(1).filter(func(u): return u.entity_id == "submarine")[0]
	air_defense = w.get_team_units(0).filter(func(u): return u.entity_id == "aa_cruiser")[0]
	check(sub.sonar_mark > 0 and air_defense.grip_left > 0, "Reload preserves temporary naval effects")
	squid = w.get_team_units(1).filter(func(u): return u.entity_id == "squid")[0]
	dolphin = w.get_team_units(0).filter(func(u): return u.entity_id == "dolphin")[0]
	dolphin.position = squid.position - Vector2(48, 0)
	w.fire_weapon(dolphin, squid, dolphin.get_active_weapon(squid), dolphin.position)
	check(air_defense.grip_left == 0 and air_defense.gripped_by == null, "Sonar breaks a saved grip immediately")
	dolphin.position -= Vector2(512, 0)
	sub.order_move(sea + Vector2(320, 0))
	for i in 50: sub._physics_process(0.05)
	air_defense._physics_process(1.5)
	check(sub.hidden_from(0) and air_defense.get_speed_mult() == 1.0, "Naval effects expire")
	w.fx.clear_all()
	carrier = w.get_team_units(0).filter(func(u): return u.entity_id == "carrier")[0]
	var ship := w.spawn_unit(1, "missile_ship", sea + Vector2(310, 0))
	w.fire_weapon(ship, carrier, ship.get_active_weapon(), ship.position)
	check(w.fx._projectiles.size() == 2 and w.fx.intercept(air_defense, air_defense.get_active_weapon()) and w.fx._projectiles.size() == 1, "A defensive shot intercepts one round of a two-missile salvo")
	w.fx._update_projectiles(2.0)
	check(carrier.hp < carrier.max_hp, "Unintercepted missile inflicts damage")
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	w.fx._update_projectiles(1.0)
	check(ship.hp < ship.max_hp and w.fx.sortie_phase(carrier) == "air_return" and w.fx._projectiles.is_empty(), "Carrier strike changes to a recovery flight after one impact")
	var plane := w.fx.planes[carrier]
	w.apply_area_damage(plane.position, 30, 25, "rocket", 1, ship, true, false, true)
	check(plane.hp == 50 and plane.returning, "Anti-air splash damages a returning aircraft")
	check(w.save_match() and w.load_match(), "Reload with a returning carrier sortie")
	ship = w.get_team_units(1).filter(func(u): return u.entity_id == "missile_ship")[0]
	carrier = w.get_team_units(0).filter(func(u): return u.entity_id == "carrier")[0]
	health = ship.hp
	check(w.fx.planes[carrier].hp == 50, "Reload preserves carrier aircraft damage")
	carrier.position += Vector2(12, 0)
	w.fx._update_projectiles(2.0)
	check(not w.fx.has_sortie(carrier) and ship.hp == health, "Recovery is never a second strike")
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	w.fx._update_projectiles(0.25)
	carrier.order_stop()
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	check(w.fx.planes.size() == 1 and w.fx.sortie_phase(carrier) == "air_return", "Stop recalls the aircraft and blocks a second launch during recovery")
	w.fx._update_projectiles(1.0)
	check(not w.fx.has_sortie(carrier) and ship.hp == health, "A recalled aircraft never drops its payload")
	var tank := w.spawn_unit(1, "apocalypse_tank", sea)
	var heli := w.spawn_unit(0, "transport_heli", sea + Vector2(100, 0))
	check(tank.get_active_weapon(heli).proj_type == "rocket" and tank.get_active_weapon(carrier).proj_type == "dual_shell", "Tank chooses anti-air missiles or twin ground guns")
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	w.fx.recall_sortie(carrier)
	var aa := tank.get_active_weapon(heli)
	for distance in [120, 40]:
		w.fx.spawn_projectile(sea, null, sea + Vector2(distance, 0), GameData.UNITS.missile_ship.weapon, 0)
	check(w.fx.intercept(tank, aa) and w.fx.has_sortie(carrier) and w.fx._projectiles[0].end == sea + Vector2(120, 0), "Intercept the earliest impact before a returning aircraft or later missile")
	check(w.fx.intercept(tank, aa) and w.fx.has_sortie(carrier), "Remaining missile takes priority over recovery")
	check(w.fx.intercept(tank, aa) and not w.fx.has_sortie(carrier), "Recovery remains interceptable after threats clear")
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	tank._physics_process(0.05)
	check(not w.fx.has_sortie(carrier) and tank._fire_cd > 0, "Secondary anti-air weapon intercepts a carrier sortie")
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	w.fx._update_projectiles(0.25)
	w._remove_entity(ship)
	w.fx._update_projectiles(0.05)
	check(w.fx.sortie_phase(carrier) == "air_return", "Strike aborts when its target disappears")
	w.fx._update_projectiles(1.0)
	check(not w.fx.has_sortie(carrier), "Aborted aircraft return to the carrier")
	var missile_center: Vector2 = tank.position + Vector2.UP * (aa.range - 1.0)
	w.fx.spawn_projectile(missile_center - Vector2(80, 0), null, missile_center + Vector2(80, 0), GameData.UNITS.missile_ship.weapon, 0)
	w.fx._update_projectiles(w.fx._projectiles[0].dur * 0.5)
	check(w.fx.intercept(tank, aa), "A missile at the horizontal range limit remains interceptable at the top of its arc")
	var ground_hp := carrier.hp
	w.apply_area_damage(carrier.position, 100, 80, "rocket", 1, tank, true, false, true)
	check(heli.hp < heli.max_hp and carrier.hp == ground_hp, "Anti-air splash does not damage surface targets")
	heli.position = carrier.position
	for id in ["flak_trooper", "flak_track", "cutter"]:
		var gunner := w.spawn_unit(1, id, sea)
		var flak := gunner.get_active_weapon(heli)
		var shell := gunner.get_active_weapon(carrier)
		check(flak.proj_type == "flak" and flak.air_only and not heli.can_be_hit_by(shell), "%s selects the right ammunition for each layer" % id)
		health = heli.hp
		w.fire_weapon(gunner, heli, flak, gunner.position)
		w.fx._update_projectiles(1.0)
		check(heli.hp < health and carrier.hp == ground_hp, "%s fires above surface ships without ground splash" % id)
	health = tank.hp
	w.fire_weapon(carrier, tank, carrier.get_active_weapon(tank), carrier.position)
	check(w.fx.has_sortie(carrier), "Carrier launches before sinking")
	w._remove_entity(carrier)
	w.fx._update_projectiles(1.0)
	check(w.fx.planes.is_empty() and w.fx._projectiles.is_empty() and tank.hp == health, "A lost carrier cannot complete an outstanding strike")

func verify_fleet_screen() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "enemy_faction":"allied", "player_faction":"soviet", "fog_enabled":false})
	var ai := w.ai_commander
	var sea := w.battle_map.cell_to_world(Vector2i(35, 42))
	var carrier := w.spawn_unit(1, "carrier", sea)
	var destroyer := w.spawn_unit(1, "cutter", sea + Vector2(64, 0))
	var cruiser := w.spawn_unit(1, "aa_cruiser", sea - Vector2(224, 0))
	var sub := w.spawn_unit(0, "submarine", sea + Vector2(128, 0))
	var aircraft := w.spawn_unit(0, "kirov", sea + Vector2(0, 96))
	carrier.order_attack_move(sea + Vector2(320, 0))
	ai._observe()
	ai._coordinate_fleet(w.get_team_units(1))
	check(destroyer.order_mode == Unit.OrderMode.PATROL and destroyer.target_entity == sub, "Sonar escort patrols ahead and selects the submerged threat")
	check(cruiser.order_mode == Unit.OrderMode.ATTACK_MOVE and cruiser.target_entity == aircraft and cruiser.target_pos.distance_to(carrier.position) <= GameData.TILE_SIZE, "Air escort closes on the carrier and tracks aircraft")
	var endpoint := destroyer.target_pos
	destroyer.position = endpoint
	ai._coordinate_fleet(w.get_team_units(1))
	check(destroyer.order_mode == Unit.OrderMode.PATROL and destroyer.target_pos == endpoint, "Fleet planning preserves the active patrol leg")
	var ferry := w.spawn_unit(1, "ferry", sea + Vector2(320, 0))
	EntityBase.Logistics.board(w.spawn_unit(1, "gi", ferry.position), ferry)
	var beach := w.battle_map.cell_to_world(Vector2i(45, 49))
	ai._crossing = {"enemy":0, "pickup":sea, "landing":beach, "goal":beach, "outbound":true, "deadline":0.0}
	ferry.order_move(beach)
	ai._coordinate_fleet(w.get_team_units(1))
	check(destroyer.order_mode == Unit.OrderMode.ATTACK_MOVE and destroyer.target_pos == ferry.position + Vector2(0, 64), "Loaded outbound transport receives the forward escort")
	check(ferry.order_mode == Unit.OrderMode.MOVE and ferry.target_pos == beach, "Escort planning preserves the transport route")
	var dolphin := w.spawn_unit(1, "dolphin", ferry.position - Vector2(96, 0))
	var squid := w.spawn_unit(0, "squid", ferry.position - Vector2(24, 0))
	squid.order_attack(ferry)
	squid._physics_process(0.05)
	ai._coordinate_fleet(w.get_team_units(1))
	check(ferry.gripped_by == squid and dolphin.target_entity == squid, "Dolphin prioritizes a squid gripping a loaded transport")
	dolphin._physics_process(0.05)
	check(ferry.gripped_by == null and ferry.target_pos == beach and ferry.passengers.size() == 1, "Rescue preserves the loaded ferry's landing order")
	var fleet: Array[Unit] = [ferry]
	ai._pause_crossing(fleet, w.get_team_units(1))
	check(destroyer.order_mode == Unit.OrderMode.IDLE and ferry.passengers.size() == 1, "Blocked crossing releases the escort without unloading")
	ai._coordinate_fleet(w.get_team_units(1))
	check(cruiser.target_pos.distance_to(carrier.position) <= GameData.TILE_SIZE, "Cruiser resumes carrier defense after convoy cancellation")

func verify_shipyard() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var map := w.battle_map
	var origin := Vector2i(23, 60)
	for y in range(-4, 5):
		for x in range(-4, 5): map.set_tile(origin + Vector2i(x, y), GameData.TileType.DIRT)
	var slip := origin + Vector2i.UP
	map.set_tile(slip, GameData.TileType.WATER)
	var dock := w.place_building(0, "dock", origin, true)
	var ferry := w.spawn_unit(0, "ferry", map.cell_to_world(slip))
	var cash := w.get_credits(0)
	w.enqueue_item(0, "cutter")
	w._process_queues(60)
	check(w.count_unit_type(0, "cutter") == 0 and w.get_active_queue_entry(0, "vehicle").progress == 1.0, "A ship waits at the occupied slip")
	var blocked := slip + Vector2i(0, -2)
	map.set_tile(blocked, GameData.TileType.WATER)
	w._process_queues(1)
	check(w.count_unit_type(0, "cutter") == 0, "Shipyard cannot launch across a strip of land")
	map.set_tile(slip + Vector2i.UP, GameData.TileType.WATER)
	w._process_queues(1)
	var ship: Unit = w.units.back()
	check(ship.entity_id == "cutter" and ship.position != ferry.position and w.get_credits(0) == cash - GameData.UNITS.cutter.cost, "Opening the channel releases the ship with no second payment")
	var garage := w.place_building(0, "service", origin + Vector2i(4, 0), true)
	ship.hp -= 64
	ship.position = map.cell_to_world(blocked)
	check(not EntityBase.Logistics.can_service(garage, ship) and w.dispatch_unit_repair(ship.position) and ship.target_entity == dock, "Repair command finds a reachable water berth instead of a land garage")
	ferry.position = map.cell_to_world(origin + Vector2i(4, 3))
	for i in 30: ship._physics_process(0.05)
	dock._process(1.0)
	check(dock.servicing_count == 1 and ship.hp == ship.max_hp - 32, "Damaged warship enters service at its own port")
	w.capture_building(dock, 1)
	ship._physics_process(0.05)
	dock._process(1.0)
	check(ship.order_mode == Unit.OrderMode.IDLE and ship.hp == ship.max_hp - 32, "Captured port stops repair")

func verify_airlift() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false, "enemy_faction":"allied"})
	var map := w.battle_map
	var pickup := Vector2i(35, 60)
	var landing := Vector2i(35, 25)
	for center in [pickup, landing]:
		for y in range(-3, 4):
			for x in range(-3, 4): map.set_tile(center + Vector2i(x, y), GameData.TileType.DIRT)
	var heli := w.spawn_unit(0, "transport_heli", map.cell_to_world(pickup))
	var tank := w.spawn_unit(0, "grizzly_tank", heli.position)
	check(not EntityBase.Logistics.accepts(heli, tank), "A helicopter cannot lift armor")
	for i in heli.capacity:
		var rider := w.spawn_unit(0, "gi", heli.position)
		rider.issue(Unit.OrderMode.BOARD, heli)
		rider._physics_process(0.05)
	check(heli.passengers.size() == 5 and not EntityBase.Logistics.accepts(heli, w.spawn_unit(0, "engineer", heli.position)), "Five infantry seats are enforced")
	heli.position = map.cell_to_world(Vector2i(35, 42))
	check(not heli.trigger_deploy() and w.save_match() and w.load_match(), "No unloading over water, save while in transit")
	heli = w.get_team_units(0).filter(func(u): return u.entity_id == "transport_heli")[0]
	heli.position = map.cell_to_world(landing)
	var count := w.count_unit_type(0, "gi")
	check(heli.trigger_deploy() and heli.passengers.is_empty() and w.count_unit_type(0, "gi") == count + 5, "The saved squad disembarks on the far shore")
	var ai := w.ai_commander
	var home := map.cell_to_world(landing)
	var beach := map.cell_to_world(pickup)
	var transport := w.spawn_unit(1, "transport_heli", home)
	for i in 3: w.spawn_unit(1, "gi", home + Vector2(0, i * 12))
	ai._crossing = {"enemy":0, "pickup":home, "landing":beach, "goal":beach + Vector2(64, 0), "deadline":0.0, "outbound":false}
	ai._manage_airlift()
	var incoming := EntityBase.Logistics.incoming(transport, 1)
	check(not incoming.is_empty() and incoming.size() <= transport.capacity and incoming.size() < w.count_unit_type(1, "gi"), "AI leaves defenders while boarding")
	for rider in incoming:
		rider.position = home
		rider._physics_process(0.05)
	ai._manage_airlift()
	check(transport.target_pos == beach and transport.path.size() == 1, "AI airlift takes a direct flight across the water")
	var escort := w.spawn_unit(1, "transport_heli", home)
	EntityBase.Logistics.board(w.spawn_unit(1, "gi", home), escort)
	ai._manage_airlift()
	check(escort.order_mode == Unit.OrderMode.MOVE and escort.target_pos != transport.target_pos, "Loaded helicopters reserve distinct landing points")
	transport.position = beach
	ai._manage_airlift()
	check(transport.passengers.is_empty() and transport.target_pos == home, "AI returns the empty helicopter after unloading")

func verify_ground_production() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":"allied"})
	var factory := w.place_building(0, "war_factory", Vector2i(24, 66), true)
	var exits := EntityBase.Logistics.exit_cells(factory)
	for cell in exits: w.battle_map.set_tile(cell, GameData.TileType.WATER)
	var before := w.count_unit_type(0, "ifv")
	var balance := w.get_credits(0) - int(GameData.UNITS.ifv.cost)
	w.enqueue_item(0, "ifv")
	w._process_queues(60)
	check(w.get_queue_size(0, "vehicle") == 1 and w.get_credits(0) == balance and w.count_unit_type(0, "ifv") == before, "Blocked factory keeps the paid order")
	w.battle_map.set_tile(exits[0], GameData.TileType.DIRT)
	var point := w.battle_map.cell_to_world(exits[0])
	var blocker := w.spawn_unit(0, "grizzly_tank", point)
	w._process_queues(1)
	check(w.get_queue_size(0, "vehicle") == 1, "Occupied exit blocks production")
	blocker.position += Vector2(0, 96)
	w._process_queues(1)
	check(w.get_queue_size(0, "vehicle") == 0 and w.get_credits(0) == balance and w.units.back().position == point and w.count_unit_type(0, "ifv") == before + 1, "Clearing the exit delivers exactly one vehicle without a second charge")

func verify_special_buildings() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":true})
	var power := w.place_building(0, "power_plant", Vector2i(20, 66), true)
	w.place_building(0, "airfield", Vector2i(24, 66), true)
	check(w.is_radar_online(0) and not w.roster_allows(0, GameData.BUILDINGS.radar), "Air command supplies allied radar without a second radar building")
	w.place_building(0, "ore_purifier", Vector2i(28, 66), true)
	var delivered: int = w.team_state[0].stats.get("ore_delivered", 0)
	check(w.deliver_ore(0, 400) == 500, "Ore purifier increases delivery income")
	var purifier := w.place_building(0, "ore_purifier", Vector2i(32, 66), true)
	check(w.deliver_ore(0, 400) == 500 and w.team_state[0].stats.ore_delivered == delivered + 800 and w.add_credits(0, 100) == 100, "Two purifiers do not stack or inflate cargo and non-mining income")
	w.capture_building(purifier, 1)
	check(w.team_state[0].stats.ore_bonus == 200 and not purifier.is_powered(), "Previous owner retains earned bonuses, new owner needs power")
	w.sell_building(power)
	check(not w.is_radar_online(0) and w.deliver_ore(0, 400) == 400, "Low power suspends radar and ore processing")
	w.place_building(0, "power_plant", Vector2i(20, 66), true)
	w.place_building(0, "power_plant", Vector2i(16, 66), true)
	w.place_building(0, "spy_satellite", Vector2i(20, 60), true)
	var shield_power := w.place_building(1, "power_plant", Vector2i(60, 20), true)
	w.deliver_ore(1, 400)
	check(w.team_state[1].stats.ore_bonus == 100 and w.team_state[0].stats.ore_bonus == 200, "Restored power grants the next bonus only to the current owner")
	var shield := w.place_building(1, "shroud_generator", Vector2i(55, 20), true, "allied")
	var edge := w.place_building(1, "power_plant", shield.grid_origin + Vector2i(0, 8), true)
	check(not w.fog_of_war.is_world_visible(shield.position) and not edge.visible, "A building centered on the shroud edge stays hidden despite an exposed corner")
	w.sell_building(edge)
	var scout := w.spawn_unit(0, "sky_trooper", shield.position)
	w._update_fog()
	check(w.fog_of_war.is_world_visible(shield.position), "A nearby observer restores direct vision")
	scout.position = w.find_first_building(0, "con_yard").position
	w._update_fog()
	check(not w.fog_of_war.is_world_visible(shield.position), "Shroud removes map memory after the scout leaves")
	w.sell_building(shield_power)
	check(w.fog_of_war.is_world_visible(shield.position), "A disabled shroud no longer blocks a satellite")
	var depot := w.find_first_building(GameData.Team.NEUTRAL, "depot")
	w.spawn_unit(1, "kirov", depot.position + Vector2(60, 0))
	depot._process(0.1)
	check(w.fx._projectiles.is_empty(), "Neutral outpost remains silent")
	w.capture_building(depot, 0)
	depot._process(0.1)
	check(w.fx._projectiles.size() == 1 and w.fx._projectiles[0].type == "rocket", "Captured outpost defends against aircraft")

	main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":"soviet", "enemy_faction":"allied"})
	w.place_building(0, "power_plant", Vector2i(16, 66), true)
	power = w.place_building(0, "power_plant", Vector2i(20, 66), true)
	w.place_building(0, "barracks", Vector2i(24, 66), true)
	var first := w.place_building(0, "cloning_center", Vector2i(28, 66), true)
	var second := w.place_building(0, "cloning_center", Vector2i(32, 66), true)
	var sensor := w.place_building(0, "sensor", Vector2i(36, 66), true)
	for center in [first, second]:
		for cell in EntityBase.Logistics.exit_cells(center): w.battle_map.set_tile(cell, GameData.TileType.DIRT)
	var rally := w.battle_map.cell_to_world(EntityBase.Logistics.exit_cells(first)[0])
	w._clear_selection()
	w._add_to_selection(first)
	check(w._try_order(rally, null, false) and first.rally_point == rally and second.rally_point != rally, "Each cloning center has its own rally point")
	var initial := w.count_unit_type(0, "conscript")
	var credits := w.get_credits(0)
	var built: int = w.team_state[0].stats.units_built
	w.enqueue_item(0, "conscript")
	w._process_queues(60)
	check(w.count_unit_type(0, "conscript") == initial + 2 and w.get_credits(0) == credits - GameData.UNITS.conscript.cost and w.team_state[0].stats.units_built == built + 2, "One paid order produces one additional infantryman regardless of center count")
	check(w.units.back().target_pos == rally, "Clone uses the producing center's rally point")
	w._clear_selection()
	w.handle_click(second.position)
	check(not second.is_primary, "Inspecting a cloning center keeps the existing primary")
	w.handle_click(second.position)
	second.rally_point = w.battle_map.cell_to_world(EntityBase.Logistics.exit_cells(second)[0])
	w.enqueue_item(0, "conscript")
	w._process_queues(60)
	initial += 2
	check(second.is_primary and not first.is_primary and w.units.back().target_pos == second.rally_point, "Selecting a different cloning center redirects the next clone")
	var enemy := w.spawn_unit(1, "grizzly_tank", sensor.position + Vector2(512, 0))
	enemy.order_attack(sensor)
	check(w.incoming_orders(sensor).size() == 1, "Sensor detects a distant attack aimed inside its radius")
	enemy.order_stop()
	check(w.incoming_orders(sensor).is_empty(), "A cancelled attack clears its warning")
	enemy.issue(Unit.OrderMode.PATROL, sensor.position + Vector2(0, 64))
	check(w.incoming_orders(sensor).size() == 1, "Sensor tracks the current patrol leg")
	var leader := w.spawn_unit(1, "grizzly_tank", sensor.position + Vector2(96, 0))
	enemy.issue(Unit.OrderMode.FOLLOW, leader)
	check(w.incoming_orders(sensor).has(w.battle_map.world_to_cell(leader.position)), "Follow warnings use the leader's live position")
	enemy.order_move(sensor.position + Vector2(0, 64))
	w.sell_building(power)
	w.enqueue_item(0, "conscript")
	w._process_queues(60)
	check(w.incoming_orders(sensor).is_empty() and w.count_unit_type(0, "conscript") == initial + 3, "Low power disables warnings and cloning without losing the paid soldier")
	w.capture_building(second, 1)
	for cell in EntityBase.Logistics.exit_cells(first): w.battle_map.set_tile(cell, GameData.TileType.CLIFF)
	w.enqueue_item(0, "conscript")
	w._process_queues(60)
	check(first.is_powered() and w.count_unit_type(0, "conscript") == initial + 4, "A blocked exit and a captured center cannot provide another clone")

func verify_producer_capture() -> void:
	for faction in ["allied", "soviet"]:
		var other := "soviet" if faction == "allied" else "allied"
		var foreign_inf := "conscript" if other == "soviet" else "gi"
		var foreign_vehicle := "rhino_tank" if other == "soviet" else "grizzly_tank"
		var native_vehicle := "grizzly_tank" if faction == "allied" else "rhino_tank"
		main._start_match({"player_faction":faction, "enemy_faction":other, "map_id":"ore_valley", "seed":2026, "fog_enabled":false, "starting_credits":20000})
		w.place_building(0, "barracks", Vector2i(10,60), true)
		var native := w.place_building(0, "war_factory", Vector2i(14,60), true)
		w.place_building(0, "refinery", Vector2i(19,60), true)
		var barracks := w.place_building(1, "barracks", Vector2i(55,21), true)
		var factory := w.place_building(1, "war_factory", Vector2i(60,21), true)
		var rally := barracks.rally_point
		barracks.rally_point = native.position
		w.capture_building(barracks, 0)
		check(barracks.rally_point == rally, "Captured barracks drops previous owner's rally point")
		check(w.enqueue_item(0, foreign_inf) and not w.enqueue_item(0, foreign_vehicle) and not w.production_roster(0, "vehicle").has(foreign_vehicle), "Captured barracks unlocks infantry only for " + faction)
		w._process_queues(60)
		var infantry := w.units.back() as Unit
		check(infantry.entity_id == foreign_inf and infantry.team == 0 and infantry.faction == other and infantry.position.distance_to(barracks.position) < 150, "Foreign infantry exits the correct barracks")
		var lab := w.place_building(1, "tech_center", Vector2i(65,21), true)
		var advanced := "apocalypse_tank" if other == "soviet" else "prism_tank"
		w.capture_building(lab, 0)
		check(not w.can_queue_item(0, advanced), "A captured lab cannot replace the foreign factory")
		w.capture_building(factory, 0)
		var before := w.get_credits(0)
		check(w.enqueue_item(0, advanced), "Captured lab and factory enable advanced production")
		w._process_queues(1.0)
		w.capture_building(lab, 1)
		check(w.get_credits(0) == before and w.get_queue_size(0, "vehicle") == 0 and not w.can_queue_item(0, advanced), "Losing the last lab refunds an advanced order")
		w.handle_click(barracks.position)
		w.handle_click(barracks.position)
		w.handle_click(factory.position)
		w.handle_click(factory.position)
		var ai := SkirmishAI.new()
		ai.setup(w, 0, faction, "normal")
		check(GameData.UNITS[ai._pick_vehicle()].faction == other and GameData.UNITS[ai._pick_infantry()].faction == other, "AI follows captured primary facilities")
		ai.free()
		hud._switch_tab("vehicle")
		var miner_name := "武装采矿车" if other == "soviet" else "超时空采矿车"
		check(hud._item_slots.any(func(slot): return slot.id == "harvester" and slot.def.name == miner_name) and w.enqueue_item(0, "harvester"), "Shared variant matches selected factory")
		w.handle_click(native.position)
		w.handle_click(native.position)
		hud._refresh_hud()
		check(hud._item_slots.any(func(slot): return slot.id == "harvester" and slot.def.name == miner_name and slot.btn.get_child(0).texture == SpriteAtlas.get_icon("harvester", other)), "Queued variant keeps its icon and name")
		w._process_queues(60)
		var miner := w.units.back() as Unit
		check(miner.faction == other and miner.display_name == miner_name and miner.position.distance_to(factory.position) < 180, "Primary switch preserves queued variant and exit")
		w._clear_selection()
		w._add_to_selection(miner)
		hud._refresh_hud()
		check(hud._selection_title.text.contains(miner_name) and miner._hull_sprite.texture == SpriteAtlas.get_unit_hull("harvester", other) and miner.get_active_weapon().is_empty() == (other == "allied"), "Miner selection, sprite and ability agree with source")
		var cash := w.get_credits(0)
		w.enqueue_item(0, foreign_vehicle)
		w.enqueue_item(0, native_vehicle)
		w._process_queues(1)
		w.toggle_pause_or_cancel(0, foreign_vehicle)
		check(w.get_credits(0) < cash and w.save_match() and w.load_match(), "Save with partially paid foreign production")
		factory = w.find_primary_building(0, "war_factory", other)
		check(factory != null and w.units.back().display_name == miner_name and w.get_active_queue_entry(0,"vehicle").paused, "Ownership and variant survive load")
		w.capture_building(factory, 1)
		check(w.get_credits(0) == cash and w.get_queue_size(0, "vehicle") == 1 and w.get_active_queue_entry(0, "vehicle").id == native_vehicle and not w.can_queue_item(0, foreign_vehicle), "Recapture refunds foreign order, leaves domestic production intact")
		w._process_queues(60)
		check(w.units.back().entity_id == native_vehicle, "Remaining production continues")

func verify_placement() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var base := w.find_first_building(0, "con_yard")
	var site := base.grid_origin + Vector2i(4, 0)
	for x in 5:
		for y in 2: w.battle_map.set_tile(site + Vector2i(x,y), GameData.TileType.DIRT)
	var next := site + Vector2i(3,0)
	var cash := w.get_credits(0)
	check(w.can_place_building(0, "power_plant", site) and w.place_building(0, "power_plant", site) == null, "Valid terrain alone cannot create an unpaid building")
	w.enqueue_item(0, "power_plant")
	w._process_queues(60)
	check(w.place_building(0, "wall", next) == null and w.get_ready_building(0) == "power_plant", "Ready order cannot be exchanged for a different structure")
	check(w.place_building(0, "power_plant", base.grid_origin) == null and w.get_ready_building(0) == "power_plant", "Blocked placement retains paid order")
	hud._on_slot_left_click("power_plant", false)
	mouse_order(w.battle_map.cell_to_world(site + Vector2i.ONE))
	check(w.count_building_type(0, "power_plant") == 1 and w.get_ready_building(0).is_empty() and w.cursor_mode == BattleWorld.CursorMode.NORMAL, "Sidebar placement consumes one completed order")
	check(w.can_place_building(0, "power_plant", next) and w.place_building(0, "power_plant", next) == null and w.team_state[0].stats.buildings_built == 1 and w.get_credits(0) == cash - GameData.BUILDINGS.power_plant.cost, "Consumed order cannot be placed twice")

func verify_boarding_slots() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var pos := w.battle_map.cell_to_world(Vector2i(23, 65))
	var car := w.spawn_unit(0, "ifv", pos)
	var rider := w.spawn_unit(0, "engineer", pos + Vector2(180, 0))
	var spare := w.spawn_unit(0, "gi", pos + Vector2(96, 0))
	spare.order_guard()
	w._clear_selection()
	w._add_to_selection(rider)
	w._add_to_selection(spare)
	w.handle_click(pos)
	check(rider.order_mode == Unit.OrderMode.BOARD and spare.order_mode == Unit.OrderMode.GUARD, "Final seat goes to one passenger without disturbing the other order")
	rider.order_stop()
	w._clear_selection()
	w._add_to_selection(spare)
	spare.order_move(pos + Vector2(64, 0))
	w.handle_click(pos, true)
	w.handle_click(pos, true)
	check(spare.orders.size() == 1 and EntityBase.Logistics.incoming(car, 0) == [spare], "Stop releases the seat and repeated Shift clicks reserve it once")
	check(w.save_match() and w.load_match(), "Save a seat reserved by a queued order")
	spare = w.selected_entities[0]
	car = spare.orders.front().value as Unit
	w._clear_selection()
	w._add_to_selection(car)
	hud._refresh_hud()
	check(hud._selection_title.text.contains("在途 1") and EntityBase.Logistics.incoming(car, 0) == [spare], "Loaded transport shows one incoming passenger")
	spare.order_stop()
	var house := w.find_first_building(GameData.Team.NEUTRAL, "outpost")
	w._clear_selection()
	for i in house.capacity + 1:
		w._add_to_selection(w.spawn_unit(0, "gi", pos + Vector2(0, i * 24)))
	w.handle_click(house.position)
	check(EntityBase.Logistics.incoming(house, 0).size() == house.capacity, "Garrison reservations stop at available capacity")

	var mount := w.spawn_unit(0, "ifv", pos + Vector2(0, 128))
	var passenger := w.spawn_unit(0, "sniper", mount.position)
	var aircraft := w.spawn_unit(1, "kirov", mount.position + Vector2(160, 0))
	mount.issue(Unit.OrderMode.ATTACK_TARGET, aircraft)
	mount.issue(Unit.OrderMode.MOVE, pos, true)
	mount.issue(Unit.OrderMode.ATTACK_TARGET, aircraft, true)
	passenger.chrono_lock = 0.1
	check(not EntityBase.Logistics.board(passenger, mount), "Frozen infantry cannot clear the effect by boarding")
	passenger.chrono_lock = 0.0
	passenger._fire_cd = 0.25
	check(EntityBase.Logistics.board(passenger, mount) and mount._fire_cd == 0.25, "Boarding preserves the rider's active cooldown")
	check(mount.order_mode == Unit.OrderMode.IDLE and mount.orders.size() == 1 and mount.orders[0].mode == Unit.OrderMode.MOVE, "Changing to a ground weapon removes current and queued air attacks but preserves movement")
	mount._fire_cd = 0.5
	check(mount.trigger_deploy() and w.units.back()._fire_cd == 0.5, "Dismounting preserves the mounted weapon cooldown")
	var bomber := w.spawn_unit(0, "terrorist", mount.position)
	check(EntityBase.Logistics.board(bomber, mount) and mount.get_active_weapon().proj_type == "detonate", "Explosive rider replaces the missile launcher")
	var victim := w.spawn_unit(1, "rhino_tank", mount.position + Vector2(24, 0))
	mount._fire_cd = 0.0
	mount._aim_and_fire(victim, mount.get_active_weapon(), 1.0)
	check(not mount.is_alive and mount.passengers.is_empty() and victim.hp < victim.max_hp, "Mounted detonation consumes the vehicle and rider together")

func verify_partial_unload() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026})
	var map := w.battle_map
	var cell := Vector2i(40, 41)
	var ferry := w.spawn_unit(0, "ferry", map.cell_to_world(cell))
	var miner := w.spawn_unit(0, "harvester", ferry.position)
	miner.cargo = 235
	miner.hp -= 30
	EntityBase.Logistics.board(w.spawn_unit(0, "gi", ferry.position), ferry)
	EntityBase.Logistics.board(miner, ferry)
	EntityBase.Logistics.board(w.spawn_unit(0, "engineer", ferry.position), ferry)
	check(not ferry.trigger_deploy() and ferry.passengers.size() == 3 and hud._alert_label.text.contains("靠岸"), "No unloading into open water")
	map.set_tile(cell + Vector2i.RIGHT, GameData.TileType.GRASS)
	map.set_tile(cell + Vector2i.LEFT * 2, GameData.TileType.GRASS)
	check(ferry.trigger_deploy() and w.units.back().entity_id == "gi" and ferry.passengers.size() == 2 and ferry.passengers[0].id == "harvester", "One unload cannot split passengers across disconnected shores")
	check(not ferry.trigger_deploy() and ferry.passengers.size() == 2, "An occupied shore cannot be bypassed by jumping over water")
	map.set_tile(cell + Vector2i.LEFT * 2, GameData.TileType.WATER)
	check(not ferry.trigger_deploy() and hud._alert_label.text.contains("已占用") and hud._alert_label.text.contains("剩余 2"), "Occupied landing keeps remaining passengers aboard")
	w._clear_selection()
	w._add_to_selection(ferry)
	check(w.save_match() and w.load_match(), "Save a partially unloaded transport")
	ferry = w.selected_entities[0]
	ferry.position = map.cell_to_world(Vector2i(40, 49))
	ferry.trigger_deploy()
	miner = w.units[-2]
	check(ferry.passengers.is_empty() and miner.entity_id == "harvester" and miner.cargo == 235 and miner.hp == miner.max_hp - 30 and w.units[-1].entity_id == "engineer", "New landing preserves manifest order, cargo and health after reload")

func verify_passengers() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var pos := w.battle_map.cell_to_world(Vector2i(30, 30))
	var ferry := w.spawn_unit(0, "ferry", pos)
	var miner := w.spawn_unit(0, "harvester", pos, "soviet")
	miner.cargo = 314
	miner.hp -= 25
	miner.iron_curtain_timer = 2.5
	miner.chrono_slow_timer = 1.5
	miner._fire_cd = 0.5
	var rider := w.spawn_unit(0, "chrono_legion", pos)
	rider.gain_xp(400)
	rider._blink_cd = 2.0
	var logistics := EntityBase.Logistics
	check(logistics.board(miner, ferry) and not logistics.board(miner, ferry) and logistics.board(rider, ferry), "Each passenger boards once")
	w.elapsed_time += 1.0
	check(w.save_match() and w.load_match(), "Mixed passenger manifest survives reload")
	ferry = w.get_team_units(0).filter(func(u): return u.entity_id == "ferry")[0]
	ferry.trigger_deploy()
	miner = w.units[-2]
	rider = w.units[-1]
	check(ferry.passengers.is_empty() and miner.faction == "soviet" and miner.hp == miner.max_hp - 25 and miner.cargo == 314 and rider.vet_rank == 1 and rider.xp == 400, "Unload preserves origin, cargo, damage, experience and rank")
	check(miner.iron_curtain_timer == 1.5 and miner.chrono_slow_timer == 0.5 and miner._fire_cd == 0 and rider._blink_cd == 1, "Passenger timers expire in transit without resets")
	logistics.board(miner, ferry)
	logistics.board(rider, ferry)
	ferry.take_damage(99999, "siege", 1)
	check(w.team_state[0].stats.units_lost == 3 and w.team_state[1].stats.units_killed == 3 and ferry.passengers.is_empty(), "Sunk transport and lost passengers count once")
	var house := w.find_first_building(GameData.Team.NEUTRAL, "outpost")
	var soldier := w.spawn_unit(0, "gi", house.position)
	soldier.hp = 4
	logistics.board(soldier, house)
	house.take_damage(99999, "siege", 1)
	check(w.units.back().hp <= 4 and w.team_state[0].stats.units_lost == 3, "Surviving evacuee is neither healed nor counted as lost")

func verify_service_orders() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var pos := w.battle_map.cell_to_world(Vector2i(24, 64))
	var car := w.spawn_unit(0, "ifv", pos)
	EntityBase.Logistics.board(w.spawn_unit(0, "engineer", pos), car)
	var first := w.spawn_unit(0, "grizzly_tank", pos + Vector2(48, 0))
	var second := w.spawn_unit(0, "grizzly_tank", pos + Vector2(0, 64))
	first.hp -= 18
	second.hp -= 36
	second.parasite_team = 1
	w._clear_selection()
	w._add_to_selection(car)
	w.handle_click(second.position)
	w.handle_click(first.position, true)
	car._physics_process(1.0)
	check(second.hp == second.max_hp - 18 and second.parasite_team < 0 and first.hp == first.max_hp - 18, "Assigned repair takes priority and applies once")
	second.position = pos + Vector2(320, 0)
	car._physics_process(0.1)
	check(car.target_pos == second.position and car.position.x > pos.x, "Repair vehicle follows a moving patient")
	check(w.save_match() and w.load_match(), "Save an active repair with another patient queued")
	car = w.selected_entities[0]
	second = car.target_entity as Unit
	first = car.orders.front().value as Unit
	second.position = car.position + Vector2(60, 0)
	car._physics_process(1.0)
	car._physics_process(0.1)
	check(second.hp == second.max_hp and car.target_entity == first and first.hp > first.max_hp - 18, "Repair queue resumes after load and completion")
	w._remove_entity(first)
	first.free()
	car._physics_process(0.1)
	check(car.order_mode == Unit.OrderMode.IDLE and car.target_entity == null, "Repair ends when the assigned vehicle has been freed")
	second.hp -= 18
	car.issue(Unit.OrderMode.SERVICE, second)
	car.trigger_deploy()
	car._physics_process(0.1)
	check(car.order_mode == Unit.OrderMode.IDLE and car.target_entity == null, "Unloading the engineer cancels directed repairs")
	var clinic := w.find_first_building(GameData.Team.NEUTRAL, "hospital")
	w.capture_building(clinic, 0)
	var patient := w.spawn_unit(0, "gi", clinic.position + Vector2(96, 0))
	patient.hp -= 40
	check(w.dispatch_unit_repair(patient.position) and patient.target_entity == clinic, "Repair cursor sends infantry to the hospital")
	patient.issue(Unit.OrderMode.MOVE, pos, true)
	clinic._process(1.0)
	check(clinic.servicing_count == 0 and patient.hp == patient.max_hp - 40, "Hospital cannot heal patients outside its entrance")
	patient.position = clinic.position + Vector2(48, 0)
	clinic._process(1.0)
	check(clinic.servicing_count == 1 and patient.hp == patient.max_hp - 8, "Hospital counts patients and retains the existing recovery rate")
	var late := w.spawn_unit(0, "gi", clinic.position - Vector2(48, 0))
	late.hp -= 50
	late.issue(Unit.OrderMode.SEEK_SERVICE, clinic)
	w.elapsed_time += 1.0
	clinic._process(0.1)
	check(clinic.servicing_unit == patient and late.hp == late.max_hp - 50, "Later arrivals cannot displace the current patient")
	w._clear_selection()
	w._add_to_selection(patient)
	check(w.save_match() and w.load_match(), "Save a hospital queue")
	patient = w.selected_entities[0]
	clinic = patient.target_entity
	clinic._process(0.1)
	check(clinic.servicing_unit == patient, "Arrival order survives a reload")
	w.capture_building(clinic, 1)
	patient._physics_process(0.1)
	patient._physics_process(0.1)
	check(patient.order_mode == Unit.OrderMode.MOVE and patient.target_pos == pos, "Hospital capture releases the next order")
	var site := w.find_first_building(GameData.Team.NEUTRAL, "depot")
	site.hp -= 50
	var engineer := w.spawn_unit(0, "engineer", site.position + Vector2(160, 0))
	engineer.order_attack(site)
	var taking_site := engineer.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR
	w.capture_building(site, 0)
	engineer.position = site.position + Vector2(48, 0)
	engineer._physics_process(0.1)
	check(taking_site and engineer.is_alive and engineer.order_mode == Unit.OrderMode.IDLE and site.hp == site.max_hp - 50, "Capture by another engineer never turns into an unintended repair")
	var medics: Array[Unit] = []
	for i in 2:
		var helper := w.spawn_unit(1, "ifv", pos + Vector2(i * 160, 80))
		EntityBase.Logistics.board(w.spawn_unit(1, "engineer", helper.position), helper)
		medics.append(helper)
	var hurt := w.spawn_unit(1, "rhino_tank", pos)
	hurt.hp *= 0.5
	var infected := w.spawn_unit(1, "rhino_tank", pos + Vector2(32, 0))
	infected.parasite_team = 0
	var soldier := w.spawn_unit(1, "conscript", pos)
	soldier.hp *= 0.2
	w.ai_commander._manage_specialists()
	w.ai_commander._coordinate_army()
	check(medics[0].target_entity == infected and medics[1].target_entity == hurt and soldier.target_entity == clinic, "AI prioritizes parasites, splits repair targets and preserves treatment orders")

func verify_mining_routes() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var map := w.battle_map
	var north := w.place_building(0, "refinery", Vector2i(28, 30), true)
	var pos := map.cell_to_world(Vector2i(28, 52))
	var truck := w.spawn_unit(0, "harvester", pos, "soviet")
	truck.cargo = 280
	truck.order_return_refinery(north)
	check(truck.waiting_for_ore_route() and truck.cargo == 280, "Ground miner waits with cargo when only the other shore has a refinery")
	var chrono := w.spawn_unit(0, "harvester", pos, "allied")
	chrono.cargo = 100
	chrono.order_return_refinery(north)
	chrono._physics_process(0.4)
	check(chrono.cargo == 0 and chrono.position.distance_to(north.position) <= north.radius + 32, "Loaded teleporting miner can reach the opposite bank")
	var south := w.place_building(0, "refinery", Vector2i(8, 76), true)
	truck._physics_process(0.5)
	check(truck.target_refinery == south and not truck.path.is_empty(), "A new accessible refinery restarts ground deliveries")
	w.capture_building(south, 1)
	truck._physics_process(0.1)
	check(truck.waiting_for_ore_route() and truck.cargo == 280, "A captured refinery cannot receive the shipment")
	var ore := Vector2i(32, 52)
	map.set_tile(ore, GameData.TileType.ORE)
	truck.order_harvest_cell(ore)
	for direction in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		w.place_building(0, "wall", ore + direction, true)
	truck._physics_process(0.1)
	check(map.ore_amounts.has(ore) and truck.target_ore_cell != ore and truck.target_ore_cell.x >= 0, "A sealed ore tile is replaced even while it still contains ore")

func verify_ai_tactics() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "enemy_faction":"allied", "ai_difficulty":"normal", "fog_enabled":false})
	var ai := w.ai_commander
	var map := w.battle_map
	for x in range(18, 58):
		for y in range(37, 46): map.set_tile(Vector2i(x, y), GameData.TileType.DIRT)
	w.place_building(1, "war_factory", Vector2i(54, 37), true)
	w.place_building(1, "refinery", Vector2i(50, 37), true)
	var plane := w.spawn_unit(0, "kirov", map.cell_to_world(Vector2i(51, 42)))
	ai._contacts.assign([plane])
	check(ai._pick_vehicle() == "ifv", "Observed aircraft prompt a mobile air defense order")
	var mechanic := w.spawn_unit(1, "ifv", map.cell_to_world(Vector2i(50, 43)))
	check(EntityBase.Logistics.board(w.spawn_unit(1, "engineer", mechanic.position), mechanic), "Engineer converts an AI vehicle for repairs")
	check(ai._counter_unit(["ifv", "flak_track"], 1, plane) == "ifv", "Repair mounts do not count toward air defense")
	var escort := w.spawn_unit(1, "ifv", map.cell_to_world(Vector2i(51, 43)))
	check(ai._counter_unit(["ifv", "flak_track"], 1, plane).is_empty(), "An armed escort satisfies the air defense requirement")
	var tank := w.spawn_unit(1, "grizzly_tank", map.cell_to_world(Vector2i(52, 43)))
	var route := map.cell_to_world(Vector2i(21, 43))
	escort.order_attack_move(route)
	tank.order_attack_move(route)
	ai._coordinate_army()
	check(escort.target_pos == plane.position and tank.target_pos == route, "Only a capable nearby defender breaks off to cover the refinery")
	var plant := w.place_building(0, "power_plant", Vector2i(20, 37), true)
	var yard := w.place_building(0, "war_factory", Vector2i(28, 37), true)
	ai._contacts.assign([plant, yard])
	for i in 12: w.spawn_unit(1, "grizzly_tank", map.cell_to_world(Vector2i(45 + i, 44)))
	for t in [0, 1]:
		for i in 6: w.place_building(t, "power_plant", Vector2i(10 + 3 * i, 12 + 45 * t), true)
	w.place_building(1, "chronosphere", Vector2i(60, 42), true)
	w.team_state[1].power_timers.chronosphere = 0.0
	var army := w.get_team_units(1)
	var origins := {}
	for u in army: origins[u] = u.position
	ai._coordinate_army()
	check(army.any(func(u): return u.target_pos == plant.position) and army.any(func(u): return u.target_pos == yard.position), "A full wave splits between separated high-value sites")
	check(army.any(func(u): return u.target_pos == plant.position and u.position != origins[u]) and army.all(func(u): return u.target_pos != yard.position or u.position == origins[u]), "Only the main force teleports to the primary objective")
	var silo := w.place_building(0, "nuclear_silo", Vector2i(35, 37), true)
	w.place_building(1, "weather_controller", Vector2i(60, 37), true)
	w.team_state[0].power_timers.nuclear_silo = 0.0
	w.team_state[1].power_timers.weather_controller = 0.0
	ai._contacts.assign([silo, plant])
	ai._known_bases.clear()
	ai._known_bases[plant.position] = 5000
	ai._known_bases[silo.position] = silo.cost
	ai._try_fire_superweapon()
	check(w.fx._storms.size() == 1 and w.fx._storms[0].center == silo.position, "A visible ready superweapon takes priority over cached building value")

func verify_ai_economy() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "enemy_faction":"soviet", "ai_difficulty":"normal"})
	var ai := w.ai_commander
	w.place_building(1, "tech_center", Vector2i(54, 22), true)
	w.team_state[1].credits = GameData.BUILDINGS.nuclear_reactor.cost - 1
	ai._plan_buildings()
	check(w.get_item_queue_count(1, "power_plant") == 1, "Low power and limited funds prioritize an affordable power plant")
	w.place_building(1, "war_factory", Vector2i(60, 22), true)
	w.team_state[1].credits = 5000
	w.elapsed_time = 180.0
	w.battle_map.ore_spawners.clear()
	check(not ai._should_build_expansion_mcv(), "No expansion vehicle is ordered when no mining fields remain")
	w.place_building(1, "refinery", Vector2i(50, 22), true)
	w.place_building(1, "barracks", Vector2i(46, 22), true)
	for truck in w.get_team_units(1):
		if truck.can_harvest: w._remove_entity(truck)
	ai._restore_mining()
	ai._restore_mining()
	check(w.get_item_queue_count(1, "harvester") == 1 and w.get_queue_size(1, "infantry") == 0, "Replacing the last miner takes priority without duplicate orders")
	w.team_state[1].credits = 0
	check(not ai._restore_mining() and w.has_building_type(1, "tech_center"), "Insufficient salvage leaves facilities intact")
	var order := w.get_active_queue_entry(1, "vehicle")
	order.paid = 250
	order.progress = 0.25
	check(ai._restore_mining() and w.get_credits(1) == 800 and not w.has_building_type(1, "tech_center"), "Salvage covers only the unpaid miner balance")
	w._process_queues(30)
	check(w.count_unit_type(1, "harvester") == 1 and w.get_credits(1) == 50, "Miner completes with actual sale proceeds")
	var aircraft := w.spawn_unit(0, "kirov", w.battle_map.cell_to_world(Vector2i(48, 25)))
	ai._contacts.assign([aircraft])
	check(ai._pick_infantry() == "flak_trooper", "Soviet barracks respond to an uncovered air threat")

func verify_refinery_queue() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var site := w.place_building(0, "refinery", Vector2i(24, 60), true)
	var first := w.spawn_unit(0, "harvester", site.position + Vector2(site.radius + 16, 0))
	var second := w.spawn_unit(0, "harvester", site.position - Vector2(site.radius + 16, 0))
	var cash := w.get_credits(0)
	first.cargo = 140
	second.cargo = 280
	first.order_return_refinery(site)
	second.order_return_refinery(site)
	second._physics_process(0.15)
	w.elapsed_time += 0.15
	first._physics_process(0.4)
	check(site.unload_queue() == [second, first] and first._unload_tick == 0 and first.harvest_status().contains("前方 1"), "Arrival time determines refinery priority, independent of spawn order")
	var spare := w.place_building(0, "refinery", Vector2i(34, 60), true)
	var third := w.spawn_unit(0, "harvester", first.position, "allied")
	third.cargo = 100
	third.order_return_refinery()
	check(third.target_refinery == spare, "Automatic teleport chooses the free unloading dock")
	third.order_return_refinery(site)
	check(third.target_refinery == site, "Explicit refinery orders override queue balancing")
	w._remove_entity(third)
	w._remove_entity(spare)
	check(w.save_match() and w.load_match(), "Save a partially completed unloading operation with a waiting truck")
	site = w.find_first_building(0, "refinery")
	var queue := site.unload_queue()
	check(queue.size() == 2 and queue[0].cargo == 280, "Restore the unloading queue in arrival order")
	queue[0]._physics_process(0.2)
	check(w.get_credits(0) == cash + 280 and queue[1].cargo == 140, "Only the truck at the head of the queue deposits ore")
	queue[1]._physics_process(0.35)
	check(w.get_credits(0) == cash + 420 and site.unload_queue().is_empty(), "The next truck completes its own unloading cycle")
	site.hp = site.max_hp / 2.0
	site.is_repairing = true
	w.sell_building(site)
	w.sell_building(site)
	site._process(0.5)
	check(w.get_credits(0) == cash + 420 + roundi(site.cost * 0.25), "A sold building refunds once and stops billing repairs")

func verify_cannon_range() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":"allied", "fog_enabled":false})
	var cannon := w.place_building(0, "grand_cannon", Vector2i(40, 40), true)
	w.place_building(0, "power_plant", Vector2i(36, 40), true)
	var gun: Dictionary = cannon.def_data.weapon
	w.spawn_unit(1, "rhino_tank", cannon.position + Vector2(gun.min_range - 1, 0))
	w.spawn_unit(1, "rhino_tank", cannon.position + Vector2(gun.range + 1, 0))
	cannon._process_defense_weapon(0.05)
	check(cannon.is_powered() and cannon._fire_cd == 0 and w.fx._projectiles.is_empty(), "Neither blind-zone nor distant targets spend cannon cooldown")
	for distance in [gun.range, gun.min_range]:
		var target := w.spawn_unit(1, "rhino_tank", cannon.position + Vector2(distance, 0))
		cannon._process_defense_weapon(gun.cooldown)
		check(cannon._fire_cd > 0 and w.fx._projectiles.size() == 1 and w.fx._projectiles[0].target == target, "Cannon includes range boundary %s" % distance)
		w.fx.clear_all()

func verify_backup_power() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":"soviet", "fog_enabled":false})
	var start := w.find_first_building(0, "con_yard").grid_origin + Vector2i(5, -2)
	var tower := w.place_building(0, "tesla_coil", start, true)
	var other := w.place_building(0, "tesla_coil", start + Vector2i(0, 3), true)
	var soldier := w.spawn_unit(0, "tesla_trooper", tower.position + Vector2(220,0))
	var target := w.spawn_unit(1, "rhino_tank", tower.position - Vector2(75,0))
	w._add_to_selection(soldier)
	w.handle_click(tower.position)
	check(soldier.order_mode == Unit.OrderMode.CHARGE and not tower.is_powered(), "Backup power requires the assigned soldier to reach range")
	for i in 120:
		soldier._physics_process(0.05)
		if tower.is_powered(): break
	check(tower.is_powered() and not other.is_powered() and not w.has_sufficient_power(0), "Only the assigned tower receives local power")
	soldier.chrono_lock = 1.0
	check(not tower.is_powered(), "Frozen trooper cannot power a coil")
	soldier.chrono_lock = 0.0
	check(tower.is_powered(), "Thaw restores the assigned power link")
	tower._process(0.05)
	check(target.hp < target.max_hp and tower.hp == tower.max_hp, "Locally powered defense fires without taking friendly damage")
	check(w.save_match() and w.load_match(), "Save while supplying local power")
	tower = w.find_first_building(0, "tesla_coil")
	soldier = w.selected_entities[0]
	hud._refresh_hud()
	check(soldier.target_entity == tower and tower.is_powered() and hud._selection_detail.text.contains("供电"), "Backup power, selection and target restored")
	soldier.order_stop()
	check(not tower.is_powered(), "Stop interrupts backup power immediately")
	soldier.issue(Unit.OrderMode.CHARGE, tower)
	soldier.issue(Unit.OrderMode.CHARGE, tower, true)
	soldier.issue(Unit.OrderMode.MOVE, soldier.position, true)
	w.capture_building(tower, 1)
	check(soldier.orders.size() == 1 and soldier.orders[0].mode == Unit.OrderMode.MOVE, "Capture removes only queued links to the captured coil")
	check(soldier.order_mode == Unit.OrderMode.IDLE and not tower.is_powered(), "Capture breaks the power link")
	var helper := w.spawn_unit(1, "tesla_trooper", tower.position + Vector2(48,0))
	w.ai_commander._manage_specialists()
	check(helper.target_entity == tower and tower.is_powered(), "AI supplies an offline defense")
	helper.issue(Unit.OrderMode.CHARGE, tower, true)
	w.place_building(1, "power_plant", start + Vector2i(3, 0), true)
	check(helper.orders.is_empty(), "Grid recovery removes queued backup links")
	helper._physics_process(0.05)
	check(helper.order_mode == Unit.OrderMode.IDLE and tower.is_powered(), "Grid recovery releases the helper")
	var vehicle := w.spawn_unit(0, "grizzly_tank", tower.position + Vector2(60, 0))
	helper.issue(Unit.OrderMode.CHARGE, tower)
	tower._fire_cd = 0.0
	tower._process(0.05)
	var boosted: float = tower.def_data.weapon.damage + helper.def_data.weapon.damage
	check(tower.charging_trooper() == helper and is_equal_approx(vehicle.max_hp - vehicle.hp, boosted * GameData.ARMOR_MULTIPLIERS.tesla.heavy), "A powered coil relays the assigned soldier's attack")

func verify_wall_line() -> void:
	check(w._valid_wall_line([[4.0, 3.0], [4, 2], [4, 1]]), "Integral JSON coordinates allow reverse wall lines")
	for invalid in [null, [], [[1.5, 2]], [["1", 2]], [[1, 1], [1, 1]], [[1, 1], [2, 2]], [[1, 1], [1, 3]], [[1, 1], [1, 2], [2, 2]], [[1, 1], [1, 2], [1, 1]]]:
		check(not w._valid_wall_line(invalid), "Reject malformed or discontinuous wall line %s" % [invalid])
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var start := w.find_first_building(0, "con_yard").grid_origin + Vector2i(4, -1)
	var map := w.battle_map
	for x in 5:
		for y in 4: map.set_tile(start + Vector2i(x,y), GameData.TileType.DIRT)
	var cash := w.get_credits(0)
	var price: int = GameData.BUILDINGS.wall.cost
	w.enqueue_item(0, "wall")
	w._process_queues(2)
	hud._on_slot_left_click("wall", false)
	var press := InputEventMouseButton.new()
	press.position = w.get_canvas_transform() * map.cell_to_world(start)
	press.pressed = true
	press.button_index = MOUSE_BUTTON_LEFT
	w.handle_world_input(press)
	w.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	press.pressed = false
	w.handle_world_input(press)
	check(w.get_ready_building(0) == "wall" and w.count_building_type(0, "wall") == 0, "Focus loss cancels wall gesture without spending the ready segment")
	map.set_tile(start + Vector2i(2,0), GameData.TileType.WATER)
	mouse_order(map.cell_to_world(start), MOUSE_BUTTON_LEFT, Vector2(128,5))
	check(w.get_ready_building(0) == "wall" and w.get_credits(0) == cash - price, "Blocked wall line preserves the ready segment")
	map.set_tile(start + Vector2i(2,0), GameData.TileType.DIRT)
	mouse_order(map.cell_to_world(start + Vector2i(4,0)), MOUSE_BUTTON_LEFT, Vector2(-128,5))
	check(w.count_building_type(0, "wall") == 1 and w.get_queue_size(0, "building") == 1 and w.get_credits(0) == cash - price, "Reverse drag places one paid segment and starts the next")
	w._process_queues(0.5)
	w.toggle_pause_or_cancel(0, "wall")
	w._process_queues(10)
	check(w.get_credits(0) == cash - price - price / 2 and w.save_match() and w.load_match(), "Paused wall line survives reload with its partial payment")
	w.enqueue_item(0, "wall")
	for i in 4: w._process_queues(1)
	check(w.count_building_type(0, "wall") == 5 and w.get_item_queue_count(0, "wall") == 0 and w.get_credits(0) == cash - 5 * price and not map.is_walkable_tile(start), "Wall line finishes at the endpoint and charges once per tile")
	w.enqueue_item(0, "wall")
	w._process_queues(2)
	hud._on_slot_left_click("wall", false)
	mouse_order(map.cell_to_world(start + Vector2i.DOWN), MOUSE_BUTTON_LEFT, Vector2(2,64))
	var blocker := w.spawn_unit(0, "gi", map.cell_to_world(start + Vector2i(0,2)))
	w._process_queues(1)
	check(w.count_building_type(0, "wall") == 6 and w.get_ready_building(0) == "wall" and w.get_queue_size(0, "building") == 0, "New blocker halts automatic placement without losing payment")
	w._remove_entity(blocker)
	w.cancel_queue(0, "building")
	check(w.get_credits(0) == cash - 6 * price, "Only the unplaced wall segment is refunded")

func verify_producer_loss() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "ai_difficulty":"brutal", "starting_credits":20000, "fog_enabled":false})
	var first := w.place_building(1, "barracks", Vector2i(54, 21), true)
	var second := w.place_building(1, "barracks", Vector2i(59, 21), true)
	var balance := w.get_credits(1)
	w.enqueue_item(1, "conscript")
	w._process_queues(0.5)
	var paid: int = w.get_active_queue_entry(1, "infantry").paid
	first.take_damage(99999, "siege", 0)
	check(paid > 0 and w.get_queue_size(1, "infantry") == 1 and w.get_credits(1) == balance - paid, "Second barracks retains paid production")
	w.capture_building(second, 0)
	check(w.get_queue_size(1, "infantry") == 0 and w.get_credits(1) == balance and w.team_state[1].stats.credits_earned == 0, "Last producer lost refunds AI without income multiplier")
	var airport := w.place_building(0, "airfield", Vector2i(12, 58), true)
	var spare := w.place_building(0, "airfield", Vector2i(18, 58), true)
	balance = w.get_credits(0)
	for i in 8: w.enqueue_item(0, "wing")
	w._process_queues(1)
	var front := w.get_active_queue_entry(0, "vehicle")
	var retained := w.get_queue(0, "vehicle")[3] as Dictionary
	spare.take_damage(99999, "siege", 1)
	check(w.get_queue_size(0, "vehicle") == 4 and is_same(retained, w.get_queue(0, "vehicle")[3]) and w.get_credits(0) == balance - front.paid, "Capacity reduction keeps earliest four aircraft orders")
	airport.take_damage(99999, "siege", 1)
	check(w.get_queue_size(0, "vehicle") == 0 and w.get_credits(0) == balance, "Last airport refunds paid amount once")
	var yard := w.find_first_building(1, "con_yard")
	w.capture_building(yard, 0)
	w.handle_click(yard.position)
	w.handle_click(yard.position)
	w.control_groups[2] = [yard]
	w.enqueue_item(0, "power_plant")
	w._process_queues(60)
	var location := yard.grid_origin + Vector2i(-3,0)
	for dx in 2:
		for dy in 2: w.battle_map.set_tile(location + Vector2i(dx, dy), GameData.TileType.DIRT)
	var plant := w.place_building(0, "power_plant", location)
	check(plant != null and plant.display_name == "磁能反应炉" and plant.team == 0 and not w.team_state[0].has("ready_faction"), "Building placed with captured yard variant")
	balance = w.get_credits(0)
	w.enqueue_item(0, "power_plant")
	w._process_queues(60)
	check(w.team_state[0].ready_faction == "soviet" and w.save_match() and w.load_match(), "Captured yard origin saved with ready building")
	yard = w.find_primary_building(0, "con_yard", "soviet")
	w.set_cursor_mode(BattleWorld.CursorMode.PLACE_BUILDING)
	w.capture_building(yard, 1)
	check(w.get_credits(0) == balance and w.get_ready_building(0).is_empty() and not w.team_state[0].has("ready_faction") and w.cursor_mode == BattleWorld.CursorMode.NORMAL and w.control_groups[2].is_empty(), "Recaptured yard clears ready building, selection mode and group")

func verify_airfields() -> void:
	main._start_match({"map_id":"ore_valley", "starting_credits":20000})
	var first := w.place_building(0, "airfield", Vector2i(13, 58), true)
	var second := w.place_building(0, "airfield", Vector2i(20, 58), true)
	var pads := {}
	for i in 6:
		w.enqueue_item(0, "wing")
		w._process_queues(60)
		var plane: Unit = w.units.back()
		pads[plane.position] = true
		plane.order_move(plane.position + Vector2(400, 0))
		for j in 10: plane._physics_process(0.05)
		plane.trigger_deploy()
	check(pads.size() == 6 and w.occupied_air_slots(first).size() == 4 and w.occupied_air_slots(second).size() == 2, "Primary airfield fills before secondary and reserves unique pads")
	check(w.save_match() and w.load_match(), "Save six concurrent returns")
	var planes := w.get_team_units(0).filter(func(u): return u.entity_id == "wing")
	for u in planes:
		for i in 20: u._physics_process(0.05)
		pads.erase(u.position)
	check(pads.is_empty() and planes.all(func(u): return u.landed and not u.returning), "All planes return to their own pads after reload")
	first = w.find_primary_building(0, "airfield")
	w.capture_building(first, 1)
	second = w.find_primary_building(0, "airfield")
	for u in planes:
		for i in 50: u._physics_process(0.05)
	check(w.occupied_air_slots(second).size() == 4 and planes.filter(func(u): return u.landed and u.airfield == second).size() == 4 and planes.filter(func(u): return u.airfield == null and u.is_air).size() == 2, "Captured airfield diverts only as many planes as can land")
	w.capture_building(first, 0)
	for u in planes:
		for i in 30: u._physics_process(0.05)
	check(planes.all(func(u): return u.landed and u.position == u.parking_position()), "Reclaimed airfield takes waiting aircraft")
	w._add_to_selection(first)
	hud._refresh_hud()
	check(hud._selection_detail.text.contains("2/4") and hud._selection_detail.text.contains("断电"), "Selected airfield reports local reservations and power loss")

func verify_sortie_orders() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var field := w.place_building(0, "airfield", Vector2i(18, 60), true)
	var spare := w.place_building(0, "airfield", Vector2i(24, 60), true)
	var plane := w.spawn_unit(0, "wing", field.position)
	plane.position = plane.parking_position()
	var first := plane.position + Vector2(400, 0)
	var second := plane.position + Vector2(400, 120)
	plane.issue(Unit.OrderMode.MOVE, first)
	plane.issue(Unit.OrderMode.MOVE, second, true)
	for i in 10: plane._physics_process(0.05)
	check(plane.is_air and plane.trigger_deploy() and plane.orders.size() == 1 and plane.orders[0].value == second, "Manual return preserves queued waypoints")
	plane.issue(Unit.OrderMode.MOVE, first)
	plane.issue(Unit.OrderMode.ATTACK_MOVE, second, true)
	check(plane.orders.size() == 2 and plane.orders[0].value == first and plane.orders[1].mode == Unit.OrderMode.ATTACK_MOVE, "Return flight accepts replacement and Shift orders")
	for i in 20: plane._physics_process(0.05)
	var fuel := plane.fuel
	plane._physics_process(1.0)
	check(plane.landed and not plane.ready_for_orders() and plane.fuel == fuel and plane.orders.size() == 2, "Unpowered pad pauses supply and keeps orders")
	check(w.save_match() and w.load_match(), "Save the parked aircraft and its orders")
	plane = w.get_team_units(0).filter(func(u): return u.entity_id == "wing")[0]
	field = plane.airfield
	spare = w.get_team_buildings(0).filter(func(b): return b.entity_id == "airfield" and b != field)[0]
	w.capture_building(field, 1)
	plane._physics_process(0.05)
	check(plane.returning and plane.airfield == spare and plane.orders.size() == 2, "Captured airfield diverts before processing queued orders")
	for i in 60:
		plane._physics_process(0.05)
		if plane.is_air and not plane.returning: break
	check(plane.is_air and not plane.returning and plane.target_pos == first and plane.orders.size() == 1, "Replacement airfield refuels before the first queued mission starts")
	for i in 5: plane._physics_process(0.05)
	plane.fuel = 0.1
	plane._physics_process(0.05)
	check(plane.returning and plane.orders.size() == 1, "Low fuel return retains the next mission")
	plane.order_stop()
	check(plane.returning and plane.orders.is_empty(), "Stop clears pending missions without cancelling a safety return")

func verify_aircraft_reload() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var field := w.place_building(0, "airfield", Vector2i(18, 60), true)
	var plane := w.spawn_unit(0, "wing", field.position)
	plane.position = plane.parking_position()
	w.place_building(0, "airfield", Vector2i(30, 60), true)
	var enemy := w.spawn_unit(1, "rhino_tank", plane.position + Vector2(160, 0))
	plane.issue(Unit.OrderMode.ATTACK_TARGET, enemy)
	plane._physics_process(0.05)
	var reload_time: float = plane.def_data.weapon.cooldown
	check(plane.returning and plane.orders.size() == 1 and w.fx._projectiles.size() == 1, "Firing expends the missile and retains the assigned target")
	plane._physics_process(0.05)
	plane._physics_process(reload_time)
	check(plane.landed and not field.is_powered() and is_equal_approx(plane._fire_cd, reload_time), "No ammunition replenishment in flight or on an unpowered pad")
	w.place_building(0, "power_plant", Vector2i(24, 60), true)
	plane._physics_process(reload_time / 2)
	check(plane.fuel == Unit.MAX_FUEL and not plane.ready_for_orders() and w.save_match() and w.load_match(), "Partial reload holds a refueled plane on its pad across a save")
	plane = w.get_team_units(0).filter(func(u): return u.entity_id == "wing")[0]
	check(is_equal_approx(plane._fire_cd, reload_time / 2), "Restore remaining reload time")
	plane._physics_process(reload_time / 2)
	plane._physics_process(0.05)
	check(plane.returning and w.fx._projectiles.size() == 2, "The queued attack resumes after rearming")

func verify_national_support() -> void:
	var seats := [{"country":"美国", "faction":"allied", "side":0, "spawn":0}, {"country":"英国", "faction":"allied", "side":1, "spawn":1}]
	main._start_match({"map_id":"split_coast", "seed":2026, "seats":seats})
	var first := w.place_building(0, "airfield", Vector2i(16, 61), true)
	var second := w.place_building(0, "airfield", Vector2i(20, 61), true)
	var foreign := w.place_building(1, "airfield", Vector2i(24, 61), true)
	var strip := w.find_first_building(GameData.Team.NEUTRAL, "airstrip")
	w.capture_building(strip, 0)
	strip._process(GameData.SUPPORT_COOLDOWN)
	w._process_superweapons(GameData.SUPPORT_COOLDOWN)
	check(not first.drop_ready() and strip.drop_ready() and not foreign.offers_drop(), "Low power pauses national support only")
	for i in 3: w.place_building(0, "power_plant", Vector2i(28 + i * 3, 61), true)
	w._process_superweapons(GameData.SUPPORT_COOLDOWN)
	var target := w.battle_map.cell_to_world(Vector2i(39, 54))
	check(first.drop_ready() and second.drop_ready() and w.launch_airdrop(first, target), "Powered airfields offer a national drop")
	check(not w.launch_airdrop(second, target) and strip.drop_ready(), "National cooldown shared across airfields and separate from neutral strip")

func verify_airdrop() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var map := w.battle_map
	var strip := w.find_first_building(GameData.Team.NEUTRAL, "airstrip")
	var land := map.cell_to_world(Vector2i(39, 54))
	var water := map.cell_to_world(Vector2i(39, 42))
	check(not w.can_queue_item(0, "airstrip") and not w.launch_airdrop(strip, land), "Only a captured neutral airstrip can send reinforcements")
	var engineer := w.spawn_unit(0, "engineer", strip.position + Vector2(48, 0))
	engineer.order_attack(strip)
	engineer._physics_process(0.05)
	check(strip.team == 0 and not w.launch_airdrop(strip, land), "Capture starts a fresh cooldown")
	w._clear_selection()
	w._add_to_selection(strip)
	strip._process(GameData.SUPPORT_COOLDOWN)
	hud._refresh_hud()
	check(not hud._cmd_deploy_btn.disabled and hud._selection_detail.text.contains("空降就绪"), "Airstrip readiness appears on the selection panel")
	w.command(KEY_D)
	check(w.cursor_mode == BattleWorld.CursorMode.AIRDROP and not w.launch_airdrop(strip, water) and strip.drop_left == 0, "Water does not consume a ready drop")
	w.cancel_action()
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and strip.drop_left == 0, "Cancel keeps the drop ready")
	var before := w.count_unit_type(0, "gi")
	w.command(KEY_D)
	w.camera.jump_to(land)
	mouse_order(land)
	check(w.count_unit_type(0, "gi") == before + 4 and not w.launch_airdrop(strip, land) and w.cursor_mode == BattleWorld.CursorMode.NORMAL, "One click dispatches one squad")
	var cells := {}
	for u in w.get_team_units(0):
		if not u.is_parachuting(): continue
		cells[map.world_to_cell(u.position)] = true
		u._physics_process(0.5)
		check(u.get_active_weapon().is_empty() and not u.trigger_deploy(), "Infantry cannot shoot or deploy before landing")
	check(cells.size() == 4 and w.save_match() and w.load_match(), "Distinct drop locations survive a midair save")
	strip = w.find_first_building(0, "airstrip")
	var airborne := w.get_team_units(0).filter(func(u): return u.is_parachuting())
	check(airborne.size() == 4 and strip.drop_left == GameData.SUPPORT_COOLDOWN, "Reload keeps the pending squad and site timer")
	for u in airborne: u._physics_process(1.5)
	check(airborne.all(func(u): return not u.is_air and not u.get_active_weapon().is_empty()), "Only survivors become armed ground units")
	strip._process(GameData.SUPPORT_COOLDOWN)
	w.command(KEY_D)
	w.capture_building(strip, 1)
	check(strip.drop_left == GameData.SUPPORT_COOLDOWN and w.cursor_mode == BattleWorld.CursorMode.NORMAL, "Capture cancels targeting and resets the cooldown")
	strip._process(GameData.SUPPORT_COOLDOWN)
	w.ai_commander._observe()
	w.ai_commander._coordinate_army()
	check(w.get_team_units(1).filter(func(u): return u.is_parachuting() and u.entity_id == "conscript").size() == 4, "AI uses its own faction and does not need an airfield")

func verify_legacy_save() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var house := w.find_first_building(8, "outpost")
	var house_cell := house.grid_origin
	var car := w.spawn_unit(0, "ifv", Vector2(850,1500))
	EntityBase.Logistics.board(w.spawn_unit(0, "engineer", car.position), car)
	w._add_to_selection(car)
	w.control_groups[2] = [car]
	var soldier := w.get_team_units(0)[0]
	var enemy := w.get_team_units(1)[0]
	soldier.order_attack(enemy)
	soldier.issue(Unit.OrderMode.ATTACK_TARGET, enemy, true)
	w.fx.spawn_projectile(soldier.position, enemy, enemy.position, soldier.get_active_weapon(), 0, -1, soldier)
	var bar := w.place_building(1, "barracks", Vector2i(55, 24), true)
	w.capture_building(bar, 0)
	w.enqueue_item(0, "conscript")
	w.save_match()
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	var snapshot: Dictionary = Marshalls.base64_to_variant(saved.snapshot)
	saved.version = 2
	var previous_balance := w.get_credits(0)
	saved.team_state["0"].queues.building.append({"id":"radar", "faction":"allied", "cost":800, "duration":7.0, "progress":0.25, "paid":200, "paused":false})
	saved.buildings[w.buildings.find(house)].id = "institute"
	saved.buildings[w.buildings.find(bar)].faction = "allied"
	snapshot.entities[w.buildings.find(bar)].orig_faction = "soviet"
	saved.snapshot = Marshalls.variant_to_base64(snapshot)
	saved.team_state["0"].queues.infantry[0].erase("faction")
	saved.config.mode = "skirmish"
	saved.campaign = {"active":false}
	saved.team_state["0"].research = "old"
	var original := JSON.stringify(saved)
	var file := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
	file.store_string(original)
	file.close()
	check(w.load_match() and FileAccess.get_file_as_string(w.SAVE_PATH) == original, "Load legacy neutral building without rewriting save")
	check(w.get_credits(0) == previous_balance + 200 and w.get_queue_size(0, "building") == 0, "A legacy allied radar order returns only its paid balance")
	check(w.find_first_building(8, "outpost").grid_origin == house_cell and not w.team_state[0].has("research"), "Civilian building replaces retired neutral site in place")
	check(w.control_groups[2][0] == w.selected_entities[0] and w.selected_entities[0].is_repair_vehicle() and w.get_team_units(0)[0].target_entity == w.get_team_units(1)[0], "Migration preserves groups, selection, passengers and target indices")
	w._process_queues(60)
	check(w.units.back().entity_id == "conscript" and w.units.back().faction == "soviet", "Legacy captured facility restores production origin")
	check(w.save_match() and w.load_match(), "Migrated save can be saved and loaded again")
	soldier = w.get_team_units(0)[0]
	enemy = w.get_team_units(1)[0]
	check(soldier.orders[0].value == enemy and w.fx._projectiles[0].attacker == soldier and w.fx._projectiles[0].target == enemy, "Queued target and projectile references survive migration twice")
	var migrated: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	check(not migrated.has("campaign") and not migrated.config.has("mode"), "New saves only contain skirmish state")
	for kind in ["mode", "scripted", "seat_count", "seat_id", "captured", "passenger", "queue", "ready", "wrong_origin", "wrong_country", "queue_origin", "queue_cost", "queue_time", "unit_origin", "national_unit", "seat_country", "wall_line",
		"selected", "group", "leader", "queued_target", "airfield", "projectile", "crossing", "speed", "path", "order_mode", "spawn", "duplicate_spawn"]:
		var invalid := saved.duplicate(true)
		var state: Dictionary = Marshalls.base64_to_variant(saved.snapshot)
		var first: Dictionary = state.entities[saved.buildings.size()]
		match kind:
			"selected": state.selected[0] = state.entities.size()
			"group": state.groups[2][0] = -1
			"leader": first.leader = saved.buildings.size()
			"queued_target": first.orders[0].ref = -2
			"airfield": first.airfield = 0
			"projectile": state.projectiles[0].attacker = state.entities.size()
			"crossing": state.ai[0]._crossing = {"enemy":0, "pickup":Vector2.ZERO, "landing":Vector2.INF, "goal":Vector2.ZERO, "deadline":0.0, "outbound":true}
			"speed": state.speed = 0.0
			"path": first.path = PackedVector2Array([Vector2.INF])
			"order_mode": invalid.units[0].order_mode = 1.5
			"mode": invalid.config.mode = "tutorial"
			"scripted": invalid.campaign.active = true
			"seat_count": invalid.config.seats = [{}]
			"seat_id":
				invalid.team_state["8"] = invalid.team_state["1"]
				invalid.team_state.erase("1")
			"captured":
				for b in invalid.buildings:
					if b.id == "institute": b.team = 0
			"passenger":
				for entity in state.entities:
					if not entity.passengers.is_empty(): entity.passengers[0].id = "obsolete_unit"
			"queue": invalid.team_state["0"].queues.infantry[0].id = "obsolete_unit"
			"ready": invalid.team_state["0"].ready_building = "outpost"
			"wrong_origin":
				invalid.team_state["0"].ready_building = "sentry_gun"
				invalid.team_state["0"].ready_faction = "allied"
			"wrong_country": invalid.team_state["0"].country = "古巴"
			"queue_origin": invalid.team_state["0"].queues.infantry[0].faction = "allied"
			"queue_cost": invalid.team_state["0"].queues.infantry[0].cost = 0
			"queue_time": invalid.team_state["0"].queues.infantry[0].duration = 0
			"unit_origin": invalid.units[0].faction = "soviet"
			"national_unit":
				invalid.units[0].id = "tesla_tank"
				invalid.units[0].faction = "soviet"
			"seat_country": invalid.config.seats = [{"country":"法国", "faction":"allied", "spawn":0}, {"faction":"soviet", "spawn":1}]
			"spawn", "duplicate_spawn":
				invalid.config.seats = [{"faction":"allied", "spawn":0}, {"faction":"soviet", "spawn":8 if kind == "spawn" else 0}]
			"wall_line": invalid.team_state["0"].queues.infantry[0].wall_line = [[10,10]]
		invalid.snapshot = Marshalls.variant_to_base64(state)
		var contents := JSON.stringify(invalid)
		file = FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
		file.store_string(contents)
		file.close()
		check(not w.load_match() and FileAccess.get_file_as_string(w.SAVE_PATH) == contents and w.get_team_units(0)[0] == soldier, "Incompatible %s preserves file and live match" % kind)
