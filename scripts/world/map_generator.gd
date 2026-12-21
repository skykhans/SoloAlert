extends RefCounted
## Procedural symmetric skirmish map generators for BattleMap.

const T := GameData.TileType
# Climate uniforms used by terrain.gdshader and field_objects.gdshader.
const REGIONS := {"metro":1, "sky_pass":2, "mangrove":3, "oasis":4, "frostfall":5, "caldera":6}

const SEA_BASES := {
	"coral_sea": [Vector2i(28,139), Vector2i(139,28), Vector2i(28,28), Vector2i(139,139),
		Vector2i(25,83), Vector2i(142,84), Vector2i(83,25), Vector2i(84,142)],
	"polar_sound": [Vector2i(27,151), Vector2i(140,16), Vector2i(27,16), Vector2i(140,151),
		Vector2i(27,106), Vector2i(140,61), Vector2i(27,61), Vector2i(140,106)],
}
const LARGE_SITES := {
	"coral_sea": [Vector2i(48,48), Vector2i(119,119), Vector2i(119,48), Vector2i(48,119), Vector2i(83,83)],
	"polar_sound": [Vector2i(68,28), Vector2i(99,139), Vector2i(80,89), Vector2i(87,78), Vector2i(83,83)],
	"split_coast": [Vector2i(38,32), Vector2i(129,135), Vector2i(83,132), Vector2i(84,35), Vector2i(83,83)],
	"tidal_bay": [Vector2i(38,32), Vector2i(129,135), Vector2i(83,132), Vector2i(84,35), Vector2i(83,83)],
}

static func large_bases(id: String) -> Array:
	if id in SEA_BASES: return SEA_BASES[id]
	if id in ["split_coast", "tidal_bay"]:
		return [Vector2i(16,119), Vector2i(151,48), Vector2i(16,48), Vector2i(151,119),
			Vector2i(61,119), Vector2i(106,48), Vector2i(61,48), Vector2i(106,119)]
	var north := 65 if id == "twin_bridges" else 83
	return [Vector2i(19,148), Vector2i(148,19), Vector2i(19,19), Vector2i(148,148),
		Vector2i(19,83), Vector2i(148,84), Vector2i(north,19), Vector2i(167 - north,148)]

static func large_sites(id: String) -> Dictionary:
	var sites: Array = LARGE_SITES.get(id, [Vector2i(55,38), Vector2i(112,129), Vector2i(38,112), Vector2i(129,55), Vector2i(83,67)])
	return {"oil":sites[0], "hospital":sites[1], "depot":sites[2], "outpost":sites[3], "airstrip":sites[4]}

static func generate(map: BattleMap, map_id: String, rng: RandomNumberGenerator) -> void:
	map.grid.fill(GameData.TileType.GRASS)
	_paint_organic_dirt(map, rng)

	if map_id in REGIONS:
		_generate_regions(map, map_id, rng)
		return

	if map.side == BattleMap.LARGE:
		_generate_large(map, map_id, rng)
	else:
		_generate_compact(map, map_id, rng)
	if map_id in ["iron_fortress", "ring_road"]: _plateaus(map)

static func _generate_compact(map: BattleMap, map_id: String, rng: RandomNumberGenerator) -> void:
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

	clear_spawn_zone(map, map.player_spawn)
	clear_spawn_zone(map, map.enemy_spawn)

# Existing land maps keep their passes. Only exposed ground around summits gains height.
static func _plateaus(map: BattleMap) -> void:
	var depth := 3 * (map.side / BattleMap.W)
	for y in range(16, map.side - 16):
		for x in range(16, map.side - 16):
			var cell := Vector2i(x, y)
			if map.get_tile(cell) != T.CLIFF: continue
			for dir: Vector2i in BattleMap.CARDINALS:
				for step in range(1, depth + 1):
					var p := cell + dir * step
					if map.get_tile(p) not in [T.GRASS, T.DIRT]: break
					_raw_set(map, p, T.HIGHLAND)

static func _generate_regions(map: BattleMap, id: String, rng: RandomNumberGenerator) -> void:
	# Shape the battlefield in 84-cell coordinates. Mirror the actual tiles, including
	# vegetation and ore, so a different seed never favours the opposite starting seat.
	var scale := map.side / BattleMap.W
	var edge := Vector2i.ONE * (map.side - 1)
	var phase := rng.randf_range(-PI, PI)
	for y in map.side / 2:
		for x in map.side:
			var p := Vector2i(x, y)
			var q := (Vector2(p) + Vector2.ONE * 0.5) / scale - Vector2(42, 42)
			var fold := sin(q.x * 0.44 + q.y * 0.25 + phase) + 0.5 * sin(q.y * 0.87 - q.x * 0.54)
			var tile := _region_tile(id, q, fold, rng)
			if tile < 0: continue
			_raw_set(map, p, tile)
			_raw_set(map, edge - p, tile)

	var bases := map.base_locations()
	map.player_spawn = bases[0]
	map.enemy_spawn = bases[1]
	for base in bases:
		clear_spawn_zone(map, base)
	for i in range(0, 8, 2):
		var base: Vector2i = bases[i]
		var offset := Vector2i.RIGHT * (11 if scale == 1 else -11)
		if i >= 4:
			offset = Vector2i(6,-10) if i == 4 else Vector2i(10,6)
		_mirror_mine(map, base + offset, 3 + scale, T.ORE, rng)
		if scale == 2:
			_mirror_mine(map, base + (Vector2i(13,0) if i < 4 else -offset), 3, T.ORE, rng)
	var gem := Vector2i(36,36)
	var ore := Vector2i(26,46)
	match id:
		"metro":
			for x in [24,34,44,54]:
				for y in [28,38]:
					var tree := Vector2i(x, y) * scale
					_raw_set(map, tree, T.TREE)
					_raw_set(map, edge - tree, T.TREE)
		"sky_pass": gem = Vector2i(39,35)
		"mangrove":
			gem = Vector2i(37,33)
			ore = Vector2i(25,40)
		"oasis":
			gem = Vector2i(39,37)
			ore = Vector2i(27,44)
		"frostfall": gem = Vector2i(40,32)
		"caldera": ore = Vector2i(19,48)
	_mirror_mine(map, gem * scale, 1 + scale, T.GEM, rng)
	_mirror_mine(map, ore * scale, 3, T.ORE, rng)

static func _mirror_mine(map: BattleMap, center: Vector2i, radius: int, kind: int, rng: RandomNumberGenerator) -> void:
	var edge := Vector2i.ONE * (map.side - 1)
	map.ore_spawners.append(center)
	map.ore_spawners.append(edge - center)
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var d2 := x*x + y*y
			if d2 > radius*radius: continue
			var cell := center + Vector2i(x, y)
			var tile := kind if d2 <= 2 or rng.randf() < 0.72 else T.DIRT
			if map.get_tile(cell) == T.ROAD: continue
			_raw_set(map, cell, tile)
			_raw_set(map, edge - cell, tile)
			if tile == kind:
				map.ore_amounts[cell] = 14 if kind == T.ORE else 12
				map.ore_amounts[edge - cell] = map.ore_amounts[cell]

static func _region_tile(id: String, q: Vector2, fold: float, rng: RandomNumberGenerator) -> int:
	var a := q.abs()
	var radius := q.length()
	match id:
		"metro":
			var street := (q + Vector2(5,5)).posmod(10.0) - Vector2(5,5)
			if (a.x < 21 and a.y < 21 and minf(absf(street.x), absf(street.y)) < 1.0) or minf(a.x, a.y) < 1.0:
				return T.ROAD
			if maxf(a.x, a.y) < 20: return T.DIRT
			if maxf(a.x, a.y) < 25 and minf(a.x, a.y) > 4 and fold > 0.48 and rng.randf() < 0.55: return T.TREE
		"sky_pass":
			var slope := absf(a.x - 14.0 - 4.0 * cos(q.y * 0.22) + fold)
			var gap := minf(a.y, absf(a.y - 18.0))
			if gap < 1.4 and a.x < 29: return T.ROAD
			if slope < 2.6 and gap > 3.0 and a.y < 30: return T.CLIFF
			if slope < 7.2 and a.y < 28 or radius + fold < 9: return T.HIGHLAND
			if a.x > 20 and fold > 0.6 and rng.randf() < 0.64: return T.TREE
		"mangrove":
			var channel := absf(a.x - 12.0 - 5.0 * sin(q.y * 0.29) + fold)
			if absf(a.y - 12) < 1.0 and a.x < 32 or a.x < 1.0: return T.ROAD
			if channel < 2.4 and a.y < 32 and a.y > 3: return T.POOL
			if channel < 6.7 or radius < 7.0 + fold: return T.MARSH
			if fold > 0.54 and rng.randf() < 0.62: return T.TREE
		"oasis":
			var spring := (a - Vector2(14, 11)).length() + fold * 0.73
			if spring < 3.2: return T.POOL
			if spring < 5.4: return T.TREE if rng.randf() < 0.25 else T.GRASS
			if absf(a.x - 5.0 - a.y * 0.5) < 1.1 and a.y < 31: return T.ROAD
			if absf(a.x - 23 - fold) < 2.4 and a.y < 8: return T.CLIFF
			if sin(q.y * 0.48 + q.x * 0.23 + fold * 0.88) > 0.18: return T.DUNE
		"frostfall":
			var bank := absf(q.y - 5.5 * sin(q.x * 0.17) + fold * 0.83)
			if bank < 4: return T.ICE
			if absf(a.x - 11) < 1.0 and a.y < 30: return T.ROAD
			if bank < 7 or fold > 0.55: return T.SNOW
			if a.y < 28 and fold < -0.74 and rng.randf() < 0.74: return T.TREE
		"caldera":
			var rim := absf(radius - 17.5 + 1.7 * fold)
			var pass_width := minf(minf(a.x, a.y), absf(a.x - a.y) * 0.71)
			if pass_width < 1.1 and radius < 31 and radius > 10: return T.ROAD
			if rim < 2.5 and pass_width > 2.8: return T.LAVA
			if rim < 4.4 and pass_width > 4.0: return T.CLIFF
			if radius < 11.0 + fold: return T.HIGHLAND
			if absf(a.x - a.y) < 2.4 + fold and radius > 30 and radius < 39: return T.LAVA
	return -1

static func _generate_large(map: BattleMap, id: String, rng: RandomNumberGenerator) -> void:
	var bases := large_bases(id)
	map.player_spawn = bases[0]
	map.enemy_spawn = bases[1]
	var strait := id in ["split_coast", "tidal_bay"]
	if id in SEA_BASES or strait:
		_generate_ocean(map, id, rng)
	else:
		_generate_inland(map, id, rng)
	# Every starting sector has a safe ore field and a second expansion.
	for i in range(0, 8, 2):
		var c: Vector2i = bases[i]
		var inland := Vector2i.LEFT if c.x < 40 else Vector2i.UP
		if strait: inland = Vector2i.DOWN if c.y > 83 else Vector2i.UP
		var flank := Vector2i(-inland.y, inland.x)
		var mine := c + inland * 10
		if id == "iron_fortress" and i >= 4: mine -= flank * 5
		var woods := c - flank * 9 + inland * 4
		var ridge := c + flank * 10 + inland * 5
		_paint_symmetric_blob(map, woods.x, woods.y, 4, GameData.TileType.TREE, 0.66, rng)
		_paint_symmetric_blob(map, ridge.x, ridge.y, 3, GameData.TileType.CLIFF, 0.84, rng)
		_paint_symmetric_ore(map, mine, 4, GameData.TileType.ORE, rng)
		_paint_symmetric_ore(map, mine + flank * 9, 3, GameData.TileType.ORE, rng)

static func _generate_ocean(map: BattleMap, id: String, rng: RandomNumberGenerator) -> void:
	var centers := [Vector2i(21,21),Vector2i(146,21),Vector2i(15,83),Vector2i(152,84),Vector2i(83,15)]
	# A half turn pairs the shores. Only the surface detail varies with the seed.
	for y in map.side / 2:
		for x in map.side:
			var p := Vector2i(x, y)
			var wave := sin(0.29*x + 0.16*y) + 0.65*sin(0.57*y - 0.19*x) + 0.44*cos(0.72*x - 0.49*y)
			var land := false
			match id:
				"coral_sea":
					var radius := 19.0 + wave * 1.35 + 1.5 * sin(0.22*x - 0.21*y)
					for center: Vector2i in centers:
						if p.distance_squared_to(center) < radius * radius:
							land = true
							break
				"polar_sound":
					land = mini(x, map.side - 1 - x) < 35.0 + 2.7 * sin(0.15*y) + wave
				"split_coast", "tidal_bay":
					land = y < 56.0 + 2.4 * cos(0.13*x) + wave
			if not land:
				_raw_set(map, p, GameData.TileType.WATER)
				_raw_set(map, Vector2i.ONE * (map.side - 1) - p, GameData.TileType.WATER)
	if id == "tidal_bay":
		# The western headland narrows into a causeway with two sheltered coves.
		for y in range(49,119):
			var width := 10 + roundi(2.0 * cos(y * 0.26) + 22.0 * exp(-pow((y - 84.0) / 9.0, 2.0)))
			for x in width:
				_raw_set(map, Vector2i(x,y), GameData.TileType.GRASS)
		_paint_road_line(map, Vector2i(5,27), Vector2i(5,140))
		_paint_circle(map, Vector2i(16,83), 5, GameData.TileType.CLIFF)
		paint_ore_patch(map, Vector2i(24,84), 3, GameData.TileType.GEM, rng)
		for p in [Vector2i(55,74),Vector2i(111,93),Vector2i(135,74)]:
			_paint_circle(map,p,5,GameData.TileType.GRASS)
			_paint_circle(map,p+Vector2i(-2,1),4,GameData.TileType.CLIFF)
	if id == "polar_sound":
		for x in [8,159]: _paint_road_line(map, Vector2i(x,5), Vector2i(x,162))
	var islands: Array = []
	if id in SEA_BASES:
		islands = LARGE_SITES[id].slice(0, 4 if id == "coral_sea" else 2)
	islands.append(Vector2i(83,83))
	for center: Vector2i in islands:
		var r := 10 if id == "polar_sound" else 6
		_paint_circle(map, center, r, GameData.TileType.GRASS)
		_paint_circle(map, center + Vector2i(-4,2), r - 1, GameData.TileType.DIRT)
		paint_ore_patch(map, center + Vector2i(-4,1), 2, GameData.TileType.GEM, rng)
		_paint_circle(map, center + Vector2i(3,-2), 2, GameData.TileType.CLIFF)

static func _generate_inland(map: BattleMap, id: String, rng: RandomNumberGenerator) -> void:
	var middle := Vector2i(83,83)
	match id:
		"twin_bridges":
			for y in map.side:
				var bank := 83 + roundi(8.0 * sin((y - 83.5) * 0.069))
				for x in range(bank - 4, bank + 6):
					_raw_set(map, Vector2i(x,y), GameData.TileType.WATER)
			for y in [41,126]:
				_paint_road_line(map, Vector2i(22,y), Vector2i(145,y))
				_add_bridge(map, Vector2i(84,y), Vector2i(9,3))
			_paint_circle(map, middle, 11, GameData.TileType.GRASS)
		"ring_road":
			for a in [38,129]:
				_paint_road_line(map, Vector2i(a,38), Vector2i(a,129))
				_paint_road_line(map, Vector2i(38,a), Vector2i(129,a))
				for b in [38,129]:
					var peak := Vector2i(57 if a == 38 else 110,57 if b == 38 else 110)
					_paint_circle(map, peak, 13, GameData.TileType.CLIFF)
					for spur in [Vector2i(-9,3),Vector2i(4,-8),Vector2i(8,6)]:
						_paint_circle(map, peak + spur, 7, GameData.TileType.CLIFF)
					paint_ore_patch(map, Vector2i(a, b) + Vector2i(-5 if a == 38 else 5,0), 3, GameData.TileType.ORE, rng)
		"ore_valley":
			for x in [42,125]:
				_paint_road_line(map, Vector2i(x,18), middle)
				_paint_road_line(map, Vector2i(x,149), middle)
				for y in [43,83,124]:
					paint_ore_patch(map, Vector2i(x,y), 6, GameData.TileType.ORE, rng)
			for i in [0,1,2,3]:
				_paint_symmetric_blob(map, 60+i*3, 76+i*5, 6, GameData.TileType.CLIFF, 0.9, rng)
		"iron_fortress":
			for a in [52,115]:
				for j in range(34,134):
					if absi(j-84) < 6 or absi(j-52) < 5 or absi(j-115) < 5: continue
					_paint_circle(map, Vector2i(a,j), 3, GameData.TileType.CLIFF)
					_paint_circle(map, Vector2i(j,a), 3, GameData.TileType.CLIFF)
			_paint_road_line(map, Vector2i(14,84), Vector2i(153,84))
			_paint_road_line(map, Vector2i(84,14), Vector2i(84,153))
	for c in [Vector2i(30,62),Vector2i(69,31),Vector2i(105,67),Vector2i(25,107),Vector2i(98,135)]:
		_paint_symmetric_blob(map,c.x,c.y,5,GameData.TileType.TREE,0.61,rng)
	_paint_symmetric_ore(map, Vector2i(61,65) if id != "ring_road" else Vector2i(60,81), 4, GameData.TileType.ORE, rng)
	paint_ore_patch(map, middle + (Vector2i(0,8) if id == "ore_valley" else Vector2i(4,4)), 5, GameData.TileType.GEM, rng)

static func _add_bridge(map: BattleMap, center: Vector2i, half: Vector2i) -> void:
	var cells: Array[Vector2i] = []
	for dy in range(-half.y,half.y+1):
		for dx in range(-half.x,half.x+1):
			var c := center + Vector2i(dx,dy)
			if map.get_tile(c) == GameData.TileType.WATER:
				_raw_set(map,c,GameData.TileType.BRIDGE)
				cells.append(c)
	var health := 1200.0 * GameData.HEALTH_SCALE
	map.bridges.append({"id":map.bridges.size(), "cells":cells, "hp":health, "max_hp":health,
		"intact":true, "center":map.cell_to_world(center)})

static func _paint_organic_dirt(map: BattleMap, rng: RandomNumberGenerator) -> void:
	for _p in range(176 if map.side == BattleMap.LARGE else 44):
		var cx: int = rng.randi_range(4, map.side - 5)
		var cy: int = rng.randi_range(4, map.side - 5)
		var rad: int = rng.randi_range(2, 5)
		_paint_symmetric_blob(map, cx, cy, rad, GameData.TileType.DIRT, 0.72, rng)

static func _generate_strait(map: BattleMap, rng: RandomNumberGenerator) -> void:
	map.player_spawn = Vector2i(10, 57)
	map.enemy_spawn = Vector2i(73, 26)
	for y in range(35, 49):
		for x in map.side:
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
		for x in range(5, map.side):
			_raw_set(map, Vector2i(x, y), GameData.TileType.WATER)
	_paint_symmetric_ore(map, Vector2i(20, 67), 4, GameData.TileType.ORE, rng)
	_paint_symmetric_ore(map, Vector2i(38, 56), 3, GameData.TileType.GEM, rng)
	_paint_circle(map, Vector2i(43, 41), 5, GameData.TileType.GRASS)
	paint_ore_patch(map, Vector2i(43, 41), 2, GameData.TileType.GEM, rng)

static func _generate_twin_bridges(map: BattleMap, rng: RandomNumberGenerator) -> void:
	map.player_spawn = Vector2i(11, 71)
	map.enemy_spawn = Vector2i(72, 12)

	# Diagonal river dividing bottom-left and top-right
	for y in range(map.side):
		for x in range(map.side):
			var diag: int = x + y - (map.side - 1)
			var wave: int = int(round(sin(float(x - y) * 0.14) * 2.0))
			if absi(diag - wave) <= 2:
				_raw_set(map, Vector2i(x, y), GameData.TileType.WATER)

	# Two wide steel bridges + connecting roads
	for center in [Vector2i(25, 58), Vector2i(58, 25)]:
		_add_bridge(map, center, Vector2i(3,3))
	# Central land island with high-value Gems
	_paint_circle(map, Vector2i(42, 42), 7, GameData.TileType.DIRT)
	_paint_circle(map, Vector2i(42, 42), 5, GameData.TileType.GRASS)
	paint_ore_patch(map, Vector2i(42, 42), 3, GameData.TileType.GEM, rng)

	# Approach each deck perpendicular to the river, then turn toward the island.
	for bridge in map.bridges:
		var c := map.world_to_cell(bridge.center)
		var direction := 1 if c.x < c.y else -1
		var approach := Vector2i(4, 4) * direction
		var bend := Vector2i(4, 7) * direction
		var spawn := map.player_spawn if direction > 0 else map.enemy_spawn
		_paint_road_line(map, spawn, c + bend)
		_paint_road_line(map, c + bend, c + approach)
		_paint_road_line(map, c + approach, c - approach)
		_paint_road_line(map, c - approach, c - bend)
		_paint_road_line(map, c - bend, Vector2i(42, 42) + Vector2i(-5, 2) * direction)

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

	# Two ridges across the advance. The old ridge ran under the diagonal road.
	for y in range(6, map.side - 6):
		for x in range(6, map.side - 6):
			var along := absi(x + y - (map.side - 1))
			var ridge := 19.0 + 2.6 * sin(along * 0.36)
			if absf(absi(x-y) - ridge) < 3.6 and along > 6 and absi(along - 31) > 5 and along < 50:
				_raw_set(map, Vector2i(x, y), T.CLIFF)

	_paint_road_line(map, map.player_spawn, Vector2i(42, 42))
	_paint_road_line(map, Vector2i(42, 42), map.enemy_spawn)
	_paint_road_line(map, Vector2i(18, 65), Vector2i(65, 18))

	_mirror_mine(map, Vector2i(38, 38), 2, T.GEM, rng)
	_mirror_mine(map, Vector2i(21, 69), 4, T.ORE, rng)
	_mirror_mine(map, Vector2i(10, 48), 3, T.GEM, rng)
	_paint_symmetric_blob(map, 22, 51, 3, T.TREE, 0.55, rng)

static func _paint_symmetric_blob(map: BattleMap, cx: int, cy: int, rad: int, tile_type: int, density: float, rng: RandomNumberGenerator) -> void:
	var r2 := rad * rad
	for dy in range(-rad, rad + 1):
		var dy2 := dy * dy
		for dx in range(-rad, rad + 1):
			if dx * dx + dy2 <= r2 and rng.randf() <= density:
				var p1 := Vector2i(cx + dx, cy + dy)
				var p2 := Vector2i(map.side - 1 - p1.x, map.side - 1 - p1.y)
				if map.side == BattleMap.LARGE and map.get_tile(p1) not in [GameData.TileType.GRASS, GameData.TileType.DIRT]: continue
				_raw_set(map, p1, tile_type)
				_raw_set(map, p2, tile_type)

static func _paint_symmetric_ore(map: BattleMap, center: Vector2i, rad: int, tile_type: int, rng: RandomNumberGenerator) -> void:
	paint_ore_patch(map, center, rad, tile_type, rng)
	paint_ore_patch(map, Vector2i(map.side - 1 - center.x, map.side - 1 - center.y), rad, tile_type, rng)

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
					var cur_t: int = map.grid[c.y * map.side + c.x]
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
					var cur: int = map.grid[c.y * map.side + c.x]
					if cur != GameData.TileType.WATER and cur != GameData.TileType.BRIDGE:
						_raw_set(map, c, GameData.TileType.ROAD)

static func clear_spawn_zone(map: BattleMap, center: Vector2i) -> void:
	for dy in range(-7, 8):
		for dx in range(-7, 8):
			var c := center + Vector2i(dx, dy)
			if map.in_bounds(c):
				var cur: int = map.grid[c.y * map.side + c.x]
				if cur != GameData.TileType.ROAD:
					_raw_set(map, c, GameData.TileType.GRASS)
				map.ore_amounts.erase(c)

static func _raw_set(map: BattleMap, c: Vector2i, t: int) -> void:
	if c.x < 0 or c.x >= map.side or c.y < 0 or c.y >= map.side:
		return
	map.grid[c.y * map.side + c.x] = t
	if t != GameData.TileType.ORE and t != GameData.TileType.GEM:
		map.ore_amounts.erase(c)
