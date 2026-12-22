class_name UnitMovement
extends RefCounted
## Path-following, narrow-lane queuing, steering, chrono blink, and infantry crushing helpers for Unit.

const Logistics := preload("res://scripts/world/entities/logistics.gd")

const _BACK_OFFSETS := [PI / 4.0, -PI / 4.0, PI / 2.0, -PI / 2.0]

static func request_path(u: Unit, dest: Vector2) -> void:
	u._steer_left = 0.0
	u._path_goal = dest
	u._repath_timer = u._repath_interval
	u.path_idx = 0
	if u.uses_water_paths():
		u.path = u._map.water_route(u.position, dest, u.amphibious())
	elif u._is_air_def:
		u.path = PackedVector2Array([dest])
		return
	elif dest == u.target_pos and u.maneuver.has("via"):
		var via: Vector2 = u.maneuver.via
		var cell := u._map.world_to_cell(via)
		if u.position.distance_to(via) < BattleMap.TS or not u._map.can_walk_between(u._map.world_to_cell(u.position), cell) or not u._map.can_walk_between(cell, u._map.world_to_cell(dest)):
			u.maneuver.erase("via")
			u.path = u._map.find_path(u.position, dest)
		else:
			u.path = u._map.find_path(u.position, via)
			u.path.append_array(u._map.find_path(via, dest).slice(1))
	else:
		u.path = u._map.find_path(u.position, dest)
	if u.path.is_empty(): return
	# A fresh order should not pull a moving unit back to the center of its cell.
	if u.path.size() > 1 and u._map.world_to_cell(u.position) == u._map.world_to_cell(u.path[0]):
		u.path_idx = 1
	if dest == u.target_pos and u.order_mode in [Unit.OrderMode.MOVE, Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.PATROL, Unit.OrderMode.GUARD] \
			and u._map.world_to_cell(u.path[-1]) == u._map.world_to_cell(dest):
		u.path[-1] = dest
		if not u.maneuver.has("via") and not u.uses_water_paths() and u.path_idx < u.path.size() - 1 and u._map.can_straighten_path(u.position, u.path):
			u.path_idx = u.path.size() - 1

# A blocked route waits for a retry. A completed one keeps its final waypoint.
static func follow_route(u: Unit, dest: Vector2, delta: float, moving_target := false) -> bool:
	if (u._path_goal != dest and not moving_target) or (u._repath_timer <= 0.0 and (u._path_goal != dest or u.path.is_empty())):
		request_path(u, dest)
	return step_along_path(u, delta)

static func back_away(u: Unit, point: Vector2, delta: float) -> bool:
	var away := point.direction_to(u.position)
	if away == Vector2.ZERO: away = Vector2.RIGHT
	if move_direct(u, away, delta): return true
	# A shore or wall can block the shortest way out of the minimum range.
	for offset in _BACK_OFFSETS:
		if move_direct(u, away.rotated(offset), delta): return true
	return false

static func advance_route(u: Unit, delta: float) -> bool:
	var mode := u.order_mode
	if mode == Unit.OrderMode.MOVE or mode == Unit.OrderMode.ATTACK_MOVE or mode == Unit.OrderMode.PATROL:
		var moved := follow_route(u, u.target_pos, delta)
		if u.path_idx > 0 and u.path_idx == u.path.size():
			if u.order_mode == Unit.OrderMode.PATROL and u.orders.is_empty():
				var prev := u.target_pos
				u.target_pos = u.patrol_end
				u.patrol_end = prev
				request_path(u, u.target_pos)
			elif u.maneuver.has("heading") and absf(angle_difference(u._hull_angle, u.maneuver.heading)) > 0.01:
				u._hull_angle = rotate_toward(u._hull_angle, u.maneuver.heading, delta * 6.5 / u.drive_weight)
			else:
				u.order_mode = Unit.OrderMode.IDLE
		if u.has_turret and u.target_entity == null:
			u._turret_angle = rotate_toward(u._turret_angle, u._hull_angle, delta * 5.0)
		return moved

	if mode == Unit.OrderMode.GUARD and u.position.distance_squared_to(u.target_pos) > 144.0:
		return follow_route(u, u.target_pos, delta)

	return false

static func step_along_path(u: Unit, delta: float) -> bool:
	if u.deployed:
		return false
	var route := u.path
	var idx := u.path_idx
	var psz := route.size()
	if psz == 0 or idx >= psz:
		return false
	var pos := u.position
	while idx < psz:
		var final_move := idx == psz - 1 and u.order_mode == Unit.OrderMode.MOVE and route[idx] == u.target_pos
		if pos.distance_squared_to(route[idx]) >= (4.0 if final_move else 100.0): break
		idx += 1
		u.path_idx = idx
	if idx >= psz: return false
	# After leaving a bottleneck, fan directly back out to the assigned slot.
	if u.maneuver.has("via") and pos.distance_squared_to(u.maneuver.via) <= BattleMap.TS ** 2:
		u.maneuver.erase("via")
	if u.pace > 0.0 and not u.maneuver.has("via") and idx < psz - 1 and u._repath_timer <= 0 and route[-1] == u.target_pos and not u.is_air and not u.uses_water_paths():
		u._repath_timer = u._repath_interval
		if u._map.can_straighten_path(pos, route, idx):
			idx = psz - 1
			u.path_idx = idx
	var waypoint := route[idx]
	var offset_to_next := waypoint - pos
	var rem := offset_to_next.length()
	var forward := offset_to_next.normalized()
	var ground_route := not u.is_air and not u.uses_water_paths()
	# A waypoint's tile and corridor only change on a turn or a navigation edit.
	if u._lane_waypoint != waypoint or u._lane_version != u._map._nav_version:
		if not passable(u, waypoint):
			u.path.clear()
			u._repath_timer = 0.25
			return false
		u._lane_waypoint = waypoint
		u._lane_version = u._map._nav_version
		u._narrow = false
		if ground_route:
			var side := forward.orthogonal() * BattleMap.TS
			u._narrow = not u._map.is_walkable_tile(u._map.world_to_cell(waypoint + side)) and not u._map.is_walkable_tile(u._map.world_to_cell(waypoint - side))
	if u._narrow:
		var scan_r := u.radius + u._spatial.max_unit_radius + 10.0
		var x0 := maxi(0, floori((pos.x - scan_r) * SpatialIndex.INV_BUCKET))
		var y0 := maxi(0, floori((pos.y - scan_r) * SpatialIndex.INV_BUCKET))
		var x1 := mini(SpatialIndex.GRID_W - 1, floori((pos.x + scan_r) * SpatialIndex.INV_BUCKET))
		var y1 := mini(SpatialIndex.GRID_H - 1, floori((pos.y + scan_r) * SpatialIndex.INV_BUCKET))
		var grid := u._spatial.grid
		var my_bit := SpatialIndex._side_bit(u._side)
		for y in range(y0, y1 + 1):
			var row := y * SpatialIndex.GRID_W
			for x in range(x0, x1 + 1):
				var gi := row + x
				if (u._spatial.side_mask[gi] & my_bit) == 0: continue
				for front: Unit in grid[gi]:
					if front == u or not front.is_alive or front.is_air or front.path_idx >= front.path.size() or front._side != u._side: continue
					var offset := front.position - pos
					var max_d := u.radius + front.radius + 10.0
					if offset.dot(forward) <= 0.0 or offset.length_squared() > max_d * max_d: continue
					# Adjacent lanes and units already beyond the turn must not stop this column.
					if absf(offset.cross(forward)) >= u.radius + front.radius or offset.dot(forward) > rem + front.radius: continue
					if forward.dot(front.position.direction_to(front.path[front.path_idx])) > 0.5:
						return false
	if not move_direct(u, forward, delta, rem, ground_route):
		# The route changed under this unit (bridge, new building).
		u.path.clear()
		u._repath_timer = 0.25
		return false
	return u.position != pos

static func passable(u: Unit, point: Vector2) -> bool:
	if u.is_air: return true
	var gx: int = floori(point.x * BattleMap.INV_TS)
	var gy: int = floori(point.y * BattleMap.INV_TS)
	if u.uses_water_paths(): return u._map.water_passable(Vector2i(gx, gy), u.amphibious())
	return u._map.is_walkable_xy(gx, gy)

static func yield_lane(u: Unit, forward: Vector2, offset: Vector2) -> void:
	if u.selected or u.deployed or u.can_harvest or u._is_naval or u._is_air_def or u._exit_time > 0.0: return
	if u.target_entity != null or not u.orders.is_empty() or u.world_ref.elapsed_time < u.yield_until: return
	if offset.dot(forward) <= 0.0: return
	var side := forward.orthogonal()
	if offset.dot(side) < 0: side = -side
	u.yield_until = u.world_ref.elapsed_time + 1.6
	for direction: Vector2 in [side, -side]:
		var cell := u._map.world_to_cell(u.position + direction * 34.0)
		if not Logistics.has_space(u.world_ref, cell, u.radius): continue
		var point := u._map.cell_to_world(cell)
		if not u._map.can_straighten_path(u.position, PackedVector2Array([point])): continue
		u.order_move(point)
		return

static func move_direct(u: Unit, dir: Vector2, delta: float, remaining := INF, ground_route := false) -> bool:
	# Integrate every tick, resampling neighbors after at most 8 px or 100 ms.
	u._steer_left -= delta
	if u._steer_left <= 0.0 or u.position.distance_squared_to(u._steer_origin) >= 64.0:
		u._steer_origin = u.position
		u._steer_force = u._spatial.compute_separation_force(u, dir if ground_route else Vector2.ZERO)
		u._steer_left = 0.10 if u._steer_force.is_zero_approx() else 0.07
	var sep := u._steer_force
	if sep.dot(dir) < 0.0 and is_zero_approx(sep.cross(dir)):
		sep = dir.orthogonal() * sep.length()
	var move_dir := dir if sep == Vector2.ZERO else (dir + sep.limit_length() * 0.65).normalized()
	if move_dir == Vector2.ZERO:
		return false
	if u.can_chrono_blink and u._blink_cd <= 0.0 and (u.order_mode == Unit.OrderMode.MOVE or u.order_mode == Unit.OrderMode.ATTACK_MOVE):
		var rem_dist: float = u.position.distance_to(u.target_pos)
		if rem_dist > 175.0:
			var jump_dir: Vector2 = (u.target_pos - u.position).normalized()
			var jump_pt: Vector2 = u.position + jump_dir * minf(rem_dist, 210.0)
			var land_cell: Vector2i = u._map.find_nearest_walkable(u._map.world_to_cell(jump_pt), 4)
			if Logistics.has_space(u.world_ref, land_cell):
				var old_p := u.position
				u.position = u._map.cell_to_world(land_cell)
				u._blink_cd = 2.8
				u._fx.phase_shift(u, old_p, u.position)
				u._fx.spawn_beam(old_p, u.position, Color(0.45, 0.94, 1.0), 3.0)
				request_path(u, u.target_pos)
				return true

	var spd_mult: float = u._vet_speed_mult * (0.45 if u.grip_left > 0.0 else (0.78 if u.parasite_team >= 0 else 1.0))
	var cur_speed: float = u.move_speed * spd_mult * (0.45 if u.chrono_slow_timer > 0.0 else 1.0)
	if u.pace > 0.0:
		cur_speed = minf(cur_speed, u.pace)
	if u.swimming():
		cur_speed *= 0.7
	elif not u.is_air and not u._is_naval:
		cur_speed *= BattleMap.SPEED[u.terrain_tile()]
		if u._wheels and u.world_ref.weather.kind == u.world_ref.weather.SNOW: cur_speed *= 0.72
	if ground_route:
		# Ease into the next leg, without braking at each grid point.
		if u.path_idx + 1 < u.path.size() and remaining < 24.0:
			var outgoing := u.path[u.path_idx].direction_to(u.path[u.path_idx + 1])
			move_dir = move_dir.lerp(outgoing, 0.45 * smoothstep(24.0, 10.0, remaining)).normalized()
		var turn_rate := 18.0 if u.is_infantry else 6.5 / u.drive_weight
		var drive := -1.0 if u.maneuver.has("reverse") else 1.0
		u._hull_angle = rotate_toward(u._hull_angle, (move_dir * drive).angle(), delta * turn_rate)
		var facing := Vector2.from_angle(u._hull_angle) * drive
		var alignment := facing.dot(move_dir)
		# Pivot before driving away from a reversed order. The path is still valid.
		if alignment <= 0.0: return true
		move_dir = facing
		var acceleration := u.move_speed / (0.09 if u.is_infantry else 0.22 * u.drive_weight)
		cur_speed = minf(cur_speed * alignment, u._ground_speed + acceleration * delta)
		if u.path_idx == u.path.size() - 1 and u.orders.is_empty():
			cur_speed = minf(cur_speed, remaining * (13.0 if u.is_infantry else 7.5))
	var step := minf(cur_speed * delta, remaining)
	var cur_pos := u.position
	var next_pos := cur_pos + move_dir * step
	if not u.is_air and not passable(u, next_pos):
		move_dir = dir
		next_pos = cur_pos + dir * step
		if not passable(u, next_pos): return false
	next_pos = next_pos.clampf(12.0, u._world_limit)
	if next_pos == cur_pos: return false
	u.position = next_pos
	if u.selected and u.team == GameData.Team.PLAYER:
		u.world_ref.camera.track_movement(cur_pos, next_pos)
	if not u.is_air and not u._is_naval:
		u._ground_speed = cur_pos.distance_to(next_pos) / delta
	if not ground_route:
		u._hull_angle = rotate_toward(u._hull_angle, move_dir.angle(), delta * 9.0)
	return true

static func check_crush_infantry(u: Unit) -> void:
	var upos := u.position
	var search_r := u.radius + u._spatial.max_unit_radius * 0.5
	var x0 := maxi(0, floori((upos.x - search_r) * SpatialIndex.INV_BUCKET))
	var y0 := maxi(0, floori((upos.y - search_r) * SpatialIndex.INV_BUCKET))
	var x1 := mini(SpatialIndex.GRID_W - 1, floori((upos.x + search_r) * SpatialIndex.INV_BUCKET))
	var y1 := mini(SpatialIndex.GRID_H - 1, floori((upos.y + search_r) * SpatialIndex.INV_BUCKET))
	var enemy_mask := ~SpatialIndex._side_bit(u._side)
	var grid := u._spatial.grid
	var first: Unit = null
	var extra = null
	for y in range(y0, y1 + 1):
		var row := y * SpatialIndex.GRID_W
		for x in range(x0, x1 + 1):
			var gi := row + x
			if (u._spatial.side_mask[gi] & enemy_mask) == 0: continue
			for victim: Unit in grid[gi]:
				if victim == u or not victim.is_alive or victim.is_air or victim._side == u._side or not victim.crushable:
					continue
				var cr := u.radius + victim.radius * 0.5
				if upos.distance_squared_to(victim.position) <= cr * cr:
					if first == null:
						first = victim
					else:
						if extra == null:
							extra = []
						extra.append(victim)
	if first != null:
		u._fx.spawn_popup(first.position, TranslationServer.translate("UNIT_CRUSH"), Color(1.0, 0.45, 0.25))
		first.take_damage(9999.0, "cannon", u.team, u)
	if extra != null:
		for victim: Unit in extra:
			if not is_instance_valid(victim) or not victim.is_alive: continue
			u._fx.spawn_popup(victim.position, TranslationServer.translate("UNIT_CRUSH"), Color(1.0, 0.45, 0.25))
			victim.take_damage(9999.0, "cannon", u.team, u)
