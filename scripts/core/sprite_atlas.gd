extends Node
## Cached battlefield sprites and production icons share the same faction artwork.
## Source sprite sheets are loaded on demand and released once sliced to keep RAM low.

const VARIANTS := 8
const TERRAIN_OBJECTS := [GameData.TileType.BRIDGE, GameData.TileType.ORE, GameData.TileType.GEM, GameData.TileType.TREE]
const TILE_PX: int = GameData.TILE_SIZE

const SHEET_PATHS := {
	"industry": "res://art/industry.png",
	"city": "res://art/city.png",
	"facilities": "res://art/facilities.png",
	"field_units": "res://art/field_units.png",
	"armor_field": "res://art/armor_field.png",
	"ground": "res://art/ground.png",
	"pla_armor": "res://art/pla_armor.png",
	"pla_icons": "res://art/pla_icons.png",
	"specialists": "res://art/specialists.png",
	"fleet": "res://art/fleet.png",
	"naval_icons": "res://art/naval_icons.png",
}

var ground_shadow: ImageTexture
var wake_material := ShaderMaterial.new()
const DRIVE_FRAMES := 24
var drive_materials: Array[ShaderMaterial] = []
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
	wake_material.shader = preload("res://art/shaders/wake.gdshader")
	# Share one rotation cycle per drive type, independent of the number of vehicles.
	for wheels in [false, true]:
		for frame in DRIVE_FRAMES:
			var material := ShaderMaterial.new()
			material.shader = preload("res://art/shaders/running_gear.gdshader")
			material.set_shader_parameter("wheels", wheels)
			material.set_shader_parameter("phase", TAU * frame / DRIVE_FRAMES)
			drive_materials.append(material)
	var shadow := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var r := Vector2(x - 31.5, y - 31.5).length() / 32.0
			shadow.set_pixel(x, y, Color(0.03, 0.06, 0.10, 0.64 - 0.24 * smoothstep(0.72, 0.84, r) - 0.4 * smoothstep(0.88, 1.0, r)))
	shadow.generate_mipmaps()
	ground_shadow = ImageTexture.create_from_image(shadow)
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

func trim_match_caches() -> void:
	release_source_sheets()
	for k in _unit_hull_cache.keys():
		if str(k).begins_with("_fleet_"):
			_unit_hull_cache.erase(k)
	for k in _unit_turret_cache.keys():
		if str(k).begins_with("cutter_"):
			_unit_turret_cache.erase(k)

func _get_sheet_image(sheet_id: String) -> Image:
	if _sheet_images.has(sheet_id):
		return _sheet_images[sheet_id]
	# Drop prior sheets before decoding large multi-frame sheets so peak RAM never stacks.
	if sheet_id in ["fleet", "ground", "pla_armor"]:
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

func city_texture(cell: Vector2i) -> Texture2D:
	var index := absi(hash(cell)) % 4
	var key := "city_%d" % index
	if not _building_cache.has(key):
		var sheet := _get_sheet_image("city")
		var size := sheet.get_size() / 2
		var img := sheet.get_region(Rect2i(Vector2i(index % 2, index / 2) * size, size).grow(-2))
		img.resize(192, 192, Image.INTERPOLATE_LANCZOS)
		img.generate_mipmaps()
		_building_cache[key] = ImageTexture.create_from_image(img)
	return _building_cache[key]

func get_building_texture(building_id: String, faction: String) -> Texture2D:
	if building_id == "air_base": building_id = "airfield"
	var norm_fac := "soviet" if faction == "soviet" else "allied"
	var key := building_id + "_" + norm_fac
	if not _building_cache.has(key):
		_building_cache[key] = _generate_building_texture(building_id, norm_fac)
	return _building_cache[key]

func get_unit_hull(unit_id: String, faction: String, black_eagle := false) -> Texture2D:
	var key: String
	if unit_id in MAIN_TANKS:
		key = "_tank_hull_" + ("soviet" if faction == "soviet" else "allied")
	elif unit_id in FLEET_WIDTH:
		key = "_fleet_" + _fleet_model(unit_id, faction, black_eagle)
		if faction == "soviet" and unit_id in ["carrier", "wing"]: key += "_red"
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
		if item_id in PLA_MODELS:
			var index := PLA_MODELS.keys().find(item_id)
			var sheet := _get_sheet_image("pla_icons")
			var cell := sheet.get_size() / 2
			hull_img = sheet.get_region(Rect2i(Vector2i(index % 2, index / 2) * cell, cell))
		elif item_id in FLEET_WIDTH:
			hull_img = _fleet_portrait_image(_fleet_model(item_id, faction, black_eagle))
			if item_id == "carrier": hull_img = _paint_faction(hull_img, faction)
		else:
			var hull := get_unit_hull(item_id, faction, black_eagle)
			var turret := get_unit_turret(item_id, faction)
			if item_id in GROUND_WIDTH:
				hull_img = hull.get_image().get_region(Rect2i(240, 0, 80, 80))
				if turret != null:
					turret_img = turret.get_image().get_region(Rect2i(240, 0, 80, 80))
			elif item_id in TRUCKS or item_id in MAIN_TANKS:
				hull_img = hull.get_image().get_region(Rect2i(80, 0, 80, 80))
				if turret != null:
					turret_img = turret.get_image().get_region(Rect2i(80 if item_id in MAIN_TANKS else 240, 0, 80, 80))
			else:
				hull_img = hull.get_image().get_region(Rect2i(0, 0, 64, 64))
				if turret != null:
					turret_img = turret.get_image()
		tex = _make_cameo_icon_from_images(hull_img, turret_img, faction, item_id in GROUND_TURRETS)
	else:
		tex = _make_solid_tex(92, 54, Color(0.2, 0.2, 0.2))
	_icon_cache[key] = tex
	return tex

# The last block of the vehicle sheet shares space between the wall and field equipment.
const FIELD_PROPS := ["supply", "sandbags", "canopy", "rotor"]

func get_misc(name_key: String) -> Texture2D:
	if not _misc_cache.has(name_key):
		var sheet := _get_sheet_image("ground")
		for i in FIELD_PROPS.size():
			var img := sheet.get_region(Rect2i(2688 + i * 128, 1600, 128, 128))
			img.generate_mipmaps()
			_misc_cache[FIELD_PROPS[i]] = ImageTexture.create_from_image(img)
	return _misc_cache[name_key]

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
const TINTED_MODELS := {"pla":[8, Color("90ad56")], "phase_ranger":[12, Color("54ecff")], "pulse_scout":[13, Color("cf89ff")],
	"sky_lancer":[11, Color("ffb346")], "arc_guard":[10, Color("79eade")]}
const CREW := {"gi":8, "conscript":8, "engineer":9, "tesla_trooper":10, "sky_trooper":11,
	"tanya":12, "sniper":13, "spy":14, "guard_dog":15}
const TRUCKS := ["mcv", "harvester"]
const SUPPORT := ["chrono_legion", "flak_trooper", "desolator", "terrorist", "demolition", "psion"]
const MAIN_TANKS := ["grizzly_tank", "rhino_tank"]
# Each ground block holds 32 views with the same camera and heading order as the fleet.
const GROUND_WIDTH := {"ifv":42.0, "flak_track":44.0, "tank_destroyer":48.0, "demo_truck":46.0,
	"v3_launcher":53.0, "terror_drone":29.0, "apocalypse_tank":56.0, "prism_tank":48.0,
	"tesla_tank":48.0, "mirage_tank":48.0, "type99":54.0, "weishi":54.0, "hq9":53.0}
const PLA_MODELS := {"type99":29, "weishi":31, "hq9":32, "j20":34}
const GROUND_TURRETS := {"ifv":10, "flak_track":11, "apocalypse_tank":12, "prism_tank":13,
	"tesla_tank":14, "mirage_tank":15, "harvester":16, "type99":30, "hq9":33}
const IFV_MOUNTS := {"guard_dog":17, "spy":18, "detonate":19, "charge":20, "control":21,
	"repair":22, "bullet":23, "sniper":24, "flak_trooper":25, "tesla":26, "chrono_beam":27, "radiation":28}

const FLEET_ICONS := ["carrier", "missile_ship", "aa_cruiser", "cutter", "ferry", "submarine", "red_cutter", "red_ferry", "transport_heli"]

# Each block has 8 x 4 views. Large models use 256px frames in the top half of the sheet.
const LARGE_MODELS := ["carrier", "missile_ship", "aa_cruiser", "kirov"]
const SMALL_MODELS := ["cutter", "ferry", "submarine", "dolphin", "squid", "wing", "black_eagle",
	"transport_heli", "red_cutter", "red_ferry", "naval_gun", "red_gun"]
const HEADINGS := 32
const FLEET_WIDTH := {"carrier":138.0, "missile_ship":112.0, "aa_cruiser":92.0, "cutter":74.0,
	"ferry":69.0, "submarine":76.0, "dolphin":44.0, "squid":56.0,
	"wing":50.0, "j20":52.0, "transport_heli":66.0, "kirov":119.0}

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
	var index := FLEET_ICONS.find(model)
	if index >= 0:
		return _get_sheet_image("naval_icons").get_region(Rect2i(index % 3 * 192, index / 3 * 192, 192, 192))
	var cache_key := "_fleet_" + model
	if _unit_hull_cache.has(cache_key):
		var tex: Texture2D = _unit_hull_cache[cache_key]
		return tex.get_image().get_region(Rect2i(fleet_frame(3, tex.get_width() / 8)))
	var rect := _fleet_model_rect(model)
	var frame := Rect2i(fleet_frame(3, rect.size.x / 8))
	frame.position += rect.position
	return _get_sheet_image("fleet").get_region(frame)

func _cell(sheet: Image, index: int, faction: String, pixels: int) -> Image:
	var size := Vector2(sheet.get_size()) / 4.0
	var origin := (Vector2(index % 4, index / 4) * size).round()
	var img := sheet.get_region(Rect2i(origin, size.floor()).grow(-2))
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	img.resize(pixels, pixels, Image.INTERPOLATE_LANCZOS)
	return _paint_faction(img, faction)

func _paint_faction(img: Image, faction: String) -> Image:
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
		img.set_data(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8, data)
	img.fix_alpha_edges()
	return img

func _generate_building_texture(building_id: String, faction: String) -> Texture2D:
	var img: Image
	if building_id == "wall":
		img = _paint_faction(_get_sheet_image("ground").get_region(Rect2i(2560, 1600, 112, 112)), faction)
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

const FLEET_LARGE_FRAME := 160
const FLEET_SMALL_FRAME := 96

func _fleet_texture(model: String, faction := "") -> Texture2D:
	var sheet := _get_sheet_image("fleet")
	var rect := _fleet_model_rect(model)
	var img := sheet.get_region(rect)
	var target_px := FLEET_LARGE_FRAME if rect.size.x >= 2048 else FLEET_SMALL_FRAME
	if rect.size.x != target_px * 8:
		img.resize(target_px * 8, target_px * 4, Image.INTERPOLATE_LANCZOS)
	if faction == "soviet" and model in ["carrier", "wing"]:
		img = _paint_faction(img, faction)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

# Each PLA block has 32 views at twice the original ground sprite resolution.
func _ground_texture(index: int) -> ImageTexture:
	var img: Image
	if index >= 29:
		img = _get_sheet_image("pla_armor").get_region(Rect2i(0, (index - 29) * 640, 1280, 640))
	else:
		img = _get_sheet_image("ground").get_region(Rect2i(index % 5 * 640, index / 5 * 320, 640, 320))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _generate_unit_hull(unit_id: String, faction: String, black_eagle: bool) -> Texture2D:
	if unit_id in PLA_MODELS:
		return _ground_texture(PLA_MODELS[unit_id])
	if unit_id in FLEET_WIDTH:
		return _fleet_texture(_fleet_model(unit_id, faction, black_eagle), faction)
	if unit_id in GROUND_WIDTH:
		return _ground_texture(GROUND_WIDTH.keys().find(unit_id))
	if unit_id in TRUCKS:
		return _direction_strip(_get_sheet_image("field_units"), TRUCKS.find(unit_id), faction)
	if unit_id in MAIN_TANKS:
		return _direction_strip(_get_sheet_image("armor_field"), 0, faction)
	var img: Image
	if unit_id in TINTED_MODELS:
		var model: Array = TINTED_MODELS[unit_id]
		img = _cell(_get_sheet_image("field_units"), model[0], faction, 64)
		for y in img.get_height():
			for x in img.get_width():
				var pixel := img.get_pixel(x, y)
				if pixel.a > 0.5 and pixel.v > 0.35:
					img.set_pixel(x, y, Color(pixel.lerp(model[1] * pixel.v, 0.58), pixel.a))
	elif CREW.has(unit_id):
		img = _cell(_get_sheet_image("field_units"), CREW[unit_id], faction, 64)
	elif unit_id in SUPPORT:
		img = _cell(_get_sheet_image("specialists"), SUPPORT.find(unit_id), faction, 64)
	if not GameData.UNITS[unit_id].get("is_air", false):
		img = _infantry_poses(img, unit_id == "guard_dog")
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

# Keep the portrait in frame zero. Pose the thighs and shins independently,
# planting the supporting foot while the other passes underneath the hip.
const WALK_FRAMES := 8
const FIRING_FRAME := WALK_FRAMES + 1

func _infantry_poses(src: Image, dog: bool) -> Image:
	var strip := Image.create(64 * (FIRING_FRAME + 1), 64, false, Image.FORMAT_RGBA8)
	strip.blit_rect(src, Rect2i(0, 0, 64, 64), Vector2i.ZERO)
	var hip := 42 if dog else 36
	var split := 31 if dog else 27
	for frame in range(1, FIRING_FRAME + 1):
		var firing := frame == FIRING_FRAME
		var phase := TAU * (frame - 1) / WALK_FRAMES
		var x0 := 64 * frame
		var crouch := 3 if firing else roundi(2.0 * absf(sin(phase)))
		for leg in 2:
			var stride := phase + PI * leg
			var step := (1.0 if leg else -1.0) if firing else sin(stride)
			var lift := 0.0 if firing else maxf(0, cos(stride))
			var left := 0 if leg == 0 else split
			var width := split if leg == 0 else 64 - split
			for y in range(hip, 64):
				var h := float(y - hip) / (64 - hip)
				var bend := sin(h * PI)
				var dx := h * (step - (1 if leg else -1)) * 10 + bend * (2 + 5 * lift)
				var dy := crouch * (1 - h) - lift * h * 6
				var start := maxi(left, -roundi(dx))
				var end := mini(left + width, 64 - roundi(dx))
				strip.blend_rect(src, Rect2i(start, y, end - start, 1), Vector2i(x0 + start + roundi(dx), y + roundi(dy)))
		strip.blit_rect(src, Rect2i(0, 0, 64, hip), Vector2i(x0, crouch))
	return strip

func _generate_unit_turret(unit_id: String, faction: String, mount: String) -> Texture2D:
	var def := GameData.faction_item(GameData.UNITS[unit_id], faction, "")
	if unit_id in MAIN_TANKS:
		return _direction_strip(_get_sheet_image("armor_field"), 1, faction)
	if not bool(def.get("has_turret", false)):
		return null
	if unit_id == "cutter":
		return _fleet_texture("red_gun" if faction == "soviet" else "naval_gun")
	var index: int = GROUND_TURRETS[unit_id] if mount.is_empty() else IFV_MOUNTS[mount]
	return _ground_texture(index)

# -----------------------------------------------------------------------------
# Sidebar Cameo Icon & Faction Crest Generators
# -----------------------------------------------------------------------------
const CAMEO_W := 128
const CAMEO_H := 72

func _get_cameo_bg(faction: String) -> Image:
	if not _cameo_bg_cache.has(faction):
		var region := Rect2i(0 if faction == "allied" else 304, 360, CAMEO_W, CAMEO_H)
		_cameo_bg_cache[faction] = UITheme.COMMAND.get_image().get_region(region)
	return _cameo_bg_cache[faction]

func _make_cameo_icon_from_images(src_in: Image, ov_in: Image, faction: String, raised := false) -> Texture2D:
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
			if raised:
				offset.y -= 9
			src.blend_rect(ov, Rect2i(Vector2i.ZERO, ov.get_size()), offset)
		var used := src.get_used_rect()
		if used.size.x > 0 and used.size.y > 0:
			src = src.get_region(used)
		var scale: float = minf(float(CAMEO_W - 14) / float(src.get_width()), float(CAMEO_H - 10) / float(src.get_height()))
		var tw: int = maxi(10, int(round(src.get_width() * scale)))
		var th: int = maxi(10, int(round(src.get_height() * scale)))
		src.resize(tw, th, Image.INTERPOLATE_LANCZOS)
		var dx: int = (CAMEO_W - tw) / 2 + 4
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
	for i in 2:
		var crest := AtlasTexture.new()
		crest.atlas = UITheme.CONSOLE
		crest.region = Rect2(i * 96, 480, 96, 96)
		_crest_cache["allied" if i == 0 else "soviet"] = crest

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

func _draw_bevel_rect(img: Image, x: int, y: int, w: int, h: int, col: Color) -> void:
	_fill_rect(img, x, y, w, h, col)
	_fill_rect(img, x, y, w, 2, col.lightened(0.25))
	_fill_rect(img, x, y, 2, h, col.lightened(0.18))
	_fill_rect(img, x, y + h - 2, w, 2, col.darkened(0.32))
	_fill_rect(img, x + w - 2, y, 2, h, col.darkened(0.28))
