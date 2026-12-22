extends RefCounted
## Stateless harvester state machine: ore collection, refinery routing, unloading queues, and status labels.

static func order_harvest_cell(u: Unit, cell: Vector2i) -> void:
	if not u.can_harvest or u.world_ref == null:
		return
	u.target_ore_cell = cell
	u.target_entity = null
	u.order_mode = Unit.OrderMode.HARVEST
	u._request_path(u.world_ref.battle_map.cell_to_world(cell))

static func order_return_refinery(u: Unit, ref: Building = null) -> void:
	if not u.can_harvest or u.world_ref == null: return
	u.order_mode = Unit.OrderMode.RETURN_ORE
	u.target_entity = null
	u._unload_tick = 0.0
	u.unload_since = -1.0
	var teleport := u.faction == "allied" and u.cargo > 0
	var dock := Vector2.INF
	if is_instance_valid(ref) and ref.is_alive and not ref.is_queued_for_deletion() and ref.team == u.team and ref.entity_id == "refinery":
		dock = u.world_ref.battle_map.approach_point(u.position, ref.position, ref.radius + 32.0, teleport)
	if dock == Vector2.INF:
		u.target_refinery = null
		ref = u.world_ref.find_nearest_refinery(u.team, u.position, teleport, u.move_speed * u.get_speed_mult())
		if ref != null: dock = u.world_ref.battle_map.approach_point(u.position, ref.position, ref.radius + 32.0, teleport)
	u.target_refinery = ref
	u.path.clear()
	u.path_idx = 0
	u._repath_timer = u._repath_interval
	if ref != null and not teleport and dock != u.position: u._request_path(dock)

static func waiting_for_ore_route(u: Unit) -> bool:
	if u.order_mode == Unit.OrderMode.RETURN_ORE: return not is_instance_valid(u.target_refinery)
	return u.order_mode == Unit.OrderMode.HARVEST and u.target_ore_cell.x < 0 and not u.world_ref.battle_map.ore_amounts.has(u.world_ref.battle_map.world_to_cell(u.position))

static func harvest_status(u: Unit) -> String:
	if waiting_for_ore_route(u): return u.tr("HARVEST_NO_REFINERY") if u.order_mode == Unit.OrderMode.RETURN_ORE else u.tr("HARVEST_NO_ORE")
	if u.order_mode == Unit.OrderMode.RETURN_ORE:
		if u.unload_since >= 0.0:
			var ahead := u.target_refinery.unload_queue().find(u)
			if ahead >= 0: return u.tr("HARVEST_UNLOADING") if ahead == 0 else u.tr("HARVEST_QUEUE") % ahead
		return u.tr("HARVEST_RETURNING")
	if u.order_mode != Unit.OrderMode.HARVEST: return u.tr("HARVEST_PAUSED")
	if u.world_ref.battle_map.ore_amounts.has(u.world_ref.battle_map.world_to_cell(u.position)): return u.tr("HARVEST_MINING")
	return u.tr("HARVEST_TRAVEL")

static func process_harvester(u: Unit, delta: float) -> bool:
	var bmap: BattleMap = u.world_ref.battle_map
	if u.has_turret and u.stance != Unit.Stance.SILENT:
		var w := u.get_active_weapon()
		var reach := u.field_range(w.range)
		if u._scan_timer <= 0.0:
			u._scan_timer = u._scan_interval
			u.target_entity = u.world_ref.find_best_target(u.position, reach, u.team, true, w)
		if is_instance_valid(u.target_entity) and u.can_target(u.target_entity) and not u.world_ref.allied(u.team, u.target_entity.team):
			if u.position.distance_to(u.target_entity.position) <= reach + (u.target_entity.radius if u.target_entity.is_building() else 0.0):
				u._aim_and_fire(u.target_entity, w, delta)
	if u.order_mode == Unit.OrderMode.IDLE:
		u.order_mode = Unit.OrderMode.HARVEST

	if u.order_mode == Unit.OrderMode.RETURN_ORE:
		if not is_instance_valid(u.target_refinery) and u._repath_timer > 0.0: return false
		if not is_instance_valid(u.target_refinery) or not u.target_refinery.is_alive or u.target_refinery.team != u.team or u.target_refinery.is_queued_for_deletion():
			order_return_refinery(u)
			if u.target_refinery == null: return false
		var dock_pos := u.target_refinery.position
		var reach := u.target_refinery.radius + 32.0
		if u.position.distance_to(dock_pos) > reach:
			u.unload_since = -1.0
			u._unload_tick = 0.0
			if u.faction == "allied" and u.cargo > 0:
				var landing := bmap.approach_point(u.position, dock_pos, reach, true)
				if landing == Vector2.INF:
					order_return_refinery(u)
					return false
				u._fx.phase_shift(u, u.position, landing)
				u.position = landing
			else:
				if u.path.is_empty() or u._path_goal == dock_pos or not bmap.can_walk_between(bmap.world_to_cell(u.position), bmap.world_to_cell(u._path_goal)):
					order_return_refinery(u, u.target_refinery)
					if u.target_refinery == null: return false
				return u._approach_goal(delta)
		if u.cargo > 0:
			if u.unload_since < 0.0: u.unload_since = u.world_ref.elapsed_time
			if u.target_refinery.unload_queue().find(u) != 0: return false
			if u.visible and u._unload_tick == 0.0:
				u.target_refinery.machinery._unloading = Unit.UNLOAD_SECONDS
				u._fx.transfer_ore(u.position + Vector2.UP * 12, dock_pos + Vector2.UP * 21)
		u._unload_tick += delta
		if u._unload_tick >= Unit.UNLOAD_SECONDS - 0.000001:
			u._unload_tick = 0.0
			u.unload_since = -1.0
			u.target_refinery = null
			if u.cargo > 0:
				var earned: int = u.world_ref.deliver_ore(u.team, u.cargo)
				if u.team == GameData.Team.PLAYER or u.world_ref.fog_of_war.is_world_visible(u.global_position):
					u.world_ref.fx.spawn_popup(u.global_position + Vector2(0, -18), "+$" + str(earned), Color(0.98, 0.85, 0.22))
					if u.team == GameData.Team.PLAYER:
						AudioSynth.play("ore_dump", -3.0)
				u.cargo = 0
				u.queue_redraw()
			u.order_mode = Unit.OrderMode.HARVEST if u.orders.is_empty() else Unit.OrderMode.IDLE
			u.target_ore_cell = Vector2i(-1, -1)
			u._repath_timer = 0.0
		return false

	# HARVEST mode
	if u.cargo >= u.harvest_capacity:
		order_return_refinery(u)
		return false

	var cur_cell: Vector2i = bmap.world_to_cell(u.global_position)
	if cur_cell == u.target_ore_cell and bmap.ore_amounts.has(cur_cell):
		u.target_ore_cell = cur_cell
		collect_ore(u, cur_cell, delta)
		return false

	if u.target_ore_cell.x < 0 and u._repath_timer > 0.0 and u.path.is_empty(): return false
	if not bmap.ore_amounts.has(u.target_ore_cell) or not bmap.can_walk_between(cur_cell, u.target_ore_cell):
		var claims := {}
		for truck in u.world_ref._team_units_ref(u.team):
			if truck == u or not truck.can_harvest or truck.order_mode != Unit.OrderMode.HARVEST: continue
			var cell: Vector2i = truck.target_ore_cell
			if cell.x >= 0: claims[cell] = claims.get(cell, 0) + 1
		var danger := u.unsafe_ore if u.avoid_until > u.world_ref.elapsed_time else Vector2i(-1, -1)
		u.target_ore_cell = bmap.find_nearest_ore_cell(u.global_position, ceili(bmap.side * sqrt(2.0)), true, claims, danger)
		if u.target_ore_cell == Vector2i(-1, -1):
			u.path.clear()
			u._repath_timer = u._repath_interval
			if u.cargo > 0:
				order_return_refinery(u)
			return false
		u._request_path(bmap.cell_to_world(u.target_ore_cell))

	var ore_world: Vector2 = bmap.cell_to_world(u.target_ore_cell)
	if u.global_position.distance_to(ore_world) <= 22.0:
		collect_ore(u, u.target_ore_cell, delta)
		return false
	return u._follow_route(ore_world, delta)

static func collect_ore(u: Unit, cell: Vector2i, delta: float) -> void:
	var interval: float = u.def_data.harvest_interval
	u._harvest_tick += delta
	while u._harvest_tick >= interval - 0.000001:
		u._harvest_tick = maxf(0.0, u._harvest_tick - interval)
		var gained: int = u.world_ref.battle_map.harvest_cell(cell)
		if gained == 0: break
		if u.visible:
			u._scoop_left = 0.32
			u._fx.transfer_ore(u._map.cell_to_world(cell), u.position + Vector2.UP * 13, gained == GameData.GEM_UNIT_VALUE)
		u.cargo = mini(u.harvest_capacity, u.cargo + gained)
		u.queue_redraw()
		if u.cargo >= u.harvest_capacity:
			order_return_refinery(u)
			break
