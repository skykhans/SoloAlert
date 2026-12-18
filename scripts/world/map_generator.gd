extends RefCounted
## Procedural symmetric skirmish map generators for BattleMap.

const W: int = GameData.MAP_WIDTH
const H: int = GameData.MAP_HEIGHT

static func generate(map: BattleMap, map_id: String, rng: RandomNumberGenerator) -> void:
	map.grid.fill(GameData.TileType.GRASS)
	_paint_organic_dirt(map, rng)

	match map_id:
		"split_coast":
			_generate_strait(map, rng)
		"ring_road":
			_generate_ring(map, rng)
		"tidal_bay":
			_generate_bay(map, rng)
		"twin_bridges":
			_generate_twin_bridges(map, rng)
		"ore_valley":
			_generate_ore_valley(map, rng)
		"iron_fortress":
			_generate_iron_fortress(map, rng)
		_:
			_generate_twin_bridges(map, rng)

	clear_spawn_zone(map, map.player_spawn)
	clear_spawn_zone(map, map.enemy_spawn)

static func _paint_organic_dirt(map: BattleMap, rng: RandomNumberGenerator) -> void:
	for _p in range(44):
		var cx: int = rng.randi_range(4, W - 5)
		var cy: int = rng.randi_range(4, H - 5)
		var rad: int = rng.randi_range(2, 5)
		_paint_symmetric_blob(map, cx, cy, rad, GameData.TileType.DIRT, 0.72, rng)

static func _generate_strait(map: BattleMap, rng: RandomNumberGenerator) -> void:
	map.player_spawn = Vector2i(10, 57)
	map.enemy_spawn = Vector2i(73, 26)
	for y in range(35, 49):
		for x in W:
			_raw_set(map, Vector2i(x, y), GameData.TileType.WATER)
	_paint_symmetric_ore(map, Vector2i(10, 67), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(map, Vector2i(42, 12), 3, GameData.TileType.GEM, rng)
	_paint_symmetric_blob(map, 21, 22, 4, GameData.TileType.TREE, 0.75, rng)
	_paint_symmetric_blob(map, 62, 62, 3, GameData.TileType.CLIFF, 0.85, rng)

static func _generate_ring(map: BattleMap, rng: RandomNumberGenerator) -> void:
	map.player_spawn = Vector2i(10, 73)
	map.enemy_spawn = Vector2i(73, 10)
	for x in [24, 59]:
		_paint_road_line(map, Vector2i(x, 24), Vector2i(x, 59))
		_paint_road_line(map, Vector2i(24, x), Vector2i(59, x))
		for y in [24, 59]:
			var corner := Vector2i(x, y)
			paint_ore_patch(map, corner, 3, GameData.TileType.ORE, rng)
			_paint_circle(map, corner + Vector2i(6 if x == 24 else -6, 6 if y == 24 else -6), 7, GameData.TileType.CLIFF)
	_paint_symmetric_ore(map, Vector2i(10, 63), 4, GameData.TileType.ORE, rng)
	paint_ore_patch(map, Vector2i(42, 42), 4, GameData.TileType.GEM, rng)

static func _generate_bay(map: BattleMap, rng: RandomNumberGenerator) -> void:
	map.player_spawn = Vector2i(12, 62)
	map.enemy_spawn = Vector2i(71, 21)
	for y in range(30, 54):
		for x in range(5, W):
			_raw_set(map, Vector2i(x, y), GameData.TileType.WATER)
	_paint_symmetric_ore(map, Vector2i(20, 67), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(map, Vector2i(38, 56), 3, GameData.TileType.GEM, rng)
	_paint_circle(map, Vector2i(43, 41), 5, GameData.TileType.GRASS)
	paint_ore_patch(map, Vector2i(43, 41), 2, GameData.TileType.GEM, rng)

static func _generate_twin_bridges(map: BattleMap, rng: RandomNumberGenerator) -> void:
	map.player_spawn = Vector2i(11, 71)
	map.enemy_spawn = Vector2i(72, 12)

	# Diagonal river dividing bottom-left and top-right
	for y in range(H):
		for x in range(W):
			var diag: int = x + y - (W - 1)
			var wave: int = int(round(sin(float(x - y) * 0.14) * 2.0))
			if absi(diag - wave) <= 2:
				_raw_set(map, Vector2i(x, y), GameData.TileType.WATER)

	# Two wide steel bridges + connecting roads
	var bridge_centers: Array[Vector2i] = [Vector2i(25, 58), Vector2i(58, 25)]
	for b_idx in range(bridge_centers.size()):
		var bc: Vector2i = bridge_centers[b_idx]
		var b_cells: Array[Vector2i] = []
		for dy in range(-3, 4):
			for dx in range(-3, 4):
				var c: Vector2i = bc + Vector2i(dx, dy)
				if map.in_bounds(c) and map.get_tile(c) == GameData.TileType.WATER:
					_raw_set(map, c, GameData.TileType.BRIDGE)
					b_cells.append(c)
		if not b_cells.is_empty():
			map.bridges.append({
				"id": b_idx,
				"cells": b_cells,
				"hp": 1200.0,
				"max_hp": 1200.0,
				"intact": true,
				"center": map.cell_to_world(bc),
			})
	# Central land island with high-value Gems
	_paint_circle(map, Vector2i(42, 42), 7, GameData.TileType.DIRT)
	_paint_circle(map, Vector2i(42, 42), 5, GameData.TileType.GRASS)
	paint_ore_patch(map, Vector2i(42, 42), 3, GameData.TileType.GEM, rng)

	# Connecting roads
	_paint_road_line(map, map.player_spawn, Vector2i(25, 58))
	_paint_road_line(map, Vector2i(25, 58), Vector2i(42, 42))
	_paint_road_line(map, Vector2i(42, 42), Vector2i(58, 25))
	_paint_road_line(map, Vector2i(58, 25), map.enemy_spawn)

	# Symmetric starter ore & expansion ore
	_paint_symmetric_ore(map, Vector2i(19, 73), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(map, Vector2i(9, 55), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(map, Vector2i(32, 74), 3, GameData.TileType.GEM, rng)

	# Pine forests & cliffs for tactical flanks
	_paint_symmetric_blob(map, 8, 32, 4, GameData.TileType.CLIFF, 0.85, rng)
	_paint_symmetric_blob(map, 20, 44, 3, GameData.TileType.TREE, 0.65, rng)
	_paint_symmetric_blob(map, 34, 58, 3, GameData.TileType.TREE, 0.55, rng)

static func _generate_ore_valley(map: BattleMap, rng: RandomNumberGenerator) -> void:
	map.player_spawn = Vector2i(12, 68)
	map.enemy_spawn = Vector2i(71, 15)

	_paint_symmetric_blob(map, 28, 36, 5, GameData.TileType.CLIFF, 0.85, rng)
	_paint_symmetric_blob(map, 14, 36, 4, GameData.TileType.TREE, 0.62, rng)
	_paint_symmetric_blob(map, 42, 68, 4, GameData.TileType.TREE, 0.62, rng)

	_paint_road_line(map, map.player_spawn, Vector2i(42, 42))
	_paint_road_line(map, Vector2i(42, 42), map.enemy_spawn)

	paint_ore_patch(map, Vector2i(42, 42), 4, GameData.TileType.GEM, rng)
	_paint_symmetric_ore(map, Vector2i(20, 62), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(map, Vector2i(22, 74), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(map, Vector2i(58, 60), 4, GameData.TileType.ORE, rng)

static func _generate_iron_fortress(map: BattleMap, rng: RandomNumberGenerator) -> void:
	map.player_spawn = Vector2i(11, 71)
	map.enemy_spawn = Vector2i(72, 12)

	for y in range(6, H - 6):
		for x in range(6, W - 6):
			var diag: int = x + y - (W - 1)
			if absi(diag) <= 2:
				var d_mid: int = absi(x - 42)
				var d_top: int = absi(x - 18)
				var d_bot: int = absi(x - 65)
				if d_mid > 5 and d_top > 4 and d_bot > 4:
					_raw_set(map, Vector2i(x, y), GameData.TileType.CLIFF)

	_paint_road_line(map, map.player_spawn, Vector2i(42, 42))
	_paint_road_line(map, Vector2i(42, 42), map.enemy_spawn)
	_paint_road_line(map, Vector2i(18, 65), Vector2i(65, 18))

	paint_ore_patch(map, Vector2i(42, 42), 3, GameData.TileType.GEM, rng)
	_paint_symmetric_ore(map, Vector2i(18, 66), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(map, Vector2i(10, 48), 3, GameData.TileType.GEM, rng)
	_paint_symmetric_blob(map, 28, 56, 3, GameData.TileType.TREE, 0.55, rng)

static func _paint_symmetric_blob(map: BattleMap, cx: int, cy: int, rad: int, tile_type: int, density: float, rng: RandomNumberGenerator) -> void:
	var r2 := rad * rad
	for dy in range(-rad, rad + 1):
		var dy2 := dy * dy
		for dx in range(-rad, rad + 1):
			if dx * dx + dy2 <= r2 and rng.randf() <= density:
				var p1 := Vector2i(cx + dx, cy + dy)
				var p2 := Vector2i(W - 1 - p1.x, H - 1 - p1.y)
				_raw_set(map, p1, tile_type)
				_raw_set(map, p2, tile_type)

static func _paint_symmetric_ore(map: BattleMap, center: Vector2i, rad: int, tile_type: int, rng: RandomNumberGenerator) -> void:
	paint_ore_patch(map, center, rad, tile_type, rng)
	paint_ore_patch(map, Vector2i(W - 1 - center.x, H - 1 - center.y), rad, tile_type, rng)

static func paint_ore_patch(map: BattleMap, center: Vector2i, rad: int, tile_type: int, rng: RandomNumberGenerator) -> void:
	map.ore_spawners.append(center)
	var r2 := rad * rad
	for dy in range(-rad, rad + 1):
		var dy2 := dy * dy
		for dx in range(-rad, rad + 1):
			var d2: int = dx * dx + dy2
			if d2 <= r2 and (d2 <= 2 or rng.randf() < 0.72):
				var c := center + Vector2i(dx, dy)
				if map.in_bounds(c):
					var cur_t: int = map.grid[c.y * W + c.x]
					if cur_t == GameData.TileType.GRASS or cur_t == GameData.TileType.DIRT:
						_raw_set(map, c, tile_type)
						map.ore_amounts[c] = 14 if tile_type == GameData.TileType.ORE else 12

static func _paint_circle(map: BattleMap, center: Vector2i, rad: int, tile_type: int) -> void:
	var r2 := rad * rad
	for dy in range(-rad, rad + 1):
		var dy2 := dy * dy
		for dx in range(-rad, rad + 1):
			if dx * dx + dy2 <= r2:
				_raw_set(map, center + Vector2i(dx, dy), tile_type)

static func _paint_road_line(map: BattleMap, a: Vector2i, b: Vector2i) -> void:
	var steps: int = maxi(absi(b.x - a.x), absi(b.y - a.y))
	if steps <= 0:
		return
	var inv_steps := 1.0 / float(steps)
	for i in range(steps + 1):
		var t: float = float(i) * inv_steps
		var p := Vector2i(int(round(lerpf(a.x, b.x, t))), int(round(lerpf(a.y, b.y, t))))
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var c := p + Vector2i(dx, dy)
				if map.in_bounds(c):
					var cur: int = map.grid[c.y * W + c.x]
					if cur != GameData.TileType.WATER and cur != GameData.TileType.BRIDGE:
						_raw_set(map, c, GameData.TileType.ROAD)

static func clear_spawn_zone(map: BattleMap, center: Vector2i) -> void:
	for dy in range(-7, 8):
		for dx in range(-7, 8):
			var c := center + Vector2i(dx, dy)
			if map.in_bounds(c):
				var cur: int = map.grid[c.y * W + c.x]
				if cur != GameData.TileType.ROAD:
					_raw_set(map, c, GameData.TileType.GRASS)
				map.ore_amounts.erase(c)

static func _raw_set(map: BattleMap, c: Vector2i, t: int) -> void:
	if c.x < 0 or c.x >= W or c.y < 0 or c.y >= H:
		return
	map.grid[c.y * W + c.x] = t
	if t != GameData.TileType.ORE and t != GameData.TileType.GEM:
		map.ore_amounts.erase(c)
