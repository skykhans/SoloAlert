class_name SkirmishAI
extends Node
## Autonomous AI Commander handling economy, tech progression, base placement, defense, and attack waves.

const _KEY_SITES := {"con_yard": true, "refinery": true, "war_factory": true, "airfield": true, "power_plant": true, "nuclear_reactor": true}
const _NEUTRAL_CAP := {"oil": true, "depot": true, "hospital": true, "airstrip": true}
const _PROD_CAP := {"con_yard": true, "barracks": true, "war_factory": true, "dock": true, "airfield": true}
const _EXPANSION_DIRS := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP]
const _SUPERWEAPONS := ["weather_controller", "nuclear_silo"]
const _ALLIED_UPGRADES := ["ore_purifier", "shroud_generator"]
const _SOVIET_UPGRADES := ["cloning_center", "sensor"]
const _ALLIED_POWERS := ["chronosphere", "weather_controller"]
const _SOVIET_POWERS := ["iron_curtain", "nuclear_silo"]

static var _obs_stamp_counter: int = 0

var world_ref: Node = null
var team: int = GameData.Team.ENEMY
var faction: String = "soviet"
var difficulty: String = "normal" # "easy", "normal", "brutal"

var style := 0
var _contacts: Array[EntityBase] = []
var _contact_set: Dictionary = {}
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

var _naval: NavalPlanner
var _enemy_grid_mark := PackedByteArray()
var _unit_counts_cache: Dictionary = {}
var _bldg_counts_cache: Dictionary = {}
var _use_unit_cache: bool = false
var _use_bldg_cache: bool = false

func _init() -> void:
	_naval = NavalPlanner.new(self)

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

func get_contact_set() -> Dictionary:
	var n := _contacts.size()
	if n != _contact_set.size() or (n > 0 and (not _contact_set.has(_contacts[0]) or not _contact_set.has(_contacts[n - 1]))):
		_contact_set.clear()
		for e in _contacts:
			_contact_set[e] = true
	return _contact_set

func has_contact(entity: EntityBase) -> bool:
	var n := _contacts.size()
	if n == 0:
		return false
	if n <= 8:
		return _contacts.has(entity)
	return get_contact_set().has(entity)

func _count_u(u_id: String) -> int:
	if _use_unit_cache:
		return int(_unit_counts_cache.get(u_id, 0))
	return world_ref.count_unit_type(team, u_id)

func _count_b(b_id: String) -> int:
	if _use_bldg_cache:
		return int(_bldg_counts_cache.get(b_id, 0))
	return world_ref.count_building_type(team, b_id)

func _has_b(b_id: String) -> bool:
	if _use_bldg_cache:
		return _bldg_counts_cache.has(b_id)
	return world_ref.has_building_type(team, b_id)

func _begin_unit_cache(troops: Array[Unit]) -> void:
	_unit_counts_cache.clear()
	for u in troops:
		_unit_counts_cache[u.entity_id] = int(_unit_counts_cache.get(u.entity_id, 0)) + 1
	_use_unit_cache = true

func _begin_bldg_cache(bases: Array[Building]) -> void:
	_bldg_counts_cache.clear()
	for b in bases:
		_bldg_counts_cache[b.entity_id] = int(_bldg_counts_cache.get(b.entity_id, 0)) + 1
	_use_bldg_cache = true

func _clear_caches() -> void:
	_use_unit_cache = false
	_use_bldg_cache = false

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

	var bases: Array[Building] = world_ref.get_team_buildings(team)
	var troops: Array[Unit] = world_ref.get_team_units(team)
	_begin_bldg_cache(bases)
	_begin_unit_cache(troops)
	_plan_buildings_inner(yard, troops)
	_clear_caches()

func _plan_buildings_inner(yard: Building, troops: Array[Unit]) -> void:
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
	var ref_count: int = _count_b("refinery")
	var bar_count: int = _count_b("barracks")
	var wf_count: int = _count_b("war_factory")
	var radar_id := "airfield" if yard.faction == "allied" else "radar"
	var tech_count: int = _count_b("tech_center")

	if ref_count == 0 and world_ref.can_queue_item(team, "refinery"):
		world_ref.enqueue_item(team, "refinery")
		return
	if bar_count == 0 and world_ref.can_queue_item(team, "barracks"):
		world_ref.enqueue_item(team, "barracks")
		return
	if wf_count == 0 and world_ref.can_queue_item(team, "war_factory"):
		world_ref.enqueue_item(team, "war_factory")
		return
	if not _has_b("service") and world_ref.can_queue_item(team, "service"):
		for u in troops:
			if u.parasite_team >= 0:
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
	if world_ref.can_queue_item(team, "grand_cannon") and not _has_b("grand_cannon"):
		hi_def_id = "grand_cannon"
	var max_low_def: int = (2 if difficulty == "easy" else 3) + [0, -1, 1][style]
	var max_hi_def: int = 1 if difficulty == "easy" else (2 if difficulty == "normal" else 3)
	var enemy_has_air: bool = _enemy_has_air_units()
	var max_aa_def: int = 2 if enemy_has_air else (1 if difficulty != "easy" else 0)
	if enemy_has_air and not _has_b(aa_def_id) and world_ref.can_queue_item(team, aa_def_id):
		world_ref.enqueue_item(team, aa_def_id)
		return

	# Invest after the first defensive position while the mines are productive.
	if _count_b(low_def_id) > 0 and _count_u("harvester") >= 2:
		if difficulty != "easy" and tech_count == 0 and credits >= GameData.BUILDINGS.tech_center.cost and world_ref.can_queue_item(team, "tech_center"):
			world_ref.enqueue_item(team, "tech_center")
			return
		if world_ref.elapsed_time >= _dock_retry and not _has_b("dock"):
			if _find_build_spot("dock").x >= 0:
				world_ref.enqueue_item(team, "dock")
				return
			_dock_retry = world_ref.elapsed_time + 30.0
		if difficulty != "easy" and not _has_b("airfield") and world_ref.can_queue_item(team, "airfield"):
			world_ref.enqueue_item(team, "airfield")
			return
	if _count_b(low_def_id) < max_low_def and world_ref.can_queue_item(team, low_def_id):
		world_ref.enqueue_item(team, low_def_id)
		return
	if _count_b(aa_def_id) < max_aa_def and world_ref.can_queue_item(team, aa_def_id):
		world_ref.enqueue_item(team, aa_def_id)
		return
	if tech_count == 0 and difficulty != "easy" and (credits >= 900 or not _crossing.is_empty()) and world_ref.can_queue_item(team, "tech_center"):
		world_ref.enqueue_item(team, "tech_center")
		return
	if tech_count > 0 and credits >= 1600:
		var upgrades := _ALLIED_UPGRADES if yard.faction == "allied" else _SOVIET_UPGRADES
		for id in upgrades:
			if not _has_b(id) and world_ref.can_queue_item(team, id):
				world_ref.enqueue_item(team, id)
				return
	if _count_b(hi_def_id) < max_hi_def and credits >= 700 and world_ref.can_queue_item(team, hi_def_id):
		world_ref.enqueue_item(team, hi_def_id)
		return

	# Priority 4: Strategic support and additional production
	if difficulty != "easy":
		for origin in [yard.faction, "soviet" if yard.faction == "allied" else "allied"]:
			var powers := _ALLIED_POWERS if origin == "allied" else _SOVIET_POWERS
			for id in powers:
				if GameData.BUILDINGS[id].has("support"):
					if credits < 1300: continue
				elif credits < 1500 and _crossing.is_empty(): continue
				if not _has_b(id) and world_ref.can_queue_item(team, id):
					world_ref.enqueue_item(team, id)
					return
		if wf_count < 2 and credits >= 1600 and world_ref.can_queue_item(team, "war_factory"):
			world_ref.enqueue_item(team, "war_factory")
			return

func _plan_units() -> void:
	var credits: int = world_ref.get_credits(team)
	if credits < 120: return
	var troops: Array[Unit] = world_ref.get_team_units(team)
	var bases: Array[Building] = world_ref.get_team_buildings(team)
	_begin_unit_cache(troops)
	_begin_bldg_cache(bases)
	_plan_units_inner(credits, troops)
	_clear_caches()

func _plan_units_inner(credits: int, troops: Array[Unit]) -> void:
	var needs_lift: bool = not _crossing.is_empty() and not _crossing.get("blocked", false) and _count_u("ferry") == 0 and world_ref.can_queue_item(team, "ferry")
	if needs_lift and _count_u("harvester") > 0:
		if world_ref.get_item_queue_count(team, "ferry") == 0: world_ref.enqueue_item(team, "ferry")
		if credits < GameData.UNITS.ferry.cost: return

	# Ensure Harvesters if refinery exists
	var ref_count: int = _count_b("refinery")
	var harv_count: int = _count_u("harvester") + world_ref.get_item_queue_count(team, "harvester")
	var desired_harv: int = mini(3, ref_count + (1 if difficulty == "brutal" else 0))

	if needs_lift and credits < 1000 and harv_count >= desired_harv: return
	if credits < 500 and harv_count >= desired_harv and (world_ref.get_queue_size(team, "building") > 0 or world_ref.get_item_queue_count(team, "mcv") > 0): return
	if world_ref.get_queue_size(team, "vehicle") < 2:
		if harv_count < desired_harv and world_ref.can_queue_item(team, "harvester"):
			world_ref.enqueue_item(team, "harvester")
		elif world_ref.can_queue_item(team, "mcv") and _should_build_expansion_mcv():
			world_ref.enqueue_item(team, "mcv")
		else:
			var veh_choice := _pick_vehicle(troops)
			if veh_choice != "" and world_ref.can_queue_item(team, veh_choice):
				world_ref.enqueue_item(team, veh_choice)

	if _has_b("barracks") and world_ref.get_queue_size(team, "infantry") < 2:
		if difficulty != "easy" and credits >= 550 and _count_u("engineer") == 0 and world_ref.get_item_queue_count(team, "engineer") == 0 and (_broken_bridge() >= 0 or _capture_target() != null) and world_ref.can_queue_item(team, "engineer"):
			world_ref.enqueue_item(team, "engineer")
		elif difficulty != "easy" and _needs_unit("guard_dog"):
			world_ref.enqueue_item(team, "guard_dog")
		elif difficulty != "easy" and credits >= GameData.UNITS.spy.cost and _needs_unit("spy") and _spy_target(world_ref.find_primary_building(team, "barracks").position) != null:
			world_ref.enqueue_item(team, "spy")
		else:
			var inf_choice := _pick_infantry(troops)
			if inf_choice != "" and world_ref.can_queue_item(team, inf_choice):
				world_ref.enqueue_item(team, inf_choice)

func _needs_unit(id: String) -> bool:
	return world_ref.can_queue_item(team, id) and _count_u(id) == 0 and world_ref.get_item_queue_count(team, id) == 0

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

func _counter_unit(ids: Array, threats: int, air_target: Unit = null, troops: Array[Unit] = []) -> String:
	if threats == 0: return ""
	var fielded := 0
	var choice := ""
	if air_target == null and _use_unit_cache:
		for id in ids:
			fielded += int(_unit_counts_cache.get(id, 0))
	else:
		var list: Array[Unit] = troops if not troops.is_empty() else world_ref.get_team_units(team)
		for u in list:
			if u.entity_id in ids and (air_target == null or u.can_target(air_target)): fielded += 1
	for id in ids:
		fielded += world_ref.get_item_queue_count(team, id)
		if choice.is_empty() and world_ref.can_queue_item(team, id): choice = id
	return choice if fielded * 2 < threats else ""

func _pick_infantry(troops: Array[Unit] = []) -> String:
	var producer: Building = world_ref.find_primary_building(team, "barracks")
	var air_count := 0
	var first_air: Unit
	var infantry := 0
	for e in _contacts:
		if not e is Unit: continue
		if e.is_air:
			air_count += 1
			if first_air == null: first_air = e
		elif e.is_infantry:
			infantry += 1
	if producer.faction == "soviet" and air_count > 0:
		if not _counter_unit(["flak_trooper", "flak_track"], air_count, first_air, troops).is_empty():
			if world_ref.can_queue_item(team, "flak_trooper"): return "flak_trooper"
	var specialist := _counter_unit(["sniper", "desolator"], infantry, null, troops)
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
		if world_ref.can_queue_item(team, "tanya") and _count_u("tanya") == 0 and r < 0.48:
			return "tanya"
		return "gi"
	else:
		if difficulty != "easy" and _needs_unit("psion"): return "psion"
		if difficulty != "easy" and _needs_unit("demolition"): return "demolition"
		if world_ref.can_queue_item(team, "tesla_trooper") and r < 0.28:
			return "tesla_trooper"
		return "flak_trooper" if r < 0.46 else "conscript"

func _pick_vehicle(troops: Array[Unit] = []) -> String:
	var aircraft := 0
	var air_target: Unit
	var armor := 0
	var enemy_naval := false
	for enemy in _contacts:
		if enemy.entity_id == "dock":
			enemy_naval = true
		if not enemy is Unit: continue
		if enemy._is_naval:
			enemy_naval = true
		if enemy.is_air:
			aircraft += 1
			air_target = enemy
		elif not enemy.is_infantry and not enemy._is_naval and not enemy.can_harvest and enemy.def_data.has("weapon"): armor += 1
	var counter := _counter_unit(["ifv", "flak_track"], aircraft, air_target, troops)
	if not counter.is_empty(): return counter
	if not _crossing.is_empty() and not _crossing.get("blocked", false) and _count_u("ferry") > 0:
		var list: Array[Unit] = troops if not troops.is_empty() else world_ref.get_team_units(team)
		var has_rider := false
		for u in list:
			if _naval.can_embark(u, "ferry", _crossing.pickup) or u.order_mode == Unit.OrderMode.BOARD or (u.entity_id == "ferry" and not u.passengers.is_empty()):
				has_rider = true
				break
		if not has_rider:
			for id in ["prism_tank", "v3_launcher", "grizzly_tank", "rhino_tank"]:
				if world_ref.can_queue_item(team, id): return id
	counter = _counter_unit(["tank_destroyer", "tesla_tank", "terror_drone"], armor, null, troops)
	if not counter.is_empty(): return counter
	var r: float = randf()
	for id in ["tank_destroyer", "demo_truck"]:
		if _needs_unit(id): return id
	if difficulty != "easy":
		if aircraft > 0 and _needs_unit("aa_cruiser"): return "aa_cruiser"
		if not _crossing.is_empty() and not _crossing.get("blocked", false) and _needs_unit("transport_heli"):
			var list: Array[Unit] = troops if not troops.is_empty() else world_ref.get_team_units(team)
			var riders := 0
			for u: Unit in list:
				if _naval.can_embark(u, "transport_heli", _crossing.pickup): riders += 1
				if riders >= 2: return "transport_heli"
		if enemy_naval:
			for id in ["submarine", "dolphin", "squid"]:
				if _needs_unit(id): return id
		if _has_b("dock") and _count_u("cutter") > 0:
			for ship in ["carrier", "missile_ship"]:
				if _needs_unit(ship) and world_ref.get_credits(team) >= GameData.UNITS[ship].cost: return ship
		if not _crossing.is_empty() and world_ref.can_queue_item(team, "kirov") and _count_u("kirov") < 2:
			return "kirov"
		for id in ["wing", "cutter"]:
			if not world_ref.can_queue_item(team, id): continue
			var count: int = _count_u(id) + world_ref.get_item_queue_count(team, id)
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
		if world_ref.can_queue_item(team, "terror_drone") and _count_u("terror_drone") < 3 and r < 0.22:
			return "terror_drone"
		if difficulty != "easy" and world_ref.can_queue_item(team, "kirov") and _count_u("kirov") < 2 and r < 0.34:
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
	_contact_set.clear()

func _observe() -> void:
	_contacts.clear()
	_contact_set.clear()
	var my_side: int = world_ref.team_side(team)
	var zones: Array = world_ref.shroud_zones(team)
	var has_zones: bool = not zones.is_empty()
	var unrestricted: bool = not world_ref.fog_of_war.fog_enabled
	var observers := PackedVector3Array()
	var ts_f: float = float(GameData.TILE_SIZE)

	# Pass 1: buildings (determines allied spy_satellite unrestricted vision first)
	var enemy_bldgs: Array[Building] = []
	for b: Building in world_ref.buildings:
		if b._side == my_side:
			if b.entity_id == "spy_satellite" and world_ref.has_sufficient_power(b.team):
				unrestricted = true
			var r: float = float(b.sight_range) * ts_f
			observers.append(Vector3(b.position.x, b.position.y, r * r))
		elif b.team != GameData.Team.NEUTRAL:
			enemy_bldgs.append(b)

	# Pass 2: units (collect allied observers and mark spatial grid buckets containing unseen enemies)
	var need_grid_scan: bool = not unrestricted or has_zones
	var spatial: SpatialIndex = world_ref.spatial
	var unseen_units: int = 0
	var oob_enemies: Array[Unit] = []
	if need_grid_scan:
		var grid_total := SpatialIndex.GRID_W * SpatialIndex.GRID_H
		if _enemy_grid_mark.size() != grid_total:
			_enemy_grid_mark.resize(grid_total)
		_enemy_grid_mark.fill(0)

	_obs_stamp_counter += 1
	var stamp: int = _obs_stamp_counter

	for u: Unit in world_ref.units:
		if u._side == my_side:
			if need_grid_scan:
				var r: float = float(u.sight_range) * ts_f
				observers.append(Vector3(u.position.x, u.position.y, r * r))
		elif u.team != GameData.Team.NEUTRAL:
			if unrestricted and (not has_zones or not world_ref._inside_shroud(u.position, zones)):
				if not u.hidden_from(team):
					_contacts.append(u)
					_contact_set[u] = true
				u._obs_stamp = stamp
			elif need_grid_scan:
				var bk: Vector2i = u.bucket
				if bk.x >= 0 and bk.x < SpatialIndex.GRID_W and bk.y >= 0 and bk.y < SpatialIndex.GRID_H:
					_enemy_grid_mark[bk.y * SpatialIndex.GRID_W + bk.x] = 1
					unseen_units += 1
				else:
					oob_enemies.append(u)

	# Pass 3: enemy buildings
	for b: Building in enemy_bldgs:
		var bpos: Vector2 = b.position
		if unrestricted and (not has_zones or not world_ref._inside_shroud(bpos, zones)):
			_contacts.append(b)
			_contact_set[b] = true
			continue
		var bx: float = bpos.x
		var by: float = bpos.y
		for o in observers:
			var dx: float = bx - o.x
			var dy: float = by - o.y
			if dx * dx + dy * dy <= o.z:
				_contacts.append(b)
				_contact_set[b] = true
				break

	# Pass 4: spatial grid scan for unseen enemy units (clears buckets as soon as all enemies inside are resolved)
	if unseen_units > 0:
		var grid: Array = spatial.grid
		for o in observers:
			if unseen_units <= 0:
				break
			var ox: float = o.x
			var oy: float = o.y
			var r2: float = o.z
			var r: float = sqrt(r2)
			var x0: int = maxi(0, floori((ox - r) * SpatialIndex.INV_BUCKET))
			var y0: int = maxi(0, floori((oy - r) * SpatialIndex.INV_BUCKET))
			var x1: int = mini(SpatialIndex.GRID_W - 1, floori((ox + r) * SpatialIndex.INV_BUCKET))
			var y1: int = mini(SpatialIndex.GRID_H - 1, floori((oy + r) * SpatialIndex.INV_BUCKET))
			for gy in range(y0, y1 + 1):
				var row := gy * SpatialIndex.GRID_W
				for gx in range(x0, x1 + 1):
					var gi := row + gx
					if _enemy_grid_mark[gi] == 0:
						continue
					var arr = grid[gi]
					if arr == null:
						_enemy_grid_mark[gi] = 0
						continue
					var remain := 0
					for u: Unit in arr:
						if u._obs_stamp == stamp or u._side == my_side or u.team == GameData.Team.NEUTRAL:
							continue
						var dx: float = u.position.x - ox
						var dy: float = u.position.y - oy
						if dx * dx + dy * dy <= r2:
							u._obs_stamp = stamp
							unseen_units -= 1
							if not u.hidden_from(team):
								_contacts.append(u)
								_contact_set[u] = true
						else:
							remain += 1
					if remain == 0:
						_enemy_grid_mark[gi] = 0

	if not oob_enemies.is_empty():
		for u: Unit in oob_enemies:
			var ux: float = u.position.x
			var uy: float = u.position.y
			for o in observers:
				var dx: float = ux - o.x
				var dy: float = uy - o.y
				if dx * dx + dy * dy <= o.z:
					if not u.hidden_from(team):
						_contacts.append(u)
						_contact_set[u] = true
					break

	# Remove stale sightings only when the location becomes visible again.
	if unrestricted:
		_known_bases.clear()
	elif not _known_bases.is_empty():
		for pos: Vector2 in _known_bases.keys():
			if has_zones and world_ref._inside_shroud(pos, zones):
				_known_bases.erase(pos)
				continue
			var px: float = pos.x
			var py: float = pos.y
			for o in observers:
				var dx: float = px - o.x
				var dy: float = py - o.y
				if dx * dx + dy * dy <= o.z:
					_known_bases.erase(pos)
					break
	for entity in _contacts:
		if entity is Building and entity.def_data.tab != "neutral" and entity.entity_id != "wall":
			_known_bases[entity.position] = entity.cost
	if has_zones and world_ref._inside_shroud(_last_seen, zones) and not _known_bases.has(_last_seen):
		_memory_time = 0.0

func _try_fire_superweapon() -> void:
	var previous := Vector2.INF
	var urgent := {}
	for site in _contacts:
		if site is Building and GameData.POWER_COOLDOWNS.has(site.entity_id) and world_ref.power_ready(site.team, site.entity_id):
			urgent[site.position] = true
	for id in _SUPERWEAPONS:
		if not world_ref.power_ready(team, id): continue
		var best := Vector2.INF
		var value := -1
		var disrupt := false
		for pos: Vector2 in _known_bases:
			if pos.distance_squared_to(previous) < 9216.0: continue
			var score: int = _known_bases[pos]
			for other: Vector2 in _known_bases:
				if other != pos and pos.distance_squared_to(other) < 9216.0: score += _known_bases[other]
			var ready := urgent.has(pos)
			if (ready and not disrupt) or (ready == disrupt and score > value):
				best = pos
				value = score
				disrupt = ready
		if best != Vector2.INF and world_ref.fire_power(team, id, best):
			_known_bases.erase(best)
			previous = best

func _can_reach(u: Unit, destination: Vector2) -> bool:
	if u._is_air_def: return true
	var map: BattleMap = world_ref.battle_map
	if map.is_walkable_tile(map.world_to_cell(destination)): return u.can_travel_to(destination)
	return map.approach_point(u.position, destination, 2.0 * GameData.TILE_SIZE) != Vector2.INF

func _reserved_vehicles(troops: Array[Unit]) -> Dictionary:
	var reserved := {}
	for u in troops:
		if (u.order_mode == Unit.OrderMode.BOARD or u.order_mode == Unit.OrderMode.SERVICE) and is_instance_valid(u.target_entity) and u.target_entity is Unit:
			reserved[u.target_entity] = true
	return reserved

func _objective_value(target: EntityBase) -> float:
	if GameData.POWER_COOLDOWNS.has(target.entity_id) and world_ref.power_ready(target.team, target.entity_id): return 3000.0
	match target.entity_id:
		"refinery", "harvester": return 2500.0 if style == 1 else 1400.0
		"nuclear_reactor", "power_plant": return 1500.0
		"con_yard", "war_factory", "airfield": return 1300.0
	return 1000.0 if target.is_building() else 100.0

func _coordinate_army() -> void:
	var bases: Array[Building] = world_ref.get_team_buildings(team)
	if bases.is_empty(): return
	var home: Vector2 = bases[0].position
	var threat := Vector2.ZERO
	var protected_site := home
	var threat_distance := 520.0 * 520.0
	var attacker: Unit
	var raiders := 0
	var sites: Array[Building] = []
	for b: Building in bases:
		if _KEY_SITES.has(b.entity_id):
			sites.append(b)
		if b.entity_id == "sensor" and threat == Vector2.ZERO:
			var alerts: Dictionary = world_ref.incoming_orders(b)
			if not alerts.is_empty():
				threat = world_ref.battle_map.cell_to_world(alerts.keys()[0])
				protected_site = b.position
	if sites.is_empty(): sites.append(bases[0])
	var ally_attacker: Unit
	var my_side: int = world_ref.team_side(team)
	var allied_yards: Array[Building] = []
	for b: Building in world_ref.buildings:
		if b.team != team and b.entity_id == "con_yard" and b._side == my_side:
			allied_yards.append(b)
	var primary: EntityBase
	var best := -INF
	var secondary: EntityBase
	var secondary_value := -INF
	var site_threat_r2 := 520.0 * 520.0
	var ally_threat_r2 := 380.0 * 380.0
	for target in _contacts:
		if target.entity_id == "wall": continue
		var tpos: Vector2 = target.position
		var distance := home.distance_to(tpos)
		if target is Unit and (not target.get_active_weapon().is_empty() or target.can_capture or target.entity_id == "spy"):
			var near_any_site := false
			for site: Building in sites:
				var d := site.position.distance_squared_to(tpos)
				if d < site_threat_r2:
					near_any_site = true
				if d >= threat_distance: continue
				threat_distance = d
				threat = tpos
				protected_site = site.position
				attacker = target
			if near_any_site:
				raiders += 1
			for yard in allied_yards:
				if yard.position.distance_squared_to(tpos) < ally_threat_r2:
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
		objective = primary.position
		_last_seen = objective
		_memory_time = 45.0
	elif _memory_time > 0.0: objective = _last_seen
	var available: Array[Unit] = []
	var advance: Unit
	var aircraft: Array[Unit] = []
	var troops: Array[Unit] = world_ref.get_team_units(team)
	var reserved := _reserved_vehicles(troops)
	_naval.coordinate_fleet(troops)
	var harv_count := 0
	for u in troops:
		if u.can_harvest:
			harv_count += 1
			continue
		if u._is_naval or reserved.has(u) or u.entity_id == "guard_dog" or u.entity_id == "transport_heli" or u.controller != null or u.controlled_unit != null: continue
		if u._is_wing:
			if u.ready_for_orders() and u.orders.is_empty() and u.order_mode == Unit.OrderMode.IDLE: aircraft.append(u)
			continue
		var om := u.order_mode
		if om == Unit.OrderMode.BOARD or om == Unit.OrderMode.CHARGE or om == Unit.OrderMode.SERVICE or om == Unit.OrderMode.SEEK_SERVICE: continue
		if u.parasite_team >= 0 or u.chrono_lock > 0.0 or not u.demolition.is_empty() or u.get_active_weapon().is_empty(): continue
		if u.get_hp_ratio() < 0.28:
			if om != Unit.OrderMode.MOVE and u.position.distance_squared_to(home) > 44100.0:
				var retreat: Vector2 = world_ref.battle_map.approach_point(u.position, home, 3.0 * GameData.TILE_SIZE)
				if retreat != Vector2.INF: u.order_move(retreat)
			continue
		if u._is_desolator:
			var close_enemies := 0
			var splash: float = float(u.def_data.weapon.splash)
			var splash2 := splash * splash
			for contact in _contacts:
				if contact is Unit and contact.is_alive and not contact.is_air and not contact._is_naval and u.position.distance_squared_to(contact.position) <= splash2:
					close_enemies += 1
			var hold := close_enemies >= 2
			if u.deployed != hold: u.trigger_deploy()
			if hold: continue
		if attacker != null and (om == Unit.OrderMode.ATTACK_MOVE or om == Unit.OrderMode.PATROL) and u.position.distance_squared_to(protected_site) <= site_threat_r2:
			if u.can_target(attacker) and _can_reach(u, threat):
				if u.target_pos != threat: u.order_attack_move(threat)
				continue
		if om == Unit.OrderMode.IDLE or om == Unit.OrderMode.GUARD: available.append(u)
		elif om == Unit.OrderMode.ATTACK_MOVE: advance = u
	if objective == Vector2.ZERO and threat == Vector2.ZERO:
		var nearest := INF
		for pos: Vector2 in _known_bases:
			var distance := home.distance_squared_to(pos)
			if distance >= nearest: continue
			var reachable := not aircraft.is_empty()
			if not reachable:
				for u in available:
					if _can_reach(u, pos):
						reachable = true
						break
			if not reachable: continue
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
		var remaining_avail: Array[Unit] = []
		for u in available:
			if reinforcements > 0 and u.can_target(ally_attacker) and _can_reach(u, ally_attacker.position):
				u.order_attack_move(ally_attacker.position)
				reinforcements -= 1
			else:
				remaining_avail.append(u)
		available = remaining_avail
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
	if world_ref.elapsed_time > 120.0 and harv_count == 0: needed = 1
	if available.size() < needed: return
	if primary != null:
		var filtered: Array[Unit] = []
		for u in available:
			if u.can_target(primary) or (secondary != null and u.can_target(secondary)):
				filtered.append(u)
		available = filtered
		if available.size() < needed: return
	var main_force: Array[Unit] = []
	var flank := 0
	if difficulty != "easy" and secondary_value >= 1000.0 and secondary.position.distance_squared_to(objective) > 9216.0 and available.size() >= _wave_threshold:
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

# Naval & Amphibious Delegation (preserved method names for tests)
func _plan_crossing(dock: Building) -> void:
	_naval.plan_crossing(dock)

func _redirect_ferry(ferry: Unit, update_route := false, reserved: Array[Vector2i] = []) -> bool:
	return _naval.redirect_ferry(ferry, update_route, reserved)

func _pause_crossing(fleet: Array[Unit], troops: Array[Unit]) -> void:
	_naval.pause_crossing(fleet, troops)

func _resume_crossing(fleet: Array[Unit], loaded: int) -> void:
	_naval.resume_crossing(fleet, loaded)

func _manage_ferry() -> void:
	_naval.manage_ferry()

func _needs_home_guard() -> bool:
	return _naval.needs_home_guard()

func _can_embark(u: Unit, transport: String, pickup: Vector2) -> bool:
	return _naval.can_embark(u, transport, pickup)

func _airlift_zone(shore: Vector2, goal: Vector2, reserved: Array[Vector2i]) -> Vector2:
	return _naval.airlift_zone(shore, goal, reserved)

func _manage_airlift() -> void:
	_naval.manage_airlift()

func _fly_to(heli: Unit, destination: Vector2) -> bool:
	return _naval.fly_to(heli, destination)

func _sail_to(ferry: Unit, destination: Vector2) -> bool:
	return _naval.sail_to(ferry, destination)

func _land_passengers(ferry: Unit, reserved: Array[Vector2i]) -> bool:
	return _naval.land_passengers(ferry, reserved)

func _free_beach(center: Vector2i, reserved: Array[Vector2i]) -> Vector2i:
	return _naval.free_beach(center, reserved)

func _coordinate_fleet(troops: Array[Unit]) -> void:
	_naval.coordinate_fleet(troops)

func _escort_station(ship: Unit, leader: Unit, sonar: bool) -> Vector2:
	return _naval.escort_station(ship, leader, sonar)

func _screen_ship(ship: Unit, station: Vector2, sonar: bool) -> void:
	_naval.screen_ship(ship, station, sonar)

func _patrol_coast(ship: Unit, covering_landing: bool) -> void:
	_naval.patrol_coast(ship, covering_landing)

func _unserved_yard() -> Building:
	if _count_b("con_yard") < 2: return null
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
	var near_r := float((GameData.BUILD_RADIUS_TILES + 6) * map.TS)
	var near_r2 := near_r * near_r
	for b in world_ref.buildings:
		if b.position.distance_squared_to(anchor.position) < near_r2:
			occupied.append(Rect2i(b.grid_origin, b.grid_size).grow(1))
	var target := _last_seen if _memory_time > 0 else map.get_world_size() * 0.5
	var bias := anchor.position.direction_to(target)
	var ore := map.find_nearest_ore_cell(anchor.position, 25) if b_id == "refinery" else Vector2i(-1, -1)
	var best_cell := Vector2i(-1, -1)
	var best_score: float = INF
	var def_size: Vector2i = definition.size
	for r in range(2, GameData.BUILD_RADIUS_TILES):
		if r >= best_score + (5.5 if is_def else 0.0): break
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r: continue
				var c := center + Vector2i(dx, dy)
				var v := Vector2(dx, dy)
				var score := v.length()
				if is_def: score -= v.normalized().dot(bias) * 5.5
				if ore.x >= 0: score += Vector2(c - ore).length() * 0.4
				if score >= best_score: continue
				var area := Rect2i(c, def_size)
				var overlaps := false
				for region in occupied:
					if region.intersects(area):
						overlaps = true
						break
				if overlaps: continue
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
	if difficulty == "easy" or not _has_b("con_yard"):
		return false
	if _count_b("con_yard") >= 2 or _count_u("mcv") > 0:
		return false
	if world_ref.get_item_queue_count(team, "mcv") > 0:
		return false
	var funded: bool = world_ref.get_credits(team) >= 2300
	var mining: bool = _count_u("harvester") >= 2
	if not (funded or mining) or (world_ref.elapsed_time <= 160.0 and _find_nearest_local_ore_dist() <= 22.0): return false
	var factory: Building = world_ref.find_primary_building(team, "war_factory")
	if factory == null: return false
	var exit: Vector2 = world_ref.ground_exit(factory, GameData.UNITS.mcv.radius)
	return exit != Vector2.INF and _pick_expansion_world_pos(exit) != Vector2.ZERO

func _find_nearest_local_ore_dist() -> float:
	var hq: Building = world_ref.find_first_building(team, "con_yard")
	if hq == null:
		return 0.0
	var ore_c: Vector2i = world_ref.battle_map.find_nearest_ore_cell(hq.position, 40)
	if ore_c == Vector2i(-1, -1):
		return 99.0
	return Vector2(world_ref.battle_map.world_to_cell(hq.position) - ore_c).length()

func _manage_expansion_mcv() -> void:
	for u: Unit in world_ref.get_team_units(team):
		if u.entity_id != "mcv" or u.order_mode == Unit.OrderMode.SEEK_SERVICE:
			continue
		if _expansion_target != Vector2.ZERO and u.position.distance_squared_to(_expansion_target) < 196.0:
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
	var min_hq_d2 := float(18 * map.TS) * float(18 * map.TS)
	for field in fields:
		var center := map.cell_to_world(field)
		if hq.position.distance_squared_to(center) < min_hq_d2: continue
		var ore := map.find_nearest_ore_cell(center, 5)
		if ore.x < 0: continue
		for r in range(4, 9):
			for direction in _EXPANSION_DIRS:
				var cell: Vector2i = field + direction * r
				if not world_ref.can_deploy_at(cell) or not map.can_walk_between(cell, ore): continue
				if map.can_walk_between(map.world_to_cell(from_pos), cell): return map.cell_to_world(cell)
	return Vector2.ZERO

func _capture_target(reserved: Dictionary = {}, engineer: Unit = null) -> Building:
	var bases: Array = world_ref.get_team_buildings(team)
	if bases.is_empty():
		return null
	var home: Vector2 = bases[0].position
	var best: Building = null
	var best_d2: float = 1400.0 * 1400.0
	for b in world_ref.get_team_buildings(GameData.Team.NEUTRAL):
		if not reserved.has(b) and _NEUTRAL_CAP.has(b.entity_id):
			var d2: float = home.distance_squared_to(b.position)
			if d2 > 1400.0 * 1400.0: continue
			if not world_ref.battle_map.same_land(world_ref.battle_map.world_to_cell(home), b.grid_origin): continue
			if b.entity_id == "oil": d2 *= 0.65
			if d2 < best_d2:
				if engineer != null and world_ref.battle_map.approach_point(engineer.position, b.position, b.radius + 26.0) == Vector2.INF: continue
				best_d2 = d2
				best = b
	var origin := engineer.position if engineer != null else home
	for site in _contacts:
		if not site is Building or not site.is_alive or reserved.has(site) or world_ref.allied(team, site.team): continue
		if GameData.POWER_COOLDOWNS.has(site.entity_id):
			if _has_b(site.entity_id): continue
		elif site.entity_id == "tech_center" or site.entity_id == "radar":
			if world_ref.has_tech_requirements(team, [site.entity_id]): continue
		elif _PROD_CAP.has(site.entity_id):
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

func _assign_service(troops: Array[Unit], facilities: Array[Building], reserved: Dictionary) -> bool:
	var helpers: Array[Unit] = []
	var patients: Array[Unit] = []
	for u in troops:
		var om := u.order_mode
		if om == Unit.OrderMode.BOARD or om == Unit.OrderMode.CHARGE or om == Unit.OrderMode.CAPTURE_OR_REPAIR or om == Unit.OrderMode.REPAIR_BRIDGE or om == Unit.OrderMode.SERVICE or om == Unit.OrderMode.SEEK_SERVICE: continue
		if reserved.has(u) or u.entity_id == "ferry": continue
		if u.is_repair_vehicle() and (om == Unit.OrderMode.IDLE or om == Unit.OrderMode.GUARD) and u.parasite_team < 0:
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

func _specialist_target(u: Unit, assigned: Dictionary) -> EntityBase:
	var best: EntityBase
	var score := -1.0
	for enemy in _contacts:
		if assigned.has(enemy) or not u.can_target(enemy): continue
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
		if b._is_facility: facilities.append(b)
		if b.entity_id == "tesla_coil" and not b.is_powered(): offline.append(b)
		if b.entity_id == "outpost":
			if b.get_hp_ratio() >= 0.3: shelters.append(b)
			elif not b.passengers.is_empty(): b.activate()
	var troops: Array[Unit] = world_ref.get_team_units(team)
	var reserved := _reserved_vehicles(troops)
	var incoming_engineer := false
	var assigned := {}
	for friendly in troops:
		if (friendly.entity_id == "psion" or friendly.entity_id == "demolition") and is_instance_valid(friendly.target_entity):
			assigned[friendly.target_entity] = true
		if friendly.order_mode == Unit.OrderMode.CHARGE: offline.erase(friendly.target_entity)
		if friendly.order_mode == Unit.OrderMode.REPAIR_BRIDGE: bridges.append(friendly.target_bridge_id)
		if friendly.order_mode == Unit.OrderMode.BOARD and is_instance_valid(friendly.target_entity):
			if friendly.can_capture and friendly.target_entity.entity_id == "ifv": incoming_engineer = true
			if friendly.target_entity.entity_id == "outpost": occupied[friendly.target_entity] = occupied.get(friendly.target_entity, 0) + 1
		if friendly.can_capture and friendly.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and is_instance_valid(friendly.target_entity):
			if friendly.target_entity in armed: armed.erase(friendly.target_entity)
			elif world_ref.allied(friendly.target_entity.team, team): friendly.order_stop()
			else: reserved[friendly.target_entity] = true
	var need_helper := _assign_service(troops, facilities, reserved) and not incoming_engineer
	var available := {}
	for u in troops:
		if u._is_para_type and u.order_mode != Unit.OrderMode.BOARD:
			available[u.entity_id] = available.get(u.entity_id, 0) + 1
	for u in troops:
		if u.is_parachuting() or u.controller != null or u.controlled_unit != null or (u.order_mode != Unit.OrderMode.IDLE and u.order_mode != Unit.OrderMode.GUARD): continue
		if u.entity_id == "psion" or u.entity_id == "demolition":
			var target := _specialist_target(u, assigned)
			if target != null:
				assigned[target] = true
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
					if car.entity_id != "ifv" or not car.passengers.is_empty() or reserved.has(car): continue
					if (car.order_mode != Unit.OrderMode.IDLE and car.order_mode != Unit.OrderMode.GUARD) or world_ref.battle_map.find_path(u.position, car.position).is_empty(): continue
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
				reserved[target_site] = true
				u.order_attack(target_site)
