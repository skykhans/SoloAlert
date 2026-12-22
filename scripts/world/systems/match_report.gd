extends RefCounted
## Post-match comparison. Enemy totals are never displayed in the live battle log.

var samples := PackedVector3Array()
var enemy_samples := PackedVector3Array()
var timeline := PackedStringArray()
var _last_combat := Vector2i.ZERO
var kills := {}
var investment := 0
var destroyed := 0

func sample(world: BattleWorld, last := false) -> void:
	if not samples.is_empty() and not last and world.elapsed_time < samples[-1].x + 30.0: return
	var enemy := Vector3(world.elapsed_time, 0, 0)
	for t in world.team_state:
		if world.allied(0, t) or world.team_state[t].get("eliminated", false): continue
		enemy.y += world.get_credits(t)
		enemy.z += _strength(world, t)
	var stats: Dictionary = world.team_state[0].stats
	var combat := Vector2i(stats.units_killed, stats.units_lost)
	var change := combat - _last_combat
	if change != Vector2i.ZERO and not samples.is_empty():
		add_event(world.elapsed_time, world.tr("REPORT_ENGAGEMENT") % [_clock(samples[-1].x), change.x, change.y])
	_last_combat = combat
	_append(samples, Vector3(world.elapsed_time, world.get_credits(0), _strength(world, 0)))
	_append(enemy_samples, enemy)

func _strength(world: BattleWorld, team: int) -> int:
	var count := world._team_units_ref(team).size()
	for unit in world._team_units_ref(team): count += EntityBase.Logistics.passenger_count(unit)
	for site in world._team_buildings_ref(team): count += site.passengers.size()
	return count

func _append(series: PackedVector3Array, point: Vector3) -> void:
	if not series.is_empty() and is_equal_approx(series[-1].x, point.x): series[-1] = point
	else: series.append(point)

func _clock(time: float) -> String:
	return "%02d:%02d" % [int(time) / 60, int(time) % 60]

func add_event(time: float, text: String) -> void:
	timeline.append(_clock(time) + "    " + text)

func record_kill(victim: EntityBase) -> void:
	destroyed += int(victim.def_data.get("cost", 0))
	var attacker := victim.last_attacker
	if is_instance_valid(attacker) and attacker.team == 0 and attacker.is_unit() and victim.is_unit():
		var name := attacker.display_name
		kills[name] = kills.get(name, 0) + 1

func capture() -> Dictionary:
	return {"samples": samples.duplicate(), "enemy_samples": enemy_samples.duplicate(),
		"timeline": timeline.duplicate(), "last_combat": _last_combat,
		"kills": kills.duplicate(), "investment": investment, "destroyed": destroyed}

func restore(data: Dictionary, stats: Dictionary) -> void:
	samples = data.samples
	enemy_samples = data.get("enemy_samples", PackedVector3Array())
	timeline = data.get("timeline", PackedStringArray())
	_last_combat = data.get("last_combat", Vector2i(stats.units_killed, stats.units_lost))
	kills = data.kills
	investment = data.investment
	destroyed = data.destroyed
