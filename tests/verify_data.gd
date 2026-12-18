extends Node

# Projectile handlers must reference each proj_type literally in one of these sources.
const PROJ_SOURCES := [
	"res://scripts/world/entities/projectile_fx.gd",
	"res://scripts/world/systems/combat_system.gd",
	"res://scripts/world/entities/unit.gd",
]

func _ready() -> void:
	var validator := preload("res://scripts/core/data/definition_validator.gd").new()
	validator.validate()
	var code := ""
	for path in PROJ_SOURCES:
		code += FileAccess.get_file_as_string(path)
	for proj in validator.projectiles:
		if not code.contains('"%s"' % proj): validator.fail(proj, "no projectile handler")
	for change in [{"min_ragne": 1.0}, {"range": []}, {"min_range": -1}, {"min_range": GameData.UNITS.gi.weapon.range}]:
		var invalid: Dictionary = GameData.UNITS.gi.weapon.merged(change, true)
		var probe := preload("res://scripts/core/data/definition_validator.gd").new()
		probe._check_weapon("probe", invalid)
		if probe.failures.size() != 1 or not probe.failures[0].contains(change.keys()[0]):
			validator.fail("probe", "invalid weapon field was not identified: " + str(change))
	for message in validator.failures: printerr("[FAIL] ", message)
	var failures := validator.failures
	var checks := validator.checks
	_report_unread_fields()
	print("Data checks: %d, failures: %d (units=%d, buildings=%d)" % [checks, failures.size(), GameData.UNITS.size(), GameData.BUILDINGS.size()])
	if failures.is_empty():
		print("ALL TESTS PASSED!")
		get_tree().quit(0)
	else:
		get_tree().quit(1)

## Warn (not fail) about whitelisted fields that no gameplay script ever reads; they are balance knobs with no effect.
func _report_unread_fields() -> void:
	var code := ""
	var stack: Array[String] = ["res://scripts"]
	while not stack.is_empty():
		var dir_path: String = stack.pop_back()
		for sub in DirAccess.get_directories_at(dir_path): stack.append(dir_path + "/" + sub)
		for file in DirAccess.get_files_at(dir_path):
			if file.ends_with(".gd") and not file.ends_with("_defs.gd") and file != "definition_validator.gd":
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
