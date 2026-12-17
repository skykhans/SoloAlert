extends Node
## Generates crisp procedural top-down pixel/tactical textures for terrain, buildings, units, and sidebar icons.

const TILE_PX: int = GameData.TILE_SIZE

var tileset: TileSet
var terrain_atlas_tex: Texture2D
var _building_cache: Dictionary = {}
var _unit_hull_cache: Dictionary = {}
var _unit_turret_cache: Dictionary = {}
var _icon_cache: Dictionary = {}
var _misc_cache: Dictionary = {}
var _crest_cache: Dictionary = {}

func _ready() -> void:
	_build_terrain_tileset()
	_build_misc_sprites()
	_build_crests()

func _exit_tree() -> void:
	_building_cache.clear()
	_unit_hull_cache.clear()
	_unit_turret_cache.clear()
	_icon_cache.clear()
	_misc_cache.clear()
	_crest_cache.clear()
	terrain_atlas_tex = null
	tileset = null

func get_faction_crest(faction: String) -> Texture2D:
	return _crest_cache.get(faction, null)

func get_building_texture(building_id: String, faction: String) -> Texture2D:
	var key := building_id + "_" + faction
	if not _building_cache.has(key):
		_building_cache[key] = _generate_building_texture(building_id, faction)
	return _building_cache[key]

func get_unit_hull(unit_id: String, faction: String, black_eagle := false) -> Texture2D:
	var key := unit_id + "_" + faction + ("_black_eagle" if black_eagle else "")
	if not _unit_hull_cache.has(key):
		_unit_hull_cache[key] = _generate_unit_hull(unit_id, faction, black_eagle)
	return _unit_hull_cache[key]

func get_unit_turret(unit_id: String, faction: String, mount := "") -> Texture2D:
	var key := unit_id + "_" + faction + "_" + mount
	if not _unit_turret_cache.has(key):
		_unit_turret_cache[key] = _generate_unit_turret(unit_id, faction, mount)
	return _unit_turret_cache[key]

func get_icon(item_id: String, faction: String, country := "") -> Texture2D:
	var black_eagle := item_id == "wing" and country == "韩国"
	var key := item_id + "_" + faction + ("_black_eagle" if black_eagle else "")
	if _icon_cache.has(key):
		return _icon_cache[key]
	var tex: Texture2D
	var bg_top := Color(0.11, 0.20, 0.34) if faction == "allied" else Color(0.28, 0.11, 0.11)
	var bg_bot := Color(0.06, 0.09, 0.14) if faction == "allied" else Color(0.10, 0.06, 0.07)
	if GameData.BUILDINGS.has(item_id):
		tex = _make_cameo_icon(get_building_texture(item_id, faction), null, bg_top, bg_bot, _faction_accent(faction))
	elif GameData.UNITS.has(item_id):
		var hull := get_unit_hull(item_id, faction, black_eagle)
		var turret := get_unit_turret(item_id, faction)
		tex = _make_cameo_icon(hull, turret, bg_top, bg_bot, _faction_accent(faction))
	else:
		tex = _make_solid_tex(92, 54, Color(0.2, 0.2, 0.2))
	_icon_cache[key] = tex
	return tex

func get_misc(name_key: String) -> Texture2D:
	return _misc_cache.get(name_key, null)

func _faction_color(faction: String) -> Color:
	return GameData.FACTIONS.get(faction, GameData.FACTIONS["allied"])["color"]

func _faction_accent(faction: String) -> Color:
	return GameData.FACTIONS.get(faction, GameData.FACTIONS["allied"])["accent"]

# -----------------------------------------------------------------------------
# Terrain TileSet Builder
# -----------------------------------------------------------------------------
func _build_terrain_tileset() -> void:
	var tile_count: int = 9
	var atlas_img := Image.create(tile_count * TILE_PX, TILE_PX, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261216

	for t_idx in range(tile_count):
		var tile := Image.create(TILE_PX, TILE_PX, false, Image.FORMAT_RGBA8)
		_paint_terrain_tile(tile, t_idx, rng)
		atlas_img.blit_rect(tile, Rect2i(0, 0, TILE_PX, TILE_PX), Vector2i(t_idx * TILE_PX, 0))

	terrain_atlas_tex = ImageTexture.create_from_image(atlas_img)
	var source := TileSetAtlasSource.new()
	source.texture = terrain_atlas_tex
	source.texture_region_size = Vector2i(TILE_PX, TILE_PX)
	for t_idx in range(tile_count):
		source.create_tile(Vector2i(t_idx, 0))

	tileset = TileSet.new()
	tileset.tile_size = Vector2i(TILE_PX, TILE_PX)
	tileset.add_source(source, 0)

func _paint_terrain_tile(img: Image, tile_type: int, rng: RandomNumberGenerator) -> void:
	match tile_type:
		GameData.TileType.GRASS:
			img.fill(Color(0.17, 0.28, 0.14))
			for _i in range(42):
				var x: int = rng.randi_range(0, 31)
				var y: int = rng.randi_range(0, 31)
				var c := Color(0.21, 0.34, 0.16) if rng.randf() > 0.45 else Color(0.13, 0.22, 0.11)
				img.set_pixel(x, y, c)
		GameData.TileType.DIRT:
			img.fill(Color(0.32, 0.27, 0.19))
			for _i in range(45):
				var x: int = rng.randi_range(0, 31)
				var y: int = rng.randi_range(0, 31)
				var c := Color(0.38, 0.32, 0.22) if rng.randf() > 0.5 else Color(0.25, 0.21, 0.15)
				img.set_pixel(x, y, c)
		GameData.TileType.ROAD:
			img.fill(Color(0.22, 0.24, 0.27))
			_fill_rect(img, 0, 0, 32, 2, Color(0.31, 0.33, 0.36))
			_fill_rect(img, 0, 30, 32, 2, Color(0.15, 0.16, 0.19))
			for _i in range(28):
				img.set_pixel(rng.randi_range(0, 31), rng.randi_range(2, 29), Color(0.26, 0.28, 0.31))
			_fill_rect(img, 4, 15, 8, 2, Color(0.55, 0.54, 0.42, 0.7))
			_fill_rect(img, 20, 15, 8, 2, Color(0.55, 0.54, 0.42, 0.7))
		GameData.TileType.WATER:
			img.fill(Color(0.08, 0.22, 0.39))
			for y in range(0, 32, 6):
				for x in range(32):
					if ((x + y) % 11) < 5:
						img.set_pixel(x, y, Color(0.14, 0.34, 0.55))
					if ((x * 3 + y) % 17) == 0:
						img.set_pixel(x, y, Color(0.28, 0.54, 0.75))
		GameData.TileType.BRIDGE:
			img.fill(Color(0.29, 0.31, 0.35))
			for x in range(0, 32, 8):
				_fill_rect(img, x, 2, 1, 28, Color(0.19, 0.21, 0.24))
				_fill_rect(img, x + 1, 2, 1, 28, Color(0.38, 0.41, 0.46))
			_fill_rect(img, 0, 0, 32, 3, Color(0.45, 0.38, 0.16))
			_fill_rect(img, 0, 29, 32, 3, Color(0.45, 0.38, 0.16))
			for x in range(0, 32, 6):
				_fill_rect(img, x, 0, 3, 2, Color(0.85, 0.68, 0.18))
				_fill_rect(img, x, 30, 3, 2, Color(0.85, 0.68, 0.18))
		GameData.TileType.CLIFF:
			img.fill(Color(0.25, 0.24, 0.23))
			_fill_rect(img, 1, 1, 30, 26, Color(0.38, 0.36, 0.34))
			_fill_rect(img, 3, 3, 26, 20, Color(0.47, 0.44, 0.41))
			_fill_rect(img, 0, 26, 32, 6, Color(0.16, 0.15, 0.14))
			for _i in range(36):
				var x: int = rng.randi_range(2, 29)
				var y: int = rng.randi_range(2, 26)
				img.set_pixel(x, y, Color(0.56, 0.52, 0.47) if rng.randf() > 0.5 else Color(0.28, 0.26, 0.24))
		GameData.TileType.ORE:
			_paint_terrain_tile(img, GameData.TileType.DIRT, rng)
			for _c in range(9):
				var cx: int = rng.randi_range(5, 26)
				var cy: int = rng.randi_range(5, 26)
				_fill_circle(img, cx, cy, 3, Color(0.74, 0.52, 0.08))
				_fill_circle(img, cx - 1, cy - 1, 2, Color(0.98, 0.80, 0.20))
				img.set_pixel(cx - 1, cy - 1, Color(1.0, 0.96, 0.65))
		GameData.TileType.GEM:
			_paint_terrain_tile(img, GameData.TileType.DIRT, rng)
			for _c in range(8):
				var cx: int = rng.randi_range(5, 26)
				var cy: int = rng.randi_range(5, 26)
				_fill_circle(img, cx, cy, 3, Color(0.45, 0.12, 0.62))
				_fill_circle(img, cx - 1, cy - 1, 2, Color(0.86, 0.32, 0.98))
				img.set_pixel(cx - 1, cy - 1, Color(0.95, 0.82, 1.0))
		GameData.TileType.TREE:
			_paint_terrain_tile(img, GameData.TileType.GRASS, rng)
			_fill_circle(img, 18, 19, 10, Color(0.06, 0.10, 0.05, 0.75))
			_fill_circle(img, 16, 15, 10, Color(0.09, 0.24, 0.10))
			_fill_circle(img, 15, 13, 7, Color(0.13, 0.34, 0.13))
			_fill_circle(img, 14, 11, 4, Color(0.21, 0.45, 0.18))

func _build_misc_sprites() -> void:
	# Pine disguise for Mirage Tank
	var tree_img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	_fill_circle(tree_img, 18, 19, 10, Color(0.04, 0.08, 0.04, 0.55))
	_fill_circle(tree_img, 16, 15, 10, Color(0.09, 0.25, 0.10))
	_fill_circle(tree_img, 15, 13, 7, Color(0.14, 0.36, 0.14))
	_fill_circle(tree_img, 14, 11, 4, Color(0.22, 0.48, 0.20))
	_misc_cache["mirage_tree"] = ImageTexture.create_from_image(tree_img)

	# Radar rotating dish overlay
	var dish := Image.create(36, 36, false, Image.FORMAT_RGBA8)
	_fill_circle(dish, 18, 18, 12, Color(0.65, 0.70, 0.76, 0.0))
	_fill_rect(dish, 8, 12, 20, 12, Color(0.72, 0.76, 0.82))
	_fill_rect(dish, 10, 14, 16, 8, Color(0.45, 0.52, 0.60))
	_fill_rect(dish, 17, 6, 2, 12, Color(0.95, 0.96, 0.98))
	_fill_circle(dish, 18, 6, 2, Color(1.0, 0.35, 0.25))
	_misc_cache["radar_dish"] = ImageTexture.create_from_image(dish)

# -----------------------------------------------------------------------------
# Building Sprite Generator
# -----------------------------------------------------------------------------
func _generate_building_texture(building_id: String, faction: String) -> Texture2D:
	var def: Dictionary = GameData.get_building_def(building_id)
	var grid_size: Vector2i = def.get("size", Vector2i(2, 2))
	var w: int = grid_size.x * TILE_PX
	var h: int = grid_size.y * TILE_PX
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var tc: Color = Color("82949b") if faction == "neutral" else _faction_color(faction)
	var ac: Color = _faction_accent(faction)

	# Concrete base pad
	_fill_rect(img, 1, 1, w - 2, h - 2, Color(0.22, 0.24, 0.27))
	_draw_rect_outline(img, 1, 1, w - 2, h - 2, Color(0.12, 0.13, 0.15))
	_draw_rect_outline(img, 3, 3, w - 6, h - 6, Color(0.30, 0.33, 0.38))

	match building_id:
		"wall":
			for y in [3,12,21]:
				_draw_bevel_rect(img, 2, y, 28, 8, Color("717a84"))
		"ore_purifier":
			_draw_bevel_rect(img, 6, 8, 52, 48, Color("576369"))
			for x in [19, 45]:
				_fill_circle(img, x, 26, 12, Color("26333d"))
				_fill_circle(img, x, 26, 9, Color("bb712f"))
				_fill_circle(img, x - 2, 24, 5, Color("ffd35c"))
				_draw_bevel_rect(img, x - 4, 37, 8, 15, tc)
			_draw_hazard_strip(img, 8, 50, 48, 6)
		"shroud_generator":
			_draw_bevel_rect(img, 9, 9, 46, 46, Color("314c64"))
			for x in [12, 52]:
				for y in [12, 52]:
					_fill_circle(img, x, y, 8, Color("728e9d"))
					_fill_circle(img, x, y, 5, tc)
			for r in [19, 15, 10, 6]:
				_fill_circle(img, 32, 32, r, Color("243148") if r in [19, 10] else Color("73dce2"))
		"sensor":
			_draw_bevel_rect(img, 6, 12, 52, 40, tc.darkened(0.32))
			_fill_circle(img, 32, 32, 23, Color("414653"))
			for r in [19, 13, 7]:
				_fill_circle(img, 32, 32, r, Color("d783e9"))
				_fill_circle(img, 32, 32, r - 2, Color("332645"))
			_fill_rect(img, 31, 10, 3, 44, Color("ede6fc"))
			_fill_circle(img, 32, 32, 5, tc)
		"cloning_center":
			_draw_bevel_rect(img, 6, 6, 52, 52, Color("44525a"))
			for x in [10, 35]:
				_draw_bevel_rect(img, x, 9, 19, 45, tc)
				_draw_bevel_rect(img, x + 2, 15, 15, 32, Color("2bbd93"))
				_fill_circle(img, x + 9, 24, 4, Color("123d43"))
				_fill_rect(img, x + 5, 29, 9, 12, Color("123d43"))
				_fill_rect(img, x + 3, 17, 2, 25, Color("9eefd2"))
		"airstrip":
			_draw_bevel_rect(img, 5, 5, 54, 54, Color("3a4652"))
			for x in [9, 53]:
				_fill_rect(img, x, 9, 2, 46, Color("eeeacb"))
				for y in [10, 26, 42]: _fill_rect(img, x - 2, y, 5, 3, Color("ffb64a"))
			for y in [9, 45]:
				for x in range(18, 48, 6): _fill_rect(img, x, y, 3, 10, Color("d7e3e7"))
			_fill_circle(img, 32, 32, 10, Color("32868f"))
			_fill_rect(img, 23, 31, 18, 3, Color.WHITE)
			_fill_rect(img, 30, 24, 4, 16, Color.WHITE)
			_fill_rect(img, 27, 37, 10, 2, Color.WHITE)
		"dock":
			_draw_bevel_rect(img, 4, 5, 56, 51, Color("164964"))
			for y in range(22, 56, 9): _fill_rect(img, 18, y, 28, 2, Color("30738b"))
			for x in [5, 45]:
				_draw_bevel_rect(img, x, 9, 14, 49, Color("586b7b"))
				_draw_hazard_strip(img, x, 51, 14, 6)
				for y in [20, 33, 44]: _fill_circle(img, x + 7, y, 3, Color("223642"))
			if faction == "soviet":
				_draw_bevel_rect(img, 7, 5, 50, 13, tc)
				for x in [11, 49]:
					_draw_bevel_rect(img, x, 12, 5, 30, Color("d49038"))
					_fill_circle(img, x + 2, 31, 5, Color("323d4a"))
			else:
				_draw_bevel_rect(img, 5, 5, 26, 15, tc)
				_fill_rect(img, 9, 8, 18, 5, Color("ace8ec"))
				_draw_bevel_rect(img, 30, 9, 24, 6, Color("b3c1c6"))
				_fill_rect(img, 35, 14, 3, 16, Color("d4a439"))
				_fill_rect(img, 32, 27, 8, 4, Color("ffe38f"))
		"airfield":
			_draw_bevel_rect(img, 5, 5, w - 10, h - 10, Color("43494f"))
			for x in [7, w - 18]:
				_draw_bevel_rect(img, x, 7, 11, h - 14, tc)
				_draw_hazard_strip(img, x, h - 14, 11, 6)
			for x in [28, 68]:
				for y in [28, 68]:
					_fill_circle(img, x, y, 13, Color("b9b5a0"))
					_fill_circle(img, x, y, 11, Color("505d65"))
					_fill_rect(img, x - 5, y - 1, 11, 3, Color("f5c875"))
					_fill_rect(img, x - 1, y - 5, 3, 11, Color("f5c875"))
			for y in range(9, h - 9, 14):
				_fill_rect(img, w/2 - 2, y, 4, 7, Color.WHITE)
			_draw_bevel_rect(img, 37, 5, 22, 18, Color("7c9199"))
			_fill_rect(img, 40, 8, 16, 5, Color("ace8ec"))
		"outpost", "oil", "hospital", "depot", "service":
			_draw_bevel_rect(img, 5, 8, 54, 48, Color("58636c"))
			_draw_bevel_rect(img, 9, 5, 46, 39, tc)
			for x in [12, 24, 36, 48]: _fill_rect(img,x,47,6,5,Color("1b2735"))
			match building_id:
				"hospital":
					_fill_rect(img, 27, 10, 10, 29, Color.WHITE)
					_fill_rect(img, 17, 20, 30, 9, Color.WHITE)
				"service", "depot":
					_draw_bevel_rect(img, 17, 16, 30, 36, Color("323942"))
					_draw_hazard_strip(img, 17, 12, 30, 6)
					for y in [25,35,45]: _fill_rect(img,20,y,24,2,Color("687e92"))
					if building_id == "depot":
						_fill_circle(img, 32, 27, 12, Color("162f44"))
						for y in [22, 29]:
							_draw_bevel_rect(img, 22, y, 19, 5, Color("d7e5e7"))
							_fill_rect(img, 38, y, 4, 5, Color("e96e41"))
					elif faction == "soviet":
						for x in [11, 46]:
							_draw_bevel_rect(img, x, 12, 7, 31, Color("b67b31"))
							for y in [20, 33]: _fill_rect(img, x, y, 7, 3, Color("333743"))
						_draw_bevel_rect(img, 12, 25, 40, 7, Color("d89c3e"))
						_draw_bevel_rect(img, 27, 23, 10, 11, Color("54413a"))
					else:
						for x in [11, 43]:
							for y in [19, 32]: _draw_bevel_rect(img, x, y, 10, 6, Color("c5d7e4"))
						_fill_rect(img, 29, 20, 6, 18, Color("6dcfe6"))
						_fill_rect(img, 23, 26, 18, 6, Color("6dcfe6"))
				"oil":
					for x in [21, 43]:
						_fill_circle(img, x, 26, 10, Color("2b313b"))
						_fill_circle(img, x, 22, 9, Color("d89734"))
				"outpost":
					for x in [15, 36]: _fill_rect(img,x,18,13,10,Color("202932"))
		"con_yard":
			_draw_bevel_rect(img, 8, 8, w - 16, h - 16, Color(0.36, 0.39, 0.43))
			_draw_bevel_rect(img, 14, 14, 38, 36, Color(0.44, 0.47, 0.52))
			_fill_rect(img, 16, 16, 34, 8, tc)
			# Workshop bay & crane gantry
			_fill_rect(img, 54, 16, 28, 32, Color(0.20, 0.22, 0.26))
			_draw_hazard_strip(img, 54, 48, 28, 5)
			_fill_rect(img, 18, 58, 58, 20, Color(0.28, 0.31, 0.35))
			_fill_rect(img, 24, 62, 46, 12, Color(0.15, 0.18, 0.22))
			_fill_rect(img, 48, 10, 8, 66, Color(0.68, 0.56, 0.16))
			_fill_circle(img, 52, 28, 6, ac)
		"power_plant":
			_draw_bevel_rect(img, 7, 7, w - 14, h - 14, Color(0.33, 0.36, 0.40))
			_fill_rect(img, 9, 9, w - 18, 6, tc)
			if faction == "soviet":
				_fill_circle(img, 32, 32, 17, Color("282b3a"))
				_fill_circle(img, 32, 32, 14, Color("ae5334"))
				_fill_circle(img, 32, 32, 10, Color("3c4e67"))
				for y in [21, 27, 33, 39]:
					_draw_bevel_rect(img, 20, y, 24, 4, Color("de8b46"))
					_fill_rect(img, 25, y, 14, 2, Color("98f5ff"))
				for x in [10, 48]: _draw_bevel_rect(img, x, 19, 6, 25, tc)
			else:
				for x in [21, 43]:
					_fill_circle(img, x, 34, 11, Color(0.24, 0.27, 0.31))
					_fill_circle(img, x, 34, 7, Color(0.12, 0.72, 0.85))
			_fill_rect(img, 14, 48, 36, 6, Color(0.55, 0.60, 0.65))
		"nuclear_reactor":
			_draw_bevel_rect(img, 7, 7, w - 14, h - 14, Color(0.31, 0.34, 0.37))
			_fill_rect(img, 9, 9, w - 18, 7, tc)
			_fill_circle(img, 34, 34, 17, Color(0.24, 0.26, 0.29))
			_fill_circle(img, 34, 34, 11, Color(0.15, 0.88, 0.45))
			_fill_circle(img, 34, 34, 4, Color(0.75, 1.0, 0.80))
			_fill_circle(img, 70, 26, 11, Color(0.22, 0.24, 0.28))
			_fill_circle(img, 70, 26, 6, Color(0.15, 0.88, 0.45))
			_fill_circle(img, 70, 44, 9, Color(0.22, 0.24, 0.28))
			_draw_hazard_strip(img, 10, 50, 76, 4)
		"refinery":
			_draw_bevel_rect(img, 7, 7, w - 14, h - 14, Color(0.35, 0.36, 0.39))
			_fill_rect(img, 9, 9, w - 18, 7, tc)
			# Ore unloading bay
			_fill_rect(img, 12, 22, 34, 32, Color(0.14, 0.15, 0.18))
			_draw_hazard_strip(img, 10, 52, 38, 6)
			# Refining silos & chute
			_fill_circle(img, 60, 28, 10, Color(0.48, 0.50, 0.54))
			_fill_circle(img, 78, 28, 9, Color(0.48, 0.50, 0.54))
			_fill_rect(img, 48, 38, 38, 14, Color(0.56, 0.44, 0.14))
			_fill_circle(img, 60, 28, 4, Color(0.95, 0.78, 0.20))
		"barracks":
			_draw_bevel_rect(img, 7, 7, w - 14, h - 14, Color(0.34, 0.37, 0.42))
			_fill_rect(img, 10, 12, w - 20, 16, tc)
			_fill_rect(img, 12, 30, w - 24, 18, Color(0.26, 0.29, 0.33))
			_fill_rect(img, 24, 46, 16, 12, Color(0.14, 0.16, 0.19))
			_draw_rect_outline(img, 18, 16, 28, 8, ac)
		"war_factory":
			_draw_bevel_rect(img, 7, 7, w - 14, h - 14, Color(0.35, 0.38, 0.42))
			_fill_rect(img, 10, 10, 44, 42, Color(0.42, 0.45, 0.50))
			_fill_rect(img, 12, 12, 40, 8, tc)
			# Vehicle exit ramp
			_fill_rect(img, 54, 14, 32, 38, Color(0.18, 0.20, 0.24))
			_draw_hazard_strip(img, 54, 49, 32, 6)
			_fill_rect(img, 58, 18, 24, 24, Color(0.26, 0.29, 0.34))
			_fill_rect(img, 20, 28, 24, 16, tc.darkened(0.2))
		"radar":
			_draw_bevel_rect(img, 8, 8, w - 16, h - 16, Color(0.31, 0.35, 0.40))
			_fill_rect(img, 10, 10, w - 20, 6, tc)
			_fill_circle(img, 32, 34, 16, Color(0.22, 0.25, 0.29))
			_fill_circle(img, 32, 34, 10, Color(0.15, 0.52, 0.35))
			_fill_circle(img, 32, 34, 4, ac)
		"tech_center":
			_draw_bevel_rect(img, 7, 7, w - 14, h - 14, Color(0.32, 0.36, 0.44))
			_fill_rect(img, 10, 10, w - 20, 8, tc)
			_fill_rect(img, 14, 22, 68, 28, Color(0.18, 0.38, 0.54))
			_fill_circle(img, 48, 36, 13, Color(0.34, 0.78, 0.96))
			_fill_circle(img, 48, 36, 6, Color(0.86, 0.98, 1.0))
			_fill_rect(img, 16, 26, 12, 20, ac)
			_fill_rect(img, 68, 26, 12, 20, ac)
		"pillbox", "sentry_gun":
			_fill_circle(img, 16, 16, 12, Color(0.38, 0.36, 0.28) if building_id == "pillbox" else Color(0.30, 0.33, 0.38))
			_fill_circle(img, 16, 16, 8, tc)
			_fill_circle(img, 16, 16, 4, Color(0.18, 0.20, 0.24))
		"grand_cannon":
			_draw_bevel_rect(img, 4, 4, 56, 56, Color("465363"))
			_fill_circle(img, 32, 32, 25, tc)
			_fill_circle(img, 32, 32, 19, Color("263340"))
			_draw_bevel_rect(img, 18, 20, 28, 24, Color("889baa"))
			for y in [8, 52]: _draw_hazard_strip(img, 22, y, 20, 4)
		"prism_tower":
			_fill_circle(img, 16, 16, 11, Color(0.30, 0.34, 0.42))
			_fill_circle(img, 16, 16, 8, tc)
			_fill_circle(img, 16, 16, 5, Color(0.55, 0.92, 1.0))
			_fill_circle(img, 16, 16, 2, Color(1.0, 1.0, 1.0))
		"tesla_coil":
			_fill_circle(img, 16, 16, 12, Color(0.28, 0.30, 0.35))
			_fill_circle(img, 16, 16, 9, Color(0.55, 0.58, 0.64))
			_fill_circle(img, 16, 16, 6, tc)
			_fill_circle(img, 16, 16, 3, Color(0.65, 0.95, 1.0))
		"patriot":
			_fill_circle(img, 16, 16, 12, Color(0.28, 0.32, 0.38))
			_fill_rect(img, 8, 9, 16, 14, tc)
			_fill_rect(img, 10, 11, 5, 4, Color(0.88, 0.92, 0.98))
			_fill_rect(img, 17, 11, 5, 4, Color(0.88, 0.92, 0.98))
			_fill_rect(img, 10, 17, 5, 4, Color(0.95, 0.35, 0.25))
			_fill_rect(img, 17, 17, 5, 4, Color(0.95, 0.35, 0.25))
		"flak_cannon":
			_fill_circle(img, 16, 16, 12, Color(0.32, 0.30, 0.30))
			_fill_circle(img, 16, 16, 8, tc)
			_fill_circle(img, 16, 16, 4, Color(0.18, 0.19, 0.22))
		"weather_controller":
			_draw_bevel_rect(img, 6, 6, w - 12, h - 12, Color(0.28, 0.33, 0.42))
			_fill_circle(img, 32, 32, 18, tc.darkened(0.2))
			_fill_circle(img, 32, 32, 11, Color(0.35, 0.80, 1.0))
			_fill_circle(img, 14, 14, 4, ac)
			_fill_circle(img, 50, 14, 4, ac)
			_fill_circle(img, 14, 50, 4, ac)
			_fill_circle(img, 50, 50, 4, ac)
		"nuclear_silo":
			_draw_bevel_rect(img, 6, 6, w - 12, h - 12, Color(0.32, 0.31, 0.33))
			_draw_hazard_strip(img, 8, 8, w - 16, 5)
			_fill_circle(img, 32, 34, 18, Color(0.18, 0.20, 0.23))
			_fill_circle(img, 32, 34, 12, tc)
			_fill_circle(img, 32, 34, 6, Color(0.98, 0.82, 0.22))
		"spy_satellite":
			_draw_bevel_rect(img, 6, 6, w - 12, h - 12, Color(0.28, 0.33, 0.40))
			_fill_rect(img, 8, 8, w - 16, 6, tc)
			_fill_circle(img, 32, 34, 16, Color(0.16, 0.28, 0.44))
			_fill_circle(img, 32, 34, 9, Color(0.45, 0.88, 1.0))
			_fill_rect(img, 14, 32, 36, 4, Color(0.85, 0.90, 0.96))
		"chronosphere":
			_draw_bevel_rect(img, 6, 6, w - 12, h - 12, Color(0.24, 0.30, 0.40))
			_fill_circle(img, 32, 32, 20, tc.darkened(0.15))
			_fill_circle(img, 32, 32, 13, Color(0.25, 0.82, 1.0))
			_fill_circle(img, 32, 32, 6, Color(0.90, 0.98, 1.0))
			_draw_rect_outline(img, 10, 10, 44, 44, Color(0.45, 0.92, 1.0))
		"iron_curtain":
			_draw_bevel_rect(img, 6, 6, w - 12, h - 12, Color(0.25, 0.23, 0.26))
			_fill_circle(img, 32, 32, 19, Color(0.42, 0.12, 0.14))
			_fill_circle(img, 32, 32, 12, tc)
			_fill_circle(img, 32, 32, 5, Color(1.0, 0.38, 0.28))
			_draw_hazard_strip(img, 8, 52, w - 16, 4)

	return ImageTexture.create_from_image(img)

# -----------------------------------------------------------------------------
# Unit Hull & Turret Sprite Generators (facing +X / right by default!)
# -----------------------------------------------------------------------------
func _generate_unit_hull(unit_id: String, faction: String, black_eagle: bool) -> Texture2D:
	var tc: Color = _faction_color(faction)
	var ac: Color = _faction_accent(faction)
	var def: Dictionary = GameData.get_unit_def(unit_id)
	var tab: String = def.get("tab", "vehicle")

	if unit_id == "guard_dog":
		var dog := Image.create(24, 24, false, Image.FORMAT_RGBA8)
		_fill_rect(dog, 1, 10, 6, 2, Color("362522"))
		for x in [6, 13]:
			_fill_rect(dog, x, 7, 3, 11, Color("ac7744"))
		_fill_rect(dog, 5, 9, 12, 7, Color("493630"))
		_fill_rect(dog, 12, 8, 3, 9, tc)
		_fill_circle(dog, 17, 12, 4, Color("ba8855"))
		_fill_rect(dog, 18, 11, 5, 3, Color("2c2120"))
		for y in [7, 15]: _fill_rect(dog, 15, y, 3, 3, Color("271e1c"))
		return ImageTexture.create_from_image(dog)
	if tab == "infantry":
		var img := Image.create(24, 24, false, Image.FORMAT_RGBA8)
		# Shadow
		_fill_circle(img, 12, 13, 6, Color(0.0, 0.0, 0.0, 0.38))
		# Shoulders/armor
		var body_col: Color = tc
		if unit_id == "spy":
			body_col = Color("293344")
		elif unit_id == "engineer":
			body_col = Color(0.90, 0.85, 0.72)
		elif unit_id == "tanya":
			body_col = Color(0.22, 0.45, 0.78)
		elif unit_id == "tesla_trooper":
			body_col = Color(0.45, 0.48, 0.54)
		_fill_circle(img, 11, 12, 5, body_col)
		# Helmet/head
		_fill_circle(img, 12, 12, 3, tc.lightened(0.28) if unit_id != "tanya" else Color(0.85, 0.62, 0.35))
		# Weapon barrel facing +X
		if unit_id == "spy":
			_fill_rect(img, 9, 6, 5, 12, Color("111d2b"))
			_fill_rect(img, 14, 9, 2, 6, Color("85cee4"))
			_draw_bevel_rect(img, 8, 17, 8, 4, Color("966744"))
		elif unit_id == "sniper":
			_fill_circle(img, 9, 11, 5, Color("596744"))
			_fill_rect(img, 11, 13, 13, 2, Color("1c2426"))
			_fill_rect(img, 13, 11, 5, 2, Color("87b4c5"))
		elif unit_id == "desolator":
			for y in [5, 15]: _draw_bevel_rect(img, 4, y, 6, 5, Color("8cc839"))
			_fill_rect(img, 12, 10, 10, 4, Color("394330"))
			_fill_rect(img, 19, 10, 3, 4, Color("bcff5b"))
		elif unit_id == "terrorist":
			_draw_bevel_rect(img, 6, 6, 5, 12, Color("ad3f31"))
			_draw_hazard_strip(img, 6, 10, 5, 4)
		elif unit_id == "demolition":
			_draw_bevel_rect(img, 4, 6, 5, 13, Color("c68a36"))
			for y in [7, 11, 15]: _fill_rect(img, 4, y, 5, 2, Color("32333a"))
			_fill_rect(img, 13, 9, 3, 7, Color("394458"))
			_draw_bevel_rect(img, 15, 14, 6, 5, Color("ffb340"))
			_fill_rect(img, 17, 15, 2, 2, Color("ff463b"))
		elif unit_id == "psion":
			_fill_circle(img, 11, 12, 5, Color("35385b"))
			_fill_circle(img, 11, 12, 3, tc)
			_fill_rect(img, 13, 9, 2, 7, Color("d5a9fe"))
			for y in [5, 17]:
				_fill_rect(img, 6, y, 12, 2, Color("484674"))
				_fill_rect(img, 15, y, 4, 2, Color("dbb5ff"))
		elif unit_id == "engineer":
			_fill_rect(img, 14, 10, 5, 4, Color(0.88, 0.72, 0.22)) # toolkit
		elif unit_id == "flak_trooper":
			_fill_rect(img, 8, 7, 13, 3, Color(0.25, 0.28, 0.22))
		elif unit_id == "tesla_trooper":
			_fill_rect(img, 13, 9, 8, 5, Color(0.40, 0.88, 1.0))
		elif unit_id == "sky_trooper":
			# Jetpack wings + thruster glow
			_fill_rect(img, 5, 5, 4, 14, Color(0.65, 0.78, 0.95))
			_fill_circle(img, 5, 8, 2, Color(0.40, 0.92, 1.0))
			_fill_circle(img, 5, 16, 2, Color(0.40, 0.92, 1.0))
			_fill_rect(img, 14, 11, 8, 2, Color(0.22, 0.24, 0.28))
		elif unit_id == "chrono_legion":
			# Chrono backpack + cyan phase cannon
			_fill_rect(img, 6, 7, 4, 10, Color(0.35, 0.86, 1.0))
			_fill_rect(img, 14, 10, 8, 4, Color(0.55, 0.96, 1.0))
		else:
			_fill_rect(img, 14, 11, 7, 2, Color(0.18, 0.19, 0.21))
		return ImageTexture.create_from_image(img)

	if unit_id == "kirov":
		# Iconic giant Soviet Zeppelin (56x34)
		var k_img := Image.create(56, 34, false, Image.FORMAT_RGBA8)
		for py in range(4, 30):
			for px in range(4, 52):
				var nx: float = (float(px) - 28.0) / 23.0
				var ny: float = (float(py) - 17.0) / 11.5
				if nx * nx + ny * ny <= 1.0:
					var shade: float = 1.0 - absf(ny) * 0.35
					var hull_c := Color(0.42 * shade, 0.44 * shade, 0.47 * shade)
					if px > 38:
						hull_c = tc.lightened(0.05) # Red nose
					elif absf(ny) < 0.22:
						hull_c = Color(0.55, 0.57, 0.60)
					k_img.set_pixel(px, py, hull_c)
		# Tail fins & star stripe
		_fill_rect(k_img, 4, 3, 9, 7, tc)
		_fill_rect(k_img, 4, 24, 9, 7, tc)
		_fill_circle(k_img, 24, 17, 5, tc)
		_fill_circle(k_img, 24, 17, 2, Color(0.98, 0.84, 0.24))
		# Gondola shadow
		_fill_rect(k_img, 20, 15, 14, 4, Color(0.20, 0.22, 0.26))
		return ImageTexture.create_from_image(k_img)

	if unit_id == "transport_heli":
		var heli := Image.create(48, 48, false, Image.FORMAT_RGBA8)
		_draw_bevel_rect(heli, 3, 22, 26, 5, tc)
		_fill_rect(heli, 5, 17, 4, 15, Color("bbc9d0"))
		_fill_circle(heli, 33, 24, 9, Color("6c868d"))
		_draw_bevel_rect(heli, 18, 15, 17, 19, tc)
		_fill_rect(heli, 35, 19, 5, 11, Color("213a51"))
		for y in [13, 33]: _draw_bevel_rect(heli, 19, y, 17, 3, Color("4c5964"))
		_fill_rect(heli, 25, 3, 2, 42, Color("d4e7eb"))
		_fill_rect(heli, 5, 23, 42, 2, Color("d4e7eb"))
		_fill_circle(heli, 26, 24, 3, Color("222d35"))
		return ImageTexture.create_from_image(heli)
	if unit_id in ["dolphin", "squid"]:
		var body := Image.create(36, 26, false, Image.FORMAT_RGBA8)
		if unit_id == "dolphin":
			for i in 6:
				_fill_rect(body, 2 + i, 5 + i, 2, 16 - i * 2, Color("589cb5"))
				_fill_rect(body, 16 + i, 3 + i, 2, 20 - i * 2, Color("66bfd0"))
			for i in 5: _fill_rect(body, 6 + i * 3, 12 - i, 22 - i * 3, 2 + i * 2, Color("78bcd1"))
			_fill_rect(body, 22, 11, 12, 4, Color("aedbea"))
			_fill_rect(body, 16, 9, 4, 8, tc)
			_fill_circle(body, 25, 10, 1, Color("142e40"))
		else:
			for y in [4, 10, 16, 22]:
				for x in range(0, 21):
					var offset := roundi(sin(x * 0.4) * 2.0)
					_fill_rect(body, x, roundi(lerpf(y, 12, x / 21.0)) + offset, 2, 2, Color("c78bba"))
			for i in 7: _fill_rect(body, 16 + i * 2, 5 + i, 7, 16 - i * 2, Color("934579"))
			_fill_circle(body, 23, 13, 5, tc)
			for y in [9, 17]: _fill_circle(body, 16, y, 2, Color("f9e5a4"))
		return ImageTexture.create_from_image(body)
	if unit_id in ["aa_cruiser", "submarine", "carrier", "missile_ship"]:
		var ship := Image.create(52, 32, false, Image.FORMAT_RGBA8)
		var width := 6 if unit_id == "submarine" else 10
		for i in width:
			_fill_rect(ship, 3, 16 - i, 47 - i, 2 * i + 1, Color("263f53") if unit_id == "submarine" else Color("637988"))
		_draw_bevel_rect(ship, 11, 12, 15, 9, tc)
		match unit_id:
			"aa_cruiser":
				for x in [27, 34]:
					for y in [10, 16]:
						_draw_bevel_rect(ship, x, y, 6, 5, Color("b8dce8"))
				_fill_circle(ship, 16, 16, 4, Color("dcebed"))
			"submarine":
				_fill_rect(ship, 6, 7, 4, 19, Color("344d5f"))
				_draw_bevel_rect(ship, 17, 14, 14, 5, Color("648798"))
				_fill_rect(ship, 32, 15, 10, 3, Color("87b4c3"))
			"carrier":
				_draw_bevel_rect(ship, 2, 6, 45, 21, Color("424e5e"))
				for x in range(4, 44, 7): _fill_rect(ship, x, 16, 4, 1, Color.WHITE)
				for y in [8, 24]: _fill_rect(ship, 5, y, 39, 1, Color("e8cc76"))
				_draw_bevel_rect(ship, 15, 4, 13, 7, tc)
				_fill_rect(ship, 30, 12, 3, 10, Color("c7e1e8"))
				_fill_rect(ship, 27, 16, 11, 2, Color("c7e1e8"))
			"missile_ship":
				for y in [8, 19]:
					_draw_bevel_rect(ship, 22, y, 19, 6, Color("343f50"))
					_fill_rect(ship, 25, y + 1, 14, 4, Color("ced9db"))
					_fill_rect(ship, 37, y + 1, 4, 4, tc)
		return ImageTexture.create_from_image(ship)

	# Vehicles
	var size: int = 44 if unit_id == "apocalypse_tank" else 36
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var cx: int = size / 2
	var cy: int = size / 2

	# Drop shadow
	_fill_rect(img, 5, 7, size - 10, size - 12, Color(0.0, 0.0, 0.0, 0.35))

	match unit_id:
		"tank_destroyer":
			for y in [6, 24]: _draw_bevel_rect(img, 4, y, 24, 6, Color("30383b"))
			_draw_bevel_rect(img, 5, 10, 22, 16, tc)
			_draw_bevel_rect(img, 11, 12, 13, 12, Color("596c73"))
			_fill_rect(img, 21, 16, 15, 4, Color("c4cdd2"))
		"demo_truck":
			for y in [7, 24]: _fill_rect(img, 5, y, 24, 5, Color("22282e"))
			_draw_bevel_rect(img, 4, 10, 18, 16, Color("99503a"))
			_draw_hazard_strip(img, 5, 15, 16, 6)
			_draw_bevel_rect(img, 22, 11, 10, 14, tc)
			_fill_rect(img, 27, 13, 3, 10, Color("35424e"))
		"wing":
			for i in 13:
				_fill_rect(img, 5 + i, 3 + i, 5, 30 - 2*i, tc)
			_fill_rect(img, 4, 10, 4, 16, Color("93a5ac"))
			_draw_bevel_rect(img, 5, 15, 27, 6, Color("bdcbd0"))
			_fill_rect(img, 22, 16, 6, 4, Color("344a60"))
			if black_eagle:
				for i in 13: _fill_rect(img, 6 + i, 4 + i, 7, 28 - 2*i, Color("263340"))
				_draw_bevel_rect(img, 4, 15, 28, 6, Color("384451"))
				_fill_rect(img, 21, 16, 6, 4, Color("8edaf0"))
				for y in [9, 23]: _fill_rect(img, 4, y, 7, 4, tc)
		"ferry", "cutter":
			for i in 7:
				_fill_rect(img, 2, 10+i, 24+i, 16-2*i, Color("506575"))
			_draw_bevel_rect(img, 5, 12, 18, 12, tc)
			if unit_id == "ferry":
				_draw_hazard_strip(img, 5, 16, 17, 4)
				if faction == "soviet":
					for y in [10, 23]: _draw_bevel_rect(img, 3, y, 24, 4, Color("774641"))
				else:
					for y in [11, 24]: _fill_circle(img, 6, y, 4, Color("a4b6c7"))
			elif faction == "soviet":
				for y in [9, 24]: _draw_bevel_rect(img, 3, y, 16, 4, Color("444352"))
				_fill_circle(img, 9, 18, 4, Color("3a444e"))
			else:
				_fill_rect(img, 4, 13, 5, 10, Color("304051"))
				for y in [14, 19]: _fill_rect(img, 4, y, 4, 3, Color("c4ccd0"))
				_fill_circle(img, 13, 18, 4, Color("d8e5ee"))
		"apocalypse_tank":
			# Dual wide treads
			_fill_rect(img, 4, 5, 36, 8, Color(0.16, 0.17, 0.19))
			_fill_rect(img, 4, 31, 36, 8, Color(0.16, 0.17, 0.19))
			# Heavy armored chassis
			_draw_bevel_rect(img, 6, 10, 32, 24, Color(0.32, 0.34, 0.37))
			_fill_rect(img, 8, 12, 8, 20, tc)
			_fill_rect(img, 28, 13, 8, 18, Color(0.24, 0.26, 0.29))
		"harvester":
			_fill_rect(img, 5, 6, 26, 6, Color(0.16, 0.17, 0.19))
			_fill_rect(img, 5, 24, 26, 6, Color(0.16, 0.17, 0.19))
			_draw_bevel_rect(img, 6, 9, 22, 18, Color(0.68, 0.56, 0.22))
			_fill_rect(img, 8, 12, 10, 12, tc)
			# Front ore scoop
			_fill_rect(img, 27, 8, 6, 20, Color(0.75, 0.78, 0.82))
			_fill_rect(img, 31, 10, 3, 16, Color(0.95, 0.75, 0.20))
		"mcv":
			_fill_rect(img, 4, 5, 28, 6, Color(0.16, 0.17, 0.19))
			_fill_rect(img, 4, 25, 28, 6, Color(0.16, 0.17, 0.19))
			_draw_bevel_rect(img, 5, 8, 26, 20, Color(0.42, 0.45, 0.50))
			_fill_rect(img, 7, 10, 12, 16, tc)
			_fill_rect(img, 22, 11, 7, 14, Color(0.20, 0.35, 0.45))
			if faction == "soviet":
				for y in [9, 20]: _draw_bevel_rect(img, 5, y, 16, 4, Color("ad6549"))
				_fill_rect(img, 11, 13, 5, 7, Color("c9c0b4"))
			else:
				_fill_circle(img, 12, 16, 6, Color("4f5e6c"))
				_fill_circle(img, 12, 16, 4, Color("c1eaff"))
			_draw_hazard_strip(img, 6, 24, 24, 3)
		"v3_launcher":
			_fill_rect(img, 5, 6, 26, 6, Color(0.16, 0.17, 0.19))
			_fill_rect(img, 5, 24, 26, 6, Color(0.16, 0.17, 0.19))
			_draw_bevel_rect(img, 6, 9, 24, 18, Color(0.32, 0.35, 0.38))
			_fill_rect(img, 22, 11, 7, 14, tc)
			# Giant V3 missile pointing forward (+X)
			_fill_rect(img, 5, 14, 22, 8, Color(0.84, 0.86, 0.88))
			_fill_rect(img, 24, 15, 6, 6, Color(0.90, 0.22, 0.20))
			_fill_rect(img, 5, 12, 5, 12, tc)
		"ifv", "flak_track":
			_fill_rect(img, 6, 7, 24, 5, Color(0.16, 0.17, 0.19))
			_fill_rect(img, 6, 24, 24, 5, Color(0.16, 0.17, 0.19))
			_draw_bevel_rect(img, 7, 10, 22, 16, tc.darkened(0.18))
			_fill_rect(img, 22, 12, 6, 12, ac)
		"terror_drone":
			# Spider legs + metallic chassis + glowing red optic
			_fill_rect(img, 8, 6, 20, 3, Color(0.26, 0.28, 0.32))
			_fill_rect(img, 8, 27, 20, 3, Color(0.26, 0.28, 0.32))
			_fill_rect(img, 15, 4, 6, 28, Color(0.32, 0.34, 0.38))
			_fill_circle(img, 18, 18, 7, Color(0.24, 0.26, 0.30))
			_fill_circle(img, 18, 18, 4, tc)
			_fill_circle(img, 21, 18, 2, Color(1.0, 0.22, 0.18))
		_:
			# Grizzly / Rhino / Mirage / Prism / Tesla tank hulls
			_fill_rect(img, 5, 6, 26, 6, Color(0.16, 0.17, 0.19))
			_fill_rect(img, 5, 24, 26, 6, Color(0.16, 0.17, 0.19))
			var base_col := Color(0.36, 0.39, 0.43) if faction == "allied" else Color(0.34, 0.33, 0.32)
			_draw_bevel_rect(img, 6, 9, 24, 18, base_col)
			_fill_rect(img, 8, 11, 7, 14, tc)
			_fill_rect(img, 23, 12, 5, 12, tc.darkened(0.25))

	return ImageTexture.create_from_image(img)

func _generate_unit_turret(unit_id: String, faction: String, mount: String) -> Texture2D:
	var def := GameData.faction_item(GameData.UNITS[unit_id], faction, "")
	if not bool(def.get("has_turret", false)):
		return null
	var tc: Color = _faction_color(faction)
	var ac: Color = _faction_accent(faction)
	var size: int = 44 if unit_id == "apocalypse_tank" else 36
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var cx: int = size / 2
	var cy: int = size / 2

	match unit_id:
		"cutter":
			_fill_circle(img, cx, cy, 5, Color("aabcc5"))
			_fill_circle(img, cx, cy, 3, tc)
			if faction == "soviet":
				for dy in [-3, 2]: _fill_rect(img, cx + 2, cy + dy, 11, 2, Color("212c36"))
			else:
				_fill_rect(img, cx + 2, cy - 1, 14, 3, Color("263b47"))
		"harvester":
			_fill_circle(img, cx, cy, 5, Color("323c48"))
			_fill_circle(img, cx, cy, 3, tc)
			_fill_rect(img, cx + 2, cy - 1, 13, 2, Color("293440"))
			_fill_rect(img, cx + 11, cy - 2, 3, 4, Color("a4afb5"))
		"apocalypse_tank":
			_fill_circle(img, cx, cy, 9, Color(0.38, 0.40, 0.43))
			_fill_circle(img, cx, cy, 6, tc)
			# Twin thick heavy barrels
			_fill_rect(img, cx + 2, cy - 5, 18, 3, Color(0.24, 0.25, 0.28))
			_fill_rect(img, cx + 2, cy + 2, 18, 3, Color(0.24, 0.25, 0.28))
			_fill_rect(img, cx + 18, cy - 5, 3, 3, Color(0.55, 0.57, 0.60))
			_fill_rect(img, cx + 18, cy + 2, 3, 3, Color(0.55, 0.57, 0.60))
		"prism_tank":
			_fill_circle(img, cx, cy, 7, Color(0.38, 0.42, 0.48))
			_fill_circle(img, cx + 3, cy, 5, Color(0.45, 0.90, 1.0))
			_fill_circle(img, cx + 4, cy, 2, Color(1.0, 1.0, 1.0))
			_fill_rect(img, cx + 6, cy - 2, 10, 4, Color(0.65, 0.88, 0.98))
		"tesla_tank":
			_fill_circle(img, cx, cy, 7, Color(0.36, 0.38, 0.44))
			_fill_circle(img, cx, cy, 4, Color(0.35, 0.85, 1.0))
			_fill_rect(img, cx + 3, cy - 4, 12, 2, Color(0.60, 0.92, 1.0))
			_fill_rect(img, cx + 3, cy + 2, 12, 2, Color(0.60, 0.92, 1.0))
		"mirage_tank":
			_fill_circle(img, cx, cy, 6, Color(0.26, 0.36, 0.32))
			_fill_rect(img, cx + 2, cy - 2, 14, 4, Color(0.22, 0.48, 0.42))
			_fill_circle(img, cx + 14, cy, 2, Color(1.0, 0.65, 0.25))
		"ifv":
			_fill_rect(img, cx - 5, cy - 5, 10, 10, Color(0.38, 0.42, 0.48))
			match mount:
				"guard_dog", "spy":
					_fill_rect(img, cx, cy - 3, 12, 6, tc)
					_fill_circle(img, cx - 2, cy, 5, Color("23374c"))
					_fill_circle(img, cx - 2, cy, 3, Color("ffc768") if mount == "guard_dog" else Color("6ce7e9"))
					_fill_rect(img, cx - 2, cy - 6, 1, 7, Color.WHITE)
				"detonate":
					_draw_bevel_rect(img, cx - 5, cy - 5, 11, 11, Color("a93726"))
					for dy in [-3, 0, 3]: _fill_rect(img, cx - 3, cy + dy, 7, 1, Color("ffdb69"))
				"charge":
					_draw_bevel_rect(img, cx - 5, cy - 5, 11, 11, Color("b67f2f"))
					for dy in [-3, 2]:
						_fill_rect(img, cx + 1, cy + dy, 12, 3, Color("353747"))
						_fill_rect(img, cx + 10, cy + dy, 3, 3, Color("ffb340"))
				"control":
					_fill_circle(img, cx, cy, 5, Color("855bc5"))
					for dy in [-5, 3]: _fill_rect(img, cx, cy + dy, 12, 2, Color("d5a9fe"))
					_fill_circle(img, cx + 6, cy, 2, Color.WHITE)
				"repair":
					_fill_rect(img, cx - 4, cy - 4, 8, 8, Color("ffbd43"))
					_fill_rect(img, cx + 3, cy - 1, 9, 3, Color("dee5e9"))
					for dy in [-3, 2]: _fill_rect(img, cx + 10, cy + dy, 5, 2, Color("ffbd43"))
				"bullet":
					_fill_circle(img, cx, cy, 4, tc)
					_fill_rect(img, cx + 2, cy - 1, 14, 2, Color("253947"))
					_fill_rect(img, cx + 12, cy - 2, 3, 4, Color("bac7cd"))
				"sniper":
					_draw_bevel_rect(img, cx - 6, cy - 4, 12, 8, Color("576a49"))
					_fill_rect(img, cx + 3, cy - 1, 15, 2, Color("253947"))
					_fill_rect(img, cx + 2, cy - 4, 6, 2, Color("87b4c5"))
				"flak_trooper":
					_fill_circle(img, cx, cy, 6, Color("404956"))
					for dy in [-4, 2]: _draw_bevel_rect(img, cx, cy + dy, 14, 3, tc)
				"tesla", "chrono_beam", "radiation":
					var glow := Color("62baff") if mount == "tesla" else Color("66ffcd")
					if mount == "radiation": glow = Color("bcff5b")
					_fill_circle(img, cx, cy, 4, glow)
					for dy in [-4, 2]: _fill_rect(img, cx + 2, cy + dy, 10, 2, glow)
					_fill_circle(img, cx + 12, cy, 2, Color.WHITE)
				_:
					_fill_rect(img, cx + 2, cy - 3, 10, 6, tc)
					_fill_rect(img, cx + 10, cy - 2, 3, 4, Color(0.90, 0.35, 0.20))
		"flak_track":
			_fill_circle(img, cx, cy, 6, Color(0.34, 0.36, 0.40))
			_fill_rect(img, cx + 2, cy - 4, 13, 3, Color(0.22, 0.24, 0.26))
			_fill_rect(img, cx + 2, cy + 1, 13, 3, Color(0.22, 0.24, 0.26))
			_fill_circle(img, cx, cy, 3, tc)
		_:
			# Standard tank turret (Grizzly / Rhino)
			_fill_circle(img, cx, cy, 7, Color(0.42, 0.45, 0.49))
			_fill_circle(img, cx, cy, 4, tc)
			_fill_rect(img, cx + 2, cy - 2, 15, 4, Color(0.24, 0.26, 0.29))
			_fill_rect(img, cx + 15, cy - 2, 3, 4, ac)

	return ImageTexture.create_from_image(img)

# -----------------------------------------------------------------------------
# Sidebar Cameo Icon & Faction Crest Generators
# -----------------------------------------------------------------------------
func _make_cameo_icon(base_tex: Texture2D, overlay_tex: Texture2D, bg_top: Color, bg_bot: Color, accent: Color) -> Texture2D:
	var iw: int = 92
	var ih: int = 56
	var out := Image.create(iw, ih, false, Image.FORMAT_RGBA8)

	# Studio gradient + subtle tactical scanlines
	for y in range(ih):
		var t: float = float(y) / float(ih - 1)
		var row_col: Color = bg_top.lerp(bg_bot, t)
		if y % 3 == 0:
			row_col = row_col.darkened(0.08)
		for x in range(iw):
			out.set_pixel(x, y, row_col)

	# Radial studio glow behind subject
	var cx: int = iw / 2
	var cy: int = ih / 2 - 1
	for py in range(maxi(0, cy - 22), mini(ih, cy + 23)):
		for px in range(maxi(0, cx - 28), mini(iw, cx + 29)):
			var d: float = sqrt(float((px - cx) * (px - cx)) * 0.65 + float((py - cy) * (py - cy)))
			if d < 22.0:
				var k: float = (1.0 - d / 22.0) * 0.28
				out.set_pixel(px, py, out.get_pixel(px, py).lerp(accent, k))

	# Metallic frame + top specular rim
	_draw_rect_outline(out, 0, 0, iw, ih, Color(0.32, 0.38, 0.48))
	_fill_rect(out, 1, 1, iw - 2, 2, Color(0.75, 0.82, 0.92, 0.45))

	if base_tex != null:
		var src := base_tex.get_image()
		if overlay_tex != null:
			var ov := overlay_tex.get_image()
			src.blend_rect(ov, Rect2i(0, 0, ov.get_width(), ov.get_height()), Vector2i(0, 0))
		var scale: float = minf(float(iw - 14) / float(src.get_width()), float(ih - 10) / float(src.get_height()))
		var tw: int = maxi(10, int(round(src.get_width() * scale)))
		var th: int = maxi(10, int(round(src.get_height() * scale)))
		src.resize(tw, th, Image.INTERPOLATE_NEAREST)
		var dx: int = (iw - tw) / 2
		var dy: int = (ih - th) / 2
		# Drop shadow
		for py in range(th):
			for px in range(tw):
				if src.get_pixel(px, py).a > 0.3:
					var sx: int = dx + px + 2
					var sy: int = dy + py + 2
					if sx < iw and sy < ih:
						out.set_pixel(sx, sy, out.get_pixel(sx, sy).darkened(0.55))
		out.blend_rect(src, Rect2i(0, 0, tw, th), Vector2i(dx, dy))

	return ImageTexture.create_from_image(out)

func _build_crests() -> void:
	# Allied Eagle Shield Crest (48x48)
	var a_img := Image.create(48, 48, false, Image.FORMAT_RGBA8)
	_fill_circle(a_img, 24, 24, 21, Color(0.10, 0.24, 0.46))
	_fill_circle(a_img, 24, 24, 18, Color(0.18, 0.46, 0.88))
	_fill_circle(a_img, 24, 24, 15, Color(0.08, 0.14, 0.26))
	# Wing bars + shield core
	_fill_rect(a_img, 10, 17, 28, 4, Color(0.62, 0.86, 1.0))
	_fill_rect(a_img, 13, 22, 22, 4, Color(0.42, 0.72, 0.98))
	_fill_rect(a_img, 17, 27, 14, 5, Color(0.95, 0.82, 0.28))
	_fill_circle(a_img, 24, 15, 4, Color(1.0, 0.94, 0.70))
	_crest_cache["allied"] = ImageTexture.create_from_image(a_img)

	# Soviet Red Star Crest (48x48)
	var s_img := Image.create(48, 48, false, Image.FORMAT_RGBA8)
	_fill_circle(s_img, 24, 24, 21, Color(0.42, 0.08, 0.08))
	_fill_circle(s_img, 24, 24, 18, Color(0.86, 0.18, 0.16))
	_fill_circle(s_img, 24, 24, 15, Color(0.18, 0.05, 0.06))
	# 5-point star rasterization
	var pts: Array[Vector2] = []
	for i in range(10):
		var ang: float = -PI * 0.5 + float(i) * PI / 5.0
		var r: float = 13.0 if (i % 2 == 0) else 5.4
		pts.append(Vector2(24.0 + cos(ang) * r, 25.0 + sin(ang) * r))
	for py in range(8, 42):
		for px in range(8, 42):
			if Geometry2D.is_point_in_polygon(Vector2(px + 0.5, py + 0.5), PackedVector2Array(pts)):
				s_img.set_pixel(px, py, Color(0.96, 0.22, 0.18))
	_fill_circle(s_img, 24, 25, 4, Color(0.98, 0.82, 0.22))
	_crest_cache["soviet"] = ImageTexture.create_from_image(s_img)

func _make_solid_tex(w: int, h: int, col: Color) -> Texture2D:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)

# -----------------------------------------------------------------------------
# Low-level Pixel Drawing Helpers
# -----------------------------------------------------------------------------
func _fill_rect(img: Image, x: int, y: int, w: int, h: int, col: Color) -> void:
	var iw: int = img.get_width()
	var ih: int = img.get_height()
	var x0: int = clampi(x, 0, iw)
	var y0: int = clampi(y, 0, ih)
	var x1: int = clampi(x + w, 0, iw)
	var y1: int = clampi(y + h, 0, ih)
	if x1 <= x0 or y1 <= y0:
		return
	img.fill_rect(Rect2i(x0, y0, x1 - x0, y1 - y0), col)

func _draw_rect_outline(img: Image, x: int, y: int, w: int, h: int, col: Color) -> void:
	_fill_rect(img, x, y, w, 1, col)
	_fill_rect(img, x, y + h - 1, w, 1, col)
	_fill_rect(img, x, y, 1, h, col)
	_fill_rect(img, x + w - 1, y, 1, h, col)

func _draw_bevel_rect(img: Image, x: int, y: int, w: int, h: int, col: Color) -> void:
	_fill_rect(img, x, y, w, h, col)
	_fill_rect(img, x, y, w, 2, col.lightened(0.25))
	_fill_rect(img, x, y, 2, h, col.lightened(0.18))
	_fill_rect(img, x, y + h - 2, w, 2, col.darkened(0.32))
	_fill_rect(img, x + w - 2, y, 2, h, col.darkened(0.28))

func _draw_hazard_strip(img: Image, x: int, y: int, w: int, h: int) -> void:
	for px in range(x, x + w):
		for py in range(y, y + h):
			if px >= 0 and px < img.get_width() and py >= 0 and py < img.get_height():
				var stripe: bool = ((px + py) / 4) % 2 == 0
				img.set_pixel(px, py, Color(0.92, 0.72, 0.14) if stripe else Color(0.14, 0.14, 0.16))

func _fill_circle(img: Image, cx: int, cy: int, r: int, col: Color) -> void:
	var iw: int = img.get_width()
	var ih: int = img.get_height()
	var r2: int = r * r
	for py in range(maxi(0, cy - r), mini(ih, cy + r + 1)):
		for px in range(maxi(0, cx - r), mini(iw, cx + r + 1)):
			var dx: int = px - cx
			var dy: int = py - cy
			if dx * dx + dy * dy <= r2:
				img.set_pixel(px, py, col)
