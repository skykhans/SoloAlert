class_name Unit
extends EntityBase
## Tactical unit supporting A* navigation, separation, turrets, harvesting, deploy, cloak, and capture.

const UnitHarvester := preload("res://scripts/world/entities/unit_harvester.gd")
const UnitVisuals := preload("res://scripts/world/entities/unit_visuals.gd")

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
var deployed: bool = false:
	set(value):
		deployed = value
		_refresh_active_weapon_cache()
var cloaked: bool = false
var disguise: Dictionary = {}
var controller: Unit
var controlled_unit: Unit
var original_team := -1
var sonar_mark := 0.0
var chrono_lock := 0.0
var grip_left := 0.0
var gripped_by: Unit
var _blink_cd: float = 0.0

var order_mode: int = OrderMode.IDLE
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

var path: PackedVector2Array = PackedVector2Array()
var path_idx: int = 0
var _path_goal := Vector2.INF
var _repath_timer: float = 0.0
var _scan_timer: float = 0.0
var _scan_interval: float = 0.25
var _repath_interval: float = 0.5
var _cloak_idle_time: float = 0.0
var _hull_angle: float = 0.0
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
var _sprite_lift := 0.0
var _wake: Polygon2D
var _rotor: Node2D
var _turret_sprite: Sprite2D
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
var _is_tanya: bool = false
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
	return not can_harvest and not can_capture and (not _base_weapon.is_empty() or def_data.has("c4_building_damage"))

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
	_is_wing = u_id == "wing"
	_is_cutter = u_id == "cutter"
	_is_ferry = u_id == "ferry"
	_is_desolator = u_id == "desolator"
	_is_para_type = u_id == "gi" or u_id == "conscript"
	_is_tanya = u_id == "tanya"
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
	_rider_arms = {}
	var rider_id: String = "" if passengers.is_empty() else passengers[0].id
	sight_range = def_data.sight + (3 if rider_id == "spy" else 0)
	def_data.detect_spy = rider_id == "guard_dog"
	if rider_id != "" and rider_id != "guard_dog" and rider_id != "spy":
		var rider: Dictionary = GameData.UNITS[rider_id]
		_rider_arms = GameData.faction_item(rider, rider.faction, "")
	_cache_arms()
	var mount := "repair" if is_repair_vehicle() else str(get_active_weapon().proj_type)
	if rider_id == "flak_trooper" or rider_id == "sniper" or rider_id == "guard_dog" or rider_id == "spy":
		mount = rider_id
	_turret_sprite.texture = SpriteAtlas.get_unit_turret(entity_id, faction, "" if mount == "rocket" else mount)
	if not _mount_supports(order_mode, target_entity): _clear_current_order()
	for i in range(orders.size() - 1, -1, -1):
		if not _mount_supports(orders[i].mode, orders[i].value): orders.remove_at(i)

func _mount_supports(mode: int, target: Variant) -> bool:
	match mode:
		OrderMode.SERVICE: return is_repair_vehicle()
		OrderMode.ATTACK_TARGET: return is_instance_valid(target) and can_target(target)
		OrderMode.ATTACK_GROUND: return GameData.can_force_fire(get_active_weapon())
	return true

func get_active_weapon(enemy: EntityBase = null) -> Dictionary:
	if is_parachuting() or landed or returning: return {}
	if enemy != null and is_instance_valid(enemy) and enemy is Unit:
		var eu := enemy as Unit
		if eu.is_air and not _aa_weapon.is_empty(): return _aa_weapon
		if eu._is_submerged and not _depth_weapon.is_empty(): return _depth_weapon
	if (deployed or not _rider_arms.is_empty()) and not _deployed_weapon.is_empty(): return _deployed_weapon
	return _base_weapon

func _switch_team(owner_team: int) -> void:
	world_ref._forget_entity(self)
	order_stop()
	team = owner_team
	if parasite_team >= 0 and world_ref.allied(team, parasite_team): _release_parasite(false)
	if not demolition.is_empty() and world_ref.allied(team, demolition.team): disarm()
	_set_cloaked(false)
	_cloak_idle_time = 0.0
	queue_redraw()

func take_control(victim: Unit) -> void:
	if not can_target(victim) or get_active_weapon(victim).get("proj_type") != "control": return
	controlled_unit = victim
	victim.controller = self
	victim.original_team = victim.team
	victim._switch_team(team)
	target_entity = null
	if order_mode in [OrderMode.ATTACK_TARGET, OrderMode.ATTACK_MOVE, OrderMode.PATROL]: _clear_current_order()
	if team == GameData.Team.PLAYER or victim.original_team == GameData.Team.PLAYER:
		var result := "已接管" if team == GameData.Team.PLAYER else "敌军接管了"
		world_ref.status_message.emit(result + victim.display_name, Color("d3a6ff"))
	world_ref.hud_dirty.emit()

func check_control_link() -> void:
	if controlled_unit == null: return
	if controlled_unit.iron_curtain_timer > 0.0 or position.distance_to(controlled_unit.position) > sight_range * GameData.TILE_SIZE:
		release_control()
	else:
		queue_redraw()

func release_control() -> void:
	var victim := controlled_unit
	controlled_unit = null
	victim.controller = null
	if victim.is_alive: victim._switch_team(victim.original_team)
	victim.original_team = -1
	_fire_cd = GameData.UNITS.psion.weapon.cooldown * get_cooldown_mult()
	queue_redraw()
	world_ref.hud_dirty.emit()

func get_speed_mult() -> float:
	if grip_left > 0.0: return super.get_speed_mult() * 0.45
	return super.get_speed_mult() * (0.78 if parasite_team >= 0 else 1.0)

func _grip_active() -> bool:
	if not is_instance_valid(gripped_by) or not gripped_by.is_alive or gripped_by.chrono_lock > 0.0 or gripped_by.target_entity != self: return false
	if iron_curtain_timer > 0.0 or gripped_by.sonar_mark > 0.0 or not can_be_hit_by(GameData.UNITS.squid.weapon): return false
	return position.distance_to(gripped_by.position) <= GameData.UNITS.squid.weapon.range + radius and gripped_by.has_firing_line(self, GameData.UNITS.squid.weapon)

func break_grip() -> void:
	grip_left = 0.0
	gripped_by = null
	queue_redraw()

func can_be_infested_by(attacker_team: int) -> bool:
	return is_alive and iron_curtain_timer <= 0.0 and not is_infantry and not _is_air_def and not _is_naval and not _is_drone and parasite_team < 0 and world_ref != null and not world_ref.allied(team, attacker_team)

func infest_with(drone: Unit) -> bool:
	if not drone.is_alive or drone.entity_id != "terror_drone" or drone._fire_cd > 0.0 or drone.chrono_lock > 0.0 or not drone.demolition.is_empty() or not can_be_infested_by(drone.team):
		return false
	parasite_team = drone.team
	parasite_faction = drone.faction
	parasite_hp = drone.hp
	parasite_rank = drone.vet_rank
	parasite_xp = drone.xp
	_parasite_tick = 0.55
	if world_ref != null and world_ref.fx != null:
		world_ref.fx.spawn_popup(global_position, "无人机寄生!", Color(1.0, 0.35, 0.25))
		AudioSynth.play_at(world_ref, "tesla", global_position, -1.0)
	if team == GameData.Team.PLAYER and world_ref != null:
		world_ref.notify_under_attack(self)
	drone.is_alive = false
	if world_ref != null:
		world_ref._remove_entity(drone)
	queue_redraw()
	return true

func _clear_parasite() -> void:
	parasite_team = -1
	parasite_faction = ""
	parasite_hp = 0.0
	parasite_rank = 0
	parasite_xp = 0.0
	_parasite_tick = 0.0
	queue_redraw()

func _release_parasite(host_destroyed: bool) -> void:
	var drone: Unit = world_ref.spawn_unit(parasite_team, "terror_drone", global_position, parasite_faction)
	drone.vet_rank = parasite_rank
	drone.xp = parasite_xp
	if parasite_rank == 1: drone.max_hp = round(drone.base_max_hp * 1.25)
	elif parasite_rank >= 2: drone.max_hp = round(drone.base_max_hp * 1.55)
	drone.hp = parasite_hp
	if parasite_rank >= 2 and drone.hp < drone.max_hp:
		drone._wake_process()
	_clear_parasite()
	if host_destroyed: drone.gain_xp(120.0)
	world_ref.fx.spawn_popup(global_position, "寄生体脱离", Color(1.0, 0.35, 0.25))

func purge_parasite() -> void:
	if parasite_team < 0: return
	world_ref.record_losses(parasite_team, team, 1)
	_clear_parasite()
	world_ref.fx.spawn_popup(global_position, "清除寄生无人机!", Color(0.35, 0.98, 0.55))
	AudioSynth.play("repair", -2.0)

func take_damage(amount: float, damage_type: String, attacker_team: int, attacker_ref: EntityBase = null) -> void:
	var dmg: float = amount
	if deployed and entity_id == "gi":
		dmg *= 0.65
	super.take_damage(dmg, damage_type, attacker_team, attacker_ref)

var orders: Array = []
var pace := 0.0
var patrol_end := Vector2.ZERO
var leader: Unit

func issue(mode: int, value: Variant, append := false, speed := 0.0) -> void:
	var cmd := {"mode": mode, "value": value, "speed": speed}
	if entity_id == "wing" and not ready_for_orders():
		if not append: orders.clear()
		orders.append(cmd)
		return
	if append and (order_mode not in [OrderMode.IDLE, OrderMode.GUARD] or not orders.is_empty()):
		orders.append(cmd)
		return
	orders.clear()
	_execute(cmd)

func _execute(cmd: Dictionary) -> void:
	pace = cmd.speed
	leader = null
	var arg = cmd.value
	match cmd.mode:
		OrderMode.MOVE: order_move(arg)
		OrderMode.ATTACK_MOVE: order_attack_move(arg)
		OrderMode.ATTACK_TARGET:
			if is_instance_valid(arg): order_attack(arg)
		OrderMode.ATTACK_GROUND: order_attack_ground(arg)
		OrderMode.REPAIR_BRIDGE: order_repair_bridge(arg)
		OrderMode.HARVEST: order_harvest_cell(arg)
		OrderMode.RETURN_ORE:
			if is_instance_valid(arg): order_return_refinery(arg)
		OrderMode.PATROL:
			patrol_end = global_position
			order_attack_move(arg)
			order_mode = OrderMode.PATROL
		OrderMode.SERVICE, OrderMode.SEEK_SERVICE:
			if is_instance_valid(arg) and can_order_service(cmd.mode, arg):
				var point := Logistics.service_point(self, arg) if cmd.mode == OrderMode.SERVICE else Logistics.service_point(arg, self)
				if point == Vector2.INF:
					if team == GameData.Team.PLAYER: world_ref.status_message.emit("没有可达的服务位置", Color.ORANGE)
					return
				order_move(point)
				target_pos = arg.position
				target_entity = arg
				order_mode = cmd.mode
				service_since = -1.0
		OrderMode.CHARGE:
			if can_charge(arg):
				var point: Vector2 = world_ref.battle_map.approach_point(position, arg.position, def_data.weapon.range)
				if point == Vector2.INF: return
				order_move(point)
				target_entity = arg
				order_mode = OrderMode.CHARGE
		OrderMode.BOARD:
			if is_instance_valid(arg) and Logistics.accepts(arg, self):
				var pickup := Logistics.boarding_point(self, arg)
				if pickup == Vector2.INF: return
				order_move(pickup)
				target_pos = arg.position
				target_entity = arg
				order_mode = OrderMode.BOARD
		OrderMode.FOLLOW:
			if is_instance_valid(arg) and can_follow(arg):
				order_move(arg.global_position)
				leader = arg
				order_mode = OrderMode.FOLLOW

func can_order_service(mode: int, other: EntityBase) -> bool:
	if mode == OrderMode.SERVICE:
		return other is Unit and Logistics.can_service(self, other)
	return other is Building and Logistics.can_service(other, self)

func _process_service(delta: float) -> bool:
	if is_instance_valid(target_entity) and not target_entity.is_queued_for_deletion() and can_order_service(order_mode, target_entity):
		var repairing := order_mode == OrderMode.SERVICE
		var arrived := position.distance_to(target_entity.position) <= Logistics.VEHICLE_RANGE if repairing else Logistics.at_facility(target_entity, self)
		if arrived:
			path.clear()
			return false
		service_since = -1.0
		if is_naval():
			if not path.is_empty(): return _approach_goal(delta)
			var berth := Logistics.service_point(target_entity, self)
			if berth != Vector2.INF:
				_request_path(berth)
				return false
		else:
			return _approach_entity(Logistics.service_range(self if repairing else target_entity), delta)
	target_entity = null
	order_mode = OrderMode.IDLE
	service_since = -1.0
	return false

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
	return entity_id == "tesla_trooper" and is_instance_valid(tower) and tower.is_alive and not tower.is_queued_for_deletion() and tower.entity_id == "tesla_coil" and tower.team == team

func charging_in_range() -> bool:
	return is_alive and not is_queued_for_deletion() and chrono_lock <= 0.0 and order_mode == OrderMode.CHARGE and can_charge(target_entity) and position.distance_to(target_entity.position) <= def_data.weapon.range

func _charge(delta: float) -> bool:
	if not can_charge(target_entity):
		target_entity = null
		order_mode = OrderMode.IDLE
		return false
	if not charging_in_range(): return _approach_work_site(target_entity.position, def_data.weapon.range, delta)
	_hull_angle = position.angle_to_point(target_entity.position)
	if _fire_cd <= 0.0:
		world_ref.fx.spawn_tesla_arc(position, target_entity.position, 3.0)
		_fire_cd += def_data.weapon.cooldown * get_cooldown_mult()
	return false

func _board(delta: float) -> bool:
	if not is_instance_valid(target_entity) or target_entity.is_queued_for_deletion() or not Logistics.accepts(target_entity, self):
		target_entity = null
		order_mode = OrderMode.IDLE
		return false
	if position.distance_to(target_entity.position) <= target_entity.radius + 35.0:
		Logistics.board(self, target_entity)
		return false
	return _approach_entity(target_entity.radius + 35.0, delta)

func can_travel_to(dest: Vector2) -> bool:
	var map: BattleMap = world_ref.battle_map
	var cell := map.world_to_cell(dest)
	if not map.in_bounds(cell): return false
	if def_data.get("is_air", false): return true
	if is_naval():
		var route := map.water_route(position, dest, entity_id == "ferry")
		return not route.is_empty() and map.world_to_cell(route[-1]) == cell
	return map.can_walk_between(map.find_nearest_walkable(map.world_to_cell(position), 4), cell)

func can_follow(other: Unit) -> bool:
	if not other.is_alive or not world_ref.allied(team, other.team): return false
	var cursor := other
	var seen := {}
	while is_instance_valid(cursor):
		if cursor == self or seen.has(cursor): return false
		if cursor.order_mode != OrderMode.FOLLOW: break
		seen[cursor] = true
		cursor = cursor.leader
	return true

func _follow(delta: float) -> bool:
	if not is_instance_valid(leader) or not leader.is_alive or leader.is_queued_for_deletion() or not world_ref.allied(team, leader.team):
		leader = null
		order_mode = OrderMode.IDLE
		return false
	target_pos = leader.position
	if position.distance_to(target_pos) < 65.0:
		if not orders.is_empty():
			leader = null
			order_mode = OrderMode.IDLE
		return false
	if _repath_timer <= 0.0 and (path.is_empty() or _arrived()) and not can_travel_to(target_pos):
		leader = null
		order_mode = OrderMode.IDLE
		return false
	return _follow_route(target_pos, delta, true)

func order_move(dest: Vector2) -> void:
	if deployed:
		deployed = false
		queue_redraw()
	target_entity = null
	target_pos = dest
	order_mode = OrderMode.MOVE
	_request_path(dest)

func order_attack_move(dest: Vector2) -> void:
	_scan_timer = 0.0
	if deployed:
		deployed = false
		queue_redraw()
	target_entity = null
	target_pos = dest
	order_mode = OrderMode.ATTACK_MOVE
	_request_path(dest)

func cancel_charging(tower: Building = null) -> void:
	if order_mode == OrderMode.CHARGE and (tower == null or target_entity == tower): _clear_current_order()
	for i in range(orders.size() - 1, -1, -1):
		if orders[i].mode == OrderMode.CHARGE and (tower == null or orders[i].value == tower): orders.remove_at(i)

func cancel_site_orders(site: Building) -> void:
	if order_mode == OrderMode.CAPTURE_OR_REPAIR and target_entity == site: _clear_current_order()
	for i in range(orders.size() - 1, -1, -1):
		if orders[i].mode == OrderMode.ATTACK_TARGET and orders[i].value == site: orders.remove_at(i)

func can_target(enemy: EntityBase) -> bool:
	if not is_instance_valid(enemy) or not enemy.is_alive or enemy.is_queued_for_deletion() or controlled_unit != null: return false
	if can_capture and enemy.is_building():
		return enemy.entity_id != "outpost" and (not world_ref.allied(enemy.team, team) or enemy.hp < enemy.max_hp or not enemy.demolition.is_empty())
	if world_ref.allied(team, enemy.team): return false
	if enemy is Unit and enemy.hidden_from(team): return false
	if entity_id == "spy":
		if enemy.team == GameData.Team.NEUTRAL: return false
		if enemy is Unit: return enemy.is_infantry and not enemy.is_air and enemy.entity_id not in ["guard_dog", "spy"]
		return world_ref.can_infiltrate(team, enemy)
	var w: Dictionary = def_data.weapon if entity_id == "wing" or is_parachuting() else get_active_weapon(enemy)
	return not w.is_empty() and enemy.can_be_hit_by(w)

func order_attack(enemy: EntityBase) -> void:
	if not can_target(enemy): return
	if entity_id == "spy" and enemy is Unit:
		_clear_current_order()
		disguise = {"id": enemy.entity_id, "faction": enemy.faction, "team": enemy.team}
		_last_vis_masked = -1
		if team == GameData.Team.PLAYER: world_ref.status_message.emit("已伪装为%s" % enemy.display_name, Color.SKY_BLUE)
		return
	if (can_capture or entity_id == "spy") and enemy.is_building():
		var point: Vector2 = world_ref.battle_map.approach_point(position, enemy.position, enemy.radius + 26.0)
		if point == Vector2.INF: return
		order_move(point)
		target_entity = enemy
		order_mode = OrderMode.CAPTURE_OR_REPAIR
		return
	if deployed:
		var eff_r: float = float(get_active_weapon().get("range", 180.0)) + (enemy.radius if enemy.is_building() else 0.0)
		if entity_id == "desolator" or global_position.distance_to(enemy.global_position) > eff_r:
			deployed = false
			queue_redraw()
	target_entity = enemy
	order_mode = OrderMode.ATTACK_TARGET
	var weapon := get_active_weapon(enemy)
	var reach: float = weapon.get("range", 0.0)
	if enemy.is_building():
		reach = enemy.radius + (26.0 if entity_id == "tanya" else reach)
	if position.distance_to(enemy.position) <= reach and has_firing_line(enemy, weapon):
		path.clear()
		path_idx = 0
		_repath_timer = 0.0
	else:
		_request_path(enemy.global_position)

func order_attack_ground(dest: Vector2) -> void:
	if deployed and entity_id == "gi":
		if global_position.distance_to(dest) > float(get_active_weapon().get("range", 195.0)):
			deployed = false
			queue_redraw()
	target_entity = null
	target_pos = dest
	path.clear()
	path_idx = 0
	order_mode = OrderMode.ATTACK_GROUND

func order_repair_bridge(bridge_id: int) -> void:
	if not can_capture or world_ref == null:
		return
	var br: Dictionary = world_ref.battle_map.get_bridge_by_id(bridge_id)
	if br.is_empty() or bool(br["intact"]):
		return
	var point: Vector2 = world_ref.battle_map.approach_point(position, br.center, BRIDGE_REPAIR_RANGE)
	if point == Vector2.INF: return
	order_move(point)
	target_bridge_id = bridge_id
	order_mode = OrderMode.REPAIR_BRIDGE

func order_harvest_cell(cell: Vector2i) -> void:
	UnitHarvester.order_harvest_cell(self, cell)

func order_return_refinery(ref: Building = null) -> void:
	UnitHarvester.order_return_refinery(self, ref)

func waiting_for_ore_route() -> bool:
	return UnitHarvester.waiting_for_ore_route(self)

func harvest_status() -> String:
	return UnitHarvester.harvest_status(self)

func order_stop() -> void:
	if entity_id == "carrier": world_ref.fx.recall_sortie(self)
	orders.clear()
	_clear_current_order()

func _clear_current_order() -> void:
	pace = 0.0
	leader = null
	path.clear()
	path_idx = 0
	target_entity = null
	target_bridge_id = -1
	order_mode = OrderMode.IDLE

func order_guard() -> void:
	order_stop()
	_scan_timer = 0.0
	target_pos = global_position
	order_mode = OrderMode.GUARD

func deployment_available() -> bool:
	if is_parachuting() or chrono_lock > 0.0: return false
	if controlled_unit != null: return true
	if entity_id == "mcv" and (parasite_team >= 0 or not demolition.is_empty()): return false
	if entity_id == "wing": return not landed and not returning
	if capacity > 0: return not passengers.is_empty()
	return can_deploy

func trigger_deploy() -> bool:
	if not deployment_available(): return false
	if controlled_unit != null:
		release_control()
		return true
	if entity_id == "wing":
		_begin_return()
		return true
	if capacity > 0:
		var aboard := passengers.size()
		Logistics.unload(self)
		return passengers.size() < aboard
	if entity_id in ["gi", "desolator"]:
		deployed = not deployed
		if deployed:
			order_stop()
		AudioSynth.play("click")
		queue_redraw()
		return true
	elif entity_id == "mcv" and world_ref != null:
		return world_ref.deploy_mcv(self)
	return false

func _request_path(dest: Vector2) -> void:
	_path_goal = dest
	_repath_timer = _repath_interval
	if _is_naval:
		path = world_ref.battle_map.water_route(position, dest, _is_ferry)
		path_idx = 0
		return
	if _is_air_def:
		path = PackedVector2Array([dest])
		path_idx = 0
		return
	path = world_ref.battle_map.find_path(position, dest)
	path_idx = 0
	if path.size() > 1 and position.distance_squared_to(path[0]) < 196.0:
		path_idx = 1

# A blocked route waits for a retry. A completed one keeps its final waypoint.
func _follow_route(dest: Vector2, delta: float, moving_target := false) -> bool:
	if (_path_goal != dest and not moving_target) or (_repath_timer <= 0.0 and (_path_goal != dest or path.is_empty())):
		_request_path(dest)
	return _step_along_path(delta)

func _arrived() -> bool:
	return not path.is_empty() and path_idx == path.size()

func is_parachuting() -> bool:
	return is_air and _is_para_type

func _set_upright_sprite(width: float, lift := 0.18) -> void:
	UnitVisuals.set_upright_sprite(self, width, lift)

func _face_sprite(sprite: Sprite2D, angle: float) -> void:
	UnitVisuals.face_sprite(sprite, angle)

func _draw_rotor() -> void:
	UnitVisuals.draw_rotor(_rotor)

func deck_muzzle(origin: Vector2) -> Vector2:
	return UnitVisuals.deck_muzzle(self, origin)

func _update_fleet(delta: float, moved: bool) -> void:
	UnitVisuals.update_fleet(self, delta, moved)

func hits_hull(world_pos: Vector2) -> bool:
	return _is_fleet and _hull_sprite.is_pixel_opaque(_hull_sprite.to_local(world_pos))

func selection_position() -> Vector2:
	return position + _hull_sprite.position - Vector2(0, _sprite_lift)

func begin_descent(height := DROP_HEIGHT) -> void:
	is_air = true
	air_altitude = height
	z_index = 25
	_hull_sprite.position.y = -air_altitude
	queue_redraw()

func _descend(delta: float) -> void:
	air_altitude = move_toward(air_altitude, 0.0, BattleMap.TS * delta)
	_hull_sprite.position.y = -air_altitude
	if air_altitude == 0.0:
		is_air = false
		z_index = 0
	queue_redraw()

func parking_position() -> Vector2:
	return airfield.position + Vector2(air_slot % 2 - 0.5, air_slot / 2 - 0.5) * 40.0

func has_air_slot() -> bool:
	return is_instance_valid(airfield) and airfield.is_alive and not airfield.is_queued_for_deletion() and airfield.team == team

func ready_for_orders() -> bool:
	return has_air_slot() and not returning and _fire_cd <= 0.0 and (not landed or fuel >= MAX_FUEL)

func _begin_return(resume_attack := false) -> void:
	if returning: return
	if resume_attack and orders.is_empty():
		if order_mode == OrderMode.ATTACK_TARGET and is_instance_valid(target_entity) and can_target(target_entity):
			orders.append({"mode": OrderMode.ATTACK_TARGET, "value": target_entity, "speed": pace})
		elif order_mode == OrderMode.ATTACK_MOVE:
			orders.append({"mode": OrderMode.ATTACK_MOVE, "value": target_pos, "speed": pace})
	_clear_current_order()
	returning = true

func _flight(delta: float) -> bool:
	if not has_air_slot():
		world_ref.reserve_air_slot(self)
		_begin_return(true)
	if landed:
		if returning or position.distance_to(airfield.position) > 40:
			_begin_return()
		elif fuel < MAX_FUEL or _fire_cd > 0.0:
			if airfield.is_powered():
				fuel = minf(MAX_FUEL, fuel + 6.0 * delta)
				_fire_cd = maxf(0.0, _fire_cd - delta)
			return true
		elif order_mode == OrderMode.IDLE:
			return true
		landed = false
		is_air = true
		z_index = 25
	air_altitude = move_toward(air_altitude, 24, 32 * delta)
	fuel = maxf(0, fuel - delta)
	if fuel <= 0 or (airfield != null and fuel * move_speed <= position.distance_to(parking_position())): _begin_return(true)
	if not returning: return false
	if airfield == null:
		if fuel <= 0:
			_fuel_dmg_acc += delta * 12.0
			var chunk := floorf(_fuel_dmg_acc)
			if chunk >= 1.0:
				_fuel_dmg_acc -= chunk
				take_damage(chunk, "siege", team)
		return true
	var pad := parking_position()
	_hull_angle = rotate_toward(_hull_angle, position.angle_to_point(pad), delta * 9.0)
	position = position.move_toward(pad, move_speed * delta)
	air_altitude = minf(air_altitude, position.distance_to(pad) * 0.27)
	if position == pad:
		_clear_current_order()
		landed = true
		returning = false
		is_air = false
		z_index = 1
	return true

func _physics_process(delta: float) -> void:
	if not is_alive or is_queued_for_deletion() or world_ref == null:
		return

	if not _is_wing: advance_cooldown(delta)
	elif not landed and _fire_cd > 0.0: _begin_return(true)
	if controlled_unit != null: check_control_link()
	if _repath_timer > 0.0: _repath_timer = maxf(0.0, _repath_timer - delta)
	_scan_timer -= delta
	if sonar_mark > 0.0 or grip_left > 0.0:
		sonar_mark = maxf(0.0, sonar_mark - delta)
		grip_left = maxf(0.0, grip_left - delta)
		if grip_left > 0.0 and not _grip_active(): grip_left = 0.0
		if grip_left == 0.0: gripped_by = null
		queue_redraw()

	# Self-healing (Tanya / Apocalypse Tank)
	if _self_heal > 0.0 and hp < max_hp:
		heal(_self_heal * delta)

	# Terror Drone parasitic internal damage
	if parasite_team >= 0 and is_alive:
		if iron_curtain_timer > 0.0:
			purge_parasite()
		else:
			_parasite_tick -= delta
			if _parasite_tick <= 0.0:
				_parasite_tick += 0.65
				world_ref.fx.spawn_smoke(position, true)
				var tick_dmg: float = 42.0 * (1.25 if parasite_rank >= 1 else 1.0)
				take_damage(tick_dmg, "chrono", parasite_team, null)
				if not is_alive:
					return

	if chrono_lock > 0.0:
		if iron_curtain_timer > 0.0: chrono_lock = 0.0
		var frozen := minf(chrono_lock, delta)
		chrono_lock -= frozen
		delta -= frozen
		queue_redraw()
		if delta <= 0.0: return
	if _blink_cd > 0.0: _blink_cd = maxf(0.0, _blink_cd - delta)
	var moved: bool = false
	if order_mode == OrderMode.ATTACK_TARGET and (not is_instance_valid(target_entity) or not can_target(target_entity)):
		_clear_current_order()
		# A cancelled focus order must not redirect the same shot to another target.
		_scan_timer = delta
	if order_mode == OrderMode.IDLE and not orders.is_empty() and (not _is_wing or ready_for_orders()):
		pace = 0.0
		while order_mode == OrderMode.IDLE and not orders.is_empty():
			_execute(orders.pop_front())
	elif order_mode == OrderMode.IDLE and pace != 0.0 and (not _is_wing or ready_for_orders()):
		pace = 0.0
	if is_repair_vehicle(): Logistics.service(self, delta)
	if is_parachuting():
		_descend(delta)
	elif _is_wing and _flight(delta):
		if not landed or fuel < MAX_FUEL or _fire_cd > 0.0:
			queue_redraw()
	elif order_mode == OrderMode.SERVICE or order_mode == OrderMode.SEEK_SERVICE:
		moved = _process_service(delta)
	elif order_mode == OrderMode.CHARGE:
		moved = _charge(delta)
	elif order_mode == OrderMode.BOARD:
		moved = _board(delta)
	elif order_mode == OrderMode.FOLLOW:
		moved = _follow(delta)
	elif can_harvest and (order_mode == OrderMode.IDLE or order_mode == OrderMode.HARVEST or order_mode == OrderMode.RETURN_ORE):
		moved = _process_harvester(delta)
	elif order_mode == OrderMode.CAPTURE_OR_REPAIR:
		moved = _process_engineer(delta)
	elif order_mode == OrderMode.REPAIR_BRIDGE:
		moved = _process_engineer_bridge(delta)
	else:
		moved = _process_combat_and_move(delta)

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

	if _is_fleet:
		_update_fleet(delta, moved)
	else:
		if is_air and _hull_sprite.position.y != -air_altitude:
			_hull_sprite.position.y = -air_altitude
		if _hull_angle != _last_hull_angle:
			_last_hull_angle = _hull_angle
			_face_sprite(_hull_sprite, _hull_angle)
	if _turret_sprite != null and _turret_angle != _last_turret_angle:
		_last_turret_angle = _turret_angle
		_face_sprite(_turret_sprite, _turret_angle)

	# Fog visibility for enemy units
	if _side != _player_side:
		var vis: bool = _fog.is_world_visible(position) if _fog.fog_enabled else true
		var vis_i := 1 if vis else 0
		if vis_i != _last_fog_vis:
			_last_fog_vis = vis_i
			_vis_cd = 0.0
		if _is_submerged:
			_vis_cd -= delta
			if _vis_cd <= 0.0:
				_vis_cd = 0.09
				var show_sub := vis and not hidden_from(0)
				if visible != show_sub: visible = show_sub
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

func _process_engineer(delta: float) -> bool:
	if not is_instance_valid(target_entity) or not target_entity.is_alive or not target_entity.is_building() or target_entity.is_queued_for_deletion() or target_entity.entity_id == "outpost":
		target_entity = null
		order_mode = OrderMode.IDLE
		return false
	var b := target_entity as Building
	if entity_id == "spy":
		if not world_ref.can_infiltrate(team, b):
			target_entity = null
			order_mode = OrderMode.IDLE
			return false
		if position.distance_to(b.position) > b.radius + 26.0:
			return _approach_work_site(b.position, b.radius + 26.0, delta)
		world_ref.infiltrate(self, b)
		return false
	if world_ref.allied(b.team, team) and b.hp >= b.max_hp and b.demolition.is_empty():
		target_entity = null
		order_mode = OrderMode.IDLE
		return false
	var dist: float = global_position.distance_to(b.global_position)
	if dist <= b.radius + 26.0:
		if world_ref.allied(b.team, team):
			if not b.demolition.is_empty(): b.disarm()
			b.heal(b.max_hp)
			world_ref.fx.spawn_popup(b.global_position, "已完全修复!", Color(0.35, 1.0, 0.45))
			AudioSynth.play_at(world_ref, "repair", b.global_position, 0.0, 0.05, team == GameData.Team.PLAYER)
		else:
			var prev_owner := b.team
			world_ref.capture_building(b, team)
			world_ref.fx.spawn_popup(b.global_position, "占领成功!", Color(1.0, 0.85, 0.25))
			AudioSynth.play_at(world_ref, "ready", b.global_position, 0.0, 0.05, team == GameData.Team.PLAYER or prev_owner == GameData.Team.PLAYER)
			if team == GameData.Team.PLAYER or prev_owner == GameData.Team.PLAYER:
				AudioSynth.play_eva("building_captured")
		is_alive = false
		died.emit(self, team)
		return false
	return _approach_work_site(b.position, b.radius + 26.0, delta)

func _process_engineer_bridge(delta: float) -> bool:
	var br: Dictionary = world_ref.battle_map.get_bridge_by_id(target_bridge_id)
	if br.is_empty() or bool(br["intact"]):
		target_bridge_id = -1
		order_mode = OrderMode.IDLE
		return false
	var br_center: Vector2 = br["center"]
	var dist: float = global_position.distance_to(br_center)
	if dist <= BRIDGE_REPAIR_RANGE:
		if world_ref.battle_map.repair_bridge(target_bridge_id):
			world_ref.fx.spawn_popup(br_center, "桥梁已修复!", Color(0.35, 1.0, 0.45))
			AudioSynth.play("ready")
			is_alive = false
			died.emit(self, team)
			return false
	return _approach_work_site(br_center, BRIDGE_REPAIR_RANGE, delta)

func _back_away(point: Vector2, delta: float) -> bool:
	var away := point.direction_to(position)
	if away == Vector2.ZERO: away = Vector2.RIGHT
	if _move_direct(away, delta): return true
	# A shore or wall can block the shortest way out of the minimum range.
	for offset in _BACK_OFFSETS:
		if _move_direct(away.rotated(offset), delta): return true
	return false

func _process_combat_and_move(delta: float) -> bool:
	var can_fire_now := not (is_air and _is_para_type) and not landed and not returning
	var w: Dictionary = _active_weapon if can_fire_now else {}
	if deployed and _is_desolator:
		if _fire_cd <= 0.0:
			_fire_cd += _aw_cooldown * _vet_cd_mult
			var splash: float = float(w.splash)
			var splash2 := splash * splash
			for victim: Unit in _spatial.nearby_units(position, splash):
				if not victim.is_alive or victim.is_air or victim._is_naval or victim._side == _side: continue
				if position.distance_squared_to(victim.position) <= splash2:
					world_ref.fire_weapon(self, victim, w, position, _aw_damage * _vet_dmg_mult)
		return false
	var has_weapon: bool = can_fire_now and _aw_valid and controlled_unit == null
	var w_range: float = _aw_range
	var min_range: float = _aw_min_range
	if has_weapon and _fire_cd <= 0.0 and _has_aa_intercept and _fx.has_interceptables():
		var defense: Dictionary = _aa_weapon if not _aa_weapon.is_empty() else w
		if _fx.intercept(self, defense):
			_fire_cd += float(defense.cooldown) * _vet_cd_mult

	if order_mode == OrderMode.MOVE:
		# Pure move order: follow path to destination
		var moved := _follow_route(target_pos, delta)
		if _arrived():
			order_mode = OrderMode.IDLE
		if has_turret:
			_turret_angle = rotate_toward(_turret_angle, _hull_angle, delta * 5.0)
		return moved

	if order_mode == OrderMode.ATTACK_GROUND:
		if not GameData.can_force_fire(w):
			order_mode = OrderMode.IDLE
			return false
		var dist: float = position.distance_to(target_pos)
		if dist <= w_range and dist >= min_range:
			_aim_and_fire_pos(target_pos, w, delta)
			return false
		elif dist < min_range:
			return _back_away(target_pos, delta)
		else:
			return _follow_route(target_pos, delta)

	if order_mode == OrderMode.ATTACK_TARGET:
		if not has_weapon:
			_clear_current_order()
			if not orders.is_empty(): return false
		else:
			if _has_alt_weapon:
				w = get_active_weapon(target_entity)
				w_range = float(w.range)
				min_range = float(w.get("min_range", 0.0))
			var tpos: Vector2 = target_entity.position
			var dist: float = position.distance_to(tpos)
			# Tanya C4 building demolition: run directly up to enemy buildings to plant C4!
			if _is_tanya and target_entity.is_building():
				if dist <= target_entity.radius + 26.0:
					if _fire_cd > 0.0: return false
					var c4_dmg: float = float(def_data.get("c4_building_damage", 1400.0)) * _vet_dmg_mult
					_fx.spawn_explosion(tpos, 42.0, true)
					_fx.spawn_popup(tpos, "C4 爆破!", Color(1.0, 0.55, 0.15))
					target_entity.take_damage(c4_dmg, "c4", team, self)
					_fire_cd += 0.8
					return false
				return _follow_route(tpos, delta, true)
			if _is_terror_drone and _try_terror_infest(target_entity, dist, w_range):
				return false

			var effective_range: float = w_range + (target_entity.radius if target_entity.is_building() else 0.0)
			if dist <= effective_range and dist >= min_range and ((not _aw_needs_water_line and not _has_alt_weapon) or has_firing_line(target_entity, w)):
				_aim_and_fire_pos(tpos, w, delta, target_entity)
				return false
			elif dist < min_range:
				return _back_away(tpos, delta)
			else:
				return _follow_route(tpos, delta, true)

	# Auto-acquire enemies in IDLE, GUARD, or ATTACK_MOVE
	if has_weapon:
		if target_entity != null:
			var valid := is_instance_valid(target_entity) and target_entity.is_alive and not target_entity.is_queued_for_deletion() and target_entity._side != _side
			if valid:
				if target_entity is Unit:
					var tu := target_entity as Unit
					if (tu.cloaked or tu._is_submerged or not tu.disguise.is_empty()) and tu.hidden_from(team):
						valid = false
					elif _has_alt_weapon or can_capture or _is_spy:
						valid = can_target(tu)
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
						valid = world_ref.spotted(target_entity, team)
			if not valid:
				target_entity = null
				_scan_timer = 0.0
		if target_entity == null and _scan_timer <= 0.0:
			_scan_timer = _scan_interval
			var scan_r := maxf(w_range, _aa_range)
			if order_mode != OrderMode.IDLE:
				scan_r += 65.0
				if _is_guard_dog: scan_r = sight_range * GameData.TILE_SIZE
			target_entity = world_ref.find_best_target(position, scan_r, team, false, w, self)
			if target_entity != null: _repath_timer = 0.0
		if target_entity != null:
			if _has_alt_weapon:
				w = get_active_weapon(target_entity)
				w_range = float(w.range)
				min_range = float(w.get("min_range", 0.0))
			var tpos: Vector2 = target_entity.position
			var d2: float = position.distance_squared_to(tpos)
			if _is_terror_drone and _try_terror_infest(target_entity, sqrt(d2), w_range):
				return false
			var eff_r: float = w_range + (target_entity.radius if target_entity.is_building() else 0.0)
			if (min_range > 0.0 and d2 < min_range * min_range) or ((_aw_needs_water_line or _has_alt_weapon) and not has_firing_line(target_entity, w)):
				target_entity = null
			elif d2 <= eff_r * eff_r:
				_aim_and_fire_pos(tpos, w, delta, target_entity)
				return false
			else:
				var can_pursue := order_mode != OrderMode.GUARD or position.distance_squared_to(target_pos) < 25600.0
				var close_attack := order_mode != OrderMode.IDLE and (_is_guard_dog or _is_squid) and d2 <= float(sight_range * GameData.TILE_SIZE) * float(sight_range * GameData.TILE_SIZE)
				var adv_r := eff_r + 120.0
				var advancing := (order_mode == OrderMode.ATTACK_MOVE or order_mode == OrderMode.PATROL or order_mode == OrderMode.GUARD) and d2 <= adv_r * adv_r
				if can_pursue and (close_attack or advancing):
					return _follow_route(tpos, delta, true)
				target_entity = null

	if order_mode == OrderMode.ATTACK_MOVE or order_mode == OrderMode.PATROL:
		var moved := _follow_route(target_pos, delta)
		if _arrived():
			if order_mode == OrderMode.PATROL and orders.is_empty():
				var prev := target_pos
				target_pos = patrol_end
				patrol_end = prev
				_request_path(target_pos)
			else:
				order_mode = OrderMode.IDLE
		if has_turret:
			_turret_angle = rotate_toward(_turret_angle, _hull_angle, delta * 5.0)
		return moved

	if order_mode == OrderMode.GUARD and position.distance_squared_to(target_pos) > 2304.0:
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

func _aim_and_fire(enemy: EntityBase, w: Dictionary, delta: float) -> void:
	_aim_and_fire_pos(enemy.position, w, delta, enemy)

func _aim_and_fire_pos(aim_pos: Vector2, w: Dictionary, delta: float, target: EntityBase = null) -> void:
	var use_cached := w == _active_weapon
	if (use_cached and _aw_is_air_strike) or (not use_cached and w.proj_type == "air_strike"):
		if _fx.has_sortie(self): return
	var aim_ang: float = position.angle_to_point(aim_pos)
	if has_turret:
		_turret_angle = rotate_toward(_turret_angle, aim_ang, delta * 8.5)
	else:
		_hull_angle = rotate_toward(_hull_angle, aim_ang, delta * 8.5)

	if _fire_cd <= 0.0:
		var active_ang := _turret_angle if has_turret else _hull_angle
		var angle_diff: float = absf(angle_difference(active_ang, aim_ang))
		if angle_diff <= 0.35:
			var cd: float = _aw_cooldown if use_cached else float(w["cooldown"])
			var base_dmg: float = _aw_damage if use_cached else float(w["damage"])
			_fire_cd += cd * _vet_cd_mult
			var muzzle: Vector2 = position + Vector2.from_angle(active_ang) * (radius + 2.0)
			var dmg: float = base_dmg * _vet_dmg_mult
			if (use_cached and _aw_is_detonate) or (not use_cached and w.proj_type == "detonate"):
				_destroy(team)
				return
			if target != null:
				world_ref.fire_weapon(self, target, w, muzzle, dmg)
			else:
				world_ref.fire_weapon_at_pos(self, aim_pos, w, muzzle, dmg)
			if _is_wing: _begin_return(true)

func _step_along_path(delta: float) -> bool:
	if deployed:
		return false
	var psz := path.size()
	if psz == 0 or path_idx >= psz:
		return false
	var pos := position
	while path_idx < psz and pos.distance_squared_to(path[path_idx]) < 100.0:
		path_idx += 1
	if path_idx >= psz: return false
	var waypoint := path[path_idx]
	var dx := waypoint.x - pos.x
	var dy := waypoint.y - pos.y
	var rem := sqrt(dx * dx + dy * dy)
	var forward := Vector2(dx / rem, dy / rem) if rem > 0.00001 else Vector2.ZERO
	if not is_air and not _is_naval:
		var sx := -forward.y * 32.0
		var sy := forward.x * 32.0
		if not _map.is_walkable_xy(floori((waypoint.x + sx) * BattleMap.INV_TS), floori((waypoint.y + sy) * BattleMap.INV_TS)) and not _map.is_walkable_xy(floori((waypoint.x - sx) * BattleMap.INV_TS), floori((waypoint.y - sy) * BattleMap.INV_TS)):
			for front: Unit in _spatial.nearby_units(pos, radius + _spatial.max_unit_radius + 10.0):
				if front == self or not front.is_alive or front.is_air or front.path_idx >= front.path.size() or front._side != _side: continue
				var offset := front.position - pos
				var max_d := radius + front.radius + 10.0
				if offset.dot(forward) <= 0.0 or offset.length_squared() > max_d * max_d: continue
				if forward.dot(front.position.direction_to(front.path[front.path_idx])) > 0.5:
					return false
		if not _map.is_walkable_xy(floori(waypoint.x * BattleMap.INV_TS), floori(waypoint.y * BattleMap.INV_TS)) or not _move_direct(forward, delta, rem):
			path.clear()
			_repath_timer = 0.25
			return false
		return true
	if not _passable(waypoint) or not _move_direct(forward, delta, rem):
		# The route changed under this unit (bridge, new building).
		path.clear()
		_repath_timer = 0.25
		return false
	return true

func _passable(point: Vector2) -> bool:
	if is_air: return true
	var gx: int = floori(point.x * BattleMap.INV_TS)
	var gy: int = floori(point.y * BattleMap.INV_TS)
	if _is_naval: return _map.water_passable(Vector2i(gx, gy), _is_ferry)
	return _map.is_walkable_xy(gx, gy)

func _move_direct(dir: Vector2, delta: float, remaining := INF) -> bool:
	var sep: Vector2 = _spatial.compute_separation_force(self)
	if sep.dot(dir) < 0.0 and is_zero_approx(sep.cross(dir)):
		sep = dir.orthogonal() * sep.length()
	var move_dir: Vector2 = (dir + sep.limit_length() * 0.65).normalized()
	if move_dir == Vector2.ZERO:
		return false
	if can_chrono_blink and _blink_cd <= 0.0 and (order_mode == OrderMode.MOVE or order_mode == OrderMode.ATTACK_MOVE):
		var rem_dist: float = position.distance_to(target_pos)
		if rem_dist > 175.0:
			var jump_dir: Vector2 = (target_pos - position).normalized()
			var jump_pt: Vector2 = position + jump_dir * minf(rem_dist, 210.0)
			var land_cell: Vector2i = _map.find_nearest_walkable(_map.world_to_cell(jump_pt), 4)
			if Logistics.has_space(world_ref, land_cell):
				var old_p := position
				position = _map.cell_to_world(land_cell)
				_blink_cd = 2.8
				_fx.spawn_beam(old_p, position, Color(0.45, 0.94, 1.0), 3.0)
				_request_path(target_pos)
				return true

	var spd_mult: float = _vet_speed_mult * (0.45 if grip_left > 0.0 else (0.78 if parasite_team >= 0 else 1.0))
	var cur_speed: float = move_speed * spd_mult * (0.45 if chrono_slow_timer > 0.0 else 1.0)
	if pace > 0.0:
		cur_speed = minf(cur_speed, pace)
	var step := minf(cur_speed * delta, remaining)
	var cur_pos := position
	var next_pos := Vector2(cur_pos.x + move_dir.x * step, cur_pos.y + move_dir.y * step)
	if not is_air and not _is_naval:
		if not _map.is_walkable_xy(floori(next_pos.x * BattleMap.INV_TS), floori(next_pos.y * BattleMap.INV_TS)):
			move_dir = dir
			next_pos = Vector2(cur_pos.x + dir.x * step, cur_pos.y + dir.y * step)
			if not _map.is_walkable_xy(floori(next_pos.x * BattleMap.INV_TS), floori(next_pos.y * BattleMap.INV_TS)):
				return false
	elif not _passable(next_pos):
		move_dir = dir
		next_pos = Vector2(cur_pos.x + dir.x * step, cur_pos.y + dir.y * step)
		if not _passable(next_pos): return false
	next_pos.x = clampf(next_pos.x, 12.0, _world_limit)
	next_pos.y = clampf(next_pos.y, 12.0, _world_limit)
	if next_pos == cur_pos: return false
	position = next_pos
	_hull_angle = rotate_toward(_hull_angle, move_dir.angle(), delta * 9.0)
	return true

func _check_crush_infantry() -> void:
	for u: Unit in _spatial.nearby_units(position, radius + _spatial.max_unit_radius * 0.5):
		if u == self or not u.is_alive or u.is_air or u._side == _side or not u.crushable:
			continue
		var cr := radius + u.radius * 0.5
		if position.distance_squared_to(u.position) <= cr * cr:
			_fx.spawn_popup(u.position, "碾压!", Color(1.0, 0.45, 0.25))
			u.take_damage(9999.0, "cannon", team, self)

func erase_from_time(attacker: EntityBase) -> void:
	last_attacker = attacker
	world_ref.fx.spawn_popup(position, "时空抹除", Color("55ffe4"))
	_destroy(attacker.team)

func _on_destroyed(attacker_team: int) -> void:
	var explosive: bool = entity_id == "terrorist" or _rider_arms.get("id") == "terrorist"
	Logistics.lose_passengers(self, attacker_team)
	var erased: bool = last_attacker is Unit and (last_attacker.entity_id == "chrono_legion" or last_attacker._rider_arms.get("id") == "chrono_legion")
	if erased:
		if parasite_team >= 0:
			world_ref.record_losses(parasite_team, attacker_team, 1)
			_clear_parasite()
		return
	if entity_id == "demo_truck" or (explosive and attacker_team == team):
		var w: Dictionary = GameData.UNITS.terrorist.weapon if explosive else def_data.weapon
		world_ref.fx.spawn_explosion(position, w.splash, true)
		world_ref.apply_area_damage(position, w.splash, w.damage * get_damage_mult(), w.damage_type, team, self)
	elif world_ref != null and world_ref.fx != null:
		world_ref.fx.spawn_explosion(global_position + Vector2.UP * air_altitude, radius * 1.4, not is_infantry, is_air)
	if parasite_team >= 0:
		_release_parasite(true)

func _draw() -> void:
	UnitVisuals.draw_unit(self)
