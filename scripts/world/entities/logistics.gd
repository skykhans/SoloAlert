extends RefCounted
## Transport boarding, garrison unloading, naval launch, and facility/repair vehicle logistics.

const FACILITIES := ["hospital", "service", "depot", "dock"]
const FACILITY_SET := {"hospital": true, "service": true, "depot": true, "dock": true}
const DEPOT_RANGE := 180.0
const BAY_RANGE := 2.0 * GameData.TILE_SIZE
const VEHICLE_RANGE := 100.0
const VEHICLE_RATE := 18.0
const FACILITY_RATE := 32.0
const PASSENGER_TIMERS := ["iron_curtain_timer", "chrono_slow_timer", "_blink_cd", "_fire_cd"]

static func can_carry(host_id: String, rider: Dictionary) -> bool:
	if host_id == "outpost": return rider.id in GameData.RIFLEMEN
	if rider.get("is_air", false) or rider.get("producer") == "dock": return false
	if host_id in ["ferry", "hainan"]: return rider.tab in ["infantry", "vehicle"]
	return rider.tab == "infantry" or (host_id == "transport_heli" and rider.id == "mcv")

static func accepts(host: EntityBase, unit: Unit) -> bool:
	return host.passengers.size() < host.capacity and compatible(host, unit)

static func compatible(host: EntityBase, unit: Unit) -> bool:
	if not host.is_alive or not unit.is_alive or host.capacity <= 0: return false
	if unit.controller != null or unit.controlled_unit != null or unit.chrono_lock > 0.0 or not unit.demolition.is_empty(): return false
	if host.team != unit.team and not (host.entity_id == "outpost" and host.team == GameData.Team.NEUTRAL): return false
	if host.entity_id == "transport_heli" and not host.world_ref.battle_map.is_walkable_tile(host.world_ref.battle_map.world_to_cell(host.position)): return false
	return not unit.is_air and unit.parasite_team < 0 and can_carry(host.entity_id, unit.def_data)

static func incoming(host: EntityBase, team: int) -> Array[Unit]:
	var riders: Array[Unit] = []
	for u: Unit in host.world_ref._team_units_ref(team):
		if not u.is_alive: continue
		if u.order_mode == Unit.OrderMode.BOARD and is_instance_valid(u.target_entity):
			if u.target_entity == host: riders.append(u)
			continue
		for cmd in u.orders:
			if cmd.mode == Unit.OrderMode.BOARD and is_instance_valid(cmd.value):
				if cmd.value == host: riders.append(u)
				break
	return riders

static func boarding_point(unit: Unit, host: EntityBase) -> Vector2:
	return unit.world_ref.battle_map.approach_point(unit.position, host.position, host.radius + 35.0)

static func board(unit: Unit, host: EntityBase) -> bool:
	if not accepts(host, unit): return false
	if host.team == GameData.Team.NEUTRAL:
		unit.world_ref.capture_building(host, unit.team)
	var record := {"id":unit.entity_id, "faction":unit.faction, "hp":unit.hp, "max_hp":unit.max_hp, "xp":unit.xp, "rank":unit.vet_rank, "cargo":unit.cargo}
	if not unit.passengers.is_empty(): record.passengers = unit.passengers
	if not unit.disguise.is_empty(): record.disguise = unit.disguise
	if unit.chrono_primed: record.chrono_primed = true
	for timer in PASSENGER_TIMERS:
		if unit.get(timer) > 0: record[timer] = unit.world_ref.elapsed_time + unit.get(timer)
	host.passengers.append(record)
	if host.entity_id == "ifv":
		host.refresh_ifv_mount()
		if not host._rider_arms.is_empty(): host._fire_cd = maxf(host._fire_cd, unit._fire_cd)
	unit.is_alive = false
	unit.world_ref._remove_entity(unit)
	host.queue_redraw()
	return true

static func has_space(world: BattleWorld, cell: Vector2i, radius := 0.0, preview := false) -> bool:
	if not world.battle_map.is_walkable_tile(cell): return false
	var pos := world.battle_map.cell_to_world(cell)
	for unit in world.nearby_units(pos, maxf(24.0, radius + world.spatial.max_unit_radius)):
		if unit.is_air and not unit.is_parachuting(): continue
		if preview and not world.spotted(unit, 0): continue
		var clearance := radius + unit.radius if radius > 0.0 else 24.0
		if unit.position.distance_squared_to(pos) < clearance * clearance: return false
	return true

static func exit_cells(building: Building) -> Array[Vector2i]:
	return footprint_exits(building.grid_origin, building.grid_size)

static func footprint_exits(origin: Vector2i, size: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for x in size.x:
		cells.append(origin + Vector2i(x, size.y))
		cells.append(origin + Vector2i(x, -1))
	for y in size.y:
		cells.append(origin + Vector2i(size.x, y))
		cells.append(origin + Vector2i(-1, y))
	return cells

static func launch_position(world: BattleWorld, origin: Vector2i, size: Vector2i, id: String, preview := false) -> Vector2:
	var map := world.battle_map
	var footprint := Rect2i(origin, size)
	var cells: Array[Vector2i] = []
	for cell in footprint_exits(origin, size):
		if map.water_passable(cell, false): cells.append(cell)
	# Collision radii only cover the midship section. Reserve the visible hull at launch.
	var width: float = SpriteAtlas.FLEET_WIDTH[id]
	var extent := Unit.fleet_extent(width, 0, true)
	var lift := 0.0 if GameData.UNITS[id].get("submerged", false) else width * Unit.UnitVisuals.SHIP_LIFT
	var occupied: Array[Rect2] = []
	const LAYERS := 9
	var center := (Vector2(origin) + Vector2(size) * 0.5) * BattleMap.TS
	for ship in world.nearby_units(center, (LAYERS + 1) * BattleMap.TS + 2 * SpriteAtlas.FLEET_WIDTH.carrier):
		if not ship.is_naval() or (preview and not world.spotted(ship, 0)): continue
		occupied.append(ship.get_selection_rect().grow(4.0))
	var start := 0
	for layer in LAYERS:
		var end := cells.size()
		for i in range(start, end):
			var pos := map.cell_to_world(cells[i])
			var hull := Rect2(pos - Vector2(0, lift) - extent, extent * 2)
			var free := true
			for other in occupied:
				if hull.intersects(other):
					free = false
					break
			if free: return pos
			if layer == LAYERS - 1: continue
			for direction in BattleMap.CARDINALS:
				var next: Vector2i = cells[i] + direction
				if not footprint.has_point(next) and next not in cells and map.water_passable(next, false): cells.append(next)
		if end == cells.size(): break
		start = end
	return Vector2.INF

static func drop_zone(world: BattleWorld, center: Vector2i) -> Array[Vector2i]:
	var map := world.battle_map
	var zone: Array[Vector2i] = []
	if not map.is_walkable_tile(center) or map.get_tile(center) == GameData.TileType.BRIDGE: return zone
	for radius in range(3):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if maxi(absi(x), absi(y)) != radius: continue
				var cell := center + Vector2i(x, y)
				if map.get_tile(cell) == GameData.TileType.BRIDGE: continue
				if not map.can_walk_between(center, cell) or not has_space(world, cell): continue
				zone.append(cell)
				if zone.size() == GameData.BUILDINGS.airstrip.squad_size: return zone
	zone.clear()
	return zone

static func ferry_shore(world: BattleWorld, center: Vector2i, goal: Vector2i, radius: float) -> Vector2i:
	var map := world.battle_map
	if map.is_walkable_tile(center): return center
	var nearest := Vector2i(-1, -1)
	for direction in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
		var cell: Vector2i = center + direction
		if not map.is_walkable_tile(cell) or (goal.x >= 0 and not map.can_walk_between(cell, goal)): continue
		if has_space(world, cell, radius): return cell
		nearest = cell
	return nearest

static func unload(host: EntityBase, destination := Vector2.ZERO) -> void:
	if host.passengers.is_empty() or (host is Unit and host.chrono_lock > 0.0): return
	var world: BattleWorld = host.world_ref
	var map := world.battle_map
	var center := map.world_to_cell(host.position)
	if host.entity_id == "transport_heli" and not map.is_walkable_tile(center):
		if host.team == GameData.Team.PLAYER: world.status_message.emit(world.tr("UNLOAD_LAND"), Color.ORANGE)
		return
	var goal := map.find_nearest_walkable(map.world_to_cell(destination)) if destination != Vector2.ZERO else Vector2i(-1, -1)
	var aboard := host.passengers.size()
	var shore := center if host is Unit and map.is_walkable_tile(center) else goal
	if host.entity_id in ["ferry", "hainan"]:
		shore = ferry_shore(world, center, goal, GameData.UNITS[host.passengers[0].id].radius)
		if shore.x < 0:
			if host.team == GameData.Team.PLAYER: world.status_message.emit(world.tr("UNLOAD_COAST"), Color.ORANGE)
			return
	if destination != Vector2.ZERO and not map.can_walk_between(shore, goal): return
	var land := false
	for r in range(1, 4):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				var cell := center + Vector2i(x, y)
				if maxi(absi(x), absi(y)) != r or not map.is_walkable_tile(cell): continue
				if shore.x >= 0 and not map.can_walk_between(shore, cell): continue
				land = true
				if not has_space(world, cell, GameData.UNITS[host.passengers[0].id].radius): continue
				var record: Dictionary = host.passengers.pop_front()
				if host.entity_id == "ifv":
					if host.controlled_unit != null: host.release_control()
					if not host._rider_arms.is_empty() and host._fire_cd > 0.0: record._fire_cd = world.elapsed_time + host._fire_cd
					host.refresh_ifv_mount()
				var unit := world.spawn_unit(host.team, record.id, map.cell_to_world(cell), record.get("faction", ""))
				unit.max_hp = record.max_hp
				unit.hp = record.hp
				unit.vet_rank = record.rank
				unit.xp = record.xp
				unit.cargo = record.cargo
				if record.has("passengers"):
					unit.passengers = record.passengers
					if unit.entity_id == "ifv": unit.refresh_ifv_mount()
				if record.has("disguise"): unit.disguise = record.disguise
				for timer in PASSENGER_TIMERS:
					if record.has(timer): unit.set(timer, maxf(0.0, record[timer] - world.elapsed_time))
				unit.chrono_primed = unit.chrono_slow_timer > 0.0 and record.has("chrono_primed")
				if (unit.vet_rank >= 2 and unit.hp < unit.max_hp) or unit.iron_curtain_timer > 0.0 or unit.chrono_slow_timer > 0.0:
					unit._wake_process()
				if not host.is_alive and host.entity_id == "outpost":
					var away := (unit.position - host.position).normalized()
					var escape := map.find_nearest_walkable(map.world_to_cell(unit.position + away * 80.0))
					if map.can_walk_between(cell, escape): unit.order_move(map.cell_to_world(escape))
				elif destination != Vector2.ZERO: unit.order_attack_move(map.cell_to_world(goal))
				if host.passengers.is_empty(): return
	if host.is_alive and host.team == GameData.Team.PLAYER:
		var reason := world.tr("UNLOAD_OCCUPIED") if land else world.tr("UNLOAD_NO_SPACE")
		world.status_message.emit(world.tr("UNLOAD_PARTIAL") % [reason, aboard - host.passengers.size(), host.passengers.size()], Color.ORANGE)

static func heal_passengers(passengers: Array, delta: float) -> void:
	for rider in passengers:
		if rider.rank >= 2 and rider.hp < rider.max_hp:
			rider.hp = minf(rider.max_hp, rider.hp + EntityBase.elite_healing(rider.max_hp, delta))
		if rider.has("passengers"):
			heal_passengers(rider.passengers, delta)

static func passenger_count(host: EntityBase) -> int:
	var count := host.passengers.size()
	for rider in host.passengers:
		if rider.has("passengers"): count += rider.passengers.size()
	return count

static func lose_passengers(host: EntityBase, attacker_team: int) -> void:
	if host.passengers.is_empty(): return
	host.world_ref.record_losses(host.team, attacker_team, passenger_count(host))
	host.passengers.clear()

static func needs_service(unit: Unit) -> bool:
	return unit.is_alive and not unit.is_air and not unit._is_air_def and not unit.def_data.get("marine_animal", false) and (unit.hp < unit.max_hp or unit.parasite_team >= 0 or not unit.demolition.is_empty())

static func can_service(source: EntityBase, unit: Unit) -> bool:
	if source == unit or not source.is_alive or source.team != unit.team or not needs_service(unit): return false
	if unit.is_naval() or source.entity_id == "dock": return unit.is_naval() and source.entity_id == "dock"
	if source is Unit: return source.is_repair_vehicle() and not unit.is_infantry
	return FACILITY_SET.has(source.entity_id) and unit.is_infantry == (source.entity_id == "hospital")

static func service_range(source: EntityBase) -> float:
	if source is Unit: return VEHICLE_RANGE
	return DEPOT_RANGE if source.entity_id == "depot" else BAY_RANGE

static func service_point(source: EntityBase, unit: Unit) -> Vector2:
	var map: BattleMap = source.world_ref.battle_map
	if source.entity_id == "dock":
		var berth := Vector2.INF
		var best := INF
		for cell in exit_cells(source):
			if not map.water_passable(cell, false): continue
			var point := map.cell_to_world(cell)
			var distance := point.distance_squared_to(unit.position)
			if distance < best and unit.can_travel_to(point):
				best = distance
				berth = point
		return berth
	if source is Unit:
		return map.approach_point(source.position, unit.position, VEHICLE_RANGE)
	return map.approach_point(unit.position, source.position, service_range(source))

static func at_facility(source: Building, unit: Unit) -> bool:
	if source.entity_id == "dock":
		var map: BattleMap = source.world_ref.battle_map
		if not map.water_passable(map.world_to_cell(unit.position), false): return false
	var r := service_range(source)
	return source.position.distance_squared_to(unit.position) <= r * r

static func nearest_service(unit: Unit, candidates: Array) -> EntityBase:
	var best: EntityBase
	var best_dist := INF
	for source: EntityBase in candidates:
		if not can_service(source, unit): continue
		var dist := source.position.distance_squared_to(unit.position)
		if dist < best_dist and service_point(source, unit) != Vector2.INF:
			best = source
			best_dist = dist
	return best

static func _restore(unit: Unit, amount: float) -> void:
	if not unit.is_infantry and unit.visible: unit._weld_left = 0.14
	if not unit.demolition.is_empty(): unit.disarm()
	if unit.parasite_team >= 0: unit.purge_parasite()
	if unit.hp < unit.max_hp: unit.heal(amount)

static func call_for_repairs(bay: Building) -> void:
	const REACH := 6.0 * GameData.TILE_SIZE
	var patient: Unit
	for u in bay.world_ref.nearby_units(bay.position, REACH):
		if u.team != bay.team or not u.is_alive: continue
		if u.order_mode == Unit.OrderMode.SEEK_SERVICE and u.target_entity == bay: return
		if u.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD] or not u.orders.is_empty() or u.target_entity != null: continue
		if u.deployed or u.can_harvest or u._exit_time > 0 or u.chrono_lock > 0.0 or u.position.distance_squared_to(bay.position) > REACH * REACH: continue
		if not can_service(bay, u) or (patient != null and patient.get_hp_ratio() <= u.get_hp_ratio()): continue
		if service_point(bay, u) != Vector2.INF: patient = u
	if patient == null: return
	var post := patient.target_pos if patient.order_mode == Unit.OrderMode.GUARD else patient.position
	patient.issue(Unit.OrderMode.SEEK_SERVICE, bay)
	patient.issue(Unit.OrderMode.MOVE, post, true)

static func service(source: EntityBase, delta: float) -> int:
	if source.team == GameData.Team.NEUTRAL: return 0
	if source is Unit and source.order_mode == Unit.OrderMode.SERVICE:
		if not is_instance_valid(source.target_entity): return 0
		var target: EntityBase = source.target_entity
		if target is Unit and can_service(source, target) and source.position.distance_squared_to(target.position) <= VEHICLE_RANGE * VEHICLE_RANGE:
			_restore(target, VEHICLE_RATE * delta)
			return 1
		return 0
	if source.is_building() and not FACILITY_SET.has(source.entity_id): return 0
	var radius := service_range(source)
	var r2 := radius * radius
	var count := 0
	var bay := source as Building if source.entity_id != "depot" else null
	if bay != null: bay.servicing_unit = null
	for u: Unit in source.world_ref.nearby_units(source.position, radius):
		if not can_service(source, u) or source.position.distance_squared_to(u.position) > r2: continue
		if bay != null:
			if u.order_mode != Unit.OrderMode.SEEK_SERVICE or u.target_entity != bay or not at_facility(bay, u): continue
			if u.service_since < 0.0: u.service_since = bay.world_ref.elapsed_time
			if bay.servicing_unit == null or u.service_since < bay.servicing_unit.service_since:
				bay.servicing_unit = u
			continue
		_restore(u, (FACILITY_RATE if source.is_building() else VEHICLE_RATE) * delta)
		count += 1
		if source.entity_id != "depot": break
	if bay != null and bay.servicing_unit != null:
		_restore(bay.servicing_unit, FACILITY_RATE * delta)
		return 1
	return count
