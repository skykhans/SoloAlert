extends Node

const Balance := preload("res://tests/lib/balance.gd")
const BalanceWorld := Balance.BalanceWorld

class ObserverWorld extends BattleWorld:
	func _check_win_loss() -> void:
		match_ended = surviving_sides().size() <= 1 or elapsed_time >= MATCH_LIMIT

var world: BattleWorld
var failures := 0

func _ready() -> void:
	call_deferred("run")

func run() -> void:
	if not OS.get_user_data_dir().replace("\\", "/").contains("/.godot/test-profile/"):
		get_tree().quit(2)
		return
	AudioSynth.set_muted(true)
	var args := OS.get_cmdline_user_args()
	match args[0] if not args.is_empty() else "bench":
		"maps", "tournament", "duel": world = BalanceWorld.new()
		"ffa": world = ObserverWorld.new()
		_: world = BattleWorld.new()
	add_child(world)
	world.process_mode = Node.PROCESS_MODE_DISABLED
	if args.is_empty() or args[0] == "bench":
		for size in [500, 1000]:
			benchmark(size)
			await get_tree().process_frame
	elif args[0] == "render":
		await verify_rendering()
	elif args[0] == "profile":
		for size in [200, 500, 1000]:
			profile_battle(size)
			await get_tree().process_frame
	elif args[0] == "stress":
		for size in [500, 1000]:
			stress(size)
			await get_tree().process_frame
	elif args[0] == "duel":
		await verify_duels()
	elif args[0] == "checks":
		check(Balance.valid_schedule(), "Every map pairs five seeds and covers every country/style equally")
		verify_results()
		verify_routes()
		verify_commanders()
		verify_crossing()
		verify_blocked_crossing()
		for size in [500, 1000]:
			await get_tree().process_frame
			verify_combat(size)
	elif not await simulate(args[0] == "soak", int(args[1]), args[0] in ["maps", "tournament"], args[0] in ["ffa", "tournament"]):
		failures += 1
	if failures > 0:
		get_tree().quit(1)
		return
	print("SCALE PASSED")
	get_tree().quit()

func benchmark(size: int) -> void:
	seed(20261216)
	world.start_match({"map_id":"ore_valley", "seed":20261216, "fog_enabled":false})
	for unit in world.units.duplicate(): world._remove_entity(unit)
	var started := Time.get_ticks_usec()
	var path_us := 0
	var samples := PackedInt64Array()
	for i in size:
		var t := i % 2
		var row := (i / 2) % 40
		var col := i / 80
		var cell := Vector2i(35 - col if t == 0 else 48 + col, 22 + row)
		var pos := world.battle_map.cell_to_world(world.battle_map.find_nearest_walkable(cell))
		var u := world.spawn_unit(t, "gi" if t == 0 else "conscript", pos)
		var mark := Time.get_ticks_usec()
		u.order_attack_move(world.battle_map.cell_to_world(Vector2i(60 if t == 0 else 23, cell.y)))
		samples.append(Time.get_ticks_usec() - mark)
		path_us += samples[-1]
	var times := []
	var total := 0
	for frame in 60:
		var mark := Time.get_ticks_usec()
		var dt := 1.0 / 30.0
		world._process(dt)
		for u in world.units.duplicate():
			u._physics_process(dt)
		world.fx._process(dt)
		var elapsed := Time.get_ticks_usec() - mark
		times.append(elapsed)
		total += elapsed
	times.sort()
	samples.sort()
	check(index_valid(), "Index after %d-unit movement" % size)
	print("BENCH units=%d active=%d avg_ms=%.3f p95_ms=%.3f path_batch_ms=%.3f path_avg_us=%.2f path_p95_us=%d wall_ms=%.1f" % [size, world.units.size(), total / 60000.0, times[56] / 1000.0, path_us / 1000.0, float(path_us) / size, samples[ceili(0.95 * size) - 1], (Time.get_ticks_usec()-started)/1000.0])

func simulate(realtime: bool, seconds: int, per_map: bool, free_for_all: bool) -> bool:
	var seats := []
	for i in 8:
		seats.append({"side": i if free_for_all else i % 2, "spawn": i, "style": i % 3})
	var start := Time.get_ticks_msec()
	var rounds := 0
	var resumed := 0
	var ticks := 0
	var peak := 0
	var simulated := 0.0
	var observed := {}
	var countries := {}
	var balance := Balance.new()
	var reloads := 0
	var next_report := 60.0
	var clock := 0.0
	var maps := GameData.MAPS
	var games := 0
	var args := OS.get_cmdline_user_args()
	var tournament := per_map and free_for_all
	var swapped := args[-1] == "swap"
	if swapped: args.remove_at(args.size() - 1)
	var series := int(args[2]) if tournament else 0
	var start_map := args.size() > (3 if tournament else 2)
	if start_map:
		games = maps.find_custom(func(m): return m.id == args[-1])
		if games < 0:
			printerr("Unknown map ", args[-1])
			return false
	var last := games + 1 if start_map else maps.size()
	var schedule := Balance.schedule(games, last, series, swapped, int(args[3]) if args.size() == 5 else 0) if tournament else []
	if tournament:
		games = 0
		last = schedule.size()
	while (games < last if per_map else clock < seconds):
		var map_index := games % maps.size()
		var match_seed := 3026 + games
		if tournament:
			var fixture: Dictionary = schedule[games]
			map_index = fixture.map
			match_seed = fixture.seed
			seats = fixture.seats
			series = fixture.round
			swapped = fixture.swap
		else:
			for i in seats.size():
				var nation: String = GameData.ALL_COUNTRIES[(i + games) % GameData.ALL_COUNTRIES.size()]
				seats[i].faction = GameData.country_faction(nation)
				seats[i].country = nation
		for seat in seats: countries[seat.country] = true
		var map_id: String = maps[map_index].id
		seed(match_seed)
		world.start_match({"map_id":map_id, "seed":match_seed, "seats":seats, "mobile_start":free_for_all, "starting_credits":10000, "ai_difficulty":"normal"})
		if free_for_all:
			check(world.commanders.size() == 7 and range(1, 8).all(func(t): return not world.allied(0, t)), "Player faces seven local opponents")
		games += 1
		var player := SkirmishAI.new()
		world.add_child(player)
		player.setup(world, 0, seats[0].faction, "normal")
		var loaded := false
		var next_load := 90.0
		if realtime: world.process_mode = Node.PROCESS_MODE_INHERIT
		while not world.match_ended and (world.elapsed_time < seconds if per_map else clock < seconds):
			if realtime:
				await get_tree().process_frame
			else:
				step(0.1)
				if ticks % (60 if tournament else 10) == 0: await get_tree().process_frame
			ticks += 1
			peak = maxi(peak, world.units.size())
			if not world.match_ended and world.elapsed_time >= next_load:
				var before := match_state()
				if not world.save_match() or not world.load_match():
					printerr("Save/load failed: ", world.load_error)
					return false
				# The observer's stand-in is outside the saved commander list.
				player._contacts.clear()
				player._contact_set.clear()
				var after := match_state()
				if after != before or not index_valid():
					for i in mini(before.size(), after.size()):
						if before[i] != after[i]:
							printerr("State ", i, ": ", before[i], " -> ", after[i])
							break
					printerr("Reload mismatch on ", map_id, " at ", world.elapsed_time)
					return false
				loaded = true
				reloads += 1
				next_load = next_load + 300.0 if realtime or not per_map else INF
			clock = (Time.get_ticks_msec() - start) / 1000.0 if realtime else simulated + world.elapsed_time
			if ticks % 30 == 0:
				for u in world.units:
					if u.entity_id == "wing" and u.is_air: observed.airborne = true
					if u.entity_id == "ferry" and not u.passengers.is_empty(): observed.ferry = true
					if u.entity_id == "cutter" and u.order_mode == Unit.OrderMode.ATTACK_MOVE: observed.patrol = true
				for b in world.buildings:
					if b.team in world.commanders and b.entity_id == "tech_center": observed.tech = true
					if b.team != GameData.Team.NEUTRAL and b.def_data.tab == "neutral": observed.capture = true
				for t in 8:
					if world.count_building_type(t, "con_yard") > 1: observed.expansion = true
			if clock >= next_report:
				if not index_valid() or not valid_economy(): return false
				var bases := []
				for t in 8: bases.append(world.remaining_bases(t))
				print("PROGRESS seconds=%d map=%s game=%.1f units=%d bases=%s kills=%d" % [clock, map_id, world.elapsed_time, world.units.size(), bases, world._sum_alliance_stats(true).units_killed + world._sum_alliance_stats(false).units_killed])
				next_report += 60
		if not index_valid(): return false
		if free_for_all and world.surviving_sides().size() > 1:
			for t in 8:
				if world.remaining_bases(t) == 0: continue
				var ai: SkirmishAI = player if t == 0 else world.commanders[t]
				var forces := {}
				for u in world.get_team_units(t):
					var key := "%s/%s" % [u.entity_id, Unit.OrderMode.keys()[u.order_mode]]
					forces[key] = forces.get(key, 0) + 1
				var sites := {}
				for b in world.get_team_buildings(t):
					if b.def_data.tab != "neutral" and b.entity_id != "wall": sites[b.grid_origin] = b.entity_id
				print("SURVIVOR seat=", t, " funds=", world.get_credits(t), " income=", world.team_state[t].stats.credits_earned, " intel=", ai._known_bases.size(), " crossing=", ai._crossing, " forces=", forces, " sites=", sites)
		if per_map:
			balance.record(world, series, swapped)
			print("MAP id=%s seed=%d time=%.1f resumed=%s ended=%s" % [map_id, match_seed, world.elapsed_time, loaded, world.match_ended])
			if world.elapsed_time >= 90 and not loaded: return false
			if free_for_all and not world.match_ended: return false
		world.remove_child(player)
		player.queue_free()
		if loaded and world.elapsed_time > 91: resumed += 1
		simulated += world.elapsed_time
		if world.match_ended:
			rounds += 1
			var survivors := world.team_state.keys().filter(func(t): return world.remaining_bases(t) > 0)
			print("FINISH swapped=", swapped, " natural=",world.surviving_sides().size() <= 1, " winner=", world.leading_side(world.surviving_sides()))
			print("RESULT map=%s time=%.1f winner=%d survivors=%s allies=%s enemies=%s" % [map_id,world.elapsed_time,world.leading_side(world.surviving_sides()),survivors,world._sum_alliance_stats(true),world._sum_alliance_stats(false)])
	print("OBSERVED ", observed, " reloads=", reloads, " countries=", countries.keys())
	if per_map:
		balance.report()
	if ((per_map and not start_map) or (realtime and seconds >= 3600)) and countries.size() != GameData.ALL_COUNTRIES.size(): return false
	print("RUN mode=%s elapsed=%.1f simulated=%.1f rounds=%d resumed=%d peak_units=%d ticks=%d" % ["realtime" if realtime else "accelerated",clock,simulated,rounds,resumed,peak,ticks])
	return ticks > 0 and peak >= 8 and (seconds < 100 or resumed > 0) and (seconds < 900 or rounds > 0)

func match_state() -> Array:
	var state := [world.units.size(), world.buildings.size(), world.commanders.size()]
	for t in world.team_state:
		var team: Dictionary = world.team_state[t]
		state.append([team.country, int(team.credits), int(team.power_produced), int(team.power_consumed), team.ready_building, team.ready_defense])
		for track in GameData.TRACKS:
			var queue: Array = team.queues[track]
			state.append([track, queue.size()])
			for entry in queue: state.append([entry.id, int(entry.paid), entry.paused])
	for unit in world.units:
		state.append([unit.team, unit.entity_id, unit.order_mode, unit.passengers.size(), unit.air_slot, unit.cargo])
	return state

func valid_economy() -> bool:
	for team in world.team_state.values():
		if team.credits < 0: return false
		for queue in team.queues.values():
			for entry in queue:
				if entry.paid < 0 or entry.paid > entry.cost or entry.progress < 0 or entry.progress > 1: return false
	return true

func step(dt: float, profile_units := false) -> int:
	world._process(dt)
	world.battle_map._process(dt)
	var started := Time.get_ticks_usec() if profile_units else 0
	for u in world.units.duplicate():
		u._physics_process(dt)
		if not profile_units or u.is_processing(): u._process(dt)
	var unit_time := Time.get_ticks_usec() - started if profile_units else 0
	for b in world.buildings.duplicate(): b._process(dt)
	world.fx._process(dt)
	for node in world.get_children():
		if node is SkirmishAI: node._process(dt)
	return unit_time

func index_valid() -> bool:
	var indexed := 0
	var sp := world.spatial
	for y in SpatialIndex.GRID_H:
		var row := y * SpatialIndex.GRID_W
		for x in SpatialIndex.GRID_W:
			var arr = sp.grid[row + x]
			if arr == null: continue
			var key := Vector2i(x, y)
			for unit in arr:
				if not is_instance_valid(unit) or unit.bucket != key: return false
				indexed += 1
	for key in sp.buckets:
		for unit in sp.buckets[key]:
			if not is_instance_valid(unit) or unit.bucket != key: return false
			indexed += 1
	for unit in world.units:
		if unit not in world.nearby_units(unit.position, 0): return false
	return indexed == world.units.size()

func check(ok: bool, label: String) -> void:
	if not ok: failures += 1
	print("[PASS] " if ok else "[FAIL] ", label)

func verify_routes() -> void:
	world.start_match({"map_id":"twin_bridges", "seed":2026})
	var map := world.battle_map
	var bridge := map.bridges[0]
	check(map.get_tile(Vector2i(42, 42)) == GameData.TileType.GEM, "Bridge approaches leave the island gem field intact")
	for crossing in map.bridges:
		var center := map.world_to_cell(crossing.center)
		for offset in [-4, 4]:
			check(map.get_tile(center + Vector2i.ONE * offset) == GameData.TileType.ROAD, "Access road meets the bridge deck")
	var squad: Array[Unit] = []
	for i in 36:
		var cell := Vector2i(15 + i % 6, 48 + i / 6)
		squad.append(world.spawn_unit(0, "gi" if i % 2 else "grizzly_tank", map.cell_to_world(cell)))
	world._formation_order(squad, map.cell_to_world(Vector2i(30, 65)), Unit.OrderMode.MOVE, false)
	var destinations := {}
	for u in squad: destinations[u] = u.target_pos
	var crossed := {}
	var arrived := {}
	for tick in 550:
		for u in squad:
			u._physics_process(0.05)
			if map.world_to_cell(u.position) in bridge.cells: crossed[u] = true
			# A unit can yield its slot to a passing teammate after arriving.
			if u.position.distance_to(destinations[u]) < 2: arrived[u] = true
	check(crossed.size() == squad.size() and arrived.size() == squad.size() and squad.all(func(u): return u.order_mode == Unit.OrderMode.GUARD and u.idle_at_post()), "Mixed formation crossed bridge, reached assigned slots and resumed guard (%d/36)" % arrived.size())
	check(index_valid(), "Cross-cell movement maintains spatial index")
	var runner := squad[0]
	runner.position = map.cell_to_world(Vector2i(18, 51))
	check(index_valid(), "Teleport updates spatial index immediately")
	# Isolate this crossing so a broken bridge cuts off all alternate routes.
	for y in map.side:
		var c := Vector2i(83 - y, y)
		if c not in bridge.cells: map.set_tile(c, GameData.TileType.WATER)
	var goal := map.cell_to_world(Vector2i(30, 64))
	runner.order_move(goal)
	check(not runner.path.is_empty(), "Single remaining bridge provides a route")
	map.damage_bridge_near(bridge.center, 100, 2000)
	for tick in 220: runner._physics_process(0.05)
	check(runner.order_mode == Unit.OrderMode.MOVE and runner.path.is_empty() and runner.position.distance_to(goal) > 150, "Blocked order waits after bridge destruction")
	map.repair_bridge(bridge.id)
	for tick in 350: runner._physics_process(0.05)
	check(runner.order_mode == Unit.OrderMode.GUARD and runner.position.distance_to(goal) < 12, "Bridge repair resumes original route")
	runner.position = map.cell_to_world(Vector2i(11, 19))
	goal = map.cell_to_world(Vector2i(23, 19))
	runner.order_move(goal)
	map.set_building_footprint(Vector2i(16, 18), Vector2i(2, 3), true)
	var detour := false
	for tick in 240:
		runner._physics_process(0.05)
		if absf(runner.position.y - goal.y) > 45: detour = true
	check(detour and runner.position.distance_to(goal) < 12, "New obstacle forces a detour without a new order")
	var carrier := world.spawn_unit(0, "ifv", runner.position)
	var passenger := world.spawn_unit(0, "gi", runner.position)
	passenger.issue(Unit.OrderMode.BOARD, carrier)
	passenger._physics_process(0.05)
	check(carrier.passengers.size() == 1 and index_valid(), "Boarding removes the passenger from the index")
	carrier.trigger_deploy()
	check(carrier.passengers.is_empty() and index_valid(), "Unloading restores the passenger to the index")
	# A pocket on the near side of an occupied tile is cut off on all four sides.
	for y in range(22, 27):
		for x in range(29, 36): map.set_tile(Vector2i(x, y), GameData.TileType.GRASS)
	var center := Vector2i(33, 24)
	map.set_building_footprint(center, Vector2i.ONE, true)
	for cell in [Vector2i(31, 24), Vector2i(32, 23), Vector2i(32, 25)]:
		map.set_tile(cell, GameData.TileType.WATER)
	var approach := map.find_path(map.cell_to_world(Vector2i(29, 24)), map.cell_to_world(center))
	check(not approach.is_empty() and approach[-1].distance_to(map.cell_to_world(center)) <= BattleMap.TS, "A trapped near edge does not block an approach from another side")

func verify_crossing() -> void:
	world.start_match({"map_id":"split_coast", "seed":2026, "starting_credits":10000})
	var ai := world.ai_commander
	var map := world.battle_map
	var origin := Vector2i(45, 34)
	map.set_tile(Vector2i(45, 49), GameData.TileType.GEM)
	map.set_tile(Vector2i(45, 17), GameData.TileType.ORE)
	var ore := map.find_nearest_ore_cell(map.cell_to_world(origin))
	check(ore.y < 35 and map.same_land(origin, ore), "Mining ignores richer but unreachable deposits across the strait")
	var dock_cell := ai._find_build_spot("dock")
	check(dock_cell.x >= 0, "Shore base can build a dock")
	if dock_cell.x < 0: return
	world.place_building(1, "dock", dock_cell, true)
	world.place_building(1, "refinery", Vector2i(67, 24), true)
	var target := world.place_building(0, "power_plant", Vector2i(45, 55), true)
	ai._contacts.assign([target])
	ai._manage_ferry()
	check(ai._crossing.goal.distance_to(target.position) <= target.radius + GameData.TILE_SIZE, "Landing force pursues a sighted building beyond the spawn")
	ai._plan_units()
	check(world.get_item_queue_count(1, "ferry") == 1, "AI queues ferry without a land factory")
	world._process_queues(30)
	var saved := false
	var delivered := false
	var returned := false
	for tick in 1100:
		world.elapsed_time += 0.05
		if tick % 10 == 0: ai._manage_ferry()
		for u in world.get_team_units(1):
			u._physics_process(0.05)
			if u.entity_id != "ferry":
				if map.world_to_cell(u.position).y >= 49 and u.order_mode == Unit.OrderMode.ATTACK_MOVE: delivered = true
			elif delivered and u.passengers.is_empty() and not ai._crossing.is_empty() and u.position.distance_to(ai._crossing.pickup) <= 24: returned = true
		if not saved and ai._crossing.get("outbound", false):
			saved = world.save_match() and world.load_match()
			ai = world.ai_commander
		if returned: break
	check(saved and delivered and returned and index_valid(), "Board, reload in transit, land, advance and return")
	for u in world.get_team_units(1):
		if u.entity_id != "ferry": world._remove_entity(u)
	var rider := world.spawn_unit(1, "conscript", ai._crossing.pickup)
	world.elapsed_time = 180.0
	ai._manage_ferry()
	check(rider.order_mode == Unit.OrderMode.BOARD, "Last available reinforcement boards when home is safe")
	world.start_match({"map_id":"twin_bridges", "seed":2026})
	var bridge: Dictionary = map.bridges[0]
	map.damage_bridge_near(bridge.center, 100, 2000)
	var engineer := world.spawn_unit(1, "engineer", map.cell_to_world(map.find_nearest_walkable(map.world_to_cell(bridge.center))))
	world.ai_commander._manage_specialists()
	engineer._physics_process(0.05)
	check(bridge.intact, "AI engineer restores a broken bridge")
	var shelter := world.find_first_building(GameData.Team.NEUTRAL, "outpost")
	EntityBase.Logistics.board(world.spawn_unit(1, "conscript", shelter.position), shelter)
	shelter.hp = 1
	world.ai_commander._manage_specialists()
	check(shelter.passengers.is_empty() and shelter.team == GameData.Team.NEUTRAL, "AI abandons critically damaged shelter")

func verify_blocked_crossing() -> void:
	world.start_match({"map_id":"split_coast", "seed":2026, "starting_credits":10000})
	var ai := world.ai_commander
	var map := world.battle_map
	world.place_building(1, "dock", Vector2i(70, 35), true)
	world.place_building(1, "refinery", Vector2i(67, 24), true)
	ai._manage_ferry()
	check(not ai._crossing.is_empty(), "AI plans a crossing from the north shore")
	if ai._crossing.is_empty(): return
	var pickup: Vector2 = ai._crossing.pickup
	world.place_building(1, "wall", map.world_to_cell(pickup), true)
	ai._manage_ferry()
	check(not ai._crossing.is_empty() and ai._crossing.pickup != pickup, "Wall on pickup triggers a new assembly point")
	if ai._crossing.is_empty(): return
	var landing := map.world_to_cell(ai._crossing.landing)
	map.set_tile(landing, GameData.TileType.CLIFF)
	ai._manage_ferry()
	ai._plan_units()
	check(ai._crossing.get("blocked", false) and world.get_item_queue_count(1, "ferry") == 0, "No ferry production while the landing is blocked")
	world.elapsed_time = ai._crossing_retry
	ai._manage_ferry()
	check(not ai._crossing.is_empty() and map.world_to_cell(ai._crossing.landing) != landing, "A new landing is chosen at the retry deadline")
	if ai._crossing.is_empty(): return
	var ferry := world.spawn_unit(1, "ferry", ai._crossing.pickup)
	EntityBase.Logistics.board(world.spawn_unit(1, "conscript", ferry.position), ferry)
	var waiting := world.spawn_unit(1, "conscript", ferry.position)
	waiting.issue(Unit.OrderMode.BOARD, ferry)
	for x in map.side: map.set_tile(Vector2i(x, 49), GameData.TileType.CLIFF)
	ai._manage_ferry()
	check(ai._crossing.get("blocked", false) and waiting.order_mode == Unit.OrderMode.IDLE and ferry.passengers.size() == 1, "Lost route releases waiting troops and keeps passengers aboard")
	var retry := ai._crossing_retry
	check(world.save_match() and world.load_match(), "Save paused crossing with a loaded ferry")
	ai = world.ai_commander
	ferry = world.get_team_units(1).filter(func(u): return u.entity_id == "ferry")[0]
	ai._manage_ferry()
	check(ai._crossing.get("blocked", false) and ai._crossing_retry == retry and ferry.passengers.size() == 1, "Reload keeps the retry deadline and manifest")
	world.elapsed_time = retry
	ai._manage_ferry()
	check(ai._crossing.get("blocked", false) and ai._crossing_retry > retry, "A failed route search schedules another attempt")
	for x in map.side: map.set_tile(Vector2i(x, 49), GameData.TileType.GRASS)
	world.elapsed_time = ai._crossing_retry
	ai._manage_ferry()
	check(ai._crossing.get("outbound", false) and ferry.order_mode == Unit.OrderMode.MOVE and ferry.passengers.size() == 1, "Restored corridor sends the original ferry on its way")
	ferry.position = ai._crossing.pickup
	world._remove_entity(world.find_first_building(0, "con_yard"))
	ai._manage_ferry()
	check(ai._crossing.is_empty() and ferry.passengers.is_empty() and ferry.order_mode == Unit.OrderMode.IDLE, "Lost objective unloads troops at home and cancels the old sailing order")
	EntityBase.Logistics.board(world.spawn_unit(1, "conscript", ferry.position), ferry)
	world.elapsed_time = ai._crossing_retry
	ai._manage_ferry()
	check(ai._crossing.is_empty() and ferry.passengers.size() == 1, "Loaded ferry without a prior route waits for a valid target")

func verify_commanders() -> void:
	var seats := [{"faction":"allied", "side":0, "spawn":0}, {"faction":"allied", "side":1, "spawn":1}, {"faction":"soviet", "side":1, "spawn":2}]
	world.start_match({"map_id":"tidal_bay", "seed":2026, "seats":seats, "fog_enabled":false})
	var map := world.battle_map
	var ai := world.ai_commander
	var ground := world.get_team_units(1)
	var airport := world.place_building(1, "airfield", Vector2i(66, 19), true)
	var wing := world.spawn_unit(1, "wing", airport.position)
	var refueling := world.spawn_unit(1, "wing", airport.position)
	refueling.fuel = 5
	var ship := world.spawn_unit(1, "cutter", map.cell_to_world(Vector2i(35, 34)))
	var intruder := world.spawn_unit(0, "gi", map.cell_to_world(Vector2i(12, 28)))
	ai._observe()
	ai._coordinate_army()
	wing._physics_process(0.05)
	check(wing.is_air and wing.target_pos == intruder.position and refueling.landed and refueling.order_mode == Unit.OrderMode.IDLE, "Only a fueled aircraft launches in support")
	check(ground.any(func(u): return u.target_pos == intruder.position) and ground.any(func(u): return u.order_mode == Unit.OrderMode.GUARD), "AI reinforces an ally and retains a home guard")
	check(ship.order_mode == Unit.OrderMode.ATTACK_MOVE and map.water_passable(map.world_to_cell(ship.target_pos), false) and ship.target_pos.distance_to(intruder.position) <= 210, "Patrol boat chooses a reachable firing position")
	world.start_match({"map_id":"ore_valley", "seed":2026, "starting_credits":10000})
	ai = world.ai_commander
	world.elapsed_time = 200.0
	var origin := world.spawn_points[1]
	world.place_building(1, "war_factory", origin + Vector2i(-5, 0), true)
	world.place_building(1, "radar", origin + Vector2i(3, 0), true)
	world.place_building(1, "refinery", origin + Vector2i(0, 4), true)
	ai._plan_units()
	ai._plan_units()
	check(world.get_item_queue_count(1, "mcv") == 1, "Only one expansion vehicle queued")
	world._process_queues(120.0)
	for i in 1200:
		if i % 20 == 0: ai._manage_expansion_mcv()
		if world.count_building_type(1, "con_yard") == 2: break
		for u in world.get_team_units(1): u._physics_process(0.05)
	var expansion := ai._unserved_yard()
	check(expansion != null and expansion.position.distance_to(map.cell_to_world(origin)) > 360 and world.count_building_type(1, "con_yard") == 2, "Expansion vehicle reaches a buildable ore field and deploys")
	world.place_building(1, "power_plant", origin + Vector2i(-4, 4), true)
	world.enqueue_item(1, "refinery")
	world._process_queues(120.0)
	var spot := ai._find_build_spot("refinery")
	var refinery := world.place_building(1, "refinery", spot)
	check(refinery != null and expansion != null and refinery.position.distance_to(expansion.position) < 360 and world.count_unit_type(1, "harvester") == 2, "Outlying refinery includes a harvester")

func verify_results() -> void:
	var summary := Balance.new()
	var sample := {"first_unit": 12.0, "combat": 36.0, "tech": -1.0, "expansion": -1.0, "destroyed": 700}
	for result in [Balance.outcome(true, 1, 0), Balance.outcome(true, 2, 0),
			Balance.outcome(true, 2, BattleWorld.DRAW), Balance.outcome(false, 2, BattleWorld.DRAW)]:
		summary.add_seat("test", result, result in ["natural", "timeout"], 60, sample)
	var row: Dictionary = summary.groups.test
	check(row.seats == 3 and row.natural == 1 and row.timeout == 1 and row.draw == 1 and row.destroyed == 2100,
		"Natural, score, draw and incomplete matches stay distinct")
	check(row.first_unit.total == 36 and row.tech.count == 0, "Unreached milestones never lower averages")

func verify_duels() -> void:
	for roster in [["gi", "conscript", "pla"], ["grizzly_tank", "rhino_tank", "type99"], ["ifv", "flak_track"]]:
		for i in roster.size():
			for j in range(i + 1, roster.size()):
				var a := int(GameData.UNITS[roster[i]].cost)
				var b := int(GameData.UNITS[roster[j]].cost)
				var budget := maxi(a, b)
				while budget % mini(a, b) != 0: budget += maxi(a, b)
				while budget < 1200: budget *= 2
				for pair in [[roster[i], roster[j]], [roster[j], roster[i]]]:
					_duel(pair, budget)
					await get_tree().process_frame

func _duel(pair: Array, budget: int) -> void:
	var seats := []
	for t in 2:
		seats.append({"side": t, "spawn": t, "faction": GameData.UNITS[pair[t]].faction})
	seed(3026)
	world.start_match({"map_id":"ore_valley", "seed":3026, "seats":seats, "fog_enabled":false, "troops":0})
	# Retain the inactive yards outside the arena so a transport loss cannot eliminate its side.
	for b in world.get_team_buildings(GameData.Team.NEUTRAL): world._remove_entity(b)
	var map := world.battle_map
	for y in range(20, 64):
		for x in range(20, 64): map.set_tile(Vector2i(x, y), GameData.TileType.GRASS)
	# Only units and projectiles advance. No commander, base, crates or production.
	var count := []
	for t in 2:
		var n := budget / int(GameData.UNITS[pair[t]].cost)
		count.append(n)
		var sign_x := 1 if t == 0 else -1
		for i in n:
			var offset := Vector2(-sign_x * (260 + 44 * (i / 8)), 44 * (i % 8 - (mini(8, n - i / 8 * 8) - 1) * 0.5))
			var pos := map.get_world_size() * 0.5 + offset
			world.spawn_unit(t, pair[t], pos).order_attack_move(pos + Vector2(560 * sign_x, 0))
	var stats: Array = (world as BalanceWorld).metrics
	for tick in 1800:
		world.elapsed_time = (tick + 1) / 30.0
		for u in world.units.duplicate():
			u._physics_process(1.0 / 30.0)
			u._process(1.0 / 30.0)
		world.fx._process(1.0 / 30.0)
		if world.fx._projectiles.is_empty() and (world._team_units_ref(0).is_empty() or world._team_units_ref(1).is_empty()): break
	for t in 2:
		var lost: int = count[1 - t] - world._team_units_ref(1 - t).size()
		var value: int = stats[t].destroyed
		check(count[t] * GameData.UNITS[pair[t]].cost == budget and stats[t].combat >= 0 and
			value == lost * GameData.UNITS[pair[1 - t]].cost, "Equal spending and verified enemy losses for " + pair[t])
		print("DUEL unit=%s enemy=%s side=%d count=%d budget=%d survivors=%d destroyed=%d ratio=%.3f time=%.2f" % [
			pair[t], pair[1 - t], t, count[t], budget, world._team_units_ref(t).size(), value, float(value) / budget, world.elapsed_time])

func verify_combat(size: int) -> void:
	world.start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	for u in world.units.duplicate(): world._remove_entity(u)
	var rows := size / 20
	for i in size:
		var side := i % 2
		var cell := Vector2i(38 - i / (rows * 2) if side == 0 else 41 + i / (rows * 2), 16 + (i / 2) % rows)
		var u := world.spawn_unit(side, "gi" if side == 0 else "conscript", world.battle_map.cell_to_world(world.battle_map.find_nearest_walkable(cell)))
		u.order_attack_move(u.position + Vector2(450 if side == 0 else -450, 0))
	var times := PackedInt64Array()
	for tick in 120:
		var start := Time.get_ticks_usec()
		world._process(0.05)
		for u in world.units.duplicate(): u._physics_process(0.05)
		world.fx._process(0.05)
		times.append(Time.get_ticks_usec() - start)
	times.sort()
	var total := 0
	for value in times: total += value
	print("COMBAT units=%d avg_ms=%.3f p95_ms=%.3f" % [size, total / 120000.0, times[113] / 1000.0])
	check(world.units.size() < size and index_valid(), "Combat removed %d units without stale entries" % (size - world.units.size()))

func verify_rendering() -> void:
	var window := get_window()
	window.title = "SoloAlert Render Test"
	var layer := CanvasLayer.new()
	add_child(layer)
	var hud: BattleHUD = preload("res://scenes/ui/battle_hud.tscn").instantiate()
	hud.theme = UITheme.create_theme()
	layer.add_child(hud)
	print("GPU ", RenderingServer.get_video_adapter_name())
	for resolution: Vector2i in [Vector2i(1280, 720), Vector2i(1600, 900)]:
		window.size = resolution
		await get_tree().process_frame
		for size in [500, 1000]:
			spawn_stress(size)
			check(world.camera.zoom == RTSCamera.FIELD_ZOOM, "Render with the live battlefield camera")
			world.camera.jump_to(world.battle_map.cell_to_world(Vector2i(47, 41)))
			hud.bind_world(world)
			var times := PackedInt64Array()
			var last := Time.get_ticks_usec()
			var draws := 0
			for frame in 210:
				step(1.0 / 30.0)
				await RenderingServer.frame_post_draw
				var now := Time.get_ticks_usec()
				if frame >= 30:
					times.append(now - last)
					draws += int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
				last = now
			times.sort()
			var elapsed := 0
			for dt in times: elapsed += dt
			print("RENDER size=%s units=%d end=%d mean_fps=%.2f p95_ms=%.2f draws=%d" % [window.size, size, world.units.size(), 180000000.0 / elapsed, times[170] / 1000.0, draws / 180])
			var image := window.get_texture().get_image()
			check(draws > 0 and index_valid() and window.size == resolution and not image.is_empty(), "Rendered battle with valid spatial index")
			var palette := {}
			for y in range(0, image.get_height(), 32):
				for x in range(0, image.get_width() / 2, 32):
					palette[image.get_pixel(x, y).to_rgba32()] = true
			check(palette.size() > 100 and hud._sidebar.get_global_rect().end.x <= hud.size.x, "Battlefield is populated and sidebar fits the viewport")

func spawn_stress(size: int, three_factions := false) -> float:
	seed(20261218 + size)
	var seats := [
		{"side": 0, "spawn": 0, "faction": "allied", "style": 0},
		{"side": 1, "spawn": 1, "faction": "soviet", "style": 1},
		{"side": 0, "spawn": 2, "faction": "china" if three_factions else "allied", "style": 2},
		{"side": 1, "spawn": 3, "faction": "soviet", "style": 0},
	]
	world.start_match({"map_id": "tidal_bay", "seed": 20261218, "seats": seats, "fog_enabled": true})
	for u in world.units.duplicate():
		world._remove_entity(u)
	var map := world.battle_map
	var mid := map.side / 2
	var land_west: Array[Vector2i] = []
	var land_east: Array[Vector2i] = []
	var water_west: Array[Vector2i] = []
	var water_east: Array[Vector2i] = []
	for y in range(10, map.side - 10):
		for x in range(10, map.side - 10):
			var c := Vector2i(x, y)
			if map.is_walkable_tile(c):
				if x >= mid - 26 and x <= mid - 4 and y >= mid - 22 and y <= mid + 22:
					land_west.append(c)
				elif x >= mid + 4 and x <= mid + 26 and y >= mid - 22 and y <= mid + 22:
					land_east.append(c)
			elif map.water_passable(c, false):
				if x < mid:
					water_west.append(c)
				else:
					water_east.append(c)
	var land_center_w := map.cell_to_world(land_west[land_west.size() / 2])
	var land_center_e := map.cell_to_world(land_east[land_east.size() / 2])
	var water_center_w := map.cell_to_world(water_west[water_west.size() / 2])
	var water_center_e := map.cell_to_world(water_east[water_east.size() / 2])

	var allied_inf := ["gi", "gi", "sky_trooper"]
	var soviet_inf := ["conscript", "flak_trooper", "tesla_trooper"]
	var allied_veh := ["grizzly_tank", "ifv", "prism_tank"]
	var soviet_veh := ["rhino_tank", "flak_track", "apocalypse_tank"]
	var allied_air := ["sky_trooper", "transport_heli"]
	var soviet_air := ["kirov"]
	var allied_nav := ["cutter", "aa_cruiser", "dolphin"]
	var soviet_nav := ["cutter", "submarine", "missile_ship", "squid"]

	var china := [["pla", "pathfinder"], ["type99", "weishi", "hq9"], ["wing_loong"], ["cutter", "carrier", "hainan"]]
	var spawn_start := Time.get_ticks_usec()
	var spawned := 0
	for i in size:
		var team := i % 4
		var is_west := (team % 2 == 0)
		var is_allied: bool = (seats[team].faction == "allied")
		var bucket := (i / 4) % 20
		var uid := ""
		var pos := Vector2.ZERO
		var goal := Vector2.ZERO
		if bucket < 8: # 40% infantry
			var pool := allied_inf if is_allied else soviet_inf
			uid = pool[(i / 4) % pool.size()]
			var cells := land_west if is_west else land_east
			pos = map.cell_to_world(cells[i % cells.size()])
			goal = land_center_e if is_west else land_center_w
		elif bucket < 14: # 30% vehicles
			var pool := allied_veh if is_allied else soviet_veh
			uid = pool[(i / 4) % pool.size()]
			var cells := land_west if is_west else land_east
			pos = map.cell_to_world(cells[(i * 7) % cells.size()])
			goal = land_center_e if is_west else land_center_w
		elif bucket < 17: # 15% air
			var pool := allied_air if is_allied else soviet_air
			uid = pool[(i / 4) % pool.size()]
			var cells := land_west if is_west else land_east
			pos = map.cell_to_world(cells[(i * 11) % cells.size()])
			goal = land_center_e if is_west else land_center_w
		else: # 15% naval
			var pool := allied_nav if is_allied else soviet_nav
			uid = pool[(i / 4) % pool.size()]
			var cells := water_west if is_west else water_east
			pos = map.cell_to_world(cells[(i * 13) % cells.size()])
			goal = water_center_e if is_west else water_center_w
		if three_factions and team == 2:
			var pool: Array = china[0 if bucket < 8 else 1 if bucket < 14 else 2 if bucket < 17 else 3]
			uid = pool[(i / 4) % pool.size()]
		var u := world.spawn_unit(team, uid, pos)
		if u != null:
			u.order_attack_move(goal)
			spawned += 1
	check(spawned == size, "Mixed stress spawns %d units" % size)
	return (Time.get_ticks_usec() - spawn_start) / 1000.0

func stress(size: int) -> void:
	var spawn_ms := spawn_stress(size)
	var times := PackedInt64Array()
	var total := 0
	for frame in 120:
		var start := Time.get_ticks_usec()
		step(1.0 / 30.0)
		var elapsed := Time.get_ticks_usec() - start
		times.append(elapsed)
		total += elapsed
	times.sort()
	print("STRESS units=%d end_units=%d avg_ms=%.3f p95_ms=%.3f max_ms=%.3f spawn_ms=%.1f" % [
		size, world.units.size(), total / 120000.0, times[113] / 1000.0, times[-1] / 1000.0, spawn_ms])
	check(index_valid(), "Spatial index valid after %d-unit mixed stress" % size)

# Headless game-rate simulation. Record both main-thread capture and end-to-end file latency.
func profile_battle(size: int) -> void:
	spawn_stress(size, true)
	var times := PackedInt64Array()
	var units_us := 0
	var dt := 1.0 / Engine.physics_ticks_per_second
	for _warm in 15:
		step(dt, false)
	for frame in 180:
		var start := Time.get_ticks_usec()
		units_us += step(dt, true)
		times.append(Time.get_ticks_usec() - start)
	times.sort()
	var capture := PackedInt64Array()
	var latency := PackedInt64Array()
	for i in 5:
		var start := Time.get_ticks_usec()
		world._start_autosave()
		capture.append(Time.get_ticks_usec() - start)
		var ok := world.finish_autosave()
		latency.append(Time.get_ticks_usec() - start)
		check(ok, "Write sample %d" % i)
	capture.sort()
	latency.sort()
	print("PROFILE hz=%d count=%d end=%d median_ms=%.3f p95_ms=%.3f units_avg_ms=%.3f main_ms=%.3f save_ms=%.3f" % [Engine.physics_ticks_per_second, size, world.units.size(), times[89] / 1000.0, times[170] / 1000.0, units_us / 180000.0, capture[2] / 1000.0, latency[2] / 1000.0])
	check(world.load_match(world.AUTO_PATH) and index_valid(), "Mixed three-faction battle reloads")
