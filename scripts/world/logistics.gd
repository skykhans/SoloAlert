extends RefCounted

static func accepts(host: EntityBase, unit: Unit) -> bool:
	if host.entity_id == "outpost":
		return host.team in [unit.team, GameData.Team.NEUTRAL] and unit.entity_id in ["gi", "conscript"] and host.passengers.size() < host.capacity
	if host.team != unit.team or host == unit or unit.def_data.get("is_air", false) or unit.entity_id == "cutter": return false
	if host.passengers.size() >= host.capacity or unit.capacity > 0 or unit.parasite_team >= 0: return false
	return unit.is_infantry or (host.entity_id == "ferry" and unit.entity_id != "mcv")

static func board(unit: Unit, host: EntityBase) -> bool:
	if not accepts(host, unit): return false
	if host.team == GameData.Team.NEUTRAL:
		unit.world_ref.capture_building(host, unit.team)
	if host.entity_id == "ifv": host.order_stop()
	host.passengers.append({"id":unit.entity_id, "faction":unit.faction, "hp":unit.hp, "max_hp":unit.max_hp, "xp":unit.xp, "rank":unit.vet_rank, "cargo":unit.cargo})
	unit.is_alive = false
	unit.world_ref._remove_entity(unit)
	host.queue_redraw()
	return true

static func unload(host: EntityBase) -> void:
	var world: BattleWorld = host.world_ref
	var map := world.battle_map
	var center := map.world_to_cell(host.global_position)
	for r in range(1, 4):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if host.passengers.is_empty(): return
				var cell := center + Vector2i(x, y)
				if maxi(absi(x), absi(y)) != r or not map.is_walkable_tile(cell): continue
				var pos := map.cell_to_world(cell)
				if world.units.any(func(u): return u.position.distance_to(pos) < 24): continue
				var record: Dictionary = host.passengers.pop_front()
				var unit := world.spawn_unit(host.team, record.id, pos, record.get("faction", ""))
				unit.max_hp = record.max_hp
				unit.hp = record.hp
				unit.vet_rank = record.rank
				unit.xp = record.xp
				unit.cargo = record.cargo
	if not host.passengers.is_empty() and host.team == 0:
		world.status_message.emit("请靠岸或清空周围空地再卸载", Color.ORANGE)

static func service(source: EntityBase, delta: float) -> void:
	if source.team == GameData.Team.NEUTRAL: return
	var id := source.entity_id
	if id not in ["hospital", "service", "depot"] and not (source is Unit and source.is_repair_vehicle()): return
	var medical := id == "hospital"
	var radius := 180.0 if source.is_building() else 100.0
	for u: Unit in source.world_ref.nearby_units(source.position, radius):
		if u == source or u.team != source.team or u.def_data.get("is_air", false) or u.is_infantry != medical: continue
		if u.hp >= u.max_hp and (medical or u.parasite_team < 0): continue
		if source.position.distance_to(u.position) <= radius:
			if not medical and u.parasite_team >= 0:
				u.purge_parasite()
			if u.hp < u.max_hp:
				u.heal((32.0 if source.is_building() else 18.0) * delta)
			if not source.is_building(): break
