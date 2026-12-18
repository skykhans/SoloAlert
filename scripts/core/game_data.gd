extends Node
## Central database facade for factions, buildings, units, weapons, terrain, and balance rules.

const WorldDefs := preload("res://scripts/core/data/world_defs.gd")
const BuildingDefs := preload("res://scripts/core/data/building_defs.gd")
const UnitDefs := preload("res://scripts/core/data/unit_defs.gd")

const TILE_SIZE: int = WorldDefs.TILE_SIZE
const MAP_WIDTH: int = WorldDefs.MAP_WIDTH
const MAP_HEIGHT: int = WorldDefs.MAP_HEIGHT

const BUILD_RADIUS_TILES: int = WorldDefs.BUILD_RADIUS_TILES
const ORE_UNIT_VALUE: int = WorldDefs.ORE_UNIT_VALUE
const GEM_UNIT_VALUE: int = WorldDefs.GEM_UNIT_VALUE
const SUPERWEAPON_COOLDOWN: float = WorldDefs.SUPERWEAPON_COOLDOWN
const SUPPORT_COOLDOWN: float = WorldDefs.SUPPORT_COOLDOWN
const POWER_COOLDOWNS: Dictionary = WorldDefs.POWER_COOLDOWNS

const COLORS: Array = WorldDefs.COLORS

enum Team {
	PLAYER = 0,
	ENEMY = 1,
	NEUTRAL = 8,
}

const TileType := WorldDefs.TileType

const COUNTRIES: Dictionary = WorldDefs.COUNTRIES
const RIFLEMEN := ["gi", "conscript", "pla"]
const FIGHTERS := ["wing", "j20"]
const AIR_SLOTS: int = WorldDefs.AIR_SLOTS
const LAB_BLUEPRINTS: Dictionary = WorldDefs.LAB_BLUEPRINTS
const TRAINING_SITES: Dictionary = WorldDefs.TRAINING_SITES
const SABOTAGE_DURATION: float = WorldDefs.SABOTAGE_DURATION
const VETERAN_XP: float = WorldDefs.VETERAN_XP

const FACTIONS: Dictionary = WorldDefs.FACTIONS
const ARMOR_MULTIPLIERS: Dictionary = WorldDefs.ARMOR_MULTIPLIERS
const BUILDINGS: Dictionary = BuildingDefs.BUILDINGS
const UNITS: Dictionary = UnitDefs.UNITS
const MAPS: Array = WorldDefs.MAPS

# Precomputed O(1) lookup sets to avoid per-frame Array literal allocations in hot combat paths.
const WATER_LINE_PROJ := {"torpedo": true, "depth_charge": true, "echo": true, "grip": true}
const NON_BUILDING_PROJ := {"grip": true, "echo": true, "control": true}
const NO_FORCE_FIRE_PROJ := {"charge": true, "control": true, "detonate": true, "radiation": true}
const NON_CONTROL_UNITS := {"psion": true, "guard_dog": true, "terror_drone": true, "harvester": true}

static var _faction_item_cache: Dictionary = {}

func _ready() -> void:
	var validator := preload("res://scripts/core/data/definition_validator.gd").new()
	validator.validate()
	if not validator.failures.is_empty():
		for message in validator.failures: push_error(message)
		get_tree().quit(1)

func _exit_tree() -> void:
	_faction_item_cache.clear()

static func country_description(country: String) -> String:
	var side := "盟军" if country in COUNTRIES.allied else "苏军"
	if country == "美国": return "盟军 · 空指部提供空降部队"
	if country == "韩国": return "盟军 · 黑鹰战机配备重型空地导弹"
	if country == "中国": return "苏军 · 解放军三人协同，99式行进射击，卫士五发齐射\n红旗-9 远程防空，歼-20 隐身突袭，可训练间谍和建造航母"
	for item in UNITS.values():
		if item.get("country") == country: return side + " · " + item.name
	for item in BUILDINGS.values():
		if item.get("country") == country: return side + " · " + item.name
	return side

static func rifleman(faction: String, country: String) -> String:
	if faction == "allied": return "gi"
	return "pla" if country == "中国" else "conscript"

static func country_allows(item: Dictionary, country: String) -> bool:
	if item.id == "conscript": return country != "中国"
	return not item.has("country") or item.country == country

static func producer_faction(item: Dictionary, country: String) -> String:
	if country == "中国" and item.id in ["spy", "carrier"]: return "both"
	return item.faction

static func faction_item(item: Dictionary, faction: String, country: String) -> Dictionary:
	var item_id: String = item.id
	var eff_country := country if item_id == "wing" else ""
	var cache_key := item_id + "|" + faction + "|" + eff_country
	if _faction_item_cache.has(cache_key):
		return _faction_item_cache[cache_key]

	var allied := faction == "allied"
	var d := item.duplicate()
	match item_id:
		"harvester":
			d.name = "超时空采矿车" if allied else "武装采矿车"
			d.desc = "采满后传送回精炼厂卸矿。" if allied else "运矿时自动防卫，沿地面路线返回精炼厂。"
			if not allied:
				d.has_turret = true
				d.weapon = UNITS.conscript.weapon.duplicate()
				d.weapon.erase("can_hit_air")
		"mcv": d.name = "盟军基地车" if allied else "苏军基地车"
		"power_plant": d.name = "发电厂" if allied else "磁能反应炉"
		"service": d.name = "盟军维修厂" if allied else "苏军维修厂"
		"dock": d.name = "盟军船厂" if allied else "苏军船厂"
		"ferry": d.name = "盟军两栖运输艇" if allied else "苏军两栖运输艇"
		"cutter":
			d.name = "驱逐舰" if allied else "海蝎"
			if not allied:
				d.erase("sonar")
				d.erase("depth_charge")
				d.weapon = UNITS.flak_track.weapon
				d.desc = "沿水域巡逻，兼顾防空。"
		"wing":
			if country == "韩国":
				d.name = "黑鹰战机"
				d.weapon = item.weapon.merged({"damage": 75}, true)
				d.desc = "重型空地导弹基础伤害75。发射后返航，通电补给后继续任务。"
	if item_id == "flak_track" or item_id == "flak_trooper" or (item_id == "cutter" and not allied):
		d.anti_air_weapon = d.weapon.merged({"proj_type": "flak", "can_hit_air": true, "air_only": true}, true)
	_faction_item_cache[cache_key] = d
	return d

static func get_building_def(id: String) -> Dictionary:
	return BUILDINGS.get(id, {})

static func get_unit_def(id: String) -> Dictionary:
	return UNITS.get(id, {})

const STRUCTURE_TRACKS := ["building", "defense"]
const UNIT_TRACKS := ["infantry", "vehicle", "air", "naval"]
const TRACKS := STRUCTURE_TRACKS + UNIT_TRACKS
const READY_ORIGIN := {"building":"ready_faction", "defense":"defense_faction"}

static func production_track(id: String) -> String:
	if BUILDINGS.has(id): return "defense" if BUILDINGS[id].tab == "defense" else "building"
	if not UNITS.has(id): return ""
	var item: Dictionary = UNITS[id]
	if item.tab == "infantry": return "infantry"
	if producer_for(item) == "dock": return "naval"
	return "air" if item.get("is_air", false) else "vehicle"

static func producer_for(item: Dictionary) -> String:
	if item.has("producer"): return item.producer
	match item.tab:
		"infantry": return "barracks"
		"vehicle": return "war_factory"
		_: return "con_yard"

static func can_force_fire(weapon: Dictionary) -> bool:
	return not weapon.is_empty() and not weapon.get("air_only", false) and not weapon.get("infantry_only", false) and not weapon.get("vehicle_only", false) and not weapon.get("naval_only", false) and not NO_FORCE_FIRE_PROJ.has(weapon.proj_type)

static func can_control(item: Dictionary) -> bool:
	return item.has("weapon") and not item.get("is_air", false) and not item.has("capacity") and producer_for(item) != "dock" and not NON_CONTROL_UNITS.has(item.id)

static func get_damage_multiplier(damage_type: String, armor_type: String) -> float:
	if ARMOR_MULTIPLIERS.has(damage_type):
		return float(ARMOR_MULTIPLIERS[damage_type].get(armor_type, 1.0))
	return 1.0
