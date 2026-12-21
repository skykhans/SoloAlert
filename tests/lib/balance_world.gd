extends BattleWorld
## Observe real deliveries and kills. These counters live outside the save being tested.

class TrackedProduction extends "res://scripts/world/systems/production_system.gd":
	var metrics: Array

	func manual_factory_control(_team: int) -> bool:
		return false

	func spawn_produced_unit(t: int, id: String, factory: Building) -> bool:
		if not super.spawn_produced_unit(t, id, factory): return false
		var row: Dictionary = metrics[t]
		if row.first_unit < 0: row.first_unit = world.elapsed_time
		row.produced[id] = row.produced.get(id, 0) + 1
		return true

	func place_building(t: int, id: String, origin: Vector2i, free_spawn := false, faction := "") -> Building:
		var site := super.place_building(t, id, origin, free_spawn, faction)
		if site == null or t == GameData.Team.NEUTRAL: return site
		var row: Dictionary = metrics[t]
		if id == "tech_center" and row.tech < 0: row.tech = world.elapsed_time
		if id == "con_yard" and row.expansion < 0 and world.count_building_type(t, id) == 2:
			row.expansion = world.elapsed_time
		return site

var metrics: Array = []

func _ready() -> void:
	super._ready()
	production = TrackedProduction.new(self)
	production.metrics = metrics

func start_match(config: Dictionary) -> void:
	metrics.clear()
	for seat in config.seats:
		metrics.append({"first_unit": -1.0, "combat": -1.0, "tech": -1.0, "expansion": -1.0,
			"produced": {}, "destroyed": 0, "by_unit": {}})
	super.start_match(config)

func _check_win_loss() -> void:
	match_ended = surviving_sides().size() <= 1 or elapsed_time >= MATCH_LIMIT

func _contact(a: int, b: int) -> void:
	if metrics[a].combat < 0: metrics[a].combat = elapsed_time
	if metrics[b].combat < 0: metrics[b].combat = elapsed_time

func fire_weapon(attacker: EntityBase, target: EntityBase, weapon: Dictionary, muzzle: Vector2, damage := -1.0) -> void:
	if attacker != null and target != null and target.is_alive and team_state.has(attacker.team) and team_state.has(target.team) \
			and not allied(attacker.team, target.team) and target.can_be_hit_by(weapon):
		_contact(attacker.team, target.team)
	super.fire_weapon(attacker, target, weapon, muzzle, damage)

func _on_entity_died(victim: EntityBase, killer: int) -> void:
	if team_state.has(killer) and team_state.has(victim.team) and not allied(killer, victim.team):
		_contact(killer, victim.team)
		var value := int(victim.def_data.get("cost", 0))
		var row: Dictionary = metrics[killer]
		row.destroyed += value
		var source := victim.last_attacker
		if is_instance_valid(source) and source is Unit and source.team == killer:
			row.by_unit[source.entity_id] = row.by_unit.get(source.entity_id, 0) + value
	super._on_entity_died(victim, killer)
