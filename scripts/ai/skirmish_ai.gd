class_name SkirmishAI
extends Node
## Autonomous AI Commander handling economy, tech progression, base placement, defense, and attack waves.

var world_ref: Node = null
var team: int = GameData.Team.ENEMY
var faction: String = "soviet"
var difficulty: String = "normal" # "easy", "normal", "brutal"

var style := 0
var _contacts: Array[EntityBase] = []
var _last_seen := Vector2.ZERO
var _memory_time := 0.0
var _scout_index := 0
var _scout_cd := 0.0
var _think_timer: float = 0.0
var _wave_threshold: int = 7
var _income_mult: float = 1.0
var _dock_retry := 0.0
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
	if world_ref == null or world_ref.match_ended or world_ref.campaign_ctrl.mission_id == "tutorial":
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

	# 2. Auto-repair damaged AI structures
	if world_ref.get_credits(team) > 350:
		for b: Building in world_ref.get_team_buildings(team):
			if b.get_hp_ratio() < 0.72 and not b.is_repairing:
				b.is_repairing = true

	# 3. Place any finished building
	var ready_b: String = world_ref.get_ready_building(team)
	if ready_b != "":
		var origin := _find_build_spot(ready_b)
		if origin != Vector2i(-1, -1):
			world_ref.place_building(team, ready_b, origin)
		else:
			world_ref.cancel_queue(team, "building")

	# 4. Macro Building Production
	_plan_buildings()

	# 5. Unit Production (Infantry & Vehicles)
	_plan_units()

	# 6. Superweapon Launch
	_try_fire_superweapon()

	# 7. Specialists (capture, garrison and repairs) + Defense & Attack Micro
	_manage_specialists()
	_coordinate_army()

func _plan_buildings() -> void:
	var yard: Building = world_ref.find_primary_building(team, "con_yard")
	if yard == null:
		return
	if world_ref.get_queue_size(team, "building") > 0 or world_ref.get_ready_building(team) != "":
		return

	var p_prod: int = world_ref.get_power_produced(team)
	var p_cons: int = world_ref.get_power_consumed(team)
	var credits: int = world_ref.get_credits(team)

	# Priority 1: Maintain power surplus
	if p_prod < p_cons + 35:
		if yard.faction == "soviet" and world_ref.can_queue_item(team, "nuclear_reactor") and credits >= 450:
			world_ref.enqueue_item(team, "nuclear_reactor")
			return
		elif world_ref.can_queue_item(team, "power_plant"):
			world_ref.enqueue_item(team, "power_plant")
			return

	# Priority 2: Economy & Core Tech Chain
	var ref_count: int = world_ref.count_building_type(team, "refinery")
	var bar_count: int = world_ref.count_building_type(team, "barracks")
	var wf_count: int = world_ref.count_building_type(team, "war_factory")
	var radar_count: int = world_ref.count_building_type(team, "radar")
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
	if radar_count == 0 and world_ref.can_queue_item(team, "radar"):
		world_ref.enqueue_item(team, "radar")
		return

	# Priority 3: Base defenses + Anti-Air
	var low_def_id: String = "pillbox" if yard.faction == "allied" else "sentry_gun"
	var aa_def_id: String = "patriot" if yard.faction == "allied" else "flak_cannon"
	var hi_def_id: String = "prism_tower" if yard.faction == "allied" else "tesla_coil"
	var max_low_def: int = (2 if difficulty == "easy" else 3) + [0, -1, 1][style]
	var max_hi_def: int = 1 if difficulty == "easy" else (2 if difficulty == "normal" else 3)
	var enemy_has_air: bool = _enemy_has_air_units()
	var max_aa_def: int = 2 if enemy_has_air else (1 if difficulty != "easy" else 0)

	# Invest after the first defensive position while the mines are productive.
	if difficulty != "easy" and world_ref.count_building_type(team, low_def_id) > 0 and world_ref.count_unit_type(team, "harvester") >= 2:
		if world_ref.elapsed_time >= _dock_retry and not world_ref.has_building_type(team, "dock"):
			if _find_build_spot("dock").x >= 0:
				world_ref.enqueue_item(team, "dock")
				return
			_dock_retry = world_ref.elapsed_time + 30.0
		if not world_ref.has_building_type(team, "airfield") and world_ref.can_queue_item(team, "airfield"):
			world_ref.enqueue_item(team, "airfield")
			return
	if world_ref.count_building_type(team, low_def_id) < max_low_def and world_ref.can_queue_item(team, low_def_id):
		world_ref.enqueue_item(team, low_def_id)
		return
	if world_ref.count_building_type(team, aa_def_id) < max_aa_def and world_ref.can_queue_item(team, aa_def_id):
		world_ref.enqueue_item(team, aa_def_id)
		return
	if tech_count == 0 and difficulty != "easy" and credits >= 900 and world_ref.can_queue_item(team, "tech_center"):
		world_ref.enqueue_item(team, "tech_center")
		return
	if world_ref.count_building_type(team, hi_def_id) < max_hi_def and credits >= 700 and world_ref.can_queue_item(team, hi_def_id):
		world_ref.enqueue_item(team, hi_def_id)
		return

	# Priority 4: Strategic support and additional production
	if difficulty != "easy":
		var support := "chronosphere" if yard.faction == "allied" else "iron_curtain"
		if not world_ref.has_building_type(team, support) and credits >= 1300 and world_ref.can_queue_item(team, support):
			world_ref.enqueue_item(team, support)
			return
		var sw_id: String = "weather_controller" if yard.faction == "allied" else "nuclear_silo"
		if world_ref.count_building_type(team, sw_id) == 0 and credits >= 1500 and world_ref.can_queue_item(team, sw_id):
			world_ref.enqueue_item(team, sw_id)
			return
		if wf_count < 2 and credits >= 1600 and world_ref.can_queue_item(team, "war_factory"):
			world_ref.enqueue_item(team, "war_factory")
			return

func _plan_units() -> void:
	var credits: int = world_ref.get_credits(team)
	if credits < 120:
		return

	# Ensure Harvesters if refinery exists
	var ref_count: int = world_ref.count_building_type(team, "refinery")
	var harv_count: int = world_ref.count_unit_type(team, "harvester") + world_ref.get_item_queue_count(team, "harvester")
	var desired_harv: int = mini(3, ref_count + (1 if difficulty == "brutal" else 0))

	if credits < 500 and harv_count >= desired_harv and (world_ref.get_queue_size(team, "building") > 0 or world_ref.get_item_queue_count(team, "mcv") > 0): return
	if world_ref.has_building_type(team, "war_factory") and world_ref.get_queue_size(team, "vehicle") < 2:
		if harv_count < desired_harv and world_ref.can_queue_item(team, "harvester"):
			world_ref.enqueue_item(team, "harvester")
		elif _should_build_expansion_mcv() and world_ref.can_queue_item(team, "mcv"):
			world_ref.enqueue_item(team, "mcv")
		else:
			var veh_choice := _pick_vehicle()
			if veh_choice != "" and world_ref.can_queue_item(team, veh_choice):
				world_ref.enqueue_item(team, veh_choice)

	if world_ref.has_building_type(team, "barracks") and world_ref.get_queue_size(team, "infantry") < 2:
		if difficulty != "easy" and credits >= 550 and world_ref.count_unit_type(team, "engineer") == 0 and world_ref.get_item_queue_count(team, "engineer") == 0 and _find_uncaptured_neutral_site() != null and world_ref.can_queue_item(team, "engineer"):
			world_ref.enqueue_item(team, "engineer")
		else:
			var inf_choice := _pick_infantry()
			if inf_choice != "" and world_ref.can_queue_item(team, inf_choice):
				world_ref.enqueue_item(team, inf_choice)

func _pick_infantry() -> String:
	var r: float = randf()
	if world_ref.find_primary_building(team, "barracks").faction == "allied":
		if world_ref.can_queue_item(team, "sky_trooper") and r < 0.34:
			return "sky_trooper"
		if world_ref.can_queue_item(team, "tanya") and world_ref.count_unit_type(team, "tanya") == 0 and r < 0.48:
			return "tanya"
		return "gi"
	else:
		if world_ref.can_queue_item(team, "tesla_trooper") and r < 0.28:
			return "tesla_trooper"
		return "flak_trooper" if r < 0.46 else "conscript"

func _pick_vehicle() -> String:
	var r: float = randf()
	if difficulty != "easy":
		for id in ["cutter", "wing"]:
			if not world_ref.can_queue_item(team, id): continue
			var count: int = world_ref.count_unit_type(team, id) + world_ref.get_item_queue_count(team, id)
			if count == 0 or (count < 3 and r < 0.18): return id
	var enemy_air: bool = _enemy_has_air_units()
	if world_ref.find_primary_building(team, "war_factory").faction == "allied":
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

func _observe() -> void:
	_contacts.clear()
	var observers := PackedVector3Array()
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
			if entity is Unit and entity.cloaked and not world_ref.has_nearby_detector(entity.global_position, team, 105.0): continue
			if unrestricted:
				_contacts.append(entity)
				continue
			for observer in observers:
				if Vector2(observer.x, observer.y).distance_squared_to(entity.position) <= observer.z:
					_contacts.append(entity)
					break

func _try_fire_superweapon() -> void:
	if world_ref.get_ready_superweapon(team) == "": return
	var best: Building
	for target in _contacts:
		if target is Building and (best == null or target.cost > best.cost): best = target
	if best != null: world_ref.fire_superweapon(team, best.global_position)

func _coordinate_army() -> void:
	var bases: Array = world_ref.get_team_buildings(team)
	if bases.is_empty(): return
	var home: Vector2 = bases[0].global_position
	var threat := Vector2.ZERO
	var relief := Vector2.ZERO
	var allied_yards: Array = world_ref.buildings.filter(func(b): return b.team != team and b.entity_id == "con_yard" and world_ref.allied(team, b.team))
	var objective := Vector2.ZERO
	var best := -INF
	for target in _contacts:
		var distance := home.distance_to(target.global_position)
		if distance < 520.0:
			threat = target.global_position
		elif target is Unit and not target.get_active_weapon().is_empty():
			for yard in allied_yards:
				if yard.position.distance_squared_to(target.position) < 380.0 * 380.0:
					relief = target.position
					break
		var value := (1000.0 if target.is_building() else 100.0) - distance * 0.1
		if target.entity_id in ["refinery", "harvester"] and style == 1: value += 1500.0
		if value > best:
			best = value
			objective = target.global_position
	if objective != Vector2.ZERO:
		_last_seen = objective
		_memory_time = 45.0
	elif _memory_time > 0.0: objective = _last_seen
	var available: Array[Unit] = []
	var advance: Unit
	var aircraft: Array[Unit] = []
	for u: Unit in world_ref.get_team_units(team):
		if u.entity_id == "wing":
			if not u.returning and u.order_mode == Unit.OrderMode.IDLE and (not u.landed or u.fuel >= 30.0): aircraft.append(u)
			continue
		if u.entity_id == "cutter":
			if u.order_mode == Unit.OrderMode.IDLE: _patrol_coast(u)
			continue
		if u.can_harvest or u.parasite_team >= 0 or u.get_active_weapon().is_empty(): continue
		if u.get_hp_ratio() < 0.28:
			if u.global_position.distance_to(home) > 210.0 and u.order_mode != Unit.OrderMode.MOVE:
				u.order_move(home + Vector2(0, 95))
			continue
		if u.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]: available.append(u)
		elif u.order_mode == Unit.OrderMode.ATTACK_MOVE: advance = u
	var destination := threat if threat != Vector2.ZERO else (relief if relief != Vector2.ZERO else objective)
	if destination != Vector2.ZERO:
		for wing in aircraft: wing.order_attack_move(destination)
	if threat != Vector2.ZERO:
		for u in available: u.order_attack_move(threat)
		if world_ref.get_support_info(team).ready: world_ref.fire_support_power(team, home)
		return
	if relief != Vector2.ZERO and available.size() >= 2:
		for i in mini(3, available.size() / 2): available.pop_front().order_attack_move(relief)
	if objective == Vector2.ZERO and (not available.is_empty() or not aircraft.is_empty()) and _scout_cd <= 0.0:
		var destinations: Array[Vector2i] = []
		for t in world_ref.team_state:
			if not world_ref.allied(t, team): destinations.append(world_ref.spawn_points[t])
		if destinations.is_empty(): return
		var dest: Vector2 = world_ref.battle_map.cell_to_world(destinations[_scout_index % destinations.size()])
		_scout_index += 1
		_scout_cd = 18.0
		if not aircraft.is_empty(): aircraft.front().order_attack_move(dest)
		var scouts := available.size() if world_ref.elapsed_time > 120 and available.size() >= 3 else mini(1, available.size())
		for i in scouts: available[i].order_attack_move(dest)
		return
	if _attack_cd > 0.0 or objective == Vector2.ZERO: return
	var needed := 2 if advance != null or world_ref.elapsed_time > 120.0 else _wave_threshold
	if available.size() < needed: return
	_attack_cd = 22.0 if difficulty == "easy" else (14.0 if difficulty == "normal" else 10.0)
	if world_ref.get_support_info(team).ready:
		world_ref.fire_support_power(team, objective if faction == "allied" else available[0].global_position)
	for u in available:
		u.order_attack_move(objective + Vector2(randf_range(-48, 48), randf_range(-48, 48)))

func _patrol_coast(ship: Unit) -> void:
	var map: BattleMap = world_ref.battle_map
	var reach: float = ship.get_active_weapon().range
	var target: EntityBase
	var best := INF
	for contact in _contacts:
		if contact is Unit and contact.is_air and not ship.get_active_weapon().get("can_hit_air", false): continue
		var distance := ship.position.distance_to(contact.position)
		if distance <= reach: return
		if distance < best:
			best = distance
			target = contact
	if target == null: return
	var route := map.water_route(ship.position, target.position, false)
	if not route.is_empty() and route[-1].distance_to(target.position) <= reach + target.radius:
		ship.order_attack_move(route[-1])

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
	if difficulty == "easy":
		return false
	if world_ref.count_building_type(team, "con_yard") >= 2 or world_ref.count_unit_type(team, "mcv") > 0:
		return false
	if world_ref.get_item_queue_count(team, "mcv") > 0:
		return false
	var funded: bool = world_ref.get_credits(team) >= 2300
	var mining: bool = world_ref.count_unit_type(team, "harvester") >= 2
	return (funded or mining) and (world_ref.elapsed_time > 160.0 or _find_nearest_local_ore_dist() > 22.0)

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
		if u.entity_id != "mcv":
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
		if hq.position.distance_to(center) < 18 * map.TS or map.find_nearest_ore_cell(center, 5).x < 0: continue
		for r in range(4, 9):
			for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP]:
				var cell: Vector2i = field + direction * r
				if not world_ref.can_deploy_at(cell): continue
				var dest := map.cell_to_world(cell)
				if not map.find_path(from_pos, dest).is_empty(): return dest
	return Vector2.ZERO

func _find_uncaptured_neutral_site(reserved: Array = []) -> Building:
	var bases: Array = world_ref.get_team_buildings(team)
	if bases.is_empty():
		return null
	var home: Vector2 = bases[0].global_position
	var best: Building = null
	var best_d2: float = 1400.0 * 1400.0
	for b in world_ref.get_team_buildings(GameData.Team.NEUTRAL):
		if b not in reserved and b.entity_id in ["oil", "depot", "hospital"]:
			var d2: float = home.distance_squared_to(b.global_position)
			if d2 > 1400.0 * 1400.0: continue
			if b.entity_id == "oil": d2 *= 0.65
			if d2 < best_d2:
				best_d2 = d2
				best = b
	return best

func _manage_specialists() -> void:
	var reserved := []
	var repair_target: Unit = null
	var empty_ifv: Unit
	var infantry: Unit
	var shelter: Building = world_ref.find_first_building(GameData.Team.NEUTRAL, "outpost")
	for friendly in world_ref.get_team_units(team):
		if friendly.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]:
			if friendly.entity_id == "ifv" and friendly.passengers.is_empty(): empty_ifv = friendly
			if friendly.entity_id in ["gi", "conscript"] and shelter != null and friendly.position.distance_to(shelter.position) < 360:
				infantry = friendly
		if friendly.can_capture and friendly.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and is_instance_valid(friendly.target_entity):
			if world_ref.allied(friendly.target_entity.team, team): friendly.order_stop()
			else: reserved.append(friendly.target_entity)
		if not friendly.def_data.get("is_air", false) and not friendly.is_infantry and (friendly.parasite_team >= 0 or (repair_target == null and friendly.get_hp_ratio() < 0.75)):
			repair_target = friendly
	if infantry != null and world_ref.count_unit_type(team, infantry.entity_id) > 3:
		infantry.issue(Unit.OrderMode.BOARD, shelter)
	for u: Unit in world_ref.get_team_units(team):
		if u.can_capture and u.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]:
			if repair_target != null and repair_target.parasite_team >= 0 and empty_ifv != null:
				u.issue(Unit.OrderMode.BOARD, empty_ifv)
				empty_ifv = null
				continue
			var target_site := _find_uncaptured_neutral_site(reserved)
			if target_site != null:
				reserved.append(target_site)
				u.order_attack(target_site)
		elif u.is_repair_vehicle() and repair_target != null and u.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]:
			u.order_move(repair_target.global_position)
			return
	if repair_target != null and repair_target.parasite_team >= 0:
		var service: Building = world_ref.find_first_building(team, "service")
		if service != null and repair_target.order_mode != Unit.OrderMode.MOVE:
			repair_target.order_move(service.position)
