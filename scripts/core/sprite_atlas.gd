extends Node
## Cached battlefield sprites and production icons share the same faction artwork.

const VARIANTS := 8
const TERRAIN_OBJECTS := [GameData.TileType.BRIDGE, GameData.TileType.ORE, GameData.TileType.GEM, GameData.TileType.TREE]
const TILE_PX: int = GameData.TILE_SIZE

var armor_material := ShaderMaterial.new()
var tileset: TileSet
var _building_cache: Dictionary = {}
var _unit_hull_cache: Dictionary = {}
var _unit_turret_cache: Dictionary = {}
var _icon_cache: Dictionary = {}
var _misc_cache: Dictionary = {}
var _crest_cache: Dictionary = {}

func _ready() -> void:
	armor_material.shader = preload("res://art/armor.gdshader")
	_build_terrain_tileset()
	_build_crests()

func _exit_tree() -> void:
	_building_cache.clear()
	_unit_hull_cache.clear()
	_unit_turret_cache.clear()
	_icon_cache.clear()
	_misc_cache.clear()
	_crest_cache.clear()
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
		if item_id in TRUCKS or item_id in TANKS:
			hull = _portrait_frame(hull)
			if item_id in MAIN_TANKS: turret = _portrait_frame(turret)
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
const REGION := Vector2i(64, 64)
const TREE_LIFT := 16

func _build_terrain_tileset() -> void:
	var count := TERRAIN_OBJECTS.size()
	var atlas := Image.create(count * REGION.x, VARIANTS * REGION.y, false, Image.FORMAT_RGBA8)
	var field := ARMOR_FIELD.get_image()
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261216
	for col in count:
		for row in VARIANTS:
			var kind: int = TERRAIN_OBJECTS[col]
			var tile := _terrain_object(field, kind, row, rng)
			var offset := Vector2i(col, row) * REGION + (REGION - tile.get_size()) / 2
			atlas.blit_rect(tile, Rect2i(Vector2i.ZERO, tile.get_size()), offset)
			if kind == GameData.TileType.TREE and row == 0:
				_misc_cache["mirage_tree"] = ImageTexture.create_from_image(tile)

	var source := TileSetAtlasSource.new()
	source.texture = ImageTexture.create_from_image(atlas)
	source.texture_region_size = REGION
	for col in count:
		for row in VARIANTS:
			var coord := Vector2i(col, row)
			source.create_tile(coord)
			if TERRAIN_OBJECTS[col] == GameData.TileType.TREE:
				source.get_tile_data(coord, 0).texture_origin = Vector2i(0, TREE_LIFT)
	tileset = TileSet.new()
	tileset.tile_size = Vector2i(TILE_PX, TILE_PX)
	tileset.add_source(source, 0)

func _terrain_object(field: Image, kind: int, variant: int, rng: RandomNumberGenerator) -> Image:
	if kind == GameData.TileType.BRIDGE:
		var deck := Image.create(TILE_PX, TILE_PX, false, Image.FORMAT_RGBA8)
		deck.fill(Color("424d54"))
		for x in range(0, 32, 8):
			_draw_bevel_rect(deck, x, 1, 8, 30, Color("616c70").darkened(rng.randf_range(0.0, 0.1)))
			for y in [4, 26]: _fill_rect(deck, x + 3, y, 2, 2, Color("273039"))
		return deck

	var tree := kind == GameData.TileType.TREE
	var index := 8 + variant % 4 if tree else (14 if kind == GameData.TileType.GEM else 12) + variant % 2
	var width := rng.randi_range(35, 43) if tree else rng.randi_range(22, 34)
	var height := roundi(width / RTSCamera.DEPTH) if tree else width
	var obj := _cell(field, index, "", width)
	if tree: obj.resize(width, height)
	if variant >= 4: obj.flip_x()
	var tile := Image.create(REGION.x, REGION.y, false, Image.FORMAT_RGBA8)
	var center := Vector2i(32 + rng.randi_range(-3, 3), 32 + rng.randi_range(-3, 3))
	var foot := center + Vector2i(4, int(height * (0.38 if tree else 0.21)))
	for y in range(-7, 8):
		for x in range(-18, 19):
			var density := 1.0 - Vector2(x / 18.0, y / 7.0).length_squared()
			if density > 0: tile.set_pixelv(foot + Vector2i(x,y), Color(0.03, 0.05, 0.06, density * 0.8))
	tile.blend_rect(obj, Rect2i(Vector2i.ZERO, obj.get_size()), center - obj.get_size() / 2)
	return tile

# Each atlas is a four-by-four sheet, ordered left to right.
const INDUSTRY := ["con_yard", "power_plant", "barracks", "refinery",
	"war_factory", "tech_center", "airfield", "radar", "dock", "service", "nuclear_reactor",
	"weather_controller", "nuclear_silo", "ore_purifier", "pillbox", "tesla_coil"]
const FACILITIES := ["outpost", "oil", "hospital", "depot", "airstrip", "spy_satellite",
	"shroud_generator", "sensor", "cloning_center", "sentry_gun", "patriot", "flak_cannon",
	"grand_cannon", "prism_tower", "chronosphere", "iron_curtain"]
const CREW := {"gi":8, "conscript":8, "engineer":9, "tesla_trooper":10, "sky_trooper":11,
	"tanya":12, "sniper":13, "spy":14, "guard_dog":15}
const TRUCKS := ["mcv", "harvester"]
const SPECIALISTS := preload("res://art/specialists.png")
const SUPPORT := ["chrono_legion", "flak_trooper", "desolator", "terrorist", "demolition", "psion",
	"ifv", "flak_track", "tank_destroyer", "demo_truck", "v3_launcher", "terror_drone"]
const SPECIAL_TURRETS := ["apocalypse_tank", "prism_tank", "tesla_tank", "mirage_tank"]
const MAIN_TANKS := ["grizzly_tank", "rhino_tank"]
const TANKS := MAIN_TANKS + SPECIAL_TURRETS
const ARMOR_FIELD := preload("res://art/armor_field.png")
const FIELD_UNITS := preload("res://art/field_units.png")

func _cell(sheet: Image, index: int, faction: String, pixels: int) -> Image:
	var size := Vector2(sheet.get_size()) / 4.0
	var origin := (Vector2(index % 4, index / 4) * size).round()
	var img := sheet.get_region(Rect2i(origin, size.floor()).grow(-2))
	img.convert(Image.FORMAT_RGBA8)
	img.resize(pixels, pixels, Image.INTERPOLATE_LANCZOS)
	# Shift the blue enamel only. Keep the luminance, windows, steel and warning lights.
	if faction == "soviet":
		for y in pixels:
			for x in pixels:
				var c := img.get_pixel(x, y)
				if c.b > c.g * 1.18 and c.b > c.r * 1.35 and c.g < 0.63:
					img.set_pixel(x, y, Color(c.b, c.r, c.r * 0.9, c.a))
	img.fix_alpha_edges()
	return img

func _generate_building_texture(building_id: String, faction: String) -> Texture2D:
	var img: Image
	if building_id == "wall":
		img = Image.create(32, 32, false, Image.FORMAT_RGBA8)
		for y in [3, 12, 21]: _draw_bevel_rect(img, 2, y, 28, 8, Color("717a84"))
	elif building_id in INDUSTRY:
		img = _cell(preload("res://art/industry.png").get_image(), INDUSTRY.find(building_id), faction, 192)
	else:
		img = _cell(preload("res://art/facilities.png").get_image(), FACILITIES.find(building_id), faction, 192)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _portrait_frame(strip: Texture2D) -> ImageTexture:
	return ImageTexture.create_from_image(strip.get_image().get_region(Rect2i(80, 0, 80, 80)))

func _direction_strip(sheet: Image, row: int, faction: String) -> ImageTexture:
	var strip := Image.create(320, 80, false, Image.FORMAT_RGBA8)
	for i in 4:
		var img := _cell(sheet, row * 4 + i, faction, 80)
		strip.blit_rect(img, Rect2i(0, 0, 80, 80), Vector2i(i * 80, 0))
	strip.generate_mipmaps()
	return ImageTexture.create_from_image(strip)

func _generate_unit_hull(unit_id: String, faction: String, black_eagle: bool) -> Texture2D:
	var tc: Color = _faction_color(faction)
	if unit_id in TRUCKS:
		return _direction_strip(FIELD_UNITS.get_image(), TRUCKS.find(unit_id), faction)
	if unit_id in TANKS:
		return _direction_strip(ARMOR_FIELD.get_image(), 0, faction)
	if unit_id in CREW or unit_id in SUPPORT:
		var img: Image
		if unit_id in CREW:
			img = _cell(FIELD_UNITS.get_image(), CREW[unit_id], faction, 64)
		else:
			var size := 64 if GameData.UNITS[unit_id].tab == "infantry" else 36
			if unit_id in ["ifv", "flak_track"]: size = 64
			if unit_id == "terror_drone": size = 25
			img = _cell(SPECIALISTS.get_image(), SUPPORT.find(unit_id), faction, size)
		img.generate_mipmaps()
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
	var size := 36
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)

	# Drop shadow
	_fill_rect(img, 5, 7, size - 10, size - 12, Color(0.0, 0.0, 0.0, 0.35))

	match unit_id:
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

	return ImageTexture.create_from_image(img)

func _generate_unit_turret(unit_id: String, faction: String, mount: String) -> Texture2D:
	var def := GameData.faction_item(GameData.UNITS[unit_id], faction, "")
	if unit_id in MAIN_TANKS:
		return _direction_strip(ARMOR_FIELD.get_image(), 1, faction)
	if not bool(def.get("has_turret", false)):
		return null
	var tc: Color = _faction_color(faction)
	if unit_id == "flak_track" or (unit_id == "ifv" and mount == ""):
		var turret := _cell(SPECIALISTS.get_image(), 12 if unit_id == "flak_track" else 15, faction, 32)
		return ImageTexture.create_from_image(turret)
	if unit_id in SPECIAL_TURRETS:
		var pixels := 46 if unit_id == "apocalypse_tank" else 38
		var turret := _cell(SPECIALISTS.get_image(), 12 + SPECIAL_TURRETS.find(unit_id), faction, pixels)
		return ImageTexture.create_from_image(turret)
	var size := 36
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
			var offset := (src.get_size() - ov.get_size()) / 2
			if src.get_width() >= 64 and ov.get_width() != 80:
				ov.resize(ov.get_width() * 2, ov.get_height() * 2, Image.INTERPOLATE_LANCZOS)
				offset = (src.get_size() - ov.get_size()) / 2 - Vector2i(0, 8)
			src.blend_rect(ov, Rect2i(Vector2i.ZERO, ov.get_size()), offset)
		src = src.get_region(src.get_used_rect())
		var scale: float = minf(float(iw - 14) / float(src.get_width()), float(ih - 10) / float(src.get_height()))
		var tw: int = maxi(10, int(round(src.get_width() * scale)))
		var th: int = maxi(10, int(round(src.get_height() * scale)))
		src.resize(tw, th, Image.INTERPOLATE_LANCZOS)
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
