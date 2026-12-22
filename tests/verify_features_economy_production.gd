extends "res://tests/lib/feature_test_base.gd"

func run_suite() -> void:
	verify_factory_lines()
	verify_column_and_mining()
	verify_ground_production()
	verify_special_buildings()
	verify_producer_capture()
	verify_placement()
	verify_structure_queue()
	verify_wall_line()
	verify_service_orders()
	verify_mining_routes()
	verify_refinery_queue()
	verify_producer_loss()
	verify_parallel_tracks()
	verify_legacy_prices()
	verify_production_funding()
	verify_production_speed()

func verify_factory_lines() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":"allied", "troops":0, "fog_enabled":false})
	for x in range(14, 40):
		for y in range(37, 55): w.battle_map.set_tile(Vector2i(x, y), GameData.TileType.GRASS)
	var first := w.place_building(0, "war_factory", Vector2i(16, 40), true)
	var second := w.place_building(0, "war_factory", Vector2i(25, 40), true)
	w._add_to_selection(second)
	w.enqueue_item(0, "ifv")
	w._clear_selection()
	check(w.get_queue_size(0, "vehicle") == 1, "Sidebar still shows an order from the secondary factory after deselection")
	w.cancel_queue(0, "vehicle")
	first.rally_point = first.position + Vector2.DOWN * 200
	second.rally_point = second.position + Vector2.RIGHT * 200
	w._add_to_selection(first)
	check(w.enqueue_item(0, "grizzly_tank"), "First factory accepts armor")
	w.handle_click(second.position)
	check(w.get_queue_size(0, "vehicle") == 0 and w.enqueue_item(0, "ifv"), "Second factory starts with an independent line")
	w.team_state[0].credits = 21
	w._process_queues(1.0)
	var second_line := w.get_active_queue_entry(0, "vehicle")
	w.handle_click(first.position)
	var first_line := w.get_active_queue_entry(0, "vehicle")
	check(first_line.paid == 11 and second_line.paid == 10 and first.producing and second.producing, "Two operating gantries split a limited budget fairly")
	w.toggle_pause_or_cancel(0, "grizzly_tank")
	check(w.save_match() and w.load_match(), "Parallel production survives save and load")
	first = w.find_primary_building(0, "war_factory")
	second = w.get_team_buildings(0).filter(func(b): return b.entity_id == "war_factory" and not b.is_primary)[0]
	w.team_state[0].credits = 10000
	w._process_queues(60)
	check(w.get_active_queue_entry(0, "vehicle").paused and w.units.back().entity_id == "ifv" and w.units.back().target_pos.distance_to(second.rally_point) < 36, "Only the active line exits to its own rally point")
	w.enqueue_item(0, "grizzly_tank")
	w._process_queues(60)
	check(w.units.back().target_pos.distance_to(first.rally_point) < 36, "First line resumes with the original rally")
	w.enqueue_item(0, "grizzly_tank")
	w.handle_click(second.position)
	w.enqueue_item(0, "grizzly_tank")
	w._process_queues(1)
	var refund: int = w.get_active_queue_entry(0, "vehicle").paid
	var balance := w.get_credits(0)
	w.capture_building(second, 1)
	check(w.get_credits(0) == balance + refund and w.get_queue_size(0, "vehicle") == 1, "Capture refunds the lost line without cancelling the other factory")
	var bay := w.place_building(0, "service", Vector2i(32, 46), true)
	var post := bay.position + Vector2.DOWN * 128
	var guard := w.spawn_unit(0, "grizzly_tank", post)
	guard.order_guard()
	guard.hp -= 60
	bay._process(0.8)
	check(guard.order_mode == Unit.OrderMode.SEEK_SERVICE and guard.orders.size() == 1 and guard.orders[0].value == post, "Automatic repair remembers the guard post")
	for i in 220:
		guard._physics_process(0.05)
		bay._process(0.05)
	check(guard.hp == guard.max_hp and guard.order_mode == Unit.OrderMode.GUARD and guard.position.distance_to(post) < 4, "Vehicle returns to its post after repairs")

func verify_production_funding() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":"allied"})
	var x := 14
	for id in ["power_plant", "refinery", "barracks", "war_factory", "airfield", "dock"]:
		w.place_building(0, id, Vector2i(x, 64), true)
		x += 5
	var items := ["power_plant", "wall", "gi", "ifv", "wing", "ferry"]
	check(items.all(func(id): return w.enqueue_item(0, id)), "Six orders compete for funds")
	var payments := func(): return GameData.TRACKS.map(func(track): return int(w.get_active_queue_entry(0, track).get("paid", 0)))
	w.team_state[0].credits = 61
	w._process_queues(60)
	check(w.get_credits(0) == 0 and payments.call() == [11,10,10,10,10,10], "Equal funding with one indivisible credit")
	w.team_state[0].priority_track = "naval" # Legacy save with a preferred production line.
	w.toggle_pause_or_cancel(0, "ferry")
	check(w.save_match() and w.load_match() and not w.team_state[0].has("priority_track"), "Loading discards the former funding preference")
	w.team_state[0].credits = 6
	w._process_queues(60)
	check(payments.call() == [12,12,11,11,11,10], "Paused lines skip payment and the saved rotation assigns the extra credit")
	w.enqueue_item(0, "ferry")
	w.team_state[0].credits = 18
	w._process_queues(60)
	var ship := w.get_active_queue_entry(0, "naval")
	check(payments.call() == [15,15,14,14,14,13] and is_equal_approx(ship.progress, 13.0 / ship.cost), "Resumed naval orders receive the same share as all other lines")
	for track in GameData.TRACKS: w.cancel_queue(0, track)
	check(w.get_credits(0) == 85, "Cancel refunds exactly the six lines' combined payments")
	for id in items: w.enqueue_item(0, id)
	var share: int = GameData.BUILDINGS.wall.cost + 10
	w.team_state[0].credits = GameData.BUILDINGS.wall.cost + 5 * share
	w._process_queues(60)
	check(w.get_ready_building(0, "defense") == "wall" and payments.call() == [share,0,share,share,share,share] and w.get_credits(0) == 0, "A small bill is capped and its unused share redistributed")

func verify_production_speed() -> void:
	for count in [1, 5]:
		main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":"allied"})
		w.place_building(0, "power_plant", Vector2i(12,65), true)
		for i in count: w.place_building(0, "barracks", Vector2i(16 + i * 4,65), true)
		var before := w.count_unit_type(0, "gi")
		var cash := w.get_credits(0)
		w.enqueue_item(0, "gi", true)
		for i in 4: w._process_queues(1.4)
		var produced := 2 if count == 1 else 4
		check(w.count_unit_type(0, "gi") == before + produced and w.get_credits(0) == cash - produced * GameData.UNITS.gi.cost, "%d barracks produce %d paid infantry in 5.6 seconds" % [count, produced])

	main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":"allied"})
	for i in 4: w.place_building(0, "power_plant", Vector2i(16 + i * 4,65), true)
	var factory := w.place_building(0, "war_factory", Vector2i(16,61), true)
	w.place_building(0, "airfield", Vector2i(20,61), true)
	w.place_building(0, "dock", Vector2i(12,52), true)
	for id in ["grizzly_tank", "wing", "ferry"]: w.enqueue_item(0, id)
	w._add_to_selection(factory)
	w._process_queues(1.0)
	var second := w.place_building(0, "war_factory", Vector2i(24,61), true)
	w.place_building(0, "war_factory", Vector2i(28,61), true, "soviet")
	w._process_queues(1.0)
	var tank := w.get_active_queue_entry(0, "vehicle")
	var plane := w.get_active_queue_entry(0, "air")
	var ship := w.get_active_queue_entry(0, "naval")
	check(is_equal_approx(tank.progress * tank.duration, 2.25) and "1.25×" in hud._selection_detail.text, "Only matching factories accelerate a tank in progress and update the HUD")
	check(is_equal_approx(plane.progress * plane.duration, 2.0) and is_equal_approx(ship.progress * ship.duration, 2.0), "Tank factories leave ships and fighters unchanged")
	w.sell_building(second)
	w.place_building(0, "airfield", Vector2i(32,61), true)
	w.place_building(0, "dock", Vector2i(16,52), true)
	w._process_queues(1.0)
	check(is_equal_approx(tank.progress * tank.duration, 3.25) and "1.00×" in hud._selection_detail.text, "Selling the second factory preserves tank progress at normal speed")
	check(is_equal_approx(plane.progress * plane.duration, 3.25) and is_equal_approx(ship.progress * ship.duration, 3.25), "Second airfield and dock accelerate their own orders")
	w.team_state[0].blackout = 5.0
	w._process_queues(1.0)
	check(is_equal_approx(plane.progress * plane.duration, 3.25 + 1.25 * 0.45) and "0.45×" in hud._selection_detail.text, "Low power scales the current production rate and readout")

func verify_parallel_tracks() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "starting_credits":10000, "fog_enabled":false})
	var x := 14
	for id in ["power_plant", "refinery", "barracks", "war_factory", "airfield", "dock"]:
		w.place_building(0, id, Vector2i(x, 64), true)
		x += 5
	var miner: Unit = w.units.back()
	miner.order_harvest_cell(Vector2i(26,40))
	miner.cargo = 50
	miner.take_damage(30.0, "cannon", 1)
	check(miner.order_mode == Unit.OrderMode.RETURN_ORE and miner.avoid_until == 20.0, "Loaded miner withdraws and remembers danger")
	var items := ["power_plant", "wall", "gi", "ifv", "wing", "ferry"]
	check(items.all(func(id): return w.enqueue_item(0, id)), "All six production tracks accept orders")
	w._process_queues(0.25)
	var paid := 0
	for track in GameData.TRACKS:
		var entry := w.get_active_queue_entry(0, track)
		check(entry.get("paid", 0) > 0, "Parallel spending on " + track)
		paid += entry.get("paid", 0)
	for id in items:
		for batch in 20: w.enqueue_item(0, id, true)
	check(w.get_credits(0) == 10000 - paid and w.save_match() and w.load_match() and items.all(func(id): return w.get_item_queue_count(0, id) == 101), "All six production tracks retain 101 orders apiece across save and restore")
	for id in items:
		for batch in 20: w.toggle_pause_or_cancel(0, id, true)
	check(items.all(func(id): return w.get_item_queue_count(0, id) == 1) and w.get_credits(0) == 10000 - paid, "Batch cancellation leaves each paid order intact")
	w._process_queues(60.0)
	check(w.get_ready_building(0, "building") == "power_plant" and w.get_ready_building(0, "defense") == "wall", "Two independent placement slots")
	var balance := w.get_credits(0)
	w.cancel_queue(0, "building")
	check(w.get_ready_building(0, "defense") == "wall" and w.get_credits(0) == balance + GameData.BUILDINGS.power_plant.cost, "Canceling one placement refunds only that slot")
	w.cancel_queue(0, "naval")
	for id in ["ifv", "wing", "ferry"]: w.enqueue_item(0, id)
	w.save_match()
	var old: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	old.version = 4
	for team in old.team_state.values():
		team.erase("funding_cursor")
		team.ready_building = team.ready_defense
		team.erase("ready_defense")
		if team.has("defense_faction"):
			team.ready_faction = team.defense_faction
			team.erase("defense_faction")
		team.queues.vehicle.append_array(team.queues.air + team.queues.naval)
		for track in ["defense", "air", "naval"]: team.queues.erase(track)
	var file := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(old))
	file.close()
	check(w.load_match() and w.get_ready_building(0, "defense") == "wall" and ["vehicle", "air", "naval"].all(func(track): return w.get_queue_size(0, track) == 1), "V4 mixed vehicle orders split correctly and retain ready defenses")
	check(w.team_state[0].funding_cursor == 0, "Older saves start at the first production line")

func verify_legacy_prices() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":"allied", "troops":0, "fog_enabled":false})
	w.place_building(0, "dock", Vector2i(12,52), true)
	w.enqueue_item(0, "ferry")
	w.enqueue_item(0, "power_plant")
	var save := MatchPersistence.capture(w)
	save.version = 11
	var queues: Dictionary = save.team_state[0].queues
	queues.naval[0].merge({"cost":780, "paid":390, "progress":0.5}, true)
	queues.building[0].merge({"cost":300, "paid":150, "progress":0.5}, true)
	check(MatchPersistence.write_file(save, w.SAVE_PATH) and w.load_match(), "Load old ship and building prices")
	var balance := w.get_credits(0)
	w.cancel_queue(0, "building")
	check(w.get_credits(0) == balance + 150, "A migrated order refunds only its original payment")
	w._process_queues(60.0)
	check(w.count_unit_type(0, "ferry") == 1 and w.get_credits(0) == balance + 150 - (1170 - 390), "The shipyard charges only the remaining balance at the new price")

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

func verify_structure_queue() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var site := w.find_first_building(0, "con_yard").grid_origin + Vector2i(4, 0)
	for x in 2:
		for y in 2: w.battle_map.set_tile(site + Vector2i(x,y), GameData.TileType.DIRT)
	w.place_building(0, "power_plant", Vector2i(16,60), true)
	var cash := w.get_credits(0)
	hud._switch_tab("main")
	hud._on_slot_left_click("power_plant", true)
	var icon: Dictionary = hud._item_slots.filter(func(slot): return slot.id == "power_plant")[0]
	check(icon.badge.text == "x5", "Shift queues five buildings")
	hud._on_slot_right_click("power_plant", true)
	check(w.get_queue_size(0, "building") == 1 and w.get_active_queue_entry(0, "building").paused, "Bulk removal pauses the active building")
	hud._on_slot_left_click("power_plant", true)
	hud._on_slot_left_click("barracks", false)
	hud._on_slot_left_click("refinery", false)
	w._process_queues(10)
	hud._on_slot_left_click("power_plant", true)
	hud._on_slot_left_click("power_plant", true)
	check(icon.badge.text == "就绪+10" and w.get_queue_size(0, "building") == 12, "Shift appends complete batches behind a ready building")
	w._process_queues(60)
	check(w.get_ready_building(0) == "power_plant" and w.get_active_queue_entry(0, "building").is_empty() and w.get_credits(0) == cash - GameData.BUILDINGS.power_plant.cost, "Waiting orders neither spend nor replace the completed building")
	check(w.save_match() and w.load_match(), "Long mixed queue and ready building survive reload")
	hud._on_slot_right_click("power_plant", true)
	hud._on_slot_right_click("barracks")
	check(w.get_item_queue_count(0, "power_plant") == 6 and w.get_item_queue_count(0, "barracks") == 0, "Right click removes waiting orders without pausing or refunding a ready building")
	check(w.place_building(0, "power_plant", site) != null and w.get_active_queue_entry(0, "building").id == "refinery", "Placement starts the next remaining order")
	w._process_queues(60)
	hud._on_slot_right_click("refinery")
	check(w.get_credits(0) == cash - GameData.BUILDINGS.power_plant.cost and w.get_active_queue_entry(0, "building").id == "power_plant", "Canceling a completed structure refunds it and unlocks the next order")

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
	check(w.get_ready_building(0, "defense") == "wall" and w.count_building_type(0, "wall") == 0, "Focus loss cancels wall gesture without spending the ready segment")
	map.set_tile(start + Vector2i(2,0), GameData.TileType.WATER)
	mouse_order(map.cell_to_world(start), MOUSE_BUTTON_LEFT, Vector2(4 * GameData.TILE_SIZE, 5) * w.camera.zoom)
	check(w.get_ready_building(0, "defense") == "wall" and w.get_credits(0) == cash - price, "Blocked wall line preserves the ready segment")
	map.set_tile(start + Vector2i(2,0), GameData.TileType.DIRT)
	w.place_building(0, "barracks", Vector2i(16,60), true)
	check(w.enqueue_item(0, "wall") and w.enqueue_item(0, "pillbox"), "Defenses queue behind a ready wall")
	mouse_order(map.cell_to_world(start + Vector2i(4,0)), MOUSE_BUTTON_LEFT, Vector2(-4 * GameData.TILE_SIZE, 5) * w.camera.zoom)
	check(w.count_building_type(0, "wall") == 1 and w.get_queue_size(0, "defense") == 2 and w.get_credits(0) == cash - price, "Reverse drag places one paid segment and reuses the queued wall")
	w._process_queues(0.5)
	w.toggle_pause_or_cancel(0, "wall")
	w._process_queues(10)
	check(w.get_credits(0) == cash - price - price / 2 and w.save_match() and w.load_match(), "Paused wall line survives reload with its partial payment")
	w.enqueue_item(0, "wall")
	for i in 4: w._process_queues(1)
	check(w.count_building_type(0, "wall") == 5 and w.get_item_queue_count(0, "wall") == 0 and w.get_credits(0) == cash - 5 * price and not map.is_walkable_tile(start), "Wall line finishes at the endpoint and charges once per tile")
	var defense := w.get_active_queue_entry(0, "defense")
	check(defense.id == "pillbox" and not defense.has("wall_line") and defense.paid == 0, "Wall line leaves the next defense intact")
	w.cancel_queue(0, "defense")
	w.enqueue_item(0, "wall")
	w._process_queues(2)
	hud._on_slot_left_click("wall", false)
	mouse_order(map.cell_to_world(start + Vector2i.DOWN), MOUSE_BUTTON_LEFT, Vector2(2, 2 * GameData.TILE_SIZE) * w.camera.zoom)
	var blocker := w.spawn_unit(0, "gi", map.cell_to_world(start + Vector2i(0,2)))
	w._process_queues(1)
	check(w.count_building_type(0, "wall") == 6 and w.get_ready_building(0, "defense") == "wall" and w.get_queue_size(0, "defense") == 0, "New blocker halts automatic placement without losing payment")
	w._remove_entity(blocker)
	w.cancel_queue(0, "defense")
	check(w.get_credits(0) == cash - 6 * price, "Only the unplaced wall segment is refunded")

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
	check(car.order_mode == Unit.OrderMode.GUARD and car.target_entity == null, "Unloading the engineer cancels directed repairs and restores guard duty")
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
	w._check_harvesters()
	check(w._harvest_warning == "HARVEST_NO_REFINERY", "A stranded loaded miner reports the missing route")
	var chrono := w.spawn_unit(0, "harvester", pos, "allied")
	chrono.cargo = 100
	chrono.order_return_refinery(north)
	chrono._physics_process(0.4)
	check(chrono.cargo == 0 and chrono.position.distance_to(north.position) <= north.radius + 32, "Loaded teleporting miner can reach the opposite bank")
	var south := w.place_building(0, "refinery", Vector2i(8, 76), true)
	truck._physics_process(0.5)
	check(truck.target_refinery == south and not truck.path.is_empty(), "A new accessible refinery restarts ground deliveries")
	w._check_harvesters()
	check(w._harvest_warning.is_empty(), "A just-unloaded truck does not report an ore shortage")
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
	map.ore_amounts.clear()
	truck.cargo = 0
	truck._physics_process(0.1)
	var reports := w.battle_log.size()
	w._check_harvesters()
	w._check_harvesters()
	check(w.battle_log.size() == reports + 1 and w.battle_log.front().text.contains(tr("HARVEST_DEPLETED")), "Exhausted ore warns only once")
	map.set_tile(Vector2i(29, 52), GameData.TileType.ORE)
	for u in w.get_team_units(0):
		if u.can_harvest: u.order_harvest_cell(Vector2i(29, 52))
	w._check_harvesters()
	check(w._harvest_warning.is_empty(), "Restarting harvest clears the warning")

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
	var front := w.get_active_queue_entry(0, "air")
	var retained := w.get_queue(0, "air")[3] as Dictionary
	spare.take_damage(99999, "siege", 1)
	check(w.get_queue_size(0, "air") == 8 and is_same(retained, w.get_queue(0, "air")[3]) and w.get_credits(0) == balance - front.paid, "Losing spare pads preserves all aircraft orders in sequence")
	airport.take_damage(99999, "siege", 1)
	check(w.get_queue_size(0, "air") == 0 and w.get_credits(0) == balance, "Last airport refunds paid amount once")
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
