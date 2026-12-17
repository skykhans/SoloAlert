class_name SkirmishAI
extends Node
## Autonomous AI Commander handling economy, tech progression, base placement, defense, and attack waves.

var world_ref: Node = null
var team: int = GameData.Team.ENEMY
var faction: String = "soviet"
var difficulty: String = "normal" # "easy", "normal", "brutal"

var style := 0
var _contacts: Array[EntityBase] = []
var _known_bases := {}
var _last_seen := Vector2.ZERO
var _memory_time := 0.0
var _scout_index := 0
var _scout_cd := 0.0
var _think_timer: float = 0.0
var _wave_threshold: int = 7
var _income_mult: float = 1.0
var _dock_retry := 0.0
var _crossing := {}
var _crossing_retry := 0.0
var _attack_cd: float = 0.0
var _expansion_target: Vector2 = Vector2.ZERO

func setup(world: Node, ai_team: int, ai_faction: String, ai_diff: String) -> void:
	world_ref = world
	team = ai_team
	faction = ai_faction
	style = int(world.team_state[team].get("style", 0))
	difficulty = ai_diff
	match difficulty:
		"easy":
			_wave_threshold = 5
			_income_mult = 0.78
			_think_timer = 1.8
		"brutal":
			_wave_threshold = 9
			_income_mult = 1.35
			_think_timer = 0.45
		_:
			_wave_threshold = 7
			_income_mult = 1.0
			_think_timer = 0.9

	_wave_threshold += [0, -2, 2][style]

func get_income_multiplier() -> float:
	return _income_mult

func _process(delta: float) -> void:
	if world_ref == null or world_ref.match_ended:
		return
	_attack_cd = maxf(0.0, _attack_cd - delta)
	_scout_cd -= delta
	_memory_time -= delta
	_think_timer -= delta
	if _think_timer <= 0.0:
		_think_timer = 1.5 if difficulty == "easy" else (0.55 if difficulty == "brutal" else 0.95)
		_tick_ai()

func _tick_ai() -> void:
	_observe()
	# 1. Deploy MCV if no ConYard exists, or drive expansion MCV to rich ore site
	if not world_ref.has_building_type(team, "con_yard"):
		for u: Unit in world_ref.get_team_units(team):
			if u.entity_id == "mcv":
				world_ref.deploy_mcv(u)
				return
	else:
		_manage_expansion_mcv()

	# Place finished refineries before deciding whether to replace a miner.
	var ready_b: String = world_ref.get_ready_building(team)
	if ready_b != "":
		var origin := _find_build_spot(ready_b)
		if origin != Vector2i(-1, -1):
			world_ref.place_building(team, ready_b, origin)
		else:
			world_ref.cancel_queue(team, "building")

	var recovering := _restore_mining()
	if not recovering:
		if world_ref.get_credits(team) > 350:
			for b: Building in world_ref.get_team_buildings(team):
				if b.get_hp_ratio() < 0.72: b.is_repairing = true
		_plan_buildings()
	_manage_ferry()
	_manage_airlift()
	if not recovering: _plan_units()

	# 6. Superweapon Launch
	_try_fire_superweapon()

	# 7. Specialists (capture, garrison and repairs) + Defense & Attack Micro
	_manage_specialists()
	_coordinate_army()

func _restore_mining() -> bool:
	var refinery: bool = world_ref.has_building_type(team, "refinery")
	if refinery and world_ref.count_unit_type(team, "harvester") > 0: return false
	var building: Dictionary = world_ref.get_active_queue_entry(team, "building")
	var item := "refinery"
	if building.get("id") != "refinery" and world_ref.can_queue_item(team, "harvester"):
		item = "harvester"
	elif not world_ref.can_queue_item(team, item):
		return false
	var track: String = world_ref.get_track_for_item(item)
	var order: Dictionary = world_ref.get_active_queue_entry(team, track)
	var remaining: int = GameData.UNITS.harvester.cost if item == "harvester" else GameData.BUILDINGS.refinery.cost
	if order.get("id") == item: remaining -= order.paid
	var funds: int = world_ref.get_credits(team)
	var cancel := []
	for lane in ["building", "vehicle", "infantry"]:
		var head: Dictionary = world_ref.get_active_queue_entry(team, lane)
		if head.is_empty() or head.id == item: continue
		cancel.append(lane)
		funds += head.paid
	var sales: Array[Building] = []
	if funds < remaining and not world_ref.has_building_type(team, "oil"):
		var excess: int = world_ref.count_building_type(team, "refinery") - 1
		for b: Building in world_ref.get_team_buildings(team):
			if not b.passengers.is_empty(): continue
			if b.entity_id == "refinery" and excess > 0:
				excess -= 1
			elif b.entity_id != "tech_center" and b.def_data.tab != "defense":
				continue
			sales.append(b)
			funds += world_ref.sale_value(b)
			if funds >= remaining: break
		if funds < remaining: return false
	for lane in cancel: world_ref.cancel_queue(team, lane)
	for b in sales: world_ref.sell_building(b)
	for b: Building in world_ref.get_team_buildings(team): b.is_repairing = false
	if order.get("id") != item: world_ref.enqueue_item(team, item)
	return true

func _plan_buildings() -> void:
	var yard: Building = world_ref.find_primary_building(team, "con_yard")
	if yard == null:
		return
	if world_ref.get_queue_size(team, "building") > 0 or world_ref.get_ready_building(team) != "":
		return

	# Plan construction against installed capacity, including during sabotage.
	var p_prod: int = world_ref.team_state[team].power_produced
	var p_cons: int = world_ref.get_power_consumed(team)
	var credits: int = world_ref.get_credits(team)

	# Priority 1: Maintain power surplus
	if p_prod < p_cons + 35:
		if yard.faction == "soviet" and world_ref.can_queue_item(team, "nuclear_reactor") and credits >= GameData.BUILDINGS.nuclear_reactor.cost:
			world_ref.enqueue_item(team, "nuclear_reactor")
			return
		elif world_ref.can_queue_item(team, "power_plant"):
			world_ref.enqueue_item(team, "power_plant")
			return

	# Priority 2: Economy & Core Tech Chain
	var ref_count: int = world_ref.count_building_type(team, "refinery")
	var bar_count: int = world_ref.count_building_type(team, "barracks")
	var wf_count: int = world_ref.count_building_type(team, "war_factory")
	var radar_id := "airfield" if yard.faction == "allied" else "radar"
	var tech_count: int = world_ref.count_building_type(team, "tech_center")

	if ref_count == 0 and world_ref.can_queue_item(team, "refinery"):
		world_ref.enqueue_item(team, "refinery")
		return
	if bar_count == 0 and world_ref.can_queue_item(team, "barracks"):
		world_ref.enqueue_item(team, "barracks")
		return
	if wf_count == 0 and world_ref.can_queue_item(team, "war_factory"):
		world_ref.enqueue_item(team, "war_factory")
		return
	if not world_ref.has_building_type(team, "service") and world_ref.can_queue_item(team, "service"):
		if world_ref.get_team_units(team).any(func(u: Unit): return u.parasite_team >= 0):
			world_ref.enqueue_item(team, "service")
			return
	if (ref_count < 2 or _unserved_yard() != null) and credits >= 700 and world_ref.can_queue_item(team, "refinery"):
		world_ref.enqueue_item(team, "refinery")
		return
	if not world_ref.has_tech_requirements(team, ["radar"]) and world_ref.can_queue_item(team, radar_id):
		world_ref.enqueue_item(team, radar_id)
		return

	# Priority 3: Base defenses + Anti-Air
	var low_def_id: String = "pillbox" if yard.faction == "allied" else "sentry_gun"
	var aa_def_id: String = "patriot" if yard.faction == "allied" else "flak_cannon"
	var hi_def_id: String = "prism_tower" if yard.faction == "allied" else "tesla_coil"
	if world_ref.can_queue_item(team, "grand_cannon") and not world_ref.has_building_type(team, "grand_cannon"):
		hi_def_id = "grand_cannon"
	var max_low_def: int = (2 if difficulty == "easy" else 3) + [0, -1, 1][style]
	var max_hi_def: int = 1 if difficulty == "easy" else (2 if difficulty == "normal" else 3)
	var enemy_has_air: bool = _enemy_has_air_units()
	var max_aa_def: int = 2 if enemy_has_air else (1 if difficulty != "easy" else 0)
	if enemy_has_air and not world_ref.has_building_type(team, aa_def_id) and world_ref.can_queue_item(team, aa_def_id):
		world_ref.enqueue_item(team, aa_def_id)
		return

	# Invest after the first defensive position while the mines are productive.
	if world_ref.count_building_type(team, low_def_id) > 0 and world_ref.count_unit_type(team, "harvester") >= 2:
		if difficulty != "easy" and tech_count == 0 and credits >= GameData.BUILDINGS.tech_center.cost and world_ref.can_queue_item(team, "tech_center"):
			world_ref.enqueue_item(team, "tech_center")
			return
		if world_ref.elapsed_time >= _dock_retry and not world_ref.has_building_type(team, "dock"):
			if _find_build_spot("dock").x >= 0:
				world_ref.enqueue_item(team, "dock")
				return
			_dock_retry = world_ref.elapsed_time + 30.0
		if difficulty != "easy" and not world_ref.has_building_type(team, "airfield") and world_ref.can_queue_item(team, "airfield"):
			world_ref.enqueue_item(team, "airfield")
			return
	if world_ref.count_building_type(team, low_def_id) < max_low_def and world_ref.can_queue_item(team, low_def_id):
		world_ref.enqueue_item(team, low_def_id)
		return
	if world_ref.count_building_type(team, aa_def_id) < max_aa_def and world_ref.can_queue_item(team, aa_def_id):
		world_ref.enqueue_item(team, aa_def_id)
		return
	if tech_count == 0 and difficulty != "easy" and (credits >= 900 or not _crossing.is_empty()) and world_ref.can_queue_item(team, "tech_center"):
		world_ref.enqueue_item(team, "tech_center")
		return
	if tech_count > 0 and credits >= 1600:
		var upgrades := ["ore_purifier", "shroud_generator"] if yard.faction == "allied" else ["cloning_center", "sensor"]
		for id in upgrades:
			if not world_ref.has_building_type(team, id) and world_ref.can_queue_item(team, id):
				world_ref.enqueue_item(team, id)
				return
	if world_ref.count_building_type(team, hi_def_id) < max_hi_def and credits >= 700 and world_ref.can_queue_item(team, hi_def_id):
		world_ref.enqueue_item(team, hi_def_id)
		return

	# Priority 4: Strategic support and additional production
	if difficulty != "easy":
		for origin in [yard.faction, "soviet" if yard.faction == "allied" else "allied"]:
			var powers := ["chronosphere", "weather_controller"] if origin == "allied" else ["iron_curtain", "nuclear_silo"]
			for id in powers:
				if GameData.BUILDINGS[id].has("support"):
					if credits < 1300: continue
				elif credits < 1500 and _crossing.is_empty(): continue
				if not world_ref.has_building_type(team, id) and world_ref.can_queue_item(team, id):
					world_ref.enqueue_item(team, id)
					return
		if wf_count < 2 and credits >= 1600 and world_ref.can_queue_item(team, "war_factory"):
			world_ref.enqueue_item(team, "war_factory")
			return

func _plan_units() -> void:
	var credits: int = world_ref.get_credits(team)
	if credits < 120: return
	var needs_lift: bool = not _crossing.is_empty() and not _crossing.get("blocked", false) and world_ref.count_unit_type(team, "ferry") == 0 and world_ref.can_queue_item(team, "ferry")
	if needs_lift and world_ref.count_unit_type(team, "harvester") > 0:
		if world_ref.get_item_queue_count(team, "ferry") == 0: world_ref.enqueue_item(team, "ferry")
		if credits < GameData.UNITS.ferry.cost: return

	# Ensure Harvesters if refinery exists
	var ref_count: int = world_ref.count_building_type(team, "refinery")
	var harv_count: int = world_ref.count_unit_type(team, "harvester") + world_ref.get_item_queue_count(team, "harvester")
	var desired_harv: int = mini(3, ref_count + (1 if difficulty == "brutal" else 0))

	if needs_lift and credits < 1000 and harv_count >= desired_harv: return
	if credits < 500 and harv_count >= desired_harv and (world_ref.get_queue_size(team, "building") > 0 or world_ref.get_item_queue_count(team, "mcv") > 0): return
	if world_ref.get_queue_size(team, "vehicle") < 2:
		if harv_count < desired_harv and world_ref.can_queue_item(team, "harvester"):
			world_ref.enqueue_item(team, "harvester")
		elif world_ref.can_queue_item(team, "mcv") and _should_build_expansion_mcv():
			world_ref.enqueue_item(team, "mcv")
		else:
			var veh_choice := _pick_vehicle()
			if veh_choice != "" and world_ref.can_queue_item(team, veh_choice):
				world_ref.enqueue_item(team, veh_choice)

	if world_ref.has_building_type(team, "barracks") and world_ref.get_queue_size(team, "infantry") < 2:
		if difficulty != "easy" and credits >= 550 and world_ref.count_unit_type(team, "engineer") == 0 and world_ref.get_item_queue_count(team, "engineer") == 0 and (_broken_bridge() >= 0 or _capture_target() != null) and world_ref.can_queue_item(team, "engineer"):
			world_ref.enqueue_item(team, "engineer")
		elif difficulty != "easy" and _needs_unit("guard_dog"):
			world_ref.enqueue_item(team, "guard_dog")
		elif difficulty != "easy" and credits >= GameData.UNITS.spy.cost and _needs_unit("spy") and _spy_target(world_ref.find_primary_building(team, "barracks").position) != null:
			world_ref.enqueue_item(team, "spy")
		else:
			var inf_choice := _pick_infantry()
			if inf_choice != "" and world_ref.can_queue_item(team, inf_choice):
				world_ref.enqueue_item(team, inf_choice)

func _needs_unit(id: String) -> bool:
	return world_ref.can_queue_item(team, id) and world_ref.count_unit_type(team, id) == 0 and world_ref.get_item_queue_count(team, id) == 0

func _spy_target(origin: Vector2) -> Building:
	var nearest: Building
	var best := INF
	var best_priority := -1
	for site in _contacts:
		if not site is Building or not world_ref.can_infiltrate(team, site): continue
		var priority := 0
		if site.entity_id == "tech_center": priority = 1
		if world_ref.power_ready(site.team, site.entity_id): priority = 2
		var dist := origin.distance_squared_to(site.position)
		if priority < best_priority or (priority == best_priority and dist >= best): continue
		if world_ref.battle_map.approach_point(origin, site.position, site.radius + 26.0) == Vector2.INF: continue
		best_priority = priority
		best = dist
		nearest = site
	return nearest

func _counter_unit(ids: Array, threats: int, air_target: Unit = null) -> String:
	if threats == 0: return ""
	var fielded := 0
	var choice := ""
	for u in world_ref.get_team_units(team):
		if u.entity_id in ids and (air_target == null or u.can_target(air_target)): fielded += 1
	for id in ids:
		fielded += world_ref.get_item_queue_count(team, id)
		if choice.is_empty() and world_ref.can_queue_item(team, id): choice = id
	return choice if fielded * 2 < threats else ""

func _pick_infantry() -> String:
	var producer: Building = world_ref.find_primary_building(team, "barracks")
	if producer.faction == "soviet":
		var air := _contacts.filter(func(e): return e is Unit and e.is_air)
		if not air.is_empty() and not _counter_unit(["flak_trooper", "flak_track"], air.size(), air[0]).is_empty():
			if world_ref.can_queue_item(team, "flak_trooper"): return "flak_trooper"
	var infantry := _contacts.filter(func(e): return e is Unit and e.is_infantry and not e.is_air).size()
	var specialist := _counter_unit(["sniper", "desolator"], infantry)
	if not specialist.is_empty(): return specialist
	var r: float = randf()
	for id in ["sniper", "desolator", "terrorist"]:
		if _needs_unit(id): return id
	for unlocked in world_ref.team_state[team].stolen_plans:
		if _needs_unit(unlocked): return unlocked
	if producer.faction == "allied":
		if difficulty != "easy" and _needs_unit("chrono_legion"): return "chrono_legion"
		if world_ref.can_queue_item(team, "sky_trooper") and r < 0.34:
			return "sky_trooper"
		if world_ref.can_queue_item(team, "tanya") and world_ref.count_unit_type(team, "tanya") == 0 and r < 0.48:
			return "tanya"
		return "gi"
	else:
		if difficulty != "easy" and _needs_unit("psion"): return "psion"
		if difficulty != "easy" and _needs_unit("demolition"): return "demolition"
		if world_ref.can_queue_item(team, "tesla_trooper") and r < 0.28:
			return "tesla_trooper"
		return "flak_trooper" if r < 0.46 else "conscript"

func _pick_vehicle() -> String:
	var aircraft := 0
	var air_target: Unit
	var armor := 0
	for enemy in _contacts:
		if not enemy is Unit: continue
		if enemy.is_air:
			aircraft += 1
			air_target = enemy
		elif not enemy.is_infantry and not enemy.is_naval() and not enemy.can_harvest and enemy.def_data.has("weapon"): armor += 1
	var counter := _counter_unit(["ifv", "flak_track"], aircraft, air_target)
	if not counter.is_empty(): return counter
	if not _crossing.is_empty() and not _crossing.get("blocked", false) and world_ref.count_unit_type(team, "ferry") > 0:
		var troops: Array = world_ref.get_team_units(team)
		if not troops.any(func(u: Unit): return _can_embark(u, "ferry", _crossing.pickup) or u.order_mode == Unit.OrderMode.BOARD or (u.entity_id == "ferry" and not u.passengers.is_empty())):
			for id in ["prism_tank", "v3_launcher", "grizzly_tank", "rhino_tank"]:
				if world_ref.can_queue_item(team, id): return id
	counter = _counter_unit(["tank_destroyer", "tesla_tank", "terror_drone"], armor)
	if not counter.is_empty(): return counter
	var r: float = randf()
	for id in ["tank_destroyer", "demo_truck"]:
		if _needs_unit(id): return id
	if difficulty != "easy":
		if aircraft > 0 and _needs_unit("aa_cruiser"): return "aa_cruiser"
		if not _crossing.is_empty() and not _crossing.get("blocked", false) and _needs_unit("transport_heli"):
			var riders := 0
			for u: Unit in world_ref.get_team_units(team):
				if _can_embark(u, "transport_heli", _crossing.pickup): riders += 1
				if riders >= 2: return "transport_heli"
		if _contacts.any(func(e): return e.entity_id == "dock" or (e is Unit and e.is_naval())):
			for id in ["submarine", "dolphin", "squid"]:
				if _needs_unit(id): return id
		if world_ref.has_building_type(team, "dock") and world_ref.count_unit_type(team, "cutter") > 0:
			for ship in ["carrier", "missile_ship"]:
				if _needs_unit(ship) and world_ref.get_credits(team) >= GameData.UNITS[ship].cost: return ship
		if not _crossing.is_empty() and world_ref.can_queue_item(team, "kirov") and world_ref.count_unit_type(team, "kirov") < 2:
			return "kirov"
		for id in ["wing", "cutter"]:
			if not world_ref.can_queue_item(team, id): continue
			var count: int = world_ref.count_unit_type(team, id) + world_ref.get_item_queue_count(team, id)
			if count == 0 or (count < 3 and r < 0.18): return id
	var factory: Building = world_ref.find_primary_building(team, "war_factory")
	if factory == null: return ""
	var enemy_air := aircraft > 0
	if factory.faction == "allied":
		if enemy_air and r < 0.42 and world_ref.can_queue_item(team, "ifv"):
			return "ifv"
		if world_ref.can_queue_item(team, "prism_tank") and r < 0.32:
			return "prism_tank"
		if world_ref.can_queue_item(team, "mirage_tank") and r < 0.52:
			return "mirage_tank"
		return "ifv" if r < 0.72 else "grizzly_tank"
	else:
		if enemy_air and r < 0.38 and world_ref.can_queue_item(team, "flak_track"):
			return "flak_track"
		if world_ref.can_queue_item(team, "terror_drone") and world_ref.count_unit_type(team, "terror_drone") < 3 and r < 0.22:
			return "terror_drone"
		if difficulty != "easy" and world_ref.can_queue_item(team, "kirov") and world_ref.count_unit_type(team, "kirov") < 2 and r < 0.34:
			return "kirov"
		if world_ref.can_queue_item(team, "apocalypse_tank") and r < 0.48:
			return "apocalypse_tank"
		if world_ref.can_queue_item(team, "tesla_tank") and r < 0.64:
			return "tesla_tank"
		if world_ref.can_queue_item(team, "v3_launcher") and r < 0.78:
			return "v3_launcher"
		return "flak_track" if r < 0.88 else "rhino_tank"

func forget_intel() -> void:
	_known_bases.clear()
	_memory_time = 0.0
	_last_seen = Vector2.ZERO
	_contacts.clear()

func _observe() -> void:
	_contacts.clear()
	var observers := PackedVector3Array()
	var zones: Array = world_ref.shroud_zones(team)
	var unrestricted: bool = not world_ref.fog_of_war.fog_enabled
	for entry in [world_ref.units, world_ref.buildings]:
		for entity in entry:
			if world_ref.allied(entity.team, team):
				var radius: float = entity.sight_range * GameData.TILE_SIZE
				observers.append(Vector3(entity.position.x, entity.position.y, radius * radius))
				if entity.entity_id == "spy_satellite" and world_ref.has_sufficient_power(entity.team):
					unrestricted = true
	for entry in [world_ref.units, world_ref.buildings]:
		for entity in entry:
			if world_ref.allied(entity.team, team) or entity.team == GameData.Team.NEUTRAL: continue
			if entity is Unit and entity.hidden_from(team): continue
			if unrestricted and not world_ref._inside_shroud(entity.position, zones):
				_contacts.append(entity)
				continue
			for observer in observers:
				if Vector2(observer.x, observer.y).distance_squared_to(entity.position) <= observer.z:
					_contacts.append(entity)
					break

	# Remove stale sightings only when the location becomes visible again.
	if unrestricted:
		_known_bases.clear()
	else:
		for pos: Vector2 in _known_bases.keys():
			if world_ref._inside_shroud(pos, zones):
				_known_bases.erase(pos)
				continue
			for o in observers:
				if Vector2(o.x, o.y).distance_squared_to(pos) <= o.z:
					_known_bases.erase(pos)
					break
	for entity in _contacts:
		if entity is Building and entity.def_data.tab != "neutral" and entity.entity_id != "wall":
			_known_bases[entity.position] = entity.cost
	if world_ref._inside_shroud(_last_seen, zones) and not _known_bases.has(_last_seen): _memory_time = 0.0

func _try_fire_superweapon() -> void:
	var previous := Vector2.INF
	var urgent := {}
	for site in _contacts:
		if site is Building and site.entity_id in GameData.POWER_COOLDOWNS and world_ref.power_ready(site.team, site.entity_id):
			urgent[site.position] = true
	for id in ["weather_controller", "nuclear_silo"]:
		if not world_ref.power_ready(team, id): continue
		var best := Vector2.INF
		var value := -1
		var disrupt := false
		for pos: Vector2 in _known_bases:
			if pos.distance_squared_to(previous) < 96 * 96: continue
			var score: int = _known_bases[pos]
			for other: Vector2 in _known_bases:
				if other != pos and pos.distance_squared_to(other) < 96 * 96: score += _known_bases[other]
			var ready := urgent.has(pos)
			if (ready and not disrupt) or (ready == disrupt and score > value):
				best = pos
				value = score
				disrupt = ready
		if best != Vector2.INF and world_ref.fire_power(team, id, best):
			_known_bases.erase(best)
			previous = best

func _can_reach(u: Unit, destination: Vector2) -> bool:
	if u.def_data.get("is_air", false): return true
	var map: BattleMap = world_ref.battle_map
	if map.is_walkable_tile(map.world_to_cell(destination)): return u.can_travel_to(destination)
	return map.approach_point(u.position, destination, 2.0 * GameData.TILE_SIZE) != Vector2.INF

func _reserved_vehicles(troops: Array[Unit]) -> Array:
	var reserved := []
	for u in troops:
		if u.order_mode in [Unit.OrderMode.BOARD, Unit.OrderMode.SERVICE] and is_instance_valid(u.target_entity) and u.target_entity is Unit:
			reserved.append(u.target_entity)
	return reserved

func _objective_value(target: EntityBase) -> float:
	if target.entity_id in GameData.POWER_COOLDOWNS and world_ref.power_ready(target.team, target.entity_id): return 3000.0
	match target.entity_id:
		"refinery", "harvester": return 2500.0 if style == 1 else 1400.0
		"nuclear_reactor", "power_plant": return 1500.0
		"con_yard", "war_factory", "airfield": return 1300.0
	return 1000.0 if target.is_building() else 100.0

func _coordinate_army() -> void:
	var bases: Array = world_ref.get_team_buildings(team)
	if bases.is_empty(): return
	var home: Vector2 = bases[0].global_position
	var threat := Vector2.ZERO
	var protected_site := home
	var threat_distance := 520.0 * 520.0
	var attacker: Unit
	var raiders := 0
	for b: Building in bases:
		if b.entity_id != "sensor": continue
		var alerts: Dictionary = world_ref.incoming_orders(b)
		if alerts.is_empty(): continue
		threat = world_ref.battle_map.cell_to_world(alerts.keys()[0])
		protected_site = b.position
		break
	var ally_attacker: Unit
	var allied_yards: Array = world_ref.buildings.filter(func(b): return b.team != team and b.entity_id == "con_yard" and world_ref.allied(team, b.team))
	var primary: EntityBase
	var best := -INF
	var secondary: EntityBase
	var secondary_value := -INF
	var sites := bases.filter(func(b): return b.entity_id in ["con_yard", "refinery", "war_factory", "airfield", "power_plant", "nuclear_reactor"])
	if sites.is_empty(): sites.append(bases[0])
	for target in _contacts:
		if target.entity_id == "wall": continue
		var distance := home.distance_to(target.global_position)
		if target is Unit and (not target.get_active_weapon().is_empty() or target.can_capture or target.entity_id == "spy"):
			if sites.any(func(site: Building): return site.position.distance_squared_to(target.position) < 520.0 * 520.0): raiders += 1
			for site: Building in sites:
				var d := site.position.distance_squared_to(target.position)
				if d >= threat_distance: continue
				threat_distance = d
				threat = target.position
				protected_site = site.position
				attacker = target
			for yard in allied_yards:
				if yard.position.distance_squared_to(target.position) < 380.0 * 380.0:
					ally_attacker = target
					break
		var value := _objective_value(target) - distance * 0.1
		if value > best:
			secondary = primary
			secondary_value = best
			best = value
			primary = target
		elif value > secondary_value:
			secondary = target
			secondary_value = value
	var objective := Vector2.ZERO
	if primary != null:
		objective = primary.global_position
		_last_seen = objective
		_memory_time = 45.0
	elif _memory_time > 0.0: objective = _last_seen
	var available: Array[Unit] = []
	var advance: Unit
	var aircraft: Array[Unit] = []
	var troops: Array[Unit] = world_ref.get_team_units(team)
	var reserved := _reserved_vehicles(troops)
	_coordinate_fleet(troops)
	for u in troops:
		if u.is_naval() or u in reserved or u.entity_id in ["guard_dog", "transport_heli"] or u.controller != null or u.controlled_unit != null: continue
		if u.entity_id == "wing":
			if u.ready_for_orders() and u.orders.is_empty() and u.order_mode == Unit.OrderMode.IDLE: aircraft.append(u)
			continue
		if u.order_mode in [Unit.OrderMode.BOARD, Unit.OrderMode.CHARGE, Unit.OrderMode.SERVICE, Unit.OrderMode.SEEK_SERVICE]: continue
		if u.can_harvest or u.parasite_team >= 0 or u.chrono_lock > 0.0 or not u.demolition.is_empty() or u.get_active_weapon().is_empty(): continue
		if u.get_hp_ratio() < 0.28:
			if u.order_mode != Unit.OrderMode.MOVE and u.position.distance_to(home) > 210.0:
				var retreat: Vector2 = world_ref.battle_map.approach_point(u.position, home, 3.0 * GameData.TILE_SIZE)
				if retreat != Vector2.INF: u.order_move(retreat)
			continue
		if u.entity_id == "desolator":
			var close_enemies := 0
			for contact in _contacts:
				if contact is Unit and contact.is_alive and not contact.is_air and not contact.is_naval() and u.position.distance_to(contact.position) <= u.def_data.weapon.splash:
					close_enemies += 1
			var hold := close_enemies >= 2
			if u.deployed != hold: u.trigger_deploy()
			if hold: continue
		if attacker != null and u.order_mode in [Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.PATROL] and u.position.distance_to(protected_site) <= 520.0:
			if u.can_target(attacker) and _can_reach(u, threat):
				if u.target_pos != threat: u.order_attack_move(threat)
				continue
		if u.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]: available.append(u)
		elif u.order_mode == Unit.OrderMode.ATTACK_MOVE: advance = u
	if objective == Vector2.ZERO and threat == Vector2.ZERO:
		var nearest := INF
		for pos: Vector2 in _known_bases:
			var distance := home.distance_squared_to(pos)
			if distance >= nearest: continue
			if aircraft.is_empty() and not available.any(func(u: Unit): return _can_reach(u, pos)): continue
			objective = pos
			nearest = distance
	var destination := threat if threat != Vector2.ZERO else (ally_attacker.position if ally_attacker != null else objective)
	var air_mission: EntityBase = attacker if threat != Vector2.ZERO else (ally_attacker if ally_attacker != null else primary)
	if destination != Vector2.ZERO:
		for site: Building in bases:
			if not site.drop_ready(): continue
			var map: BattleMap = world_ref.battle_map
			var cell := map.find_nearest_walkable(map.world_to_cell(destination))
			world_ref.launch_airdrop(site, map.cell_to_world(cell))
		for wing in aircraft:
			if air_mission == null or wing.can_target(air_mission): wing.order_attack_move(destination)
	if threat != Vector2.ZERO:
		available.sort_custom(func(a: Unit, b: Unit): return a.position.distance_squared_to(threat) < b.position.distance_squared_to(threat))
		var defenders := raiders * 2 if attacker != null else available.size()
		for u in available:
			if attacker != null and not u.can_target(attacker): continue
			if _can_reach(u, threat):
				u.order_attack_move(threat)
				defenders -= 1
				if defenders == 0: break
		world_ref.fire_power(team, "iron_curtain", protected_site)
		return
	if ally_attacker != null and available.size() >= 2:
		var reinforcements := mini(3, available.size() / 2)
		for u in available.duplicate():
			if not u.can_target(ally_attacker) or not _can_reach(u, ally_attacker.position): continue
			u.order_attack_move(ally_attacker.position)
			available.erase(u)
			reinforcements -= 1
			if reinforcements == 0: break
	if objective == Vector2.ZERO and (not available.is_empty() or not aircraft.is_empty()) and _scout_cd <= 0.0:
		var destinations: Array[Vector2i] = []
		for t in world_ref.team_state:
			if not world_ref.allied(t, team) and world_ref.remaining_bases(t) > 0: destinations.append(world_ref.spawn_points[t])
		if destinations.is_empty(): return
		# Once the original bases have been checked, search for expansions.
		var map: BattleMap = world_ref.battle_map
		if world_ref.elapsed_time > 120.0:
			destinations.append_array(map.ore_spawners)
			for y in range(5, BattleMap.H, 10):
				for x in range(5, BattleMap.W, 10):
					destinations.append(Vector2i(x, y))
		_scout_cd = 18.0
		if not aircraft.is_empty():
			aircraft.front().order_attack_move(map.cell_to_world(destinations[_scout_index % destinations.size()]))
			_scout_index += 1
		var scouts := available.size() if world_ref.elapsed_time > 120 and available.size() >= 3 else mini(1, available.size())
		var limit := _scout_index + destinations.size()
		for i in scouts:
			var scout := available[i]
			while _scout_index < limit:
				var cell := destinations[_scout_index % destinations.size()]
				_scout_index += 1
				if not scout.is_air: cell = map.find_nearest_walkable(cell)
				var dest := map.cell_to_world(cell)
				if _can_reach(scout, dest):
					scout.order_attack_move(dest)
					break
		return
	if _attack_cd > 0.0 or objective == Vector2.ZERO: return
	var needed := 2 if advance != null or world_ref.elapsed_time > 120.0 else _wave_threshold
	if world_ref.elapsed_time > 120.0 and world_ref.count_unit_type(team, "harvester") == 0: needed = 1
	if available.size() < needed: return
	if primary != null:
		available = available.filter(func(u: Unit): return u.can_target(primary) or (secondary != null and u.can_target(secondary)))
		if available.size() < needed: return
	var main_force: Array[Unit] = []
	var flank := 0
	if difficulty != "easy" and secondary_value >= 1000.0 and secondary.position.distance_to(objective) > 96.0 and available.size() >= _wave_threshold:
		flank = available.size() / 3
		available.sort_custom(func(a: Unit, b: Unit): return a.position.distance_squared_to(secondary.position) < b.position.distance_squared_to(secondary.position))
	var sent := 0
	for u in available:
		if flank > 0 and u.can_target(secondary) and _can_reach(u, secondary.position):
			u.order_attack_move(secondary.position)
			flank -= 1
			sent += 1
		elif primary == null or u.can_target(primary):
			main_force.append(u)
	if not main_force.is_empty(): world_ref.fire_power(team, "chronosphere", objective, main_force)
	for u in main_force:
		if not _can_reach(u, objective): continue
		u.order_attack_move(objective)
		sent += 1
		if not u.is_infantry and world_ref.power_ready(team, "iron_curtain"):
			world_ref.fire_power(team, "iron_curtain", u.position)
	if sent > 0: _attack_cd = 22.0 if difficulty == "easy" else (14.0 if difficulty == "normal" else 10.0)

func _plan_crossing(dock: Building) -> void:
	var map: BattleMap = world_ref.battle_map
	var exit := map.water_exit(dock.grid_origin)
	if exit.x < 0: return
	var base := map.find_nearest_walkable(world_ref.spawn_points[team])
	var home := map.approach_point(map.cell_to_world(base), map.cell_to_world(exit), 6 * BattleMap.TS)
	if home == Vector2.INF: return
	var best := INF
	for t in world_ref.team_state:
		if world_ref.allied(t, team) or world_ref.remaining_bases(t) == 0: continue
		var goal := map.cell_to_world(world_ref.spawn_points[t])
		var end := map.find_nearest_walkable(map.world_to_cell(goal))
		var route := map.water_route(home, map.cell_to_world(end), true)
		if route.size() >= best or route.is_empty() or map.world_to_cell(route[-1]) != end: continue
		var first := -1
		var last := -1
		for i in route.size():
			if map.get_tile(map.world_to_cell(route[i])) == GameData.TileType.WATER:
				if first < 0: first = i
				last = i
		if first < 1 or last - first < 4 or last + 1 >= route.size(): continue
		var pickup := route[first - 1]
		if dock.position.distance_to(pickup) > 1100: continue
		if not map.can_walk_between(base, map.world_to_cell(pickup)): continue
		best = route.size()
		_crossing = {"pickup":pickup, "landing":route[last + 1], "goal":goal, "enemy":t, "deadline":0.0, "outbound":false}

func _redirect_ferry(ferry: Unit, update_route := false, reserved: Array[Vector2i] = []) -> bool:
	var map: BattleMap = world_ref.battle_map
	var goal := map.find_nearest_walkable(map.world_to_cell(_crossing.goal))
	var route := map.water_route(ferry.position, map.cell_to_world(goal), true)
	for point in route:
		var cell := map.world_to_cell(point)
		if cell in reserved or not map.can_walk_between(cell, goal) or not EntityBase.Logistics.has_space(world_ref, cell, ferry.radius): continue
		if point.distance_to(ferry.position) <= 24: continue
		reserved.append(cell)
		if update_route: _crossing.landing = point
		ferry.order_move(point)
		return true
	return false

func _pause_crossing(fleet: Array[Unit], troops: Array[Unit]) -> void:
	_crossing.blocked = true
	_crossing_retry = world_ref.elapsed_time + 30.0
	for u in troops:
		if u.order_mode == Unit.OrderMode.BOARD and u.target_entity is Unit and u.target_entity in fleet: u.order_stop()
		if not u.is_naval() or u.entity_id == "ferry" or u.order_mode not in [Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.PATROL]: continue
		if u.target_pos.distance_to(_crossing.landing) <= u.get_active_weapon().range or fleet.any(func(f): return f.position.distance_to(u.target_pos) <= 4 * GameData.TILE_SIZE):
			u.order_stop()
	for ferry in fleet: ferry.order_stop()

func _resume_crossing(fleet: Array[Unit], loaded: int) -> void:
	var previous := _crossing
	_crossing = {}
	var dock: Building = world_ref.find_first_building(team, "dock")
	if dock != null: _plan_crossing(dock)
	elif previous.is_empty(): return
	_crossing_retry = world_ref.elapsed_time + 30.0
	if loaded == 0: return
	if not _crossing.is_empty():
		_crossing.outbound = true
		return
	if previous.is_empty(): return
	_crossing = previous
	var map: BattleMap = world_ref.battle_map
	var base := map.find_nearest_walkable(world_ref.spawn_points[team])
	if not map.can_walk_between(base, map.world_to_cell(previous.pickup)):
		if not map.is_walkable_tile(base): return
		_crossing.pickup = map.cell_to_world(base)
	if world_ref.remaining_bases(previous.enemy) == 0 or previous.get("returning", false):
		_crossing.returning = true
	else:
		var redirected := false
		for ferry in fleet:
			if not ferry.passengers.is_empty() and _redirect_ferry(ferry, true):
				redirected = true
				break
		if not redirected: return
	_crossing.blocked = false
	_crossing.outbound = true

func _manage_ferry() -> void:
	var fleet: Array[Unit] = []
	var loaded := 0
	var capacity := 0
	var troops: Array[Unit] = world_ref.get_team_units(team)
	for u in troops:
		if u.entity_id == "ferry":
			fleet.append(u)
			loaded += u.passengers.size()
			capacity += u.capacity
	var map: BattleMap = world_ref.battle_map
	if not _crossing.is_empty() and not _crossing.get("blocked", false):
		var pickup_cell := map.world_to_cell(_crossing.pickup)
		var base := map.find_nearest_walkable(world_ref.spawn_points[team])
		var lost_goal: bool = world_ref.remaining_bases(_crossing.enemy) == 0 and not _crossing.get("returning", false)
		if lost_goal or not map.can_walk_between(base, pickup_cell):
			_pause_crossing(fleet, troops)
			_crossing_retry = world_ref.elapsed_time
	if _crossing.is_empty() or _crossing.get("blocked", false):
		if world_ref.elapsed_time < _crossing_retry: return
		_resume_crossing(fleet, loaded)
		if _crossing.is_empty() or _crossing.get("blocked", false): return
	if _crossing.get("returning", false):
		for ferry in fleet:
			if ferry.passengers.is_empty() or ferry.chrono_lock > 0.0: continue
			if not _sail_to(ferry, _crossing.pickup):
				_pause_crossing(fleet, troops)
				return
			if ferry.position.distance_to(_crossing.pickup) <= 24:
				EntityBase.Logistics.unload(ferry)
				if not ferry.passengers.is_empty():
					_pause_crossing(fleet, troops)
					return
		if fleet.all(func(f): return f.passengers.is_empty()): _crossing.clear()
		return
	if _crossing.outbound:
		var reserved: Array[Vector2i] = []
		for ferry in fleet:
			if ferry.chrono_lock > 0.0: continue
			if not ferry.passengers.is_empty() and not _land_passengers(ferry, reserved):
				_pause_crossing(fleet, troops)
				return
			if ferry.passengers.is_empty() and not _sail_to(ferry, _crossing.pickup):
				_pause_crossing(fleet, troops)
				return
		if fleet.any(func(f): return not f.passengers.is_empty()): return
		_crossing.outbound = false
		_crossing.deadline = 0.0
		return
	var landing := map.world_to_cell(_crossing.landing)
	var best := -INF
	for target in _contacts:
		if not target is Building or target.team != _crossing.enemy or target.entity_id == "wall" or target.def_data.tab == "neutral": continue
		var value := _objective_value(target)
		if value <= best: continue
		var approach := map.approach_point(_crossing.landing, target.position, target.radius + GameData.TILE_SIZE)
		if approach == Vector2.INF: continue
		_crossing.goal = approach
		best = value
	var goal_cell := map.find_nearest_walkable(map.world_to_cell(_crossing.goal))
	if not map.can_walk_between(landing, goal_cell):
		_pause_crossing(fleet, troops)
		return
	if fleet.is_empty(): return

	var seats := {}
	for ferry in fleet:
		if not _sail_to(ferry, _crossing.pickup):
			_pause_crossing(fleet, troops)
			return
		if ferry.position.distance_to(_crossing.pickup) <= 24:
			seats[ferry] = ferry.capacity - ferry.passengers.size()
	var boarding: Array[Unit] = []
	var candidates: Array[Unit] = []
	var reserved := _reserved_vehicles(troops)
	for u in troops:
		if u in reserved: continue
		if u.order_mode == Unit.OrderMode.BOARD and u.target_entity is Unit and u.target_entity in fleet:
			boarding.append(u)
			if seats.has(u.target_entity): seats[u.target_entity] -= 1
		elif _can_embark(u, "ferry", _crossing.pickup):
			candidates.append(u)
	if loaded == capacity and fleet.any(func(f): return not f.can_travel_to(_crossing.landing)):
		_pause_crossing(fleet, troops)
		return
	if loaded == capacity and candidates.size() >= GameData.UNITS.ferry.capacity and world_ref.get_item_queue_count(team, "ferry") == 0 and world_ref.get_credits(team) >= GameData.UNITS.ferry.cost:
		world_ref.enqueue_item(team, "ferry")
	if loaded == capacity or (loaded > 0 and world_ref.elapsed_time >= _crossing.deadline):
		for u in boarding: u.order_stop()
		_crossing.outbound = true
		for ferry in fleet:
			if not ferry.passengers.is_empty() and not _sail_to(ferry, _crossing.landing):
				_pause_crossing(fleet, troops)
				return
		return
	if loaded == 0 and boarding.is_empty(): _crossing.deadline = world_ref.elapsed_time + 10.0
	var pickup: Vector2 = _crossing.pickup
	var airlift := troops.any(func(u): return u.entity_id == "transport_heli")
	candidates.sort_custom(func(a, b):
		if airlift and a.is_infantry != b.is_infantry: return not a.is_infantry
		return a.position.distance_squared_to(pickup) < b.position.distance_squared_to(pickup))
	if not candidates.is_empty() and _needs_home_guard(): candidates.pop_back()
	for u in candidates:
		for ferry: Unit in seats:
			if seats[ferry] <= 0: continue
			if EntityBase.Logistics.boarding_point(u, ferry) == Vector2.INF: continue
			u.issue(Unit.OrderMode.BOARD, ferry)
			seats[ferry] -= 1
			break

func _needs_home_guard() -> bool:
	if world_ref.elapsed_time <= 120.0: return true
	var pickup: Vector2 = _crossing.pickup
	return _contacts.any(func(e): return e is Unit and (e.is_air or _can_reach(e, pickup)))

func _can_embark(u: Unit, transport: String, pickup: Vector2) -> bool:
	if u.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD, Unit.OrderMode.ATTACK_MOVE]: return false
	if u.controller != null or u.controlled_unit != null or u.chrono_lock > 0.0 or not u.demolition.is_empty(): return false
	if u.can_harvest or u.entity_id == "guard_dog" or u.parasite_team >= 0 or u.get_active_weapon().is_empty(): return false
	if not EntityBase.Logistics.can_carry(transport, u.def_data): return false
	return u.can_travel_to(pickup)

func _airlift_zone(shore: Vector2, goal: Vector2, reserved: Array[Vector2i]) -> Vector2:
	var map: BattleMap = world_ref.battle_map
	var center := map.world_to_cell(shore)
	var end := map.find_nearest_walkable(map.world_to_cell(goal))
	for r in range(1, 7):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r: continue
				var cell := center + Vector2i(x, y)
				if not map.can_walk_between(cell, end) or not EntityBase.Logistics.has_space(world_ref, cell): continue
				if r == 1 and center not in reserved and map.can_walk_between(center, end):
					reserved.append(center)
					return shore
				for direction in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
					var zone: Vector2i = cell + direction
					if zone in reserved or not map.can_walk_between(zone, end): continue
					reserved.append(zone)
					return map.cell_to_world(zone)
	return Vector2.INF

func _manage_airlift() -> void:
	var map: BattleMap = world_ref.battle_map
	var reserved: Array[Vector2i] = []
	for heli: Unit in world_ref.get_team_units(team):
		if heli.entity_id != "transport_heli" or heli.chrono_lock > 0.0: continue
		var inbound := EntityBase.Logistics.incoming(heli, team)
		var retreat: bool = _crossing.is_empty() or _crossing.get("blocked", false) or _crossing.get("returning", false)
		if retreat:
			for rider in inbound: rider.order_stop()
			var home := map.find_nearest_walkable(world_ref.spawn_points[team])
			if not map.is_walkable_tile(home): continue
			var base := map.cell_to_world(home)
			var zone := base if heli.passengers.is_empty() else _airlift_zone(base, base, reserved)
			if zone != Vector2.INF and _fly_to(heli, zone): EntityBase.Logistics.unload(heli)
			continue
		for rider in inbound:
			if EntityBase.Logistics.boarding_point(rider, heli) == Vector2.INF: rider.order_stop()
		if inbound.any(func(u): return u.order_mode == Unit.OrderMode.BOARD): continue
		if not heli.passengers.is_empty():
			var landing := _airlift_zone(_crossing.landing, _crossing.goal, reserved)
			if landing == Vector2.INF or not _fly_to(heli, landing): continue
			EntityBase.Logistics.unload(heli, _crossing.goal)
			if heli.passengers.is_empty(): heli.order_move(_crossing.pickup)
			continue
		var pickup: Vector2 = _crossing.pickup
		if not _fly_to(heli, pickup): continue
		var candidates: Array[Unit] = []
		for u: Unit in world_ref.get_team_units(team):
			if _can_embark(u, heli.entity_id, pickup): candidates.append(u)
		candidates.sort_custom(func(a, b): return a.position.distance_squared_to(pickup) < b.position.distance_squared_to(pickup))
		for i in range(mini(heli.capacity, candidates.size() - int(_needs_home_guard()))):
			candidates[i].issue(Unit.OrderMode.BOARD, heli)

func _fly_to(heli: Unit, destination: Vector2) -> bool:
	if heli.position.distance_to(destination) <= 12:
		if heli.order_mode == Unit.OrderMode.MOVE: heli.order_stop()
		return true
	if heli.order_mode != Unit.OrderMode.MOVE or heli.target_pos != destination: heli.order_move(destination)
	return false

func _sail_to(ferry: Unit, destination: Vector2) -> bool:
	if ferry.position.distance_to(destination) <= 24:
		if ferry.order_mode == Unit.OrderMode.MOVE: ferry.order_stop()
		return true
	if ferry.order_mode != Unit.OrderMode.MOVE or ferry.target_pos != destination or ferry.path.is_empty():
		ferry.order_move(destination)
	return not ferry.path.is_empty() and ferry.path[-1].distance_to(destination) <= 24

func _land_passengers(ferry: Unit, reserved: Array[Vector2i]) -> bool:
	var map: BattleMap = world_ref.battle_map
	var goal := map.find_nearest_walkable(map.world_to_cell(_crossing.goal))
	var landing := map.world_to_cell(_crossing.landing)
	var current := map.world_to_cell(ferry.position)
	if ferry.order_mode == Unit.OrderMode.MOVE and map.can_walk_between(map.world_to_cell(ferry.target_pos), goal):
		landing = map.world_to_cell(ferry.target_pos)
	elif map.can_walk_between(current, goal):
		landing = current
	if not map.can_walk_between(landing, goal): return _redirect_ferry(ferry, true, reserved)
	if landing in reserved:
		var alternative := _free_beach(landing, reserved)
		if alternative.x < 0: return _redirect_ferry(ferry, false, reserved)
		landing = alternative
	reserved.append(landing)
	var point := map.cell_to_world(landing)
	if not _sail_to(ferry, point): return _redirect_ferry(ferry, false, reserved)
	if ferry.position.distance_to(point) > 24: return true
	var aboard := ferry.passengers.size()
	EntityBase.Logistics.unload(ferry, _crossing.goal)
	if ferry.passengers.size() < aboard:
		world_ref.fire_power(team, "iron_curtain", ferry.position)
	return ferry.passengers.is_empty() or _redirect_ferry(ferry, false, reserved)

func _free_beach(center: Vector2i, reserved: Array[Vector2i]) -> Vector2i:
	var map: BattleMap = world_ref.battle_map
	for r in range(1, 4):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r: continue
				var cell := center + Vector2i(x, y)
				if cell in reserved or not map.can_walk_between(center, cell): continue
				if not EntityBase.Logistics.has_space(world_ref, cell): continue
				for direction in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
					if map.water_passable(cell + direction, false): return cell
	return Vector2i(-1, -1)

func _coordinate_fleet(troops: Array[Unit]) -> void:
	var convoy: Array[Unit] = []
	var capital: Array[Unit] = []
	var escorts: Array[Unit] = []
	var crossing: bool = _crossing.get("outbound", false) and not _crossing.get("blocked", false) and not _crossing.get("returning", false)
	for ship in troops:
		if not ship.is_naval() or ship.controller != null: continue
		if ship.entity_id == "ferry":
			if crossing and not ship.passengers.is_empty(): convoy.append(ship)
			continue
		if ship.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.PATROL]: continue
		if ship.entity_id in ["carrier", "missile_ship"]: capital.append(ship)
		else: escorts.append(ship)
	# Rescue loaded transports first, without changing the victim's landing orders.
	for victim: Unit in convoy + capital + escorts:
		if victim.grip_left <= 0.0 or not victim._grip_active(): continue
		var squid := victim.gripped_by
		var rescuer: Unit
		for dolphin in escorts:
			if dolphin.entity_id != "dolphin" or dolphin._fire_cd > 0.0 or dolphin.chrono_lock > 0.0: continue
			var echo := dolphin.get_active_weapon(squid)
			if dolphin.position.distance_to(squid.position) > echo.range: continue
			if not dolphin.can_target(squid) or not dolphin.has_firing_line(squid, echo): continue
			dolphin.target_entity = squid
			rescuer = dolphin
			break
		if rescuer != null: escorts.erase(rescuer)
	for ship in capital:
		if ship.order_mode == Unit.OrderMode.IDLE or (not convoy.is_empty() and ship.order_mode == Unit.OrderMode.ATTACK_MOVE and ship.target_pos.distance_to(_crossing.landing) > ship.get_active_weapon().range):
			_patrol_coast(ship, not convoy.is_empty())
	# Keep a separate screen for each loaded transport and long-range ship.
	for leader: Unit in convoy + capital:
		for sonar in [true, false]:
			var closest: Unit
			var best := INF
			var station := Vector2.INF
			for ship in escorts:
				if ship.def_data.has("sonar") != sonar: continue
				var distance := ship.position.distance_squared_to(leader.position)
				if distance >= best: continue
				var point := _escort_station(ship, leader, sonar)
				if point == Vector2.INF: continue
				closest = ship
				station = point
				best = distance
			if closest == null: continue
			escorts.erase(closest)
			_screen_ship(closest, station, sonar)
	for ship in escorts:
		if ship.order_mode == Unit.OrderMode.PATROL: ship.order_stop()
		if ship.order_mode == Unit.OrderMode.IDLE: _patrol_coast(ship, not convoy.is_empty())

func _escort_station(ship: Unit, leader: Unit, sonar: bool) -> Vector2:
	var map: BattleMap = world_ref.battle_map
	var forward := Vector2.RIGHT
	if leader.order_mode in [Unit.OrderMode.MOVE, Unit.OrderMode.ATTACK_MOVE] and leader.position != leader.target_pos:
		forward = leader.position.direction_to(leader.target_pos)
	var offset := forward * 2.0 if sonar else forward.orthogonal()
	var cell := map.world_to_cell(leader.position + offset * GameData.TILE_SIZE)
	if not map.water_passable(cell, false): cell = map.world_to_cell(leader.position)
	var point := map.cell_to_world(cell)
	if map.water_passable(cell, false) and map.clear_water_line(ship.position, point, leader): return point
	var route := map.water_route(ship.position, point, false)
	if route.is_empty() or route[-1].distance_to(leader.position) > 2 * GameData.TILE_SIZE: return Vector2.INF
	return route[-1]

func _screen_ship(ship: Unit, station: Vector2, sonar: bool) -> void:
	var tile := GameData.TILE_SIZE
	var on_patrol := ship.order_mode == Unit.OrderMode.PATROL and minf(ship.target_pos.distance_to(station), ship.patrol_end.distance_to(station)) <= tile
	if not on_patrol and ship.position.distance_to(station) > tile:
		if ship.order_mode != Unit.OrderMode.ATTACK_MOVE or ship.target_pos.distance_to(station) >= tile:
			ship.order_attack_move(station)
	elif not on_patrol:
		if ship.order_mode != Unit.OrderMode.IDLE: ship.order_stop()
		if sonar:
			var map: BattleMap = world_ref.battle_map
			for side in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
				var point: Vector2 = station + side * tile * 2
				if not map.clear_water_line(ship.position, point, ship) or not ship.can_travel_to(point): continue
				ship.issue(Unit.OrderMode.PATROL, point)
				break
	for enemy in _contacts:
		if not enemy is Unit or not ship.can_target(enemy): continue
		if not (enemy.def_data.get("submerged", false) if sonar else enemy.is_air): continue
		var weapon := ship.get_active_weapon(enemy)
		if ship.position.distance_to(enemy.position) <= weapon.range and ship.has_firing_line(enemy, weapon):
			ship.target_entity = enemy
			return

func _patrol_coast(ship: Unit, covering_landing: bool) -> void:
	var map: BattleMap = world_ref.battle_map
	var targets: Array[EntityBase] = []
	for contact in _contacts:
		if not ship.can_target(contact): continue
		var weapon := ship.get_active_weapon(contact)
		var distance := ship.position.distance_to(contact.position)
		if distance < weapon.get("min_range", 0.0):
			ship.order_attack(contact)
			return
		if distance <= weapon.range + (contact.radius if contact.is_building() else 0.0) and ship.has_firing_line(contact, weapon): return
		if covering_landing and contact.position.distance_to(_crossing.landing) > weapon.range: continue
		targets.append(contact)
	var focus: Vector2 = _crossing.landing if covering_landing else ship.position
	targets.sort_custom(func(a, b): return focus.distance_squared_to(a.position) < focus.distance_squared_to(b.position))
	for target in targets:
		var weapon := ship.get_active_weapon(target)
		var route := map.water_route(ship.position, target.position, false)
		var reach: float = weapon.range + (target.radius if target.is_building() else 0.0)
		for point in route:
			var distance := point.distance_to(target.position)
			if distance > reach or distance < weapon.get("min_range", 0.0): continue
			if weapon.proj_type in ["torpedo", "echo", "grip"] and not map.clear_water_line(point, target.position, target): continue
			ship.order_attack_move(point)
			return
	if covering_landing:
		var route := map.water_route(ship.position, _crossing.landing, false)
		for point in route:
			if point.distance_to(_crossing.landing) > ship.get_active_weapon().range: continue
			if ship.position.distance_to(point) > GameData.TILE_SIZE: ship.order_attack_move(point)
			return

func _unserved_yard() -> Building:
	if world_ref.count_building_type(team, "con_yard") < 2: return null
	for yard in world_ref.get_team_buildings(team):
		if yard.entity_id != "con_yard": continue
		var refinery: Building = world_ref.find_nearest_refinery(team, yard.position)
		if refinery == null or yard.position.distance_to(refinery.position) > GameData.BUILD_RADIUS_TILES * GameData.TILE_SIZE:
			return yard
	return null

func _find_build_spot(b_id: String) -> Vector2i:
	var anchor: Building = _unserved_yard() if b_id == "refinery" else null
	if anchor == null: anchor = world_ref.find_first_building(team, "con_yard")
	if anchor == null: return Vector2i(-1, -1)
	var map: BattleMap = world_ref.battle_map
	var center := map.world_to_cell(anchor.position)
	var definition := GameData.get_building_def(b_id)
	var is_def: bool = definition.get("tab", "") == "defense"
	# Reserve a lane between structures for harvesters and factory exits.
	var occupied: Array[Rect2i] = []
	for b in world_ref.buildings:
		if b.position.distance_to(anchor.position) < (GameData.BUILD_RADIUS_TILES + 6) * map.TS:
			occupied.append(Rect2i(b.grid_origin, b.grid_size).grow(1))
	var target := _last_seen if _memory_time > 0 else map.get_world_size() * 0.5
	var bias := anchor.position.direction_to(target)
	var ore := map.find_nearest_ore_cell(anchor.position, 25) if b_id == "refinery" else Vector2i(-1, -1)
	var best_cell := Vector2i(-1, -1)
	var best_score: float = INF
	for r in range(2, GameData.BUILD_RADIUS_TILES):
		if r >= best_score + (5.5 if is_def else 0.0): break
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r: continue
				var c := center + Vector2i(dx, dy)
				var score := Vector2(dx, dy).length()
				if is_def: score -= Vector2(dx, dy).normalized().dot(bias) * 5.5
				if ore.x >= 0: score += Vector2(c - ore).length() * 0.4
				if score >= best_score: continue
				var area := Rect2i(c, definition.size)
				if occupied.any(func(region): return region.intersects(area)): continue
				if world_ref.can_place_building(team, b_id, c):
					best_score = score
					best_cell = c
	return best_cell

func _enemy_has_air_units() -> bool:
	for u in _contacts:
		if u is Unit and u.is_air:
			return true
	return false

func _should_build_expansion_mcv() -> bool:
	if difficulty == "easy" or not world_ref.has_building_type(team, "con_yard"):
		return false
	if world_ref.count_building_type(team, "con_yard") >= 2 or world_ref.count_unit_type(team, "mcv") > 0:
		return false
	if world_ref.get_item_queue_count(team, "mcv") > 0:
		return false
	var funded: bool = world_ref.get_credits(team) >= 2300
	var mining: bool = world_ref.count_unit_type(team, "harvester") >= 2
	if not (funded or mining) or (world_ref.elapsed_time <= 160.0 and _find_nearest_local_ore_dist() <= 22.0): return false
	var factory: Building = world_ref.find_primary_building(team, "war_factory")
	if factory == null: return false
	var exit: Vector2 = world_ref.ground_exit(factory, GameData.UNITS.mcv.radius)
	return exit != Vector2.INF and _pick_expansion_world_pos(exit) != Vector2.ZERO

func _find_nearest_local_ore_dist() -> float:
	var hq: Building = world_ref.find_first_building(team, "con_yard")
	if hq == null:
		return 0.0
	var ore_c: Vector2i = world_ref.battle_map.find_nearest_ore_cell(hq.global_position, 40)
	if ore_c == Vector2i(-1, -1):
		return 99.0
	return Vector2(world_ref.battle_map.world_to_cell(hq.global_position) - ore_c).length()

func _manage_expansion_mcv() -> void:
	for u: Unit in world_ref.get_team_units(team):
		if u.entity_id != "mcv" or u.order_mode == Unit.OrderMode.SEEK_SERVICE:
			continue
		if _expansion_target != Vector2.ZERO and u.position.distance_to(_expansion_target) < 14.0:
			_expansion_target = Vector2.ZERO
			if world_ref.deploy_mcv(u): return
		if u.order_mode == Unit.OrderMode.IDLE or u.path.is_empty():
			_expansion_target = _pick_expansion_world_pos(u.position)
			if _expansion_target != Vector2.ZERO: u.order_move(_expansion_target)

func _pick_expansion_world_pos(from_pos: Vector2) -> Vector2:
	var map: BattleMap = world_ref.battle_map
	var hq: Building = world_ref.find_first_building(team, "con_yard")
	var fields := map.ore_spawners.duplicate()
	fields.sort_custom(func(a, b): return from_pos.distance_squared_to(map.cell_to_world(a)) < from_pos.distance_squared_to(map.cell_to_world(b)))
	for field in fields:
		var center := map.cell_to_world(field)
		if hq.position.distance_to(center) < 18 * map.TS: continue
		var ore := map.find_nearest_ore_cell(center, 5)
		if ore.x < 0: continue
		for r in range(4, 9):
			for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP]:
				var cell: Vector2i = field + direction * r
				if not world_ref.can_deploy_at(cell) or not map.can_walk_between(cell, ore): continue
				if map.can_walk_between(map.world_to_cell(from_pos), cell): return map.cell_to_world(cell)
	return Vector2.ZERO

func _capture_target(reserved: Array = [], engineer: Unit = null) -> Building:
	var bases: Array = world_ref.get_team_buildings(team)
	if bases.is_empty():
		return null
	var home: Vector2 = bases[0].global_position
	var best: Building = null
	var best_d2: float = 1400.0 * 1400.0
	for b in world_ref.get_team_buildings(GameData.Team.NEUTRAL):
		if b not in reserved and b.entity_id in ["oil", "depot", "hospital", "airstrip"]:
			var d2: float = home.distance_squared_to(b.global_position)
			if d2 > 1400.0 * 1400.0: continue
			if not world_ref.battle_map.same_land(world_ref.battle_map.world_to_cell(home), b.grid_origin): continue
			if b.entity_id == "oil": d2 *= 0.65
			if d2 < best_d2:
				if engineer != null and world_ref.battle_map.approach_point(engineer.position, b.position, b.radius + 26.0) == Vector2.INF: continue
				best_d2 = d2
				best = b
	var origin := engineer.position if engineer != null else home
	for site in _contacts:
		if not site is Building or not site.is_alive or site in reserved or world_ref.allied(team, site.team): continue
		if site.entity_id in GameData.POWER_COOLDOWNS:
			if world_ref.has_building_type(team, site.entity_id): continue
		elif site.entity_id in ["tech_center", "radar"]:
			if world_ref.has_tech_requirements(team, [site.entity_id]): continue
		elif site.entity_id in ["con_yard", "barracks", "war_factory", "dock", "airfield"]:
			if world_ref.find_primary_building(team, site.entity_id, site.faction) != null: continue
		else: continue
		var distance := origin.distance_squared_to(site.position)
		if distance >= best_d2: continue
		if world_ref.battle_map.approach_point(origin, site.position, site.radius + 26.0) == Vector2.INF: continue
		best = site
		best_d2 = distance
	return best

func _broken_bridge(engineer: Unit = null, reserved: Array = []) -> int:
	var map: BattleMap = world_ref.battle_map
	var closest := -1
	var distance := INF
	for bridge in map.bridges:
		if bridge.intact or bridge.id in reserved: continue
		if engineer == null: return bridge.id
		var d := engineer.position.distance_squared_to(bridge.center)
		if d < distance and map.approach_point(engineer.position, bridge.center, Unit.BRIDGE_REPAIR_RANGE) != Vector2.INF:
			closest = bridge.id
			distance = d
	return closest

func _nearby_shelter(unit: Unit, shelters: Array[Building], occupied: Dictionary) -> Building:
	var best: Building
	var distance := 360.0
	for b in shelters:
		if b.passengers.size() + occupied.get(b, 0) >= b.capacity: continue
		var d := unit.position.distance_to(b.position)
		if d >= distance or EntityBase.Logistics.boarding_point(unit, b) == Vector2.INF: continue
		best = b
		distance = d
	return best

func _assign_service(troops: Array[Unit], facilities: Array[Building], reserved: Array) -> bool:
	var helpers: Array[Unit] = []
	var patients: Array[Unit] = []
	for u in troops:
		if u.order_mode in [Unit.OrderMode.BOARD, Unit.OrderMode.CHARGE, Unit.OrderMode.CAPTURE_OR_REPAIR, Unit.OrderMode.REPAIR_BRIDGE, Unit.OrderMode.SERVICE, Unit.OrderMode.SEEK_SERVICE]: continue
		if u in reserved or u.entity_id == "ferry": continue
		if u.is_repair_vehicle() and u.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD] and u.parasite_team < 0:
			helpers.append(u)
		if EntityBase.Logistics.needs_service(u) and (not u.demolition.is_empty() or u.parasite_team >= 0 or u.get_hp_ratio() < 0.75): patients.append(u)
	patients.sort_custom(func(a: Unit, b: Unit):
		if a.demolition.is_empty() != b.demolition.is_empty(): return not a.demolition.is_empty()
		if (a.parasite_team >= 0) != (b.parasite_team >= 0): return a.parasite_team >= 0
		return a.get_hp_ratio() < b.get_hp_ratio())
	var need_helper := false
	for u in patients:
		if u.order_mode == Unit.OrderMode.SERVICE: continue
		var helper := EntityBase.Logistics.nearest_service(u, helpers) as Unit
		if helper != null:
			helper.issue(Unit.OrderMode.SERVICE, u)
			helpers.erase(helper)
			helpers.erase(u)
		elif not u.can_harvest or not u.demolition.is_empty() or u.parasite_team >= 0 or u.get_hp_ratio() < 0.28:
			var facility := EntityBase.Logistics.nearest_service(u, facilities)
			if facility != null:
				u.issue(Unit.OrderMode.SEEK_SERVICE, facility)
				helpers.erase(u)
			elif u.parasite_team >= 0:
				need_helper = true
	return need_helper

func _specialist_target(u: Unit, assigned: Array) -> EntityBase:
	var best: EntityBase
	var score := -1.0
	for enemy in _contacts:
		if enemy in assigned or not u.can_target(enemy): continue
		var data: Dictionary = GameData.BUILDINGS[enemy.entity_id] if enemy is Building else GameData.UNITS[enemy.entity_id]
		var value := float(data.cost) / (u.position.distance_to(enemy.position) + GameData.TILE_SIZE)
		if value <= score or not _can_reach(u, enemy.position): continue
		score = value
		best = enemy
	return best

func _manage_specialists() -> void:
	var bridges := []
	var shelters: Array[Building] = []
	var occupied := {}
	for b in world_ref.get_team_buildings(GameData.Team.NEUTRAL):
		if b.entity_id == "outpost" and b.get_hp_ratio() >= 0.3: shelters.append(b)
	var offline: Array[Building] = []
	var facilities: Array[Building] = []
	var armed: Array[Building] = []
	for b in world_ref.get_team_buildings(team):
		if not b.demolition.is_empty() and b.entity_id != "outpost": armed.append(b)
		if b.entity_id in EntityBase.Logistics.FACILITIES: facilities.append(b)
		if b.entity_id == "tesla_coil" and not b.is_powered(): offline.append(b)
		if b.entity_id == "outpost":
			if b.get_hp_ratio() >= 0.3: shelters.append(b)
			elif not b.passengers.is_empty(): b.activate()
	var troops: Array[Unit] = world_ref.get_team_units(team)
	var reserved := _reserved_vehicles(troops)
	var incoming_engineer := false
	var assigned := []
	for friendly in troops:
		if friendly.entity_id in ["psion", "demolition"] and is_instance_valid(friendly.target_entity): assigned.append(friendly.target_entity)
		if friendly.order_mode == Unit.OrderMode.CHARGE: offline.erase(friendly.target_entity)
		if friendly.order_mode == Unit.OrderMode.REPAIR_BRIDGE: bridges.append(friendly.target_bridge_id)
		if friendly.order_mode == Unit.OrderMode.BOARD and is_instance_valid(friendly.target_entity):
			if friendly.can_capture and friendly.target_entity.entity_id == "ifv": incoming_engineer = true
			if friendly.target_entity.entity_id == "outpost": occupied[friendly.target_entity] = occupied.get(friendly.target_entity, 0) + 1
		if friendly.can_capture and friendly.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and is_instance_valid(friendly.target_entity):
			if friendly.target_entity in armed: armed.erase(friendly.target_entity)
			elif world_ref.allied(friendly.target_entity.team, team): friendly.order_stop()
			else: reserved.append(friendly.target_entity)
	var need_helper := _assign_service(troops, facilities, reserved) and not incoming_engineer
	var available := {}
	for u in troops:
		if u.entity_id in ["gi", "conscript"] and u.order_mode != Unit.OrderMode.BOARD:
			available[u.entity_id] = available.get(u.entity_id, 0) + 1
	for u in troops:
		if u.is_parachuting() or u.controller != null or u.controlled_unit != null or u.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]: continue
		if u.entity_id in ["psion", "demolition"]:
			var target := _specialist_target(u, assigned)
			if target != null:
				assigned.append(target)
				u.order_attack(target)
		elif u.entity_id == "spy":
			if u.disguise.is_empty():
				for enemy in _contacts:
					if enemy is Unit and u.can_target(enemy):
						u.order_attack(enemy)
						break
			var objective := _spy_target(u.position)
			if objective != null and not u.disguise.is_empty(): u.order_attack(objective)
		elif u.entity_id == "guard_dog":
			var yard: Building = world_ref.find_primary_building(team, "con_yard")
			if yard != null and u.position.distance_to(yard.position) > u.sight_range * GameData.TILE_SIZE:
				var post: Vector2 = world_ref.battle_map.approach_point(u.position, yard.position, yard.radius + 64.0)
				if post != Vector2.INF: u.order_move(post)
			elif u.order_mode == Unit.OrderMode.IDLE: u.order_guard()
		elif available.get(u.entity_id, 0) > 3:
			var shelter := _nearby_shelter(u, shelters, occupied)
			if shelter == null: continue
			u.issue(Unit.OrderMode.BOARD, shelter)
			occupied[shelter] = occupied.get(shelter, 0) + 1
			available[u.entity_id] -= 1
		elif u.entity_id == "tesla_trooper":
			for tower in offline:
				if not _can_reach(u, tower.position): continue
				u.issue(Unit.OrderMode.CHARGE, tower)
				offline.erase(tower)
				break
		elif u.can_capture:
			for site in armed:
				if u.position.distance_to(site.position) > site.radius + 26.0 + u.move_speed * site.demolition.left: continue
				u.order_attack(site)
				if u.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR:
					armed.erase(site)
					break
			if u.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR: continue
			if need_helper:
				for car in troops:
					if car.entity_id != "ifv" or not car.passengers.is_empty() or car in reserved: continue
					if car.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD] or world_ref.battle_map.find_path(u.position, car.position).is_empty(): continue
					u.issue(Unit.OrderMode.BOARD, car)
					need_helper = false
					break
				if u.order_mode == Unit.OrderMode.BOARD: continue
			var bridge := _broken_bridge(u, bridges)
			if bridge >= 0:
				u.issue(Unit.OrderMode.REPAIR_BRIDGE, bridge)
				bridges.append(bridge)
				continue
			var target_site := _capture_target(reserved, u)
			if target_site != null:
				reserved.append(target_site)
				u.order_attack(target_site)
