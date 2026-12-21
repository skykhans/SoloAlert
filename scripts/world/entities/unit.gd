class_name Unit
extends EntityBase
## Tactical unit supporting A* navigation, separation, turrets, harvesting, deploy, cloak, and capture.

const UnitHarvester := preload("res://scripts/world/entities/unit_harvester.gd")
const UnitVisuals := preload("res://scripts/world/entities/unit_visuals.gd")
const UnitAircraft := preload("res://scripts/world/entities/unit_aircraft.gd")
const UnitMovement := preload("res://scripts/world/entities/unit_movement.gd")
const UnitTransport := preload("res://scripts/world/entities/unit_transport.gd")
const UnitService := preload("res://scripts/world/entities/unit_service.gd")
const UnitEffects := preload("res://scripts/world/entities/unit_effects.gd")
const UnitOrders := preload("res://scripts/world/entities/unit_orders.gd")

enum Stance { HOLD, GUARD, AGGRESSIVE, SILENT }
const STANCE_LABELS := ["CMD_STOP", "CMD_GUARD", "CMD_AGGRESSIVE", "CMD_SILENT"]

enum OrderMode {
	IDLE,
	MOVE,
	ATTACK_MOVE,
	ATTACK_TARGET,
	HARVEST,
	RETURN_ORE,
	CAPTURE_OR_REPAIR,
	REPAIR_BRIDGE,
	GUARD,
	FOLLOW,
	BOARD,
	PATROL,
	ATTACK_GROUND,
	CHARGE,
	SERVICE,
	SEEK_SERVICE,
}

const BRIDGE_REPAIR_RANGE := 135.0
const MAX_FUEL := 30.0
const DROP_HEIGHT := 2.0 * GameData.TILE_SIZE

var def_data: Dictionary = {}
var move_speed: float = 70.0
var is_infantry: bool = false
var is_air: bool = false
var fuel := MAX_FUEL
var airfield: Building
var air_slot := -1
var landed := false
var returning := false
var air_altitude: float = 0.0
var has_turret: bool = false
var can_crush: bool = false
var crushable: bool = false
var can_harvest: bool = false
var can_deploy: bool = false
var can_cloak: bool = false
var can_capture: bool = false
var can_chrono_blink: bool = false
var _deploy_progress := 0.0
var _deploy_origin := Vector2.ZERO
var deployed: bool = false:
	set(value):
		deployed = value
		if deployed: _deploy_origin = position
		_refresh_active_weapon_cache()
var cloaked: bool = false
var disguise: Dictionary = {}
var controller: Unit
var controlled_unit: Unit
var original_team := -1
var sonar_mark := 0.0
var chrono_lock := 0.0
var unsafe_ore := Vector2i(-1, -1)
var avoid_until := 0.0
var grip_damage := 0.0
var grip_left := 0.0
var gripped_by: Unit
var _blink_cd: float = 0.0

var stance := Stance.HOLD
var offensive_start := -1.0
const PRIORITIES := ["自动", "防空", "火炮", "装甲", "建筑"]
var priority := 0
var maneuver := {}
var focus_armor := ""
var drive_weight := 1.0
var _drive_load := 0.0
var _flyby := false
var _bank_heading := 0.0
var _tilt := 0.0
var _hull_scale: float
var _pose_time := 0.0
var _light_tile := -1
var _surface_version := -1
var _surface_cell := Vector2i.MIN
var _surface_tile := 0
var impact_mark := Vector2.INF
var yield_until := 0.0
var order_mode: int = OrderMode.IDLE:
	set(value):
		order_mode = value
		if not maneuver.is_empty(): maneuver = {}
var service_since := -1.0
var target_pos: Vector2 = Vector2.ZERO
var target_entity: EntityBase = null:
	set(value):
		if entity_id == "squid" and target_entity != value and is_instance_valid(target_entity) and target_entity is Unit and target_entity.gripped_by == self:
			target_entity.break_grip()
		target_entity = value
var target_ore_cell: Vector2i = Vector2i(-1, -1)
var target_refinery: Building = null
var target_bridge_id: int = -1

var cargo: int = 0
var harvest_capacity: int = 700
var _harvest_tick: float = 0.0
var _unload_tick: float = 0.0
const UNLOAD_SECONDS := 0.35
var unload_since := -1.0
var boarding_since := -1.0

var path: PackedVector2Array = PackedVector2Array()
var path_idx: int = 0
var _path_goal := Vector2.INF
var _repath_timer: float = 0.0
var _steer_left := 0.0
var _steer_origin := Vector2.INF
var _steer_force := Vector2.ZERO
var _lane_waypoint := Vector2.INF
var _lane_version := -1
var _narrow := false
var _scan_timer: float = 0.0
var _scan_interval: float = 0.25
var _repath_interval: float = 0.5
var _cloak_idle_time: float = 0.0
var _hull_angle: float = 0.0
var _ground_speed := 0.0
var _turret_angle: float = 0.0
var parasite_team: int = -1
var parasite_faction: String = ""
var parasite_hp: float = 0.0
var parasite_rank: int = 0
var parasite_xp: float = 0.0
var _parasite_tick: float = 0.0
var _fuel_dmg_acc: float = 0.0
var _crush_cd: float = 0.0
var _vis_cd: float = 0.0
var _last_fog_vis: int = -1

var _hull_sprite: Sprite2D
var _visual_width: float
var _sprite_lift := 0.0
var _wake: Polygon2D
var _rotor: Node2D
var _turret_sprite: Sprite2D
var _turret_rest := Vector2.ZERO
var _recoil := 0.0
const BURST_INTERVAL := 0.14
var _last_reload := 0.0
var _burst_delay := 0.0
var _prone := 0.0
var _stride := 0.0
var _wheels := false
var _exit_origin := Vector2.ZERO
var _exit_time := 0.0
var _exit_offset := Vector2.ZERO
var _weld_left := 0.0
var _scoop_left := 0.0
var _track_pos := Vector2.ZERO
var _disguise_sprite: Sprite2D
var _rider_arms: Dictionary = {}

var _map: BattleMap
var _fog: FogOfWar
var _spatial: SpatialIndex
var _fx: ProjectileFX
var _player_side: int = 0

var _is_naval: bool = false
var _is_air_def: bool = false
var _is_submerged: bool = false
var _is_drone: bool = false
var _self_heal: float = 0.0
var _is_fleet: bool = false
var _is_wing: bool = false
var _is_cutter: bool = false
var _is_ferry: bool = false
var _is_desolator: bool = false
var _is_para_type: bool = false
var _can_swim: bool = false
var _is_spy: bool = false
var _is_guard_dog: bool = false
var _is_terror_drone: bool = false
var _is_squid: bool = false
var _has_alt_weapon: bool = false
var _has_aa_intercept: bool = false
var _base_weapon: Dictionary = {}
var _deployed_weapon: Dictionary = {}
var _aa_weapon: Dictionary = {}
var _depth_weapon: Dictionary = {}
var _active_weapon: Dictionary = {}
var _aw_valid: bool = false
var _aw_range: float = 140.0
var _aw_min_range: float = 0.0
var _aw_can_air: bool = false
var _aw_air_only: bool = false
var _aw_inf_only: bool = false
var _aw_veh_only: bool = false
var _aw_naval_only: bool = false
var _aw_anti_sub: bool = false
var _aw_special_proj: bool = false
var _aw_needs_water_line: bool = false
var _aw_is_air_strike: bool = false
var _aw_is_detonate: bool = false
var _aw_cooldown: float = 1.0
var _aw_damage: float = 10.0
var _aa_range: float = 0.0
var _last_hull_angle: float = NAN
var _last_turret_angle: float = NAN
var _last_hull_frame: int = -1
var _last_vis_masked: int = -1
var _last_sub_alpha: int = -1

var bucket := Vector2i.MIN
var _bucket_idx: int = -1

var _world_limit: float
const _BACK_OFFSETS := [PI / 4.0, -PI / 4.0, PI / 2.0, -PI / 2.0]

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		_spatial.index_unit(self)

func is_unit() -> bool:
	return true

func is_naval() -> bool:
	return _is_naval

func uses_water_paths() -> bool:
	return _is_naval or _can_swim

func amphibious() -> bool:
	return _is_ferry or _can_swim

func swimming() -> bool:
	return _can_swim and _map.get_tile(_map.world_to_cell(position)) == GameData.TileType.WATER

func uses_c4(enemy: EntityBase) -> bool:
	return def_data.has("c4_damage") and (enemy.is_building() or (enemy is Unit and enemy._is_naval and not enemy._is_submerged
		and _map.get_tile(_map.world_to_cell(enemy.position)) == GameData.TileType.WATER))

func can_be_hit_by(weapon: Dictionary) -> bool:
	if is_air: return bool(weapon.get("can_hit_air", false))
	if bool(weapon.get("air_only", false)): return false
	if bool(weapon.get("infantry_only", false)): return is_infantry
	if bool(weapon.get("vehicle_only", false)): return not is_infantry and not _is_naval and not _is_air_def
	var pt: String = str(weapon.get("proj_type", ""))
	if pt == "control":
		return controller == null and iron_curtain_timer <= 0.0 and parasite_team < 0 and GameData.can_control(def_data)
	if pt == "charge":
		return not is_infantry and not _is_naval and not _is_air_def and super.can_be_hit_by(weapon)
	if _is_submerged: return bool(weapon.get("anti_sub", false))
	if bool(weapon.get("naval_only", false)):
		return _is_naval and world_ref.battle_map.get_tile(world_ref.battle_map.world_to_cell(position)) == GameData.TileType.WATER
	return true

func hidden_from(observer: int) -> bool:
	if world_ref.allied(team, observer): return false
	if not disguise.is_empty(): return not world_ref.specialist_detects(self, observer, "detect_spy")
	if _is_submerged and _fire_cd <= 0.0 and sonar_mark <= 0.0:
		return not world_ref.specialist_detects(self, observer, "sonar")
	return cloaked and not world_ref.has_nearby_detector(position, observer, 105.0)

func can_gain_xp() -> bool:
	return not can_harvest and not can_capture and not _base_weapon.is_empty()

func setup(u_id: String, u_team: int, u_faction: String, spawn_pos: Vector2, world: Node) -> void:
	entity_id = u_id
	world_ref = world
	_map = world.battle_map
	_world_limit = _map.side * BattleMap.TS - 12.0
	_fog = world.fog_of_war
	_spatial = world.spatial
	_fx = world.fx
	_player_side = world.team_side(0)
	team = u_team
	faction = u_faction
	position = spawn_pos
	_track_pos = position
	set_process(false)

	var shared_def: Dictionary = GameData.faction_item(GameData.UNITS[u_id], faction, world.team_state[team].country)
	def_data = shared_def.duplicate() if u_id == "ifv" else shared_def
	capacity = def_data.get("capacity", 0)
	display_name = str(def_data.get("name", u_id))
	base_max_hp = float(def_data.get("hp", 120))
	max_hp = base_max_hp
	hp = max_hp
	xp_reward = maxf(90.0, float(def_data.get("cost", 150)) * 0.65)
	move_speed = float(def_data.get("speed", 70.0))
	sight_range = int(def_data.get("sight", 6))
	armor_type = str(def_data.get("armor", "light"))
	radius = float(def_data.get("radius", 10.0))
	is_infantry = str(def_data.get("tab", "vehicle")) == "infantry"
	_is_air_def = bool(def_data.get("is_air", false))
	_is_naval = str(def_data.get("producer", "")) == "dock"
	_is_submerged = bool(def_data.get("submerged", false))
	_is_drone = bool(def_data.get("is_drone", false))
	_self_heal = float(def_data.get("self_heal", 0.0))
	_is_fleet = SpriteAtlas.FLEET_WIDTH.has(u_id)
	_is_wing = u_id in GameData.FIGHTERS
	_is_cutter = u_id == "cutter"
	_is_ferry = u_id == "ferry"
	_is_desolator = u_id == "desolator"
	_is_para_type = u_id in GameData.RIFLEMEN
	_can_swim = u_id in ["tanya", "pla_marine"]
	_is_spy = u_id == "spy"
	_is_guard_dog = u_id == "guard_dog"
	_is_terror_drone = u_id == "terror_drone"
	_is_squid = u_id == "squid"
	is_air = _is_air_def
	if _is_wing:
		landed = true
		is_air = false
	air_altitude = 46.0 if entity_id == "kirov" else (18.0 if is_air else 0.0)
	if is_air:
		z_index = 25
	has_turret = bool(def_data.get("has_turret", false))
	drive_weight = clampf(GameData.UNITS[u_id].hp / 460.0, 0.75, 1.55)
	can_crush = bool(def_data.get("can_crush", false))
	crushable = bool(def_data.get("crushable", false))
	can_harvest = bool(def_data.get("can_harvest", false))
	can_deploy = bool(def_data.get("can_deploy", false))
	can_cloak = bool(def_data.get("can_cloak", false))
	can_capture = bool(def_data.get("can_capture", false))
	can_chrono_blink = bool(def_data.get("can_chrono_blink", false))
	harvest_capacity = int(def_data.get("harvest_capacity", 700))
	_cache_arms()
	UnitVisuals.build_sprites(self, world)
	if can_harvest:
		order_mode = OrderMode.HARVEST

func is_repair_vehicle() -> bool:
	return entity_id == "ifv" and not passengers.is_empty() and passengers[0].id == "engineer"

func _cache_arms() -> void:
	var arms := def_data if _rider_arms.is_empty() else _rider_arms
	_base_weapon = arms.get("weapon", {})
	_deployed_weapon = arms.get("deployed_weapon", {})
	_aa_weapon = arms.get("anti_air_weapon", {})
	_depth_weapon = arms.get("depth_charge", {})
	_has_alt_weapon = not _aa_weapon.is_empty() or not _depth_weapon.is_empty()
	_has_aa_intercept = bool(_aa_weapon.get("air_only", false)) or bool(_base_weapon.get("air_only", false)) or bool(_deployed_weapon.get("air_only", false))
	_aa_range = float(_aa_weapon.get("range", 0.0))
	_refresh_active_weapon_cache()

func _refresh_active_weapon_cache() -> void:
	var w: Dictionary = _deployed_weapon if ((deployed or not _rider_arms.is_empty()) and not _deployed_weapon.is_empty()) else _base_weapon
	_active_weapon = w
	_aw_valid = not w.is_empty()
	if _aw_valid:
		_aw_range = float(w.get("range", 140.0))
		_aw_min_range = float(w.get("min_range", 0.0))
		_aw_can_air = bool(w.get("can_hit_air", false))
		_aw_air_only = bool(w.get("air_only", false))
		_aw_inf_only = bool(w.get("infantry_only", false))
		_aw_veh_only = bool(w.get("vehicle_only", false))
		_aw_naval_only = bool(w.get("naval_only", false))
		_aw_anti_sub = bool(w.get("anti_sub", false))
		var pt: String = str(w.get("proj_type", ""))
		_aw_special_proj = pt == "control" or pt == "charge"
		_aw_needs_water_line = GameData.WATER_LINE_PROJ.has(pt)
		_aw_is_air_strike = pt == "air_strike"
		_aw_is_detonate = pt == "detonate"
		_aw_cooldown = float(w.get("cooldown", 1.0))
		_aw_damage = float(w.get("damage", 10.0))
	else:
		_aw_range = 140.0
		_aw_min_range = 0.0
		_aw_needs_water_line = false
		_aw_is_air_strike = false
		_aw_is_detonate = false

func refresh_ifv_mount() -> void:
	UnitTransport.refresh_ifv_mount(self)

func get_active_weapon(enemy: EntityBase = null) -> Dictionary:
	if is_parachuting() or landed or returning: return {}
	if enemy != null and is_instance_valid(enemy) and enemy is Unit:
		var eu := enemy as Unit
		if eu.is_air and not _aa_weapon.is_empty(): return _aa_weapon
		if eu._is_submerged and not _depth_weapon.is_empty(): return _depth_weapon
	if (deployed or not _rider_arms.is_empty()) and not _deployed_weapon.is_empty(): return _deployed_weapon
	return _base_weapon

func take_control(victim: Unit) -> void:
	UnitEffects.take_control(self, victim)

func check_control_link() -> void:
	UnitEffects.check_control_link(self)

func release_control() -> void:
	UnitEffects.release_control(self)

func get_speed_mult() -> float:
	if grip_left > 0.0: return super.get_speed_mult() * 0.45
	return super.get_speed_mult() * (0.78 if parasite_team >= 0 else 1.0)

func _grip_active() -> bool:
	return UnitEffects.grip_active(self)

func break_grip() -> void:
	UnitEffects.break_grip(self)

func can_be_infested_by(attacker_team: int) -> bool:
	return UnitEffects.can_be_infested_by(self, attacker_team)

func infest_with(drone: Unit) -> bool:
	return UnitEffects.infest_with(self, drone)

func purge_parasite() -> void:
	UnitEffects.purge_parasite(self)

func take_damage(amount: float, damage_type: String, attacker_team: int, attacker_ref: EntityBase = null) -> void:
	var dmg: float = amount
	if deployed and entity_id == "gi" and damage_type != "iron":
		dmg *= 0.65
	var before := hp
	super.take_damage(dmg, damage_type, attacker_team, attacker_ref)
	if hp < before and is_alive and visible and not is_infantry and not is_air and not cloaked and not _is_submerged:
		var normal := position.direction_to(attacker_ref.position) if is_instance_valid(attacker_ref) else Vector2.UP
		impact_mark = normal.rotated(-_hull_angle) * radius * 0.63
		_fx.armor_hit(self, position + normal * radius * 0.63 - Vector2(0, _sprite_lift))
	if is_infantry and not is_air and hp < before and entity_id != "guard_dog": _prone = maxf(_prone, 0.75)
	if team == 0 and is_alive and hp < before and order_mode != OrderMode.SEEK_SERVICE and not can_harvest:
		var threshold := float(Profile.option("retreat_hp", 0.0)) * max_hp
		if hp <= threshold and before > threshold and Logistics.needs_service(self):
			var bay := Logistics.nearest_service(self, world_ref._team_buildings_ref(team))
			if bay != null:
				deployed = false
				issue(OrderMode.SEEK_SERVICE, bay)
	if can_harvest and is_alive and hp < before and order_mode == OrderMode.HARVEST and orders.is_empty():
		if cargo > 0 or get_hp_ratio() < 0.65:
			unsafe_ore = _map.world_to_cell(position)
			avoid_until = world_ref.elapsed_time + 20.0
			order_return_refinery()

var orders: Array = []
var pace := 0.0
var patrol_end := Vector2.ZERO
var leader: Unit

func issue(mode: int, value: Variant, append := false, speed := 0.0, plan := {}) -> void:
	UnitOrders.issue(self, mode, value, append, speed, plan)

func _execute(cmd: Dictionary) -> void:
	UnitOrders.execute(self, cmd)

func can_order_service(mode: int, other: EntityBase) -> bool:
	return UnitService.can_order_service(self, mode, other)

func _approach_entity(reach: float, delta: float) -> bool:
	if (_arrived() or _repath_timer <= 0) and target_pos != target_entity.position:
		path.clear()
	if path.is_empty(): target_pos = target_entity.position
	return _approach_work_site(target_pos, reach, delta)

func _approach_goal(delta: float) -> bool:
	# A waypoint can be reached just outside the actual service or unloading radius.
	if _arrived():
		if not _move_direct(position.direction_to(_path_goal), delta, position.distance_to(_path_goal)):
			path.clear()
			return false
		return true
	return _step_along_path(delta)

func can_charge(tower: EntityBase) -> bool:
	return UnitService.can_charge(self, tower)

func charging_in_range() -> bool:
	return UnitService.charging_in_range(self)

func can_travel_to(dest: Vector2) -> bool:
	return UnitTransport.can_travel_to(self, dest)

func can_follow(other: Unit) -> bool:
	return UnitTransport.can_follow(self, other)

func order_move(dest: Vector2, plan := {}) -> void:
	if deployed:
		deployed = false
		queue_redraw()
	target_entity = null
	target_pos = dest
	order_mode = OrderMode.MOVE
	if plan.has("reverse"): _scan_timer = 0.0
	maneuver = plan
	_request_path(dest)

func order_attack_move(dest: Vector2, plan := {}) -> void:
	_scan_timer = 0.0
	if deployed:
		deployed = false
		queue_redraw()
	target_entity = null
	target_pos = dest
	order_mode = OrderMode.ATTACK_MOVE
	maneuver = plan
	_request_path(dest)

func cancel_charging(tower: Building = null) -> void:
	UnitService.cancel_charging(self, tower)

func cancel_site_orders(site: Building) -> void:
	UnitService.cancel_site_orders(self, site)

func can_target(enemy: EntityBase) -> bool:
	return UnitOrders.can_target(self, enemy)

func order_attack(enemy: EntityBase) -> void:
	UnitOrders.order_attack(self, enemy)

func terrain_tile() -> int:
	var cell := Vector2i((position * BattleMap.INV_TS).floor())
	if cell != _surface_cell or _surface_version != _map.version:
		_surface_cell = cell
		_surface_version = _map.version
		_surface_tile = _map.get_tile(cell)
	return _surface_tile

func on_highland() -> bool:
	return not _is_air_def and not _is_naval and terrain_tile() == GameData.TileType.HIGHLAND

func field_sight() -> int:
	return sight_range + (2 if on_highland() else 0)

func field_range(reach: float) -> float:
	return reach + BattleMap.TS if reach >= 3 * BattleMap.TS and on_highland() else reach

func order_attack_ground(dest: Vector2) -> void:
	if deployed and entity_id == "gi":
		if global_position.distance_to(dest) > field_range(get_active_weapon().get("range", 195.0)):
			deployed = false
			queue_redraw()
	target_entity = null
	target_pos = dest
	path.clear()
	path_idx = 0
	order_mode = OrderMode.ATTACK_GROUND

func order_repair_bridge(bridge_id: int) -> void:
	UnitService.order_repair_bridge(self, bridge_id)

func order_harvest_cell(cell: Vector2i) -> void:
	UnitHarvester.order_harvest_cell(self, cell)

func order_return_refinery(ref: Building = null) -> void:
	UnitHarvester.order_return_refinery(self, ref)

func waiting_for_ore_route() -> bool:
	return UnitHarvester.waiting_for_ore_route(self)

func harvest_status() -> String:
	return UnitHarvester.harvest_status(self)

func order_stop(next_stance := Stance.HOLD) -> void:
	stance = next_stance
	focus_armor = ""
	_scan_timer = _scan_interval if stance == Stance.HOLD else 0.0
	if _aw_is_air_strike or _is_cutter: world_ref.fx.recall_sortie(self)
	orders.clear()
	_clear_current_order()

func _clear_current_order() -> void:
	_burst_delay = 0.0
	pace = 0.0
	leader = null
	path.clear()
	path_idx = 0
	target_entity = null
	target_bridge_id = -1
	order_mode = OrderMode.IDLE

func guard_radius() -> float:
	var reach := field_range(maxf(_aw_range, _aa_range))
	if stance == Stance.AGGRESSIVE: return maxf(reach + 144.0, field_sight() * GameData.TILE_SIZE)
	return field_sight() * GameData.TILE_SIZE if _is_guard_dog else reach + 65.0

func order_guard(next_stance := Stance.GUARD) -> void:
	order_stop(next_stance)
	target_pos = global_position
	order_mode = OrderMode.GUARD

func deployment_available() -> bool:
	return UnitOrders.deployment_available(self)

func trigger_deploy() -> bool:
	return UnitOrders.trigger_deploy(self)

func _request_path(dest: Vector2) -> void:
	_steer_left = 0.0
	_path_goal = dest
	_repath_timer = _repath_interval
	path_idx = 0
	if uses_water_paths():
		path = _map.water_route(position, dest, amphibious())
	elif _is_air_def:
		path = PackedVector2Array([dest])
		return
	elif dest == target_pos and maneuver.has("via"):
		var via: Vector2 = maneuver.via
		var cell := _map.world_to_cell(via)
		if position.distance_to(via) < BattleMap.TS or not _map.can_walk_between(_map.world_to_cell(position), cell) or not _map.can_walk_between(cell, _map.world_to_cell(dest)):
			maneuver.erase("via")
			path = _map.find_path(position, dest)
		else:
			path = _map.find_path(position, via)
			path.append_array(_map.find_path(via, dest).slice(1))
	else:
		path = _map.find_path(position, dest)
	if path.is_empty(): return
	# A fresh order should not pull a moving unit back to the center of its cell.
	if path.size() > 1 and _map.world_to_cell(position) == _map.world_to_cell(path[0]):
		path_idx = 1
	if dest == target_pos and order_mode in [OrderMode.MOVE, OrderMode.ATTACK_MOVE, OrderMode.PATROL] \
			and _map.world_to_cell(path[-1]) == _map.world_to_cell(dest):
		path[-1] = dest
		if not maneuver.has("via") and not uses_water_paths() and path_idx < path.size() - 1 and _map.can_straighten_path(position, path):
			path_idx = path.size() - 1

# A blocked route waits for a retry. A completed one keeps its final waypoint.
func _follow_route(dest: Vector2, delta: float, moving_target := false) -> bool:
	if (_path_goal != dest and not moving_target) or (_repath_timer <= 0.0 and (_path_goal != dest or path.is_empty())):
		_request_path(dest)
	return UnitMovement.step_along_path(self, delta)

func _arrived() -> bool:
	return not path.is_empty() and path_idx == path.size()

func is_parachuting() -> bool:
	return is_air and _is_para_type

func _draw_rotor() -> void:
	UnitVisuals.draw_rotor(_rotor)

func deck_muzzle(origin: Vector2) -> Vector2:
	return UnitVisuals.deck_muzzle(self, origin)

func is_batched_aircraft() -> bool:
	return entity_id == "sky_trooper" or entity_id == "kirov"

func hits_hull(world_pos: Vector2) -> bool:
	for sprite: Sprite2D in [_hull_sprite, _turret_sprite]:
		if sprite == null or not sprite.visible: continue
		var point := sprite.to_local(world_pos)
		if sprite.get_rect().has_point(point) and sprite.is_pixel_opaque(point): return true
	return false

func selection_position() -> Vector2:
	# Keep the ground contact point inside the pick circle as artwork grows taller.
	return position + _hull_sprite.position - Vector2(0, minf(_sprite_lift, radius))

static func fleet_extent(width: float, frame: int, naval: bool) -> Vector2:
	var length := width * 0.45
	var beam := length * (0.74 if naval else 0.63)
	var axis := Vector2.from_angle(frame * TAU / SpriteAtlas.HEADINGS).abs()
	return axis * length + Vector2(axis.y, axis.x) * beam

func get_selection_rect() -> Rect2:
	var center := position + _hull_sprite.position - Vector2(0, _sprite_lift)
	var half_size: Vector2
	if _is_fleet:
		half_size = fleet_extent(_visual_width, _hull_sprite.frame, _is_naval).max(Vector2.ONE * radius)
	else:
		half_size = Vector2(0.34, 0.45) if is_infantry else Vector2(0.44, 0.42)
		half_size *= Vector2(_visual_width, _visual_width / RTSCamera.DEPTH)
	return Rect2(center - half_size, half_size * 2.0)

func leave_factory(factory: Building) -> void:
	_exit_origin = factory.position + factory.machinery.open_door()
	_exit_time = UnitVisuals.EXIT_DURATION
	UnitVisuals.advance_exit(self, 0.0)

func begin_descent(height := DROP_HEIGHT) -> void:
	UnitAircraft.begin_descent(self, height)

func _descend(delta: float) -> void:
	UnitAircraft.descend(self, delta)

func parking_position() -> Vector2:
	return UnitAircraft.parking_position(self)

func has_air_slot() -> bool:
	return UnitAircraft.has_air_slot(self)

func ready_for_orders() -> bool:
	return UnitAircraft.ready_for_orders(self)

func _begin_return(resume_attack := false) -> void:
	UnitAircraft.begin_return(self, resume_attack)

func _flight(delta: float) -> bool:
	return UnitAircraft.flight(self, delta)

func _physics_process(delta: float) -> void:
	if not is_alive or is_queued_for_deletion() or world_ref == null:
		return
	delta = _advance_status(delta)
	if delta <= 0.0: return
	if order_mode == OrderMode.IDLE or order_mode == OrderMode.ATTACK_TARGET or not passengers.is_empty():
		_resume_orders(delta)
	var pending := _burst_delay > 0.0
	var previous_speed := _ground_speed
	var moved := _run_order(delta)
	if can_crush or can_cloak: _apply_movement_effects(delta, moved)
	if _side != _player_side or can_cloak or not visible: _update_visibility(delta)
	var on_screen := visible and world_ref.animation_bounds.has_point(position)
	if on_screen and can_crush and not is_air and not _is_naval and not cloaked:
		if previous_speed == 0.0 and moved and _exit_time <= 0.0:
			_fx.spawn_smoke(position - Vector2.from_angle(_hull_angle) * radius, false, false, 4.0, 0.52)
		elif previous_speed > move_speed * 0.42 and (not moved or _ground_speed <= move_speed * 0.42):
			_fx.brake_dust(position, Vector2.from_angle(_hull_angle))
	if not moved:
		_ground_speed = 0.0
		_steer_left = 0.0
	if pending: _burst_delay = maxf(0.0, _burst_delay - delta)
	_pose_time += delta
	if _exit_time > 0 or _pose_time >= 0.48 or on_screen:
		_update_facing(_pose_time, moved)
		_pose_time = 0.0

func _advance_status(delta: float) -> float:
	if _prone > 0: _prone = maxf(0.0, _prone - delta)
	if not _is_wing:
		if _fire_cd != 0: advance_cooldown(delta)
	elif not landed and _fire_cd > 0.0: _begin_return(true)
	if controlled_unit != null: check_control_link()
	if _repath_timer > 0.0: _repath_timer = maxf(0.0, _repath_timer - delta)
	_scan_timer -= delta
	if sonar_mark > 0.0 or grip_left > 0.0:
		sonar_mark = maxf(0.0, sonar_mark - delta)
		if grip_left > 0.0:
			if _grip_active():
				var remaining := maxf(0.0, grip_left - delta)
				var ticks := ceili(grip_left * 4.0) - ceili(remaining * 4.0)
				if ticks > 0 and grip_damage > 0: take_damage(grip_damage * ticks * 0.25, "cannon", gripped_by.team, gripped_by)
				if not is_alive: return 0.0
				grip_left = remaining
			else: break_grip()
			if grip_left == 0.0: gripped_by = null
		queue_redraw()

	if not passengers.is_empty():
		Logistics.heal_passengers(passengers, delta)
	if _self_heal > 0.0 and vet_rank < 2 and hp < max_hp:
		heal(_self_heal * delta)

	# Terror Drone parasitic internal damage
	if parasite_team >= 0 and is_alive:
		if not UnitEffects.tick_parasite(self, delta):
			return 0.0

	if chrono_lock > 0.0:
		if iron_curtain_timer > 0.0: chrono_lock = 0.0
		var frozen := minf(chrono_lock, delta)
		chrono_lock -= frozen
		delta -= frozen
		queue_redraw()
		if delta <= 0.0: return 0.0
	if _blink_cd > 0.0: _blink_cd = maxf(0.0, _blink_cd - delta)
	return delta

func _resume_orders(delta: float) -> void:
	if order_mode == OrderMode.ATTACK_TARGET and (not is_instance_valid(target_entity) or not can_target(target_entity)):
		_clear_current_order()
		# A cancelled focus order must not redirect the same shot to another target.
		_scan_timer = delta
	if order_mode == OrderMode.IDLE and orders.is_empty() and stance in [Stance.GUARD, Stance.AGGRESSIVE]:
		pace = 0.0
		target_pos = position
		order_mode = OrderMode.GUARD
	if order_mode == OrderMode.IDLE and not orders.is_empty() and (not _is_wing or ready_for_orders()):
		pace = 0.0
		while order_mode == OrderMode.IDLE and not orders.is_empty():
			_execute(orders.pop_front())
	elif order_mode == OrderMode.IDLE and pace != 0.0 and (not _is_wing or ready_for_orders()):
		pace = 0.0
	if is_repair_vehicle(): Logistics.service(self, delta)

func _run_order(delta: float) -> bool:
	if is_air and _is_para_type:
		_descend(delta)
	elif _is_wing and _flight(delta):
		if not landed or fuel < MAX_FUEL or _fire_cd > 0.0:
			queue_redraw()
	elif order_mode == OrderMode.SERVICE or order_mode == OrderMode.SEEK_SERVICE:
		return UnitService.process_service(self, delta)
	elif order_mode == OrderMode.CHARGE:
		return UnitService.process_charge(self, delta)
	elif order_mode == OrderMode.BOARD:
		return UnitTransport.process_board(self, delta)
	elif order_mode == OrderMode.FOLLOW:
		if stance != Stance.SILENT and _aw_valid and not returning and not landed:
			_cover_leader(delta)
		return UnitTransport.process_follow(self, delta)
	elif can_harvest and (order_mode == OrderMode.IDLE or order_mode == OrderMode.HARVEST or order_mode == OrderMode.RETURN_ORE):
		return _process_harvester(delta)
	elif order_mode == OrderMode.CAPTURE_OR_REPAIR:
		return UnitService.process_engineer(self, delta)
	elif order_mode == OrderMode.REPAIR_BRIDGE:
		return UnitService.process_engineer_bridge(self, delta)
	else:
		return _process_combat_and_move(delta)
	return false

func _apply_movement_effects(delta: float, moved: bool) -> void:
	# Mirage Tank cloak state
	if can_cloak:
		if moved or _fire_cd > 0.25:
			_cloak_idle_time = 0.0
			_set_cloaked(false)
		else:
			_cloak_idle_time += delta
			if _cloak_idle_time >= 1.25:
				_set_cloaked(true)

	# Tank crushing enemy infantry (throttled ~12.5Hz to cut per-tick broad-phase allocations)
	if can_crush:
		if moved:
			_crush_cd -= delta
			if _crush_cd <= 0.0:
				_crush_cd = 0.08
				_check_crush_infantry()
		else:
			_crush_cd = 0.0

func _update_facing(delta: float, moved: bool) -> void:
	if not is_air:
		var tile := terrain_tile()
		if tile != _light_tile:
			_light_tile = tile
			_hull_sprite.modulate = _map.reflected_light(_surface_cell)
			if not is_infantry and not _is_drone:
				_hull_sprite.modulate *= Color.WHITE.lerp(get_team_color(), 0.085)
			if _turret_sprite: _turret_sprite.modulate = _hull_sprite.modulate
	if _deploy_progress != float(deployed):
		_deploy_progress = move_toward(_deploy_progress, float(deployed), delta / (0.7 if deployed else 0.5))
		queue_redraw()
	if _weld_left > 0.0:
		_weld_left = maxf(0.0, _weld_left - delta)
		queue_redraw()
	if _is_fleet:
		UnitVisuals.update_fleet(self, delta, moved)
	else:
		if _exit_time > 0.0: UnitVisuals.advance_exit(self, delta)
		if not is_air and visible:
			UnitVisuals.update_ground(self, delta, moved or _exit_time > 0.0)
		if is_air and _hull_sprite.position.y != -air_altitude:
			_hull_sprite.position.y = -air_altitude
		if _hull_angle != _last_hull_angle:
			_last_hull_angle = _hull_angle
			var old_frame := _hull_sprite.frame
			var old_flip := _hull_sprite.flip_h
			UnitVisuals.face_sprite(_hull_sprite, _hull_angle)
			if old_frame != _hull_sprite.frame or old_flip != _hull_sprite.flip_h: queue_redraw()
	if _turret_sprite != null and _turret_angle != _last_turret_angle:
		_last_turret_angle = _turret_angle
		UnitVisuals.face_sprite(_turret_sprite, _turret_angle)

func _update_visibility(delta: float) -> void:
	if _side != _player_side:
		var vis: bool = _fog.is_world_visible(position) if _fog.fog_enabled else true
		var vis_i := 1 if vis else 0
		if vis_i != _last_fog_vis:
			_last_fog_vis = vis_i
			_vis_cd = 0.0
		if _is_submerged or (_is_wing and cloaked):
			_vis_cd -= delta
			if _vis_cd <= 0.0:
				_vis_cd = 0.09
				var detected := vis and not hidden_from(0)
				if visible != detected: visible = detected
		elif not disguise.is_empty():
			if visible != vis: visible = vis
			_vis_cd -= delta
			if _vis_cd <= 0.0:
				_vis_cd = 0.09
				var masked := 1 if (vis and hidden_from(0)) else 0
				if masked != _last_vis_masked:
					_last_vis_masked = masked
					var texture := SpriteAtlas.get_unit_hull(disguise.id, disguise.faction) if masked == 1 else SpriteAtlas.get_unit_hull(entity_id, faction)
					if _hull_sprite.texture != texture:
						_hull_sprite.texture = texture
						queue_redraw()
		elif cloaked and vis:
			# Mirage tank appears like an innocent pine tree unless within close reveal range!
			_vis_cd -= delta
			if _vis_cd <= 0.0:
				_vis_cd = 0.09
				var detected: bool = world_ref.has_nearby_detector(position, GameData.Team.PLAYER, 105.0)
				if _disguise_sprite != null:
					if _disguise_sprite.visible == detected: queue_redraw()
					_disguise_sprite.visible = not detected
					_hull_sprite.visible = detected
					if _turret_sprite != null:
						_turret_sprite.visible = detected
					visible = true
		else:
			if visible != vis: visible = vis
			if _disguise_sprite != null and _disguise_sprite.visible:
				_disguise_sprite.visible = false
				_hull_sprite.visible = true
				if _turret_sprite != null:
					_turret_sprite.visible = true
	else:
		if not visible: visible = true
		if _disguise_sprite != null:
			if _disguise_sprite.visible != cloaked:
				_disguise_sprite.visible = cloaked
				_hull_sprite.visible = not cloaked
				if _turret_sprite != null:
					_turret_sprite.visible = not cloaked

func _set_cloaked(val: bool) -> void:
	if cloaked != val:
		cloaked = val
		queue_redraw()

func _process_harvester(delta: float) -> bool:
	return UnitHarvester.process_harvester(self, delta)

func _collect_ore(cell: Vector2i, delta: float) -> void:
	UnitHarvester.collect_ore(self, cell, delta)

func _approach_work_site(center: Vector2, reach: float, delta: float) -> bool:
	if path.is_empty() or _path_goal == center:
		var point: Vector2 = world_ref.battle_map.approach_point(position, center, reach)
		if point == Vector2.INF:
			target_entity = null
			target_bridge_id = -1
			order_mode = OrderMode.IDLE
			return false
		_request_path(point)
	return _approach_goal(delta)

func _back_away(point: Vector2, delta: float) -> bool:
	var away := point.direction_to(position)
	if away == Vector2.ZERO: away = Vector2.RIGHT
	if _move_direct(away, delta): return true
	# A shore or wall can block the shortest way out of the minimum range.
	for offset in _BACK_OFFSETS:
		if _move_direct(away.rotated(offset), delta): return true
	return false

func _cover_leader(delta: float) -> void:
	if _fire_cd > 0.0: return
	var weapon := _aa_weapon if not _aa_weapon.is_empty() else _active_weapon
	if _has_aa_intercept and _fx.has_interceptables() and _fx.intercept(self, weapon):
		_fire_cd += float(weapon.cooldown) * _vet_cd_mult
		return
	_acquire_enemy(_active_weapon)
	if target_entity == null: return
	weapon = get_active_weapon(target_entity)
	var distance := position.distance_to(target_entity.position)
	if distance > field_range(weapon.range) or distance < float(weapon.get("min_range", 0)) or not has_firing_line(target_entity, weapon):
		target_entity = null
		return
	_aim_and_fire(target_entity, weapon, delta)

func _process_combat_and_move(delta: float) -> bool:
	var can_fire_now := not (is_air and _is_para_type) and not landed and not returning
	var w: Dictionary = _active_weapon if can_fire_now else {}
	if deployed and _is_desolator:
		if stance != Stance.SILENT: _radiate(w)
		return false
	var has_weapon: bool = can_fire_now and _aw_valid and controlled_unit == null
	if stance != Stance.SILENT and has_weapon and _fire_cd <= 0.0 and _has_aa_intercept and _fx.has_interceptables():
		var defense: Dictionary = _aa_weapon if not _aa_weapon.is_empty() else w
		if _fx.intercept(self, defense):
			_fire_cd += float(defense.cooldown) * _vet_cd_mult

	if stance == Stance.SILENT and order_mode not in [OrderMode.ATTACK_TARGET, OrderMode.ATTACK_GROUND, OrderMode.ATTACK_MOVE]:
		return _advance_route(delta)
	if order_mode == OrderMode.MOVE and (not has_turret or is_air or _is_naval or _aw_min_range > 0):
		return _advance_route(delta)
	if order_mode == OrderMode.ATTACK_GROUND:
		return _attack_ground(w, delta)
	if order_mode == OrderMode.ATTACK_TARGET:
		if has_weapon: return _attack_selected(w, delta)
		_clear_current_order()
		if not orders.is_empty(): return false
	if has_weapon:
		if _is_cutter and order_mode == OrderMode.PATROL and not _depth_weapon.is_empty() and _fire_cd <= 0.0 and not _fx.has_sortie(self):
			var plane := _fx.launch_sortie(self, position, self, position, _depth_weapon.damage * _vet_dmg_mult, false)
			plane.patrol_time = 0.001
		if target_entity != null or _scan_timer <= 0.0: _acquire_enemy(w)
		if target_entity != null: return _engage_enemy(w, delta)
	return _advance_route(delta)

func _radiate(w: Dictionary) -> void:
	if _fire_cd <= 0.0:
		_fire_cd += _aw_cooldown * _vet_cd_mult
		var splash: float = float(w.splash)
		var splash2 := splash * splash
		for victim: Unit in _spatial.nearby_units(position, splash):
			if not victim.is_alive or victim.is_air or victim._is_naval or victim._side == _side: continue
			if position.distance_squared_to(victim.position) <= splash2:
				world_ref.fire_weapon(self, victim, w, position, _aw_damage * _vet_dmg_mult)

func _attack_ground(w: Dictionary, delta: float) -> bool:
	if not GameData.can_force_fire(w):
		order_mode = OrderMode.IDLE
		return false
	var dist: float = position.distance_to(target_pos)
	if dist <= field_range(_aw_range) and dist >= _aw_min_range:
		_aim_and_fire_pos(target_pos, w, delta)
		return false
	elif dist < _aw_min_range:
		return _back_away(target_pos, delta)
	else:
		return _follow_route(target_pos, delta)

func _attack_selected(w: Dictionary, delta: float) -> bool:
	var w_range := _aw_range
	var min_range := _aw_min_range
	if _has_alt_weapon:
		w = get_active_weapon(target_entity)
		w_range = float(w.range)
		min_range = float(w.get("min_range", 0.0))
	var tpos: Vector2 = target_entity.position
	var dist: float = position.distance_to(tpos)
	if uses_c4(target_entity):
		if dist <= target_entity.radius + 26.0:
			if _fire_cd > 0.0: return false
			var c4_dmg: float = def_data.c4_damage * _vet_dmg_mult
			_fx.spawn_explosion(tpos, 42.0, true)
			_fx.spawn_popup(tpos, tr("UNIT_C4"), Color(1.0, 0.55, 0.15))
			target_entity.take_damage(c4_dmg, "c4", team, self)
			_fire_cd += 0.8
			return false
		return _follow_route(tpos, delta, true)
	if _is_terror_drone and _try_terror_infest(target_entity, dist, w_range):
		return false

	var effective_range: float = field_range(w_range) + (target_entity.radius if target_entity.is_building() else 0.0)
	if dist <= effective_range and dist >= min_range and ((not _aw_needs_water_line and not _has_alt_weapon) or has_firing_line(target_entity, w)):
		_aim_and_fire_pos(tpos, w, delta, target_entity)
		return false
	elif dist < min_range:
		return _back_away(tpos, delta)
	else:
		return _follow_route(tpos, delta, true)

func _acquire_enemy(w: Dictionary) -> void:
	if target_entity != null:
		var valid := is_instance_valid(target_entity) and target_entity.is_alive and not target_entity.is_queued_for_deletion() and target_entity._side != _side
		if valid and maneuver.has("area") and not maneuver.area.has_point(target_entity.position): valid = false
		if valid and target_entity.incoming_damage >= target_entity.hp: valid = false
		if valid:
			if target_entity is Unit:
				var tu := target_entity as Unit
				if _has_alt_weapon or can_capture or _is_spy:
					valid = can_target(tu)
				elif (tu.cloaked or tu._is_submerged or not tu.disguise.is_empty()) and tu.hidden_from(team):
					valid = false
				else:
					if tu.is_air: valid = _aw_can_air
					elif _aw_air_only: valid = false
					elif _aw_inf_only: valid = tu.is_infantry
					elif _aw_veh_only: valid = not tu.is_infantry and not tu._is_naval and not tu._is_air_def
					elif _aw_special_proj: valid = tu.can_be_hit_by(w)
					elif tu._is_submerged: valid = _aw_anti_sub
					elif _aw_naval_only: valid = tu._is_naval and _map.get_tile(_map.world_to_cell(tu.position)) == GameData.TileType.WATER
			else:
				valid = can_target(target_entity)
			if valid and _fog.fog_enabled:
				if _side == _player_side:
					valid = _fog.is_world_visible(target_entity.position)
				else:
					valid = world_ref.commanders[team].has_contact(target_entity)
		if not valid:
			target_entity = null
			_scan_timer = 0.0
	if target_entity == null and _scan_timer <= 0.0:
		_scan_timer = _scan_interval * (1.4 if order_mode == OrderMode.IDLE and not selected else 1.0)
		var scan_r := field_range(maxf(_aw_range, _aa_range)) if order_mode == OrderMode.IDLE or order_mode == OrderMode.MOVE or order_mode == OrderMode.FOLLOW else guard_radius()
		if maneuver.has("area"):
			var area: Rect2 = maneuver.area
			scan_r = maxf(scan_r, position.distance_to(area.get_center()) + area.size.length() * 0.5)
		target_entity = world_ref.find_best_target(position, scan_r, team, false, w, self)
		focus_armor = ""
		if target_entity != null: _repath_timer = 0.0

func _engage_enemy(w: Dictionary, delta: float) -> bool:
	var w_range := _aw_range
	var min_range := _aw_min_range
	if _has_alt_weapon:
		w = get_active_weapon(target_entity)
		w_range = float(w.range)
		min_range = float(w.get("min_range", 0.0))
	var tpos: Vector2 = target_entity.position
	var d2: float = position.distance_squared_to(tpos)
	if _is_terror_drone and _try_terror_infest(target_entity, sqrt(d2), w_range):
		return false
	var eff_r: float = field_range(w_range) + (target_entity.radius if target_entity.is_building() else 0.0)
	if _aw_min_range > 0 and not _is_naval and order_mode in [OrderMode.ATTACK_MOVE, OrderMode.PATROL, OrderMode.GUARD] and d2 < (min_range + 36.0) ** 2:
		if order_mode != OrderMode.GUARD or position.distance_squared_to(target_pos) < 160.0 ** 2:
			if _back_away(tpos, delta): return true
	if (min_range > 0.0 and d2 < min_range * min_range) or ((_aw_needs_water_line or _has_alt_weapon) and not has_firing_line(target_entity, w)):
		target_entity = null
	elif d2 <= eff_r * eff_r:
		_aim_and_fire_pos(tpos, w, delta, target_entity)
		if order_mode == OrderMode.MOVE: return _advance_route(delta)
		return false
	else:
		var leash := 288.0 if stance == Stance.AGGRESSIVE else 160.0
		var post_distance := position.distance_squared_to(target_pos)
		var returning_to_post := _path_goal == target_pos and post_distance > 144.0 and path_idx < path.size()
		var can_pursue := order_mode != OrderMode.GUARD or (not returning_to_post and post_distance < leash * leash)
		var close_attack := order_mode != OrderMode.IDLE and (_is_guard_dog or _is_squid) and d2 <= float(sight_range * GameData.TILE_SIZE) * float(sight_range * GameData.TILE_SIZE)
		var adv_r := maxf(eff_r + 120.0, guard_radius()) if stance == Stance.AGGRESSIVE else eff_r + 120.0
		var advancing := (order_mode == OrderMode.ATTACK_MOVE or order_mode == OrderMode.PATROL or order_mode == OrderMode.GUARD) and d2 <= adv_r * adv_r
		if can_pursue and (close_attack or advancing or maneuver.has("area")):
			return _follow_route(tpos, delta, true)
		target_entity = null
	return _advance_route(delta)

func _advance_route(delta: float) -> bool:
	if order_mode == OrderMode.MOVE or order_mode == OrderMode.ATTACK_MOVE or order_mode == OrderMode.PATROL:
		var moved := _follow_route(target_pos, delta)
		if path_idx > 0 and path_idx == path.size():
			if order_mode == OrderMode.PATROL and orders.is_empty():
				var prev := target_pos
				target_pos = patrol_end
				patrol_end = prev
				_request_path(target_pos)
			elif maneuver.has("heading") and absf(angle_difference(_hull_angle, maneuver.heading)) > 0.01:
				_hull_angle = rotate_toward(_hull_angle, maneuver.heading, delta * 6.5 / drive_weight)
			else:
				order_mode = OrderMode.IDLE
		if has_turret and target_entity == null:
			_turret_angle = rotate_toward(_turret_angle, _hull_angle, delta * 5.0)
		return moved

	if order_mode == OrderMode.GUARD and position.distance_squared_to(target_pos) > 144.0:
		return _follow_route(target_pos, delta)

	return false

func has_firing_line(target: EntityBase, weapon: Dictionary) -> bool:
	if not GameData.WATER_LINE_PROJ.has(weapon.get("proj_type", "")): return true
	return _map.clear_water_line(position, target.position, target)

func _try_terror_infest(target: EntityBase, dist: float, w_range: float) -> bool:
	if not _is_terror_drone or not (target is Unit):
		return false
	var host := target as Unit
	if dist <= w_range + host.radius and host.can_be_infested_by(team):
		return host.infest_with(self)
	return false

func has_squad_support() -> bool:
	if entity_id != "pla" or is_air: return false
	const REACH := 3.0 * GameData.TILE_SIZE
	const REACH2 := REACH * REACH
	var upos := position
	var x0 := maxi(0, floori((upos.x - REACH) * SpatialIndex.INV_BUCKET))
	var y0 := maxi(0, floori((upos.y - REACH) * SpatialIndex.INV_BUCKET))
	var x1 := mini(SpatialIndex.GRID_W - 1, floori((upos.x + REACH) * SpatialIndex.INV_BUCKET))
	var y1 := mini(SpatialIndex.GRID_H - 1, floori((upos.y + REACH) * SpatialIndex.INV_BUCKET))
	var grid := _spatial.grid
	var nearby := 0
	for y in range(y0, y1 + 1):
		var row := y * SpatialIndex.GRID_W
		for x in range(x0, x1 + 1):
			var arr = grid[row + x]
			if arr == null: continue
			for other: Unit in arr:
				if other == self or other.team != team or other.entity_id != "pla" or not other.is_alive or other.is_air: continue
				if upos.distance_squared_to(other.position) > REACH2: continue
				nearby += 1
				if nearby == 2: return true
	return false

func muzzle_height() -> float:
	# The rifle sits above the sprite center when the soldier shoulders it.
	if is_infantry and not is_air and _prone <= 0.0: return _sprite_lift * 1.5
	return -_turret_rest.y if has_turret else _sprite_lift

func _aim_and_fire(enemy: EntityBase, w: Dictionary, delta: float) -> void:
	_aim_and_fire_pos(enemy.position, w, delta, enemy)

func _aim_and_fire_pos(aim_pos: Vector2, w: Dictionary, delta: float, target: EntityBase = null) -> void:
	if _is_cutter and w.proj_type == "depth_charge" and _fx.has_sortie(self): return
	var use_cached := w == _active_weapon
	if (use_cached and _aw_is_air_strike) or (not use_cached and w.proj_type == "air_strike"):
		if _fx.has_sortie(self): return
	var aim_ang: float = position.angle_to_point(aim_pos)
	if has_turret:
		_turret_angle = rotate_toward(_turret_angle, aim_ang, delta * 8.5 / sqrt(drive_weight))
	else:
		_hull_angle = rotate_toward(_hull_angle, aim_ang, delta * 8.5)

	# The follow-up uses the same aim, range and order checks, without restarting reload.
	var follow_up: bool = _burst_delay > 0.0 and _burst_delay <= delta and w.proj_type in ["shell", "dual_shell"]
	if _fire_cd <= 0.0 or follow_up:
		var active_ang := _turret_angle if has_turret else _hull_angle
		var angle_diff: float = absf(angle_difference(active_ang, aim_ang))
		if angle_diff <= 0.35:
			var cd: float = _aw_cooldown if use_cached else float(w["cooldown"])
			var base_dmg: float = _aw_damage if use_cached else float(w["damage"])
			if has_squad_support(): cd *= 0.75
			if follow_up:
				base_dmg *= 0.35
			else:
				_last_reload = cd * _vet_cd_mult
				_fire_cd += _last_reload
				if vet_rank >= 2 and w.proj_type in ["shell", "dual_shell"] and entity_id in ["grizzly_tank", "rhino_tank", "type99", "apocalypse_tank", "tank_destroyer"]:
					_burst_delay = BURST_INTERVAL
			var muzzle: Vector2 = position + Vector2.from_angle(active_ang) * (radius + 2.0)
			if visible and is_infantry and not is_air: _recoil = 0.16
			if visible and not is_air and not _is_fleet and w.proj_type in ["bullet", "shell", "dual_shell"]:
				if _turret_sprite != null: _recoil = 0.16
				var tip := muzzle - Vector2(0, muzzle_height())
				var axis := Vector2.from_angle(active_ang)
				var flash := 7.0 if is_infantry else 12.0
				_fx.spawn_beam(tip, tip + axis * (flash + 2.0 * vet_rank), ProjectileFX.TRACERS[vet_rank], flash * 0.42, 0.095)
				if is_infantry and vet_rank >= 2:
					for side in [-1, 1]:
						_fx.spawn_beam(tip, tip + axis.rotated(0.58 * side) * 7.0, Color("86eaff"), 1.6)
			var dmg: float = base_dmg * _vet_dmg_mult
			if (use_cached and _aw_is_detonate) or (not use_cached and w.proj_type == "detonate"):
				last_attacker = null  # A previous hit did not cause this detonation.
				_destroy(team)
				return
			if target != null:
				world_ref.fire_weapon(self, target, w, muzzle, dmg)
			else:
				world_ref.fire_weapon_at_pos(self, aim_pos, w, muzzle, dmg)
			if _is_wing: _begin_return(true)

func _step_along_path(delta: float) -> bool:
	return UnitMovement.step_along_path(self, delta)

func _passable(point: Vector2) -> bool:
	return UnitMovement.passable(self, point)

func _move_direct(dir: Vector2, delta: float, remaining := INF, ground_route := false) -> bool:
	return UnitMovement.move_direct(self, dir, delta, remaining, ground_route)

func _check_crush_infantry() -> void:
	UnitMovement.check_crush_infantry(self)

func erase_from_time(attacker: EntityBase) -> void:
	last_attacker = attacker
	world_ref.fx.spawn_popup(position, tr("UNIT_ERASE"), Color("55ffe4"))
	_destroy(attacker.team)

func _on_destroyed(attacker_team: int) -> void:
	UnitEffects.on_destroyed(self, attacker_team)

func _draw() -> void:
	if not is_queued_for_deletion(): UnitVisuals.draw_unit(self)
