extends RefCounted
## AI economy recovery, building tech progression, unit composition, placement scoring, and MCV expansion.

const Style := SkirmishAI.Style
const _EXPANSION_DIRS := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.UP]
const DEFENSES := {
	"allied": ["pillbox", "patriot", "prism_tower"],
	"soviet": ["sentry_gun", "flak_cannon", "tesla_coil"],
	"china": ["guard_post", "guard_post", "missile_battery"],
}
const UPGRADES := {
	"allied": ["ore_purifier", "spy_satellite", "shroud_generator"],
	"soviet": ["cloning_center", "sensor"],
	"china": ["air_base", "spy_satellite"],
}
const _SELL_FALLBACK := {"tech_center": true, "service": true, "shroud_generator": true, "sensor": true, "ore_purifier": true, "cloning_center": true, "spy_satellite": true, "radar": true, "airfield": true, "air_base": true, "joint_command": true}
const _ALLIED_POWERS := ["chronosphere", "weather_controller"]
const _SOVIET_POWERS := ["iron_curtain", "nuclear_silo"]

var ai: SkirmishAI

func _init(owner_ai: SkirmishAI) -> void:
	ai = owner_ai

func _can_grow() -> bool:
	return ai.difficulty != "easy" and ai.strategy != SkirmishAI.Strategy.ENTRENCH

func restore_mining() -> bool:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var refinery: bool = w.has_building_type(t, "refinery")
	if refinery and w.count_unit_type(t, "harvester") > 0: return false
	var building: Dictionary = w.get_active_queue_entry(t, "building")
	var item := "refinery"
	if building.get("id") != "refinery" and w.can_queue_item(t, "harvester"):
		item = "harvester"
	elif not w.can_queue_item(t, item):
		return false
	var remaining: int = GameData.UNITS.harvester.cost if item == "harvester" else GameData.BUILDINGS.refinery.cost
	var producing := false
	var funds: int = w.get_credits(t)
	var cancel := []
	for lane in w.team_state[t].queues:
		var head: Dictionary = w.get_active_queue_entry(t, lane)
		if head.is_empty(): continue
		if head.id == item and not producing:
			producing = true
			remaining -= head.paid
			continue
		cancel.append(lane)
		funds += head.paid
	var sales: Array[Building] = []
	if funds < remaining and not w.has_building_type(t, "oil"):
		var excess: int = w.count_building_type(t, "refinery") - 1
		for b: Building in w.get_team_buildings(t):
			if not b.passengers.is_empty(): continue
			if b.entity_id == "refinery" and excess > 0:
				excess -= 1
			elif not _SELL_FALLBACK.has(b.entity_id) and b.def_data.tab != "defense":
				continue
			sales.append(b)
			funds += w.sale_value(b)
			if funds >= remaining: break
		if funds < remaining: return false
	for lane in cancel: w.cancel_queue(t, lane)
	for b in sales: w.sell_building(b)
	for b: Building in w.get_team_buildings(t): b.is_repairing = false
	if not producing: w.enqueue_item(t, item)
	return true

func plan_buildings() -> void:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var yard: Building = w.find_primary_building(t, "con_yard")
	if yard == null:
		return
	var credits: int = w.get_credits(t)
	if w.get_queue_size(t, "building") > 0 or w.get_ready_building(t) != "":
		if credits >= 1600 and w.get_queue_size(t, "defense") == 0 and w.get_ready_building(t, "defense").is_empty():
			var turret: String = DEFENSES[yard.faction][0]
			if not w.has_building_type(t, turret): w.enqueue_item(t, turret)
		return
	if _plan_power(credits): return
	if _plan_core_tech(yard, credits): return
	if _expand_industry(): return
	if w.get_queue_size(t, "defense") > 0 or not w.get_ready_building(t, "defense").is_empty(): return
	if _specialize(yard, credits): return
	if _plan_defenses_and_tech(yard, credits): return
	_plan_late_buildings(yard, credits)

func _specialize(yard: Building, credits: int) -> bool:
	var w: BattleWorld = ai.world_ref
	var t := ai.team
	var counts := {}
	if ai.strategy == SkirmishAI.Strategy.ENTRENCH:
		counts[DEFENSES[yard.faction][0]] = 3
	if ai.failed_waves >= 2 and w.elapsed_time >= ai._dock_retry and w.battle_map.has_water():
		counts.dock = 1
	var aircraft := ai.remembered_count("air", 0)
	if aircraft >= 3: counts[DEFENSES[yard.faction][1]] = mini(8, aircraft + 1)
	if ai.remembered_count("carrier", 0) > 0:
		if w.elapsed_time >= ai._dock_retry: counts.dock = 1
		counts[DEFENSES[yard.faction][2]] = 3
	match ai.style:
		Style.AIR:
			if yard.faction == "allied": counts.airfield = 2
			else:
				counts.tech_center = 1
				if yard.faction == "china": counts.air_base = 1
		Style.NAVAL:
			if w.elapsed_time >= ai._dock_retry: counts.dock = 1
		Style.TECH:
			counts.tech_center = 1
			for id in ["nuclear_silo", "weather_controller", "df5c"]: counts[id] = 1
	for id in counts:
		if w.count_building_type(t, id) >= counts[id] or credits < GameData.BUILDINGS[id].cost or not w.can_queue_item(t, id): continue
		if id == "dock" and find_build_spot(id).x < 0:
			ai._dock_retry = w.elapsed_time + 30.0
			continue
		if w.enqueue_item(t, id): return true
	return false

func _plan_power(credits: int) -> bool:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	# Plan construction against installed capacity, including during sabotage.
	var p_prod: int = w.team_state[t].power_produced
	var p_cons: int = w.get_power_consumed(t)
	if p_prod >= p_cons + 35:
		return false
	if w.can_queue_item(t, "nuclear_reactor") and credits >= GameData.BUILDINGS.nuclear_reactor.cost:
		w.enqueue_item(t, "nuclear_reactor")
		return true
	if w.can_queue_item(t, "power_plant"):
		w.enqueue_item(t, "power_plant")
		return true
	return false

func _plan_core_tech(yard: Building, credits: int) -> bool:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var ref_count: int = w.count_building_type(t, "refinery")
	var radar_id: String = GameData.FACTIONS[yard.faction].radar
	if ref_count == 0 and w.can_queue_item(t, "refinery"):
		w.enqueue_item(t, "refinery")
		return true
	if w.count_building_type(t, "barracks") == 0 and w.can_queue_item(t, "barracks"):
		w.enqueue_item(t, "barracks")
		return true
	if w.count_building_type(t, "war_factory") == 0 and w.can_queue_item(t, "war_factory"):
		w.enqueue_item(t, "war_factory")
		return true
	if ai.style in [Style.AIR, Style.TECH] and not w.has_building_type(t, radar_id) and w.can_queue_item(t, radar_id):
		return w.enqueue_item(t, radar_id)
	if not w.has_building_type(t, "service") and w.can_queue_item(t, "service"):
		var injured_vehicles := 0
		for u in w._team_units_ref(t):
			if u.parasite_team >= 0:
				w.enqueue_item(t, "service")
				return true
			if not u.is_infantry and not u._is_naval and not u.is_air and u.get_hp_ratio() < 0.55:
				injured_vehicles += 1
		if ai.difficulty != "easy" and injured_vehicles >= 2 and credits >= 800:
			w.enqueue_item(t, "service")
			return true
	if (_can_grow() or (ai.difficulty == "easy" and credits >= 700)) and (ref_count < 2 or unserved_yard() != null) and w.can_queue_item(t, "refinery"):
		w.enqueue_item(t, "refinery")
		return true
	if not w.has_building_type(t, radar_id) and w.can_queue_item(t, radar_id):
		w.enqueue_item(t, radar_id)
		return true
	return false

func _expand_industry() -> bool:
	if not _can_grow(): return false
	var w: BattleWorld = ai.world_ref
	var t := ai.team
	var miners := w.count_unit_type(t, "harvester")
	var factories := w.count_building_type(t, "war_factory")
	# Finance each extra production line with another pair of working miners.
	var capacity := 3 if ai.hard or ai.ahead or ai.style == Style.ECONOMY else 2
	if factories < capacity and miners >= (factories + 1) * 2 - int(ai.style == Style.ARMOR):
		return w.enqueue_item(t, "war_factory")
	if miners >= 4 and w.count_building_type(t, "barracks") < 2 and ai.style != Style.DEFEND:
		return w.enqueue_item(t, "barracks")
	return false

func _plan_defenses_and_tech(yard: Building, credits: int) -> bool:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var tech_count: int = w.count_building_type(t, "tech_center")
	var low_def_id: String = DEFENSES[yard.faction][0]
	var aa_def_id: String = DEFENSES[yard.faction][1]
	var hi_def_id: String = DEFENSES[yard.faction][2]
	if w.can_queue_item(t, "grand_cannon") and not w.has_building_type(t, "grand_cannon"):
		hi_def_id = "grand_cannon"
	var defense_bonus := int(ai.style == Style.DEFEND) - int(ai.style == Style.RUSH)
	var max_low_def: int = maxi(1, (2 if ai.difficulty == "easy" else 3) + defense_bonus)
	var max_hi_def: int = maxi(1, (1 if ai.difficulty == "easy" else (2 if ai.difficulty == "normal" else 3)) + defense_bonus)
	var enemy_has_air: bool = enemy_has_air_units()
	var max_aa_def: int = 2 if enemy_has_air else (1 if ai.difficulty != "easy" else 0)
	if enemy_has_air and not w.has_building_type(t, aa_def_id) and w.can_queue_item(t, aa_def_id):
		w.enqueue_item(t, aa_def_id)
		return true
	# Invest after the first defensive position while the mines are productive.
	if w.count_building_type(t, low_def_id) > 0 and w.count_unit_type(t, "harvester") >= 2:
		if ai.difficulty != "easy" and tech_count == 0 and (credits >= GameData.BUILDINGS.tech_center.cost or w.count_unit_type(t, "harvester") >= 3) and w.can_queue_item(t, "tech_center"):
			w.enqueue_item(t, "tech_center")
			return true
		if w.elapsed_time >= ai._dock_retry and not w.has_building_type(t, "dock"):
			if find_build_spot("dock").x >= 0:
				w.enqueue_item(t, "dock")
				return true
			ai._dock_retry = w.elapsed_time + 30.0
		if ai.difficulty != "easy" and not w.has_building_type(t, "airfield") and w.can_queue_item(t, "airfield"):
			w.enqueue_item(t, "airfield")
			return true
	if w.count_building_type(t, low_def_id) < max_low_def and w.can_queue_item(t, low_def_id):
		w.enqueue_item(t, low_def_id)
		return true
	if w.count_building_type(t, aa_def_id) < max_aa_def and w.can_queue_item(t, aa_def_id):
		w.enqueue_item(t, aa_def_id)
		return true
	if tech_count == 0 and ai.difficulty != "easy" and (credits >= 900 or not ai._crossing.is_empty()) and w.can_queue_item(t, "tech_center"):
		w.enqueue_item(t, "tech_center")
		return true
	if tech_count > 0 and credits >= 1600:
		for id in UPGRADES[yard.faction]:
			if not w.has_building_type(t, id) and w.can_queue_item(t, id):
				w.enqueue_item(t, id)
				return true
	if w.count_building_type(t, hi_def_id) < max_hi_def and credits >= 700 and w.can_queue_item(t, hi_def_id):
		w.enqueue_item(t, hi_def_id)
		return true
	return false

func _plan_late_buildings(yard: Building, credits: int) -> void:
	if ai.difficulty == "easy":
		return
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var priority := [_SOVIET_POWERS, _ALLIED_POWERS] if yard.faction == "soviet" else [_ALLIED_POWERS, _SOVIET_POWERS]
	if yard.faction == "china": priority.push_front(["df5c"])
	for powers in priority:
		for id in powers:
			if GameData.BUILDINGS[id].has("support"):
				if credits < 1300: continue
			elif credits < 1500 and ai._crossing.is_empty(): continue
			if not w.has_building_type(t, id) and w.can_queue_item(t, id):
				w.enqueue_item(t, id)
				return
	if yard.faction == "allied" and w.count_building_type(t, "airfield") < 2 and credits >= 2600 and w.can_queue_item(t, "airfield"):
		w.enqueue_item(t, "airfield")
		return

func plan_units() -> void:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var credits: int = w.get_credits(t)
	var needs_lift: bool = not ai._crossing.is_empty() and not ai._crossing.get("blocked", false) and w.count_unit_type(t, "ferry") == 0 and w.can_queue_item(t, "ferry")
	if needs_lift and w.count_unit_type(t, "harvester") > 0:
		if w.get_item_queue_count(t, "ferry") == 0: w.enqueue_item(t, "ferry")
		if credits < GameData.UNITS.ferry.cost: return
	var troops: Array[Unit] = w._team_units_ref(t)

	# A refinery comes with a miner. Count it before ordering more trucks.
	var ref_count: int = w.count_building_type(t, "refinery")
	var miners := w.count_unit_type(t, "harvester")
	var harv_count := miners + w.get_item_queue_count(t, "harvester") + w.get_item_queue_count(t, "refinery")
	var harv_cap := 8 if ai.hard or w.battle_map.side >= BattleMap.LARGE else 6
	var desired_harv := mini(harv_cap, ref_count * 2) if _can_grow() else ref_count
	var factories := w.count_building_type(t, "war_factory")
	var vehicle_limit := maxi(2, factories)
	var vehicle_slot := w.get_queue_size(t, "vehicle") < vehicle_limit
	if vehicle_slot and (credits >= 120 or miners >= 4) and w.can_queue_item(t, "mcv") and should_build_expansion_mcv():
		w.enqueue_item(t, "mcv")
		vehicle_slot = false
	elif vehicle_slot and harv_count < desired_harv and (factories > 1 or w.get_item_queue_count(t, "mcv") == 0) and w.enqueue_item(t, "harvester"):
		harv_count += 1
		vehicle_slot = false
	if credits < 120: return
	if _can_grow() and miners < 2 and credits < 1000 and ai.style != Style.RUSH and troops.size() >= 4: return

	if needs_lift and credits < 1000 and harv_count >= desired_harv: return
	if credits < 500 and harv_count >= desired_harv and (w.get_queue_size(t, "building") > 0 or w.get_item_queue_count(t, "mcv") > 0): return
	if vehicle_slot:
		var veh_choice := pick_vehicle(troops)
		var track := GameData.production_track(veh_choice)
		if veh_choice != "" and (track == "vehicle" or w.get_queue_size(t, track) < 2) and w.can_queue_item(t, veh_choice):
			w.enqueue_item(t, veh_choice)

	if credits >= 1600 and harv_count >= desired_harv and w.get_queue_size(t, "air") == 0:
		for id in GameData.UAVS:
			if needs_unit(id):
				w.enqueue_item(t, id)
				break
	var strike_priority := ai.style in [Style.AIR, Style.NAVAL] or ai.remembered_count("armor", 0) >= 4 or ai.failed_waves >= 2
	if credits > (1100 if strike_priority else 2500) and ai.difficulty != "easy" and harv_count >= desired_harv:
		for id in ["j20", "wing", "cutter"]:
			if w.get_queue_size(t, GameData.production_track(id)) == 0 and w.count_unit_type(t, id) < (4 if strike_priority else 2) and w.can_queue_item(t, id):
				w.enqueue_item(t, id)
	if w.has_building_type(t, "barracks") and w.get_queue_size(t, "infantry") < 2:
		if ai.difficulty != "easy" and credits >= 550 and w.count_unit_type(t, "engineer") == 0 and w.get_item_queue_count(t, "engineer") == 0 and (not ai._assault.is_empty() or ai._broken_bridge() >= 0 or ai._capture_target() != null or needs_repair_crew(troops)) and w.can_queue_item(t, "engineer"):
			w.enqueue_item(t, "engineer")
		elif ai.difficulty != "easy" and needs_unit("guard_dog"):
			w.enqueue_item(t, "guard_dog")
		elif ai.difficulty != "easy" and credits >= GameData.UNITS.spy.cost and needs_unit("spy") and ai._spy_target(w.find_primary_building(t, "barracks").position) != null:
			w.enqueue_item(t, "spy")
		elif not _infantry_backlog(troops):
			var inf_choice := pick_infantry(troops)
			if inf_choice != "" and w.can_queue_item(t, inf_choice):
				w.enqueue_item(t, inf_choice)

# When several waves are still marching, fund armor and air support first.
func _infantry_backlog(troops: Array[Unit]) -> bool:
	var limit := ai._wave_threshold * 4
	if troops.size() < limit or not ai.world_ref.has_building_type(ai.team, "war_factory"): return false
	var marching := 0
	for unit in troops:
		if unit.is_infantry and unit.order_mode == Unit.OrderMode.ATTACK_MOVE and unit.target_entity == null:
			marching += 1
			if marching >= limit: return true
	return false

func needs_repair_crew(troops: Array[Unit]) -> bool:
	if ai.world_ref.count_unit_type(ai.team, "ifv") == 0: return false
	var armor := 0
	for u in troops:
		if u.is_repair_vehicle(): return false
		if u.entity_id in ["grizzly_tank", "rhino_tank", "type99", "apocalypse_tank"]: armor += 1
	return armor >= 3

func needs_unit(id: String) -> bool:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	return w.can_queue_item(t, id) and w.count_unit_type(t, id) == 0 and w.get_item_queue_count(t, id) == 0

func counter_unit(ids: Array, threats: int, air_target: Unit = null, troops: Array[Unit] = []) -> String:
	if threats == 0: return ""
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var fielded := 0
	var choice := ""
	if air_target == null:
		for id in ids:
			fielded += w.count_unit_type(t, id)
	else:
		var list: Array[Unit] = troops if not troops.is_empty() else w._team_units_ref(t)
		for u in list:
			if u.entity_id in ids and u.can_target(air_target): fielded += 1
	for id in ids:
		fielded += w.get_item_queue_count(t, id)
		if choice.is_empty() and w.can_queue_item(t, id): choice = id
	# A defensive commander builds enough escorts for each sighted aircraft.
	var coverage := 1 if air_target != null and ai.style == Style.DEFEND else 2
	return choice if fielded * coverage < threats else ""

func pick_infantry(troops: Array[Unit] = []) -> String:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var producer: Building = w.find_primary_building(t, "barracks")
	var air_count := 0
	var first_air: Unit
	var infantry := 0
	for e in ai._contacts:
		if not e is Unit: continue
		if e.is_air:
			air_count += 1
			if first_air == null: first_air = e
		elif e.is_infantry:
			infantry += 1
	air_count = ai.counter_demand("air", air_count)
	infantry = ai.counter_demand("infantry", infantry)
	if producer.faction == "soviet" and air_count > 0:
		if not counter_unit(["flak_trooper", "flak_track", "hq9"], air_count, first_air, troops).is_empty():
			if w.can_queue_item(t, "flak_trooper"): return "flak_trooper"
	var rifleman: String = GameData.FACTIONS[producer.faction].rifleman
	var short_on_rifles := w.count_unit_type(t, rifleman) + w.get_item_queue_count(t, rifleman) < 3
	if rifleman == "pla" and short_on_rifles: return rifleman
	var armor := ai.remembered_count("armor", 0)
	if armor >= 3:
		var anti_tank := counter_unit(["pla_at", "tesla_trooper", "sky_trooper"], armor)
		if not anti_tank.is_empty(): return anti_tank
	var specialist := counter_unit(["sniper", "desolator", "pla_marksman"], infantry, null, troops)
	if not specialist.is_empty(): return specialist
	# Replenish the line before replacing costly specialists during a cash shortage.
	if short_on_rifles and ai.difficulty != "easy" and w.get_credits(t) < 950:
		return rifleman
	var r: float = ai.world_ref.ai_rng.randf()
	for id in ["sniper", "desolator", "terrorist"]:
		if needs_unit(id): return id
	for unlocked in w.team_state[t].stolen_plans:
		if needs_unit(unlocked): return unlocked
	if producer.faction == "china":
		if r < 0.32 and w.can_queue_item(t, "pla_at"): return "pla_at"
		if not ai._crossing.is_empty() and r < 0.60 and w.can_queue_item(t, "pla_marine"): return "pla_marine"
		return rifleman
	if producer.faction == "allied":
		if ai.difficulty != "easy" and needs_unit("chrono_legion"): return "chrono_legion"
		if w.can_queue_item(t, "sky_trooper") and r < 0.34:
			return "sky_trooper"
		if w.can_queue_item(t, "tanya") and w.count_unit_type(t, "tanya") == 0 and r < 0.48:
			return "tanya"
		return rifleman
	else:
		if ai.difficulty != "easy" and needs_unit("psion"): return "psion"
		if ai.difficulty != "easy" and needs_unit("demolition"): return "demolition"
		if w.can_queue_item(t, "tesla_trooper") and r < 0.28:
			return "tesla_trooper"
		return "flak_trooper" if r < 0.46 else rifleman

func pick_vehicle(troops: Array[Unit] = []) -> String:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var aircraft := 0
	var air_target: Unit
	var armor := 0
	var enemy_naval := false
	for enemy in ai._contacts:
		if enemy.entity_id == "dock":
			enemy_naval = true
		if not enemy is Unit: continue
		if enemy._is_naval:
			enemy_naval = true
		if enemy.is_air:
			aircraft += 1
			air_target = enemy
		elif not enemy.is_infantry and not enemy._is_naval and not enemy.can_harvest and enemy.def_data.has("weapon"): armor += 1
	aircraft = ai.counter_demand("air", aircraft)
	armor = ai.counter_demand("armor", armor)
	var counter := counter_unit(["hq9", "ifv", "flak_track"], aircraft, air_target, troops)
	if not counter.is_empty(): return counter
	var carriers := ai.remembered_count("carrier", 0)
	if carriers > 0 and w.get_queue_size(t, "naval") < 2:
		counter = counter_unit(["submarine", "dolphin"], 4 * carriers)
		if not counter.is_empty(): return counter
		counter = counter_unit(["type022", "missile_ship", "cutter"], 2 * carriers)
		if not counter.is_empty(): return counter
	var infantry := ai.counter_demand("infantry", 0)
	if infantry >= 4:
		counter = counter_unit(["type08", "tesla_tank", "flak_track", "ifv"], infantry)
		if not counter.is_empty(): return counter
		counter = counter_unit(["type99", "rhino_tank", "grizzly_tank"], infantry / 2)
		if not counter.is_empty(): return counter
	var has_lift: bool = not ai._crossing.is_empty() and not ai._crossing.get("blocked", false) and (w.count_unit_type(t, "ferry") > 0 or w.count_unit_type(t, "hainan") > 0)
	if w.elapsed_time > 900.0 and ai.difficulty != "easy" and (ai._crossing.is_empty() or has_lift):
		# One siege vehicle per two known sites, up to two including queued orders.
		counter = counter_unit(["weishi", "prism_tank", "v3_launcher"], mini(4, ai._known_bases.size()))
		if not counter.is_empty(): return counter
	if has_lift:
		var list: Array[Unit] = troops if not troops.is_empty() else w._team_units_ref(t)
		var has_rider := false
		for u in list:
			if ai._naval.can_embark(u, "ferry", ai._crossing.pickup) or u.order_mode == Unit.OrderMode.BOARD or (u.entity_id in ["ferry", "hainan"] and not u.passengers.is_empty()):
				has_rider = true
				break
		if not has_rider:
			for id in ["weishi", "prism_tank", "v3_launcher", "type99", "grizzly_tank", "rhino_tank"]:
				if w.can_queue_item(t, id): return id
	counter = counter_unit(["type99", "tank_destroyer", "tesla_tank", "terror_drone"], armor, null, troops)
	if not counter.is_empty(): return counter
	if armor >= 4 or ai.failed_waves >= 2 or ai.remembered_count("fort", 0) >= 3:
		counter = counter_unit(["weishi", "prism_tank", "v3_launcher"], maxi(4, armor))
		if not counter.is_empty(): return counter
	if ai.difficulty != "easy" and ai.style in [Style.BALANCED, Style.ECONOMY, Style.DEFEND, Style.ARMOR] and ai._crossing.is_empty():
		var miners := w.count_unit_type(t, "harvester")
		if miners >= 3:
			counter = counter_unit(["type99", "rhino_tank", "grizzly_tank", "apocalypse_tank"], miners)
			if not counter.is_empty(): return counter
	if ai.difficulty != "easy" and w.count_unit_type(t, "grizzly_tank") >= 3 and needs_unit("ifv"): return "ifv"
	var r: float = ai.world_ref.ai_rng.randf()
	if ai.difficulty != "easy" and (w.elapsed_time >= 900.0 or ai.failed_waves >= 2):
		var rotations := [["weishi", "v3_launcher", "prism_tank"], ["j20", "wing", "h6k", "kirov"], ["type99", "apocalypse_tank", "grizzly_tank"]]
		var mix: Array = rotations[(int(w.elapsed_time / 90.0) + ai.failed_waves) % rotations.size()]
		counter = counter_unit(mix, 6)
		if not counter.is_empty(): return counter
	if r < 0.78:
		var preferred := []
		match ai.style:
			Style.ARMOR: preferred = ["apocalypse_tank", "type99", "grizzly_tank", "rhino_tank"]
			Style.AIR: preferred = ["j20", "wing", "h6k", "kirov"]
			Style.NAVAL: preferred = ["hainan", "carrier", "missile_ship", "cutter", "submarine"]
			Style.RAID: preferred = ["terror_drone", "mirage_tank", "ifv", "type99"]
			Style.TECH: preferred = ["weishi", "prism_tank", "apocalypse_tank", "h6k", "kirov"]
		for id in preferred:
			if not w.can_queue_item(t, id): continue
			if ai.style in [Style.AIR, Style.NAVAL] and (w.count_unit_type(t, id) >= 3 or w.get_queue_size(t, GameData.production_track(id)) >= 2): continue
			return id
	for id in ["type99", "weishi", "tank_destroyer", "demo_truck"]:
		if needs_unit(id): return id
	if ai.difficulty != "easy":
		if aircraft > 0 and needs_unit("aa_cruiser"): return "aa_cruiser"
		if not ai._crossing.is_empty() and not ai._crossing.get("blocked", false) and needs_unit("transport_heli"):
			var list: Array[Unit] = troops if not troops.is_empty() else w._team_units_ref(t)
			var riders := 0
			for u: Unit in list:
				if ai._naval.can_embark(u, "transport_heli", ai._crossing.pickup): riders += 1
				if riders >= 2: return "transport_heli"
		var sea_focus: bool = not ai._crossing.is_empty() or enemy_naval
		var cap_ship_limit: int = 2 if (sea_focus and w.get_credits(t) >= 2200) else 1
		if enemy_naval:
			for id in ["type022", "submarine", "dolphin", "squid"]:
				var cnt: int = w.count_unit_type(t, id) + w.get_item_queue_count(t, id)
				if w.can_queue_item(t, id) and cnt < (2 if sea_focus and w.get_credits(t) >= 1800 else 1): return id
		if w.has_building_type(t, "dock") and w.count_unit_type(t, "cutter") > 0:
			if sea_focus and w.get_credits(t) >= GameData.UNITS.hainan.cost and needs_unit("hainan"): return "hainan"
			for ship in ["type055", "carrier", "missile_ship"]:
				var cnt: int = w.count_unit_type(t, ship) + w.get_item_queue_count(t, ship)
				if w.can_queue_item(t, ship) and cnt < cap_ship_limit and w.get_credits(t) >= GameData.UNITS[ship].cost: return ship
		var send_bomber := not ai._crossing.is_empty() or (ai.faction == "china" and r < 0.16 and aircraft == 0)
		var bomber := "h6k" if ai.faction == "china" else "kirov"
		if send_bomber and w.can_queue_item(t, bomber) and w.count_unit_type(t, bomber) + w.get_item_queue_count(t, bomber) < 2:
			return bomber
		for id in ["j20", "wing", "cutter"]:
			if not w.can_queue_item(t, id): continue
			var count: int = w.count_unit_type(t, id) + w.get_item_queue_count(t, id)
			var limit: int = 4 if (id == "cutter" and sea_focus) or (id == "wing" and w.count_building_type(t, "airfield") >= 2) else 3
			if count == 0 or (count < limit and r < 0.22): return id
	var factory: Building = w.find_primary_building(t, "war_factory")
	if factory == null: return ""
	var enemy_air := aircraft > 0
	if factory.faction == "china":
		if r < 0.24 and w.can_queue_item(t, "hq9"): return "hq9"
		if r < 0.48 and w.can_queue_item(t, "weishi"): return "weishi"
		if r < 0.63 and w.can_queue_item(t, "type11"): return "type11"
		if r >= 0.83 and w.can_queue_item(t, "type08"): return "type08"
		return "type99"
	if factory.faction == "allied":
		if enemy_air and r < 0.42 and w.can_queue_item(t, "ifv"):
			return "ifv"
		if w.can_queue_item(t, "prism_tank") and r < 0.32:
			return "prism_tank"
		if w.can_queue_item(t, "mirage_tank") and r < 0.52:
			return "mirage_tank"
		return "ifv" if r < 0.72 else "grizzly_tank"
	else:
		if enemy_air and r < 0.38 and w.can_queue_item(t, "flak_track"):
			return "flak_track"
		if w.can_queue_item(t, "terror_drone") and w.count_unit_type(t, "terror_drone") < 3 and r < 0.22:
			return "terror_drone"
		if ai.difficulty != "easy" and w.can_queue_item(t, "kirov") and w.count_unit_type(t, "kirov") < 2 and r < 0.34:
			return "kirov"
		if w.can_queue_item(t, "apocalypse_tank") and r < 0.48:
			return "apocalypse_tank"
		if w.can_queue_item(t, "tesla_tank") and r < 0.64:
			return "tesla_tank"
		if w.can_queue_item(t, "v3_launcher") and r < 0.78:
			return "v3_launcher"
		return "flak_track" if r < 0.88 else "rhino_tank"

func unserved_yard() -> Building:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	if w.count_building_type(t, "con_yard") < 2: return null
	for yard in w._team_buildings_ref(t):
		if yard.entity_id != "con_yard": continue
		var refinery: Building = w.find_nearest_refinery(t, yard.position)
		if refinery == null or yard.position.distance_to(refinery.position) > GameData.BUILD_RADIUS_TILES * GameData.TILE_SIZE:
			return yard
	return null

func find_build_spot(b_id: String) -> Vector2i:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var anchors: Array[Building] = []
	if b_id == "refinery":
		var uyard := unserved_yard()
		if uyard != null: anchors.append(uyard)
	var main_yard: Building = w.find_first_building(t, "con_yard")
	if main_yard != null and not anchors.has(main_yard):
		anchors.append(main_yard)
	for b: Building in w._team_buildings_ref(t):
		if b.is_alive and b.entity_id != "outpost" and not anchors.has(b):
			anchors.append(b)
	if anchors.is_empty(): return Vector2i(-1, -1)
	var map: BattleMap = w.battle_map
	var definition := GameData.get_building_def(b_id)
	var is_def: bool = definition.get("tab", "") == "defense"
	var weapon: Dictionary = definition.get("weapon", {})
	if not weapon.is_empty():
		var covered: Array[Vector2] = []
		for site in anchors:
			if site.entity_id == b_id: covered.append(site.position)
		if not covered.is_empty() and weapon.get("can_hit_air", false):
			anchors.sort_custom(func(a, b): return _coverage_gap(a, covered) > _coverage_gap(b, covered))
		elif ai.difficulty != "easy" and not covered.is_empty():
			var gap := float(weapon.range) ** 2
			var exposed: Building
			for site in anchors:
				if site.entity_id != "refinery": continue
				var distance := _coverage_gap(site, covered)
				if distance > gap:
					exposed = site
					gap = distance
			if exposed != null:
				anchors.erase(exposed)
				anchors.push_front(exposed)
	var target := ai._last_seen if ai._memory_time > 0 else map.get_world_size() * 0.5
	var coastal := is_def and ai.remembered_count("carrier", 0) > 0
	var def_size: Vector2i = definition.size
	for anchor in anchors:
		var center := map.world_to_cell(anchor.position)
		# Loaded and outbound trucks need room to pass on both sides of a refinery.
		var occupied: Array[Rect2i] = []
		var near_r := float((GameData.BUILD_RADIUS_TILES + 6) * map.TS)
		var near_r2 := near_r * near_r
		var b_pad := near_r + w.spatial.max_building_radius
		var bx0 := maxi(0, floori((anchor.position.x - b_pad) * SpatialIndex.INV_BUCKET))
		var by0 := maxi(0, floori((anchor.position.y - b_pad) * SpatialIndex.INV_BUCKET))
		var bx1 := mini(SpatialIndex.GRID_W - 1, floori((anchor.position.x + b_pad) * SpatialIndex.INV_BUCKET))
		var by1 := mini(SpatialIndex.GRID_H - 1, floori((anchor.position.y + b_pad) * SpatialIndex.INV_BUCKET))
		var b_grid := w.spatial.b_grid
		for by in range(by0, by1 + 1):
			if w.spatial.building_rows[by] == 0: continue
			var brow := by * SpatialIndex.GRID_W
			for bx in range(bx0, bx1 + 1):
				var barr = b_grid[brow + bx]
				if barr == null: continue
				for b: Building in barr:
					if b.position.distance_squared_to(anchor.position) < near_r2:
						var lanes := 2 if b_id == "refinery" or b.entity_id == "refinery" else 1
						occupied.append(Rect2i(b.grid_origin, b.grid_size).grow(lanes))
		var bias := anchor.position.direction_to(target)
		var ore := map.find_nearest_ore_cell(anchor.position, 25) if b_id == "refinery" else Vector2i(-1, -1)
		var best_cell := Vector2i(-1, -1)
		var best_score: float = INF
		for r in range(2, GameData.BUILD_RADIUS_TILES):
			if r >= best_score + (11.5 if is_def else 0.0): break
			for dy in range(-r, r + 1):
				for dx in range(-r, r + 1):
					if absi(dx) != r and absi(dy) != r: continue
					var c := center + Vector2i(dx, dy)
					var v := Vector2(dx, dy)
					var score := v.length()
					if is_def:
						score -= v.normalized().dot(bias) * 5.5
						if map.get_tile(c) == GameData.TileType.HIGHLAND: score -= 2.0
						var approach := 0.0
						for direction in _EXPANSION_DIRS:
							var terrain := map.get_tile(c + direction * 2)
							if coastal and terrain == GameData.TileType.WATER: approach = 4.0
							elif terrain in [GameData.TileType.BRIDGE, GameData.TileType.ROAD]: approach = maxf(approach, 1.5)
						score -= approach
					if ore.x >= 0: score += (Vector2(c - ore) + Vector2(def_size) * 0.5).length() * 2.0
					if score >= best_score: continue
					var area := Rect2i(c, def_size)
					var overlaps := false
					for region in occupied:
						if region.intersects(area):
							overlaps = true
							break
					if overlaps: continue
					if w.can_place_building(t, b_id, c):
						best_score = score
						best_cell = c
		if best_cell.x >= 0:
			return best_cell
	return Vector2i(-1, -1)

func _coverage_gap(site: Building, covered: Array[Vector2]) -> float:
	var gap := INF
	for point in covered: gap = minf(gap, site.position.distance_squared_to(point))
	return gap

func enemy_has_air_units() -> bool:
	for u in ai._contacts:
		if u is Unit and u.is_air:
			return true
	return false

func should_build_expansion_mcv() -> bool:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	if w.count_unit_type(t, "mcv") > 0 or w.get_item_queue_count(t, "mcv") > 0:
		return false
	# Always rebuild an MCV if the ConYard was destroyed while a War Factory still stands.
	if not w.has_building_type(t, "con_yard"):
		return w.has_building_type(t, "war_factory")
	if not _can_grow(): return false
	var yards := w.count_building_type(t, "con_yard")
	var limit := 3 if ai.hard or ai.style == Style.ECONOMY or w.battle_map.side >= BattleMap.LARGE else 2
	if yards >= limit or unserved_yard() != null: return false
	var funded: bool = w.get_credits(t) >= 2300
	var mining: bool = w.count_unit_type(t, "harvester") >= 2 * yards
	var earliest := (75.0 if ai.strategy == SkirmishAI.Strategy.EXPAND or ai.style == Style.ECONOMY else 110.0) * yards
	if not (funded or mining) or (w.elapsed_time <= earliest and find_nearest_local_ore_dist() <= 22.0): return false
	var factory: Building = w.find_primary_building(t, "war_factory")
	if factory == null: return false
	var exit: Vector2 = w.ground_exit(factory, GameData.UNITS.mcv.radius)
	return exit != Vector2.INF and pick_expansion_world_pos(exit) != Vector2.ZERO

func find_nearest_local_ore_dist() -> float:
	var w: BattleWorld = ai.world_ref
	var hq: Building = w.find_first_building(ai.team, "con_yard")
	if hq == null:
		return 0.0
	var ore_c: Vector2i = w.battle_map.find_nearest_ore_cell(hq.position, 40)
	if ore_c == Vector2i(-1, -1):
		return 99.0
	return Vector2(w.battle_map.world_to_cell(hq.position) - ore_c).length()

func evacuate_yard() -> bool:
	var w: BattleWorld = ai.world_ref
	if ai.difficulty == "easy" or not w.rule_enabled("repack") or w.remaining_bases(ai.team) < 2: return false
	if w.count_building_type(ai.team, "con_yard") != 1 or w.count_unit_type(ai.team, "mcv") > 0: return false
	var yard := w.find_first_building(ai.team, "con_yard")
	if yard.get_hp_ratio() > 0.60 or not yard.demolition.is_empty(): return false
	var attackers := 0
	for enemy in ai._contacts:
		if not enemy is Unit or not enemy._aw_valid or enemy.position.distance_to(yard.position) > 440: continue
		attackers += 1
		if attackers < 3 and yard.get_hp_ratio() > 0.28: continue
		var exit := w.ground_exit(yard, GameData.UNITS.mcv.radius)
		if exit == Vector2.INF: return false
		var refuge := pick_expansion_world_pos(exit)
		if refuge == Vector2.ZERO: return false
		yard.activate()
		ai._expansion_target = refuge
		w.units.back().order_move(refuge)
		return true
	return false

func relocate_mcv(mcv: Unit) -> void:
	# Factory exits rarely have a free 3x3 footprint. Keep the army active in transit.
	if not mcv.deployment_available() or mcv.order_mode == Unit.OrderMode.SEEK_SERVICE: return
	var w: BattleWorld = ai.world_ref
	var map := w.battle_map
	if mcv.order_mode == Unit.OrderMode.MOVE and not mcv.path.is_empty() and w.can_deploy_at(map.world_to_cell(mcv.target_pos), mcv): return
	var origin := map.world_to_cell(mcv.position)
	for r in range(1, 13):
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r: continue
				var cell := origin + Vector2i(x, y)
				if map.can_walk_between(origin, cell) and w.can_deploy_at(cell, mcv):
					mcv.order_move(map.cell_to_world(cell))
					return

func manage_expansion_mcv() -> void:
	var w: BattleWorld = ai.world_ref
	if w.count_unit_type(ai.team, "mcv") == 0:
		return
	for u: Unit in w.get_team_units(ai.team):
		if u.entity_id != "mcv" or u.order_mode == Unit.OrderMode.SEEK_SERVICE:
			continue
		if ai._expansion_target != Vector2.ZERO and u.position.distance_squared_to(ai._expansion_target) < 196.0:
			ai._expansion_target = Vector2.ZERO
			if w.deploy_mcv(u): return
		if u.order_mode == Unit.OrderMode.IDLE or u.path.is_empty():
			ai._expansion_target = pick_expansion_world_pos(u.position)
			if ai._expansion_target != Vector2.ZERO: u.order_move(ai._expansion_target)

func pick_expansion_world_pos(from_pos: Vector2) -> Vector2:
	var w: BattleWorld = ai.world_ref
	var map: BattleMap = w.battle_map
	var fields := map.ore_spawners.duplicate()
	fields.sort_custom(func(a, b): return from_pos.distance_squared_to(map.cell_to_world(a)) < from_pos.distance_squared_to(map.cell_to_world(b)))
	var min_hq_d2 := float(18 * map.TS) * float(18 * map.TS)
	var occupied: Array[Vector2] = []
	for team in w.team_state:
		if not w.allied(team, ai.team): continue
		for site in w._team_buildings_ref(team):
			if site.entity_id == "con_yard": occupied.append(site.position)
		var ally: SkirmishAI = w.commanders.get(team)
		if ally != null and ally != ai and ally._expansion_target != Vector2.ZERO:
			occupied.append(ally._expansion_target)
	for field in fields:
		var center := map.cell_to_world(field)
		if occupied.any(func(p): return p.distance_squared_to(center) < min_hq_d2): continue
		if ai._contacts.any(func(e): return (e._aw_valid if e is Unit else e._has_weapon or e.entity_id == "con_yard") and e.position.distance_squared_to(center) < 420 ** 2): continue
		var ore := map.find_nearest_ore_cell(center, 5)
		if ore.x < 0: continue
		for r in range(4, 9):
			for direction in _EXPANSION_DIRS:
				var cell: Vector2i = field + direction * r
				if not w.can_deploy_at(cell) or not map.can_walk_between(cell, ore): continue
				if map.can_walk_between(map.world_to_cell(from_pos), cell): return map.cell_to_world(cell)
	return Vector2.ZERO
