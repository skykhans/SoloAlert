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
	deploy.rows[0].get_child(1).select(4)
	deploy.rows[1].get_child(1).select(6)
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
	verify_standard_rules()
	verify_catalog()
	verify_country_rosters()
	verify_producer_capture()
	verify_placement()
	verify_producer_loss()
	verify_legacy_save()
	verify_controls()
	verify_timing()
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

func verify_skirmish() -> void:
	main._show_lobby()
	var lobby := main._lobby_screen
	var buttons := lobby.find_children("*", "Button", true, false)
	var setup: Button = buttons.filter(func(b): return b.text.contains("调整数量"))[0]
	var play: Button = buttons.filter(func(b): return b.text.contains("立即出击"))[0]
	for n in range(1, 8):
		setup.pressed.emit()
		var dialog = lobby.get_child(-1)
		dialog.count.select(n - 1)
		dialog.validate()
		check(not dialog.get_ok_button().disabled and dialog.seats.size() == n + 1, "Configure %d local AI" % n)
		dialog.confirmed.emit()
		dialog.hide()
		play.pressed.emit()
		check(w.commanders.size() == n and not w.commanders.has(0) and range(1, n + 1).all(func(i): return w.commanders[i].team == i and w.commanders[i].difficulty == w.match_config.ai_difficulty), "Only seat zero is human with %d AI" % n)
		check(w.save_match() and w.load_match() and w.commanders.size() == n, "Load %d local AI" % n)
		main._restart_match()
		check(w.team_state.size() == n + 1 and w.commanders.size() == n, "Restart with %d local AI" % n)
		hud.return_to_lobby_requested.emit()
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
	w.place_building(1, "iron_curtain", w.spawn_points[1] + Vector2i(4, 0), true)
	w.team_state[1].support_ready = true
	runner.position = base + Vector2(110,0)
	ai._observe()
	ai._coordinate_army()
	check(w.buildings[1].iron_curtain_timer > 0 and not w.team_state[1].support_ready, "AI uses available support when threatened")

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
	var mb := InputEventMouseButton.new()
	mb.position = w.get_canvas_transform() * pos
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

func press_key(code: Key, ctrl := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.ctrl_pressed = ctrl
	for down in [true, false]:
		event.pressed = down
		get_viewport().push_input(event, true)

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
	mouse_order(anchor, MOUSE_BUTTON_RIGHT)
	cam.jump_to(center + Vector2(160, 0))
	press_key(KEY_1)
	check(a.selected and b.selected and cam.position == center + Vector2(160, 0), "Control group recall leaves camera in place")
	press_key(KEY_1)
	check(cam.position == center, "Double tap centers on control group")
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
	mouse_order(center, MOUSE_BUTTON_MIDDLE, drag)
	check((cam.position - center).is_equal_approx(-drag / cam.zoom) and not cam._middle_dragging, "Middle drag follows screen pixels at zoom")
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
	var held := InputEventMouseButton.new()
	held.button_index = MOUSE_BUTTON_LEFT
	held.position = w.get_canvas_transform() * anchor
	held.pressed = true
	get_viewport().push_input(held, true)
	press_key(KEY_P)
	held.pressed = false
	get_viewport().push_input(held, true)
	check(w.cursor_mode == BattleWorld.CursorMode.PATROL and not w._box_selecting and yard.selected, "Mode switch cancels unfinished drag")
	w.cancel_action()
	w._clear_selection()
	w._add_to_selection(a)
	press_key(KEY_S)
	var plant := w.place_building(0, "power_plant", Vector2i(6, 62), true)
	w.place_building(0, "radar", Vector2i(12, 62), true)
	var radar := hud._minimap
	var point := radar.get_global_rect().get_center() + Vector2(22, 12)
	var pan := Vector2(-16, 7)
	mouse_order(w.get_canvas_transform().affine_inverse() * point, MOUSE_BUTTON_LEFT, pan)
	check(cam.position.distance_to(radar._local_to_world(point + pan - radar.global_position)) < 1 and not radar._dragging, "Powered minimap drag pans and releases")
	mouse_order(w.get_canvas_transform().affine_inverse() * point, MOUSE_BUTTON_RIGHT)
	check(a.order_mode == Unit.OrderMode.MOVE and a.selected, "Minimap right click issues an order")
	press_key(KEY_S)
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
		held.button_index = button
		held.pressed = true
		get_viewport().push_input(held, true)
		check(w._box_selecting if button == MOUSE_BUTTON_LEFT else cam._middle_dragging, "Drag starts before pause %d" % button)
		hud._set_paused(true)
		var tab_before := hud.active_tab
		press_key(KEY_Q if tab_before != "main" else KEY_R)
		check(hud.active_tab == tab_before and not w._box_selecting and not cam._middle_dragging, "Pause clears pointer gestures and locks production tabs %d" % button)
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
		"both": {"main":"power_plant refinery barracks war_factory radar tech_center service dock", "defense":"wall", "none":"con_yard", "neutral":"oil hospital depot outpost", "infantry":"engineer", "vehicle":"harvester mcv ferry cutter"},
		"allied": {"main":"airfield spy_satellite", "defense":"pillbox patriot prism_tower weather_controller chronosphere", "infantry":"gi sky_trooper tanya chrono_legion", "vehicle":"ifv grizzly_tank mirage_tank prism_tank wing"},
		"soviet": {"main":"nuclear_reactor", "defense":"sentry_gun flak_cannon tesla_coil nuclear_silo iron_curtain", "infantry":"conscript flak_trooper tesla_trooper", "vehicle":"terror_drone flak_track rhino_tank v3_launcher tesla_tank apocalypse_tank kirov"}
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
				if tab == "vehicle": producer = {"ferry":"dock", "cutter":"dock", "wing":"airfield"}.get(id, "war_factory")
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
			for id in ["power_plant", "barracks", "refinery", "war_factory", "radar", "tech_center"]:
				w.place_building(0, id, cell, true)
				cell.x += 4
			w.place_building(0, "dock", Vector2i(12,54), true)
			if faction == "allied": w.place_building(0, "airfield", cell, true)
			var shown := []
			for tab in ["main", "defense", "infantry", "vehicle"]:
				hud._switch_tab(tab)
				for slot in hud._item_slots:
					if slot.id in shown or slot.btn.disabled: errors.append("slot " + slot.id)
					if slot.btn.get_child(0).texture != SpriteAtlas.get_icon(slot.id, faction): errors.append("icon " + slot.id)
					shown.append(slot.id)
			for d in all_items:
				var allowed: bool = d.tab not in ["none", "neutral"] and d.faction in ["both", faction] and (d.id != "tesla_tank" or country == "苏联")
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
		w.capture_building(factory, 0)
		w.handle_click(barracks.position)
		w.handle_click(factory.position)
		var ai := SkirmishAI.new()
		ai.setup(w, 0, faction, "normal")
		check(GameData.UNITS[ai._pick_vehicle()].faction == other and GameData.UNITS[ai._pick_infantry()].faction == other, "AI follows captured primary facilities")
		ai.free()
		hud._switch_tab("vehicle")
		var miner_name := "武装采矿车" if other == "soviet" else "超时空采矿车"
		check(hud._item_slots.any(func(slot): return slot.id == "harvester" and slot.def.name == miner_name) and w.enqueue_item(0, "harvester"), "Shared variant matches selected factory")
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
	for kind in ["mode", "scripted", "seat_count", "seat_id", "captured", "passenger", "queue", "ready", "wrong_origin", "wrong_country"]:
		var invalid := saved.duplicate(true)
		match kind:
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
				for entity in snapshot.entities:
					if not entity.passengers.is_empty(): entity.passengers[0].id = "obsolete_unit"
				invalid.snapshot = Marshalls.variant_to_base64(snapshot)
			"queue": invalid.team_state["0"].queues.infantry[0].id = "obsolete_unit"
			"ready": invalid.team_state["0"].ready_building = "outpost"
			"wrong_origin":
				invalid.team_state["0"].ready_building = "sentry_gun"
				invalid.team_state["0"].ready_faction = "allied"
			"wrong_country": invalid.team_state["0"].country = "古巴"
		var contents := JSON.stringify(invalid)
		file = FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
		file.store_string(contents)
		file.close()
		check(not w.load_match() and FileAccess.get_file_as_string(w.SAVE_PATH) == contents and w.get_team_units(0)[0] == soldier, "Incompatible %s preserves file and live match" % kind)
