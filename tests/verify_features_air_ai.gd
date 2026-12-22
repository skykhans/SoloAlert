extends "res://tests/lib/feature_test_base.gd"

func run_suite() -> void:
	verify_adaptive_command()
	verify_bridge_interdiction()
	verify_strategy()
	verify_staged_assault()
	verify_observed_counters()
	verify_coalition()
	verify_joint_operations()
	verify_allied_relief()
	verify_airfields()
	verify_sortie_orders()
	verify_aircraft_reload()
	verify_airlift()
	verify_airdrop()
	verify_ai_economy()
	verify_ai_growth()
	verify_ai_tactics()
	verify_ai_endgame()
	verify_ai_beachhead()
	verify_landing_ship()
	verify_air_cover()

func verify_adaptive_command() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "troops":0, "fog_enabled":false, "enemy_faction":"allied"})
	var ai: SkirmishAI = w.commanders[1]
	ai.style = SkirmishAI.Style.AIR
	var home := w.find_first_building(1, "con_yard").position
	for y in range(28, 51):
		for x in range(20, 61): w.battle_map.set_tile(Vector2i(x,y), GameData.TileType.GRASS)
	var factory := w.place_building(0, "war_factory", Vector2i(23, 35), true)
	var aa := w.place_building(0, "patriot", Vector2i(27, 35), true)
	var exposed := w.place_building(0, "refinery", Vector2i(49, 35), true)
	ai._contacts.assign([factory, aa, exposed])
	ai._remember_composition()
	var intel := ai._tactical._assess_threats_and_targets(w.get_team_buildings(1), [])
	check(intel.primary == factory and intel.air_primary == exposed, "Scouted air cover redirects aircraft independently of the ground objective")
	var runway := w.place_building(1, "airfield", Vector2i(54, 43), true)
	var wings: Array[Unit] = []
	for i in 2:
		var jet := w.spawn_unit(1, "wing", runway.position)
		w.reserve_air_slot(jet)
		wings.append(jet)
	var spawn := w.spawn_points[0]
	ai._contacts.assign([w.place_building(0, "patriot", spawn + Vector2i(3, 0), true),
		w.place_building(0, "patriot", spawn + Vector2i(3, 2), true)])
	ai._remember_composition()
	ai._tactical._dispatch_scouts([], wings)
	check(wings[0].order_mode == Unit.OrderMode.IDLE, "A scout avoids a spawn covered by two spotted batteries")
	ai._contacts.assign([factory, aa, exposed])
	ai._remember_composition()
	var launched := wings.duplicate()
	ai._tactical._dispatch_air_and_drops([], wings, intel)
	check(launched.all(func(jet): return jet.target_entity == exposed), "A pair of fighters focuses the exposed refinery")
	ai._contacts.clear()
	for i in 4: ai._contacts.append(w.spawn_unit(0, "grizzly_tank", home + Vector2(150, i * 25)))
	ai._remember_composition()
	check(ai.strategy == SkirmishAI.Strategy.ENTRENCH and ai._tactical._air_cover(factory.position) == 0, "Home pressure suspends expansion and expired AA contacts do not reveal live positions")
	w.elapsed_time = 6
	ai._remember_composition()
	check(ai.counter_demand("armor", 4) == 6, "Repeated armor sightings increase counter production")
	ai._contacts.clear()
	ai.style = SkirmishAI.Style.ECONOMY
	var squad: Array[Unit] = []
	for i in 4: squad.append(w.spawn_unit(1, "rhino_tank", exposed.position + Vector2(170, i * 25)))
	ai._remember_composition()
	check(ai.strategy == SkirmishAI.Strategy.EXPAND, "A secure economy commander expands with a standing reserve")
	w.elapsed_time = 200
	for i in 9: w.spawn_unit(1, "rhino_tank", home + Vector2(-120, i * 25))
	ai._remember_composition()
	check(ai.strategy == SkirmishAI.Strategy.COMMIT and ai.counter_demand("armor", 0) == 0, "Massed troops commit and stale counter demand expires")
	ai._contacts.assign([exposed])
	ai._offensive = {"point":exposed.position, "start":150.0, "size_sent":4}
	for tank in squad:
		tank.order_attack(exposed)
		tank.offensive_start = 150.0
	ai._tactical._regroup_survivors(squad, home)
	check(ai.failed_waves == 1 and squad[0].order_mode == Unit.OrderMode.MOVE and not squad[0].orders.is_empty(), "A stalled assault changes approach even with no casualties")

func verify_bridge_interdiction() -> void:
	main._start_match({"map_id":"twin_bridges", "seed":2026, "troops":0})
	var ai: SkirmishAI = w.commanders[1]
	ai.style = SkirmishAI.Style.RAID
	var br := w.battle_map.bridges[0]
	var origin: Vector2 = br.center + Vector2.ONE.normalized() * 235
	var gun := w.spawn_unit(1, "v3_launcher", w.battle_map.cell_to_world(w.battle_map.find_nearest_walkable(w.battle_map.world_to_cell(origin))))
	var miner := w.spawn_unit(0, "harvester", br.center)
	var ally := w.spawn_unit(1, "conscript", br.center)
	ai._contacts.assign([miner])
	ai._tactical._interdict_bridge([gun])
	check(gun.order_mode == Unit.OrderMode.IDLE, "Friendly traffic prevents demolition")
	ally.take_damage(10000, "cannon", 0)
	ai._tactical._interdict_bridge([gun])
	check(gun.order_mode == Unit.OrderMode.ATTACK_GROUND and gun.target_pos == br.center, "Raiders interdict a scouted mining crossing")
	w.battle_map.damage_bridge_near(br.center, 64, br.max_hp)
	ai._tactical._interdict_bridge([gun])
	check(gun.order_mode != Unit.OrderMode.ATTACK_GROUND and ai._broken_bridge() == -1, "Demolition ends fire and holds friendly engineers back")
	w.elapsed_time += 30
	check(ai._broken_bridge() == br.id, "Engineers can restore the crossing after the denial period")

func verify_coalition() -> void:
	var seats := [{"side":0,"spawn":0,"faction":"allied"}, {"side":0,"spawn":1,"faction":"soviet"}, {"side":2,"spawn":2,"faction":"allied"}]
	main._start_match({"map_id":"ore_valley", "seed":2026, "troops":0, "rules":{"coalition":true}, "seats":seats})
	var first: SkirmishAI = w.commanders[1]
	var second: SkirmishAI = w.commanders[2]
	var point := w.battle_map.cell_to_world(w.spawn_points[0])
	for i in 5:
		w.spawn_unit(1, "rhino_tank", w.battle_map.cell_to_world(Vector2i(42 + i, 38)))
		w.spawn_unit(2, "grizzly_tank", w.battle_map.cell_to_world(Vector2i(42 + i, 39)))
	first._observe()
	first._coordinate_army()
	second._coordinate_army()
	check(first._contacts.is_empty() and first._offensive.get("point") == point and first._attack_cd == 8.0, "A full squad probes the player's spawn through fog without hidden intel")
	check(w.get_team_units(2).filter(func(u): return u.order_mode == Unit.OrderMode.ATTACK_MOVE and u.target_pos == point).size() == 3, "Second AI joins the opening attack at the occupied player spawn")
	main._start_match({"map_id":"ore_valley", "seed":2026, "rules":{"coalition":false}, "seats":seats})
	check(not w.allied(0, 1) and not w.allied(1, 2) and not w.commanders[1].coalition_enemy, "Even legacy custom teams cannot assign the player an ally")

func verify_joint_operations() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "troops":0, "fog_enabled":false, "seats":[
		{"side":0,"spawn":0,"faction":"allied"}, {"side":1,"spawn":1,"faction":"soviet"}, {"side":1,"spawn":2,"faction":"allied"}]})
	var ai: SkirmishAI = w.commanders[1]
	var ally: SkirmishAI = w.commanders[2]
	var home := w.find_first_building(1, "con_yard").position
	var point := w.battle_map.cell_to_world(w.battle_map.find_nearest_walkable(Vector2i(38, 38)))
	for i in 4:
		var enemy := w.spawn_unit(0, "grizzly_tank", point + Vector2.RIGHT * 12 * i)
		ai._contacts.append(enemy)
		w.spawn_unit(2, "grizzly_tank", point + Vector2.DOWN * (180 + 20 * i))
	ai._remember_composition()
	check(ai.remembered_count("armor", 0) == 4, "Scouts retain armor counts through a short loss of vision")
	ai._offensive = {"point":point, "start":0.0, "size_sent":6}
	ally._coordinate_army()
	check(w.get_team_units(2).filter(func(u): return u.order_mode == Unit.OrderMode.ATTACK_MOVE and u.target_pos == point).size() == 3, "Ally commits three quarters of its reserve to a joint offensive")
	var lone := w.spawn_unit(1, "rhino_tank", point + Vector2.UP * 90)
	lone.order_attack_move(point)
	lone.offensive_start = 0.0
	var escorts: Array[Unit] = []
	for i in 5:
		var escort := w.spawn_unit(1, "flak_track", point + Vector2.UP * (120 + i * 32))
		escort.offensive_start = 0.0
		escort.issue(Unit.OrderMode.FOLLOW, lone)
		escorts.append(escort)
	w.elapsed_time = 5.0
	ai._tactical._regroup_survivors(w.get_team_units(1), home)
	check(lone.order_mode == Unit.OrderMode.ATTACK_MOVE, "Escorts away from the objective still count as survivors")
	for escort in escorts: escort.take_damage(10000, "bullet", 0)
	ai._tactical._regroup_survivors(w.get_team_units(1), home)
	check(lone.order_mode == Unit.OrderMode.MOVE and lone.target_pos.distance_to(home) < 150 and ai._attack_cd > 0, "Outnumbered survivors regroup before another push")
	w.elapsed_time = 20.0
	check(ai.remembered_count("armor", 0) == 0, "Stale mobile counts expire")
	var silo := w.place_building(1, "nuclear_silo", Vector2i(36, 36), true)
	var intel := ai._tactical._assess_threats_and_targets(w.get_team_buildings(1), w.get_team_units(1))
	check(intel.protected_site == silo.position, "An isolated superweapon is covered by base defense")

func verify_allied_relief() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "troops":0, "rules":{"coalition":true}, "seats":[
		{"side":0,"spawn":0,"faction":"allied"}, {"side":1,"spawn":1,"faction":"soviet"},
		{"side":1,"spawn":2,"faction":"soviet"}, {"side":1,"spawn":3,"faction":"china"}]})
	var point := w.battle_map.cell_to_world(w.battle_map.find_nearest_walkable(Vector2i(38, 38)))
	var enemy := w.spawn_unit(0, "grizzly_tank", point)
	for team in [1, 2]:
		var ai: SkirmishAI = w.commanders[team]
		ai._contacts.assign([enemy])
		var squad: Array[Unit] = []
		for i in 4:
			squad.append(w.spawn_unit(team, "rhino_tank", point + Vector2(260 - 25 * i, 30 * team)))
		var reserve := ai._tactical._reinforce_ally(enemy, squad)
		if team == 1:
			check(reserve.size() == 2 and squad[0].target_pos == point and squad[1].target_pos == point, "The two nearest tanks move to relieve an ally")
		else:
			check(reserve.size() == 4 and reserve.all(func(u): return u.order_mode == Unit.OrderMode.IDLE), "A second commander counts allied reinforcements in transit")

func verify_landing_ship() -> void:
	main._start_match({"map_id":"split_coast", "enemy_faction":"china", "seed":2026, "troops":0, "fog_enabled":false})
	var map := w.battle_map
	var ai := w.ai_commander
	var channel := Vector2i(45, 42)
	var north := channel
	var south := channel
	while map.water_passable(north, false): north.y -= 1
	while map.water_passable(south, false): south.y += 1
	var shore := map.cell_to_world(north)
	var beach := map.cell_to_world(south)
	ai._crossing = {"enemy":0, "pickup":shore, "landing":beach, "goal":beach, "deadline":0.0, "outbound":false}
	var ship := w.spawn_unit(1, "hainan", map.cell_to_world(north + Vector2i.DOWN))
	var first := w.spawn_unit(1, "pla", shore)
	var second := w.spawn_unit(1, "pla", shore + Vector2.UP * 96)
	ai._naval._landing_ship(ship, w.get_team_units(1))
	check(first.order_mode == Unit.OrderMode.BOARD and second.order_mode == Unit.OrderMode.BOARD, "Landing ship takes multiple boarding orders from its berth")
	first._physics_process(0.05)
	ai._naval._landing_ship(ship, w.get_team_units(1))
	check(ship.passengers.size() == 1 and ship.order_mode == Unit.OrderMode.IDLE, "Ship waits for a second passenger")
	for i in 80:
		if ship.passengers.size() == 2: break
		second._physics_process(0.05)
	ai._naval._landing_ship(ship, w.get_team_units(1))
	check(ship.passengers.size() == 2 and ship.target_pos == map.cell_to_world(south + Vector2i.UP), "Ship sails to the water beside the landing")
	for i in 300:
		if ship.order_mode != Unit.OrderMode.MOVE: break
		ship._physics_process(0.05)
	ai._naval._landing_ship(ship, w.get_team_units(1))
	check(ship.passengers.is_empty() and w.count_unit_type(1, "pla") == 2, "Both passengers disembark on the far shore")

func verify_air_cover() -> void:
	main._start_match({"map_id":"ore_valley", "enemy_faction":"china", "seed":2026, "troops":0, "fog_enabled":false})
	var point := w.battle_map.cell_to_world(Vector2i(47, 32))
	var tank := w.spawn_unit(1, "type99", point)
	var escort := w.spawn_unit(1, "hq9", point + Vector2.LEFT * 48)
	var aircraft := w.spawn_unit(0, "transport_heli", point + Vector2.UP * 112)
	escort.issue(Unit.OrderMode.FOLLOW, tank)
	for i in 60:
		escort._physics_process(0.05)
		if escort._fire_cd > 0: break
	check(escort.leader == tank and escort.order_mode == Unit.OrderMode.FOLLOW and escort.target_entity == aircraft and escort._fire_cd > 0, "Air defense fires without losing its leader")
	var ai := w.ai_commander
	w.place_building(1, "war_factory", Vector2i(52, 26), true)
	var infantry: Array[Unit] = []
	for i in ai._wave_threshold * 4:
		var soldier := w.spawn_unit(1, "pla", point)
		soldier.order_attack_move(point + Vector2.DOWN * 160)
		infantry.append(soldier)
	check(ai._economy._infantry_backlog(infantry), "Four waves in transit free funds for armor")
	infantry.back().order_stop()
	check(not ai._economy._infantry_backlog(infantry), "Stationary units do not count toward the backlog")

func verify_ai_endgame() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "enemy_faction":"soviet"})
	var ai := w.ai_commander
	var map := w.battle_map
	w.elapsed_time = 1000.0
	var yard := w.find_first_building(1, "con_yard")
	w._remove_entity(yard)
	for y in range(24, 34):
		for x in range(44, 58): map.set_tile(Vector2i(x, y), GameData.TileType.GRASS)
	w.place_building(1, "war_factory", Vector2i(50, 27), true)
	var truck := w.spawn_unit(1, "mcv", map.cell_to_world(Vector2i(49, 28)))
	check(not w.can_deploy_at(map.world_to_cell(truck.position), truck), "Factory blocks the replacement yard")
	ai._tick_ai()
	check(truck.order_mode == Unit.OrderMode.MOVE and w.can_deploy_at(map.world_to_cell(truck.target_pos), truck), "Blocked MCV finds an open footprint")
	check(ai._scout_cd > 0.0, "Army still receives orders during a blocked deployment")
	for i in 100:
		truck._physics_process(0.05)
		if truck.order_mode == Unit.OrderMode.IDLE: break
	ai._tick_ai()
	check(w.has_building_type(1, "con_yard") and w.count_unit_type(1, "mcv") == 0, "Replacement yard deploys after moving")
	var group: Array[Unit] = []
	for i in 9: group.append(w.spawn_unit(1, "rhino_tank", map.cell_to_world(Vector2i(45 + i, 33))))
	ai._scout_index = 0
	ai._tactical._dispatch_scouts(group, [])
	check(group.filter(func(u): return u.order_mode == Unit.OrderMode.ATTACK_MOVE).size() == 4, "Late scouting retains a reserve")
	var edge := map.find_nearest_walkable(w.spawn_points[0] + Vector2i.LEFT * 8)
	check(group.any(func(u): return u.target_pos == map.cell_to_world(edge)), "Scouts check the edge of the last enemy spawn")
	for u in group: u.order_stop()
	var enemy := w.find_first_building(0, "con_yard")
	ai._contacts.assign([enemy])
	ai._attack_cd = 0
	ai._coordinate_army()
	check(group.all(func(u): return u.order_mode == Unit.OrderMode.ATTACK_MOVE and u.target_pos == enemy.position), "A large late wave advances together and can fire en route")
	check(ai._attack_cd == 2.0, "A full normal wave shortens the reinforcement interval")
	for u in group: u.order_stop()
	ai._contacts.clear()
	ai._known_bases[enemy.position] = enemy.cost
	ai._last_seen = map.cell_to_world(Vector2i(40, 30))
	ai._memory_time = 20.0
	ai._attack_cd = 0.0
	ai._coordinate_army()
	check(group.all(func(u): return u.target_pos == enemy.position), "Remembered structures take precedence over a stale mobile contact")
	w.place_building(1, "radar", Vector2i(40, 25), true)
	w.place_building(1, "tech_center", Vector2i(40, 30), true)
	check(ai._pick_vehicle() == "v3_launcher", "A known land base prompts ranged siege production")
	w.place_building(1, "service", Vector2i(46, 25), true)
	group[0].hp = group[0].max_hp * 0.6
	group[1].hp = group[1].max_hp * 0.2
	group[2].parasite_team = 0
	ai._manage_specialists()
	check(group[0].order_mode == Unit.OrderMode.ATTACK_MOVE and group[1].order_mode == Unit.OrderMode.SEEK_SERVICE, "Only critically damaged armor abandons a late assault for repairs")
	check(group[2].order_mode == Unit.OrderMode.SEEK_SERVICE, "Infested armor still requests immediate service at full health")

func verify_ai_beachhead() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "enemy_faction":"allied"})
	var map := w.battle_map
	var ai := w.ai_commander
	w.elapsed_time = 1000.0
	for u in w.get_team_units(1): w._remove_entity(u)
	var home := map.cell_to_world(Vector2i(45, 25))
	var beach := map.cell_to_world(Vector2i(45, 51))
	var shore := map.cell_to_world(Vector2i(45, 34))
	var ferry := w.spawn_unit(1, "ferry", shore)
	EntityBase.Logistics.board(w.spawn_unit(1, "gi", shore), ferry)
	ai._crossing = {"enemy":0, "pickup":shore, "landing":beach, "goal":beach, "deadline":0.0, "outbound":true}
	var reserve := w.spawn_unit(1, "grizzly_tank", home)
	var field := w.place_building(1, "airfield", Vector2i(55, 24), true)
	var wing := w.spawn_unit(1, "wing", field.position)
	wing.landed = false
	wing.is_air = true
	wing.fuel = 6.0
	ai._scout_cd = 8.0
	ai._coordinate_army()
	check(wing.order_mode == Unit.OrderMode.IDLE and wing.orders.is_empty(), "Out-of-range cover is not dispatched or queued")
	wing.fuel = Unit.MAX_FUEL
	ai._scout_cd = 0.0
	ai._coordinate_army()
	check(reserve.order_mode == Unit.OrderMode.ATTACK_MOVE and reserve.target_pos == shore, "Next wave assembles at the ferry pickup instead of roaming")
	check(wing.target_pos == beach, "A sortie covers the loaded convoy even without visible enemies")
	var waiting: Array[Unit] = []
	for i in ferry.capacity: waiting.append(w.spawn_unit(1, "gi", home))
	check(ai._naval.stage_reinforcements(waiting, w.get_team_units(1)).size() == 1, "Reinforcements en route count toward the next load")
	var landed := w.spawn_unit(1, "grizzly_tank", beach)
	var target := w.place_building(0, "power_plant", Vector2i(45, 55), true)
	ai._contacts.assign([target])
	wing.order_stop()
	ai._coordinate_army()
	check(landed.target_entity == target and reserve.target_pos == shore, "Forward armor attacks across the strait independently of the first home unit")
	check(wing.target_pos == target.position, "Air support strikes a sighted beach defense")
	ai._contacts.clear()
	ai._known_bases[target.position] = target.cost
	ai._crossing.outbound = false
	ai._manage_ferry()
	check(ai._crossing.goal.distance_to(target.position) <= 3 * BattleMap.TS and map.can_walk_between(map.world_to_cell(beach), map.world_to_cell(ai._crossing.goal)), "Follow-up landing pursues a reachable remembered site")
	ai._crossing.blocked = true
	reserve.order_stop()
	check(ai._naval.stage_reinforcements([reserve], w.get_team_units(1)) == [reserve], "Blocked route releases reserves")
	w._remove_entity(ferry)
	w.place_building(1, "dock", ai._find_build_spot("dock"), true)
	w.place_building(1, "refinery", Vector2i(67, 24), true)
	w.team_state[1].credits = 0
	ai._crossing.blocked = false
	ai._plan_units()
	ai._plan_units()
	check(w.get_item_queue_count(1, "ferry") == 1 and w.get_active_queue_entry(1, "naval").paid == 0, "An active crossing queues one replacement ferry while waiting for ore")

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
	check(w.battlefield_cursor(water) == Control.CURSOR_FORBIDDEN and w.battlefield_cursor(land) == Control.CURSOR_CROSS, "Airdrop cursor checks visible landing space")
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
	var squad := w.get_team_units(1).filter(func(u): return u.is_parachuting())
	check(squad.size() == 4 and squad.filter(func(u): return u.entity_id == "conscript").size() == 3, "A captured strip dispatches three national escorts and an engineer")
	check(w.save_match() and w.load_match(), "AI capture drop saves during descent")
	for u in w.get_team_units(1):
		if u.can_capture and u.is_parachuting():
			check(u.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and u.target_entity.team == 0, "The airborne engineer retains its capture order")
			return
	check(false, "Missing airborne engineer")

func verify_ai_economy() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "enemy_faction":"soviet", "ai_difficulty":"normal"})
	var ai := w.ai_commander
	var lab := w.place_building(1, "tech_center", Vector2i(54, 22), true)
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
	lab.hp = lab.max_hp * 0.75
	var salvage := w.sale_value(lab)
	check(not ai._restore_mining() and w.has_building_type(1, "tech_center"), "Insufficient salvage leaves facilities intact")
	var order := w.get_active_queue_entry(1, "vehicle")
	order.paid = 250
	order.progress = 0.25
	var balance: int = salvage - (order.cost - order.paid)
	check(ai._restore_mining() and w.get_credits(1) == salvage and not w.has_building_type(1, "tech_center"), "Salvage covers only the unpaid miner balance")
	w._process_queues(30)
	check(w.count_unit_type(1, "harvester") == 1 and w.get_credits(1) == balance, "Miner completes with actual sale proceeds")
	var aircraft := w.spawn_unit(0, "kirov", w.battle_map.cell_to_world(Vector2i(48, 25)))
	ai._contacts.assign([aircraft])
	check(ai._pick_infantry() == "flak_trooper", "Soviet barracks respond to an uncovered air threat")
	ai._contacts.clear()
	ai.style = SkirmishAI.Style.ARMOR
	w.team_state[1].credits = 6000
	w.place_building(1, "war_factory", Vector2i(54, 26), true)
	w.place_building(1, "war_factory", Vector2i(60, 26), true)
	for i in 3: ai._plan_units()
	check(w.get_queue_size(1, "vehicle") == 3, "Three factories receive three armor orders")
	w._process_queues(0.5)
	check(w.get_team_buildings(1).filter(func(site): return site.entity_id == "war_factory" and site.producing).size() == 3, "All three AI factories build in parallel")

func verify_ai_growth() -> void:
	main._start_match({"map_id":"ore_valley", "seed":3026, "enemy_faction":"soviet", "ai_difficulty":"normal", "troops":0})
	var ai := w.ai_commander
	var map := w.battle_map
	for id in ["power_plant", "refinery", "barracks", "war_factory", "power_plant", "radar", "power_plant"]:
		w.place_building(1, id, ai._find_build_spot(id), true)
	w.team_state[1].credits = 0
	ai._plan_buildings()
	ai._plan_units()
	check(w.get_item_queue_count(1, "refinery") == 1 and w.get_item_queue_count(1, "harvester") == 0, "A second refinery can start between ore deliveries and its free miner counts")
	var first := w.find_first_building(1, "refinery")
	var spot := ai._find_build_spot("refinery")
	check(not Rect2i(first.grid_origin, first.grid_size).grow(2).intersects(Rect2i(spot, first.grid_size)), "Refineries leave a two-tile passing lane")
	w.cancel_queue(1, "building")
	w.place_building(1, "refinery", spot, true)
	ai.strategy = SkirmishAI.Strategy.ENTRENCH
	ai._plan_units()
	check(w.get_item_queue_count(1, "harvester") == 0, "Under pressure the two operating mines defer extra miners")
	ai.strategy = SkirmishAI.Strategy.COMMIT
	for i in 3: ai._plan_units()
	check(w.get_item_queue_count(1, "harvester") == 2, "Two refineries support four miners including pending orders")
	check(not ai._economy._expand_industry(), "Pending miners do not finance a second factory")
	w.team_state[1].credits = 2000
	for i in 2: w._process_queues(30)
	w.elapsed_time = 180.0
	check(w.count_unit_type(1, "harvester") == 4 and ai._should_build_expansion_mcv(), "A supplied offensive can expand to another ore field")
	check(ai._economy._expand_industry() and w.get_item_queue_count(1, "war_factory") == 1, "Four active miners finance parallel armor production")
	w.enqueue_item(1, "rhino_tank")
	var enemy := w.find_first_building(0, "con_yard")
	var intel := {"objective":enemy.position, "primary":enemy, "secondary":null, "secondary_value":0.0, "home":first.position}
	var squad: Array[Unit] = []
	var forces := {"available":squad, "advance":null, "harv_count":4}
	for i in 7:
		squad.append(w.spawn_unit(1, "rhino_tank", map.cell_to_world(map.find_nearest_walkable(Vector2i(42 + i, 38)))))
		if i == 2:
			ai._tactical._launch_attack_wave(intel, forces)
			check(ai._attack_cd == 0, "A productive army holds three tanks for a larger attack")
	ai._tactical._launch_attack_wave(intel, forces)
	check(ai._offensive.get("size_sent") == 7, "The assembled assault departs together")
	var outpost := w.place_building(1, "refinery", Vector2i(40, 26), true)
	for i in 2: ai._contacts.append(w.spawn_unit(0, "grizzly_tank", outpost.position + Vector2(32 * i, 130)))
	ai._remember_composition()
	check(ai.strategy == SkirmishAI.Strategy.ENTRENCH and not ai._should_build_expansion_mcv(), "A raid on a remote mine halts expansion even with a large army")

	main._start_match({"map_id":"ore_valley", "seed":3026, "rules":{"coalition":true}, "seats":[
		{"side":0,"spawn":0,"faction":"allied"}, {"side":1,"spawn":1,"faction":"soviet"}, {"side":1,"spawn":2,"faction":"china"}]})
	ai = w.commanders[1]
	var exit := w.ground_exit(w.find_first_building(1, "con_yard"), GameData.UNITS.mcv.radius)
	var destination := ai._economy.pick_expansion_world_pos(exit)
	w.commanders[2]._expansion_target = destination
	check(destination != Vector2.ZERO and ai._economy.pick_expansion_world_pos(exit) != destination, "Allies avoid sending two MCVs to the same field")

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
	var flank := army.filter(func(u): return u.orders.size() == 1 and u.orders[0].value == yard.position)
	var assault := army.filter(func(u): return u.target_entity == plant or u.target_pos == plant.position)
	check(not assault.is_empty() and not flank.is_empty() and flank.all(func(u): return u.order_mode == Unit.OrderMode.MOVE and u.target_pos != yard.position), "A full wave flanks the secondary site via a separate waypoint")
	check(assault.any(func(u): return u.target_entity == plant and u.position != origins[u]) and flank.all(func(u): return u.position == origins[u]), "Only the main force teleports and focus-fires the primary objective")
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

func verify_strategy() -> void:
	var seats := [{"side":0, "spawn":0, "faction":"allied"}]
	for i in range(1, 8):
		seats.append({"side":i, "spawn":i, "faction":"soviet", "style":i + 1, "difficulty":"fair"})
	main._start_match({"map_id":"ore_valley", "seed":2026, "seats":seats, "starting_credits":12000, "fog_enabled":false})
	for t in range(1, 8):
		var commander: SkirmishAI = w.commanders[t]
		commander._process(2.0)
		check(commander.hard and commander._think_timer == 0.35 and w.add_credits(t, 100) == 100 and commander.style == t + 1, "Fair difficulty and strategy %d" % commander.style)
	var ai: SkirmishAI = w.commanders[7]
	var home := w.find_first_building(7, "con_yard").position
	var point := w.battle_map.cell_to_world(Vector2i(45,45))
	var mine := w.place_building(0, "refinery", Vector2i(44,44), true)
	var truck := w.units.back() as Unit
	var power := w.place_building(0, "power_plant", Vector2i(42,42), true)
	var other := w.place_building(0, "power_plant", Vector2i(38,42), true)
	ai._contacts.assign([mine, truck, power])
	ai._remember_composition()
	check(ai._tactical.objective_value(truck) > ai._tactical.objective_value(power), "Single observed refinery exposes its harvester")
	ai._contacts.append(other)
	for i in 3: ai._contacts.append(w.place_building(0,"pillbox",Vector2i(43 + 2 * i, 49),true))
	ai._remember_composition()
	check(ai._tactical.objective_value(power) > ai._tactical.objective_value(truck) and ai._tactical._fortified(point), "Scouts identify clustered power and a fortified front")
	w.elapsed_time = 10
	for i in 2:
		ai._offensive = {"point":point, "start":0.0, "size_sent":6}
		ai._tactical._regroup_survivors([], home)
	check(ai.failed_waves == 2 and ai._tactical._flank(home, point) not in [point, Vector2.ZERO], "Lost waves trigger a new approach")
	var resumed := w.save_match() and w.load_match()
	check(resumed and w.commanders[7].failed_waves == 2 and w.commanders[7].difficulty == "fair" and w.commanders[7].style == SkirmishAI.Style.TECH, "Strategy and assault history survive load")
	main._start_match({"map_id":"ore_valley", "seed":2026, "troops":0})
	ai = w.commanders[1]
	var yard := w.find_first_building(1, "con_yard")
	yard.hp = yard.max_hp * 0.22
	var enemy := w.spawn_unit(0, "grizzly_tank", yard.position + Vector2.DOWN * 140)
	ai._contacts.assign([enemy])
	check(not ai._economy.evacuate_yard(), "AI keeps its last building to avoid elimination")
	w.place_building(1, "power_plant", Vector2i(54, 12), true)
	check(ai._economy.evacuate_yard(), "Besieged last yard evacuates toward a safe ore field")
	if ai._expansion_target == Vector2.ZERO: return
	var mcv := w.units.back() as Unit
	ai._tick_ai()
	check(is_instance_valid(mcv) and mcv.order_mode == Unit.OrderMode.MOVE and not mcv.selected and not w.has_building_type(1, "con_yard"), "Escaping MCV stays mobile and never takes player selection")
	mcv.position = ai._expansion_target
	ai._tick_ai()
	check(w.has_building_type(1, "con_yard"), "MCV rebuilds at the refuge")

func verify_staged_assault() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "troops":0, "fog_enabled":false, "rules":{"coalition":true}, "seats":[
		{"side":0,"spawn":0,"faction":"allied"}, {"side":1,"spawn":1,"faction":"soviet"}, {"side":1,"spawn":2,"faction":"allied"}]})
	var map := w.battle_map
	for x in range(18, 58):
		for y in range(35, 47): map.set_tile(Vector2i(x, y), GameData.TileType.DIRT)
	var ai: SkirmishAI = w.commanders[1]
	var ally: SkirmishAI = w.commanders[2]
	var silo := w.place_building(0, "nuclear_silo", Vector2i(20,37), true)
	ai._contacts.assign([silo])
	for i in 3: ai._contacts.append(w.place_building(0, "pillbox", Vector2i(24, 37 + 2 * i), true))
	var start := map.cell_to_world(Vector2i(49,42))
	for i in 5:
		w.spawn_unit(1, "rhino_tank", start + Vector2.RIGHT * 32 * i)
		w.spawn_unit(2, "grizzly_tank", start + Vector2.RIGHT * 32 * i + Vector2.DOWN * 96)
	var base := w.place_building(2, "airfield", Vector2i(48,36), true)
	var wing := w.spawn_unit(2, "wing", base.position)
	w.reserve_air_slot(wing)
	var aa := w.place_building(0, "patriot", Vector2i(26,37), true)
	ally._contacts.assign([silo, aa])
	var scout := w.spawn_unit(1, "okhotnik", start)
	var gun := w.spawn_unit(1, "v3_launcher", start)
	var soldier := w.spawn_unit(1, "conscript", start)
	ai._remember_composition()
	ai._coordinate_army()
	check(scout.target_pos == silo.position and gun.order_mode == Unit.OrderMode.IDLE and ai.remembered_count("fort",0) == 3, "Drone leads a scouted siege while artillery holds")
	w.elapsed_time = 1.0
	ally._coordinate_army()
	check(not ally._assault.is_empty() and ally._assault == ai._assault, "An ally agrees on the same objective and attack time")
	w.elapsed_time = 3.1
	ai._coordinate_army()
	ally._coordinate_army()
	check(gun.target_entity in ai.defenses and soldier.order_mode == Unit.OrderMode.IDLE, "Artillery engages the perimeter first")
	w.elapsed_time = 6.1
	ai._coordinate_army()
	ally._coordinate_army()
	check(wing.target_entity == aa, "The air wing suppresses spotted air defenses before armor advances")
	check(w.save_match() and w.load_match() and w.commanders[1]._assault.get("stage") == 2, "A mid-assault save preserves the air phase")
	w.elapsed_time = 9.1
	for team in [1, 2]:
		var commander: SkirmishAI = w.commanders[team]
		commander._coordinate_army()
		check(commander._assault.is_empty() and commander._attack_cd > 0.0, "Both armies break through on schedule")
	check(w.get_team_units(1).any(func(u): return u.is_infantry and u.order_mode == Unit.OrderMode.FOLLOW), "Infantry covers the armored spearhead")

func verify_observed_counters() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "troops":0, "enemy_faction":"soviet"})
	var ai := w.ai_commander
	var pos := w.battle_map.cell_to_world(Vector2i(37, 42))
	for i in 4: w.place_building(1, ["barracks", "war_factory", "radar", "dock"][i], Vector2i(20 + 5 * i, 23), true)
	for i in 4: ai._contacts.append(w.spawn_unit(0, "gi", pos + Vector2.RIGHT * i * 32))
	ai._remember_composition()
	check(ai._pick_vehicle() == "flak_track", "Massed infantry prompts an anti-infantry vehicle")
	ai.forget_intel()
	for i in 4: ai._contacts.append(w.spawn_unit(0, "grizzly_tank", pos + Vector2.LEFT * i * 32))
	ai._remember_composition()
	check(ai._pick_infantry() == "tesla_trooper", "Scouted armor prompts anti-tank infantry")
	ai.forget_intel()
	for i in 3: ai._contacts.append(w.place_building(0, "pillbox", Vector2i(31 + i * 2, 55), true))
	ai._remember_composition()
	check(ai._pick_vehicle() == "v3_launcher", "A fortified front prompts ranged siege equipment")
	ai.forget_intel()
	ai._contacts.assign([w.spawn_unit(0, "carrier", pos)])
	ai._remember_composition()
	ai._contacts.clear()
	check(ai._pick_vehicle() == "submarine", "A recent carrier sighting prompts submarines after contact is lost")
	w.elapsed_time = 19.0
	check(ai.remembered_count("carrier", 0) == 0, "The fleet sighting expires without continued scouting")
