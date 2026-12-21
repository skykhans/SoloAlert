extends RefCounted
## Player-only time series and combat attribution. Alliance scoring remains separate.

var samples := PackedVector3Array()
var kills := {}
var investment := 0
var destroyed := 0

func sample(world: BattleWorld, last := false) -> void:
	if not samples.is_empty() and not last and world.elapsed_time < samples[-1].x + 30.0: return
	var count := world._team_units_ref(0).size()
	for unit in world._team_units_ref(0): count += EntityBase.Logistics.passenger_count(unit)
	for site in world._team_buildings_ref(0): count += site.passengers.size()
	var point := Vector3(world.elapsed_time, world.get_credits(0), count)
	if not samples.is_empty() and is_equal_approx(samples[-1].x, point.x): samples[-1] = point
	else: samples.append(point)

func record_kill(victim: EntityBase) -> void:
	destroyed += int(victim.def_data.get("cost", 0))
	var attacker := victim.last_attacker
	if is_instance_valid(attacker) and attacker.team == 0 and attacker.is_unit() and victim.is_unit():
		var name := attacker.display_name
		kills[name] = kills.get(name, 0) + 1

func capture() -> Dictionary:
	return {"samples": samples.duplicate(), "kills": kills.duplicate(), "investment": investment, "destroyed": destroyed}

func restore(data: Dictionary) -> void:
	samples = data.samples
	kills = data.kills
	investment = data.investment
	destroyed = data.destroyed
