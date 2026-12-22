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
const ALL_COUNTRIES := COUNTRIES.china + COUNTRIES.allied + COUNTRIES.soviet
const UAVS := ["wing_loong", "mq9", "okhotnik"]
const RIFLEMEN := ["gi", "conscript", "pla"]
const DROP_BASES := {"美国":"airfield", "中国":"air_base"}
const PARATROOPERS := RIFLEMEN + ["engineer"]
const FIGHTERS := ["wing", "j20"]
const WHEELED_UNITS := ["harvester", "ifv", "flak_track", "demo_truck", "v3_launcher", "weishi", "hq9", "type08", "type11"]
const AIR_SLOTS: int = WorldDefs.AIR_SLOTS
const LAB_BLUEPRINTS: Dictionary = WorldDefs.LAB_BLUEPRINTS
const TRAINING_SITES: Dictionary = WorldDefs.TRAINING_SITES
const SABOTAGE_DURATION: float = WorldDefs.SABOTAGE_DURATION
const VETERAN_XP: float = WorldDefs.VETERAN_XP

const FACTIONS: Dictionary = WorldDefs.FACTIONS
const ARMOR_MULTIPLIERS: Dictionary = WorldDefs.ARMOR_MULTIPLIERS
const HEALTH_SCALE := 1.25
const WEAPON_DAMAGE_SCALE := 0.90
const ARMOR_DAMAGE_TAKEN := 0.90
const COMBAT_DAMAGE_SCALE := WEAPON_DAMAGE_SCALE * ARMOR_DAMAGE_TAKEN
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

static func country_faction(country: String) -> String:
	for faction in COUNTRIES:
		if country in COUNTRIES[faction]: return faction
	return ""

static func country_description(country: String) -> String:
	var side: String = FACTIONS[country_faction(country)].short_name
	if country == "美国": return "盟军 · 空指部空降老兵，MQ-9 无人机精确打击"
	if country == "俄罗斯": return "俄军 · 磁暴坦克与猎人重型无人机，擅长压制密集目标"
	if country == "韩国": return "盟军 · 黑鹰战机配备重型空地导弹"
	if country == "中国": return "解放军 · 三人协同，99式坦克行进射击，卫士五发齐射\n翼龙无人机、红旗-9、歼-20、轰-6K、福建舰和075型两栖攻击舰\n运-20 战略空投，东风-5C 远程打击"
	for item in UNITS.values():
		if item.get("country") == country: return side + " · " + item.name
	for item in BUILDINGS.values():
		if item.get("country") == country: return side + " · " + item.name
	return side

static func country_allows(item: Dictionary, country: String) -> bool:
	return not item.has("country") or item.country == country

const CHINA_VARIANTS := ["spy", "carrier", "submarine", "transport_heli", "spy_satellite", "nuclear_reactor"]

static func producer_faction(item: Dictionary, country: String, origin := "") -> String:
	# Existing transports from captured Allied factories retain their origin.
	if item.id == "transport_heli" and origin == "allied": return origin
	if country == "中国" and item.id in CHINA_VARIANTS: return "china"
	return item.faction

static func faction_item(item: Dictionary, faction: String, country: String) -> Dictionary:
	var item_id: String = item.id
	var eff_country := country if item_id == "wing" else ""
	var cache_key := item_id + "|" + faction + "|" + eff_country
	if _faction_item_cache.has(cache_key):
		return _faction_item_cache[cache_key]

	var allied := faction == "allied"
	var china := faction == "china"
	var d := item.duplicate()
	d.hp = roundi(item.hp * HEALTH_SCALE)
	match item_id:
		"tech_center":
			if china: d.desc = "解锁卫士火箭炮、歼-20、轰-6K、055型驱逐舰、福建舰、反装甲导弹阵地和东风-5C 战略核导弹。"
			elif faction == "soviet": d.desc = "解锁天启坦克、基洛夫空艇、心灵控制兵、导弹战舰、复制中心和超级武器。"
		"harvester":
			d.name = "超时空采矿车" if allied else ("护卫采矿车" if china else "武装采矿车")
			d.desc = "采满后传送回精炼厂卸矿。" if allied else "运矿时自动防卫，沿地面路线返回精炼厂。"
			if not allied:
				d.has_turret = true
				d.weapon = UNITS.conscript.weapon.duplicate()
				d.weapon.range = 120.0 if china else 112.0
				if china: d.weapon.cooldown = 0.48
				d.weapon.erase("can_hit_air")
		"mcv": d.name = FACTIONS[faction].short_name + "基地车"
		"transport_heli":
			if china: d.name = "直-20 运输直升机"
		"spy":
			if china: d.name = "情报侦察员"
		"engineer":
			if china: d.name = "工程兵"
		"guard_dog":
			if china: d.name = "昆明犬"
		"ferry": d.name = "气垫登陆艇" if china else FACTIONS[faction].short_name + item.name
		"service", "dock":
			d.name = FACTIONS[faction].short_name + item.name
		"power_plant": d.name = "发电厂" if allied else ("综合能源站" if china else "磁能反应炉")
		"nuclear_reactor":
			if china: d.name = "核电厂"
		"submarine":
			if china:
				d.name = "攻击型核潜艇"
				d.speed = 104.0
				d.sight = 10
				d.weapon = item.weapon.merged({"range":320.0, "damage":210}, true)
				d.desc = "核动力潜艇，视野 10 格，可用声呐搜潜，以鱼雷攻击舰艇和船厂。开火后短暂暴露。"
		"carrier":
			if china:
				d.name = "福建舰"
				d.speed = 52.0
				d.weapon = item.weapon.merged({"range":1920.0, "speed":235.0, "cooldown":3.0, "splash":40.0, "damage":360}, true)
				d.desc = "搭载歼-35 隐身舰载机，初始 3 架，一星 4 架，三星 5 架。近距可被发现，投弹或召回后显形。"
		"cutter":
			if china:
				d.name = "导弹护卫舰"
				d.speed = 120.0
				d.weapon = {"damage": 100, "cooldown": 1.0, "range": 240.0, "damage_type":"rocket", "proj_type":"rocket", "speed":460.0, "can_hit_air":true}
				d.desc = "导弹兼顾海面、岸上和空中目标，近程深弹反潜。"
			elif not allied:
				d.name = "海蝎"
				d.speed = 128.0
				d.erase("sonar")
				d.erase("depth_charge")
				d.weapon = UNITS.flak_track.weapon.merged({"range":288.0}, true)
				d.desc = "沿水域巡逻，兼顾防空。"
		"wing":
			if country == "韩国":
				d.name = "黑鹰战机"
				d.weapon = item.weapon.merged({"damage": 240, "range": 336.0, "speed": 700.0}, true)
				d.desc = "重型空地导弹基础伤害 240。发射后返航，通电补给后继续任务。"
	if item_id == "flak_track" or item_id == "flak_trooper" or (item_id == "cutter" and faction == "soviet"):
		d.anti_air_weapon = d.weapon.merged({"proj_type": "flak", "can_hit_air": true, "air_only": true}, true)
	_faction_item_cache[cache_key] = d
	return d

static func get_building_def(id: String) -> Dictionary:
	return BUILDINGS.get(id, {})

static func get_unit_def(id: String) -> Dictionary:
	return UNITS.get(id, {})

static func sortie_size(vessel: Dictionary, vet_rank: int) -> int:
	# Veteran and elite are stored as ranks 1 and 2, displayed as one and three stars.
	if vessel.id == "carrier": return vessel.squad_size + vet_rank
	return vessel.get("squad_size", 1)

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
	var matchup := float(ARMOR_MULTIPLIERS.get(damage_type, {}).get(armor_type, 1.0))
	# The Iron Curtain eliminates exposed infantry regardless of their health.
	return matchup if damage_type == "iron" else matchup * COMBAT_DAMAGE_SCALE
