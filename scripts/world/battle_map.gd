class_name BattleMap
extends Node2D
## Manages skirmish map generation, TileMapLayer rendering, ore/gem depletion, and AStarGrid2D pathfinding.

signal map_changed
signal bridge_destroyed(bridge_id: int, center: Vector2)
signal bridge_repaired(bridge_id: int, center: Vector2)

const W: int = GameData.MAP_WIDTH
const H: int = GameData.MAP_HEIGHT
const TS: int = GameData.TILE_SIZE

# RGB encodes soil, road and water. Zero alpha marks cliff cells.
const SURFACE := [Color.BLACK, Color.RED, Color.GREEN, Color.BLUE, Color.BLUE,
	Color.TRANSPARENT, Color.RED, Color.RED, Color.BLACK]
var _surface: Image
var _ground: ImageTexture
var tile_layer: TileMapLayer
var _shore_overlay: Node2D
var grid: PackedInt32Array = PackedInt32Array()
var building_occ: PackedInt32Array = PackedInt32Array()
var ore_amounts: Dictionary = {} # Vector2i -> int
var ore_spawners: Array[Vector2i] = []
var bridges: Array[Dictionary] = []
var _land_regions := PackedInt32Array()
var _walk_regions := PackedInt32Array()
var water_paths := AStarGrid2D.new()
var amphibious_paths := AStarGrid2D.new()
var astar: AStarGrid2D = AStarGrid2D.new()

var player_spawn: Vector2i = Vector2i(11, 71)
var enemy_spawn: Vector2i = Vector2i(72, 12)
var map_id: String = "twin_bridges"
var _ore_regen_timer: float = 0.0

func _ready() -> void:
	_surface = Image.create(W, H, false, Image.FORMAT_RGBA8)
	_ground = ImageTexture.create_from_image(_surface)
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var noise := FastNoiseLite.new()
	noise.frequency = 0.05
	var terrain := ShaderMaterial.new()
	terrain.shader = preload("res://art/terrain.gdshader")
	terrain.set_shader_parameter("grain", ImageTexture.create_from_image(noise.get_seamless_image(256, 256)))
	terrain.set_shader_parameter("cell_size", float(TS))
	material = terrain

	tile_layer = TileMapLayer.new()
	tile_layer.tile_set = SpriteAtlas.tileset
	add_child(tile_layer)

	_shore_overlay = Node2D.new()
	_shore_overlay.z_index = 1
	_shore_overlay.draw.connect(_draw_shore_overlay)
	add_child(_shore_overlay)

func setup_map(selected_map_id: String, seed_val: int = 1337) -> void:
	map_id = selected_map_id
	grid.resize(W * H)
	building_occ.resize(W * H)
	building_occ.fill(0)
	ore_amounts.clear()
	ore_spawners.clear()
	bridges.clear()

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	# Base grass terrain
	grid.fill(GameData.TileType.GRASS)
	_paint_organic_dirt(rng)

	match map_id:
		"split_coast":
			_generate_strait(rng)
		"ring_road":
			_generate_ring(rng)
		"tidal_bay":
			_generate_bay(rng)
		"twin_bridges":
			_generate_twin_bridges(rng)
		"ore_valley":
			_generate_ore_valley(rng)
		"iron_fortress":
			_generate_iron_fortress(rng)
		_:
			_generate_twin_bridges(rng)

	_clear_spawn_zone(player_spawn)
	_clear_spawn_zone(enemy_spawn)
	_sync_all_tiles()
	_rebuild_astar()
	if _shore_overlay != null:
		_shore_overlay.queue_redraw()

func prepare_spawns(seats: Array, map_seed: int) -> Array[Vector2i]:
	var spots := [player_spawn, enemy_spawn, Vector2i(10, 10), Vector2i(73, 73), Vector2i(10, 41), Vector2i(73, 42), Vector2i(41, 10), Vector2i(42, 73)]
	if map_id == "split_coast":
		spots = [player_spawn, enemy_spawn, Vector2i(10, 26), Vector2i(73, 57), Vector2i(31, 57), Vector2i(52, 26), Vector2i(31, 26), Vector2i(52, 57)]
	if map_id == "tidal_bay":
		spots = [player_spawn, enemy_spawn, Vector2i(12, 18), Vector2i(71, 65), Vector2i(34, 64), Vector2i(49, 19), Vector2i(30, 10), Vector2i(53, 73)]
	var result: Array[Vector2i] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed
	for seat in seats:
		var c: Vector2i = spots[int(seat.spawn)]
		result.append(c)
		if int(seat.spawn) >= 2:
			_clear_spawn_zone(c)
			var offset := Vector2i(9 if c.x < 42 else -9, 0)
			if map_id == "split_coast": offset = Vector2i(0, -10 if c.y < 42 else 10)
			elif seat.spawn >= 6: offset = Vector2i(0, 9 if c.y < 42 else -9)
			_paint_ore_patch(c + offset, 3, GameData.TileType.ORE, rng)
	_sync_all_tiles()
	_rebuild_astar()
	return result

func _idx(x: int, y: int) -> int:
	return y * W + x

func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.x < W and c.y >= 0 and c.y < H

func get_tile(c: Vector2i) -> int:
	if not in_bounds(c):
		return GameData.TileType.CLIFF
	return grid[_idx(c.x, c.y)]

func set_tile(c: Vector2i, t: int) -> void:
	if not in_bounds(c):
		return
	if _land_tile(get_tile(c)) != _land_tile(t):
		_land_regions.clear()
		_walk_regions.clear()
	grid[_idx(c.x, c.y)] = t
	_update_path_cell(c)
	if tile_layer != null:
		_paint_cell(c, t)
		queue_redraw()
	if t == GameData.TileType.ORE:
		ore_amounts[c] = 14
	elif t == GameData.TileType.GEM:
		ore_amounts[c] = 12
	else:
		ore_amounts.erase(c)

func is_walkable_tile(c: Vector2i) -> bool:
	if not in_bounds(c):
		return false
	if building_occ[_idx(c.x, c.y)] != 0:
		return false
	return _land_tile(grid[_idx(c.x, c.y)])

func _land_tile(t: int) -> bool:
	return t != GameData.TileType.WATER and t != GameData.TileType.CLIFF and t != GameData.TileType.TREE

func is_buildable_tile(c: Vector2i) -> bool:
	if not in_bounds(c):
		return false
	if building_occ[_idx(c.x, c.y)] != 0:
		return false
	var t: int = grid[_idx(c.x, c.y)]
	return t == GameData.TileType.GRASS or t == GameData.TileType.DIRT or t == GameData.TileType.ROAD

func nearest_buildable(origin: Vector2i, size: Vector2i, radius: int) -> Vector2i:
	for r in range(radius + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r: continue
				var cell := origin + Vector2i(dx, dy)
				var clear := true
				for y in size.y:
					for x in size.x:
						if not is_buildable_tile(cell + Vector2i(x, y)): clear = false
				if clear: return cell
	return Vector2i(-1, -1)

func set_building_footprint(origin: Vector2i, size: Vector2i, occupied: bool) -> void:
	_walk_regions.clear()
	var val: int = 1 if occupied else 0
	for dy in range(size.y):
		for dx in range(size.x):
			var c := Vector2i(origin.x + dx, origin.y + dy)
			if in_bounds(c):
				building_occ[_idx(c.x, c.y)] = val
				_update_path_cell(c)
	map_changed.emit()

func world_to_cell(pos: Vector2) -> Vector2i:
	return Vector2i(floori(pos.x / float(TS)), floori(pos.y / float(TS)))

func cell_to_world(c: Vector2i) -> Vector2:
	return Vector2((float(c.x) + 0.5) * TS, (float(c.y) + 0.5) * TS)

func get_world_size() -> Vector2:
	return Vector2(W * TS, H * TS)

# Strategic land regions ignore buildings. Logistics needs the actual open routes.
func same_land(a: Vector2i, b: Vector2i) -> bool:
	return _connected(a, b, _land_regions, false)

func can_walk_between(a: Vector2i, b: Vector2i) -> bool:
	return _connected(a, b, _walk_regions, true)

func _connected(a: Vector2i, b: Vector2i, regions: PackedInt32Array, check_buildings: bool) -> bool:
	if not in_bounds(a) or not in_bounds(b): return false
	if regions.is_empty():
		regions.resize(W * H)
		var region := 0
		for i in grid.size():
			if regions[i] != 0 or not _land_tile(grid[i]) or (check_buildings and building_occ[i] != 0): continue
			region += 1
			regions[i] = region
			var pending: Array[int] = [i]
			while not pending.is_empty():
				var cell: int = pending.pop_back()
				for step: int in [-W, W, -1, 1]:
					var next := cell + step
					if next < 0 or next >= grid.size() or (step == -1 and cell % W == 0) or (step == 1 and next % W == 0): continue
					if regions[next] != 0 or not _land_tile(grid[next]) or (check_buildings and building_occ[next] != 0): continue
					regions[next] = region
					pending.append(next)
	var id := regions[_idx(a.x, a.y)]
	return id != 0 and id == regions[_idx(b.x, b.y)]

func approach_point(from_pos: Vector2, center: Vector2, reach: float, teleport := false) -> Vector2:
	if from_pos.distance_to(center) <= reach: return from_pos
	var start := find_nearest_walkable(world_to_cell(from_pos), 4)
	var origin := world_to_cell(center)
	var span := ceili(reach / TS)
	var best := Vector2.INF
	var best_dist := INF
	for y in range(-span, span + 1):
		for x in range(-span, span + 1):
			var cell := origin + Vector2i(x, y)
			if not is_walkable_tile(cell): continue
			var point := cell_to_world(cell)
			var dist := point.distance_squared_to(center)
			if dist > reach * reach: continue
			if not teleport:
				if not can_walk_between(start, cell): continue
				dist = point.distance_squared_to(from_pos)
			if dist < best_dist:
				best = point
				best_dist = dist
	return best

func find_path(from_world: Vector2, to_world: Vector2) -> PackedVector2Array:
	var start_cell: Vector2i = world_to_cell(from_world)
	var end_cell: Vector2i = world_to_cell(to_world)
	start_cell = _clamp_cell(start_cell)
	end_cell = _clamp_cell(end_cell)
	if not is_walkable_tile(start_cell):
		start_cell = find_nearest_walkable(start_cell, 4)
	if not is_walkable_tile(end_cell):
		# Approach a blocked target from the closest usable edge.
		var best := INF
		var center := end_cell
		for r in range(1, 6):
			for y in range(-r, r + 1):
				for x in range(-r, r + 1):
					var c := center + Vector2i(x, y)
					if maxi(absi(x), absi(y)) != r or not is_walkable_tile(c): continue
					var score := cell_to_world(c).distance_to(to_world) + cell_to_world(c).distance_to(from_world) * 0.1
					if score < best:
						best = score
						end_cell = c
			if best < INF: break
	if not same_land(start_cell, end_cell): return PackedVector2Array()
	return astar.get_point_path(start_cell, end_cell)

func find_nearest_walkable(origin: Vector2i, max_radius: int = 6) -> Vector2i:
	if is_walkable_tile(origin):
		return origin
	for r in range(1, max_radius + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var c := origin + Vector2i(dx, dy)
				if is_walkable_tile(c):
					return c
	return origin

func find_nearest_ore_cell(from_world: Vector2, max_dist_tiles: int = 50, require_route := false, claims := {}) -> Vector2i:
	var best_cell := Vector2i(-1, -1)
	var best_score: float = INF
	var origin := _clamp_cell(world_to_cell(from_world))
	for c: Vector2i in ore_amounts.keys():
		var dist: float = Vector2(c - origin).length()
		if dist > float(max_dist_tiles):
			continue
		# Prefer gems slightly more than regular ore at equal distance
		var t: int = get_tile(c)
		var weight: float = 0.72 if t == GameData.TileType.GEM else 1.0
		var score: float = dist * weight + claims.get(c, 0) * 2.0
		if score < best_score and (can_walk_between(origin, c) if require_route else same_land(origin, c)):
			best_score = score
			best_cell = c
	return best_cell

func harvest_cell(c: Vector2i) -> int:
	if not ore_amounts.has(c):
		return 0
	var t: int = get_tile(c)
	var val: int = GameData.GEM_UNIT_VALUE if t == GameData.TileType.GEM else GameData.ORE_UNIT_VALUE
	ore_amounts[c] = int(ore_amounts[c]) - 1
	if int(ore_amounts[c]) <= 0:
		set_tile(c, GameData.TileType.DIRT)
	return val

func destroy_tree(c: Vector2i) -> void:
	if get_tile(c) == GameData.TileType.TREE:
		set_tile(c, GameData.TileType.DIRT)

func damage_bridge_near(world_pos: Vector2, hit_rad: float, dmg: float) -> void:
	if dmg <= 0.0:
		return
	var r2: float = (hit_rad + 24.0) * (hit_rad + 24.0)
	for br in bridges:
		if not bool(br["intact"]):
			continue
		var hit: bool = false
		for c: Vector2i in br["cells"]:
			if cell_to_world(c).distance_squared_to(world_pos) <= r2:
				hit = true
				break
		if hit:
			br["hp"] = float(br["hp"]) - dmg
			if float(br["hp"]) <= 0.0:
				br["hp"] = 0.0
				br["intact"] = false
				for c: Vector2i in br["cells"]:
					set_tile(c, GameData.TileType.WATER)
				if _shore_overlay != null:
					_shore_overlay.queue_redraw()
				map_changed.emit()
				bridge_destroyed.emit(int(br["id"]), br["center"])
			elif _shore_overlay != null:
				_shore_overlay.queue_redraw()

func find_broken_bridge_at(world_pos: Vector2, max_dist: float = 110.0) -> int:
	var best_id: int = -1
	var best_d2: float = max_dist * max_dist
	for br in bridges:
		if bool(br["intact"]):
			continue
		for c: Vector2i in br["cells"]:
			var d2: float = cell_to_world(c).distance_squared_to(world_pos)
			if d2 < best_d2:
				best_d2 = d2
				best_id = int(br["id"])
	return best_id

func get_bridge_by_id(bridge_id: int) -> Dictionary:
	for br in bridges:
		if int(br["id"]) == bridge_id:
			return br
	return {}

func repair_bridge(bridge_id: int) -> bool:
	var br: Dictionary = get_bridge_by_id(bridge_id)
	if br.is_empty() or bool(br["intact"]):
		return false
	br["intact"] = true
	br["hp"] = float(br["max_hp"])
	for c: Vector2i in br["cells"]:
		set_tile(c, GameData.TileType.BRIDGE)
	if _shore_overlay != null:
		_shore_overlay.queue_redraw()
	map_changed.emit()
	bridge_repaired.emit(bridge_id, br["center"])
	return true

func _process(delta: float) -> void:
	_ore_regen_timer += delta
	if _ore_regen_timer >= 11.0:
		_ore_regen_timer = 0.0
		_regrow_ore()

func _regrow_ore() -> void:
	for spawner in ore_spawners:
		if get_tile(spawner) != GameData.TileType.ORE and get_tile(spawner) != GameData.TileType.GEM:
			if building_occ[_idx(spawner.x, spawner.y)] == 0:
				set_tile(spawner, GameData.TileType.ORE)
				ore_amounts[spawner] = 8
				continue
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				var c := spawner + Vector2i(dx, dy)
				if in_bounds(c) and building_occ[_idx(c.x, c.y)] == 0:
					var t: int = get_tile(c)
					if t == GameData.TileType.DIRT and randf() < 0.16:
						set_tile(c, GameData.TileType.ORE)
						ore_amounts[c] = 8
						return

func _clamp_cell(c: Vector2i) -> Vector2i:
	return Vector2i(clampi(c.x, 0, W - 1), clampi(c.y, 0, H - 1))

func water_exit(origin: Vector2i) -> Vector2i:
	for delta in [Vector2i(0,-1), Vector2i(1,-1), Vector2i(2,0), Vector2i(2,1), Vector2i(1,2), Vector2i(0,2), Vector2i(-1,1), Vector2i(-1,0)]:
		if get_tile(origin + delta) == GameData.TileType.WATER: return origin + delta
	return Vector2i(-1,-1)

func water_route(start: Vector2, dest: Vector2, amphibious: bool) -> PackedVector2Array:
	var graph := amphibious_paths if amphibious else water_paths
	if graph.region.size == Vector2i.ZERO:
		graph.region = Rect2i(0, 0, W, H)
		graph.cell_size = Vector2(TS, TS)
		graph.offset = graph.cell_size * 0.5
		graph.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
		graph.update()
		for y in H:
			for x in W:
				var c := Vector2i(x,y)
				graph.set_point_solid(c, not water_passable(c, amphibious))
	return graph.get_point_path(_clamp_cell(world_to_cell(start)), _clamp_cell(world_to_cell(dest)), true)

func water_passable(cell: Vector2i, amphibious: bool) -> bool:
	return get_tile(cell) == GameData.TileType.WATER or (amphibious and is_walkable_tile(cell))

func clear_water_line(start: Vector2, end: Vector2, target: EntityBase) -> bool:
	for cell in Geometry2D.bresenham_line(world_to_cell(start), world_to_cell(end)):
		if get_tile(cell) == GameData.TileType.WATER: continue
		# A coastal shipyard is hit at the edge of its footprint.
		if target is Building and target.entity_id == "dock" and Rect2i(target.grid_origin, target.grid_size).has_point(cell): return true
		return false
	return true

func _update_path_cell(c: Vector2i) -> void:
	astar.set_point_solid(c, not is_walkable_tile(c))
	if water_paths.region.size != Vector2i.ZERO:
		water_paths.set_point_solid(c, not water_passable(c, false))
	if amphibious_paths.region.size != Vector2i.ZERO:
		amphibious_paths.set_point_solid(c, not water_passable(c, true))

func _rebuild_astar() -> void:
	_land_regions.clear()
	_walk_regions.clear()
	water_paths.clear()
	amphibious_paths.clear()
	astar.region = Rect2i(0, 0, W, H)
	astar.cell_size = Vector2(TS, TS)
	astar.offset = Vector2(TS * 0.5, TS * 0.5)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.update()
	for y in range(H):
		for x in range(W):
			var c := Vector2i(x, y)
			var walkable: bool = is_walkable_tile(c)
			astar.set_point_solid(c, not walkable)
			if walkable:
				var t: int = grid[_idx(x, y)]
				var weight: float = 0.85 if t == GameData.TileType.ROAD or t == GameData.TileType.BRIDGE else 1.0
				astar.set_point_weight_scale(c, weight)

func _paint_cell(c: Vector2i, t: int) -> void:
	_surface.set_pixelv(c, SURFACE[t])
	var column := SpriteAtlas.TERRAIN_OBJECTS.find(t)
	if column >= 0:
		var variant := absi(hash(c)) % SpriteAtlas.VARIANTS
		tile_layer.set_cell(c, 0, Vector2i(column, variant))
	else:
		tile_layer.erase_cell(c)

func _sync_all_tiles() -> void:
	if tile_layer == null:
		return
	for y in H:
		for x in W:
			_paint_cell(Vector2i(x, y), grid[_idx(x, y)])
	queue_redraw()

func _draw() -> void:
	# Collapse all cell changes this frame into a single upload, including bridge repairs.
	_ground.update(_surface)
	draw_texture_rect(_ground, Rect2(Vector2.ZERO, get_world_size()), false)

func _draw_shore_overlay() -> void:
	# Bridge damage cracks or broken steel pilings
	for br in bridges:
		if not bool(br["intact"]):
			for c: Vector2i in br["cells"]:
				var wp := Vector2(c.x * TS + 16, c.y * TS + 16)
				_shore_overlay.draw_circle(wp, 5.0, Color(0.22, 0.24, 0.28, 0.80))
				_shore_overlay.draw_line(wp - Vector2(7, 5), wp + Vector2(7, 5), Color(0.68, 0.42, 0.18, 0.85), 2.0)
			continue
		# Keep hazard markings on the edges of the deck, clear of the lanes.
		for c: Vector2i in br.cells:
			for side in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				if get_tile(c + side) != GameData.TileType.WATER: continue
				var edge := cell_to_world(c) + Vector2(side) * (TS / 2 - 2)
				var along := Vector2(side).orthogonal()
				_shore_overlay.draw_line(edge - along * 16, edge + along * 16, Color("242b31"), 5)
				for i in range(-16, 16, 8):
					_shore_overlay.draw_line(edge + along * i, edge + along * (i + 4), Color("ffc44e"), 4)
		if float(br["hp"]) < float(br["max_hp"]) * 0.75:
			var cp: Vector2 = br["center"]
			_shore_overlay.draw_line(cp - Vector2(22, 8), cp + Vector2(18, 12), Color(0.10, 0.08, 0.08, 0.75), 3.0)

# -----------------------------------------------------------------------------
# Map Generators (Symmetric, Tactical & Balanced)
# -----------------------------------------------------------------------------
func _paint_organic_dirt(rng: RandomNumberGenerator) -> void:
	for _p in range(44):
		var cx: int = rng.randi_range(4, W - 5)
		var cy: int = rng.randi_range(4, H - 5)
		var rad: int = rng.randi_range(2, 5)
		_paint_symmetric_blob(cx, cy, rad, GameData.TileType.DIRT, 0.72, rng)

func _generate_strait(rng: RandomNumberGenerator) -> void:
	player_spawn = Vector2i(10, 57)
	enemy_spawn = Vector2i(73, 26)
	for y in range(35, 49):
		for x in W:
			_raw_set(Vector2i(x, y), GameData.TileType.WATER)
	_paint_symmetric_ore(Vector2i(10, 67), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(Vector2i(42, 12), 3, GameData.TileType.GEM, rng)
	_paint_symmetric_blob(21, 22, 4, GameData.TileType.TREE, 0.75, rng)
	_paint_symmetric_blob(62, 62, 3, GameData.TileType.CLIFF, 0.85, rng)

func _generate_ring(rng: RandomNumberGenerator) -> void:
	player_spawn = Vector2i(10, 73)
	enemy_spawn = Vector2i(73, 10)
	for x in [24, 59]:
		_paint_road_line(Vector2i(x, 24), Vector2i(x, 59))
		_paint_road_line(Vector2i(24, x), Vector2i(59, x))
		for y in [24, 59]:
			var corner := Vector2i(x, y)
			_paint_ore_patch(corner, 3, GameData.TileType.ORE, rng)
			_paint_circle(corner + Vector2i(6 if x == 24 else -6, 6 if y == 24 else -6), 7, GameData.TileType.CLIFF)
	_paint_symmetric_ore(Vector2i(10, 63), 4, GameData.TileType.ORE, rng)
	_paint_ore_patch(Vector2i(42, 42), 4, GameData.TileType.GEM, rng)

func _generate_bay(rng: RandomNumberGenerator) -> void:
	player_spawn = Vector2i(12, 62)
	enemy_spawn = Vector2i(71, 21)
	for y in range(30, 54):
		for x in range(5, W):
			_raw_set(Vector2i(x, y), GameData.TileType.WATER)
	_paint_symmetric_ore(Vector2i(20, 67), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(Vector2i(38, 56), 3, GameData.TileType.GEM, rng)
	_paint_circle(Vector2i(43, 41), 5, GameData.TileType.GRASS)
	_paint_ore_patch(Vector2i(43, 41), 2, GameData.TileType.GEM, rng)

func _generate_twin_bridges(rng: RandomNumberGenerator) -> void:
	player_spawn = Vector2i(11, 71)
	enemy_spawn = Vector2i(72, 12)

	# Diagonal river dividing bottom-left and top-right
	for y in range(H):
		for x in range(W):
			var diag: int = x + y - (W - 1)
			var wave: int = int(round(sin(float(x - y) * 0.14) * 2.0))
			if absi(diag - wave) <= 2:
				_raw_set(Vector2i(x, y), GameData.TileType.WATER)

	# Two wide steel bridges + connecting roads
	var bridge_centers: Array[Vector2i] = [Vector2i(25, 58), Vector2i(58, 25)]
	for b_idx in range(bridge_centers.size()):
		var bc: Vector2i = bridge_centers[b_idx]
		var b_cells: Array[Vector2i] = []
		for dy in range(-3, 4):
			for dx in range(-3, 4):
				var c: Vector2i = bc + Vector2i(dx, dy)
				if in_bounds(c) and get_tile(c) == GameData.TileType.WATER:
					_raw_set(c, GameData.TileType.BRIDGE)
					b_cells.append(c)
		if not b_cells.is_empty():
			bridges.append({
				"id": b_idx,
				"cells": b_cells,
				"hp": 1200.0,
				"max_hp": 1200.0,
				"intact": true,
				"center": cell_to_world(bc),
			})
	# Central land island with high-value Gems!
	_paint_circle(Vector2i(42, 42), 7, GameData.TileType.DIRT)
	_paint_circle(Vector2i(42, 42), 5, GameData.TileType.GRASS)
	_paint_ore_patch(Vector2i(42, 42), 3, GameData.TileType.GEM, rng)

	# Connecting roads
	_paint_road_line(player_spawn, Vector2i(25, 58))
	_paint_road_line(Vector2i(25, 58), Vector2i(42, 42))
	_paint_road_line(Vector2i(42, 42), Vector2i(58, 25))
	_paint_road_line(Vector2i(58, 25), enemy_spawn)

	# Symmetric starter ore & expansion ore
	_paint_symmetric_ore(Vector2i(19, 73), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(Vector2i(9, 55), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(Vector2i(32, 74), 3, GameData.TileType.GEM, rng)

	# Pine forests & cliffs for tactical flanks
	_paint_symmetric_blob(8, 32, 4, GameData.TileType.CLIFF, 0.85, rng)
	_paint_symmetric_blob(20, 44, 3, GameData.TileType.TREE, 0.65, rng)
	_paint_symmetric_blob(34, 58, 3, GameData.TileType.TREE, 0.55, rng)

func _generate_ore_valley(rng: RandomNumberGenerator) -> void:
	player_spawn = Vector2i(12, 68)
	enemy_spawn = Vector2i(71, 15)

	# Outer rocky ridge framing valley
	_paint_symmetric_blob(28, 36, 5, GameData.TileType.CLIFF, 0.85, rng)
	_paint_symmetric_blob(14, 36, 4, GameData.TileType.TREE, 0.62, rng)
	_paint_symmetric_blob(42, 68, 4, GameData.TileType.TREE, 0.62, rng)

	# Open central highway + rich mineral basin
	_paint_road_line(player_spawn, Vector2i(42, 42))
	_paint_road_line(Vector2i(42, 42), enemy_spawn)

	_paint_ore_patch(Vector2i(42, 42), 4, GameData.TileType.GEM, rng)
	_paint_symmetric_ore(Vector2i(20, 62), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(Vector2i(22, 74), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(Vector2i(58, 60), 4, GameData.TileType.ORE, rng)

func _generate_iron_fortress(rng: RandomNumberGenerator) -> void:
	player_spawn = Vector2i(11, 71)
	enemy_spawn = Vector2i(72, 12)

	# Mountain wall with 3 strategic mountain passes
	for y in range(6, H - 6):
		for x in range(6, W - 6):
			var diag: int = x + y - (W - 1)
			if absi(diag) <= 2:
				var d_mid: int = absi(x - 42)
				var d_top: int = absi(x - 18)
				var d_bot: int = absi(x - 65)
				if d_mid > 5 and d_top > 4 and d_bot > 4:
					_raw_set(Vector2i(x, y), GameData.TileType.CLIFF)

	_paint_road_line(player_spawn, Vector2i(42, 42))
	_paint_road_line(Vector2i(42, 42), enemy_spawn)
	_paint_road_line(Vector2i(18, 65), Vector2i(65, 18))

	_paint_ore_patch(Vector2i(42, 42), 3, GameData.TileType.GEM, rng)
	_paint_symmetric_ore(Vector2i(18, 66), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(Vector2i(10, 48), 3, GameData.TileType.GEM, rng)
	_paint_symmetric_blob(28, 56, 3, GameData.TileType.TREE, 0.55, rng)

func _paint_symmetric_blob(cx: int, cy: int, rad: int, tile_type: int, density: float, rng: RandomNumberGenerator) -> void:
	for dy in range(-rad, rad + 1):
		for dx in range(-rad, rad + 1):
			if dx * dx + dy * dy <= rad * rad and rng.randf() <= density:
				var p1 := Vector2i(cx + dx, cy + dy)
				var p2 := Vector2i(W - 1 - p1.x, H - 1 - p1.y)
				_raw_set(p1, tile_type)
				_raw_set(p2, tile_type)

func _paint_symmetric_ore(center: Vector2i, rad: int, tile_type: int, rng: RandomNumberGenerator) -> void:
	_paint_ore_patch(center, rad, tile_type, rng)
	_paint_ore_patch(Vector2i(W - 1 - center.x, H - 1 - center.y), rad, tile_type, rng)

func _paint_ore_patch(center: Vector2i, rad: int, tile_type: int, rng: RandomNumberGenerator) -> void:
	ore_spawners.append(center)
	for dy in range(-rad, rad + 1):
		for dx in range(-rad, rad + 1):
			var d2: int = dx * dx + dy * dy
			if d2 <= rad * rad and (d2 <= 2 or rng.randf() < 0.72):
				var c := center + Vector2i(dx, dy)
				if in_bounds(c):
					var cur_t: int = get_tile(c)
					if cur_t == GameData.TileType.GRASS or cur_t == GameData.TileType.DIRT:
						_raw_set(c, tile_type)
						ore_amounts[c] = 14 if tile_type == GameData.TileType.ORE else 12

func _paint_circle(center: Vector2i, rad: int, tile_type: int) -> void:
	for dy in range(-rad, rad + 1):
		for dx in range(-rad, rad + 1):
			if dx * dx + dy * dy <= rad * rad:
				_raw_set(center + Vector2i(dx, dy), tile_type)

func _paint_road_line(a: Vector2i, b: Vector2i) -> void:
	var steps: int = maxi(absi(b.x - a.x), absi(b.y - a.y))
	if steps <= 0:
		return
	for i in range(steps + 1):
		var t: float = float(i) / float(steps)
		var p := Vector2i(int(round(lerpf(a.x, b.x, t))), int(round(lerpf(a.y, b.y, t))))
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var c := p + Vector2i(dx, dy)
				if in_bounds(c):
					var cur: int = get_tile(c)
					if cur != GameData.TileType.WATER and cur != GameData.TileType.BRIDGE:
						_raw_set(c, GameData.TileType.ROAD)

func _clear_spawn_zone(center: Vector2i) -> void:
	for dy in range(-7, 8):
		for dx in range(-7, 8):
			var c := center + Vector2i(dx, dy)
			if in_bounds(c):
				var cur: int = get_tile(c)
				if cur != GameData.TileType.ROAD:
					_raw_set(c, GameData.TileType.GRASS)
				ore_amounts.erase(c)

func _raw_set(c: Vector2i, t: int) -> void:
	if not in_bounds(c):
		return
	grid[_idx(c.x, c.y)] = t
	if t != GameData.TileType.ORE and t != GameData.TileType.GEM:
		ore_amounts.erase(c)
