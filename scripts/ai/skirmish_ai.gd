class_name SkirmishAI
extends Node
## Autonomous AI Commander coordinating vision/intel and delegating economy, naval, and tactical planners.

const EconomyPlanner := preload("res://scripts/ai/economy_planner.gd")
const TacticalAI := preload("res://scripts/ai/tactical_ai.gd")

enum Style { BALANCED, RUSH, DEFEND, ECONOMY, ARMOR, AIR, NAVAL, RAID, TECH }
enum Strategy { BUILD_UP, ENTRENCH, EXPAND, COMMIT }
const DIFFICULTIES := ["easy", "normal", "brutal", "fair"]
const WAVE_SIZE := [0, -2, 2, 1, 2, -1, 0, -3, 1]
const WAVE_DELAY := [1.0, 0.75, 1.25, 0.95, 1.1, 0.85, 1.0, 0.55, 1.15]

static var _obs_stamp_counter: int = 0

var world_ref: Node = null
var team: int = GameData.Team.ENEMY
var faction: String = "soviet"
var difficulty := "normal"
var coalition_enemy := false
var hard: bool:
	get: return difficulty in ["brutal", "fair"]
var failed_waves := 0
var refineries := {}
var generators: Array[Building] = []
var defenses: Array[Building] = []
var air_defenses := PackedVector3Array()
var strategy := Strategy.BUILD_UP
var denied_bridge := -1
var denial_until := 0.0
var ahead := false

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
var _offensive := {}
var _assault := {}
var _sightings := {}
var _attack_cd: float = 0.0
var _expansion_target: Vector2 = Vector2.ZERO

var _naval: NavalPlanner
var _economy: EconomyPlanner
var _tactical: TacticalAI
var _enemy_grid_mark := PackedByteArray()

func _init() -> void:
	_naval = NavalPlanner.new(self)
	_economy = EconomyPlanner.new(self)
	_tactical = TacticalAI.new(self)

func setup(world: Node, ai_team: int, ai_faction: String, ai_diff: String) -> void:
	world_ref = world
	team = ai_team
	coalition_enemy = world.match_config.get("rules", {}).get("coalition", false) and not world.allied(team, GameData.Team.PLAYER)
	faction = ai_faction
	style = int(world.team_state[team].get("style", 0))
	difficulty = ai_diff
	match difficulty:
		"easy":
			_wave_threshold = 5
			_income_mult = 0.78
			_think_timer = 1.8
		"brutal", "fair":
			_wave_threshold = 6
			_income_mult = 1.35 if difficulty == "brutal" else 1.0
			_think_timer = 0.45
		_:
			_wave_threshold = 5
			_income_mult = 1.0
			_think_timer = 0.9

	# Distribute expensive observation ticks while rotating initiative with the seed.
	var seats: int = world.team_state.size()
	if seats > 2:
		var slot := posmod(team + int(world.match_config.seed), seats)
		_think_timer -= minf(_think_timer, 0.8) * slot / seats
	_wave_threshold = maxi(3, _wave_threshold + WAVE_SIZE[style])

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

func _process(delta: float) -> void:
	if world_ref == null or world_ref.match_ended or world_ref.team_state[team].get("eliminated", false):
		return
	_attack_cd = maxf(0.0, _attack_cd - delta)
	_scout_cd -= delta
	_memory_time -= delta
	_think_timer -= delta
	if _think_timer <= 0.0:
		_think_timer = 1.5 if difficulty == "easy" else (0.35 if hard else 0.65)
		_tick_ai()

func _tick_ai() -> void:
	_observe(true)
	_remember_composition()
	# 1. Deploy MCV if no ConYard exists, or drive expansion MCV to rich ore site
	if not world_ref.has_building_type(team, "con_yard"):
		for u: Unit in world_ref.get_team_units(team):
			if u.entity_id == "mcv":
				if _expansion_target != Vector2.ZERO:
					if u.order_mode == Unit.OrderMode.MOVE and not u.path.is_empty() and u.position.distance_to(_expansion_target) > 16: break
					_expansion_target = Vector2.ZERO
				if world_ref.deploy_mcv(u): return
				_economy.relocate_mcv(u)
				break
	elif not _economy.evacuate_yard():
		_economy.manage_expansion_mcv()

	# Place finished refineries before deciding whether to replace a miner.
	for track in GameData.STRUCTURE_TRACKS:
		var ready_b: String = world_ref.get_ready_building(team, track)
		if ready_b != "":
			var origin := _economy.find_build_spot(ready_b)
			if origin != Vector2i(-1, -1):
				world_ref.place_building(team, ready_b, origin)
			else:
				world_ref.cancel_queue(team, track)

	var recovering := _economy.restore_mining()
	if not recovering:
		if world_ref.get_credits(team) > 350:
			for b: Building in world_ref._team_buildings_ref(team):
				if b.get_hp_ratio() < 0.72: b.is_repairing = true
		_economy.plan_buildings()
	_naval.manage_ferry()
	_naval.manage_airlift()
	if not recovering: _economy.plan_units()

	# 6. Superweapon Launch
	_tactical.try_fire_superweapon()

	# 7. Specialists (capture, garrison and repairs) + Defense & Attack Micro
	_tactical.manage_specialists()
	_tactical.coordinate_army()

func _remember_composition() -> void:
	var counts := {"air": 0, "armor": 0, "infantry": 0, "carrier": 0, "fort": 0}
	var w: BattleWorld = world_ref
	var yard := w.find_first_building(team, "con_yard")
	var pressure := 0
	var mines: Array[Building] = []
	for site in w._team_buildings_ref(team):
		if site.entity_id == "refinery": mines.append(site)
	var mine_raiders := 0
	refineries.clear()
	generators.clear()
	defenses.clear()
	air_defenses.clear()
	for contact in _contacts:
		if contact is Building:
			if contact.entity_id == "refinery": refineries[contact.team] = refineries.get(contact.team, 0) + 1
			if contact.entity_id in ["power_plant", "nuclear_reactor"]: generators.append(contact)
			if contact._has_weapon:
				counts.fort += 1
				if contact.def_data.weapon.get("can_hit_air", false):
					air_defenses.append(Vector3(contact.position.x, contact.position.y, contact.def_data.weapon.range))
				if not contact._is_aa_intercept: defenses.append(contact)
			continue
		if contact.entity_id in ["carrier", "hainan"]: counts.carrier += 1
		if not contact is Unit or contact.can_harvest: continue
		var reach := maxf(contact._aa_range, contact._aw_range if contact._aw_can_air else 0.0)
		if reach > 0: air_defenses.append(Vector3(contact.position.x, contact.position.y, reach))
		if contact._aw_valid:
			if yard and contact.position.distance_squared_to(yard.position) < 560 ** 2: pressure += 1
			for mine in mines:
				if contact.position.distance_squared_to(mine.position) < 400 ** 2 and contact.can_target(mine):
					mine_raiders += 1
					break
		if contact._is_naval: continue
		if contact.is_air: counts.air += 1
		elif contact.is_infantry: counts.infantry += 1
		elif contact._aw_valid: counts.armor += 1
	# Compare visible mining capacity with our operating mines and reserve.
	ahead = not refineries.is_empty() and world_ref.get_credits(team) >= 2400 and world_ref.count_building_type(team, "refinery") > refineries.values().max() and world_ref.count_unit_type(team, "harvester") >= 2
	for kind in counts:
		var report: Dictionary = _sightings.get(kind, {})
		if not report.is_empty() and report.until <= w.elapsed_time:
			_sightings.erase(kind)
			report = {}
		if counts[kind] == 0: continue
		# Sample recurring concentrations, independent of the commander's tick rate.
		if w.elapsed_time >= report.get("next_sample", 0.0):
			report.recurring = mini(report.get("sample", 0), counts[kind])
			report.sample = counts[kind]
			report.next_sample = w.elapsed_time + 5.0
		report.count = counts[kind]
		report.until = w.elapsed_time + 18.0
		_sightings[kind] = report
	strategy = Strategy.BUILD_UP
	if difficulty == "easy" or not yard: return
	var army := 0
	for unit in w._team_units_ref(team):
		if unit._aw_valid and not unit.can_harvest and unit.get_hp_ratio() >= 0.35: army += 1
	if mine_raiders >= 2 or pressure >= maxi(2, army / 2) or (yard.get_hp_ratio() < 0.55 and pressure > 0):
		strategy = Strategy.ENTRENCH
	elif w.elapsed_time > 120 and army >= _wave_threshold and (ahead or army >= _wave_threshold * 2 or w.elapsed_time > 2200):
		strategy = Strategy.COMMIT
	elif pressure == 0 and army >= 3 and (ahead or style == Style.ECONOMY or failed_waves >= 2 or remembered_count("fort", 0) >= 3):
		strategy = Strategy.EXPAND

func counter_demand(kind: String, observed: int) -> int:
	var count := remembered_count(kind, observed)
	if count == 0 or difficulty == "easy" or not _sightings.has(kind): return count
	var recurring: int = _sightings[kind].get("recurring", 0)
	return maxi(count, recurring + mini(4, recurring / 2))

func remembered_count(kind: String, observed: int) -> int:
	if observed > 0 or not _sightings.has(kind) or _sightings[kind].until <= world_ref.elapsed_time: return observed
	return _sightings[kind].count

func forget_intel() -> void:
	failed_waves = 0
	refineries.clear()
	generators.clear()
	defenses.clear()
	air_defenses.clear()
	strategy = Strategy.BUILD_UP
	denied_bridge = -1
	denial_until = 0
	ahead = false
	_sightings.clear()
	_offensive.clear()
	_assault.clear()
	_known_bases.clear()
	_memory_time = 0.0
	_last_seen = Vector2.ZERO
	_contacts.clear()
	_contact_set.clear()

func _observe(use_cache := false) -> void:
	_contacts.clear()
	_contact_set.clear()
	var my_side: int = world_ref.team_side(team)
	var now: float = world_ref.elapsed_time
	if use_cache and world_ref._ai_obs_cache.has(my_side):
		var cached: Dictionary = world_ref._ai_obs_cache[my_side]
		if cached.time == now and cached.team != team:
			_contacts.assign(cached.contacts)
			_contact_set = cached.contact_set.duplicate()
			var zones_c: Array = world_ref.shroud_zones(team)
			_update_known_bases(zones_c, not zones_c.is_empty(), cached.unrestricted, cached.observers)
			return
	var zones: Array = world_ref.shroud_zones(team)
	var has_zones: bool = not zones.is_empty()
	var observers := PackedVector3Array()
	var bldg_pass := _observe_buildings(my_side, observers, not world_ref.fog_of_war.fog_enabled)
	var unrestricted: bool = bldg_pass.unrestricted
	var enemy_bldgs: Array[Building] = bldg_pass.enemy_bldgs
	_obs_stamp_counter += 1
	var stamp: int = _obs_stamp_counter
	var unit_pass := _observe_units(my_side, zones, has_zones, unrestricted, observers, stamp)
	_detect_enemy_buildings(enemy_bldgs, zones, has_zones, unrestricted, observers)
	_scan_unit_grid(my_side, stamp, unit_pass.unseen_units, observers)
	_scan_oob_units(unit_pass.oob_enemies, observers)
	if use_cache:
		world_ref._ai_obs_cache[my_side] = {
			"time": now,
			"team": team,
			"contacts": _contacts.duplicate(),
			"contact_set": _contact_set.duplicate(),
			"unrestricted": unrestricted,
			"observers": observers,
		}
	_update_known_bases(zones, has_zones, unrestricted, observers)

func _observe_buildings(my_side: int, observers: PackedVector3Array, unrestricted: bool) -> Dictionary:
	var ts_f: float = float(GameData.TILE_SIZE)
	var enemy_bldgs: Array[Building] = []
	for b: Building in world_ref.buildings:
		if b._side == my_side:
			if b.entity_id == "spy_satellite" and world_ref.has_sufficient_power(b.team):
				unrestricted = true
			var r: float = float(world_ref.weather.sight(b, b.sight_range)) * ts_f
			observers.append(Vector3(b.position.x, b.position.y, r * r))
		elif b.team != GameData.Team.NEUTRAL:
			enemy_bldgs.append(b)
	return {"unrestricted": unrestricted, "enemy_bldgs": enemy_bldgs}

func _observe_units(my_side: int, zones: Array, has_zones: bool, unrestricted: bool, observers: PackedVector3Array, stamp: int) -> Dictionary:
	var ts_f: float = float(GameData.TILE_SIZE)
	var need_grid_scan: bool = not unrestricted or has_zones
	var unseen_units: int = 0
	var oob_enemies: Array[Unit] = []
	if need_grid_scan:
		var grid_total := SpatialIndex.GRID_W * SpatialIndex.GRID_H
		if _enemy_grid_mark.size() != grid_total:
			_enemy_grid_mark.resize(grid_total)
		_enemy_grid_mark.fill(0)
	for u: Unit in world_ref.units:
		if u._side == my_side:
			if need_grid_scan:
				var r: float = float(u.field_sight()) * ts_f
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
	return {"unseen_units": unseen_units, "oob_enemies": oob_enemies}

func _detect_enemy_buildings(enemy_bldgs: Array[Building], zones: Array, has_zones: bool, unrestricted: bool, observers: PackedVector3Array) -> void:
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

func _scan_unit_grid(my_side: int, stamp: int, unseen_units: int, observers: PackedVector3Array) -> void:
	if unseen_units <= 0:
		return
	var grid: Array = world_ref.spatial.grid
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
				if _enemy_grid_mark[gi] == 0: continue
				var arr = grid[gi]
				if arr == null:
					_enemy_grid_mark[gi] = 0
					continue
				var remain := 0
				for u: Unit in arr:
					if u._obs_stamp == stamp or u._side == my_side or u.team == GameData.Team.NEUTRAL: continue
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

func _scan_oob_units(oob_enemies: Array[Unit], observers: PackedVector3Array) -> void:
	if oob_enemies.is_empty():
		return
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

func _update_known_bases(zones: Array, has_zones: bool, unrestricted: bool, observers: PackedVector3Array) -> void:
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

# Economy Planner Delegation
func _restore_mining() -> bool: return _economy.restore_mining()
func _plan_buildings() -> void: _economy.plan_buildings()
func _plan_units() -> void: _economy.plan_units()
func _needs_unit(id: String) -> bool: return _economy.needs_unit(id)
func _counter_unit(ids: Array, threats: int, air_target: Unit = null, troops: Array[Unit] = []) -> String: return _economy.counter_unit(ids, threats, air_target, troops)
func _pick_infantry(troops: Array[Unit] = []) -> String: return _economy.pick_infantry(troops)
func _pick_vehicle(troops: Array[Unit] = []) -> String: return _economy.pick_vehicle(troops)
func _unserved_yard() -> Building: return _economy.unserved_yard()
func _find_build_spot(b_id: String) -> Vector2i: return _economy.find_build_spot(b_id)
func _enemy_has_air_units() -> bool: return _economy.enemy_has_air_units()
func _should_build_expansion_mcv() -> bool: return _economy.should_build_expansion_mcv()
func _find_nearest_local_ore_dist() -> float: return _economy.find_nearest_local_ore_dist()
func _manage_expansion_mcv() -> void: _economy.manage_expansion_mcv()
func _pick_expansion_world_pos(from_pos: Vector2) -> Vector2: return _economy.pick_expansion_world_pos(from_pos)

# Tactical AI Delegation
func _try_fire_superweapon() -> void: _tactical.try_fire_superweapon()
func _can_reach(u: Unit, destination: Vector2) -> bool: return _tactical.can_reach(u, destination)
func _reserved_vehicles(troops: Array[Unit]) -> Dictionary: return _tactical.reserved_vehicles(troops)
func _objective_value(target: EntityBase) -> float: return _tactical.objective_value(target)
func _coordinate_army() -> void: _tactical.coordinate_army()
func _spy_target(origin: Vector2) -> Building: return _tactical.spy_target(origin)
func _capture_target(reserved: Dictionary = {}, engineer: Unit = null) -> Building: return _tactical.capture_target(reserved, engineer)
func _broken_bridge(engineer: Unit = null, reserved: Array = []) -> int: return _tactical.broken_bridge(engineer, reserved)
func _nearby_shelter(unit: Unit, shelters: Array[Building], occupied: Dictionary) -> Building: return _tactical.nearby_shelter(unit, shelters, occupied)
func _assign_service(troops: Array[Unit], facilities: Array[Building], reserved: Dictionary) -> bool: return _tactical.assign_service(troops, facilities, reserved)
func _specialist_target(u: Unit, assigned: Dictionary) -> EntityBase: return _tactical.specialist_target(u, assigned)
func _manage_specialists() -> void: _tactical.manage_specialists()

# Naval & Amphibious Delegation
func _plan_crossing(dock: Building) -> void: _naval.plan_crossing(dock)
func _redirect_ferry(ferry: Unit, update_route := false, reserved: Array[Vector2i] = []) -> bool: return _naval.redirect_ferry(ferry, update_route, reserved)
func _pause_crossing(fleet: Array[Unit], troops: Array[Unit]) -> void: _naval.pause_crossing(fleet, troops)
func _resume_crossing(fleet: Array[Unit], loaded: int) -> void: _naval.resume_crossing(fleet, loaded)
func _manage_ferry() -> void: _naval.manage_ferry()
func _needs_home_guard() -> bool: return _naval.needs_home_guard()
func _can_embark(u: Unit, transport: String, pickup: Vector2) -> bool: return _naval.can_embark(u, transport, pickup)
func _airlift_zone(shore: Vector2, goal: Vector2, reserved: Array[Vector2i]) -> Vector2: return _naval.airlift_zone(shore, goal, reserved)
func _manage_airlift() -> void: _naval.manage_airlift()
func _fly_to(heli: Unit, destination: Vector2) -> bool: return _naval.fly_to(heli, destination)
func _sail_to(ferry: Unit, destination: Vector2) -> bool: return _naval.sail_to(ferry, destination)
func _land_passengers(ferry: Unit, reserved: Array[Vector2i]) -> bool: return _naval.land_passengers(ferry, reserved)
func _free_beach(center: Vector2i, reserved: Array[Vector2i]) -> Vector2i: return _naval.free_beach(center, reserved)
func _coordinate_fleet(troops: Array[Unit]) -> void: _naval.coordinate_fleet(troops)
func _escort_station(ship: Unit, leader: Unit, sonar: bool) -> Vector2: return _naval.escort_station(ship, leader, sonar)
func _screen_ship(ship: Unit, station: Vector2, sonar: bool) -> void: return _naval.screen_ship(ship, station, sonar)
func _patrol_coast(ship: Unit, covering_landing: bool) -> void: _naval.patrol_coast(ship, covering_landing)
