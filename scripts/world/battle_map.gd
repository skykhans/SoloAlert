class_name BattleMap
extends Node2D
## Manages skirmish map terrain grid, TileMapLayer rendering, ore/gem depletion, and AStarGrid2D pathfinding.

signal map_changed
signal bridge_destroyed(bridge_id: int, center: Vector2)
signal bridge_repaired(bridge_id: int, center: Vector2)

const MapGenerator := preload("res://scripts/world/map_generator.gd")

const W: int = GameData.MAP_WIDTH
const LARGE := W * 2
var side := W
const TS: int = GameData.TILE_SIZE
const INV_TS: float = 1.0 / float(TS)
static func size_for(id: String, players: int) -> int:
	return LARGE if players > 4 or id in MapGenerator.SEA_BASES else W

# RGB encodes soil, road and water. Zero alpha marks cliff cells.
const SURFACE := [Color.BLACK, Color.RED, Color.GREEN, Color.BLUE, Color.BLUE,
	Color(0,0,0,0), Color.RED, Color.RED, Color.BLACK,
	Color.BLACK, Color.BLACK, Color.BLACK, Color.BLACK, Color.BLACK, Color.BLACK, Color.BLUE]
# Height, soft ground, ice and lava. Kept separate from the mipmapped coastline.
const TERRAIN_MASK := [Color(0,1,0,0), Color(0,1,0,0), Color(0,1,0,0), Color(0,0,1,0), Color(1,0,0,0), Color(0,0,0,1), Color(0,0,0,0)]
const SPEED: Array[float] = [1.0, 1.0, 1.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0,
	0.60, 0.80, 0.75, 1.15, 1.0, 0.0, 0.0]
const TERRAIN_HINTS := {
	GameData.TileType.MARSH: "TERRAIN_HINT_MARSH",
	GameData.TileType.DUNE: "TERRAIN_HINT_DUNE",
	GameData.TileType.SNOW: "TERRAIN_HINT_SNOW",
	GameData.TileType.ICE: "TERRAIN_HINT_ICE",
	GameData.TileType.HIGHLAND: "TERRAIN_HINT_HIGHLAND",
	GameData.TileType.LAVA: "TERRAIN_HINT_LAVA",
	GameData.TileType.POOL: "TERRAIN_HINT_POOL",
}
# Direct TileType -> TileSet column lookup (-1 = no overlay tile).
const TILE_TO_COL := [-1, -1, -1, -1, -1, -1, 0, 1, 2, -1, -1, -1, -1, -1, -1, -1]
const CARDINALS := [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
const WATER_EXIT_OFFSETS := [Vector2i(0,-1), Vector2i(1,-1), Vector2i(2,0), Vector2i(2,1), Vector2i(1,2), Vector2i(0,2), Vector2i(-1,1), Vector2i(-1,0)]

var _terrain_mask: Image
var _terrain_texture: ImageTexture
var cleared_plants: Dictionary = {}
var _ore_stock: Image
var _stock_texture: ImageTexture
var _stock_dirty := false
var _surface: Image
var _ground: ImageTexture
var tile_layer: TileMapLayer
var _shore_overlay: Node2D
var _streets: Node2D
var broken_props := 0 # Three bits per block: streetlight, fence, car.
var grid: PackedInt32Array = PackedInt32Array()
var building_occ: PackedInt32Array = PackedInt32Array()
var ore_amounts: Dictionary = {} # Vector2i -> int
var ore_spawners: Array[Vector2i] = []
var bridges: Array[Dictionary] = []
var _land_regions := PackedInt32Array()
var _walk_regions := PackedInt32Array()
var _water_regions := PackedInt32Array()
var _amphib_regions := PackedInt32Array()
var water_paths := AStarGrid2D.new()
var amphibious_paths := AStarGrid2D.new()
var astar: AStarGrid2D = AStarGrid2D.new()

var player_spawn: Vector2i = Vector2i(11, 71)
var enemy_spawn: Vector2i = Vector2i(72, 12)
var map_id: String = "twin_bridges"
var ambient := Color.WHITE
var version: int = 0
var _nav_version: int = 0
var _path_cache: Dictionary = {}
var _path_cache_ver: int = -1
var _water_path_cache: Dictionary = {}
var _amphib_path_cache: Dictionary = {}
var _water_cache_ver: int = -1
var _ore_regen_timer: float = 0.0

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var terrain := ShaderMaterial.new()
	terrain.shader = preload("res://art/shaders/terrain.gdshader")
	terrain.set_shader_parameter("grain", SpriteAtlas.get_terrain_grain())
	terrain.set_shader_parameter("cell_size", float(TS))
	material = terrain

	tile_layer = TileMapLayer.new()
	var objects := ShaderMaterial.new()
	objects.shader = preload("res://art/shaders/field_objects.gdshader")
	tile_layer.material = objects
	tile_layer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	tile_layer.tile_set = SpriteAtlas.tileset
	add_child(tile_layer)

	_shore_overlay = Node2D.new()
	_shore_overlay.z_index = 1
	_shore_overlay.draw.connect(_draw_shore_overlay)
	add_child(_shore_overlay)
	_streets = Node2D.new()
	_streets.hide()
	_streets.draw.connect(_draw_district)
	add_child(_streets)

func advance_water_and_wind(seconds: float) -> void:
	material.set_shader_parameter("field_time", seconds)
	tile_layer.material.set_shader_parameter("field_time", seconds)

var ore_rng := RandomNumberGenerator.new()

func setup_map(selected_map_id: String, seed_val: int = 1337, build_nav := true, map_size := 0) -> void:
	map_id = selected_map_id
	var ground: Color = GameData.WorldDefs.LANDSCAPES[map_id][0]
	# A restrained reflected tint keeps team flags and damage flashes legible.
	ambient = Color.WHITE.lerp(ground / ground.get_luminance(), 0.19)
	ambient.a = 1.0
	ore_rng.seed = seed_val ^ 0x38DA
	side = map_size if map_size > 0 else size_for(map_id, 2)
	if tile_layer != null and (_surface == null or _surface.get_width() != side):
		_ore_stock = Image.create(side, side, false, Image.FORMAT_R8)
		_stock_texture = ImageTexture.create_from_image(_ore_stock)
		tile_layer.material.set_shader_parameter("stock", _stock_texture)
		_surface = Image.create(side, side, true, Image.FORMAT_RGBA8)
		_ground = ImageTexture.create_from_image(_surface)
		_terrain_mask = Image.create(side, side, false, Image.FORMAT_RGBA8)
		_terrain_texture = ImageTexture.create_from_image(_terrain_mask)
		material.set_shader_parameter("terrain_mask", _terrain_texture)
		astar.clear()
		water_paths.clear()
		amphibious_paths.clear()
	grid.resize(side * side)
	building_occ.resize(side * side)
	building_occ.fill(0)
	_land_regions.clear()
	_walk_regions.clear()
	_water_regions.clear()
	_amphib_regions.clear()
	ore_amounts.clear()
	cleared_plants.clear()
	broken_props = 0
	ore_spawners.clear()
	bridges.clear()

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	MapGenerator.generate(self, map_id, rng)
	version += 1
	_nav_version += 1
	_path_cache.clear()
	_water_path_cache.clear()
	_amphib_path_cache.clear()
	if build_nav:
		_sync_all_tiles()
		_rebuild_astar()
	if _shore_overlay != null:
		_shore_overlay.queue_redraw()

func base_locations() -> Array:
	if side == LARGE: return MapGenerator.large_bases(map_id)
	if map_id == "split_coast":
		return [player_spawn, enemy_spawn, Vector2i(10, 26), Vector2i(73, 57), Vector2i(31, 57), Vector2i(52, 26), Vector2i(31, 26), Vector2i(52, 57)]
	if map_id == "tidal_bay":
		return [player_spawn, enemy_spawn, Vector2i(12, 18), Vector2i(71, 65), Vector2i(34, 64), Vector2i(49, 19), Vector2i(30, 10), Vector2i(53, 73)]
	var sw := Vector2i(10, 73) if map_id in MapGenerator.REGIONS else player_spawn
	var ne := Vector2i(73, 10) if map_id in MapGenerator.REGIONS else enemy_spawn
	return [sw, ne, Vector2i(10, 10), Vector2i(73, 73), Vector2i(10, 41), Vector2i(73, 42), Vector2i(41, 10), Vector2i(42, 73)]

func prepare_spawns(seats: Array, map_seed: int, build_nav := true) -> Array[Vector2i]:
	var spots := base_locations()
	var result: Array[Vector2i] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed
	for seat in seats:
		var c: Vector2i = spots[int(seat.spawn)]
		result.append(c)
		if int(seat.spawn) >= 2 and side == W and map_id not in MapGenerator.REGIONS:
			MapGenerator.clear_spawn_zone(self, c)
			var offset := Vector2i(9 if c.x < 42 else -9, 0)
			if map_id == "split_coast": offset = Vector2i(0, -10 if c.y < 42 else 10)
			elif seat.spawn >= 6: offset = Vector2i(0, 9 if c.y < 42 else -9)
			MapGenerator.paint_ore_patch(self, c + offset, 3, GameData.TileType.ORE, rng)
	version += 1
	_nav_version += 1
	_path_cache.clear()
	_water_path_cache.clear()
	_amphib_path_cache.clear()
	_land_regions.clear()
	_walk_regions.clear()
	_water_regions.clear()
	_amphib_regions.clear()
	if build_nav:
		_sync_all_tiles()
		_rebuild_astar()
	return result

func _idx(x: int, y: int) -> int:
	return y * side + x

func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.x < side and c.y >= 0 and c.y < side

func get_tile(c: Vector2i) -> int:
	if c.x < 0 or c.x >= side or c.y < 0 or c.y >= side:
		return GameData.TileType.CLIFF
	return grid[c.y * side + c.x]

func set_tile(c: Vector2i, t: int) -> void:
	if c.x < 0 or c.x >= side or c.y < 0 or c.y >= side:
		return
	var idx := c.y * side + c.x
	var prev := grid[idx]
	var water_changed := (prev == GameData.TileType.WATER) != (t == GameData.TileType.WATER)
	if water_changed:
		_water_regions.clear()
		_amphib_regions.clear()
	if (SPEED[prev] > 0.0) != (SPEED[t] > 0.0):
		_land_regions.clear()
		_walk_regions.clear()
		_amphib_regions.clear()
	if _path_cost(prev) != _path_cost(t) or water_changed:
		_nav_version += 1
	grid[idx] = t
	cleared_plants.erase(c)
	version += 1
	if astar.region.size != Vector2i.ZERO:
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
	if tile_layer != null and t in [GameData.TileType.ORE, GameData.TileType.GEM]: _update_stock(c)

func _update_stock(c: Vector2i) -> void:
	if not _stock_dirty:
		_stock_dirty = true
		_upload_stock.call_deferred()
	_ore_stock.set_pixelv(c, Color(float(ore_amounts[c]) / (12.0 if get_tile(c) == GameData.TileType.GEM else 14.0), 0, 0))

func _upload_stock() -> void:
	_stock_texture.update(_ore_stock)
	_stock_dirty = false

func reflected_light(cell: Vector2i) -> Color:
	match get_tile(cell):
		GameData.TileType.SNOW, GameData.TileType.ICE: return ambient * Color(0.97, 1.04, 1.13)
		GameData.TileType.DUNE, GameData.TileType.DIRT: return ambient * Color(1.09, 1.01, 0.91)
		GameData.TileType.GRASS, GameData.TileType.MARSH: return ambient * Color(0.97, 1.045, 0.96)
		GameData.TileType.WATER: return ambient * Color(0.93, 1.01, 1.09)
	return ambient

func is_walkable_xy(x: int, y: int) -> bool:
	if x < 0 or x >= side or y < 0 or y >= side:
		return false
	var idx := y * side + x
	if building_occ[idx] != 0:
		return false
	var t := grid[idx]
	return SPEED[t] > 0.0

func is_walkable_tile(c: Vector2i) -> bool:
	return is_walkable_xy(c.x, c.y)

func _path_cost(t: int) -> float:
	if SPEED[t] == 0.0: return 0.0
	if t == GameData.TileType.ROAD or t == GameData.TileType.BRIDGE: return 0.85
	return 1.0 / SPEED[t]

func is_buildable_tile(c: Vector2i) -> bool:
	if c.x < 0 or c.x >= side or c.y < 0 or c.y >= side:
		return false
	var idx := c.y * side + c.x
	if building_occ[idx] != 0:
		return false
	var t: int = grid[idx]
	return t == GameData.TileType.GRASS or t == GameData.TileType.DIRT or t == GameData.TileType.ROAD or t == GameData.TileType.HIGHLAND

func nearest_buildable(origin: Vector2i, size: Vector2i, radius: int, occupied: Dictionary, mirrored := false) -> Vector2i:
	var keep_roads_clear := map_id in MapGenerator.REGIONS or map_id == "iron_fortress"
	for r in range(radius + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r: continue
				var cell := origin + Vector2i(dx, dy)
				var clear := true
				for y in size.y:
					for x in size.x:
						var tile := cell + Vector2i(x, y)
						if mirrored:
							var opposite := Vector2i.ONE * (side - 1) - tile
							if occupied.has(opposite) or not is_buildable_tile(opposite) or (keep_roads_clear and get_tile(opposite) == GameData.TileType.ROAD):
								clear = false
								break
						if occupied.has(tile) or not is_buildable_tile(tile) or (keep_roads_clear and get_tile(tile) == GameData.TileType.ROAD):
							clear = false
							break
					if not clear: break
				if clear: return cell
	return Vector2i(-1, -1)

func set_building_footprint(origin: Vector2i, size: Vector2i, occupied: bool) -> void:
	_walk_regions.clear()
	_amphib_regions.clear()
	_nav_version += 1
	var val: int = 1 if occupied else 0
	var nav_ready := astar.region.size != Vector2i.ZERO
	for dy in range(size.y):
		for dx in range(size.x):
			var c := Vector2i(origin.x + dx, origin.y + dy)
			if c.x >= 0 and c.x < side and c.y >= 0 and c.y < side:
				building_occ[c.y * side + c.x] = val
				if nav_ready:
					_update_path_cell(c)
	map_changed.emit()

func world_to_cell(pos: Vector2) -> Vector2i:
	return Vector2i(floori(pos.x * INV_TS), floori(pos.y * INV_TS))

func cell_to_world(c: Vector2i) -> Vector2:
	return Vector2((float(c.x) + 0.5) * TS, (float(c.y) + 0.5) * TS)

func get_world_size() -> Vector2:
	return Vector2.ONE * (side * TS)

# Strategic land regions ignore buildings. Logistics needs the actual open routes.
func same_land(a: Vector2i, b: Vector2i) -> bool:
	if a.x < 0 or a.x >= side or a.y < 0 or a.y >= side or b.x < 0 or b.x >= side or b.y < 0 or b.y >= side:
		return false
	if _land_regions.is_empty():
		_land_regions = _build_regions(false)
	var id := _land_regions[a.y * side + a.x]
	return id != 0 and id == _land_regions[b.y * side + b.x]

func can_walk_between(a: Vector2i, b: Vector2i) -> bool:
	if a.x < 0 or a.x >= side or a.y < 0 or a.y >= side or b.x < 0 or b.x >= side or b.y < 0 or b.y >= side:
		return false
	if _walk_regions.is_empty():
		_walk_regions = _build_regions(true)
	var id := _walk_regions[a.y * side + a.x]
	return id != 0 and id == _walk_regions[b.y * side + b.x]

func _build_regions(check_buildings: bool) -> PackedInt32Array:
	var total := side * side
	var regions := PackedInt32Array()
	regions.resize(total)
	regions.fill(0)
	var region := 0
	var pending := PackedInt32Array()
	for i in total:
		if regions[i] != 0: continue
		var gt := grid[i]
		if SPEED[gt] == 0.0: continue
		if check_buildings and building_occ[i] != 0: continue
		region += 1
		regions[i] = region
		pending.clear()
		pending.append(i)
		var head := 0
		while head < pending.size():
			var cell: int = pending[head]
			head += 1
			var cx := cell % side
			# Up
			var n := cell - side
			if n >= 0 and regions[n] == 0:
				var nt := grid[n]
				if SPEED[nt] > 0.0 and (not check_buildings or building_occ[n] == 0):
					regions[n] = region
					pending.append(n)
			# Down
			n = cell + side
			if n < total and regions[n] == 0:
				var nt := grid[n]
				if SPEED[nt] > 0.0 and (not check_buildings or building_occ[n] == 0):
					regions[n] = region
					pending.append(n)
			# Left
			if cx > 0:
				n = cell - 1
				if regions[n] == 0:
					var nt := grid[n]
					if SPEED[nt] > 0.0 and (not check_buildings or building_occ[n] == 0):
						regions[n] = region
						pending.append(n)
			# Right
			if cx < side - 1:
				n = cell + 1
				if regions[n] == 0:
					var nt := grid[n]
					if SPEED[nt] > 0.0 and (not check_buildings or building_occ[n] == 0):
						regions[n] = region
						pending.append(n)
	return regions

func approach_point(from_pos: Vector2, center: Vector2, reach: float, teleport := false) -> Vector2:
	var reach2 := reach * reach
	if from_pos.distance_squared_to(center) <= reach2: return from_pos
	var start := find_nearest_walkable(world_to_cell(from_pos), 4)
	var origin := world_to_cell(center)
	var span := ceili(reach * INV_TS)
	var best := Vector2.INF
	var best_dist := INF
	for y in range(-span, span + 1):
		var cy := origin.y + y
		if cy < 0 or cy >= side: continue
		for x in range(-span, span + 1):
			var cx := origin.x + x
			if not is_walkable_xy(cx, cy): continue
			var point := Vector2((float(cx) + 0.5) * TS, (float(cy) + 0.5) * TS)
			var dist := point.distance_squared_to(center)
			if dist > reach2: continue
			if not teleport:
				if not can_walk_between(start, Vector2i(cx, cy)): continue
				dist = point.distance_squared_to(from_pos)
			if dist < best_dist:
				best = point
				best_dist = dist
	return best

func find_path(from_world: Vector2, to_world: Vector2) -> PackedVector2Array:
	var start_cell := _clamp_cell(world_to_cell(from_world))
	var end_cell := _clamp_cell(world_to_cell(to_world))
	if not is_walkable_tile(start_cell):
		start_cell = find_nearest_walkable(start_cell, 4)
	if not is_walkable_tile(end_cell):
		# Approach a blocked target from the closest usable edge.
		var best := INF
		var center := end_cell
		for r in range(1, 6):
			for y in range(-r, r + 1):
				for x in range(-r, r + 1):
					if maxi(absi(x), absi(y)) != r: continue
					var c := center + Vector2i(x, y)
					if not can_walk_between(start_cell, c): continue
					var wp := cell_to_world(c)
					var score := wp.distance_to(to_world) + wp.distance_to(from_world) * 0.1
					if score < best:
						best = score
						end_cell = c
			if best < INF: break
	if not can_walk_between(start_cell, end_cell): return PackedVector2Array()
	if start_cell == end_cell: return PackedVector2Array([cell_to_world(end_cell)])
	if _path_cache_ver != _nav_version:
		_path_cache.clear()
		_path_cache_ver = _nav_version
	var key: int = (start_cell.y * side + start_cell.x) * grid.size() + end_cell.y * side + end_cell.x
	var cached = _path_cache.get(key)
	if cached != null:
		return (cached as PackedVector2Array).duplicate()
	var res: PackedVector2Array = astar.get_point_path(start_cell, end_cell)
	if _path_cache.size() >= 2048:
		_path_cache.clear()
	_path_cache[key] = res.duplicate()
	return res

# Straighten open stretches only. Keep the planned route on roads, slow terrain
# and at corners where a diagonal would cut through an occupied cell.
func can_straighten_path(start: Vector2, route: PackedVector2Array, first := 0) -> bool:
	for idx in range(first, route.size()):
		if _path_cost(get_tile(world_to_cell(route[idx]))) != 1.0: return false
	var end := route[-1]
	var previous := world_to_cell(start)
	var steps := ceili(start.distance_to(end) * INV_TS * 2.0)
	for i in range(1, steps + 1):
		var cell := world_to_cell(start.lerp(end, float(i) / steps))
		if cell == previous: continue
		if not is_walkable_tile(cell) or _path_cost(get_tile(cell)) != 1.0: return false
		if cell.x != previous.x and cell.y != previous.y:
			if not is_walkable_xy(cell.x, previous.y) or not is_walkable_xy(previous.x, cell.y): return false
		previous = cell
	return true

func find_nearest_walkable(origin: Vector2i, max_radius: int = 6) -> Vector2i:
	if is_walkable_tile(origin):
		return origin
	for r in range(1, max_radius + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var cx := origin.x + dx
				var cy := origin.y + dy
				if is_walkable_xy(cx, cy):
					return Vector2i(cx, cy)
	return origin

func find_nearest_ore_cell(from_world: Vector2, max_dist_tiles: int = 50, require_route := false, claims := {}, danger := Vector2i(-1, -1)) -> Vector2i:
	var best_cell := Vector2i(-1, -1)
	var best_score: float = INF
	var origin := _clamp_cell(world_to_cell(from_world))
	var max_d2 := float(max_dist_tiles * max_dist_tiles)
	for c: Vector2i in ore_amounts:
		var dx := float(c.x - origin.x)
		var dy := float(c.y - origin.y)
		var d2 := dx * dx + dy * dy
		if d2 > max_d2:
			continue
		var dist: float = sqrt(d2)
		var t: int = grid[c.y * side + c.x]
		var weight: float = 0.72 if t == GameData.TileType.GEM else 1.0
		var score: float = dist * weight + float(claims.get(c, 0)) * 2.0
		if danger.x >= 0 and c.distance_squared_to(danger) < 49: score += 30.0
		if score < best_score and (can_walk_between(origin, c) if require_route else same_land(origin, c)):
			best_score = score
			best_cell = c
	return best_cell

func harvest_cell(c: Vector2i) -> int:
	if not ore_amounts.has(c):
		return 0
	var t: int = get_tile(c)
	var val: int = GameData.GEM_UNIT_VALUE if t == GameData.TileType.GEM else GameData.ORE_UNIT_VALUE
	var rem := int(ore_amounts[c]) - 1
	ore_amounts[c] = rem
	if rem > 0 and tile_layer != null:
		_update_stock(c)
	if rem <= 0:
		set_tile(c, GameData.TileType.DIRT)
	return val

func clear_vegetation(c: Vector2i, tile: int) -> void:
	if tile == GameData.TileType.TREE or tile == GameData.TileType.GRASS:
		set_tile(c, GameData.TileType.DIRT)
		tile = GameData.TileType.DIRT
	# City lawns and marsh reeds are painted over existing terrain. Keep its path cost.
	if tile != GameData.TileType.MARSH and not (map_id == "metro" and tile == GameData.TileType.DIRT): return
	if cleared_plants.has(c): return
	cleared_plants[c] = true
	_paint_clearing(c)
	queue_redraw()

func _paint_clearing(c: Vector2i) -> void:
	var detail := _terrain_mask.get_pixelv(c)
	detail.r = 1.0
	_terrain_mask.set_pixelv(c, detail)

func damage_bridge_near(world_pos: Vector2, hit_rad: float, dmg: float) -> void:
	if dmg <= 0.0 or bridges.is_empty():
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
	if bridges.is_empty(): return -1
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
		var st := get_tile(spawner)
		if st != GameData.TileType.ORE and st != GameData.TileType.GEM:
			if building_occ[spawner.y * side + spawner.x] == 0:
				set_tile(spawner, GameData.TileType.ORE)
				ore_amounts[spawner] = 8
				if tile_layer: _update_stock(spawner)
				continue
		var regrown := false
		for dy in range(-2, 3):
			if regrown: break
			for dx in range(-2, 3):
				var c := spawner + Vector2i(dx, dy)
				if in_bounds(c) and building_occ[c.y * side + c.x] == 0:
					if grid[c.y * side + c.x] == GameData.TileType.DIRT and ore_rng.randf() < 0.16:
						set_tile(c, GameData.TileType.ORE)
						ore_amounts[c] = 8
						if tile_layer: _update_stock(c)
						regrown = true
						break

func _clamp_cell(c: Vector2i) -> Vector2i:
	return Vector2i(clampi(c.x, 0, side - 1), clampi(c.y, 0, side - 1))

func has_water() -> bool:
	return grid.has(GameData.TileType.WATER)

func is_dock_shore(origin: Vector2i) -> bool:
	if water_exit(origin).x < 0: return false
	for offset in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
		if get_tile(origin + offset) == GameData.TileType.WATER: return false
	return true

func water_exit(origin: Vector2i) -> Vector2i:
	for delta in WATER_EXIT_OFFSETS:
		var c: Vector2i = origin + delta
		if get_tile(c) == GameData.TileType.WATER: return c
	return Vector2i(-1, -1)

func can_sail_between(a: Vector2i, b: Vector2i, amphibious: bool) -> bool:
	if a.x < 0 or a.x >= side or a.y < 0 or a.y >= side or b.x < 0 or b.x >= side or b.y < 0 or b.y >= side:
		return false
	var regions := _amphib_regions if amphibious else _water_regions
	if regions.is_empty():
		regions = _build_water_regions(amphibious)
		if amphibious:
			_amphib_regions = regions
		else:
			_water_regions = regions
	var id := regions[a.y * side + a.x]
	return id != 0 and id == regions[b.y * side + b.x]

func _build_water_regions(amphibious: bool) -> PackedInt32Array:
	var total := side * side
	var regions := PackedInt32Array()
	regions.resize(total)
	regions.fill(0)
	var region := 0
	var pending := PackedInt32Array()
	var water_tile := GameData.TileType.WATER
	for i in total:
		if regions[i] != 0: continue
		var gt := grid[i]
		if gt != water_tile and not (amphibious and building_occ[i] == 0 and SPEED[gt] > 0.0): continue
		region += 1
		regions[i] = region
		pending.clear()
		pending.append(i)
		var head := 0
		while head < pending.size():
			var cell: int = pending[head]
			head += 1
			var cx := cell % side
			var n := cell - side
			if n >= 0 and regions[n] == 0:
				var nt := grid[n]
				if nt == water_tile or (amphibious and building_occ[n] == 0 and SPEED[nt] > 0.0):
					regions[n] = region
					pending.append(n)
			n = cell + side
			if n < total and regions[n] == 0:
				var nt := grid[n]
				if nt == water_tile or (amphibious and building_occ[n] == 0 and SPEED[nt] > 0.0):
					regions[n] = region
					pending.append(n)
			if cx > 0:
				n = cell - 1
				if regions[n] == 0:
					var nt := grid[n]
					if nt == water_tile or (amphibious and building_occ[n] == 0 and SPEED[nt] > 0.0):
						regions[n] = region
						pending.append(n)
			if cx < side - 1:
				n = cell + 1
				if regions[n] == 0:
					var nt := grid[n]
					if nt == water_tile or (amphibious and building_occ[n] == 0 and SPEED[nt] > 0.0):
						regions[n] = region
						pending.append(n)
	return regions

func water_route(start: Vector2, dest: Vector2, amphibious: bool) -> PackedVector2Array:
	var start_cell := _clamp_cell(world_to_cell(start))
	if not water_passable(start_cell, amphibious):
		return PackedVector2Array()
	var end_cell := _clamp_cell(world_to_cell(dest))
	if start_cell == end_cell:
		return PackedVector2Array([cell_to_world(end_cell)])
	if _water_cache_ver != _nav_version:
		_water_path_cache.clear()
		_amphib_path_cache.clear()
		_water_cache_ver = _nav_version
	var cache := _amphib_path_cache if amphibious else _water_path_cache
	var key: int = (start_cell.y * side + start_cell.x) * grid.size() + end_cell.y * side + end_cell.x
	var cached = cache.get(key)
	if cached != null:
		return (cached as PackedVector2Array).duplicate()
	var graph := amphibious_paths if amphibious else water_paths
	if graph.region.size == Vector2i.ZERO:
		graph.region = Rect2i(0, 0, side, side)
		graph.cell_size = Vector2(TS, TS)
		graph.offset = graph.cell_size * 0.5
		graph.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
		graph.update()
		for y in side:
			for x in side:
				var c := Vector2i(x, y)
				graph.set_point_solid(c, not water_passable(c, amphibious))
	var res: PackedVector2Array = graph.get_point_path(start_cell, end_cell, true)
	if cache.size() >= 1024:
		cache.clear()
	cache[key] = res.duplicate()
	return res

func water_passable(cell: Vector2i, amphibious: bool) -> bool:
	return get_tile(cell) == GameData.TileType.WATER or (amphibious and is_walkable_tile(cell))

func clear_water_line(start: Vector2, end: Vector2, target: EntityBase) -> bool:
	for cell in Geometry2D.bresenham_line(world_to_cell(start), world_to_cell(end)):
		if get_tile(cell) == GameData.TileType.WATER: continue
		if target is Building and target.entity_id == "dock" and Rect2i(target.grid_origin, target.grid_size).has_point(cell): return true
		return false
	return true

func _update_path_cell(c: Vector2i) -> void:
	astar.set_point_solid(c, not is_walkable_tile(c))
	var t := get_tile(c)
	if SPEED[t] > 0.0: astar.set_point_weight_scale(c, _path_cost(t))
	if water_paths.region.size != Vector2i.ZERO:
		water_paths.set_point_solid(c, not water_passable(c, false))
	if amphibious_paths.region.size != Vector2i.ZERO:
		amphibious_paths.set_point_solid(c, not water_passable(c, true))

func _rebuild_astar() -> void:
	_land_regions.clear()
	_walk_regions.clear()
	_water_regions.clear()
	_amphib_regions.clear()
	_nav_version += 1
	_path_cache.clear()
	_water_path_cache.clear()
	_amphib_path_cache.clear()
	_path_cache_ver = _nav_version
	_water_cache_ver = _nav_version
	astar.clear()
	water_paths.clear()
	amphibious_paths.clear()
	astar.region = Rect2i(0, 0, side, side)
	astar.cell_size = Vector2(TS, TS)
	astar.offset = Vector2(TS * 0.5, TS * 0.5)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.update()
	for y in range(side):
		var row := y * side
		for x in range(side):
			var idx := row + x
			var t := grid[idx]
			var walkable := building_occ[idx] == 0 and SPEED[t] > 0.0
			var c := Vector2i(x, y)
			if not walkable:
				astar.set_point_solid(c, true)
			elif t >= GameData.TileType.MARSH or t == GameData.TileType.ROAD or t == GameData.TileType.BRIDGE:
				astar.set_point_weight_scale(c, _path_cost(t))

func _paint_cell(c: Vector2i, t: int) -> void:
	_surface.set_pixelv(c, SURFACE[t])
	_terrain_mask.set_pixelv(c, TERRAIN_MASK[t - GameData.TileType.MARSH] if t >= GameData.TileType.MARSH else Color(0,0,0,0))
	if TILE_TO_COL[t] >= 0:
		_paint_object(c, t)
	else:
		tile_layer.erase_cell(c)

func _paint_object(c: Vector2i, t: int) -> void:
	var variant := absi(hash(c)) % SpriteAtlas.VARIANTS
	if t == GameData.TileType.TREE and map_id in ["mangrove", "oasis"]:
		# Broadleaf variants and their mirrored counterparts in the field atlas.
		variant = 3 + 4 * (variant % 2)
	tile_layer.set_cell(c, 0, Vector2i(TILE_TO_COL[t], variant))

func _sync_all_tiles() -> void:
	if tile_layer == null:
		return
	var palette: Array = GameData.WorldDefs.LANDSCAPES[map_id]
	var terrain := material as ShaderMaterial
	terrain.set_shader_parameter("meadow", palette[0])
	terrain.set_shader_parameter("earth", palette[1])
	terrain.set_shader_parameter("ocean", palette[2])
	terrain.set_shader_parameter("shelf", palette[3])
	var climate: int = MapGenerator.REGIONS.get(map_id, 0)
	if map_id == "polar_sound": climate = MapGenerator.REGIONS.frostfall
	if map_id in ["iron_fortress", "ring_road"]: climate = MapGenerator.REGIONS.sky_pass
	terrain.set_shader_parameter("climate", climate)
	tile_layer.material.set_shader_parameter("climate", climate)
	_terrain_mask.fill(Color(0,0,0,0))
	_streets.visible = map_id == "metro"
	_streets.queue_redraw()
	for deposit: Vector2i in ore_amounts: _update_stock(deposit)
	tile_layer.clear()
	for y in side:
		var row := y * side
		for x in side:
			var t := grid[row + x]
			var c := Vector2i(x, y)
			_surface.set_pixel(x, y, SURFACE[t])
			if t >= GameData.TileType.MARSH:
				_terrain_mask.set_pixel(x, y, TERRAIN_MASK[t - GameData.TileType.MARSH])
			if TILE_TO_COL[t] >= 0: _paint_object(c, t)
	for c: Vector2i in cleared_plants: _paint_clearing(c)
	queue_redraw()

func _draw() -> void:
	if _ground == null: return
	# Collapse all cell changes this frame into a single upload, including bridge repairs.
	_surface.generate_mipmaps()
	_ground.update(_surface)
	_terrain_texture.update(_terrain_mask)
	draw_texture_rect(_ground, Rect2(Vector2.ZERO, get_world_size()), false)

func bridge_span(br: Dictionary, angle: float) -> Rect2:
	var span := Rect2()
	for c: Vector2i in br.cells:
		span = span.expand((cell_to_world(c) - br.center).rotated(-angle))
	return span.grow(TS * 0.5)

func _draw_shore_overlay() -> void:
	# The small river runs diagonally, the large map's crossings run east-west.
	var angle := PI / 4.0 if side == W else 0.0
	var layer := _shore_overlay
	for br in bridges:
		var span := bridge_span(br, angle)
		layer.draw_set_transform(br.center + span.get_center().rotated(angle), angle)
		var half := span.size * 0.5
		var deck := Rect2(-half, span.size)
		if br.intact:
			layer.draw_rect(Rect2(-half + Vector2(4, 9).rotated(-angle), span.size), Color("101b2459"))
			layer.draw_rect(deck, Color("66665d"))
			var road := Rect2(-half.x, -TS * 2, span.size.x, TS * 4)
			layer.draw_rect(road, Color("484c4b"))
			layer.draw_texture_rect(SpriteAtlas.get_terrain_grain(), deck, false, Color("d6cdb51c"))
			for x in range(TS, int(span.size.x), TS):
				layer.draw_line(Vector2(x - half.x, -half.y), Vector2(x - half.x, half.y), Color("1d202342"), 1)
			layer.draw_dashed_line(Vector2(-half.x, 0), Vector2(half.x, 0), Color("f3ce7bce"), 2, 13)
			for y in [-45, -21, 21, 45]:
				layer.draw_line(Vector2(-half.x, y), Vector2(half.x, y), Color("16191623"), 7)
			if br.hp < br.max_hp * 0.75:
				layer.draw_polyline(PackedVector2Array([Vector2(-26,-16), Vector2(-6,4), Vector2(5,-3), Vector2(23,18)]), Color("271f1dd0"), 3)
		for edge: int in [-1, 1]:
			# Concrete abutments remain on both banks when the span is destroyed.
			var bank := Vector2((half.x - 4) * edge, 0)
			var end := Vector2(0, half.y)
			layer.draw_line(bank - end, bank + end, Color("363938"), 11)
			layer.draw_dashed_line(bank - end, bank + end, Color("858372"), 7, 3)
			if not br.intact:
				for i in 5:
					var slab := bank + Vector2(-edge * (26 + i % 3 * 12), half.y * (i - 2) * 0.36)
					var plate := PackedVector2Array([slab + Vector2(-13,-6), slab + Vector2(8,-10), slab + Vector2(15,4), slab + Vector2(-7,8)])
					layer.draw_colored_polygon(plate, Color("293c40cb"))
					layer.draw_line(plate[0], plate[1], Color("9e9f8a"), 3)
					layer.draw_arc(slab, 17, 0.3, 2.7, 10, Color("bfeaf299"), 1.6)
				for y in range(9, int(span.size.y), 18):
					var base := bank + Vector2(0, y - half.y)
					var tip := base + Vector2(-edge * (8 + hash(y * edge) % 24), 5)
					layer.draw_line(base, tip, Color("302e2b"), 8)
					layer.draw_line(base, tip, Color("986849"), 3)
					layer.draw_line(base, base.lerp(tip, 0.47), Color("585650"), 15)
				continue
			var rail: float = (half.y - 4) * edge
			var a := Vector2(-half.x, rail)
			var b := Vector2(half.x, rail)
			layer.draw_line(a + Vector2.DOWN * 5, b + Vector2.DOWN * 5, Color("252d30"), 9)
			layer.draw_line(a, b, Color("363c3e"), 8)
			layer.draw_dashed_line(a, b, Color("d6a147"), 6, 9)
			layer.draw_line(a + Vector2.UP * 4, b + Vector2.UP * 4, Color("c5c4ab"), 2)
			for x in range(8, int(span.size.x), TS):
				var post := a + Vector2(x, -4)
				layer.draw_rect(Rect2(post - Vector2(4, 4), Vector2(9, 12)), Color("242d32"))
				layer.draw_rect(Rect2(post - Vector2(3, 5), Vector2(7, 6)), Color("b2b3a4"))
			layer.draw_line(Vector2(-half.x, edge * TS * 2), Vector2(half.x, edge * TS * 2), Color("d9d2bca6"), 2)

# Street furniture is anchored on the sidewalk so it never blocks navigation.
func _street_corner(block: int) -> Vector2:
	return (Vector2.ONE * (side * 0.5 + 1.85) + Vector2(block % 4 - 2, block / 4 - 2) * (side / 8.4)) * TS

func damage_district(center: Vector2, radius: float, fx: ProjectileFX) -> void:
	for block in 16:
		var p := _street_corner(block)
		if p.distance_squared_to(center) > (radius + 95) ** 2 or not is_walkable_tile(world_to_cell(p)): continue
		var fence := p + Vector2(clampf(center.x - p.x, 14, 84), 7)
		var anchors := [p, fence, p + Vector2(40, 38)]
		for i in (2 + (block % 4 + block / 4) % 2):
			var bit := 1 << (block * 3 + i)
			if broken_props & bit or center.distance_to(anchors[i]) > radius + (16 if i == 2 else 6): continue
			broken_props |= bit
			fx._spawn_shards(anchors[i], center.angle_to_point(anchors[i]), ProjectileFX.Fragment.STEEL if i == 1 else ProjectileFX.Fragment.GLASS)
			if i == 2: fx._spawn_burst(anchors[i], 58, 0.55, false, true)
			_streets.queue_redraw()

func _draw_district() -> void:
	var pen := _streets
	var steel := Color("45505a")
	var asphalt := Color("282e32")
	for block in 16:
		var p := _street_corner(block)
		if not is_walkable_tile(world_to_cell(p)): continue
		var broken := broken_props >> (block * 3)
		if broken & 1:
			pen.draw_line(p, p + Vector2(-24, 11), steel, 4)
		else:
			pen.draw_line(p, p + Vector2(22, 13), Color("0b151c5a"), 3)
			pen.draw_rect(Rect2(p - Vector2(4, 5), Vector2(8, 8)), asphalt)
			pen.draw_line(p, p + Vector2.UP * 36, steel, 4)
			pen.draw_line(p - Vector2(1,0), p - Vector2(1,36), Color("a3aeae"), 1)
			pen.draw_line(p - Vector2(0,36), p - Vector2(14,33), steel, 3)
			pen.draw_rect(Rect2(p - Vector2(18,35), Vector2(9,5)), Color("ffe09c"))
			pen.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(p - Vector2(30,48), Vector2(32,32)), false, Color("ffcb683f"))
		if broken & 2:
			pen.draw_dashed_line(p + Vector2(14, 10), p + Vector2(83, 8), asphalt, 3, 8)
		else:
			for i in 2:
				var a := p + Vector2(14, 10 - i * 6)
				pen.draw_line(a, a + Vector2(69, 0), steel, 2)
			for i in 6:
				var post := p + Vector2(14 + i * 14, 0)
				pen.draw_line(post, post + Vector2(0, 15), asphalt, 3)
				pen.draw_circle(post, 1.6, Color("f0ae44"))
		if (block % 4 + block / 4) % 2 == 0: continue
		var car := p + Vector2(40, 38)
		if broken & 4:
			pen.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(car - Vector2(30,22), Vector2(60,44)), false, Color("171210ec"))
			for i in 7: pen.draw_rect(Rect2(car + Vector2.from_angle(i * 2.4) * (i * 3), Vector2(6, 4)), asphalt)
		else:
			pen.draw_set_transform(car, 0.14 * (block / 4 - 1))
			pen.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(-24,-10,52,26), false, Color("101419d1"))
			for wheel in [-12, 12]: pen.draw_rect(Rect2(wheel - 3, -8, 7, 18), asphalt)
			pen.draw_rect(Rect2(-19,-9,38,16), Color("844c34"))
			pen.draw_rect(Rect2(-18,-10,34,12), Color("bd8155"))
			pen.draw_rect(Rect2(-13,-12,23,12), Color("23383f"))
			pen.draw_rect(Rect2(-9,-13,13,11), Color("955738"))
			pen.draw_line(Vector2(7,-11), Vector2(4,-5), Color("aac8ca"))
			pen.draw_rect(Rect2(12,-9,6,10), steel)
			pen.draw_set_transform(Vector2.ZERO)
