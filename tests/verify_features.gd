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
	check(lobby._campaign_btns.bridgehead.disabled, "Campaign starts locked")
	var deploy := preload("res://scripts/ui/deployment.gd").new()
	deploy.seats = lobby.seats.duplicate(true)
	lobby.add_child(deploy)
	deploy.popup_centered()
	deploy.count.select(6)
	deploy.validate()
	await get_tree().process_frame
	check(deploy.get_visible_rect().size.y >= deploy.rows.back().get_global_rect().end.y and deploy.size.y < 900, "Eight deployment rows fit dialog")
	check(deploy.seats.size() == 8 and not deploy.get_ok_button().disabled, "Eight seats configurable")
	deploy.rows[2].get_child(3).select(1)
	deploy.validate()
	check(deploy.get_ok_button().disabled, "Duplicate spawns rejected")
	deploy.rows[2].get_child(3).select(2)
	deploy.rows[2].get_child(2).select(0)
	deploy.validate()
	var seats := deploy.seats.duplicate(true)
	deploy.hide()
	var dialog := preload("res://scripts/ui/settings.gd").new()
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
		check(w.commanders.size() == 7 and w.buildings.size() == 12 and w.units.size() == 24, "Eight bases · " + map.id)
		check(w.allied(0, 2) and w.fog_of_war.is_cell_visible(w.spawn_points[2]), "Allied vision · " + map.id)
	check(controls_fit(hud) and hud.command_buttons[KEY_A].text.contains(OS.get_keycode_string(free_key)), "Battle HUD fits and shows custom key")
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
	var tank := w.spawn_unit(0, "ifv", squad[0].position + Vector2(50, 0))
	squad.append(tank)
	w.control_groups[1] = squad
	w._select_control_group(1)
	w.formation = 3
	w.issue_right_click_order(Vector2(1300, 1150))
	w.issue_right_click_order(Vector2(1450, 1150), true)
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
	var load_button: Button = hud._pause_overlay.find_children("*", "Button", true, false).filter(func(b): return b.text == "读取战局")[0]
	load_button.pressed.emit()
	var picker := hud.get_child(-1) as AcceptDialog
	var auto_slot: Button = picker.find_children("*", "Button", true, false).filter(func(b): return b.text.begins_with("自动存档"))[0]
	check(picker.visible and not auto_slot.disabled and auto_slot.text.contains("$"), "Save previews open while paused")
	auto_slot.pressed.emit()
	check(not get_tree().paused and not hud._pause_overlay.visible, "Loading from pause resumes battle")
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
	main._start_match(Profile.campaign_config("iron_hold", "brutal"))
	w.campaign_ctrl._process(181.0)
	check(not w.match_ended, "Timer alone cannot win first mission")
	w.capture_building(w.buildings[1], 0, "allied")
	w.campaign_ctrl._process(0.1)
	check(w.match_ended and hud._next_btn.visible and Profile.config.has_section_key("campaign", "iron_hold"), "Win records progress and enables next mission")
	hud._next_btn.pressed.emit()
	check(w.campaign_ctrl.mission_id == "bridgehead" and w.ai_commander.difficulty == "brutal", "Next mission keeps difficulty")
	main._show_lobby()
	check(not lobby._campaign_btns.bridgehead.disabled and lobby._campaign_btns.red_storm.disabled, "Unlocks one mission")
	verify_campaign()
	verify_orders()
	main._start_match({"mode":"tutorial", "seed":2026})
	for id in ["power_plant", "refinery", "barracks"]:
		w.place_building(0, id, Vector2i(20 + w.buildings.size() * 4, 60), true)
		w.campaign_ctrl._process(0.1)
		if id == "refinery":
			w.add_credits(0, 50)
			w.campaign_ctrl._process(0.1)
	var trainee := w.spawn_unit(0, "gi", Vector2(850, 1900))
	w.campaign_ctrl._process(0.1)
	w._add_to_selection(trainee)
	w.campaign_ctrl._process(0.1)
	w.issue_right_click_order(Vector2(1100, 1880))
	w.campaign_ctrl._process(0.1)
	check(w.match_ended and hud._end_title.text.contains("训练完成"), "Seven tutorial steps")
	await verify_field()
	main.queue_free()
	await get_tree().process_frame
	print("Feature failures: ", failures)
	get_tree().quit(int(failures > 0))

func controls_fit(root: Control) -> bool:
	for button in root.find_children("*", "BaseButton", true, false):
		if not button.is_visible_in_tree() or button.get_viewport() != root.get_viewport(): continue
		if button.find_parent("*ScrollContainer*") != null: continue
		if not root.get_viewport_rect().encloses(button.get_global_rect()):
			print(button.get_path(), " ", button.get_global_rect(), " outside ", root.get_viewport_rect())
			return false
	return true

func verify_campaign() -> void:
	main._start_match(Profile.campaign_config("bridgehead", "normal"))
	var bridge: Dictionary = w.battle_map.bridges.front()
	var engineer := w.spawn_unit(0, "engineer", bridge.center + Vector2(0, 90))
	engineer.issue(Unit.OrderMode.REPAIR_BRIDGE, bridge.id)
	w.elapsed_time = 36
	w.campaign_ctrl._process(36.0)
	w.save_match()
	w.load_match()
	engineer = w.units.back()
	engineer._physics_process(0.1)
	check(w.battle_map.bridges.front().intact and not engineer.is_alive and w.campaign_ctrl._mission_timer == 36, "Bridge repair and mission clock resume after loading")
	w.campaign_ctrl._process(204.0)
	check(w.match_ended and hud._end_title.text.contains("DEFEAT") and not Profile.config.has_section_key("campaign", "bridgehead"), "Timeout does not unlock next campaign")
	main._restart_match()
	w.capture_building(w.find_first_building(1, "nuclear_silo"), 0, "allied")
	w.campaign_ctrl._process(0.1)
	check(w.match_ended and hud._next_btn.visible, "Bridgehead victory by capture")
	hud._next_btn.pressed.emit()
	w.place_building(1, "wall", Vector2i(45, 10), true)
	for b in w.get_team_buildings(1):
		if b.entity_id != "wall": b.take_damage(99999, "siege", 0)
	w._check_win_loss()
	check(w.match_ended and not hud._next_btn.visible and Profile.config.has_section_key("campaign", "red_storm"), "Final campaign ends even if walls remain")
	main._restart_match()
	for b in w.get_team_buildings(0): b.take_damage(99999, "siege", 1)
	w._check_win_loss()
	check(w.match_ended and hud._end_title.text.contains("DEFEAT"), "Losing all bases ends campaign")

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
	w.place_building(1, "iron_curtain", w.spawn_points[1] + Vector2i(4, 0), true)
	w.team_state[1].support_ready = true
	runner.position = base + Vector2(110,0)
	ai._observe()
	ai._coordinate_army()
	check(w.buildings[1].iron_curtain_timer > 0 and not w.team_state[1].support_ready, "AI uses available support when threatened")

func verify_field() -> void:
	main._start_match({"map_id":"tidal_bay", "mode":"skirmish", "seed":2026, "starting_credits":20000, "fog_enabled":false})
	await get_tree().process_frame
	var map := w.battle_map
	var base := w.buildings[0]
	var bay := Vector2i(12,54)
	check(w.can_place_building(0,"dock",bay) and not w.can_place_building(0,"dock", Vector2i(16,60)), "Shore placement checks water")
	w.place_building(0, "power_plant", Vector2i(8,60), true)
	w.place_building(0, "refinery", Vector2i(15,60), true)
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
	w.issue_right_click_order(ferry.position)
	car._physics_process(0.1)
	check(ferry.passengers.size() == 1 and car not in w.units, "Vehicle boards amphibious ferry by right click")
	ferry.order_move(map.cell_to_world(Vector2i(15,28)))
	for i in 230: ferry._physics_process(0.05)
	ferry.trigger_deploy()
	check(ferry.passengers.is_empty() and w.units.back().entity_id == "grizzly_tank" and w.units.back().hp == car_hp and ferry.position.y < 960, "Ferry unloads vehicle on opposite shore")
	var station := w.place_building(0, "outpost", Vector2i(19,58), true)
	var soldier := w.spawn_unit(0, "gi", station.position + Vector2(56,0))
	soldier.issue(Unit.OrderMode.BOARD, station)
	soldier._physics_process(0.1)
	var foe := w.spawn_unit(1,"conscript", station.position + Vector2(95,0))
	station._process(1.0)
	w.fx._process(1.0)
	check(station.passengers.size() == 1 and foe.hp < foe.max_hp, "Garrison defends occupied structure")
	station.activate()
	check(station.passengers.is_empty() and w.units.back().entity_id == "gi", "Garrison evacuation")
	var carrier := w.spawn_unit(0, "carrier", Vector2(710,1920))
	var infantry := w.spawn_unit(0, "gi", carrier.position + Vector2(24,0))
	infantry.issue(Unit.OrderMode.BOARD, carrier)
	infantry._physics_process(0.1)
	carrier.trigger_deploy()
	check(carrier.passengers.is_empty() and w.units.back().entity_id == "gi" and infantry not in w.units, "Infantry enters and exits transport")
	var gate := w.place_building(0,"gate", Vector2i(8,57),true)
	gate.activate()
	check(map.is_walkable_tile(gate.grid_origin) and not map.amphibious_paths.is_point_solid(gate.grid_origin), "Gate opens for land and amphibious routes")
	gate.activate()
	var wall := w.place_building(0,"wall",Vector2i(9,57),true)
	check(not map.is_walkable_tile(gate.grid_origin) and map.amphibious_paths.is_point_solid(gate.grid_origin) and not map.is_walkable_tile(wall.grid_origin), "Closed gate and wall obstruct paths")
	var wall_hp := wall.max_hp
	check(wall.upgrade() and wall.max_hp > wall_hp and not wall.upgrade(), "Paid one-time reinforcement")
	w._clear_selection()
	w._add_to_selection(base)
	w.command(KEY_D)
	var truck: Unit = w.units.back()
	check(truck.entity_id == "mcv" and truck.trigger_deploy() and w.has_building_type(0, "con_yard"), "Pack and redeploy base")
	var radar := w.place_building(0,"radar", Vector2i(5,64),true)
	var airport := w.place_building(0,"airfield", Vector2i(6,68),true)
	check(w.enqueue_item(0,"wing"), "Aircraft production unlocked")
	w._process_queues(30)
	var plane: Unit = w.units.back()
	for i in 20: plane._physics_process(0.05)
	check(plane.entity_id == "wing" and plane.landed and plane.fuel == 30 and plane.position == airport.position, "Plane waits at airport for orders")
	check(not EntityBase.Logistics.accepts(ferry, plane), "Parked aircraft cannot board ferries")
	plane.order_move(airport.position + Vector2(320, 0))
	for i in 20: plane._physics_process(0.05)
	check(plane.is_air and plane.fuel < 30 and plane.position.distance_to(airport.position) > 80, "Takeoff consumes fuel")
	plane.fuel = 0.05
	for i in 180: plane._physics_process(0.05)
	check(plane.landed and plane.fuel == 30.0 and plane.position == airport.position, "Low fuel triggers landing and resupply")
	airport.rally_point = airport.position + Vector2(180, 0)
	w.enqueue_item(0,"wing")
	w._process_queues(30)
	var second_plane: Unit = w.units.back()
	second_plane._physics_process(0.05)
	check(second_plane.is_air and second_plane.target_pos == airport.rally_point, "Explicit airport rally launches new aircraft")
	second_plane.trigger_deploy()
	for i in 30: second_plane._physics_process(0.05)
	check(second_plane.landed and second_plane.fuel == 30, "Manual return lands and refuels")
	for id in ["hospital", "depot", "oil", "institute"]:
		var site := w.find_first_building(8,id)
		var eng := w.spawn_unit(0,"engineer",site.position + Vector2(50,0))
		eng.order_attack(site)
		eng._physics_process(0.1)
		check(site.team == 0, "Engineer captures " + id)
	var before := w.get_credits(0)
	w.find_first_building(0,"oil")._process(5.0)
	check(w.get_credits(0) == before + 100, "Oil well generates income")
	for id in ["service","mechanic","medic","hospital","depot"]:
		var source: EntityBase
		if id == "service": source = w.place_building(0,id, Vector2i(31,67), true)
		elif id in ["medic", "mechanic"]: source = w.spawn_unit(0,id,Vector2(1320,2230))
		else: source = w.find_first_building(0,id)
		var patient := w.spawn_unit(0,"gi" if id in ["medic","hospital"] else "ifv",source.position + Vector2(48,0))
		patient.hp -= 50
		EntityBase.Logistics.service(source,1.0)
		check(patient.hp > patient.max_hp - 50, "Recovery by " + id)
	w.place_building(0,"power_plant",Vector2i(8,78),true)
	w.place_building(0,"tech_center",Vector2i(12,75),true)
	w.place_building(0,"barracks",Vector2i(19,75),true)
	for id in ["march","ore","optics"]:
		check(w.Research.start(w,0,id), "Start research " + id)
		w.Research.tick(w, 15.0)
		check(id in w.team_state[0].tech, "Institute accelerates " + id)
	check(plane.get_speed_mult() > 1.0 and w.sight(radar) == radar.sight_range + 2 and not w.Research.available(w,0,"recovery"), "Faction research effects")
	w.elapsed_time = 65.0
	w.events.tick(1.0)
	hud._refresh_hud()
	check(w.events.weather == 1 and hud._mission_label.text.contains("雨") and not w.events.crates.is_empty(), "Rain and random supplies")
	var item: Dictionary = w.events.crates[0]
	w.spawn_unit(0,"gi",item.pos)
	w.events.tick(1.0)
	check(w.events.crates.is_empty(), "Ground pickup consumes crate")
	w.elapsed_time = 165.0
	w.events.tick(1.0)
	check(w.events.night and w.events.weather == 2 and w.sight(radar) < radar.sight_range, "Night and fog reduce sight")
	var forest := Vector2i(8,18)
	map.set_tile(forest, GameData.TileType.TREE)
	w.apply_area_damage(map.cell_to_world(forest), 50.0, 30.0, "siege", 0)
	check(map.is_walkable_tile(forest), "Terrain destruction opens path")
	gate.activate()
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
	check(w.find_first_building(0,"gate").open and map.is_walkable_tile(gate.grid_origin) and w.find_first_building(0,"wall").upgraded, "Open gates and upgraded defenses survive load")
	var fleet := w.get_team_units(0)
	check(fleet.any(func(u): return u.entity_id == "wing" and u.is_air and u.fuel == fuel) and fleet.any(func(u): return u.entity_id == "carrier" and u.passengers.size() == 1), "Flight and transport states survive load")
	check(w.events.night and w.events.weather == 2 and "ore" in w.team_state[0].tech and map.is_walkable_tile(forest), "Weather, research and terrain survive load")
	miner = fleet.filter(func(u): return u.can_harvest)[0]
	before = w.get_credits(0)
	miner._physics_process(0.4)
	miner._physics_process(0.05)
	check(w.get_credits(0) == before + 250 and miner.order_mode == Unit.OrderMode.MOVE, "Miner resumes unloading, applies research and follows queued order")
	w.enqueue_item(0, "cutter")
	w.enqueue_item(0, "wing")
	w._process_queues(1)
	w.find_first_building(0, "dock").take_damage(99999, "siege", 1)
	w._process_queues(1)
	check(w.get_queue_size(0,"vehicle") == 1 and w.team_state[0].queues.vehicle[0].id == "wing", "Losing shipyard preserves aircraft production")
	main._start_match({"seed":444})
	w.elapsed_time = 47
	w.events.tick(1.0)
	var task: String = w.events.objective
	check(task != "", "Timed optional objective issued")
	before = w.get_credits(0)
	w.capture_building(w.find_first_building(8,task),0,"allied")
	w.events.tick(1.0)
	check(w.get_credits(0) == before + 750 and w.events.objective == "", "Optional objective reward")
