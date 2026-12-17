extends Node

var world: BattleWorld
var failures := 0

func _ready() -> void:
	call_deferred("run")

func run() -> void:
	if not OS.get_user_data_dir().replace("\\", "/").contains("/.godot/test-profile/"):
		get_tree().quit(2)
		return
	AudioSynth.set_muted(true)
	world = BattleWorld.new()
	add_child(world)
	world.process_mode = Node.PROCESS_MODE_DISABLED
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or args[0] == "bench":
		for size in [500, 1000]:
			benchmark(size)
			await get_tree().process_frame
	elif args[0] == "checks":
		verify_routes()
		verify_commanders()
		for size in [500, 1000]:
			await get_tree().process_frame
			verify_combat(size)
	elif not await simulate(args[0] == "soak", int(args[1])):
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

func simulate(realtime: bool, seconds: int) -> bool:
	var seats := []
	for i in 8:
		seats.append({"side": i % 2, "spawn": i, "faction": "allied" if i in [0, 1, 4, 5] else "soviet", "style": i % 3})
	var start := Time.get_ticks_msec()
	var rounds := 0
	var resumed := 0
	var ticks := 0
	var peak := 0
	var simulated := 0.0
	var observed := {}
	var next_report := 60.0
	var clock := 0.0
	var maps := ["ore_valley", "tidal_bay", "twin_bridges", "iron_fortress"]
	while clock < seconds:
		var map_id: String = maps[rounds % maps.size()]
		seed(3026 + rounds)
		world.start_match({"map_id":map_id, "seed":3026 + rounds, "seats":seats, "starting_credits":10000, "ai_difficulty":"normal"})
		var player := SkirmishAI.new()
		world.add_child(player)
		player.setup(world, 0, "allied", "normal")
		var loaded := false
		if realtime: world.process_mode = Node.PROCESS_MODE_INHERIT
		while not world.match_ended and clock < seconds:
			if realtime:
				await get_tree().process_frame
			else:
				step(0.1)
				if ticks % 10 == 0: await get_tree().process_frame
			ticks += 1
			peak = maxi(peak, world.units.size())
			if not loaded and world.elapsed_time >= 90.0:
				var count := world.units.size()
				if not world.save_match() or not world.load_match() or world.units.size() != count or not index_valid(): return false
				loaded = true
			clock = (Time.get_ticks_msec() - start) / 1000.0 if realtime else simulated + world.elapsed_time
			if ticks % 30 == 0:
				for u in world.units:
					if u.entity_id == "wing" and u.is_air: observed.airborne = true
					if u.entity_id == "cutter" and u.order_mode == Unit.OrderMode.ATTACK_MOVE: observed.patrol = true
				for b in world.buildings:
					if b.team != GameData.Team.NEUTRAL and b.def_data.tab == "neutral": observed.capture = true
				for t in 8:
					if world.count_building_type(t, "con_yard") > 1: observed.expansion = true
			if clock >= next_report:
				if not index_valid(): return false
				var bases := []
				for t in 8: bases.append(world.remaining_bases(t))
				print("PROGRESS seconds=%d map=%s game=%.1f units=%d bases=%s kills=%d" % [clock, map_id, world.elapsed_time, world.units.size(), bases, world._sum_alliance_stats(true).units_killed + world._sum_alliance_stats(false).units_killed])
				next_report += 60
		world.remove_child(player)
		player.queue_free()
		if loaded and world.elapsed_time > 91: resumed += 1
		simulated += world.elapsed_time
		if world.match_ended:
			rounds += 1
			var winner: int = world.team_state.keys().filter(func(t): return world.remaining_bases(t) > 0).front()
			print("RESULT map=%s time=%.1f side=%d allies=%s enemies=%s" % [map_id,world.elapsed_time,world.team_state[winner].side,world._sum_alliance_stats(true),world._sum_alliance_stats(false)])
	print("OBSERVED ", observed)
	print("RUN mode=%s elapsed=%.1f simulated=%.1f rounds=%d resumed=%d peak_units=%d ticks=%d" % ["realtime" if realtime else "accelerated",clock,simulated,rounds,resumed,peak,ticks])
	return ticks > 0 and peak >= 8 and (seconds < 100 or resumed > 0) and (seconds < 900 or rounds > 0)

func step(dt: float) -> void:
	world._process(dt)
	world.battle_map._process(dt)
	for u in world.units.duplicate():
		u._physics_process(dt)
		u._process(dt)
	for b in world.buildings.duplicate(): b._process(dt)
	world.fx._process(dt)
	for node in world.get_children():
		if node is SkirmishAI: node._process(dt)

func index_valid() -> bool:
	var indexed := 0
	for key in world._buckets:
		for unit in world._buckets[key]:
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
	var squad: Array[Unit] = []
	for i in 36:
		var cell := Vector2i(15 + i % 6, 48 + i / 6)
		squad.append(world.spawn_unit(0, "gi" if i % 2 else "grizzly_tank", map.cell_to_world(cell)))
	world._formation_order(squad, map.cell_to_world(Vector2i(30, 65)), Unit.OrderMode.MOVE, false)
	var crossed := {}
	for tick in 550:
		for u in squad:
			u._physics_process(0.05)
			if map.world_to_cell(u.position) in bridge.cells: crossed[u] = true
	check(crossed.size() == squad.size() and squad.all(func(u): return u.order_mode == Unit.OrderMode.IDLE and u.position.distance_to(u.target_pos) < 32), "Mixed formation crossed bridge and arrived (%d/36)" % crossed.size())
	check(index_valid(), "Cross-cell movement maintains spatial index")
	var runner := squad[0]
	runner.position = map.cell_to_world(Vector2i(18, 51))
	check(index_valid(), "Teleport updates spatial index immediately")
	# Isolate this crossing so a broken bridge cuts off all alternate routes.
	for y in map.H:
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
	check(runner.order_mode == Unit.OrderMode.IDLE and runner.position.distance_to(goal) < 12, "Bridge repair resumes original route")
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
