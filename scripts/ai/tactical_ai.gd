extends RefCounted
## AI superweapon targeting, army defense/attack wave coordination, scouting, and specialist micro.

const Style := SkirmishAI.Style
const _KEY_SITES := {"con_yard": true, "refinery": true, "war_factory": true, "airfield": true, "air_base": true, "power_plant": true, "nuclear_reactor": true}
const _NEUTRAL_CAP := {"oil": true, "depot": true, "hospital": true, "airstrip": true}
const _PROD_CAP := {"con_yard": true, "barracks": true, "war_factory": true, "dock": true, "airfield": true, "air_base": true}
const _SUPERWEAPONS := ["weather_controller", "nuclear_silo", "df5c"]

var ai: SkirmishAI

func _init(owner_ai: SkirmishAI) -> void:
	ai = owner_ai

func try_fire_superweapon() -> void:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var previous := Vector2.INF
	var urgent := {}
	for site in ai._contacts:
		if site is Building and site.entity_id in _SUPERWEAPONS:
			urgent[site.position] = true
	for id in _SUPERWEAPONS:
		if not w.power_ready(t, id): continue
		var best := Vector2.INF
		var value := -1
		var disrupt := false
		for pos: Vector2 in ai._known_bases:
			if pos.distance_squared_to(previous) < 9216.0: continue
			var score: int = ai._known_bases[pos]
			for other: Vector2 in ai._known_bases:
				if other != pos and pos.distance_squared_to(other) < 9216.0: score += ai._known_bases[other]
			var ready := urgent.has(pos)
			if (ready and not disrupt) or (ready == disrupt and score > value):
				best = pos
				value = score
				disrupt = ready
		# Also consider dense visible enemy army/base clusters if no high-value known base is found
		if not disrupt and value < 1400:
			var use_spatial := ai._contacts.size() > 24
			var contact_set := ai.get_contact_set() if use_spatial else {}
			for c in ai._contacts:
				if c.entity_id == "wall": continue
				var pos: Vector2 = c.position
				if pos.distance_squared_to(previous) < 9216.0: continue
				var cluster_val: int = _spatial_cluster_value(w, pos, contact_set) if use_spatial else _linear_cluster_value(pos)
				if cluster_val >= 1400 and cluster_val > value:
					best = pos
					value = cluster_val
		if best != Vector2.INF and w.fire_power(t, id, best):
			ai._known_bases.erase(best)
			previous = best

func _linear_cluster_value(pos: Vector2) -> int:
	var cluster_val: int = 0
	for other in ai._contacts:
		if other.entity_id != "wall" and pos.distance_squared_to(other.position) <= 22500.0:
			cluster_val += other.cost if other is Building else int(other.def_data.get("cost", 300))
	return cluster_val

func _spatial_cluster_value(w: BattleWorld, pos: Vector2, contact_set: Dictionary) -> int:
	var cluster_val: int = 0
	var sp := w.spatial
	var lo_x: int = floori((pos.x - 150.0) * SpatialIndex.INV_BUCKET)
	var lo_y: int = floori((pos.y - 150.0) * SpatialIndex.INV_BUCKET)
	var hi_x: int = floori((pos.x + 150.0) * SpatialIndex.INV_BUCKET)
	var hi_y: int = floori((pos.y + 150.0) * SpatialIndex.INV_BUCKET)
	var gx0 := maxi(0, lo_x)
	var gy0 := maxi(0, lo_y)
	var gx1 := mini(SpatialIndex.GRID_W - 1, hi_x)
	var gy1 := mini(SpatialIndex.GRID_H - 1, hi_y)
	var grid := sp.grid
	for y in range(gy0, gy1 + 1):
		var row := y * SpatialIndex.GRID_W
		for x in range(gx0, gx1 + 1):
			var arr = grid[row + x]
			if arr == null: continue
			for u: Unit in arr:
				if contact_set.has(u) and pos.distance_squared_to(u.position) <= 22500.0:
					cluster_val += int(u.def_data.get("cost", 300))
	if sp._oob_count > 0:
		for y in range(lo_y, hi_y + 1):
			for x in range(lo_x, hi_x + 1):
				if x >= 0 and x < SpatialIndex.GRID_W and y >= 0 and y < SpatialIndex.GRID_H:
					continue
				var key := Vector2i(x, y)
				if sp.buckets.has(key):
					for u: Unit in sp.buckets[key]:
						if contact_set.has(u) and pos.distance_squared_to(u.position) <= 22500.0:
							cluster_val += int(u.def_data.get("cost", 300))
	var b_grid := sp.b_grid
	for y in range(gy0, gy1 + 1):
		if sp.building_rows[y] == 0: continue
		var brow := y * SpatialIndex.GRID_W
		for x in range(gx0, gx1 + 1):
			var barr = b_grid[brow + x]
			if barr == null: continue
			for b: Building in barr:
				if b.entity_id != "wall" and contact_set.has(b) and pos.distance_squared_to(b.position) <= 22500.0:
					cluster_val += b.cost
	return cluster_val

func can_reach(u: Unit, destination: Vector2) -> bool:
	if u._is_air_def: return true
	var map: BattleMap = ai.world_ref.battle_map
	if map.is_walkable_tile(map.world_to_cell(destination)): return u.can_travel_to(destination)
	return map.approach_point(u.position, destination, 2.0 * GameData.TILE_SIZE) != Vector2.INF

func reserved_vehicles(troops: Array[Unit]) -> Dictionary:
	var reserved := {}
	for u in troops:
		if (u.order_mode == Unit.OrderMode.BOARD or u.order_mode == Unit.OrderMode.SERVICE) and is_instance_valid(u.target_entity) and u.target_entity is Unit:
			reserved[u.target_entity] = true
	return reserved

func objective_value(target: EntityBase) -> float:
	if target.entity_id in _SUPERWEAPONS: return 3000.0
	if target.entity_id in ["power_plant", "nuclear_reactor"]:
		if ai.style in [Style.RAID, Style.AIR] and not ai.air_defenses.is_empty(): return 2875.0
		for plant in ai.generators:
			if plant != target and plant.team == target.team and plant.position.distance_squared_to(target.position) < 320 ** 2: return 2850.0
	if target.entity_id == "harvester" and (ai.style == Style.RAID or ai.refineries.get(target.team, 0) == 1): return 2650.0
	if ai.style == Style.AIR and target.entity_id in ["tech_center", "airfield", "nuclear_reactor", "war_factory"]: return 2700.0
	if ai.world_ref.elapsed_time > 900.0:
		match target.entity_id:
			"con_yard", "mcv": return 2800.0
			"war_factory", "barracks", "dock", "airfield", "air_base": return 2200.0
	match target.entity_id:
		"refinery", "harvester": return 2500.0 if ai.style in [Style.RUSH, Style.RAID] else 1400.0
		"nuclear_reactor", "power_plant": return 1500.0
		"con_yard", "war_factory", "airfield", "air_base": return 1300.0
	var base := 1000.0 if target.is_building() else 100.0
	if target is Unit and not target.is_air and not target._is_naval and target.on_highland():
		base += 150.0
	return base

func coordinate_army() -> void:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var bases: Array[Building] = w.get_team_buildings(t)
	if bases.is_empty(): return
	var troops: Array[Unit] = w.get_team_units(t)
	if not w.battle_map.bridges.is_empty(): _interdict_bridge(troops)
	var intel := _assess_threats_and_targets(bases, troops)
	if intel.threat == Vector2.ZERO: _regroup_survivors(troops, intel.home)
	var forces := _classify_troops(troops, intel)
	var available: Array[Unit] = forces.available
	var aircraft: Array[Unit] = forces.aircraft
	if intel.threat == Vector2.ZERO:
		_try_offensive_iron_curtain(forces.active_armor)
	# A lone raider must not pin the entire army to its own perimeter.
	var pursue_base: bool = w.elapsed_time > 900 and (intel.primary == null or (intel.primary is Unit and intel.primary.entity_id != "mcv"))
	if pursue_base or (intel.objective == Vector2.ZERO and intel.threat == Vector2.ZERO):
		var base := _resolve_known_base_objective(intel.home, available, aircraft)
		if base != Vector2.ZERO:
			intel.objective = base
			intel.primary = null
			intel.secondary_value = -INF
		elif ai.coalition_enemy and ai.difficulty != "easy" and w.elapsed_time < 120.0 and available.size() >= ai._wave_threshold:
			# Probe the player spawn together while the actual base is still hidden.
			var spawn := w.battle_map.cell_to_world(w.spawn_points[GameData.Team.PLAYER])
			if can_reach(available[0], spawn): intel.objective = spawn
	if intel.threat != Vector2.ZERO or intel.ally_attacker != null:
		ai._assault.clear()
	elif ai.difficulty != "easy" and ai._attack_cd <= 0.0 and _stage_assault(intel, forces):
		return
	_dispatch_air_and_drops(bases, aircraft, intel)
	if intel.threat != Vector2.ZERO:
		var defense := _defend_base(intel, available, forces.wounded_home)
		if defense.stop or intel.primary == intel.attacker or ai.strategy == SkirmishAI.Strategy.ENTRENCH:
			return
		available = defense.available
		forces.available = available
	if intel.ally_attacker != null and available.size() >= 2:
		available = _reinforce_ally(intel.ally_attacker, available)
		forces.available = available
		if intel.primary == intel.ally_attacker: return
	if (w.elapsed_time > 900.0 or ai.failed_waves >= 2) and intel.threat == Vector2.ZERO and not ai._crossing.is_empty():
		available = ai._naval.stage_reinforcements(available, troops)
		forces.available = available
	if intel.threat == Vector2.ZERO and ai._attack_cd <= 0.0 and available.size() >= 3 and ai.difficulty != "easy":
		for other: SkirmishAI in w.commanders.values():
			if other == ai or not w.allied(other.team, t) or other._offensive.is_empty(): continue
			var plan := other._offensive
			if w.elapsed_time - plan.start > 10.0: continue
			if ai.style in [Style.RAID, Style.RUSH] and available.size() >= 4:
				_feint_or_raid(available, intel.home, plan.point)
			if send_support(plan.point, available, true) > 0:
				ai._attack_cd = 6.0
				return
	var searching: bool = pursue_base and ai._known_bases.is_empty() and intel.threat == Vector2.ZERO
	if (intel.objective == Vector2.ZERO or searching) and (not available.is_empty() or not aircraft.is_empty()) and ai._scout_cd <= 0.0:
		_dispatch_scouts(available, aircraft)
		return
	if ai.style == Style.RAID and ai._attack_cd <= 0 and available.size() >= 4 and intel.threat == Vector2.ZERO and intel.objective != Vector2.ZERO:
		_feint_or_raid(available, intel.home, intel.objective)
	_launch_attack_wave(intel, forces)

# Only shell a contested crossing with an alternate span and no friendly traffic.
func _interdict_bridge(troops: Array[Unit]) -> void:
	var w: BattleWorld = ai.world_ref
	var map := w.battle_map
	if ai.denied_bridge >= 0:
		var active := map.get_bridge_by_id(ai.denied_bridge)
		if active.is_empty():
			ai.denied_bridge = -1
			return
		if not active.intact or w.elapsed_time >= ai.denial_until or _friendly_traffic(active):
			for u in troops:
				if u.order_mode == Unit.OrderMode.ATTACK_GROUND and u.target_pos == active.center: u.order_stop()
			if w.elapsed_time >= ai.denial_until: ai.denied_bridge = -1
		return
	if ai.difficulty == "easy" or ai.style not in [Style.DEFEND, Style.RAID, Style.TECH]: return
	for ally: SkirmishAI in w.commanders.values():
		if ally.denied_bridge >= 0 and w.elapsed_time < ally.denial_until and w.allied(ai.team, ally.team): return
	if map.bridges.filter(func(b): return b.intact).size() < 2: return
	for bridge in map.bridges:
		if not bridge.intact: continue
		var traffic := 0
		for enemy in ai._contacts:
			if not enemy is Unit or enemy.is_air or enemy._is_naval: continue
			if enemy.position.distance_squared_to(bridge.center) < 180 ** 2:
				traffic += 3 if enemy.can_harvest else 1
		if traffic < 3 or _friendly_traffic(bridge): continue
		var sent := 0
		for u in troops:
			if u.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD] or u.is_air or u._is_naval or u.can_harvest: continue
			var weapon := u.get_active_weapon()
			if not GameData.can_force_fire(weapon) or weapon.damage_type not in ["siege", "cannon", "rocket"]: continue
			if u.position.distance_to(bridge.center) > u._aw_range + 350 or not u.can_travel_to(bridge.center): continue
			u.issue(Unit.OrderMode.ATTACK_GROUND, bridge.center)
			sent += 1
			if sent == 3: break
		if sent > 0:
			ai.denied_bridge = bridge.id
			ai.denial_until = w.elapsed_time + 28
			return

func _friendly_traffic(bridge: Dictionary) -> bool:
	var w: BattleWorld = ai.world_ref
	for u: Unit in w.nearby_units(bridge.center, 260):
		if not u.is_air and w.allied(ai.team, u.team) and (u.position.distance_squared_to(bridge.center) < 110 ** 2 or w.battle_map.world_to_cell(u.position) in bridge.cells):
			return true
	return false

# Store only a rendezvous time and a scouted position. Reacquire live targets at each stage.
func _stage_assault(intel: Dictionary, forces: Dictionary) -> bool:
	var w: BattleWorld = ai.world_ref
	var available: Array[Unit] = forces.available
	if ai._assault.is_empty():
		if available.size() < 3 or ai._crossing.get("outbound", false): return false
		var point: Vector2 = intel.objective
		var start := w.elapsed_time
		var joint := false
		for ally: SkirmishAI in w.commanders.values():
			if ally == ai or not w.allied(ai.team, ally.team) or ally._assault.is_empty(): continue
			if not can_reach(available[0], ally._assault.point): continue
			point = ally._assault.point
			start = ally._assault.start
			joint = true
			break
		if not joint:
			if not intel.primary is Building or available.size() < maxi(ai._wave_threshold, _assault_size(forces)): return false
			if not _fortified(point) and intel.primary.entity_id not in _SUPERWEAPONS: return false
		ai._assault = {"point":point, "start":start, "stage":0}
		for scout in available:
			if scout.entity_id in GameData.UAVS:
				scout.order_attack_move(point)
				break
	var plan := ai._assault
	var age: float = w.elapsed_time - plan.start
	if age < 3.0: return true
	if (plan.stage == 1 and age < 6.0) or (plan.stage == 2 and age < 9.0): return true
	var target: Building
	var perimeter: Building
	var air_target: Building
	for site in ai._contacts:
		if not site is Building or site.position.distance_squared_to(plan.point) > 430 ** 2: continue
		if site.position == plan.point: target = site
		if site._has_weapon and (perimeter == null or site.position.distance_squared_to(intel.home) < perimeter.position.distance_squared_to(intel.home)): perimeter = site
		if (site._has_weapon and site.def_data.weapon.get("can_hit_air", false)) or (air_target == null and site.entity_id in ["power_plant", "nuclear_reactor"]): air_target = site
	if plan.stage == 0:
		plan.stage = 1
		for gun in available:
			if gun.entity_id in ["weishi", "prism_tank", "v3_launcher", "type11"] and can_reach(gun, plan.point):
				if perimeter != null: gun.order_attack(perimeter)
				else: gun.order_attack_move(plan.point)
		# The lead commander keeps the armor together when a partner can draw fire.
		var lead := ai.team
		var partners := 0
		for ally: SkirmishAI in w.commanders.values():
			if not w.allied(ai.team, ally.team) or ally._assault.get("point") != plan.point: continue
			lead = mini(lead, ally.team)
			partners += 1
		if partners < 2 or ai.team != lead: _feint_or_raid(available, intel.home, plan.point)
		return true
	if plan.stage == 1:
		plan.stage = 2
		if air_target == null: air_target = target
		for wing: Unit in forces.aircraft:
			if air_target != null and wing.can_target(air_target) and _in_sortie_range(wing, air_target.position): wing.order_attack(air_target)
		return true
	intel.objective = plan.point
	intel.primary = target
	intel.secondary = null
	intel.air_primary = target
	intel.coordinated = true
	ai._assault.clear()
	_launch_attack_wave(intel, forces)
	_dispatch_air_and_drops(w.get_team_buildings(ai.team), forces.aircraft, intel)
	return true

func _feint_or_raid(available: Array[Unit], home: Vector2, point: Vector2) -> void:
	var raider: Unit
	for u in available:
		if u.is_air or u.is_infantry or u.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD] or u._aw_range >= 280: continue
		if raider == null or u.move_speed > raider.move_speed: raider = u
	if raider == null: return
	var target: EntityBase
	var best := -INF
	for site in ai._contacts:
		if site.entity_id not in ["harvester", "refinery", "power_plant", "nuclear_reactor"] or not raider.can_target(site): continue
		var score := objective_value(site) - raider.position.distance_to(site.position) * 0.25
		if score > best and not _fortified(site.position) and can_reach(raider, site.position):
			target = site
			best = score
	if target:
		raider.order_attack(target)
		available.erase(raider)
		return
	# Patrol the route to an exposed expansion if its miners have not been spotted.
	var map: BattleMap = ai.world_ref.battle_map
	for field in map.ore_spawners:
		var mine := map.cell_to_world(field)
		if mine.distance_to(point) > 620 or _fortified(mine) or not raider.can_travel_to(mine): continue
		var road := mine.move_toward(point, 150.0)
		if not raider.can_travel_to(road): continue
		raider.issue(Unit.OrderMode.MOVE, mine)
		raider.issue(Unit.OrderMode.PATROL, road, true)
		available.erase(raider)
		return
	var side := home.direction_to(point).orthogonal() * (1 if ai.failed_waves % 2 == 0 else -1)
	var diversion := point - side * 310.0 + point.direction_to(home) * 150.0
	if raider.can_travel_to(diversion):
		raider.issue(Unit.OrderMode.ATTACK_MOVE, diversion)
		raider.issue(Unit.OrderMode.MOVE, raider.position, true)
		available.erase(raider)

func _regroup_survivors(troops: Array[Unit], home: Vector2) -> void:
	if ai._offensive.is_empty(): return
	var w: BattleWorld = ai.world_ref
	var wave := ai._offensive
	var age: float = w.elapsed_time - wave.start
	if age < 3.0: return
	var survivors: Array[Unit] = []
	for u in troops:
		if u.offensive_start == wave.start: survivors.append(u)
	if survivors.size() * 2 > wave.size_sent:
		if age > 45.0:
			var stalled := ai._contacts.any(func(e): return e is Building and e.position == wave.point and e.get_hp_ratio() >= 0.75)
			ai.failed_waves = ai.failed_waves + 1 if stalled else 0
			if stalled and ai.difficulty != "easy":
				var side := _flank(home, wave.point)
				for unit in survivors:
					if side == Vector2.ZERO or unit._aw_range >= 280 or unit.order_mode not in [Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.ATTACK_TARGET]: continue
					if not unit.can_travel_to(side): continue
					unit.issue(Unit.OrderMode.MOVE, side)
					unit.issue(Unit.OrderMode.ATTACK_MOVE, wave.point, true)
			ai._offensive.clear()
		return
	if survivors.is_empty() or w.elapsed_time > 2400.0:
		ai.failed_waves += 1
		ai._offensive.clear()
		return
	var opponents := 0
	for contact in ai._contacts:
		if contact is Unit and contact._aw_valid and contact.position.distance_squared_to(wave.point) < 160000.0: opponents += 1
	if opponents <= survivors.size() and survivors.size() * 3 > wave.size_sent and age <= 45.0: return
	ai.failed_waves += 1
	for unit in survivors:
		if unit.order_mode not in [Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.ATTACK_TARGET, Unit.OrderMode.FOLLOW]: continue
		var bay := w.find_first_building(ai.team, "hospital" if unit.is_infantry else "service")
		if bay != null and EntityBase.Logistics.can_service(bay, unit) and EntityBase.Logistics.service_point(bay, unit) != Vector2.INF:
			unit.issue(Unit.OrderMode.SEEK_SERVICE, bay)
		else:
			var regroup := w.battle_map.approach_point(unit.position, home, 128.0)
			if regroup != Vector2.INF: unit.issue(Unit.OrderMode.MOVE, regroup)
	ai._attack_cd = 14.0
	ai._offensive.clear()

func _collect_defense_sites(bases: Array[Building]) -> Dictionary:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var home: Vector2 = bases[0].position
	var threat := Vector2.ZERO
	var protected_site := home
	var sites: Array[Building] = []
	for b: Building in bases:
		if _KEY_SITES.has(b.entity_id) or b.entity_id in GameData.POWER_COOLDOWNS or b.entity_id == "tech_center":
			sites.append(b)
		if b.entity_id == "sensor" and threat == Vector2.ZERO:
			var alerts: Dictionary = w.incoming_orders(b)
			if not alerts.is_empty():
				threat = w.battle_map.cell_to_world(alerts.keys()[0])
				protected_site = b.position
	if sites.is_empty(): sites.append(bases[0])
	var my_side: int = w.team_side(t)
	var allied_yards: Array[Building] = []
	for ot: int in w._buildings_by_team:
		if ot == t or w.team_side(ot) != my_side: continue
		for b: Building in w._buildings_by_team[ot]:
			if b.is_alive and (b.entity_id == "con_yard" or b.entity_id in GameData.POWER_COOLDOWNS):
				if ai.coalition_enemy and home.distance_squared_to(b.position) > 1600 ** 2: continue
				allied_yards.append(b)
	return {"home": home, "threat": threat, "protected_site": protected_site, "sites": sites, "allied_yards": allied_yards}

func _find_sample_ground(troops: Array[Unit]) -> Unit:
	for u in troops:
		if not u.can_harvest and not u._is_naval and not u._is_air_def and not u.get_active_weapon().is_empty():
			return u
	return null

func _assess_threats_and_targets(bases: Array[Building], troops: Array[Unit]) -> Dictionary:
	var ctx := _collect_defense_sites(bases)
	var home: Vector2 = ctx.home
	var threat: Vector2 = ctx.threat
	var protected_site: Vector2 = ctx.protected_site
	var sites: Array[Building] = ctx.sites
	var allied_yards: Array[Building] = ctx.allied_yards
	var site_threat_r2 := 520.0 * 520.0
	var threat_distance := site_threat_r2
	var ally_threat_r2 := 380.0 * 380.0
	var attacker: Unit
	var raiders := 0
	var ally_attacker: Unit
	var primary: EntityBase
	var best := -INF
	var secondary: EntityBase
	var secondary_value := -INF
	var air_primary: EntityBase
	var best_air := -INF
	var sample_ground := _find_sample_ground(troops)
	var landed: Unit
	if not ai._crossing.is_empty() and sample_ground != null and not can_reach(sample_ground, ai._crossing.landing):
		for u in troops:
			if not u._is_naval and not u._is_air_def and not u.get_active_weapon().is_empty() and can_reach(u, ai._crossing.landing):
				landed = u
				break
	for target in ai._contacts:
		if target.entity_id == "wall": continue
		var tpos: Vector2 = target.position
		if target is Unit and (not target.get_active_weapon().is_empty() or target.can_capture or target.entity_id == "spy"):
			var near_any_site := false
			for site: Building in sites:
				var d := site.position.distance_squared_to(tpos)
				if d >= site_threat_r2: continue
				near_any_site = true
				if site.entity_id in GameData.POWER_COOLDOWNS: d *= 0.36
				elif site.entity_id in ["con_yard", "nuclear_reactor", "tech_center"]: d *= 0.68
				if d >= threat_distance: continue
				threat_distance = d
				threat = tpos
				protected_site = site.position
				attacker = target
			if near_any_site: raiders += 1
			for yard in allied_yards:
				if yard.position.distance_squared_to(tpos) < ally_threat_r2:
					ally_attacker = target
					break
		if ai.world_ref.elapsed_time > 900.0 and target is Building and target.def_data.tab == "neutral": continue
		var value := objective_value(target) - home.distance_to(tpos) * 0.1
		if ai.coalition_enemy and target.team == GameData.Team.PLAYER and (target is Building or target.can_harvest or target.entity_id == "mcv"):
			value += 900.0
		if value > best_air:
			var air_value := value
			if ai.difficulty != "easy" and (target is Building or target.can_harvest):
				air_value -= _air_cover(tpos) * (1550.0 if ai.style == Style.AIR else 1050.0)
			if air_value > best_air:
				best_air = air_value
				air_primary = target
		if value <= secondary_value:
			continue
		if sample_ground != null and not can_reach(sample_ground, tpos):
			# The first ground unit can be on the opposite shore from the landing force.
			if landed == null or not target is Building or target.team != ai._crossing.enemy or not can_reach(landed, tpos): continue
		if value > best:
			secondary = primary
			secondary_value = best
			best = value
			primary = target
		elif value > secondary_value:
			secondary = target
			secondary_value = value
	var objective := _pick_primary_objective(primary, sample_ground)
	return {
		"home": home, "threat": threat, "protected_site": protected_site, "site_threat_r2": site_threat_r2,
		"attacker": attacker, "raiders": raiders, "ally_attacker": ally_attacker,
		"primary": primary, "secondary": secondary, "secondary_value": secondary_value,
		"air_primary": air_primary, "objective": objective,
	}

func _pick_primary_objective(primary: EntityBase, sample_ground: Unit) -> Vector2:
	if primary != null:
		ai._last_seen = primary.position
		ai._memory_time = 45.0
		return primary.position
	if ai._memory_time > 0.0 and (sample_ground == null or can_reach(sample_ground, ai._last_seen)):
		return ai._last_seen
	return Vector2.ZERO

func _classify_troops(troops: Array[Unit], intel: Dictionary) -> Dictionary:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var home: Vector2 = intel.home
	var threat: Vector2 = intel.threat
	var protected_site: Vector2 = intel.protected_site
	var site_threat_r2: float = intel.site_threat_r2
	var attacker: Unit = intel.attacker
	var available: Array[Unit] = []
	var wounded_home: Array[Unit] = []
	var advance: Unit
	var active_armor: Array[Unit] = []
	var aircraft: Array[Unit] = []
	var reserved := reserved_vehicles(troops)
	ai._naval.coordinate_fleet(troops)
	var service_bay: Building = w.find_first_building(t, "service")
	var hospital_site: Building = w.find_first_building(t, "hospital")
	var harv_count := 0
	var defenders := 0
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
			if _handle_wounded_unit(u, home, hospital_site, service_bay): wounded_home.append(u)
			continue
		if u._is_desolator and _handle_desolator_deploy(u): continue
		if attacker != null and defenders < intel.raiders * 2 and (om == Unit.OrderMode.ATTACK_MOVE or om == Unit.OrderMode.PATROL) and u.position.distance_squared_to(protected_site) <= site_threat_r2:
			if u.can_target(attacker) and can_reach(u, threat):
				defenders += 1
				if u.target_pos != threat: u.order_attack_move(threat)
				continue
		# A new structure or a lost bridge may have cut off the previous objective.
		if om == Unit.OrderMode.ATTACK_MOVE and u.path.is_empty() and u.target_entity == null and not can_reach(u, u.target_pos):
			u.order_stop()
			om = Unit.OrderMode.IDLE
		if om == Unit.OrderMode.IDLE or om == Unit.OrderMode.GUARD: available.append(u)
		elif om == Unit.OrderMode.ATTACK_MOVE or om == Unit.OrderMode.ATTACK_TARGET:
			if om == Unit.OrderMode.ATTACK_MOVE: advance = u
			if not u.is_infantry and not u.is_air and u.iron_curtain_timer <= 0.0: active_armor.append(u)
	intel.defenders = defenders
	return {"available": available, "wounded_home": wounded_home, "advance": advance, "active_armor": active_armor, "aircraft": aircraft, "harv_count": harv_count}

func _handle_wounded_unit(u: Unit, home: Vector2, hospital_site: Building, service_bay: Building) -> bool:
	var clinic: Building = hospital_site if u.is_infantry else service_bay
	if clinic != null and clinic.is_alive and u.position.distance_squared_to(home) <= 44100.0:
		var svc_pt: Vector2 = EntityBase.Logistics.service_point(clinic, u)
		if svc_pt != Vector2.INF:
			u.issue(Unit.OrderMode.SEEK_SERVICE, clinic)
			return false
	if u.order_mode != Unit.OrderMode.MOVE and u.position.distance_squared_to(home) > 44100.0:
		var retreat: Vector2 = ai.world_ref.battle_map.approach_point(u.position, home, 3.0 * GameData.TILE_SIZE)
		if retreat != Vector2.INF: u.order_move(retreat)
	elif u.position.distance_squared_to(home) <= 44100.0:
		return true
	return false

func _handle_desolator_deploy(u: Unit) -> bool:
	var close_enemies := 0
	var splash: float = float(u.def_data.weapon.splash)
	var splash2 := splash * splash
	for contact in ai._contacts:
		if contact is Unit and contact.is_alive and not contact.is_air and not contact._is_naval and u.position.distance_squared_to(contact.position) <= splash2:
			close_enemies += 1
	var hold := close_enemies >= 2
	if u.deployed != hold: u.trigger_deploy()
	return hold

func _try_offensive_iron_curtain(active_armor: Array[Unit]) -> void:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	if not w.power_ready(t, "iron_curtain") or active_armor.is_empty() or ai._contacts.is_empty():
		return
	var best_ic_pos := Vector2.ZERO
	var best_ic_count := 0
	var engage_r2 := 260.0 * 260.0
	for u in active_armor:
		var engaged := false
		for c in ai._contacts:
			if u.position.distance_squared_to(c.position) <= engage_r2:
				engaged = true
				break
		if not engaged: continue
		var count := 0
		for ally_v in active_armor:
			if u.position.distance_squared_to(ally_v.position) <= 140.0 * 140.0:
				count += 1
		if count > best_ic_count:
			best_ic_count = count
			best_ic_pos = u.position
	if best_ic_count >= 2 or (best_ic_count == 1 and w.elapsed_time > 180.0):
		w.fire_power(t, "iron_curtain", best_ic_pos)

func _resolve_known_base_objective(home: Vector2, available: Array[Unit], aircraft: Array[Unit]) -> Vector2:
	var objective := Vector2.ZERO
	var nearest := INF
	for pos: Vector2 in ai._known_bases:
		var distance := home.distance_squared_to(pos)
		if distance >= nearest: continue
		var reachable := aircraft.any(func(wing: Unit): return _in_sortie_range(wing, pos))
		if not reachable:
			for u in available:
				if can_reach(u, pos):
					reachable = true
					break
		if not reachable: continue
		objective = pos
		nearest = distance
	return objective

func _air_cover(point: Vector2) -> int:
	var count := 0
	for battery in ai.air_defenses:
		if point.distance_squared_to(Vector2(battery.x, battery.y)) <= battery.z * battery.z:
			count += 1
			if count == 3: break
	return count

func _in_sortie_range(wing: Unit, point: Vector2) -> bool:
	var required := wing.position.distance_to(point) + point.distance_to(wing.parking_position())
	return required < wing.fuel * wing.move_speed

func _fortified(point: Vector2) -> bool:
	var count := 0
	for tower in ai.defenses:
		if tower.position.distance_squared_to(point) < 430 ** 2: count += 1
	return count >= 3

func _flank(home: Vector2, point: Vector2) -> Vector2:
	var map: BattleMap = ai.world_ref.battle_map
	var axis := home.direction_to(point)
	var side := 1 if ai.failed_waves % 2 == 0 else -1
	for signum in [side, -side]:
		var goal: Vector2 = point + axis * 90 + axis.orthogonal() * (340 * signum)
		if not map.in_bounds(map.world_to_cell(goal)): continue
		var cell := map.find_nearest_walkable(map.world_to_cell(goal), 4)
		if map.is_walkable_tile(cell): return map.cell_to_world(cell)
	return Vector2.ZERO

func _dispatch_air_and_drops(bases: Array[Building], aircraft: Array[Unit], intel: Dictionary) -> void:
	var w: BattleWorld = ai.world_ref
	var threat: Vector2 = intel.threat
	var attacker: Unit = intel.attacker
	var ally_attacker: Unit = intel.ally_attacker
	var air_primary: EntityBase = intel.air_primary
	var primary: EntityBase = intel.primary
	var objective: Vector2 = intel.objective
	var air_objective := air_primary.position if air_primary != null else objective
	var destination := threat if threat != Vector2.ZERO else (ally_attacker.position if ally_attacker != null else air_objective)
	var air_mission: EntityBase = attacker if threat != Vector2.ZERO else (ally_attacker if ally_attacker != null else (air_primary if air_primary != null else primary))
	var crossing := ai._crossing
	if threat == Vector2.ZERO and ally_attacker == null and crossing.get("outbound", false) and not crossing.get("blocked", false) and not crossing.get("returning", false):
		destination = crossing.landing
		air_mission = null
		for contact in ai._contacts:
			if contact.position.distance_squared_to(crossing.landing) > 420.0 * 420.0 or (contact is Unit and contact.is_air): continue
			if air_mission == null or objective_value(contact) > objective_value(air_mission): air_mission = contact
		if air_mission != null: destination = air_mission.position
	if destination == Vector2.ZERO:
		return
	for site: Building in bases:
		if not site.drop_ready(): continue
		var map: BattleMap = w.battle_map
		var drop := destination
		if threat == Vector2.ZERO and _fortified(destination):
			var rear := _flank(intel.home, destination)
			if rear != Vector2.ZERO: drop = rear
		var cell := map.find_nearest_walkable(map.world_to_cell(drop))
		var capture: Building
		if threat == Vector2.ZERO and ally_attacker == null and ai.difficulty != "easy" and not _fortified(destination):
			for building in ai._contacts:
				if building is Building and building.entity_id in _PROD_CAP and building.position.distance_to(destination) < 160:
					capture = building
					cell = map.find_nearest_walkable(map.world_to_cell(building.position))
					break
		w.production.launch_airdrop(site, map.cell_to_world(cell), capture)
	var strike: bool = threat == Vector2.ZERO and ally_attacker == null and ai.difficulty != "easy" and air_mission is Building and not crossing.get("outbound", false)
	if strike:
		var cover := _air_cover(destination)
		if cover >= 2 and aircraft.size() <= cover: return
		if cover == 0 and aircraft.size() == 1 and ai.style == Style.AIR and w.get_queue_size(ai.team, "air") > 0: return
	for i in range(aircraft.size() - 1, -1, -1):
		var wing := aircraft[i]
		if not _in_sortie_range(wing, destination): continue
		if air_mission == null or wing.can_target(air_mission):
			if (strike or wing.entity_id == "j20" or ai.style == Style.AIR) and air_mission != null:
				wing.order_attack(air_mission)
			else:
				wing.order_attack_move(destination)
			aircraft.remove_at(i)

func _defend_base(intel: Dictionary, available: Array[Unit], wounded_home: Array[Unit]) -> Dictionary:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var threat: Vector2 = intel.threat
	var attacker: Unit = intel.attacker
	var raiders: int = intel.raiders
	var protected_site: Vector2 = intel.protected_site
	var defense_pool: Array[Unit] = available.duplicate()
	defense_pool.append_array(wounded_home)
	defense_pool.sort_custom(func(a: Unit, b: Unit): return a.position.distance_squared_to(threat) < b.position.distance_squared_to(threat))
	var defenders: int = raiders * 2 - intel.defenders if attacker != null else defense_pool.size()
	var committed := {}
	for u in defense_pool:
		if defenders <= 0: break
		if attacker != null and not u.can_target(attacker): continue
		if can_reach(u, threat):
			u.order_attack_move(threat)
			committed[u] = true
			defenders -= 1
	w.fire_power(t, "iron_curtain", protected_site)
	if attacker == null or (raiders >= 3 and defenders > 0):
		return {"stop": true, "available": available}
	var leftovers: Array[Unit] = []
	for u in available:
		if not committed.has(u):
			leftovers.append(u)
	return {"stop": leftovers.size() < 2, "available": leftovers}

func _reinforce_ally(ally_attacker: Unit, available: Array[Unit]) -> Array[Unit]:
	var w: BattleWorld = ai.world_ref
	var needed := 2
	for enemy in ai._contacts:
		if enemy != ally_attacker and enemy is Unit and enemy._aw_valid and enemy.position.distance_squared_to(ally_attacker.position) < 320 ** 2: needed += 2
	# Count allies already committed, including relief columns still in transit.
	for team in w.team_state:
		if not w.allied(team, ai.team): continue
		for u in w._team_units_ref(team):
			if u._is_air_def or u._is_naval or not u.can_target(ally_attacker): continue
			if u.target_entity == ally_attacker or (u.order_mode == Unit.OrderMode.ATTACK_MOVE and u.target_pos.distance_squared_to(ally_attacker.position) < 160 ** 2):
				needed -= 1
				if needed <= 0: return available
	var reinforcements := mini(needed, mini(5 if ai.style == Style.DEFEND else 3, available.size() / 2))
	available.sort_custom(func(a,b): return a.position.distance_squared_to(ally_attacker.position) < b.position.distance_squared_to(ally_attacker.position))
	var remaining_avail: Array[Unit] = []
	for u in available:
		if reinforcements > 0 and u.can_target(ally_attacker) and can_reach(u, ally_attacker.position):
			u.order_attack_move(ally_attacker.position)
			reinforcements -= 1
		else:
			remaining_avail.append(u)
	return remaining_avail

func send_support(point: Vector2, candidates: Array[Unit], joint_attack := false) -> int:
	var ready: Array[Unit] = []
	for unit in candidates:
		if unit.can_harvest or unit.get_hp_ratio() < 0.5 or unit.get_active_weapon().is_empty(): continue
		if (unit._is_wing and not unit.ready_for_orders()) or unit.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD]: continue
		var reachable := can_reach(unit, point) if joint_attack else unit.can_travel_to(point)
		if reachable: ready.append(unit)
	ready.sort_custom(func(a,b): return a.position.distance_squared_to(point) < b.position.distance_squared_to(point))
	var sent := mini(10, ready.size() * 3 / 4) if joint_attack else mini(6, ready.size() / 2)
	for i in sent: ready[i].order_attack_move(point)
	return sent

func _dispatch_scouts(available: Array[Unit], aircraft: Array[Unit]) -> void:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var destinations: Array[Vector2i] = []
	for team_idx in w.team_state:
		if not w.allied(team_idx, t) and w.remaining_bases(team_idx) > 0: destinations.append(w.spawn_points[team_idx])
	if destinations.is_empty(): return
	# Once the original bases have been checked, search for expansions.
	var map: BattleMap = w.battle_map
	if w.elapsed_time > 120.0:
		if w.elapsed_time > 900.0:
			# Sweep around former yards first, including the edges hidden by shroud.
			for spawn in destinations.duplicate():
				for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
					var edge: Vector2i = spawn + offset * 8
					if map.in_bounds(edge): destinations.append(edge)
		destinations.append_array(map.ore_spawners)
		for y in range(5, map.side, 10):
			for x in range(5, map.side, 10):
				destinations.append(Vector2i(x, y))
	ai._scout_cd = 4.0 if ai.hard or ai.style in [Style.AIR, Style.RAID] else (18.0 if ai.difficulty == "easy" else 8.0)
	var air_scouts := mini(aircraft.size(), 3 if w.elapsed_time > 600.0 else 1)
	var scouts := mini(1, available.size())
	if w.elapsed_time > 900:
		scouts = mini(available.size(), maxi(4, available.size() / ai._wave_threshold))
		available.sort_custom(func(a: Unit, b: Unit): return a._is_air_def and not b._is_air_def)
	elif w.elapsed_time > 120 and available.size() >= ai._wave_threshold:
		scouts = mini(3, available.size() / 2)
	for u in available:
		if u.entity_id in GameData.UAVS:
			available.erase(u)
			available.push_front(u)
			break
	for i in air_scouts + scouts:
		var scout := aircraft[i] if i < air_scouts else available[i - air_scouts]
		var limit := ai._scout_index + destinations.size()
		while ai._scout_index < limit:
			var cell := destinations[ai._scout_index % destinations.size()]
			ai._scout_index += 1
			if not scout._is_air_def: cell = map.find_nearest_walkable(cell)
			var dest := map.cell_to_world(cell)
			if scout._is_wing and (not _in_sortie_range(scout, dest) or (ai.difficulty != "easy" and _air_cover(dest) >= 2)): continue
			if can_reach(scout, dest):
				scout.order_attack_move(dest)
				break

func _assault_size(forces: Dictionary) -> int:
	var w: BattleWorld = ai.world_ref
	if ai.difficulty == "easy" or ai.style in [Style.RAID, Style.RUSH] or not ai._crossing.is_empty(): return 0
	if forces.harv_count < 3 or w.elapsed_time < 120.0 or w.elapsed_time >= 900.0: return 0
	if w.get_queue_size(ai.team, "vehicle") == 0 and w.get_queue_size(ai.team, "infantry") == 0: return 0
	var resistance := 2 if ai.failed_waves >= 2 or ai.remembered_count("fort", 0) >= 3 else 0
	return mini(12, ai._wave_threshold + forces.harv_count / 2 + resistance)

func _launch_attack_wave(intel: Dictionary, forces: Dictionary) -> void:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var objective: Vector2 = intel.objective
	if ai._attack_cd > 0.0 or objective == Vector2.ZERO: return
	var available: Array[Unit] = forces.available
	var advance: Unit = forces.advance
	var harv_count: int = forces.harv_count
	var primary: EntityBase = intel.primary
	var secondary: EntityBase = intel.secondary
	var secondary_value: float = intel.secondary_value
	var late_wave: int = maxi(4 if ai.difficulty == "easy" else 6, ai._wave_threshold)
	var needed: int = 2 if advance != null else (late_wave if w.elapsed_time > 240.0 else ai._wave_threshold)
	if w.elapsed_time > 360.0: needed = mini(needed, 3)
	if w.elapsed_time > 900.0:
		# Regroup while replacements are available, but never strand the last assault.
		needed = 3 if advance == null and w.get_queue_size(t, "vehicle") > 0 and w.elapsed_time < 2400 else 1
	var raid: bool = primary is Unit and primary.can_harvest
	if raid: needed = mini(needed, 3)
	var coordinated: bool = intel.get("coordinated", false)
	if ai.strategy == SkirmishAI.Strategy.COMMIT: needed = mini(needed, 3)
	if not raid and (primary == null or primary is Building):
		var group := _assault_size(forces)
		if advance != null and ai.failed_waves < 2: group = mini(group, 4)
		needed = maxi(needed, group)
	if coordinated: needed = 1
	if w.elapsed_time > 120.0 and harv_count == 0: needed = 1
	if available.size() < needed: return
	if primary != null:
		var filtered: Array[Unit] = []
		for u in available:
			if u.can_target(primary) or (secondary != null and u.can_target(secondary)) or u.entity_id in ["hq9", "flak_trooper"]:
				filtered.append(u)
		available = filtered
		if available.size() < needed: return
	if (ai.style == Style.DEFEND or ai.strategy == SkirmishAI.Strategy.EXPAND) and ai.strategy != SkirmishAI.Strategy.COMMIT and w.elapsed_time < 900.0 and available.size() > needed:
		available.sort_custom(func(a, b): return a.position.distance_squared_to(intel.home) > b.position.distance_squared_to(intel.home))
		available = available.slice(0, maxi(needed, available.size() - 2))
	var main_force: Array[Unit] = []
	var flank := 0
	var siege := w.elapsed_time > 900.0 and available.size() >= ai._wave_threshold and (primary == null or primary is Building)
	if not raid and (not siege or ai.ahead) and ai.difficulty != "easy" and secondary != null and secondary_value >= (700.0 if ai.ahead else 1000.0) and secondary.position.distance_squared_to(objective) > 9216.0 and available.size() >= (5 if ai.ahead else ai._wave_threshold):
		flank = available.size() / 3
		available.sort_custom(func(a: Unit, b: Unit): return a.position.distance_squared_to(secondary.position) < b.position.distance_squared_to(secondary.position))
	var sent := 0
	if raid or ai.style == Style.RAID:
		available.sort_custom(func(a, b): return a.move_speed > b.move_speed)
		if raid: available = available.slice(0, 3)
	for u in available:
		if flank > 0 and u.can_target(secondary) and can_reach(u, secondary.position):
			var side := (secondary.position - objective).normalized()
			var approach := secondary.position + side * 128.0
			if w.battle_map.in_bounds(w.battle_map.world_to_cell(approach)) and u.can_travel_to(approach):
				u.issue(Unit.OrderMode.MOVE, approach)
				u.issue(Unit.OrderMode.ATTACK_MOVE, secondary.position, true)
			else: u.order_attack_move(secondary.position)
			u.offensive_start = w.elapsed_time
			flank -= 1
			sent += 1
		elif primary == null or u.can_target(primary) or u.entity_id in ["hq9", "flak_trooper"]:
			main_force.append(u)
	if not main_force.is_empty() and w.power_ready(t, "chronosphere"):
		var chrono_squad: Array[Unit] = []
		for u in main_force:
			if not u.is_infantry and not u.is_air:
				chrono_squad.append(u)
		if chrono_squad.size() >= 3 or (chrono_squad.size() >= 2 and w.elapsed_time > 240.0):
			w.fire_power(t, "chronosphere", objective, chrono_squad)
	var focus := primary != null and (primary.entity_id in ["harvester", "mcv", "power_plant", "nuclear_reactor"] or primary.entity_id in _SUPERWEAPONS)
	var spearhead: Unit
	var pace := 0.0
	for armor in main_force:
		if not armor.entity_id in ["type99", "grizzly_tank", "rhino_tank", "apocalypse_tank"]: continue
		if ai.style == Style.ARMOR: pace = armor.move_speed if pace == 0 else minf(pace, armor.move_speed)
		if spearhead == null or armor.position.distance_squared_to(objective) < spearhead.position.distance_squared_to(objective):
			spearhead = armor
	var detour := Vector2.ZERO
	if ai.difficulty != "easy" and (ai.failed_waves >= 2 or _fortified(objective) or ai.style == Style.RAID):
		detour = _flank(intel.home, objective)
	for u in main_force:
		if not can_reach(u, objective): continue
		var escort := ai.difficulty != "easy" and (not focus or coordinated) and u.entity_id in ["hq9", "flak_track", "ifv", "flak_trooper"]
		if spearhead != null and (escort or (coordinated and u.is_infantry)):
			u.issue(Unit.OrderMode.FOLLOW, spearhead)
		elif detour != Vector2.ZERO and u._aw_range < 280 and not u.is_air and u.can_travel_to(detour):
			u.issue(Unit.OrderMode.MOVE, detour, false, pace)
			if focus and u.can_target(primary): u.issue(Unit.OrderMode.ATTACK_TARGET, primary, true)
			else: u.issue(Unit.OrderMode.ATTACK_MOVE, objective, true, pace)
		elif primary != null and u.can_target(primary) and ai.difficulty != "easy" and (focus or u.position.distance_to(objective) < 320.0 or u.entity_id in ["weishi", "v3_launcher", "prism_tank"]):
			u.issue(Unit.OrderMode.ATTACK_TARGET, primary)
		else: u.issue(Unit.OrderMode.ATTACK_MOVE, objective, false, pace)
		u.offensive_start = w.elapsed_time
		sent += 1
	if coordinated and spearhead != null and spearhead.offensive_start == w.elapsed_time:
		_send_support_units(spearhead, primary, objective, detour)
	if sent > 0:
		if sent >= 4 and ai._offensive.is_empty():
			ai._offensive = {"point":objective, "start":w.elapsed_time, "size_sent":sent}
		var base_cd := 22.0 if ai.difficulty == "easy" else (8.0 if ai.difficulty == "normal" else 5.0)
		ai._attack_cd = base_cd * SkirmishAI.WAVE_DELAY[ai.style]
		if w.elapsed_time > 900.0: ai._attack_cd *= 0.25 if sent >= ai._wave_threshold else 0.5

func _send_support_units(spearhead: Unit, primary: EntityBase, objective: Vector2, detour: Vector2) -> void:
	var capture := primary as Building
	if capture == null or (capture.entity_id not in _PROD_CAP and capture.entity_id not in _SUPERWEAPONS):
		capture = null
		for site in ai._contacts:
			if site is Building and site.entity_id in _PROD_CAP and site.position.distance_to(objective) <= 430:
				capture = site
				break
	for helper in ai.world_ref._team_units_ref(ai.team):
		if helper.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD] or helper.is_parachuting(): continue
		if helper.is_repair_vehicle(): helper.issue(Unit.OrderMode.FOLLOW, spearhead)
		elif helper.can_capture and capture != null and can_reach(helper, capture.position):
			if detour != Vector2.ZERO and helper.can_travel_to(detour): helper.issue(Unit.OrderMode.MOVE, detour)
			helper.issue(Unit.OrderMode.ATTACK_TARGET, capture, true)
			capture = null

func spy_target(origin: Vector2) -> Building:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var nearest: Building
	var best := INF
	var best_priority := -1
	for site in ai._contacts:
		if not site is Building or not w.can_infiltrate(t, site): continue
		var priority := 0
		if site.entity_id == "tech_center": priority = 1
		if site.entity_id in _SUPERWEAPONS: priority = 2
		var dist := origin.distance_squared_to(site.position)
		if priority < best_priority or (priority == best_priority and dist >= best): continue
		if w.battle_map.approach_point(origin, site.position, site.radius + 26.0) == Vector2.INF: continue
		best_priority = priority
		best = dist
		nearest = site
	return nearest

func capture_target(reserved: Dictionary = {}, engineer: Unit = null) -> Building:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var bases: Array = w._team_buildings_ref(t)
	if bases.is_empty():
		return null
	var home: Vector2 = bases[0].position
	var best: Building = null
	var best_d2: float = 1400.0 * 1400.0
	for b in w._team_buildings_ref(GameData.Team.NEUTRAL):
		if not reserved.has(b) and _NEUTRAL_CAP.has(b.entity_id):
			var d2: float = home.distance_squared_to(b.position)
			if d2 > 1400.0 * 1400.0: continue
			if not w.battle_map.same_land(w.battle_map.world_to_cell(home), b.grid_origin): continue
			if b.entity_id == "oil": d2 *= 0.65
			if d2 < best_d2:
				if engineer != null and w.battle_map.approach_point(engineer.position, b.position, b.radius + 26.0) == Vector2.INF: continue
				best_d2 = d2
				best = b
	var origin := engineer.position if engineer != null else home
	for site in ai._contacts:
		if not site is Building or not site.is_alive or reserved.has(site) or w.allied(t, site.team): continue
		if GameData.POWER_COOLDOWNS.has(site.entity_id):
			if w.has_building_type(t, site.entity_id): continue
		elif site.entity_id in ["tech_center", "radar", "joint_command"]:
			if w.has_tech_requirements(t, [site.entity_id]): continue
		elif _PROD_CAP.has(site.entity_id):
			if w.find_primary_building(t, site.entity_id, site.faction) != null: continue
		else: continue
		var distance := origin.distance_squared_to(site.position)
		if distance >= best_d2: continue
		if w.battle_map.approach_point(origin, site.position, site.radius + 26.0) == Vector2.INF: continue
		best = site
		best_d2 = distance
	return best

func broken_bridge(engineer: Unit = null, reserved: Array = []) -> int:
	var map: BattleMap = ai.world_ref.battle_map
	var closest := -1
	var distance := INF
	for bridge in map.bridges:
		if bridge.intact or bridge.id in reserved: continue
		var denied := false
		for ally: SkirmishAI in ai.world_ref.commanders.values():
			if ally.denied_bridge == bridge.id and ai.world_ref.elapsed_time < ally.denial_until and ai.world_ref.allied(ally.team, ai.team):
				denied = true
				break
		if denied: continue
		if engineer == null: return bridge.id
		var d := engineer.position.distance_squared_to(bridge.center)
		if d < distance and map.approach_point(engineer.position, bridge.center, Unit.BRIDGE_REPAIR_RANGE) != Vector2.INF:
			closest = bridge.id
			distance = d
	return closest

func nearby_shelter(unit: Unit, shelters: Array[Building], occupied: Dictionary) -> Building:
	var best: Building
	var distance := 360.0
	for b in shelters:
		if b.passengers.size() + occupied.get(b, 0) >= b.capacity: continue
		var d := unit.position.distance_to(b.position)
		if d >= distance or EntityBase.Logistics.boarding_point(unit, b) == Vector2.INF: continue
		best = b
		distance = d
	return best

func assign_service(troops: Array[Unit], facilities: Array[Building], reserved: Dictionary) -> bool:
	var helpers: Array[Unit] = []
	var patients: Array[Unit] = []
	var late: bool = ai.world_ref.elapsed_time > 900.0
	for u in troops:
		var om := u.order_mode
		if om == Unit.OrderMode.BOARD or om == Unit.OrderMode.CHARGE or om == Unit.OrderMode.CAPTURE_OR_REPAIR or om == Unit.OrderMode.REPAIR_BRIDGE or om == Unit.OrderMode.SERVICE or om == Unit.OrderMode.SEEK_SERVICE: continue
		if reserved.has(u) or u.entity_id == "ferry": continue
		if u.is_repair_vehicle() and om in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD, Unit.OrderMode.FOLLOW] and u.parasite_team < 0:
			helpers.append(u)
		if not EntityBase.Logistics.needs_service(u): continue
		var attacking := om == Unit.OrderMode.ATTACK_MOVE or om == Unit.OrderMode.ATTACK_TARGET
		var threshold := 0.28 if late and attacking and not u._is_naval else 0.75
		if not u.demolition.is_empty() or u.parasite_team >= 0 or u.get_hp_ratio() < threshold: patients.append(u)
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

func specialist_target(u: Unit, assigned: Dictionary) -> EntityBase:
	var best: EntityBase
	var score := -1.0
	for enemy in ai._contacts:
		if assigned.has(enemy) or not u.can_target(enemy): continue
		var data: Dictionary = GameData.BUILDINGS[enemy.entity_id] if enemy is Building else GameData.UNITS[enemy.entity_id]
		var value := float(data.cost) / (u.position.distance_to(enemy.position) + GameData.TILE_SIZE)
		if value <= score or not can_reach(u, enemy.position): continue
		score = value
		best = enemy
	return best

func manage_specialists() -> void:
	var w: BattleWorld = ai.world_ref
	var t: int = ai.team
	var bridges := []
	var shelters: Array[Building] = []
	var occupied := {}
	for b in w._team_buildings_ref(GameData.Team.NEUTRAL):
		if b.entity_id == "outpost" and b.get_hp_ratio() >= 0.3: shelters.append(b)
	var offline: Array[Building] = []
	var facilities: Array[Building] = []
	var armed: Array[Building] = []
	for b in w.get_team_buildings(t):
		if not b.demolition.is_empty() and b.entity_id != "outpost": armed.append(b)
		if b._is_facility: facilities.append(b)
		if b.entity_id == "tesla_coil" and not b.is_powered(): offline.append(b)
		if b.entity_id == "outpost":
			if b.get_hp_ratio() >= 0.3: shelters.append(b)
			elif not b.passengers.is_empty(): b.activate()
	var troops: Array[Unit] = w.get_team_units(t)
	var reserved := reserved_vehicles(troops)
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
			elif w.allied(friendly.target_entity.team, t): friendly.order_stop()
			else: reserved[friendly.target_entity] = true
	var need_helper := (assign_service(troops, facilities, reserved) or ai._economy.needs_repair_crew(troops)) and not incoming_engineer
	var available := {}
	for u in troops:
		if u.entity_id in GameData.RIFLEMEN and u.order_mode != Unit.OrderMode.BOARD:
			available[u.entity_id] = available.get(u.entity_id, 0) + 1
	for u in troops:
		if u.is_parachuting() or u.controller != null or u.controlled_unit != null or (u.order_mode != Unit.OrderMode.IDLE and u.order_mode != Unit.OrderMode.GUARD): continue
		if u.entity_id == "psion" or u.entity_id == "demolition":
			var target := specialist_target(u, assigned)
			if target != null:
				assigned[target] = true
				u.order_attack(target)
		elif u.entity_id == "spy":
			if u.disguise.is_empty():
				for enemy in ai._contacts:
					if enemy is Unit and u.can_target(enemy):
						u.order_attack(enemy)
						break
			var objective := spy_target(u.position)
			if objective != null and not u.disguise.is_empty(): u.order_attack(objective)
		elif u.entity_id == "guard_dog":
			var yard: Building = w.find_primary_building(t, "con_yard")
			if yard != null and u.position.distance_to(yard.position) > u.sight_range * GameData.TILE_SIZE:
				var post: Vector2 = w.battle_map.approach_point(u.position, yard.position, yard.radius + 64.0)
				if post != Vector2.INF: u.order_move(post)
			elif u.order_mode == Unit.OrderMode.IDLE: u.order_guard()
		elif available.get(u.entity_id, 0) > 3:
			var shelter := nearby_shelter(u, shelters, occupied)
			if shelter == null: continue
			u.issue(Unit.OrderMode.BOARD, shelter)
			occupied[shelter] = occupied.get(shelter, 0) + 1
			available[u.entity_id] -= 1
		elif u.entity_id == "tesla_trooper":
			for tower in offline:
				if not can_reach(u, tower.position): continue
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
					if (car.order_mode != Unit.OrderMode.IDLE and car.order_mode != Unit.OrderMode.GUARD) or w.battle_map.find_path(u.position, car.position).is_empty(): continue
					u.issue(Unit.OrderMode.BOARD, car)
					need_helper = false
					break
				if u.order_mode == Unit.OrderMode.BOARD: continue
			var bridge := broken_bridge(u, bridges)
			if bridge >= 0:
				u.issue(Unit.OrderMode.REPAIR_BRIDGE, bridge)
				bridges.append(bridge)
				continue
			if not ai._assault.is_empty(): continue
			var target_site := capture_target(reserved, u)
			if target_site != null:
				reserved[target_site] = true
				u.order_attack(target_site)
