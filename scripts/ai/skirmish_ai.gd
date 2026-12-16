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
	if world_ref.get_credits(team) > 2500 and world_ref.has_building_type(team, "radar"):
		for tech in BattleWorld.Research.options(world_ref, team):
			if BattleWorld.Research.start(world_ref, team, tech): break

	# 6. Superweapon Launch
	_try_fire_superweapon()

	# 7. Specialists (Engineer neutral capture & Mechanic repair) + Defense & Attack Micro
	_manage_specialists()
	_coordinate_army()

func _plan_buildings() -> void:
	if not world_ref.has_building_type(team, "con_yard"):
		return
	if world_ref.get_queue_size(team, "building") > 0 or world_ref.get_ready_building(team) != "":
		return

	var p_prod: int = world_ref.get_power_produced(team)
	var p_cons: int = world_ref.get_power_consumed(team)
	var credits: int = world_ref.get_credits(team)

	# Priority 1: Maintain power surplus
	if p_prod < p_cons + 35:
		if faction == "soviet" and world_ref.can_queue_item(team, "nuclear_reactor") and credits >= 450:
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
	if ref_count < 2 and credits >= 700 and world_ref.can_queue_item(team, "refinery"):
		world_ref.enqueue_item(team, "refinery")
		return
	if radar_count == 0 and world_ref.can_queue_item(team, "radar"):
		world_ref.enqueue_item(team, "radar")
		return

	# Priority 3: Base defenses + Anti-Air
	var low_def_id: String = "pillbox" if faction == "allied" else "sentry_gun"
	var aa_def_id: String = "patriot" if faction == "allied" else "flak_cannon"
	var hi_def_id: String = "prism_tower" if faction == "allied" else "tesla_coil"
	var max_low_def: int = (2 if difficulty == "easy" else 3) + [0, -1, 1][style]
	var max_hi_def: int = 1 if difficulty == "easy" else (2 if difficulty == "normal" else 3)
	var enemy_has_air: bool = _enemy_has_air_units()
	var max_aa_def: int = 2 if enemy_has_air else (1 if difficulty != "easy" else 0)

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

	# Priority 4: Second War Factory, Airfield, Naval Dock or Superweapon on Normal/Brutal
	if difficulty != "easy":
		if world_ref.count_building_type(team, "airfield") == 0 and credits >= 1100 and world_ref.can_queue_item(team, "airfield"):
			world_ref.enqueue_item(team, "airfield")
			return
		if world_ref.count_building_type(team, "dock") == 0 and credits >= 1000 and world_ref.can_queue_item(team, "dock") and _find_build_spot("dock") != Vector2i(-1, -1):
			world_ref.enqueue_item(team, "dock")
			return
		var support := "chronosphere" if faction == "allied" else "iron_curtain"
		if not world_ref.has_building_type(team, support) and credits >= 1300 and world_ref.can_queue_item(team, support):
			world_ref.enqueue_item(team, support)
			return
		var sw_id: String = "weather_controller" if faction == "allied" else "nuclear_silo"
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
	var harv_count: int = world_ref.count_unit_type(team, "harvester")
	var desired_harv: int = mini(3, ref_count + (1 if difficulty == "brutal" else 0))

	if world_ref.has_building_type(team, "war_factory") and world_ref.get_queue_size(team, "vehicle") < 2:
		var has_infested: bool = world_ref.get_team_units(team).any(func(u: Unit): return u.parasite_team >= 0)
		if has_infested and world_ref.count_unit_type(team, "mechanic") == 0 and world_ref.can_queue_item(team, "mechanic"):
			world_ref.enqueue_item(team, "mechanic")
		elif harv_count < desired_harv and world_ref.can_queue_item(team, "harvester"):
			world_ref.enqueue_item(team, "harvester")
		elif _should_build_expansion_mcv() and world_ref.can_queue_item(team, "mcv"):
			world_ref.enqueue_item(team, "mcv")
		else:
			var veh_choice := _pick_vehicle()
			if veh_choice != "" and world_ref.can_queue_item(team, veh_choice):
				world_ref.enqueue_item(team, veh_choice)

	if world_ref.has_building_type(team, "barracks") and world_ref.get_queue_size(team, "infantry") < 2:
		if difficulty != "easy" and credits >= 550 and world_ref.count_unit_type(team, "engineer") == 0 and _find_uncaptured_neutral_site() != null and world_ref.can_queue_item(team, "engineer"):
			world_ref.enqueue_item(team, "engineer")
		else:
			var inf_choice := _pick_infantry()
			if inf_choice != "" and world_ref.can_queue_item(team, inf_choice):
				world_ref.enqueue_item(team, inf_choice)

func _pick_infantry() -> String:
	var r: float = randf()
	if faction == "allied":
		if world_ref.can_queue_item(team, "sky_trooper") and r < 0.34:
			return "sky_trooper"
		if world_ref.can_queue_item(team, "tanya") and world_ref.count_unit_type(team, "tanya") == 0 and r < 0.48:
			return "tanya"
		return "rocketeer" if r < 0.68 else "gi"
	else:
		if world_ref.can_queue_item(team, "tesla_trooper") and r < 0.28:
			return "tesla_trooper"
		return "flak_trooper" if r < 0.46 else "conscript"

func _pick_vehicle() -> String:
	var r: float = randf()
	if difficulty != "easy" and world_ref.has_building_type(team, "airfield") and world_ref.count_unit_type(team, "wing") < 3 and world_ref.can_queue_item(team, "wing") and r < 0.25:
		return "wing"
	if difficulty != "easy" and world_ref.has_building_type(team, "dock") and world_ref.count_unit_type(team, "cutter") < 3 and world_ref.can_queue_item(team, "cutter") and r < 0.28:
		return "cutter"
	var enemy_air: bool = _enemy_has_air_units()
	if faction == "allied":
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
	var observers: Array = []
	var unrestricted: bool = not world_ref.fog_of_war.fog_enabled
	for entry in [world_ref.units, world_ref.buildings]:
		for entity in entry:
			if world_ref.allied(entity.team, team):
				observers.append(entity)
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
				var radius: float = world_ref.sight(observer) * GameData.TILE_SIZE
				if observer.global_position.distance_squared_to(entity.global_position) <= radius * radius:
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
	var objective := Vector2.ZERO
	var best := -INF
	for target in _contacts:
		var distance := home.distance_to(target.global_position)
		if distance < 520.0: threat = target.global_position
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
	for u: Unit in world_ref.get_team_units(team):
		if u.get_active_weapon().is_empty(): continue
		if u.get_hp_ratio() < 0.28:
			if u.global_position.distance_to(home) > 210.0 and u.order_mode != Unit.OrderMode.MOVE:
				u.order_move(home + Vector2(0, 95))
			continue
		if u.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]: available.append(u)
		elif u.order_mode == Unit.OrderMode.ATTACK_MOVE: advance = u
	if threat != Vector2.ZERO:
		for u in available: u.order_attack_move(threat)
		if world_ref.get_support_info(team).ready: world_ref.fire_support_power(team, home)
		return
	if objective == Vector2.ZERO and not available.is_empty() and _scout_cd <= 0.0:
		var destinations: Array[Vector2i] = []
		for t in world_ref.team_state:
			if not world_ref.allied(t, team): destinations.append(world_ref.spawn_points[t])
		var dest: Vector2 = world_ref.battle_map.cell_to_world(destinations[_scout_index % destinations.size()])
		_scout_index += 1
		_scout_cd = 18.0
		available.pop_front().order_attack_move(dest)
		return
	if _attack_cd > 0.0 or objective == Vector2.ZERO: return
	var needed := 2 if advance != null else _wave_threshold
	if available.size() < needed: return
	_attack_cd = 22.0 if difficulty == "easy" else (14.0 if difficulty == "normal" else 10.0)
	if world_ref.get_support_info(team).ready:
		world_ref.fire_support_power(team, objective if faction == "allied" else available[0].global_position)
	for u in available:
		u.order_attack_move(objective + Vector2(randf_range(-48, 48), randf_range(-48, 48)))

func _find_build_spot(b_id: String) -> Vector2i:
	var anchors: Array = world_ref.get_team_buildings(team)
	if anchors.is_empty():
		return Vector2i(-1, -1)
	var center_cell: Vector2i = world_ref.battle_map.world_to_cell(anchors[0].global_position)
	var is_def: bool = GameData.get_building_def(b_id).get("tab", "") == "defense"
	var target: Vector2 = _last_seen if _memory_time > 0 else world_ref.battle_map.get_world_size() * 0.5
	var bias_dir: Vector2 = anchors[0].position.direction_to(target)

	var best_cell := Vector2i(-1, -1)
	var best_score: float = INF
	for r in range(2, GameData.BUILD_RADIUS_TILES):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var c := center_cell + Vector2i(dx, dy)
				if world_ref.can_place_building(team, b_id, c):
					var score: float = Vector2(dx, dy).length()
					if is_def:
						var dot: float = Vector2(dx, dy).normalized().dot(bias_dir)
						score -= dot * 5.5
					if b_id == "refinery":
						var ore_c: Vector2i = world_ref.battle_map.find_nearest_ore_cell(world_ref.battle_map.cell_to_world(c), 25)
						if ore_c != Vector2i(-1, -1):
							score += Vector2(c - ore_c).length() * 0.4
					if score < best_score:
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
	if world_ref.get_credits(team) < 2300:
		return false
	return world_ref.elapsed_time > 180.0 or _find_nearest_local_ore_dist() > 22.0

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
		if _expansion_target == Vector2.ZERO:
			_expansion_target = _pick_expansion_world_pos(u.global_position)
		if _expansion_target == Vector2.ZERO:
			return
		if u.global_position.distance_to(_expansion_target) <= 130.0:
			if not world_ref.deploy_mcv(u):
				_expansion_target = _pick_expansion_world_pos(u.global_position + Vector2(randf_range(-96, 96), randf_range(-96, 96)))
				u.order_move(_expansion_target)
			else:
				_expansion_target = Vector2.ZERO
		elif u.order_mode == Unit.OrderMode.IDLE:
			u.order_move(_expansion_target)

func _pick_expansion_world_pos(from_pos: Vector2) -> Vector2:
	var bmap: BattleMap = world_ref.battle_map
	var ore_c: Vector2i = bmap.find_nearest_ore_cell(Vector2(bmap.W * bmap.TS * 0.5, bmap.H * bmap.TS * 0.5), 40)
	if ore_c == Vector2i(-1, -1):
		ore_c = bmap.find_nearest_ore_cell(from_pos, 60)
	if ore_c == Vector2i(-1, -1):
		return Vector2.ZERO
	var spot := bmap.find_nearest_walkable(ore_c + Vector2i(3, 3), 8)
	return bmap.cell_to_world(spot)

func _find_uncaptured_neutral_site() -> Building:
	var bases: Array = world_ref.get_team_buildings(team)
	if bases.is_empty():
		return null
	var home: Vector2 = bases[0].global_position
	var best: Building = null
	var best_d2: float = 1400.0 * 1400.0
	for b in world_ref.get_team_buildings(GameData.Team.NEUTRAL):
		if b.entity_id in ["oil", "institute", "depot", "hospital"]:
			var d2: float = home.distance_squared_to(b.global_position)
			if d2 < best_d2:
				best_d2 = d2
				best = b
	return best

func _manage_specialists() -> void:
	var target_site: Building = null
	var repair_target: Unit = null
	for friendly in world_ref.get_team_units(team):
		if not friendly.is_air and not friendly.is_infantry and (friendly.parasite_team >= 0 or friendly.get_hp_ratio() < 0.75):
			repair_target = friendly
			if friendly.parasite_team >= 0:
				break
	for u: Unit in world_ref.get_team_units(team):
		if u.can_capture and u.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]:
			if target_site == null:
				target_site = _find_uncaptured_neutral_site()
			if target_site != null:
				u.order_attack(target_site)
		elif u.entity_id == "mechanic" and repair_target != null and u.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]:
			u.order_move(repair_target.global_position)
