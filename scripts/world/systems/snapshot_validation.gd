extends RefCounted

# Validate saved indices before replacing the live world. Only -1 represents a missing entity.
static func _reference(index: Variant, total: int, start := 0) -> bool:
	return index is int and (index == -1 or (index >= start and index < total))

static func _finite_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)

static func _valid_disguise(id: String, mask: Variant, data: Dictionary) -> bool:
	if not mask is Dictionary or id != "spy": return false
	var model: Dictionary = GameData.UNITS.get(mask.get("id"), {})
	if model.get("tab") != "infantry" or model.get("is_air", false) or model.id in ["spy", "guard_dog"]: return false
	if data.version < 8 and model.id == "pla" and mask.get("faction") == "soviet": mask.faction = "china"
	if not GameData.COUNTRIES.has(mask.get("faction")) or model.faction not in ["both", mask.faction]: return false
	return mask.get("team") is int and mask.team >= 0 and mask.team < data.team_state.size()

static func _valid_passengers(passengers: Array, data: Dictionary, aboard_vehicle := false) -> bool:
	for passenger in passengers:
		if not passenger is Dictionary or not passenger.get("id") is String: return false
		if passenger.has("chrono_primed") and (passenger.chrono_primed != true or not _finite_number(passenger.get("chrono_slow_timer"))): return false
		if passenger.has("disguise") and not _valid_disguise(passenger.id, passenger.disguise, data): return false
		if passenger.has("passengers"):
			if aboard_vehicle or not passenger.passengers is Array or not _valid_passengers(passenger.passengers, data, true): return false
	return true

static func _valid_maneuver(plan: Variant) -> bool:
	if not plan is Dictionary: return false
	if plan.has("reverse") and plan.reverse != true: return false
	if plan.has("via") and (not plan.via is Vector2 or not plan.via.is_finite()): return false
	if plan.has("heading") and not _finite_number(plan.heading): return false
	return not plan.has("area") or (plan.area is Rect2 and plan.area.is_finite() and plan.area.has_area())

static func _valid_order(cmd: Dictionary, buildings: Array, total: int) -> bool:
	if not cmd.get("mode") is int or not _finite_number(cmd.get("speed")) or cmd.speed < 0: return false
	if cmd.has("maneuver") and not _valid_maneuver(cmd.maneuver): return false
	var value = cmd.get("value")
	match cmd.mode:
		Unit.OrderMode.MOVE, Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.ATTACK_GROUND, Unit.OrderMode.PATROL, Unit.OrderMode.GUARD:
			return value is Vector2 and value.is_finite() and not cmd.has("ref")
		Unit.OrderMode.HARVEST: return value is Vector2i and not cmd.has("ref")
		Unit.OrderMode.REPAIR_BRIDGE: return value is int and not cmd.has("ref")
		Unit.OrderMode.FOLLOW, Unit.OrderMode.SERVICE, Unit.OrderMode.RETURN_ORE, Unit.OrderMode.SEEK_SERVICE, Unit.OrderMode.CHARGE, Unit.OrderMode.BOARD, Unit.OrderMode.ATTACK_TARGET:
			if not cmd.has("ref"): return cmd.has("value") and value == null
			var index = cmd.ref
			if not _reference(index, total): return false
			if index == -1: return true
			match cmd.mode:
				Unit.OrderMode.FOLLOW, Unit.OrderMode.SERVICE: return index >= buildings.size()
				Unit.OrderMode.RETURN_ORE: return index < buildings.size() and buildings[index].id == "refinery"
				Unit.OrderMode.SEEK_SERVICE: return index < buildings.size() and buildings[index].id in EntityBase.Logistics.FACILITIES
				Unit.OrderMode.CHARGE: return index < buildings.size() and buildings[index].id == "tesla_coil"
			return true
	return false

static func valid_links(data: Dictionary, snapshot: Dictionary) -> bool:
	if not snapshot.has_all(["entities", "groups", "selected", "ai", "grid", "projectiles", "world", "events", "rng", "storms", "nukes", "regen", "speed"]): return false
	if not snapshot.projectiles is Array or not snapshot.world is Dictionary or not snapshot.events is Dictionary: return false
	var alerts = snapshot.world.get("base_alerts", {})
	if not alerts is Dictionary: return false
	for point in alerts:
		var alert = alerts[point]
		if not point is Vector2 or not point.is_finite() or not alert is Dictionary or not alert.get("direction") is Vector2 or not alert.direction.is_finite() or not _finite_number(alert.get("until")): return false
	if not snapshot.world.get("formation_locked", true) is bool: return false
	if not snapshot.world.get("fleet_locked", false) is bool: return false
	var formation = snapshot.world.get("formation", 0)
	if not formation is int or formation < 0 or formation >= BattleWorld.FORMATIONS.size(): return false
	if snapshot.has("report"):
		var report = snapshot.report
		if not report is Dictionary or not report.get("samples") is PackedVector3Array or not report.get("kills") is Dictionary: return false
		if not report.get("investment") is int or not report.get("destroyed") is int: return false
		if not report.get("timeline", PackedStringArray()) is PackedStringArray or not report.get("last_combat", Vector2i.ZERO) is Vector2i: return false
		for series in [report.samples, report.get("enemy_samples", PackedVector3Array())]:
			if not series is PackedVector3Array: return false
			for point in series:
				if not point.is_finite(): return false
		for key in report.kills:
			if not key is String or not report.kills[key] is int: return false
	if snapshot.has("streams") and (not snapshot.streams is Array or snapshot.streams.size() != 3 or not snapshot.streams.all(func(n): return n is int)): return false
	if not snapshot.storms is Array or not snapshot.nukes is Array or not snapshot.rng is int: return false
	if not snapshot.get("fallout", []) is Array: return false
	for zone in snapshot.get("fallout", []):
		if not zone is Dictionary or not zone.get("center") is Vector2 or not _finite_number(zone.get("left")): return false
		if zone.left <= 0 or zone.left > ProjectileFX.FALLOUT_SECONDS or not data.team_state.has(str(zone.get("team"))): return false
	if not _finite_number(snapshot.speed) or snapshot.speed <= 0 or not _finite_number(snapshot.regen): return false
	if not data.units is Array or not data.buildings is Array: return false
	var count: int = data.buildings.size()
	var total: int = count + data.units.size()
	if not snapshot.entities is Array or snapshot.entities.size() != total: return false
	var side := int(data.get("config", {}).get("map_size", BattleMap.W))
	if not snapshot.grid is PackedInt32Array or snapshot.grid.size() != side * side: return false
	var max_tile: int = GameData.TileType.size() - 1
	for tile_val in snapshot.grid:
		if tile_val < 0 or tile_val > max_tile: return false
	var cleared = snapshot.get("cleared_plants", [])
	var broken = snapshot.get("broken_props", 0)
	if not broken is int or broken < 0 or broken >= (1 << 48): return false
	if not cleared is Array or cleared.size() > side * side: return false
	for cell in cleared:
		if not cell is Vector2i or not Rect2i(0, 0, side, side).has_point(cell): return false
		if snapshot.grid[cell.y * side + cell.x] not in [GameData.TileType.DIRT, GameData.TileType.MARSH]: return false
	if not snapshot.ai is Array or snapshot.ai.size() != data.team_state.size() - 1: return false
	for i in snapshot.ai.size():
		var ai = snapshot.ai[i]
		if not ai is Dictionary or not _finite_number(ai.get("_crossing_retry", 0.0)): return false
		if not ai.get("failed_waves", 0) is int or ai.get("failed_waves", 0) < 0: return false
		if not ai.get("denied_bridge", -1) is int or not _finite_number(ai.get("denial_until", 0.0)): return false
		var wave = ai.get("_offensive", {})
		if not wave is Dictionary: return false
		if not wave.is_empty() and (not wave.get("point") is Vector2 or not wave.point.is_finite() or not _finite_number(wave.get("start")) or not wave.get("size_sent") is int): return false
		var assault = ai.get("_assault", {})
		if not assault is Dictionary: return false
		if not assault.is_empty() and (not assault.get("point") is Vector2 or not assault.point.is_finite() or not _finite_number(assault.get("start")) or assault.get("stage") not in [0, 1, 2]): return false
		var sightings = ai.get("_sightings", {})
		if not sightings is Dictionary: return false
		for report in sightings.values():
			if not report is Dictionary or not report.get("count") is int or not _finite_number(report.get("until")): return false
			if not report.get("sample", 0) is int or not report.get("recurring", 0) is int or not _finite_number(report.get("next_sample", 0.0)): return false
		var route = ai.get("_crossing", {})
		if not route is Dictionary: return false
		if route.is_empty(): continue
		if not route.has_all(["enemy", "pickup", "landing", "goal", "deadline", "outbound"]): return false
		if not route.outbound is bool or not route.get("blocked", false) is bool or not route.get("returning", false) is bool: return false
		if not _finite_number(route.deadline): return false
		if not route.enemy is int or route.enemy < 0 or route.enemy >= data.team_state.size() or route.enemy == i + 1: return false
		for key in ["pickup", "landing", "goal"]:
			if not route[key] is Vector2 or not Rect2(Vector2.ZERO, Vector2.ONE * side * BattleMap.TS).has_point(route[key]): return false
	var slots := {}
	var controllers := {}
	for i in total:
		var state = snapshot.entities[i]
		if not state is Dictionary or not state.get("passengers") is Array or not _reference(state.get("last"), total): return false
		if not _valid_passengers(state.passengers, data): return false
		if state.has("demolition"):
			var charge = state.demolition
			if not charge is Dictionary or not _reference(charge.get("attacker"), total, count): return false
			if not charge.get("team") is int or charge.team < 0 or charge.team >= data.team_state.size(): return false
			if not _finite_number(charge.get("damage")) or charge.damage <= 0.0: return false
			if not _finite_number(charge.get("left")) or charge.left <= 0.0 or charge.left > GameData.UNITS.demolition.weapon.fuse: return false
		if state.has("controller") != state.has("original_team"): return false
		if state.has("controller"):
			var index = state.controller
			if i < count or not _reference(index, total, count) or index == -1 or index == i or controllers.has(index): return false
			if not state.original_team is int or state.original_team < 0 or state.original_team >= data.team_state.size(): return false
			var owner: Dictionary = data.units[index - count]
			var subject: Dictionary = data.units[i - count]
			if owner.team != subject.team or owner.team == state.original_team or not GameData.can_control(GameData.UNITS.get(subject.id, {})): return false
			if owner.id == "ifv":
				var host = snapshot.entities[index]
				if not host is Dictionary or not host.get("passengers") is Array or host.passengers.size() != 1: return false
				if not host.passengers[0] is Dictionary or host.passengers[0].get("id") != "psion": return false
			elif owner.id != "psion": return false
			controllers[index] = true
		if i < count:
			if not _reference(state.get("reinforce_group", -1), 10): return false
			if data.buildings[i].id == "airstrip" and (not _finite_number(state.get("drop_left")) or state.drop_left < 0 or state.drop_left > GameData.SUPPORT_COOLDOWN): return false
			continue
		var unit: Dictionary = data.units[i - count]
		if unit.id == "carrier":
			var rank = unit.get("vet_rank", 0)
			if not _finite_number(rank) or rank != int(rank) or rank < 0 or rank > 2: return false
		if state.has("chrono_primed") and (state.chrono_primed != true or not _finite_number(state.get("chrono_slow_timer")) or state.chrono_slow_timer <= 0.0): return false
		if state.has("disguise") and not _valid_disguise(unit.id, state.disguise, data): return false
		if state.has("chrono_lock") and (not _finite_number(state.chrono_lock) or state.chrono_lock < 0 or state.chrono_lock > GameData.UNITS.chrono_legion.weapon.cooldown): return false
		for field in ["sonar_mark", "grip_left", "grip_damage"]:
			if state.has(field) and (GameData.UNITS.get(unit.id, {}).get("producer") != "dock" or not _finite_number(state[field]) or state[field] < 0): return false
		if state.has("grip_left") != state.has("gripped_by"): return false
		if state.has("gripped_by"):
			var squid = state.gripped_by
			if not _reference(squid, total, count) or squid == -1 or squid == i or data.units[squid - count].id != "squid": return false
		if state.get("is_air", false) and unit.id in GameData.PARATROOPERS:
			if not _finite_number(state.get("air_altitude")) or state.air_altitude <= 0 or state.air_altitude > Unit.DROP_HEIGHT: return false
		if not _finite_number(state.get("offensive_start", -1.0)): return false
		if state.has("stance") and (not state.stance is int or state.stance not in Unit.Stance.values()): return false
		if state.has("maneuver") and not _valid_maneuver(state.maneuver): return false
		if state.has("priority") and (not state.priority is int or state.priority < 0 or state.priority >= Unit.PRIORITIES.size()): return false
		if state.has("focus_armor") and not state.focus_armor is String: return false
		if state.has("_prone") and not _finite_number(state._prone): return false
		var mode = unit.get("order_mode", Unit.OrderMode.IDLE)
		if state.has("service_since") and (mode != Unit.OrderMode.SEEK_SERVICE or not _finite_number(state.service_since) or state.service_since < 0): return false
		if not _finite_number(mode) or mode < Unit.OrderMode.IDLE or mode > Unit.OrderMode.SEEK_SERVICE or mode != int(mode): return false
		if not state.get("path") is PackedVector2Array or not state.get("path_idx") is int: return false
		if state.path_idx < 0 or (not state.path.is_empty() and state.path_idx > state.path.size()): return false
		for point: Vector2 in state.path:
			if not point.is_finite(): return false
		if not _reference(state.get("target"), total) or not _reference(state.get("leader"), total, count) or state.leader == i: return false
		if state.target != -1:
			if mode == Unit.OrderMode.SERVICE and state.target < count: return false
			if mode in [Unit.OrderMode.CHARGE, Unit.OrderMode.SEEK_SERVICE, Unit.OrderMode.CAPTURE_OR_REPAIR] and state.target >= count: return false
		if not _reference(state.get("refinery"), count) or (state.refinery != -1 and data.buildings[state.refinery].id != "refinery"): return false
		if state.has("boarding_since") and (not _finite_number(state.boarding_since) or state.boarding_since < 0.0): return false
		if state.has("unload_since") and (not _finite_number(state.unload_since) or state.unload_since < -1.0): return false
		if state.has("airfield"):
			if unit.id not in GameData.FIGHTERS or not _reference(state.airfield, count): return false
			if not _finite_number(state.get("fuel")) or state.fuel < 0 or state.fuel > Unit.MAX_FUEL: return false
			if not state.get("landed") is bool or not state.get("is_air") is bool or not state.get("returning") is bool: return false
			if state.landed == state.is_air or (state.landed and state.returning): return false
			if state.airfield != -1:
				var airfield: Dictionary = data.buildings[state.airfield]
				if airfield.id != GameData.UNITS[unit.id].producer or airfield.team != unit.team or not state.get("air_slot") is int: return false
				if state.air_slot < 0 or state.air_slot >= GameData.AIR_SLOTS: return false
				var slot := Vector2i(state.airfield, state.air_slot)
				if slots.has(slot): return false
				slots[slot] = true
		if not state.get("orders") is Array: return false
		for cmd in state.orders:
			if not cmd is Dictionary or not _valid_order(cmd, data.buildings, total): return false
	if not snapshot.groups is Dictionary or not snapshot.selected is Array: return false
	for key in snapshot.groups:
		if not key is int or key < 0 or key > 9: return false
	for members in snapshot.groups.values() + [snapshot.selected]:
		if not members is Array: return false
		for index in members:
			if not index is int or index < 0 or index >= total: return false
	var carriers := {}
	for shot in snapshot.projectiles:
		if not shot is Dictionary or not _reference(shot.get("target"), total) or not _reference(shot.get("attacker"), total): return false
		if shot.has("interceptor"):
			var missile = shot.interceptor
			if shot.get("type") not in ["air_strike", "air_return", "salvo", "v3_missile"]: return false
			if not missile is Dictionary or not missile.get("pos") is Vector2 or not missile.pos.is_finite(): return false
			if not _finite_number(missile.get("speed")) or missile.speed <= 0 or not _finite_number(missile.get("damage")) or missile.damage <= 0: return false
			if not _finite_number(missile.get("trail_timer")): return false
		if shot.get("type") in ["air_strike", "air_return"]:
			if shot.attacker < count: return false
			var carrier: Dictionary = data.units[shot.attacker - count]
			if carrier.id not in ["carrier", "hainan", "cutter"] or carrier.team != shot.get("team"): return false
			if not GameData.COUNTRIES.has(carrier.get("faction")): return false
			var vessel := GameData.faction_item(GameData.UNITS[carrier.id], carrier.faction, "")
			if carrier.id == "cutter" and (not vessel.has("depth_charge") or shot.get("force_fire")): return false
			var limit := GameData.sortie_size(vessel, int(carrier.get("vet_rank", 0)))
			# A pre-promotion Fujian can still have its old four-plane sortie in flight.
			if carrier.id == "carrier" and carrier.faction == "china": limit = maxi(limit, 4)
			if carriers.get(shot.attacker, 0) >= limit: return false
			if shot.type == "air_return" and shot.target != shot.attacker: return false
			if shot.has("patrol_time"):
				if carrier.id != "cutter" or shot.type != "air_strike" or shot.target != shot.attacker: return false
				if not _finite_number(shot.patrol_time) or shot.patrol_time <= 0: return false
			var hp = shot.get("plane_hp", GameData.UNITS.carrier.plane_hp)
			if not _finite_number(hp) or hp <= 0 or hp > GameData.UNITS.carrier.plane_hp: return false
			if not shot.get("pos") is Vector2 or not shot.pos.is_finite() or not shot.get("end") is Vector2 or not shot.end.is_finite(): return false
			if not _finite_number(shot.get("damage")) or shot.damage <= 0 or not shot.get("force_fire") is bool: return false
			carriers[shot.attacker] = carriers.get(shot.attacker, 0) + 1
	return true
