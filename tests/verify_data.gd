extends Node
## Static validation of unit/building definition dictionaries.
## Catches typos in field names, dangling prerequisite IDs, invalid enums and non-positive stats
## before they surface as silent `Dictionary.get()` fallbacks at runtime.

const UNIT_FIELDS := {
	"id": TYPE_STRING, "name": TYPE_STRING, "desc": TYPE_STRING, "faction": TYPE_STRING, "tab": TYPE_STRING,
	"country": TYPE_STRING, "producer": TYPE_STRING, "cost": TYPE_INT, "build_time": TYPE_FLOAT, "hp": TYPE_INT,
	"speed": TYPE_FLOAT, "sight": TYPE_INT, "armor": TYPE_STRING, "radius": TYPE_FLOAT, "requires": TYPE_ARRAY,
	"weapon": TYPE_DICTIONARY, "deployed_weapon": TYPE_DICTIONARY, "anti_air_weapon": TYPE_DICTIONARY,
	"crushable": TYPE_BOOL, "can_crush": TYPE_BOOL, "has_turret": TYPE_BOOL, "is_air": TYPE_BOOL,
	"is_drone": TYPE_BOOL, "capacity": TYPE_INT, "submerged": TYPE_BOOL, "sonar": TYPE_BOOL,
	"depth_charge": TYPE_DICTIONARY, "detect_spy": TYPE_BOOL, "can_deploy": TYPE_BOOL, "deploy_building": TYPE_STRING,
	"can_capture": TYPE_BOOL, "can_cloak": TYPE_BOOL, "can_chrono_blink": TYPE_BOOL, "can_harvest": TYPE_BOOL,
	"harvest_capacity": TYPE_INT, "harvest_rate": TYPE_FLOAT, "self_heal": TYPE_FLOAT,
	"marine_animal": TYPE_BOOL, "c4_building_damage": TYPE_INT, "squad_size": TYPE_INT, "plane_hp": TYPE_INT,
	"carrier": TYPE_BOOL, "fuse": TYPE_FLOAT, "reveal_time": TYPE_FLOAT,
}
const BUILDING_FIELDS := {
	"id": TYPE_STRING, "name": TYPE_STRING, "desc": TYPE_STRING, "faction": TYPE_STRING, "tab": TYPE_STRING,
	"country": TYPE_STRING, "size": TYPE_VECTOR2I, "cost": TYPE_INT, "build_time": TYPE_FLOAT, "hp": TYPE_INT,
	"power": TYPE_INT, "sight": TYPE_INT, "armor": TYPE_STRING, "requires": TYPE_ARRAY, "requires_power": TYPE_BOOL,
	"provides": TYPE_STRING, "weapon": TYPE_DICTIONARY, "superweapon": TYPE_STRING, "support": TYPE_STRING,
	"spawns_harvester": TYPE_BOOL, "ore_bonus": TYPE_FLOAT, "capacity": TYPE_INT, "sensor": TYPE_BOOL,
	"chain_splits": TYPE_INT, "radius": TYPE_FLOAT, "squad_size": TYPE_INT, "explode_on_death": TYPE_BOOL,
}
const WEAPON_FIELDS := {
	"damage": TYPE_INT, "cooldown": TYPE_FLOAT, "range": TYPE_FLOAT, "min_range": TYPE_FLOAT, "damage_type": TYPE_STRING,
	"proj_type": TYPE_STRING, "speed": TYPE_FLOAT, "splash": TYPE_FLOAT, "can_hit_air": TYPE_BOOL, "air_only": TYPE_BOOL,
	"infantry_only": TYPE_BOOL, "vehicle_only": TYPE_BOOL, "naval_only": TYPE_BOOL, "anti_sub": TYPE_BOOL,
	"prefer_vehicles": TYPE_BOOL, "chain_splits": TYPE_INT, "fuse": TYPE_FLOAT, "reveal_time": TYPE_FLOAT,
}
const FACTIONS := ["allied", "soviet", "both"]
const UNIT_TABS := ["infantry", "vehicle", "none"]
const BUILDING_TABS := ["main", "defense", "neutral", "none"]
const ARMORS := ["light", "medium", "heavy", "building"]
# Projectile handlers must reference each proj_type literally in one of these sources.
const PROJ_SOURCES := [
	"res://scripts/world/entities/projectile_fx.gd",
	"res://scripts/world/systems/combat_system.gd",
	"res://scripts/world/entities/unit.gd",
]

var failures: Array[String] = []
var checks := 0
var _proj_source := ""

func fail(where: String, msg: String) -> void:
	failures.append(where + ": " + msg)
	printerr("[FAIL] ", where, ": ", msg)

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	for path in PROJ_SOURCES:
		_proj_source += FileAccess.get_file_as_string(path)
	var known_requires := {}
	for id in GameData.BUILDINGS:
		known_requires[id] = true
		var provides = GameData.BUILDINGS[id].get("provides")
		if provides is String: known_requires[provides] = true
	var all_countries: Array = GameData.COUNTRIES.allied + GameData.COUNTRIES.soviet

	for id in GameData.UNITS:
		var d: Dictionary = GameData.UNITS[id]
		var w := "unit." + str(id)
		_check_common(w, id, d, UNIT_FIELDS, UNIT_TABS, known_requires, all_countries)
		_positive(w, d, ["speed", "radius"])
		if d.has("producer") and not GameData.BUILDINGS.has(d.producer): fail(w, "unknown producer '%s'" % d.producer)
		if d.has("deploy_building") and not GameData.BUILDINGS.has(d.deploy_building): fail(w, "unknown deploy_building '%s'" % d.deploy_building)
		for key in ["weapon", "deployed_weapon", "anti_air_weapon"]:
			if d.get(key) is Dictionary: _check_weapon(w + "." + key, d[key])
	for id in GameData.BUILDINGS:
		var d: Dictionary = GameData.BUILDINGS[id]
		var w := "building." + str(id)
		_check_common(w, id, d, BUILDING_FIELDS, BUILDING_TABS, known_requires, all_countries)
		if d.get("size") is Vector2i and (d.size.x <= 0 or d.size.y <= 0): fail(w, "size must be positive")
		if d.get("weapon") is Dictionary: _check_weapon(w + ".weapon", d.weapon)
		if (d.has("superweapon") or d.has("support")) and not GameData.POWER_COOLDOWNS.has(id):
			fail(w, "power building has no POWER_COOLDOWNS entry")

	# Faction variants produced at runtime must remain internally consistent too.
	for id in GameData.UNITS:
		for faction in ["allied", "soviet"]:
			for country in GameData.COUNTRIES[faction]:
				var v: Dictionary = GameData.faction_item(GameData.UNITS[id], faction, country)
				if v.get("weapon") is Dictionary: _check_weapon("variant.%s.%s" % [id, country], v.weapon)

	_report_unread_fields()
	print("Data checks: %d, failures: %d (units=%d, buildings=%d)" % [checks, failures.size(), GameData.UNITS.size(), GameData.BUILDINGS.size()])
	if failures.is_empty():
		print("ALL TESTS PASSED!")
		get_tree().quit(0)
	else:
		get_tree().quit(1)

func _check_common(w: String, id: String, d: Dictionary, fields: Dictionary, tabs: Array, known_requires: Dictionary, countries: Array) -> void:
	for key in d:
		checks += 1
		if not fields.has(key):
			fail(w, "unknown field '%s' (typo or missing from validator whitelist)" % key)
		elif not _type_ok(d[key], fields[key]):
			fail(w, "field '%s' expected %s, got %s" % [key, type_string(fields[key]), type_string(typeof(d[key]))])
	for key in ["id", "name", "faction", "tab", "cost", "build_time", "hp", "sight", "armor", "requires", "desc"]:
		checks += 1
		if not d.has(key): fail(w, "missing required field '%s'" % key)
	if d.get("id") != id: fail(w, "id '%s' does not match dictionary key" % d.get("id"))
	if not FACTIONS.has(d.get("faction")): fail(w, "invalid faction '%s'" % d.get("faction"))
	if not tabs.has(d.get("tab")): fail(w, "invalid tab '%s'" % d.get("tab"))
	if not ARMORS.has(d.get("armor")): fail(w, "invalid armor '%s'" % d.get("armor"))
	if d.has("country") and not countries.has(d.country): fail(w, "invalid country '%s'" % d.country)
	if float(d.get("cost", -1)) < 0: fail(w, "cost must be >= 0")
	_positive(w, d, ["build_time", "hp", "sight"])
	for req in d.get("requires", []):
		checks += 1
		if not known_requires.has(req): fail(w, "requires unknown building '%s'" % req)

func _check_weapon(w: String, weapon: Dictionary) -> void:
	for key in weapon:
		checks += 1
		if not WEAPON_FIELDS.has(key):
			fail(w, "unknown weapon field '%s'" % key)
		elif not _type_ok(weapon[key], WEAPON_FIELDS[key]):
			fail(w, "weapon field '%s' expected %s, got %s" % [key, type_string(WEAPON_FIELDS[key]), type_string(typeof(weapon[key]))])
	for key in ["damage", "cooldown", "range", "proj_type"]:
		checks += 1
		if not weapon.has(key): fail(w, "missing weapon field '%s'" % key)
	if weapon.has("damage_type") and not GameData.ARMOR_MULTIPLIERS.has(weapon.damage_type):
		fail(w, "damage_type '%s' has no armor multipliers" % weapon.damage_type)
	if float(weapon.get("damage", 0)) < 0: fail(w, "damage must be >= 0")
	_positive(w, weapon, ["cooldown", "range"])
	if float(weapon.get("min_range", 0.0)) >= float(weapon.get("range", INF)): fail(w, "min_range must be < range")
	if weapon.get("air_only", false) and not weapon.get("can_hit_air", false): fail(w, "air_only requires can_hit_air")
	var proj := str(weapon.get("proj_type", ""))
	if proj != "" and not _proj_source.contains("\"%s\"" % proj): fail(w, "proj_type '%s' has no handler" % proj)

## Warn (not fail) about whitelisted fields that no gameplay script ever reads; they are balance knobs with no effect.
func _report_unread_fields() -> void:
	var code := ""
	var stack: Array[String] = ["res://scripts"]
	while not stack.is_empty():
		var dir_path: String = stack.pop_back()
		for sub in DirAccess.get_directories_at(dir_path): stack.append(dir_path + "/" + sub)
		for file in DirAccess.get_files_at(dir_path):
			if file.ends_with(".gd") and not file.ends_with("_defs.gd"):
				code += FileAccess.get_file_as_string(dir_path + "/" + file) + "\n"
	var used := {}
	for table in [GameData.UNITS, GameData.BUILDINGS]:
		for id in table:
			for key in table[id]: used[key] = true
			for wkey in ["weapon", "deployed_weapon"]:
				if table[id].get(wkey) is Dictionary:
					for key in table[id][wkey]: used[key] = true
	var re := RegEx.new()
	for key in used:
		re.compile("(\\.|\")" + key + "\\b")
		if re.search(code) == null:
			print("[WARN] field '%s' is defined in data but never read by gameplay scripts" % key)

func _positive(w: String, d: Dictionary, keys: Array) -> void:
	for key in keys:
		if d.has(key):
			checks += 1
			if float(d[key]) <= 0.0: fail(w, "'%s' must be > 0 (got %s)" % [key, d[key]])

func _type_ok(value: Variant, expected: int) -> bool:
	var t := typeof(value)
	if t == expected: return true
	# Numeric literals are often written as int where float is meant (e.g. build_time 1).
	if expected == TYPE_FLOAT and t == TYPE_INT: return true
	return false
