class_name NavalPlanner
extends RefCounted
## Amphibious crossing, transport airlift, beach landing, and naval fleet escort planner for SkirmishAI.

const _CARDINAL_I := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const _CARDINAL_I_AIR := [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]
const _CARDINAL_V := [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]

var ai: SkirmishAI

func _init(owner_ai: SkirmishAI) -> void:
	ai = owner_ai

func plan_crossing(dock: Building) -> void:
	var world: BattleWorld = ai.world_ref
	var map: BattleMap = world.battle_map
	var exit := map.water_exit(dock.grid_origin)
	if exit.x < 0: return
	var base := map.find_nearest_walkable(world.spawn_points[ai.team])
	var home := map.approach_point(map.cell_to_world(base), map.cell_to_world(exit), 6 * BattleMap.TS)
	if home == Vector2.INF: return
	var best := INF
	for t in world.team_state:
		if world.allied(t, ai.team) or world.remaining_bases(t) == 0: continue
		var goal := map.cell_to_world(world.spawn_points[t])
		var end := map.find_nearest_walkable(map.world_to_cell(goal))
		var route := map.water_route(home, map.cell_to_world(end), true)
		if route.size() >= best or route.is_empty() or map.world_to_cell(route[-1]) != end: continue
		var first := -1
		var last := -1
		for i in route.size():
			if map.get_tile(map.world_to_cell(route[i])) == GameData.TileType.WATER:
				if first < 0: first = i
				last = i
		if first < 1 or last - first < 4 or last + 1 >= route.size(): continue
		var pickup := route[first - 1]
		if dock.position.distance_squared_to(pickup) > 1100.0 * 1100.0: continue
		if not map.can_walk_between(base, map.world_to_cell(pickup)): continue
		best = route.size()
		ai._crossing = {"pickup": pickup, "landing": route[last + 1], "goal": goal, "enemy": t, "deadline": 0.0, "outbound": false}

func redirect_ferry(ferry: Unit, update_route := false, reserved: Array[Vector2i] = []) -> bool:
	var world: BattleWorld = ai.world_ref
	var map: BattleMap = world.battle_map
	var goal := map.find_nearest_walkable(map.world_to_cell(ai._crossing.goal))
	var route := map.water_route(ferry.position, map.cell_to_world(goal), true)
	for point in route:
		var cell := map.world_to_cell(point)
		if cell in reserved or not map.can_walk_between(cell, goal) or not EntityBase.Logistics.has_space(world, cell, ferry.radius): continue
		if point.distance_squared_to(ferry.position) <= 576.0: continue
		reserved.append(cell)
		if update_route: ai._crossing.landing = point
		ferry.order_move(point)
		return true
	return false

func pause_crossing(fleet: Array[Unit], troops: Array[Unit]) -> void:
	var world: BattleWorld = ai.world_ref
	ai._crossing.blocked = true
	ai._crossing_retry = world.elapsed_time + 30.0
	var fleet_set := {}
	for f in fleet:
		fleet_set[f] = true
	var landing: Vector2 = ai._crossing.landing
	var near_r2 := float(4 * GameData.TILE_SIZE) * float(4 * GameData.TILE_SIZE)
	for u in troops:
		if u.order_mode == Unit.OrderMode.BOARD and u.target_entity is Unit and fleet_set.has(u.target_entity):
			u.order_stop()
		if not u._is_naval or u.entity_id == "ferry" or (u.order_mode != Unit.OrderMode.ATTACK_MOVE and u.order_mode != Unit.OrderMode.PATROL):
			continue
		var w_range: float = float(u.get_active_weapon().range)
		var near_landing := u.target_pos.distance_squared_to(landing) <= w_range * w_range
		var near_ferry := false
		if not near_landing:
			for f in fleet:
				if f.position.distance_squared_to(u.target_pos) <= near_r2:
					near_ferry = true
					break
		if near_landing or near_ferry:
			u.order_stop()
	for ferry in fleet:
		ferry.order_stop()

func resume_crossing(fleet: Array[Unit], loaded: int) -> void:
	var world: BattleWorld = ai.world_ref
	var previous := ai._crossing
	ai._crossing = {}
	var dock: Building = world.find_first_building(ai.team, "dock")
	if dock != null: plan_crossing(dock)
	elif previous.is_empty(): return
	ai._crossing_retry = world.elapsed_time + 30.0
	if loaded == 0: return
	if not ai._crossing.is_empty():
		ai._crossing.outbound = true
		return
	if previous.is_empty(): return
	ai._crossing = previous
	var map: BattleMap = world.battle_map
	var base := map.find_nearest_walkable(world.spawn_points[ai.team])
	if not map.can_walk_between(base, map.world_to_cell(previous.pickup)):
		if not map.is_walkable_tile(base): return
		ai._crossing.pickup = map.cell_to_world(base)
	if world.remaining_bases(previous.enemy) == 0 or previous.get("returning", false):
		ai._crossing.returning = true
	else:
		var redirected := false
		for ferry in fleet:
			if not ferry.passengers.is_empty() and redirect_ferry(ferry, true):
				redirected = true
				break
		if not redirected: return
	ai._crossing.blocked = false
	ai._crossing.outbound = true

# Hainan has a dry landing site and a separate berth one cell offshore.
func _berth(ship: Unit, beach: Vector2) -> Vector2:
	var map: BattleMap = ai.world_ref.battle_map
	var cell := map.world_to_cell(beach)
	for direction in _CARDINAL_I:
		var water: Vector2i = cell + direction
		if not map.water_passable(water, false): continue
		var point := map.cell_to_world(water)
		if map.world_to_cell(ship.position) == water or (ship.target_pos == point and not ship.path.is_empty()) or ship.can_travel_to(point): return point
	return Vector2.INF

func _landing_ship(ship: Unit, troops: Array[Unit]) -> void:
	var plan := ai._crossing
	if ship.chrono_lock > 0.0 or plan.is_empty() or plan.get("blocked", false): return
	var map: BattleMap = ai.world_ref.battle_map
	var loaded := not ship.passengers.is_empty()
	var returning: bool = plan.get("returning", false)
	if not loaded:
		if ai.world_ref.fx.has_sortie(ship): return
		var target := ship.target_entity
		if ship.order_mode == Unit.OrderMode.ATTACK_TARGET and ship._fire_cd <= 0.0 and is_instance_valid(target) and ship.can_target(target):
			if ai.world_ref.spotted(target, ai.team) and ship.position.distance_to(target.position) <= ship.get_active_weapon().range: return
	var boarding := EntityBase.Logistics.incoming(ship, ai.team)
	if loaded and not returning and not boarding.is_empty() and ship.passengers.size() < ship.capacity:
		if ship.boarding_since < 0.0: ship.boarding_since = ai.world_ref.elapsed_time
		if ai.world_ref.elapsed_time - ship.boarding_since < 8.0: return
		for rider in boarding: rider.order_stop()
	ship.boarding_since = -1.0
	var port := _berth(ship, plan.landing if loaded and not returning else plan.pickup)
	if port == Vector2.INF: return
	if map.world_to_cell(ship.position) != map.world_to_cell(port):
		if ship.order_mode != Unit.OrderMode.MOVE or ship.target_pos != port or ship.path.is_empty(): ship.order_move(port)
		return
	if ship.order_mode == Unit.OrderMode.MOVE: ship.order_stop()
	if loaded:
		EntityBase.Logistics.unload(ship, Vector2.ZERO if returning else plan.goal)
		if not returning:
			for enemy in ai._contacts:
				if ship.can_target(enemy) and ship.position.distance_to(enemy.position) <= ship.get_active_weapon().range:
					ship.order_attack(enemy)
					break
		return
	if returning: return
	var seats := ship.capacity - boarding.size()
	for rider in troops:
		if seats <= 0: break
		if rider.position.distance_squared_to(plan.pickup) > 192.0 * 192.0 or not can_embark(rider, ship.entity_id, plan.pickup): continue
		rider.issue(Unit.OrderMode.BOARD, ship)
		if rider.order_mode == Unit.OrderMode.BOARD: seats -= 1

func manage_ferry(troops: Array[Unit] = []) -> void:
	var world: BattleWorld = ai.world_ref
	if troops.is_empty():
		troops = world.get_team_units(ai.team)
	var fleet: Array[Unit] = []
	var loaded := 0
	var capacity := 0
	for u in troops:
		if u.entity_id == "ferry":
			fleet.append(u)
			loaded += u.passengers.size()
			capacity += u.capacity
	var map: BattleMap = world.battle_map
	if not ai._crossing.is_empty() and not ai._crossing.get("blocked", false):
		var pickup_cell := map.world_to_cell(ai._crossing.pickup)
		var base := map.find_nearest_walkable(world.spawn_points[ai.team])
		var lost_goal: bool = world.remaining_bases(ai._crossing.enemy) == 0 and not ai._crossing.get("returning", false)
		if lost_goal or not map.can_walk_between(base, pickup_cell):
			pause_crossing(fleet, troops)
			ai._crossing_retry = world.elapsed_time
	if ai._crossing.is_empty() or ai._crossing.get("blocked", false):
		if world.elapsed_time < ai._crossing_retry: return
		resume_crossing(fleet, loaded)
		if ai._crossing.is_empty() or ai._crossing.get("blocked", false): return
	for ship in troops:
		if ship.entity_id == "hainan": _landing_ship(ship, troops)
	if ai._crossing.get("returning", false):
		_manage_returning_ferries(fleet, troops)
		return
	if ai._crossing.outbound:
		_manage_outbound_ferries(fleet, troops)
		return
	if not _update_crossing_goal(map):
		pause_crossing(fleet, troops)
		return
	if fleet.is_empty(): return
	_stage_and_board_ferries(fleet, troops, loaded, capacity)

func _manage_returning_ferries(fleet: Array[Unit], troops: Array[Unit]) -> void:
	var all_empty := true
	for ferry in fleet:
		if ferry.passengers.is_empty(): continue
		if ferry.chrono_lock > 0.0:
			all_empty = false
			continue
		if not sail_to(ferry, ai._crossing.pickup):
			pause_crossing(fleet, troops)
			return
		if ferry.position.distance_squared_to(ai._crossing.pickup) <= 576.0:
			EntityBase.Logistics.unload(ferry)
			if not ferry.passengers.is_empty():
				pause_crossing(fleet, troops)
				return
		else:
			all_empty = false
	if all_empty: ai._crossing.clear()

func _manage_outbound_ferries(fleet: Array[Unit], troops: Array[Unit]) -> void:
	var reserved: Array[Vector2i] = []
	var any_loaded := false
	for ferry in fleet:
		if ferry.chrono_lock > 0.0:
			if not ferry.passengers.is_empty(): any_loaded = true
			continue
		if not ferry.passengers.is_empty() and not land_passengers(ferry, reserved):
			pause_crossing(fleet, troops)
			return
		if ferry.passengers.is_empty():
			if not sail_to(ferry, ai._crossing.pickup):
				pause_crossing(fleet, troops)
				return
		else:
			any_loaded = true
	if any_loaded: return
	ai._crossing.outbound = false
	ai._crossing.deadline = 0.0

func _update_crossing_goal(map: BattleMap) -> bool:
	var landing := map.world_to_cell(ai._crossing.landing)
	var best := -INF
	for target in ai._contacts:
		if not target is Building or target.team != ai._crossing.enemy or target.entity_id == "wall" or target.def_data.tab == "neutral": continue
		var value := ai._objective_value(target)
		if value <= best: continue
		var approach := map.approach_point(ai._crossing.landing, target.position, target.radius + GameData.TILE_SIZE)
		if approach == Vector2.INF: continue
		ai._crossing.goal = approach
		best = value
	if best == -INF and ai.world_ref.elapsed_time > 900.0:
		var nearest := INF
		for pos: Vector2 in ai._known_bases:
			var distance := pos.distance_squared_to(ai._crossing.landing)
			if distance >= nearest: continue
			var approach := map.approach_point(ai._crossing.landing, pos, 3 * BattleMap.TS)
			if approach == Vector2.INF: continue
			ai._crossing.goal = approach
			nearest = distance
	var goal_cell := map.find_nearest_walkable(map.world_to_cell(ai._crossing.goal))
	return map.can_walk_between(landing, goal_cell)

func stage_reinforcements(available: Array[Unit], troops: Array[Unit]) -> Array[Unit]:
	var plan := ai._crossing
	if plan.get("blocked", false) or plan.get("returning", false): return available
	var map: BattleMap = ai.world_ref.battle_map
	if ai.failed_waves < 2 and map.can_walk_between(map.world_to_cell(plan.pickup), map.world_to_cell(plan.landing)): return available
	var seats := 0
	for u in troops:
		if u.entity_id in ["ferry", "hainan"]:
			# An outbound vessel will be empty when it returns for this wave.
			seats += u.capacity
			if not plan.outbound and u.position.distance_squared_to(plan.pickup) <= 96.0 * 96.0: seats -= u.passengers.size()
		elif u.order_mode == Unit.OrderMode.BOARD and u.target_entity is Unit and u.target_entity.entity_id in ["ferry", "hainan"]: seats -= 1
		elif u.order_mode == Unit.OrderMode.ATTACK_MOVE and u.target_pos == plan.pickup and can_embark(u, "ferry", plan.pickup): seats -= 1
	if seats <= 0: return available
	var others: Array[Unit] = []
	var candidates: Array[Unit] = []
	for u in available:
		if can_embark(u, "ferry", plan.pickup): candidates.append(u)
		else: others.append(u)
	candidates.sort_custom(func(a, b): return a.position.distance_squared_to(plan.pickup) < b.position.distance_squared_to(plan.pickup))
	for u in candidates:
		if seats <= 0:
			others.append(u)
			continue
		seats -= 1
		if u.position.distance_squared_to(plan.pickup) > 96.0 * 96.0: u.order_attack_move(plan.pickup)
	return others

func _stage_and_board_ferries(fleet: Array[Unit], troops: Array[Unit], loaded: int, capacity: int) -> void:
	var world: BattleWorld = ai.world_ref
	var seats := {}
	var fleet_set := {}
	for ferry in fleet:
		fleet_set[ferry] = true
		if not sail_to(ferry, ai._crossing.pickup):
			pause_crossing(fleet, troops)
			return
		if ferry.position.distance_squared_to(ai._crossing.pickup) <= 576.0:
			seats[ferry] = ferry.capacity - ferry.passengers.size()
	var boarding: Array[Unit] = []
	var candidates: Array[Unit] = []
	var reserved := ai._reserved_vehicles(troops)
	var airlift := false
	for u in troops:
		if u.entity_id == "transport_heli":
			airlift = true
		if reserved.has(u): continue
		if u.order_mode == Unit.OrderMode.BOARD and u.target_entity is Unit and fleet_set.has(u.target_entity):
			boarding.append(u)
			if seats.has(u.target_entity): seats[u.target_entity] -= 1
		elif can_embark(u, "ferry", ai._crossing.pickup):
			candidates.append(u)
	if loaded == capacity:
		for f in fleet:
			if not f.can_travel_to(ai._crossing.landing):
				pause_crossing(fleet, troops)
				return
		if candidates.size() >= GameData.UNITS.ferry.capacity and world.get_item_queue_count(ai.team, "ferry") == 0 and world.get_credits(ai.team) >= GameData.UNITS.ferry.cost:
			world.enqueue_item(ai.team, "ferry")
	if loaded == capacity or (loaded > 0 and world.elapsed_time >= ai._crossing.deadline):
		for u in boarding: u.order_stop()
		ai._crossing.outbound = true
		for ferry in fleet:
			if not ferry.passengers.is_empty() and not sail_to(ferry, ai._crossing.landing):
				pause_crossing(fleet, troops)
				return
		return
	if loaded == 0 and boarding.is_empty(): ai._crossing.deadline = world.elapsed_time + 10.0
	var pickup: Vector2 = ai._crossing.pickup
	candidates.sort_custom(func(a, b):
		if airlift and a.is_infantry != b.is_infantry: return not a.is_infantry
		return a.position.distance_squared_to(pickup) < b.position.distance_squared_to(pickup))
	if not candidates.is_empty() and needs_home_guard(): candidates.pop_back()
	for u in candidates:
		for ferry: Unit in seats:
			if seats[ferry] <= 0: continue
			if EntityBase.Logistics.boarding_point(u, ferry) == Vector2.INF: continue
			u.issue(Unit.OrderMode.BOARD, ferry)
			seats[ferry] -= 1
			break

func needs_home_guard() -> bool:
	if ai.world_ref.elapsed_time <= 120.0: return true
	var pickup: Vector2 = ai._crossing.pickup
	for e in ai._contacts:
		if e is Unit and (e.is_air or ai._can_reach(e, pickup)):
			return true
	return false

func can_embark(u: Unit, transport: String, pickup: Vector2) -> bool:
	if u.order_mode != Unit.OrderMode.IDLE and u.order_mode != Unit.OrderMode.GUARD and u.order_mode != Unit.OrderMode.ATTACK_MOVE: return false
	if u.controller != null or u.controlled_unit != null or u.chrono_lock > 0.0 or not u.demolition.is_empty(): return false
	if u.can_harvest or u.entity_id == "guard_dog" or u.parasite_team >= 0 or u.get_active_weapon().is_empty(): return false
	if not EntityBase.Logistics.can_carry(transport, u.def_data): return false
	return u.can_travel_to(pickup)

func airlift_zone(shore: Vector2, goal: Vector2, reserved: Array[Vector2i]) -> Vector2:
	var world: BattleWorld = ai.world_ref
	var map: BattleMap = world.battle_map
	var center := map.world_to_cell(shore)
	var end := map.find_nearest_walkable(map.world_to_cell(goal))
	for r in range(1, 7):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r: continue
				var cell := center + Vector2i(x, y)
				if not map.can_walk_between(cell, end) or not EntityBase.Logistics.has_space(world, cell): continue
				if r == 1 and center not in reserved and map.can_walk_between(center, end):
					reserved.append(center)
					return shore
				for direction in _CARDINAL_I_AIR:
					var zone: Vector2i = cell + direction
					if zone in reserved or not map.can_walk_between(zone, end): continue
					reserved.append(zone)
					return map.cell_to_world(zone)
	return Vector2.INF

func manage_airlift(troops: Array[Unit] = []) -> void:
	var world: BattleWorld = ai.world_ref
	if troops.is_empty():
		troops = world.get_team_units(ai.team)
	var map: BattleMap = world.battle_map
	var reserved: Array[Vector2i] = []
	for heli: Unit in troops:
		if heli.entity_id != "transport_heli" or heli.chrono_lock > 0.0: continue
		var inbound := EntityBase.Logistics.incoming(heli, ai.team)
		var retreat: bool = ai._crossing.is_empty() or ai._crossing.get("blocked", false) or ai._crossing.get("returning", false)
		if retreat:
			for rider in inbound: rider.order_stop()
			var home := map.find_nearest_walkable(world.spawn_points[ai.team])
			if not map.is_walkable_tile(home): continue
			var base := map.cell_to_world(home)
			var zone := base if heli.passengers.is_empty() else airlift_zone(base, base, reserved)
			if zone != Vector2.INF and fly_to(heli, zone): EntityBase.Logistics.unload(heli)
			continue
		var any_boarding := false
		for rider in inbound:
			if EntityBase.Logistics.boarding_point(rider, heli) == Vector2.INF:
				rider.order_stop()
			elif rider.order_mode == Unit.OrderMode.BOARD:
				any_boarding = true
		if any_boarding: continue
		if not heli.passengers.is_empty():
			var landing := airlift_zone(ai._crossing.landing, ai._crossing.goal, reserved)
			if landing == Vector2.INF or not fly_to(heli, landing): continue
			EntityBase.Logistics.unload(heli, ai._crossing.goal)
			if heli.passengers.is_empty(): heli.order_move(ai._crossing.pickup)
			continue
		var pickup: Vector2 = ai._crossing.pickup
		if not fly_to(heli, pickup): continue
		var candidates: Array[Unit] = []
		for u: Unit in troops:
			if can_embark(u, heli.entity_id, pickup): candidates.append(u)
		candidates.sort_custom(func(a, b): return a.position.distance_squared_to(pickup) < b.position.distance_squared_to(pickup))
		for i in range(mini(heli.capacity, candidates.size() - int(needs_home_guard()))):
			candidates[i].issue(Unit.OrderMode.BOARD, heli)

func fly_to(heli: Unit, destination: Vector2) -> bool:
	if heli.position.distance_squared_to(destination) <= 144.0:
		if heli.order_mode == Unit.OrderMode.MOVE: heli.order_stop()
		return true
	if heli.order_mode != Unit.OrderMode.MOVE or heli.target_pos != destination: heli.order_move(destination)
	return false

func sail_to(ferry: Unit, destination: Vector2) -> bool:
	if ferry.position.distance_squared_to(destination) <= 576.0:
		if ferry.order_mode == Unit.OrderMode.MOVE: ferry.order_stop()
		return true
	if ferry.order_mode != Unit.OrderMode.MOVE or ferry.target_pos != destination or ferry.path.is_empty():
		ferry.order_move(destination)
	return not ferry.path.is_empty() and ferry.path[-1].distance_squared_to(destination) <= 576.0

func land_passengers(ferry: Unit, reserved: Array[Vector2i]) -> bool:
	var world: BattleWorld = ai.world_ref
	var map: BattleMap = world.battle_map
	var goal := map.find_nearest_walkable(map.world_to_cell(ai._crossing.goal))
	var landing := map.world_to_cell(ai._crossing.landing)
	var current := map.world_to_cell(ferry.position)
	if ferry.order_mode == Unit.OrderMode.MOVE and map.can_walk_between(map.world_to_cell(ferry.target_pos), goal):
		landing = map.world_to_cell(ferry.target_pos)
	elif map.can_walk_between(current, goal):
		landing = current
	if not map.can_walk_between(landing, goal): return redirect_ferry(ferry, true, reserved)
	if landing in reserved:
		var alternative := free_beach(landing, reserved)
		if alternative.x < 0: return redirect_ferry(ferry, false, reserved)
		landing = alternative
	reserved.append(landing)
	var point := map.cell_to_world(landing)
	if not sail_to(ferry, point): return redirect_ferry(ferry, false, reserved)
	if ferry.position.distance_squared_to(point) > 576.0: return true
	var aboard := ferry.passengers.size()
	EntityBase.Logistics.unload(ferry, ai._crossing.goal)
	if ferry.passengers.size() < aboard:
		world.fire_power(ai.team, "iron_curtain", ferry.position)
	return ferry.passengers.is_empty() or redirect_ferry(ferry, false, reserved)

func free_beach(center: Vector2i, reserved: Array[Vector2i]) -> Vector2i:
	var world: BattleWorld = ai.world_ref
	var map: BattleMap = world.battle_map
	for r in range(1, 4):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r: continue
				var cell := center + Vector2i(x, y)
				if cell in reserved or not map.can_walk_between(center, cell): continue
				if not EntityBase.Logistics.has_space(world, cell): continue
				for direction in _CARDINAL_I:
					if map.water_passable(cell + direction, false): return cell
	return Vector2i(-1, -1)

func coordinate_fleet(troops: Array[Unit]) -> void:
	var convoy: Array[Unit] = []
	var capital: Array[Unit] = []
	var escorts: Array[Unit] = []
	var crossing: bool = ai._crossing.get("outbound", false) and not ai._crossing.get("blocked", false) and not ai._crossing.get("returning", false)
	for ship in troops:
		if not ship._is_naval or ship.controller != null: continue
		if ship.entity_id == "hainan" and not ai._crossing.is_empty() and not ai._crossing.get("blocked", false):
			if not ship.passengers.is_empty(): convoy.append(ship)
			continue
		if ship.entity_id == "ferry":
			if crossing and not ship.passengers.is_empty(): convoy.append(ship)
			continue
		if ship.order_mode != Unit.OrderMode.IDLE and ship.order_mode != Unit.OrderMode.ATTACK_MOVE and ship.order_mode != Unit.OrderMode.PATROL: continue
		if ship._aw_is_air_strike or ship.entity_id == "missile_ship": capital.append(ship)
		else: escorts.append(ship)
	if convoy.is_empty() and capital.is_empty() and escorts.is_empty():
		return
	# Rescue loaded transports first, without changing the victim's landing orders.
	var all_ships: Array[Unit] = []
	all_ships.append_array(convoy)
	all_ships.append_array(capital)
	all_ships.append_array(escorts)
	for victim: Unit in all_ships:
		if victim.grip_left <= 0.0 or not victim._grip_active(): continue
		var squid := victim.gripped_by
		var rescuer: Unit
		for dolphin in escorts:
			if dolphin.entity_id != "dolphin" or dolphin._fire_cd > 0.0 or dolphin.chrono_lock > 0.0: continue
			var echo := dolphin.get_active_weapon(squid)
			if dolphin.position.distance_squared_to(squid.position) > float(echo.range) * float(echo.range): continue
			if not dolphin.can_target(squid) or not dolphin.has_firing_line(squid, echo): continue
			dolphin.target_entity = squid
			rescuer = dolphin
			break
		if rescuer != null: escorts.erase(rescuer)
	for ship in capital:
		if ship.order_mode == Unit.OrderMode.IDLE or (not convoy.is_empty() and ship.order_mode == Unit.OrderMode.ATTACK_MOVE and ship.target_pos.distance_to(ai._crossing.landing) > ship.get_active_weapon().range):
			patrol_coast(ship, not convoy.is_empty())
	# Keep a separate screen for each loaded transport and long-range ship.
	var leaders: Array[Unit] = []
	leaders.append_array(convoy)
	leaders.append_array(capital)
	for leader: Unit in leaders:
		for sonar in [true, false]:
			var closest: Unit
			var best := INF
			var station := Vector2.INF
			for ship in escorts:
				if ship.def_data.has("sonar") != sonar: continue
				var distance := ship.position.distance_squared_to(leader.position)
				if distance >= best: continue
				var point := escort_station(ship, leader, sonar)
				if point == Vector2.INF: continue
				closest = ship
				station = point
				best = distance
			if closest == null: continue
			escorts.erase(closest)
			screen_ship(closest, station, sonar)
	for ship in escorts:
		if ship.order_mode == Unit.OrderMode.PATROL: ship.order_stop()
		if ship.order_mode == Unit.OrderMode.IDLE: patrol_coast(ship, not convoy.is_empty())

func escort_station(ship: Unit, leader: Unit, sonar: bool) -> Vector2:
	var map: BattleMap = ai.world_ref.battle_map
	var forward := Vector2.RIGHT
	if (leader.order_mode == Unit.OrderMode.MOVE or leader.order_mode == Unit.OrderMode.ATTACK_MOVE) and leader.position != leader.target_pos:
		forward = leader.position.direction_to(leader.target_pos)
	var offset := forward * 2.0 if sonar else forward.orthogonal()
	var cell := map.world_to_cell(leader.position + offset * GameData.TILE_SIZE)
	if not map.water_passable(cell, false): cell = map.world_to_cell(leader.position)
	var point := map.cell_to_world(cell)
	if map.water_passable(cell, false) and map.clear_water_line(ship.position, point, leader): return point
	var route := map.water_route(ship.position, point, false)
	if route.is_empty() or route[-1].distance_to(leader.position) > 2 * GameData.TILE_SIZE: return Vector2.INF
	return route[-1]

func screen_ship(ship: Unit, station: Vector2, sonar: bool) -> void:
	var tile := GameData.TILE_SIZE
	var on_patrol := ship.order_mode == Unit.OrderMode.PATROL and minf(ship.target_pos.distance_to(station), ship.patrol_end.distance_to(station)) <= tile
	if not on_patrol and ship.position.distance_to(station) > tile:
		if ship.order_mode != Unit.OrderMode.ATTACK_MOVE or ship.target_pos.distance_to(station) >= tile:
			ship.order_attack_move(station)
	elif not on_patrol:
		if ship.order_mode != Unit.OrderMode.IDLE: ship.order_stop()
		if sonar:
			var map: BattleMap = ai.world_ref.battle_map
			for side in _CARDINAL_V:
				var point: Vector2 = station + side * tile * 2
				if not map.clear_water_line(ship.position, point, ship) or not ship.can_travel_to(point): continue
				ship.issue(Unit.OrderMode.PATROL, point)
				break
	for enemy in ai._contacts:
		if not enemy is Unit or not ship.can_target(enemy): continue
		if not (enemy._is_submerged if sonar else enemy.is_air): continue
		var weapon := ship.get_active_weapon(enemy)
		if ship.position.distance_to(enemy.position) <= weapon.range and ship.has_firing_line(enemy, weapon):
			ship.target_entity = enemy
			return

func _naval_priority(target: EntityBase) -> int:
	if target.entity_id in ["ferry", "hainan"] and not target.passengers.is_empty(): return 3
	if ai.style == SkirmishAI.Style.NAVAL and target.entity_id == "dock": return 3
	if target.entity_id in ["carrier", "missile_ship"]: return 2
	return int(target.entity_id == "dock")

func patrol_coast(ship: Unit, covering_landing: bool) -> void:
	var map: BattleMap = ai.world_ref.battle_map
	var targets: Array[EntityBase] = []
	for contact in ai._contacts:
		if not ship.can_target(contact): continue
		var weapon := ship.get_active_weapon(contact)
		var distance := ship.position.distance_to(contact.position)
		if distance < weapon.get("min_range", 0.0):
			ship.order_attack(contact)
			return
		if distance <= weapon.range + (contact.radius if contact.is_building() else 0.0) and ship.has_firing_line(contact, weapon): return
		if covering_landing and contact.position.distance_to(ai._crossing.landing) > weapon.range: continue
		targets.append(contact)
	var focus: Vector2 = ai._crossing.landing if covering_landing else ship.position
	targets.sort_custom(func(a, b):
		var pa := _naval_priority(a)
		var pb := _naval_priority(b)
		return pa > pb if pa != pb else focus.distance_squared_to(a.position) < focus.distance_squared_to(b.position))
	for target in targets:
		var weapon := ship.get_active_weapon(target)
		var route := map.water_route(ship.position, target.position, false)
		var reach: float = weapon.range + (target.radius if target.is_building() else 0.0)
		for point in route:
			var distance := point.distance_to(target.position)
			if distance > reach or distance < weapon.get("min_range", 0.0): continue
			if GameData.WATER_LINE_PROJ.has(weapon.proj_type) and not map.clear_water_line(point, target.position, target): continue
			ship.order_attack_move(point)
			return
	if covering_landing:
		var route := map.water_route(ship.position, ai._crossing.landing, false)
		for point in route:
			if point.distance_to(ai._crossing.landing) > ship.get_active_weapon().range: continue
			if ship.position.distance_to(point) > GameData.TILE_SIZE: ship.order_attack_move(point)
			return
	elif ship.order_mode == Unit.OrderMode.IDLE:
		var w: BattleWorld = ai.world_ref
		var enemy_teams: Array[int] = []
		for team_idx in w.team_state:
			if not w.allied(team_idx, ai.team) and w.remaining_bases(team_idx) > 0:
				enemy_teams.append(team_idx)
		if not enemy_teams.is_empty():
			var pick_team: int = enemy_teams[ai._scout_index % enemy_teams.size()]
			var goal: Vector2 = map.cell_to_world(w.spawn_points[pick_team])
			var route := map.water_route(ship.position, goal, false)
			if route.size() > 1:
				ship.order_attack_move(route[mini(route.size() - 1, maxi(1, route.size() - 3))])
				ai._scout_index += 1
