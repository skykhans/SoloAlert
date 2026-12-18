extends Node
## Cached battlefield sprites and production icons share the same faction artwork.
## Source sprite sheets are loaded on demand and released once sliced to keep RAM low.

const VARIANTS := 8
const TERRAIN_OBJECTS := [GameData.TileType.BRIDGE, GameData.TileType.ORE, GameData.TileType.GEM, GameData.TileType.TREE]
const TILE_PX: int = GameData.TILE_SIZE

const SHEET_PATHS := {
	"industry": "res://art/industry.png",
	"facilities": "res://art/facilities.png",
	"field_units": "res://art/field_units.png",
	"armor_field": "res://art/armor_field.png",
	"specialists": "res://art/specialists.png",
	"fleet": "res://art/fleet.png",
	"naval_icons": "res://art/naval_icons.png",
}

var armor_material := ShaderMaterial.new()
var wake_material := ShaderMaterial.new()
var tileset: TileSet
var _terrain_grain: ImageTexture
var _building_cache: Dictionary = {}
var _unit_hull_cache: Dictionary = {}
var _unit_turret_cache: Dictionary = {}
var _icon_cache: Dictionary = {}
var _misc_cache: Dictionary = {}
var _crest_cache: Dictionary = {}
var _cameo_bg_cache: Dictionary = {}
var _sheet_images: Dictionary = {}
var _purge_scheduled: bool = false

func _ready() -> void:
	armor_material.shader = preload("res://art/shaders/armor.gdshader")
	wake_material.shader = preload("res://art/shaders/wake.gdshader")
	_build_terrain_tileset()
	_build_crests()
	release_source_sheets()

func _exit_tree() -> void:
	_building_cache.clear()
	_unit_hull_cache.clear()
	_unit_turret_cache.clear()
	_icon_cache.clear()
	_misc_cache.clear()
	_crest_cache.clear()
	_cameo_bg_cache.clear()
	_sheet_images.clear()
	_terrain_grain = null
	tileset = null

func release_source_sheets() -> void:
	_sheet_images.clear()
	_purge_scheduled = false

func _get_sheet_image(sheet_id: String) -> Image:
	if _sheet_images.has(sheet_id):
		return _sheet_images[sheet_id]
	# Drop prior small sheets before decoding the large fleet sheet so peak RAM never stacks.
	if sheet_id == "fleet":
		_sheet_images.clear()
	var path: String = SHEET_PATHS[sheet_id]
	var img: Image
	if FileAccess.file_exists(path):
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty():
			var decoded := Image.new()
			if decoded.load_png_from_buffer(bytes) == OK:
				img = decoded
	if img == null:
		var tex: Texture2D = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		img = tex.get_image()
	_sheet_images[sheet_id] = img
	if not _purge_scheduled:
		_purge_scheduled = true
		call_deferred("release_source_sheets")
	return img

func get_terrain_grain() -> ImageTexture:
	if _terrain_grain == null:
		var noise := FastNoiseLite.new()
		noise.frequency = 0.05
		_terrain_grain = ImageTexture.create_from_image(noise.get_seamless_image(256, 256))
	return _terrain_grain

func get_faction_crest(faction: String) -> Texture2D:
	return _crest_cache.get(faction, null)

func get_building_texture(building_id: String, faction: String) -> Texture2D:
	var norm_fac := "soviet" if faction == "soviet" else "allied"
	var key := building_id + "_" + norm_fac
	if not _building_cache.has(key):
		_building_cache[key] = _generate_building_texture(building_id, norm_fac)
	return _building_cache[key]

func get_unit_hull(unit_id: String, faction: String, black_eagle := false) -> Texture2D:
	var key: String
	if unit_id in TANKS:
		key = "_tank_hull_" + ("soviet" if faction == "soviet" else "allied")
	elif unit_id in FLEET_WIDTH:
		key = "_fleet_" + _fleet_model(unit_id, faction, black_eagle)
	else:
		var norm_fac := "soviet" if faction == "soviet" else "allied"
		key = unit_id + "_" + norm_fac
	if not _unit_hull_cache.has(key):
		_unit_hull_cache[key] = _generate_unit_hull(unit_id, faction, black_eagle)
	return _unit_hull_cache[key]

func get_unit_turret(unit_id: String, faction: String, mount := "") -> Texture2D:
	var key: String
	if unit_id in MAIN_TANKS:
		key = "_main_tank_turret_" + ("soviet" if faction == "soviet" else "allied")
	else:
		key = unit_id + "_" + faction + "_" + mount
	if not _unit_turret_cache.has(key):
		_unit_turret_cache[key] = _generate_unit_turret(unit_id, faction, mount)
	return _unit_turret_cache[key]

func get_icon(item_id: String, faction: String, country := "") -> Texture2D:
	var black_eagle := item_id == "wing" and country == "韩国"
	var key := item_id + "_" + faction + ("_black_eagle" if black_eagle else "")
	if _icon_cache.has(key):
		return _icon_cache[key]
	var tex: Texture2D
	if GameData.BUILDINGS.has(item_id):
		var b_img := get_building_texture(item_id, faction).get_image()
		tex = _make_cameo_icon_from_images(b_img, null, faction)
	elif GameData.UNITS.has(item_id):
		var hull_img: Image
		var turret_img: Image = null
		if item_id in FLEET_WIDTH:
			hull_img = _fleet_portrait_image(_fleet_model(item_id, faction, black_eagle))
		else:
			var hull := get_unit_hull(item_id, faction, black_eagle)
			var turret := get_unit_turret(item_id, faction)
			if item_id in TRUCKS or item_id in TANKS:
				hull_img = hull.get_image().get_region(Rect2i(80, 0, 80, 80))
				if turret != null:
					turret_img = turret.get_image().get_region(Rect2i(80, 0, 80, 80)) if item_id in MAIN_TANKS else turret.get_image()
			else:
				hull_img = hull.get_image()
				if turret != null:
					turret_img = turret.get_image()
		tex = _make_cameo_icon_from_images(hull_img, turret_img, faction)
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
	var field := _get_sheet_image("armor_field")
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
		var fy := float(y) / 7.0
		var fy2 := fy * fy
		for x in range(-18, 19):
			var fx := float(x) / 18.0
			var density := 1.0 - (fx * fx + fy2)
			if density > 0.0:
				tile.set_pixel(foot.x + x, foot.y + y, Color(0.03, 0.05, 0.06, density * 0.8))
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
const SUPPORT := ["chrono_legion", "flak_trooper", "desolator", "terrorist", "demolition", "psion",
	"ifv", "flak_track", "tank_destroyer", "demo_truck", "v3_launcher", "terror_drone"]
const SPECIAL_TURRETS := ["apocalypse_tank", "prism_tank", "tesla_tank", "mirage_tank"]
const MAIN_TANKS := ["grizzly_tank", "rhino_tank"]
const TANKS := MAIN_TANKS + SPECIAL_TURRETS

const NAVAL_ICONS := ["carrier", "missile_ship", "aa_cruiser", "cutter", "ferry", "submarine", "red_cutter", "red_ferry"]

# Each block has 8 x 4 views. Large models use 256px frames in the top half of the sheet.
const LARGE_MODELS := ["carrier", "missile_ship", "aa_cruiser", "kirov"]
const SMALL_MODELS := ["cutter", "ferry", "submarine", "dolphin", "squid", "wing", "black_eagle",
	"transport_heli", "red_cutter", "red_ferry", "naval_gun", "red_gun"]
const HEADINGS := 32
const FLEET_WIDTH := {"carrier":138.0, "missile_ship":112.0, "aa_cruiser":92.0, "cutter":74.0,
	"ferry":69.0, "submarine":76.0, "dolphin":33.0, "squid":48.0,
	"wing":44.0, "transport_heli":61.0, "kirov":100.0}

func heading(angle: float) -> int:
	return posmod(roundi(angle * HEADINGS / TAU), HEADINGS)

func fleet_frame(index: int, pixels: int) -> Rect2:
	return Rect2(Vector2(index % 8, index / 8) * pixels, Vector2.ONE * pixels)

func _fleet_model(unit_id: String, faction: String, black_eagle: bool) -> String:
	if black_eagle: return "black_eagle"
	if faction == "soviet" and unit_id in ["cutter", "ferry"]: return "red_" + unit_id
	return unit_id

func _fleet_model_rect(model: String) -> Rect2i:
	var index := LARGE_MODELS.find(model)
	if index >= 0:
		return Rect2i(index % 2 * 2048, index / 2 * 1024, 2048, 1024)
	index = SMALL_MODELS.find(model)
	return Rect2i(index % 4 * 1024, 2048 + index / 4 * 512, 1024, 512)

func _fleet_portrait_image(model: String) -> Image:
	var index := NAVAL_ICONS.find(model)
	if index >= 0:
		return _get_sheet_image("naval_icons").get_region(Rect2i(index % 4 * 192, index / 4 * 192, 192, 192))
	var rect := _fleet_model_rect(model)
	var frame := Rect2i(fleet_frame(3, rect.size.x / 8))
	var cache_key := "_fleet_" + model
	if _unit_hull_cache.has(cache_key):
		return (_unit_hull_cache[cache_key] as Texture2D).get_image().get_region(frame)
	frame.position += rect.position
	return _get_sheet_image("fleet").get_region(frame)

func _cell(sheet: Image, index: int, faction: String, pixels: int) -> Image:
	var size := Vector2(sheet.get_size()) / 4.0
	var origin := (Vector2(index % 4, index / 4) * size).round()
	var img := sheet.get_region(Rect2i(origin, size.floor()).grow(-2))
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	img.resize(pixels, pixels, Image.INTERPOLATE_LANCZOS)
	# Shift the blue enamel only. Keep the luminance, windows, steel and warning lights.
	if faction == "soviet":
		var data := img.get_data()
		var n := data.size()
		var i := 0
		while i < n:
			var r: int = data[i]
			var g: int = data[i + 1]
			var b: int = data[i + 2]
			if g < 161 and b * 100 > g * 118 and b * 100 > r * 135:
				data[i] = b
				data[i + 1] = r
				data[i + 2] = (r * 9) / 10
			i += 4
		img.set_data(pixels, pixels, false, Image.FORMAT_RGBA8, data)
	img.fix_alpha_edges()
	return img

func _generate_building_texture(building_id: String, faction: String) -> Texture2D:
	var img: Image
	if building_id == "wall":
		img = Image.create(32, 32, false, Image.FORMAT_RGBA8)
		for y in [3, 12, 21]: _draw_bevel_rect(img, 2, y, 28, 8, Color("717a84"))
	elif building_id in INDUSTRY:
		img = _cell(_get_sheet_image("industry"), INDUSTRY.find(building_id), faction, 192)
	else:
		img = _cell(_get_sheet_image("facilities"), FACILITIES.find(building_id), faction, 192)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _direction_strip(sheet: Image, row: int, faction: String) -> ImageTexture:
	var strip := Image.create(320, 80, false, Image.FORMAT_RGBA8)
	for i in 4:
		var img := _cell(sheet, row * 4 + i, faction, 80)
		strip.blit_rect(img, Rect2i(0, 0, 80, 80), Vector2i(i * 80, 0))
	strip.generate_mipmaps()
	return ImageTexture.create_from_image(strip)

func _fleet_texture(model: String) -> Texture2D:
	var sheet := _get_sheet_image("fleet")
	var img := sheet.get_region(_fleet_model_rect(model))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _generate_unit_hull(unit_id: String, faction: String, black_eagle: bool) -> Texture2D:
	if unit_id in FLEET_WIDTH:
		return _fleet_texture(_fleet_model(unit_id, faction, black_eagle))
	if unit_id in TRUCKS:
		return _direction_strip(_get_sheet_image("field_units"), TRUCKS.find(unit_id), faction)
	if unit_id in TANKS:
		return _direction_strip(_get_sheet_image("armor_field"), 0, faction)
	var img: Image
	if CREW.has(unit_id):
		img = _cell(_get_sheet_image("field_units"), CREW[unit_id], faction, 64)
	elif unit_id in SUPPORT:
		var size := 64 if GameData.UNITS[unit_id].tab == "infantry" else 36
		if unit_id == "ifv" or unit_id == "flak_track": size = 64
		if unit_id == "terror_drone": size = 25
		img = _cell(_get_sheet_image("specialists"), SUPPORT.find(unit_id), faction, size)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _generate_unit_turret(unit_id: String, faction: String, mount: String) -> Texture2D:
	var def := GameData.faction_item(GameData.UNITS[unit_id], faction, "")
	if unit_id in MAIN_TANKS:
		return _direction_strip(_get_sheet_image("armor_field"), 1, faction)
	if not bool(def.get("has_turret", false)):
		return null
	if unit_id == "cutter":
		return _fleet_texture("red_gun" if faction == "soviet" else "naval_gun")
	var tc: Color = _faction_color(faction)
	if unit_id == "flak_track" or (unit_id == "ifv" and mount == ""):
		var turret := _cell(_get_sheet_image("specialists"), 12 if unit_id == "flak_track" else 15, faction, 32)
		return ImageTexture.create_from_image(turret)
	if unit_id in SPECIAL_TURRETS:
		var pixels := 46 if unit_id == "apocalypse_tank" else 38
		var turret := _cell(_get_sheet_image("specialists"), 12 + SPECIAL_TURRETS.find(unit_id), faction, pixels)
		return ImageTexture.create_from_image(turret)
	var size := 36
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var cx: int = size / 2
	var cy: int = size / 2

	match unit_id:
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
const CAMEO_W: int = 92
const CAMEO_H: int = 56

func _get_cameo_bg(faction: String) -> Image:
	var key := "allied" if faction == "allied" else "soviet"
	if _cameo_bg_cache.has(key):
		return _cameo_bg_cache[key]
	var bg_top := Color(0.11, 0.20, 0.34) if key == "allied" else Color(0.28, 0.11, 0.11)
	var bg_bot := Color(0.06, 0.09, 0.14) if key == "allied" else Color(0.10, 0.06, 0.07)
	var accent: Color = _faction_accent(key)
	var out := Image.create(CAMEO_W, CAMEO_H, false, Image.FORMAT_RGBA8)

	# Studio gradient + subtle tactical scanlines
	for y in range(CAMEO_H):
		var t: float = float(y) / float(CAMEO_H - 1)
		var row_col: Color = bg_top.lerp(bg_bot, t)
		if y % 3 == 0:
			row_col = row_col.darkened(0.08)
		out.fill_rect(Rect2i(0, y, CAMEO_W, 1), row_col)

	# Radial studio glow behind subject
	var cx: int = CAMEO_W / 2
	var cy: int = CAMEO_H / 2 - 1
	for py in range(maxi(0, cy - 22), mini(CAMEO_H, cy + 23)):
		var dy2: float = float((py - cy) * (py - cy))
		for px in range(maxi(0, cx - 28), mini(CAMEO_W, cx + 29)):
			var d: float = sqrt(float((px - cx) * (px - cx)) * 0.65 + dy2)
			if d < 22.0:
				var k: float = (1.0 - d / 22.0) * 0.28
				out.set_pixel(px, py, out.get_pixel(px, py).lerp(accent, k))

	# Metallic frame + top specular rim
	_draw_rect_outline(out, 0, 0, CAMEO_W, CAMEO_H, Color(0.32, 0.38, 0.48))
	_fill_rect(out, 1, 1, CAMEO_W - 2, 2, Color(0.75, 0.82, 0.92, 0.45))
	_cameo_bg_cache[key] = out
	return out

func _make_cameo_icon_from_images(src_in: Image, ov_in: Image, faction: String) -> Texture2D:
	var out: Image = _get_cameo_bg(faction).duplicate()
	if src_in != null:
		var src := src_in
		if src.has_mipmaps():
			src = src.duplicate()
			src.clear_mipmaps()
		if src.get_format() != Image.FORMAT_RGBA8:
			src.convert(Image.FORMAT_RGBA8)
		if ov_in != null:
			var ov := ov_in
			if ov.has_mipmaps():
				ov = ov.duplicate()
				ov.clear_mipmaps()
			if ov.get_format() != Image.FORMAT_RGBA8:
				ov.convert(Image.FORMAT_RGBA8)
			var offset := (src.get_size() - ov.get_size()) / 2
			if src.get_width() >= 64 and ov.get_width() != 80:
				ov.resize(ov.get_width() * 2, ov.get_height() * 2, Image.INTERPOLATE_LANCZOS)
				offset = (src.get_size() - ov.get_size()) / 2 - Vector2i(0, 8)
			src.blend_rect(ov, Rect2i(Vector2i.ZERO, ov.get_size()), offset)
		var used := src.get_used_rect()
		if used.size.x > 0 and used.size.y > 0:
			src = src.get_region(used)
		var scale: float = minf(float(CAMEO_W - 14) / float(src.get_width()), float(CAMEO_H - 10) / float(src.get_height()))
		var tw: int = maxi(10, int(round(src.get_width() * scale)))
		var th: int = maxi(10, int(round(src.get_height() * scale)))
		src.resize(tw, th, Image.INTERPOLATE_LANCZOS)
		var dx: int = (CAMEO_W - tw) / 2
		var dy: int = (CAMEO_H - th) / 2
		# Byte-level drop shadow (darkened by 0.55 => * 0.45)
		var sdata := src.get_data()
		var odata := out.get_data()
		for py in range(th):
			var sy: int = dy + py + 2
			if sy >= CAMEO_H: break
			var srow := py * tw * 4
			var orow := sy * CAMEO_W * 4
			for px in range(tw):
				if sdata[srow + px * 4 + 3] > 76:
					var sx: int = dx + px + 2
					if sx < CAMEO_W:
						var oi := orow + sx * 4
						odata[oi] = (odata[oi] * 45) / 100
						odata[oi + 1] = (odata[oi + 1] * 45) / 100
						odata[oi + 2] = (odata[oi + 2] * 45) / 100
		out.set_data(CAMEO_W, CAMEO_H, false, Image.FORMAT_RGBA8, odata)
		out.blend_rect(src, Rect2i(0, 0, tw, th), Vector2i(dx, dy))
	return ImageTexture.create_from_image(out)

func _build_crests() -> void:
	# Allied Eagle Shield Crest (48x48)
	var a_img := Image.create(48, 48, false, Image.FORMAT_RGBA8)
	_fill_circle(a_img, 24, 24, 21, Color(0.10, 0.24, 0.46))
	_fill_circle(a_img, 24, 24, 18, Color(0.18, 0.46, 0.88))
	_fill_circle(a_img, 24, 24, 15, Color(0.08, 0.14, 0.26))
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
	var pts := PackedVector2Array()
	for i in range(10):
		var ang: float = -PI * 0.5 + float(i) * PI / 5.0
		var r: float = 13.0 if (i % 2 == 0) else 5.4
		pts.append(Vector2(24.0 + cos(ang) * r, 25.0 + sin(ang) * r))
	for py in range(8, 42):
		for px in range(8, 42):
			if Geometry2D.is_point_in_polygon(Vector2(px + 0.5, py + 0.5), pts):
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

func _fill_circle(img: Image, cx: int, cy: int, r: int, col: Color) -> void:
	var iw: int = img.get_width()
	var ih: int = img.get_height()
	var r2: int = r * r
	for py in range(maxi(0, cy - r), mini(ih, cy + r + 1)):
		var dy: int = py - cy
		var dy2: int = dy * dy
		for px in range(maxi(0, cx - r), mini(iw, cx + r + 1)):
			var dx: int = px - cx
			if dx * dx + dy2 <= r2:
				img.set_pixel(px, py, col)
