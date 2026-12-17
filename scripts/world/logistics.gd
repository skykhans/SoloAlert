extends RefCounted

const FACILITIES := ["hospital", "service", "depot"]
const FACILITY_RANGE := 180.0
const VEHICLE_RANGE := 100.0
const VEHICLE_RATE := 18.0
const FACILITY_RATE := 32.0
const PASSENGER_TIMERS := ["iron_curtain_timer", "chrono_slow_timer", "_blink_cd", "_fire_cd"]

static func can_carry(host_id: String, rider: Dictionary) -> bool:
	if host_id == "outpost": return rider.id in ["gi", "conscript"]
	if rider.get("is_air", false) or rider.get("capacity", 0) > 0: return false
	return rider.tab == "infantry" or (host_id == "ferry" and rider.id not in ["mcv", "cutter"])

static func accepts(host: EntityBase, unit: Unit) -> bool:
	return host.passengers.size() < host.capacity and compatible(host, unit)

static func compatible(host: EntityBase, unit: Unit) -> bool:
	if not host.is_alive or not unit.is_alive or host.capacity <= 0: return false
	if host.team != unit.team and not (host.entity_id == "outpost" and host.team == GameData.Team.NEUTRAL): return false
	return not unit.is_air and unit.parasite_team < 0 and can_carry(host.entity_id, unit.def_data)

# Reservations are derived from orders so stop, death and loading need no separate ledger.
static func incoming(host: EntityBase, team: int) -> Array[Unit]:
	var riders: Array[Unit] = []
	for u: Unit in host.world_ref.units:
		if u.team != team or not u.is_alive: continue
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
	if host.entity_id == "ifv": host.order_stop()
	var record := {"id":unit.entity_id, "faction":unit.faction, "hp":unit.hp, "max_hp":unit.max_hp, "xp":unit.xp, "rank":unit.vet_rank, "cargo":unit.cargo}
	for timer in PASSENGER_TIMERS:
		if unit.get(timer) > 0: record[timer] = unit.world_ref.elapsed_time + unit.get(timer)
	host.passengers.append(record)
	unit.is_alive = false
	unit.world_ref._remove_entity(unit)
	host.queue_redraw()
	return true

static func has_space(world: BattleWorld, cell: Vector2i) -> bool:
	if not world.battle_map.is_walkable_tile(cell): return false
	var pos := world.battle_map.cell_to_world(cell)
	for unit in world.nearby_units(pos, 24):
		if (not unit.is_air or unit.is_parachuting()) and unit.position.distance_to(pos) < 24: return false
	return true

static func drop_zone(world: BattleWorld, center: Vector2i) -> Array[Vector2i]:
	var map := world.battle_map
	var zone: Array[Vector2i] = []
	if not map.is_walkable_tile(center): return zone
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

static func unload(host: EntityBase, destination := Vector2.ZERO) -> void:
	if host.passengers.is_empty(): return
	var world: BattleWorld = host.world_ref
	var map := world.battle_map
	var center := map.world_to_cell(host.global_position)
	var goal := map.find_nearest_walkable(map.world_to_cell(destination)) if destination != Vector2.ZERO else Vector2i(-1, -1)
	var aboard := host.passengers.size()
	var shore := center if host is Unit and map.is_walkable_tile(center) else goal
	if destination != Vector2.ZERO and not map.can_walk_between(shore, goal): return
	var land := false
	for r in range(1, 4):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				var cell := center + Vector2i(x, y)
				if maxi(absi(x), absi(y)) != r or not map.is_walkable_tile(cell): continue
				if shore.x >= 0 and not map.can_walk_between(shore, cell): continue
				land = true
				if not has_space(world, cell): continue
				if host.entity_id == "ferry" and shore.x < 0: shore = cell
				var record: Dictionary = host.passengers.pop_front()
				var unit := world.spawn_unit(host.team, record.id, map.cell_to_world(cell), record.get("faction", ""))
				unit.max_hp = record.max_hp
				unit.hp = record.hp
				unit.vet_rank = record.rank
				unit.xp = record.xp
				unit.cargo = record.cargo
				for timer in PASSENGER_TIMERS:
					if record.has(timer): unit.set(timer, maxf(0.0, record[timer] - world.elapsed_time))
				if destination != Vector2.ZERO: unit.order_attack_move(map.cell_to_world(goal))
				if host.passengers.is_empty(): return
	if host.is_alive and host.team == GameData.Team.PLAYER:
		var reason := "附近空地已占用" if land else ("请先靠岸" if host.entity_id == "ferry" else "附近无可通行空地")
		world.status_message.emit("%s · 已卸载 %d，剩余 %d" % [reason, aboard - host.passengers.size(), host.passengers.size()], Color.ORANGE)

static func lose_passengers(host: EntityBase, attacker_team: int) -> void:
	if host.passengers.is_empty(): return
	host.world_ref.record_losses(host.team, attacker_team, host.passengers.size())
	host.passengers.clear()

static func needs_service(unit: Unit) -> bool:
	return unit.is_alive and not unit.is_air and not unit.def_data.get("is_air", false) and (unit.hp < unit.max_hp or unit.parasite_team >= 0)

static func can_service(source: EntityBase, unit: Unit) -> bool:
	if source == unit or not source.is_alive or source.team != unit.team or not needs_service(unit): return false
	if source is Unit: return source.is_repair_vehicle() and not unit.is_infantry
	return source.entity_id in FACILITIES and unit.is_infantry == (source.entity_id == "hospital")

static func service_point(source: EntityBase, unit: Unit) -> Vector2:
	var map: BattleMap = source.world_ref.battle_map
	if source is Unit:
		return map.approach_point(source.position, unit.position, VEHICLE_RANGE)
	return map.approach_point(unit.position, source.position, FACILITY_RANGE)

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
	if unit.parasite_team >= 0: unit.purge_parasite()
	if unit.hp < unit.max_hp: unit.heal(amount)

static func service(source: EntityBase, delta: float) -> int:
	if source.team == GameData.Team.NEUTRAL: return 0
	if source is Unit and source.order_mode == Unit.OrderMode.SERVICE:
		var target: EntityBase = source.target_entity
		if is_instance_valid(target) and target is Unit and can_service(source, target) and source.position.distance_to(target.position) <= VEHICLE_RANGE:
			_restore(target, VEHICLE_RATE * delta)
			return 1
		return 0
	if source.is_building() and source.entity_id not in FACILITIES: return 0
	var radius := FACILITY_RANGE if source.is_building() else VEHICLE_RANGE
	var count := 0
	for u: Unit in source.world_ref.nearby_units(source.position, radius):
		if not can_service(source, u) or source.position.distance_to(u.position) > radius: continue
		_restore(u, (FACILITY_RATE if source.is_building() else VEHICLE_RATE) * delta)
		count += 1
		if not source.is_building(): break
	return count
