extends Node
## Cached battlefield sprites and production icons share the same faction artwork.
## Source sprite sheets are loaded on demand and released once sliced to keep RAM low.

const VARIANTS := 8
const TERRAIN_OBJECTS := [GameData.TileType.ORE, GameData.TileType.GEM, GameData.TileType.TREE]
const TILE_PX: int = GameData.TILE_SIZE
# Round per tile so 3x2 buildings retain their exact aspect ratio.
const BUILDING_PX := 3 * int(TILE_PX * RTSCamera.FIELD_ZOOM.x * 2)

const SHEET_PATHS := {
	"df5c": "res://art/df5c.png",
	"pla_base": "res://art/pla_base.png",
	"pla_industry": "res://art/pla_industry.png",
	"pla_personnel": "res://art/pla_personnel.png",
	"pla_motor": "res://art/pla_motor.png",
	"pla_vessels": "res://art/pla_vessels.png",
	"pla_aviation": "res://art/pla_aviation.png",
	"pla_roster": "res://art/pla_roster.png",
	"pla_air_icons": "res://art/pla_air_icons.png",
	"crew_0": "res://art/crew_0.png",
	"crew_1": "res://art/crew_1.png",
	"crew_2": "res://art/crew_2.png",
	"crew_3": "res://art/crew_3.png",
	"industry": "res://art/industry.png",
	"industry_wide": "res://art/industry_wide.png",
	"city": "res://art/city.png",
	"facilities": "res://art/facilities.png",
	"field_units": "res://art/field_units.png",
	"truck_turns": "res://art/truck_turns.png",
	"armor_field": "res://art/armor_field.png",
	"ground": "res://art/ground.png",
	"pla_armor": "res://art/pla_armor.png",
	"pla_icons": "res://art/pla_icons.png",
	"pla_command": "res://art/pla_command.png",
	"strike_icons": "res://art/strike_icons.png",
	"strike_units": "res://art/strike_units.png",
	"specialists": "res://art/specialists.png",
	"fleet": "res://art/fleet.png",
	"naval_icons": "res://art/naval_icons.png",
	"pla_fleet": "res://art/pla_fleet.png",
	"fujian": "res://art/fujian.png",
	"hainan": "res://art/hainan.png",
	"allied_carrier": "res://art/allied_carrier.png",
	"missile_ship": "res://art/missile_ship.png",
	"china_cutter": "res://art/china_cutter.png",
}

var ground_shadow: ImageTexture
var foundation: ImageTexture
var wake_material := ShaderMaterial.new()
const DRIVE_FRAMES := 24
const UNIT_SURFACE := preload("res://art/shaders/unit_surface.gdshader")
var detail_material := ShaderMaterial.new()
var drive_materials: Array[ShaderMaterial] = []
var tileset: TileSet
var tree_masks: Array[BitMap] = []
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
	detail_material.shader = UNIT_SURFACE
	# Share one rotation cycle per drive type, independent of the number of vehicles.
	for wheels in [false, true]:
		for frame in DRIVE_FRAMES:
			var material := ShaderMaterial.new()
			material.shader = UNIT_SURFACE
			material.set_shader_parameter("chassis", true)
			material.set_shader_parameter("wheels", wheels)
			material.set_shader_parameter("phase", TAU * frame / DRIVE_FRAMES)
			drive_materials.append(material)
	# Reuse the same falloff for ambient occlusion and impact light.
	var shadow := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var soil := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.frequency = 0.18
	for y in 64:
		for x in 64:
			var p := Vector2(x - 31.5, y - 31.5).abs() / 32.0
			shadow.set_pixel(x, y, Color(Color.WHITE, 1.0 - smoothstep(0.21, 1.0, p.length())))
			var grain := noise.get_noise_2d(x, y)
			var edge := p.x + p.y + grain * 0.13
			var joint := (x + y) % 16 == 0 or (64 + x - y) % 16 == 0
			var tint := 0.84 + grain * 0.21 - (0.15 if joint else 0.0)
			soil.set_pixel(x, y, Color(tint, tint, tint, 1.0 - smoothstep(0.66, 0.98, edge)))
	soil.generate_mipmaps()
	foundation = ImageTexture.create_from_image(soil)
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
	if sheet_id in ["fleet", "ground", "pla_armor", "strike_units", "pla_fleet", "pla_motor", "pla_personnel", "pla_vessels", "pla_aviation"]:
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
		var res := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if res is Image:
			img = res
		elif res is Texture2D:
			img = (res as Texture2D).get_image()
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

func outcome_texture(country: String, victory: bool) -> Texture2D:
	if country not in ["中国", "美国"]:
		return load("res://art/victory.png" if victory else "res://art/defeat.png")
	var scene := AtlasTexture.new()
	scene.atlas = load("res://art/faction_outcomes.png")
	scene.region = Rect2(0 if victory else 837, 0 if country == "中国" else 472, 835, 469)
	scene.filter_clip = true
	return scene

func get_faction_crest(faction: String) -> Texture2D:
	return _crest_cache.get(faction, null)

func city_texture(cell: Vector2i) -> Texture2D:
	var index := absi(hash(cell)) % 4
	var key := "city_%d" % index
	if not _building_cache.has(key):
		var sheet := _get_sheet_image("city")
		var size := sheet.get_size() / 2
		var img := sheet.get_region(Rect2i(Vector2i(index % 2, index / 2) * size, size).grow(-2))
		img.resize(BUILDING_PX, BUILDING_PX, Image.INTERPOLATE_LANCZOS)
		img.generate_mipmaps()
		_building_cache[key] = ImageTexture.create_from_image(img)
	return _building_cache[key]

func get_building_texture(building_id: String, faction: String) -> Texture2D:
	var key := building_id + "_" + faction
	if not _building_cache.has(key):
		_building_cache[key] = _generate_building_texture(building_id, faction)
	return _building_cache[key]

func get_unit_hull(unit_id: String, faction: String, black_eagle := false) -> Texture2D:
	var key: String
	if unit_id in FLEET_WIDTH:
		key = "_fleet_" + _fleet_model(unit_id, faction, black_eagle)
		if faction == "china": key += "_china"
	else:
		key = unit_id + "_" + faction
	if not _unit_hull_cache.has(key):
		_unit_hull_cache[key] = _generate_unit_hull(unit_id, faction, black_eagle)
	return _unit_hull_cache[key]

func get_unit_turret(unit_id: String, faction: String, mount := "") -> Texture2D:
	var key := unit_id + "_" + faction + "_" + mount
	if not _unit_turret_cache.has(key):
		_unit_turret_cache[key] = _generate_unit_turret(unit_id, faction, mount)
	return _unit_turret_cache[key]

const PLA_BASE := ["con_yard", "power_plant", "barracks", "air_base", "dock", "service", "spy_satellite", "guard_post", "wall"]
const PLA_ROSTER := ["pla_marine", "pla_at", "pla_marksman", "engineer", "spy", "guard_dog", "pla", "pathfinder",
	"type08", "type11", "mcv", "harvester", "type022", "type055", "submarine", "ferry"]
const PORTRAITS := {
	"df5c":["df5c"], "z18":["pla_air_icons", 2], "y20":["pla_air_icons", 3],
	"china_transport_heli":["pla_air_icons", 0], "h6k":["pla_air_icons", 1],
	"type99":["pla_icons", 0], "weishi":["pla_icons", 1], "hq9":["pla_icons", 2], "j20":["pla_icons", 3],
	"grizzly_tank":["strike_icons", 0], "rhino_tank":["strike_icons", 1], "mq9":["strike_icons", 2], "okhotnik":["strike_icons", 3],
	"wing_loong":["pla_command", 0], "joint_command":["pla_command", 1], "missile_battery":["pla_command", 2], "china":["pla_command", 3],
	"china_carrier":["fujian"], "hainan":["hainan"], "carrier":["allied_carrier"], "missile_ship":["missile_ship"], "china_cutter":["china_cutter"],
}

func portrait_key(id: String, faction: String) -> String:
	if id in ["air_base", "guard_post"]: return "china_" + id
	if faction == "china" and (id in PLA_ROSTER or id in PLA_BASE or id in WIDE or id in ["cutter", "carrier", "transport_heli"]):
		return "china_" + id
	return id

func has_portrait(key: String) -> bool:
	if key in PORTRAITS: return true
	if not key.begins_with("china_"): return false
	var model := key.trim_prefix("china_")
	return model in PLA_ROSTER or model in PLA_BASE or model in WIDE

func portrait_image(id: String, mounted := true) -> Image:
	if id.begins_with("china_") and id not in PORTRAITS:
		var model := id.trim_prefix("china_")
		if model in PLA_ROSTER: return _cell(_get_sheet_image("pla_roster"), PLA_ROSTER.find(model), "", 320)
		if model in PLA_BASE:
			var index := PLA_BASE.find(model)
			# The middle row ends just above the rim of the satellite dish.
			var rows := [0, 416, 816, 1254]
			var row := index / 3
			var base := _get_sheet_image("pla_base").get_region(Rect2i(index % 3 * 418, rows[row], 418, rows[row + 1] - rows[row]))
			if model == "guard_post" and mounted:
				var turret := get_unit_turret(model, "china").get_image()
				var gun := turret.get_region(Rect2i(fleet_frame(3, turret.get_width() / 8)))
				gun.resize(320, 320, Image.INTERPOLATE_LANCZOS)
				base.blend_rect(gun, Rect2i(0, 0, 320, 320), Vector2i(49, -61))
			return base
		var wide := WIDE.find(model)
		return _get_sheet_image("pla_industry").get_region(Rect2i(wide % 2 * 768, wide / 2 * 512, 768, 512))
	var entry: Array = PORTRAITS[id]
	var sheet := _get_sheet_image(entry[0])
	if entry.size() == 1: return sheet.duplicate()
	var cell := sheet.get_size() / 2
	var index: int = entry[1]
	return sheet.get_region(Rect2i(Vector2i(index % 2, index / 2) * cell, cell))

func inspection_image(portrait: String, id: String, faction: String, country: String) -> Image:
	if has_portrait(portrait): return portrait_image(portrait)
	if id in CREW or id in SUPPORT: return crew_portrait(id, faction)
	if id in TRUCK_WIDTH: return _scaled_region(_get_sheet_image("field_units"), _truck_frame(TRUCK_WIDTH.keys().find(id), 1), faction, 314)
	if id in FLEET_WIDTH:
		return _fleet_portrait_image(_fleet_model(id, faction, id == "wing" and country == "韩国"))
	return vehicle_portrait(VEHICLE_ICONS.find(id))

func vehicle_portrait(index: int) -> Image:
	return _get_sheet_image("ground").get_region(Rect2i(1024 + index * 192, 3584, 192, 192))

func get_icon(item_id: String, faction: String, country := "") -> Texture2D:
	var black_eagle := item_id == "wing" and country == "韩国"
	var key := item_id + "_" + faction + ("_black_eagle" if black_eagle else "")
	if _icon_cache.has(key):
		return _icon_cache[key]
	var tex: Texture2D
	var portrait := portrait_key(item_id, faction)
	var index := VEHICLE_ICONS.find(item_id)
	if has_portrait(portrait) and portrait not in FLEET_ICONS and (index < 0 or faction == "china"):
		tex = _make_cameo_icon_from_images(portrait_image(portrait), null, faction)
	elif index >= 0:
		tex = _make_cameo_icon_from_images(vehicle_portrait(index), null, faction)
	elif GameData.BUILDINGS.has(item_id):
		var b_img := get_building_texture(item_id, faction).get_image()
		tex = _make_cameo_icon_from_images(b_img, null, faction)
	elif GameData.UNITS.has(item_id):
		var hull_img: Image
		var turret_img: Image = null
		if item_id in FLEET_WIDTH:
			hull_img = _fleet_portrait_image(_fleet_model(item_id, faction, black_eagle))
		else:
			if item_id in TRUCK_WIDTH:
				var hull := get_unit_hull(item_id, faction, black_eagle)
				var turret := get_unit_turret(item_id, faction)
				hull_img = hull.get_image().get_region(Rect2i(4 * TRUCK_PX, 0, TRUCK_PX, TRUCK_PX))
				if turret != null:
					turret_img = turret.get_image().get_region(Rect2i(fleet_frame(3, turret.get_width() / 8)))
					turret_img.resize(TRUCK_PX, TRUCK_PX, Image.INTERPOLATE_LANCZOS)
			else:
				hull_img = crew_portrait(item_id, faction)
		tex = _make_cameo_icon_from_images(hull_img, turret_img, faction, item_id in GROUND_TURRETS)
	else:
		tex = _make_solid_tex(92, 54, Color(0.2, 0.2, 0.2))
	_icon_cache[key] = tex
	return tex

# Icons and field equipment share the final row with the last IFV mount.
const VEHICLE_ICONS := ["grizzly_tank", "ifv", "prism_tank", "mirage_tank", "rhino_tank",
	"apocalypse_tank", "flak_track", "tesla_tank", "type99", "hq9", "weishi", "terror_drone",
	"tank_destroyer", "v3_launcher", "demo_truck"]
const FIELD_PROPS := ["supply", "sandbags", "canopy", "rotor"]

func get_misc(name_key: String) -> Texture2D:
	if not _misc_cache.has(name_key):
		var sheet := _get_sheet_image("ground")
		for i in FIELD_PROPS.size():
			var img := sheet.get_region(Rect2i(1152 + i * 128, 3840, 128, 128))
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
			if kind == GameData.TileType.TREE:
				var mask := BitMap.new()
				mask.create_from_image_alpha(tile, 0.2)
				mask.grow_mask(3, Rect2i(Vector2i.ZERO, REGION))
				tree_masks.append(mask)
				if row == 0: _misc_cache["mirage_tree"] = ImageTexture.create_from_image(tile)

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
	var tree := kind == GameData.TileType.TREE
	var index := 8 + variant % 4 if tree else (14 if kind == GameData.TileType.GEM else 12) + variant % 2
	var width := rng.randi_range(35, 43) if tree else rng.randi_range(20, 32)
	var height := roundi(width / RTSCamera.DEPTH)
	var obj := _cell(field, index, "", width)
	obj.resize(width, height)
	if variant >= 4: obj.flip_x()
	var tile := Image.create(REGION.x, REGION.y, false, Image.FORMAT_RGBA8)
	var offset: Vector2i
	if tree:
		offset = Vector2i(rng.randi_range(-3, 3), rng.randi_range(-3, 3))
	else:
		offset = Vector2i((Vector2.from_angle(variant * TAU / VARIANTS) * 7.0).round())
	var center := REGION / 2 + offset
	var foot := center + Vector2i(1, roundi(height * (0.43 if tree else 0.26)))
	var radius := roundi(width * (0.32 if tree else 0.52))
	for y in range(-5, mini(6, REGION.y - foot.y)):
		for x in range(-radius, radius + 1):
			var distance := Vector2(float(x) / radius, y / 5.0).length()
			var density := 1.0 - smoothstep(0.15, 1.0, distance)
			tile.set_pixel(foot.x + x, foot.y + y, Color(0.03, 0.05, 0.06, density * 0.68))
	tile.blend_rect(obj, Rect2i(Vector2i.ZERO, obj.get_size()), center - obj.get_size() / 2)
	if not tree:
		# Scatter smaller fragments toward the opposite side of the cell.
		for i in 1 + variant % 3:
			var chip := obj.duplicate() as Image
			var size := rng.randi_range(8, 15) if i == 0 else rng.randi_range(4, 8)
			chip.resize(size, roundi(size / RTSCamera.DEPTH), Image.INTERPOLATE_LANCZOS)
			var scatter := Vector2i(Vector2(offset).rotated(i * 0.92 - 0.35) * 2.0)
			tile.blend_rect(chip, Rect2i(0, 0, size, size), center - scatter - chip.get_size() / 2)
	return tile

# Each atlas is a four-by-four sheet, ordered left to right.
const WIDE := ["war_factory", "tech_center", "refinery", "nuclear_reactor"]
const INDUSTRY := ["con_yard", "power_plant", "barracks", null,
	null, null, "airfield", "radar", "dock", "service", null,
	"weather_controller", "nuclear_silo", "ore_purifier", "pillbox", "tesla_coil"]
const FACILITIES := ["outpost", "oil", "hospital", "depot", "airstrip", "spy_satellite",
	"shroud_generator", "sensor", "cloning_center", "sentry_gun", "patriot", "flak_cannon",
	"grand_cannon", "prism_tower", "chronosphere", "iron_curtain"]
const CREW := {"gi":8, "engineer":9, "tesla_trooper":10, "sky_trooper":11,
	"tanya":12, "sniper":13, "spy":14, "guard_dog":15}
const TRUCK_WIDTH := {"mcv":52.0, "harvester":44.0}
const INFANTRY_WIDTH := 27.0
const DOG_WIDTH := 23.0
const DECK_PLANE_WIDTH := 34.0
const SUPPORT := ["chrono_legion", "flak_trooper", "desolator", "terrorist", "demolition", "psion",
	"pla", "pathfinder", "phase_ranger", "pulse_scout", "sky_lancer", "arc_guard", "conscript"]
# Each ground block holds 32 views with the same camera and heading order as the fleet.
const GROUND_WIDTH := {"ifv":40.0, "flak_track":42.0, "tank_destroyer":47.0, "demo_truck":44.0,
	"v3_launcher":52.0, "terror_drone":28.0, "apocalypse_tank":58.0, "prism_tank":46.0,
	"tesla_tank":48.0, "mirage_tank":45.0, "type99":54.0, "weishi":55.0, "hq9":54.0,
	"grizzly_tank":48.0, "rhino_tank":53.0, "type08":42.0, "type11":46.0}
const PLA_CREW := ["pla_marine", "pla_at", "pla_marksman", "engineer", "spy", "guard_dog"]
const PLA_MOTOR := ["type08", "type11", "mcv", "harvester"]
const PLA_TURRETS := ["type08", "harvester", "cutter", "guard_post"]
const PLA_SHIPS := ["type022", "type055", "cutter", "submarine", "ferry"]
const PLA_AIR := ["transport_heli", "z18", "h6k", "y20"]
const STRIKE_MODELS := {"wing_loong":0, "mq9":1, "okhotnik":2, "grizzly_tank":3, "rhino_tank":5}
const PLA_FLEET := {"carrier":0, "hainan":1, "j35":2}
const PLA_MODELS := {"type99":29, "weishi":31, "hq9":32, "j20":34}
const GROUND_TURRETS := {"ifv":10, "flak_track":11, "apocalypse_tank":12, "prism_tank":13,
	"tesla_tank":14, "mirage_tank":15, "harvester":16, "type99":30, "hq9":33}
const IFV_MOUNTS := {"guard_dog":17, "spy":18, "detonate":19, "charge":20, "control":21,
	"repair":22, "bullet":23, "sniper":24, "flak_trooper":25, "tesla":26, "chrono_beam":27, "radiation":28}

const FLEET_ICONS := ["carrier", "missile_ship", "aa_cruiser", "cutter", "ferry", "submarine",
	"red_cutter", "red_ferry", "transport_heli", "wing", "black_eagle", "kirov"]

# Each block has 8 x 4 views. Large models use 256px frames in the top half of the sheet.
const LARGE_MODELS := ["carrier", "missile_ship", "aa_cruiser", "kirov"]
const SMALL_MODELS := ["cutter", "ferry", "submarine", "dolphin", "squid", "wing", "black_eagle",
	"transport_heli", "red_cutter", "red_ferry", "naval_gun", "red_gun"]
const HEADINGS := 32
const FLEET_WIDTH := {"carrier":144.0, "hainan":126.0, "missile_ship":114.0, "aa_cruiser":96.0, "cutter":76.0,
	"ferry":70.0, "submarine":80.0, "dolphin":44.0, "squid":56.0,
	"wing":47.0, "j20":54.0, "transport_heli":60.0, "kirov":100.0, "h6k":86.0,
	"wing_loong":42.0, "mq9":43.0, "okhotnik":48.0, "type022":66.0, "type055":112.0}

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
	return _scaled_region(sheet, Rect2i(origin, size.floor()).grow(-2), faction, pixels)

func _scaled_region(sheet: Image, region: Rect2i, faction: String, pixels: int) -> Image:
	var img := sheet.get_region(region)
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	if maxi(img.get_width(), img.get_height()) > pixels:
		var size := (Vector2(img.get_size()) * pixels / maxi(img.get_width(), img.get_height())).round()
		img.resize(int(size.x), int(size.y), Image.INTERPOLATE_LANCZOS)
	return _paint_faction(img, faction)

func _paint_faction(img: Image, faction: String) -> Image:
	# Preserve windows and warning lights when changing the enamel.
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
	var portrait := portrait_key(building_id, faction)
	if has_portrait(portrait):
		img = portrait_image(portrait, false)
		var height := BUILDING_PX * 2 / 3 if building_id in WIDE else BUILDING_PX
		img.resize(BUILDING_PX, height, Image.INTERPOLATE_LANCZOS)
		img.fix_alpha_edges()
	elif building_id == "wall":
		img = _paint_faction(_get_sheet_image("ground").get_region(Rect2i(1024, 3840, 112, 112)), faction)
	elif building_id in WIDE:
		var sheet := _get_sheet_image("industry_wide")
		var index := WIDE.find(building_id)
		var cell := sheet.get_size() / 2
		img = _scaled_region(sheet, Rect2i(Vector2i(index % 2, index / 2) * cell, cell), faction, BUILDING_PX)
	elif building_id in INDUSTRY:
		img = _cell(_get_sheet_image("industry"), INDUSTRY.find(building_id), faction, BUILDING_PX)
	else:
		img = _cell(_get_sheet_image("facilities"), FACILITIES.find(building_id), faction, BUILDING_PX)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

const TRUCK_PX := 192
# The side-view shovel crosses the regular first column boundary in field_units.
const TRUCK_COLUMNS := [0, 320, 627, 940, 1254]
const TRUCK_FRAMES := 7

func _truck_frame(row: int, column: int) -> Rect2i:
	return Rect2i(TRUCK_COLUMNS[column], row * 314, TRUCK_COLUMNS[column + 1] - TRUCK_COLUMNS[column], 313).grow(-2)

func _direction_strip(sheet: Image, row: int, faction: String) -> ImageTexture:
	# From north to south in 30 degree steps. The other half is mirrored.
	var turns := _get_sheet_image("truck_turns")
	var regions := [Rect2i(24, row * 512, 420, 512), Rect2i(460, row * 512, 540, 512),
		_truck_frame(row, 3), _truck_frame(row, 0), _truck_frame(row, 1),
		Rect2i(1024, row * 512, 512, 512), _truck_frame(row, 2)]
	var strip := Image.create(TRUCK_FRAMES * TRUCK_PX, TRUCK_PX, false, Image.FORMAT_RGBA8)
	for i in TRUCK_FRAMES:
		var img := _scaled_region(turns if i in [0, 1, 5] else sheet, regions[i], faction, TRUCK_PX)
		if i == 1 or i == 5:
			img.resize(roundi(TRUCK_PX * 0.82), TRUCK_PX, Image.INTERPOLATE_LANCZOS)
		strip.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(i * TRUCK_PX, 0) + (Vector2i.ONE * TRUCK_PX - img.get_size()) / 2)
	strip.generate_mipmaps()
	return ImageTexture.create_from_image(strip)

func _fleet_texture(model: String) -> Texture2D:
	var sheet := _get_sheet_image("fleet")
	var rect := _fleet_model_rect(model)
	var img := sheet.get_region(rect)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

# 32 headings per block, 128px per vehicle frame and 160px on the PLA sheet.
func _ground_texture(index: int) -> ImageTexture:
	var img: Image
	if index >= 29:
		img = _get_sheet_image("pla_armor").get_region(Rect2i(0, (index - 29) * 640, 1280, 640))
	else:
		img = _get_sheet_image("ground").get_region(Rect2i(index % 4 * 1024, index / 4 * 512, 1024, 512))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _direction_block(sheet: String, index: int) -> ImageTexture:
	var atlas := _get_sheet_image(sheet)
	var height := atlas.get_width() / 2
	var img := atlas.get_region(Rect2i(0, index * height, atlas.get_width(), height))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _generate_unit_hull(unit_id: String, faction: String, black_eagle: bool) -> Texture2D:
	if unit_id in STRIKE_MODELS: return _direction_block("strike_units", STRIKE_MODELS[unit_id])
	if faction == "china":
		if unit_id in PLA_FLEET: return _direction_block("pla_fleet", PLA_FLEET[unit_id])
		if unit_id in PLA_MOTOR: return _direction_block("pla_motor", PLA_MOTOR.find(unit_id))
		if unit_id in PLA_SHIPS: return _direction_block("pla_vessels", PLA_SHIPS.find(unit_id))
		if unit_id in PLA_AIR: return _direction_block("pla_aviation", PLA_AIR.find(unit_id))
		if unit_id in PLA_CREW: return _direction_block("pla_personnel", PLA_CREW.find(unit_id))
	if unit_id in PLA_MODELS:
		return _ground_texture(PLA_MODELS[unit_id])
	if unit_id in FLEET_WIDTH:
		return _fleet_texture(_fleet_model(unit_id, faction, black_eagle))
	if unit_id in GROUND_WIDTH:
		return _ground_texture(GROUND_WIDTH.keys().find(unit_id))
	if unit_id in TRUCK_WIDTH:
		return _direction_strip(_get_sheet_image("field_units"), TRUCK_WIDTH.keys().find(unit_id), faction)
	var img: Image
	if unit_id == "sky_trooper":
		img = crew_portrait(unit_id, faction)
	else:
		var index := GROUND_CREW.find(unit_id)
		var sheet := _get_sheet_image("crew_%d" % (index / 5))
		var height := CREW_PX * 8
		img = sheet.get_region(Rect2i(0, index % 5 * height, POSES * CREW_PX, height))
		if unit_id in ["spy", "engineer", "guard_dog"]: img = _paint_faction(img, faction)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

# Each row faces a different compass direction. Columns are full articulated poses.
const CREW_PX := 96
const WALK_FRAMES := 8
const FIRING_FRAME := 9
const AIM := 10
const KNEEL := 11
const PRONE := 12
const RISE := 13
const WORK := 14
const POSES := 16
const GROUND_CREW := ["gi", "engineer", "tesla_trooper", "tanya", "sniper", "spy", "guard_dog",
	"chrono_legion", "flak_trooper", "desolator", "terrorist", "demolition", "psion", "pla",
	"pathfinder", "phase_ranger", "pulse_scout", "sky_lancer", "arc_guard", "conscript"]

func crew_portrait(id: String, faction: String) -> Image:
	if id in CREW: return _cell(_get_sheet_image("field_units"), CREW[id], faction, 384)
	return _cell(_get_sheet_image("specialists"), SUPPORT.find(id), faction, 384)

func _generate_unit_turret(unit_id: String, faction: String, mount: String) -> Texture2D:
	if faction == "china" and unit_id in PLA_TURRETS:
		return _direction_block("pla_motor", PLA_MOTOR.size() + PLA_TURRETS.find(unit_id))
	var def := GameData.faction_item(GameData.UNITS[unit_id], faction, "")
	if not bool(def.get("has_turret", false)):
		return null
	if unit_id in STRIKE_MODELS: return _direction_block("strike_units", STRIKE_MODELS[unit_id] + 1)
	if unit_id == "cutter":
		return _fleet_texture("red_gun" if faction == "soviet" else "naval_gun")
	var index: int = GROUND_TURRETS[unit_id] if mount.is_empty() else IFV_MOUNTS[mount]
	return _ground_texture(index)

# -----------------------------------------------------------------------------
# Sidebar Cameo Icon & Faction Crest Generators
# -----------------------------------------------------------------------------
const CAMEO_W := 128
const CAMEO_H := 72

func command_texture(faction: String) -> Texture2D:
	return preload("res://art/pla_console.png") if faction == "china" else UITheme.COMMAND

func _get_cameo_bg(faction: String) -> Image:
	if not _cameo_bg_cache.has(faction):
		var region := Rect2i(304 if faction == "soviet" else 0, 360, CAMEO_W, CAMEO_H)
		_cameo_bg_cache[faction] = command_texture(faction).get_image().get_region(region)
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
				offset.y -= roundi(src.get_height() * 9.0 / 80.0)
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
	var badge := portrait_image("china")
	badge.resize(128, 128, Image.INTERPOLATE_LANCZOS)
	_crest_cache["china"] = ImageTexture.create_from_image(badge)
	for i in 2:
		var crest := AtlasTexture.new()
		crest.atlas = UITheme.CONSOLE
		crest.region = Rect2(i * 96, 480, 96, 96)
		_crest_cache["allied" if i == 0 else "soviet"] = crest

func _make_solid_tex(w: int, h: int, col: Color) -> Texture2D:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)
