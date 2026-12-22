extends RefCounted
## Stateless squad formation slot computation and ground spacing helpers.

static func _formation_space(world, cell: Vector2i, radius: float, reserved: Dictionary) -> bool:
	var reach := ceili((radius + world.spatial.max_unit_radius) * BattleMap.INV_TS) - 1
	for y in range(-reach, reach + 1):
		for x in range(-reach, reach + 1):
			var other := cell + Vector2i(x, y)
			if reserved.has(other) and Vector2(x, y).length() * GameData.TILE_SIZE < radius + reserved[other]:
				return false
	return true

static func _ground_formation_slot(world, u: Unit, dest: Vector2, reserved: Dictionary) -> Vector2:
	var map: BattleMap = world.battle_map
	var cell := map.world_to_cell(dest)
	var start := map.find_nearest_walkable(map.world_to_cell(u.position), 4)
	if map.is_walkable_tile(cell):
		if not map.can_walk_between(start, cell): return Vector2.INF
		if _formation_space(world, cell, u.radius, reserved): return dest
	for r in range(1, 9):
		var best := Vector2.INF
		var distance := INF
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r: continue
				var candidate := cell + Vector2i(x, y)
				if not _formation_space(world, candidate, u.radius, reserved) or not map.can_walk_between(start, candidate): continue
				var point := map.cell_to_world(candidate)
				var d := dest.distance_squared_to(point)
				if d < distance:
					best = point
					distance = d
		if best != Vector2.INF: return best
	return Vector2.INF

static func is_fleet(squad: Array[Unit]) -> bool:
	return not squad.is_empty() and squad.all(func(u: Unit): return u.is_naval())

static func common_speed(units: Array, locked: bool) -> float:
	if not locked: return 0.0
	var speed := INF
	for u: Unit in units:
		speed = minf(speed, u.move_speed * u.get_speed_mult())
	return speed

# Front ranks face the destination. A retained formation keeps its exact offsets.
static func rank_of(unit: Unit) -> int:
	if unit._aw_range >= 280.0 or unit._aw_min_range > 0.0 or unit.can_harvest or not unit._aw_valid: return 2
	return 1 if unit.is_infantry else 0

static func formation_slots(world, squad: Array[Unit], center: Vector2, preview := false, front := Vector2.ZERO) -> Dictionary:
	var n := squad.size()
	if n == 0: return {}
	var map: BattleMap = world.battle_map
	var center_cell := map.world_to_cell(center)
	if not map.in_bounds(center_cell): return {}
	var known: bool = not preview or world.fog_of_war.is_world_visible(center)
	var ground_allowed := BattleMap.SPEED[map.get_tile(center_cell)] > 0.0
	var cols := ceili(sqrt(n))
	if world.formation == 1: cols = n
	if world.formation == 2: cols = 1
	var origin := Vector2.ZERO
	var pitch := 30.0
	for u in squad:
		origin += u.position / n
		pitch = maxf(pitch, u._visual_width + 3.0)
	var heading := (center - origin).angle()
	if front != Vector2.ZERO:
		heading = front.angle()
		cols = clampi(1 + roundi(front.length() / pitch), 1, n)
	var ranks := [[], [], []]
	var rows := 0
	if world.formation == 0 and front == Vector2.ZERO:
		for u in squad: ranks[rank_of(u)].append(u)
		squad = []
		for group in ranks:
			rows += (group.size() + cols - 1) / cols
			squad.append_array(group)
	var row_start := 0
	var rank_start := 0
	var destinations := {}
	var reserved := {}
	for i in n:
		var u := squad[i]
		var off := Vector2(i % cols - (cols - 1) * 0.5, i / cols - ((n - 1) / cols) * 0.5) * pitch
		if front != Vector2.ZERO:
			var width := mini(cols, n - i / cols * cols)
			off = Vector2(-i / cols, i % cols - (width - 1) * 0.5).rotated(heading) * pitch
		elif world.formation == 0:
			var count: int = ranks[rank_of(u)].size()
			var index := i - rank_start
			var width := mini(cols, count - index / cols * cols)
			off = Vector2((rows - 1) * 0.5 - row_start - index / cols, index % cols - (width - 1) * 0.5).rotated(heading) * pitch
			if index == count - 1:
				rank_start += count
				row_start += (count + cols - 1) / cols
		elif world.formation == 3: off = u.position - origin
		elif world.formation == 4:
			var row := (i + 1) / 2
			var wing := -1 if i % 2 else 1
			off = Vector2(n / 4.0 - row, wing * row).rotated(heading) * pitch
		if known and not u._is_air_def:
			if u.uses_water_paths():
				if not map.water_passable(center_cell, u.amphibious()): continue
			elif not ground_allowed or (n > 1 and map.is_walkable_tile(center_cell) and not u.can_travel_to(center)):
				continue
		var dest := (center + off).clamp(Vector2.ONE * 16, map.get_world_size() - Vector2.ONE * 16)
		if preview and not world.fog_of_war.is_world_visible(dest):
			destinations[u] = dest
			continue
		if not u.uses_water_paths() and not u._is_air_def:
			dest = _ground_formation_slot(world, u, dest, reserved)
			if dest == Vector2.INF: continue
			reserved[map.world_to_cell(dest)] = u.radius
		elif preview and u.uses_water_paths():
			# Match the movement cursor. Resolve full ship routes only on command.
			if not map.water_passable(map.world_to_cell(dest), u.amphibious()): continue
		elif not u.can_travel_to(dest): continue
		destinations[u] = dest
	return destinations

# Split a crossing only when the two banks separate the start and destination.
static func crossings(map: BattleMap, slots: Dictionary) -> Dictionary:
	if slots.size() < 6 or map.bridges.size() < 2: return {}
	var decks: Array[Vector2] = []
	for br in map.bridges:
		if br.intact and map.is_walkable_tile(map.world_to_cell(br.center)): decks.append(br.center)
	if decks.size() < 2: return {}
	var bank := decks[0].direction_to(decks[1])
	var column: Array[Unit] = []
	for u: Unit in slots:
		if u._is_air_def or u.uses_water_paths(): continue
		var start := bank.cross(u.position - decks[0])
		var end := bank.cross(slots[u] - decks[0])
		if start * end < 0 and minf(absf(start), absf(end)) > BattleMap.TS * 3: column.append(u)
	if column.size() < 6: return {}
	column.sort_custom(func(a, b): return bank.dot(a.position) < bank.dot(b.position))
	var routes := {}
	for i in column.size():
		var u := column[i]
		var deck := decks[i * decks.size() / column.size()]
		var length := u.position.distance_to(deck) + deck.distance_to(slots[u])
		if length > u.position.distance_to(slots[u]) * 1.8: continue
		if map.can_walk_between(map.world_to_cell(u.position), map.world_to_cell(deck)): routes[u] = deck
	return routes

# Move through a shared opening beyond the last obstructing building, then fan out.
static func regroup(map: BattleMap, slots: Dictionary, center: Vector2) -> Dictionary:
	if slots.size() < 6: return {}
	var origin := Vector2.ZERO
	var ground: Array[Unit] = []
	for u: Unit in slots:
		if u._is_air_def or u.uses_water_paths(): continue
		origin += u.position
		ground.append(u)
	if ground.size() < 6: return {}
	origin /= ground.size()
	var steps := ceili(origin.distance_to(center) / BattleMap.TS)
	for i in range(5, steps - 2):
		var cell := map.world_to_cell(center.lerp(origin, float(i) / steps))
		if map.building_occ[cell.y * map.side + cell.x] == 0: continue
		var route := map.find_path(origin, center)
		if route.size() < 6: break
		var exit := route[-mini(i - 2, route.size() - 1)]
		var routes := {}
		for u in ground:
			var via: Vector2 = exit + (slots[u] - center).limit_length(90.0) * 0.65
			if map.can_walk_between(map.world_to_cell(u.position), map.world_to_cell(via)): routes[u] = via
		return routes
	return {}
