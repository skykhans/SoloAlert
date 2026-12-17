class_name Unit
extends EntityBase
## Tactical unit supporting A* navigation, separation, turrets, harvesting, deploy, cloak, and capture.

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
var deployed: bool = false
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
var _cloak_idle_time: float = 0.0
var _hull_angle: float = 0.0
var _turret_angle: float = 0.0
var parasite_team: int = -1
var parasite_faction: String = ""
var parasite_hp: float = 0.0
var parasite_rank: int = 0
var parasite_xp: float = 0.0
var _parasite_tick: float = 0.0

var _hull_sprite: Sprite2D
var _sprite_lift := 0.0
var _turret_sprite: Sprite2D
var _disguise_sprite: Sprite2D
var _rider_arms: Dictionary = {}

var bucket := Vector2i.MIN

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		world_ref.index_unit(self)

func is_unit() -> bool:
	return true

func is_naval() -> bool:
	return def_data.get("producer", "") == "dock"

func can_be_hit_by(weapon: Dictionary) -> bool:
	if is_air: return weapon.get("can_hit_air", false)
	if weapon.get("air_only", false): return false
	if weapon.get("infantry_only", false): return is_infantry
	if weapon.get("vehicle_only", false): return not is_infantry and not is_naval() and not def_data.get("is_air", false)
	if weapon.get("proj_type") == "control":
		return controller == null and iron_curtain_timer <= 0.0 and parasite_team < 0 and GameData.can_control(def_data)
	if weapon.get("proj_type") == "charge":
		return not is_infantry and not is_naval() and not def_data.get("is_air", false) and super.can_be_hit_by(weapon)
	if def_data.get("submerged", false): return weapon.get("anti_sub", false)
	if weapon.get("naval_only", false):
		return is_naval() and world_ref.battle_map.get_tile(world_ref.battle_map.world_to_cell(position)) == GameData.TileType.WATER
	return true

func hidden_from(observer: int) -> bool:
	if world_ref.allied(team, observer): return false
	if not disguise.is_empty(): return not world_ref.specialist_detects(self, observer, "detect_spy")
	if def_data.get("submerged", false) and _fire_cd <= 0.0 and sonar_mark <= 0.0:
		return not world_ref.specialist_detects(self, observer, "sonar")
	return cloaked and not world_ref.has_nearby_detector(position, observer, 105.0)

func can_gain_xp() -> bool:
	return not can_harvest and not can_capture and (def_data.has("weapon") or def_data.has("c4_building_damage"))

func setup(u_id: String, u_team: int, u_faction: String, spawn_pos: Vector2, world: Node) -> void:
	entity_id = u_id
	team = u_team
	faction = u_faction
	world_ref = world
	position = spawn_pos

	def_data = GameData.faction_item(GameData.UNITS[u_id], faction, world.team_state[team].country)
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
	is_air = bool(def_data.get("is_air", false))
	if entity_id == "wing":
		landed = true
		is_air = false
	air_altitude = 30.0 if entity_id == "kirov" else (18.0 if is_air else 0.0)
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

	_hull_sprite = Sprite2D.new()
	_hull_sprite.texture = SpriteAtlas.get_unit_hull(entity_id, faction, entity_id == "wing" and world.team_state[team].country == "韩国")
	_hull_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	if entity_id in SpriteAtlas.TRUCKS:
		_hull_sprite.hframes = 4
		_set_upright_sprite(47.0 if entity_id == "mcv" else 39.0)
	elif entity_id in SpriteAtlas.TANKS:
		_hull_sprite.hframes = 4
		_set_upright_sprite(56.0 if entity_id == "apocalypse_tank" else 48.0, 0.12)
	elif is_infantry:
		_set_upright_sprite(19.0 if entity_id == "guard_dog" else 24.0, 0.34)
	elif entity_id in ["ifv", "flak_track"]:
		_set_upright_sprite(36.0)
	elif entity_id in SpriteAtlas.SUPPORT or entity_id == "cutter":
		_hull_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_hull_sprite.material = SpriteAtlas.armor_material
	add_child(_hull_sprite)

	if has_turret:
		_turret_sprite = Sprite2D.new()
		_turret_sprite.texture = SpriteAtlas.get_unit_turret(entity_id, faction)
		if entity_id in SpriteAtlas.MAIN_TANKS:
			_turret_sprite.hframes = 4
			_turret_sprite.texture_filter = _hull_sprite.texture_filter
			_turret_sprite.scale = _hull_sprite.scale
			_turret_sprite.offset = _hull_sprite.offset
		else:
			_turret_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
			_turret_sprite.position.y = -14.0 if _sprite_lift > 0 else -7.0
			_turret_sprite.material = SpriteAtlas.armor_material
		add_child(_turret_sprite)

	if can_cloak:
		_disguise_sprite = Sprite2D.new()
		_disguise_sprite.texture = SpriteAtlas.get_misc("mirage_tree")
		_disguise_sprite.position.y = -SpriteAtlas.TREE_LIFT
		_disguise_sprite.visible = false
		add_child(_disguise_sprite)

	if can_harvest:
		order_mode = OrderMode.HARVEST

func is_repair_vehicle() -> bool:
	return entity_id == "ifv" and not passengers.is_empty() and passengers[0].id == "engineer"

func refresh_ifv_mount() -> void:
	_rider_arms = {}
	var rider_id: String = "" if passengers.is_empty() else passengers[0].id
	sight_range = def_data.sight + (3 if rider_id == "spy" else 0)
	def_data.detect_spy = rider_id == "guard_dog"
	if rider_id not in ["", "guard_dog", "spy"]:
		var rider: Dictionary = GameData.UNITS[rider_id]
		_rider_arms = GameData.faction_item(rider, rider.faction, "")
	var mount := "repair" if is_repair_vehicle() else str(get_active_weapon().proj_type)
	if rider_id in ["flak_trooper", "sniper", "guard_dog", "spy"]:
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
	var arms := def_data if _rider_arms.is_empty() else _rider_arms
	if is_instance_valid(enemy) and enemy is Unit:
		if enemy.is_air and arms.has("anti_air_weapon"): return arms.anti_air_weapon
		if enemy.def_data.get("submerged", false) and arms.has("depth_charge"): return arms.depth_charge
	if (deployed or not _rider_arms.is_empty()) and arms.has("deployed_weapon"): return arms.deployed_weapon
	return arms.get("weapon", {})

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
	return is_alive and iron_curtain_timer <= 0.0 and not is_infantry and not def_data.get("is_air", false) and not is_naval() and not bool(def_data.get("is_drone", false)) and parasite_team < 0 and world_ref != null and not world_ref.allied(team, attacker_team)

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
		AudioSynth.play("tesla", -1.0)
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
	if not can_harvest or world_ref == null:
		return
	target_ore_cell = cell
	target_entity = null
	order_mode = OrderMode.HARVEST
	_request_path(world_ref.battle_map.cell_to_world(cell))

func order_return_refinery(ref: Building = null) -> void:
	if not can_harvest or world_ref == null: return
	order_mode = OrderMode.RETURN_ORE
	target_entity = null
	_unload_tick = 0.0
	unload_since = -1.0
	var teleport := faction == "allied" and cargo > 0
	var dock := Vector2.INF
	if is_instance_valid(ref) and ref.is_alive and not ref.is_queued_for_deletion() and ref.team == team and ref.entity_id == "refinery":
		dock = world_ref.battle_map.approach_point(position, ref.position, ref.radius + 32.0, teleport)
	if dock == Vector2.INF:
		ref = world_ref.find_nearest_refinery(team, position, teleport, move_speed * get_speed_mult())
		if ref != null: dock = world_ref.battle_map.approach_point(position, ref.position, ref.radius + 32.0, teleport)
	target_refinery = ref
	path.clear()
	path_idx = 0
	_repath_timer = 0.5
	if ref != null and not teleport and dock != position: _request_path(dock)

func waiting_for_ore_route() -> bool:
	if order_mode == OrderMode.RETURN_ORE: return not is_instance_valid(target_refinery)
	return order_mode == OrderMode.HARVEST and target_ore_cell.x < 0 and not world_ref.battle_map.ore_amounts.has(world_ref.battle_map.world_to_cell(position))

func harvest_status() -> String:
	if waiting_for_ore_route(): return "等待可达的精炼厂" if order_mode == OrderMode.RETURN_ORE else "等待可达的矿点"
	if order_mode == OrderMode.RETURN_ORE:
		if unload_since >= 0.0:
			var ahead := target_refinery.unload_queue().find(self)
			if ahead >= 0: return "正在卸矿" if ahead == 0 else "等待卸矿 · 前方 %d 辆" % ahead
		return "运矿回厂"
	if order_mode != OrderMode.HARVEST: return "暂停采矿"
	if world_ref.battle_map.ore_amounts.has(world_ref.battle_map.world_to_cell(position)): return "正在采矿"
	return "前往矿点"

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
	_repath_timer = 0.5
	if is_naval():
		path = world_ref.battle_map.water_route(position, dest, entity_id == "ferry")
		path_idx = 0
		return
	if def_data.get("is_air", false):
		path = PackedVector2Array([dest])
		path_idx = 0
		return
	path = world_ref.battle_map.find_path(global_position, dest)
	path_idx = 0
	if path.size() > 1 and global_position.distance_to(path[0]) < 14.0:
		path_idx = 1

# A blocked route waits for a retry. A completed one keeps its final waypoint.
func _follow_route(dest: Vector2, delta: float, moving_target := false) -> bool:
	if (_path_goal != dest and not moving_target) or (_repath_timer <= 0.0 and (_path_goal != dest or path.is_empty())):
		_request_path(dest)
	return _step_along_path(delta)

func _arrived() -> bool:
	return not path.is_empty() and path_idx == path.size()

func is_parachuting() -> bool:
	return is_air and entity_id in ["gi", "conscript"]

func _set_upright_sprite(width: float, lift := 0.18) -> void:
	var height := width / RTSCamera.DEPTH
	_sprite_lift = height * lift
	_hull_sprite.offset.y = -_hull_sprite.texture.get_height() * lift
	_hull_sprite.scale = Vector2(width, height) / _hull_sprite.texture.get_height()
	_hull_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

func _face_sprite(sprite: Sprite2D, angle: float) -> void:
	sprite.flip_h = cos(angle) < 0
	if sprite.hframes == 4:
		var pitch := sin(angle)
		sprite.frame = 3 if pitch < -0.38 else 2 if pitch > 0.92 else 1 if pitch > 0.38 else 0

func selection_position() -> Vector2:
	return global_position + _hull_sprite.position - Vector2(0, _sprite_lift)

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
		if fuel <= 0: take_damage(delta * 12, "siege", team)
		return true
	var pad := parking_position()
	position = position.move_toward(pad, move_speed * delta)
	air_altitude = minf(air_altitude, position.distance_to(pad) * 0.27)
	if position == pad:
		_clear_current_order()
		landed = true
		returning = false
		is_air = false
		z_index = 0
	return true

func _physics_process(delta: float) -> void:
	if not is_alive or world_ref == null:
		return

	if entity_id != "wing": advance_cooldown(delta)
	elif not landed and _fire_cd > 0.0: _begin_return(true)
	check_control_link()
	_repath_timer = maxf(0.0, _repath_timer - delta)
	_scan_timer -= delta
	if sonar_mark > 0.0 or grip_left > 0.0:
		sonar_mark = maxf(0.0, sonar_mark - delta)
		grip_left = maxf(0.0, grip_left - delta)
		if grip_left > 0.0 and not _grip_active(): grip_left = 0.0
		if grip_left == 0.0: gripped_by = null
		queue_redraw()

	# Self-healing (Tanya / Apocalypse Tank)
	var self_heal: float = float(def_data.get("self_heal", 0.0))
	if self_heal > 0.0 and hp < max_hp:
		heal(self_heal * delta)

	# Terror Drone parasitic internal damage
	if parasite_team >= 0 and is_alive:
		if iron_curtain_timer > 0.0:
			purge_parasite()
		else:
			_parasite_tick -= delta
			if _parasite_tick <= 0.0:
				_parasite_tick += 0.65
				world_ref.fx.spawn_smoke(global_position, true)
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
	_blink_cd = maxf(0.0, _blink_cd - delta)
	var moved: bool = false
	if order_mode == OrderMode.ATTACK_TARGET and (not is_instance_valid(target_entity) or not can_target(target_entity)):
		_clear_current_order()
		# A cancelled focus order must not redirect the same shot to another target.
		_scan_timer = delta
	if order_mode == OrderMode.IDLE and (entity_id != "wing" or ready_for_orders()):
		pace = 0.0
		while order_mode == OrderMode.IDLE and not orders.is_empty():
			_execute(orders.pop_front())
	if is_repair_vehicle(): Logistics.service(self, delta)
	if is_parachuting():
		_descend(delta)
	elif entity_id == "wing" and _flight(delta):
		queue_redraw()
	elif order_mode in [OrderMode.SERVICE, OrderMode.SEEK_SERVICE]:
		moved = _process_service(delta)
	elif order_mode == OrderMode.CHARGE:
		moved = _charge(delta)
	elif order_mode == OrderMode.BOARD:
		moved = _board(delta)
	elif order_mode == OrderMode.FOLLOW:
		moved = _follow(delta)
	elif can_harvest and order_mode in [OrderMode.IDLE, OrderMode.HARVEST, OrderMode.RETURN_ORE]:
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

	# Tank crushing enemy infantry
	if can_crush and moved:
		_check_crush_infantry()

	if _sprite_lift > 0:
		_face_sprite(_hull_sprite, _hull_angle)
	else:
		_hull_sprite.rotation = _hull_angle
	if _turret_sprite != null:
		if _turret_sprite.hframes == 4:
			_face_sprite(_turret_sprite, _turret_angle)
		else:
			_turret_sprite.rotation = _turret_angle

	# Fog visibility for enemy units
	if not world_ref.allied(team, 0):
		var vis: bool = world_ref.fog_of_war.is_world_visible(global_position)
		if def_data.get("submerged", false):
			visible = vis and not hidden_from(0)
		elif not disguise.is_empty():
			visible = vis
			var masked := vis and hidden_from(0)
			var texture := SpriteAtlas.get_unit_hull(disguise.id, disguise.faction) if masked else SpriteAtlas.get_unit_hull(entity_id, faction)
			if _hull_sprite.texture != texture:
				_hull_sprite.texture = texture
				queue_redraw()
		elif cloaked and vis:
			# Mirage tank appears like an innocent pine tree unless within close reveal range!
			vis = world_ref.has_nearby_detector(global_position, GameData.Team.PLAYER, 105.0)
			if _disguise_sprite != null:
				_disguise_sprite.visible = world_ref.fog_of_war.is_world_visible(global_position) and not vis
				_hull_sprite.visible = vis
				if _turret_sprite != null:
					_turret_sprite.visible = vis
				visible = _disguise_sprite.visible or vis
		else:
			visible = vis
			if _disguise_sprite != null:
				_disguise_sprite.visible = false
			_hull_sprite.visible = true
			if _turret_sprite != null:
				_turret_sprite.visible = true
	else:
		visible = true
		if _disguise_sprite != null:
			_disguise_sprite.visible = cloaked
			_hull_sprite.visible = not cloaked
			if _turret_sprite != null:
				_turret_sprite.visible = not cloaked

func _set_cloaked(val: bool) -> void:
	if cloaked != val:
		cloaked = val
		queue_redraw()

func _process_harvester(delta: float) -> bool:
	var bmap: BattleMap = world_ref.battle_map
	if has_turret:
		var w := get_active_weapon()
		if _scan_timer <= 0.0:
			_scan_timer = 0.25
			target_entity = world_ref.find_best_target(position, w.range, team, true, w)
		if is_instance_valid(target_entity) and can_target(target_entity) and not world_ref.allied(team, target_entity.team):
			if position.distance_to(target_entity.position) <= w.range + (target_entity.radius if target_entity.is_building() else 0.0):
				_aim_and_fire(target_entity, w, delta)
	if order_mode == OrderMode.IDLE:
		order_mode = OrderMode.HARVEST

	if order_mode == OrderMode.RETURN_ORE:
		if not is_instance_valid(target_refinery) and _repath_timer > 0.0: return false
		if not is_instance_valid(target_refinery) or not target_refinery.is_alive or target_refinery.team != team or target_refinery.is_queued_for_deletion():
			order_return_refinery()
			if target_refinery == null: return false
		var dock_pos := target_refinery.position
		var reach := target_refinery.radius + 32.0
		if position.distance_to(dock_pos) > reach:
			unload_since = -1.0
			_unload_tick = 0.0
			if faction == "allied" and cargo > 0:
				var landing := bmap.approach_point(position, dock_pos, reach, true)
				if landing == Vector2.INF:
					order_return_refinery()
					return false
				position = landing
			else:
				if path.is_empty() or _path_goal == dock_pos or not bmap.can_walk_between(bmap.world_to_cell(position), bmap.world_to_cell(_path_goal)):
					order_return_refinery(target_refinery)
					if target_refinery == null: return false
				return _approach_goal(delta)
		if cargo > 0:
			if unload_since < 0.0: unload_since = world_ref.elapsed_time
			if target_refinery.unload_queue().find(self) != 0: return false
		_unload_tick += delta
		if _unload_tick >= UNLOAD_SECONDS - 0.000001:
			_unload_tick = 0.0
			unload_since = -1.0
			target_refinery = null
			if cargo > 0:
				var earned: int = world_ref.deliver_ore(team, cargo)
				if team == GameData.Team.PLAYER or world_ref.fog_of_war.is_world_visible(global_position):
					world_ref.fx.spawn_popup(global_position + Vector2(0, -18), "+$" + str(earned), Color(0.98, 0.85, 0.22))
					if team == GameData.Team.PLAYER:
						AudioSynth.play("ore_dump", -3.0)
				cargo = 0
				queue_redraw()
			order_mode = OrderMode.HARVEST if orders.is_empty() else OrderMode.IDLE
			target_ore_cell = Vector2i(-1, -1)
		return false

	# HARVEST mode
	if cargo >= harvest_capacity:
		order_return_refinery()
		return false

	var cur_cell: Vector2i = bmap.world_to_cell(global_position)
	if cur_cell == target_ore_cell and bmap.ore_amounts.has(cur_cell):
		target_ore_cell = cur_cell
		_collect_ore(cur_cell, delta)
		return false

	if target_ore_cell.x < 0 and _repath_timer > 0.0 and path.is_empty(): return false
	if not bmap.ore_amounts.has(target_ore_cell) or not bmap.can_walk_between(cur_cell, target_ore_cell):
		var claims := {}
		for truck in world_ref.get_team_units(team):
			if truck == self or not truck.can_harvest or truck.order_mode != OrderMode.HARVEST: continue
			var cell: Vector2i = truck.target_ore_cell
			if cell.x >= 0: claims[cell] = claims.get(cell, 0) + 1
		target_ore_cell = bmap.find_nearest_ore_cell(global_position, ceili(Vector2(BattleMap.W, BattleMap.H).length()), true, claims)
		if target_ore_cell == Vector2i(-1, -1):
			path.clear()
			_repath_timer = 0.5
			if cargo > 0:
				order_return_refinery()
			return false
		_request_path(bmap.cell_to_world(target_ore_cell))

	var ore_world: Vector2 = bmap.cell_to_world(target_ore_cell)
	if global_position.distance_to(ore_world) <= 22.0:
		_collect_ore(target_ore_cell, delta)
		return false
	return _follow_route(ore_world, delta)

func _collect_ore(cell: Vector2i, delta: float) -> void:
	_harvest_tick += delta
	while _harvest_tick >= 0.42 - 0.000001:
		_harvest_tick = maxf(0.0, _harvest_tick - 0.42)
		var gained: int = world_ref.battle_map.harvest_cell(cell)
		if gained == 0: break
		cargo = mini(harvest_capacity, cargo + gained)
		queue_redraw()
		if cargo >= harvest_capacity:
			order_return_refinery()
			break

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
			AudioSynth.play("ready")
		else:
			world_ref.capture_building(b, team)
			world_ref.fx.spawn_popup(b.global_position, "占领成功!", Color(1.0, 0.85, 0.25))
			AudioSynth.play("ready")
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
	for offset in [PI / 4, -PI / 4, PI / 2, -PI / 2]:
		if _move_direct(away.rotated(offset), delta): return true
	return false

func _process_combat_and_move(delta: float) -> bool:
	var w: Dictionary = get_active_weapon()
	if deployed and entity_id == "desolator":
		if _fire_cd <= 0.0:
			_fire_cd += w.cooldown * get_cooldown_mult()
			for victim: Unit in world_ref.nearby_units(position, w.splash):
				if not victim.is_alive or victim.is_air or victim.is_naval() or world_ref.allied(team, victim.team): continue
				if position.distance_to(victim.position) <= w.splash:
					world_ref.fire_weapon(self, victim, w, position, w.damage * get_damage_mult())
		return false
	var has_weapon: bool = not w.is_empty() and controlled_unit == null
	var w_range: float = float(w.get("range", 140.0))
	var min_range: float = float(w.get("min_range", 0.0))
	if has_weapon and _fire_cd <= 0.0:
		var arms := def_data if _rider_arms.is_empty() else _rider_arms
		var defense: Dictionary = arms.get("anti_air_weapon", w)
		if world_ref.fx.intercept(self, defense):
			_fire_cd += defense.cooldown * get_cooldown_mult()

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
		var dist: float = global_position.distance_to(target_pos)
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
			w = get_active_weapon(target_entity)
			w_range = w.range
			min_range = w.get("min_range", 0.0)
			var dist: float = global_position.distance_to(target_entity.global_position)
			# Tanya C4 building demolition: run directly up to enemy buildings to plant C4!
			if entity_id == "tanya" and target_entity.is_building():
				if dist <= target_entity.radius + 26.0:
					if _fire_cd > 0.0: return false
					var c4_dmg: float = float(def_data.get("c4_building_damage", 1400.0)) * get_damage_mult()
					world_ref.fx.spawn_explosion(target_entity.global_position, 42.0, true)
					world_ref.fx.spawn_popup(target_entity.global_position, "C4 爆破!", Color(1.0, 0.55, 0.15))
					target_entity.take_damage(c4_dmg, "c4", team, self)
					_fire_cd += 0.8
					return false
				return _follow_route(target_entity.global_position, delta, true)
			if _try_terror_infest(target_entity, dist, w_range):
				return false

			var effective_range: float = w_range + (target_entity.radius if target_entity.is_building() else 0.0)
			if dist <= effective_range and dist >= min_range and has_firing_line(target_entity, w):
				_aim_and_fire(target_entity, w, delta)
				return false
			elif dist < min_range:
				return _back_away(target_entity.position, delta)
			else:
				return _follow_route(target_entity.global_position, delta, true)

	# Auto-acquire enemies in IDLE, GUARD, or ATTACK_MOVE
	if has_weapon:
		if target_entity != null and (not is_instance_valid(target_entity) or not can_target(target_entity) or not world_ref.spotted(target_entity, team)):
			target_entity = null
			_scan_timer = 0.0
		if target_entity == null and _scan_timer <= 0.0:
			_scan_timer = 0.25
			var arms := def_data if _rider_arms.is_empty() else _rider_arms
			var scan_r := maxf(w_range, arms.get("anti_air_weapon", {}).get("range", 0.0))
			if order_mode != OrderMode.IDLE:
				scan_r += 65.0
				if entity_id == "guard_dog": scan_r = sight_range * GameData.TILE_SIZE
			target_entity = world_ref.find_best_target(global_position, scan_r, team, false, w, self)
			if target_entity != null: _repath_timer = 0.0
		if target_entity != null:
			w = get_active_weapon(target_entity)
			w_range = w.range
			min_range = w.get("min_range", 0.0)
			var d: float = global_position.distance_to(target_entity.global_position)
			if _try_terror_infest(target_entity, d, w_range):
				return false
			var eff_r: float = w_range + (target_entity.radius if target_entity.is_building() else 0.0)
			if d < min_range or not has_firing_line(target_entity, w):
				target_entity = null
			elif d <= eff_r:
				_aim_and_fire(target_entity, w, delta)
				return false
			else:
				var can_pursue := order_mode != OrderMode.GUARD or global_position.distance_to(target_pos) < 160.0
				var close_attack := order_mode != OrderMode.IDLE and entity_id in ["guard_dog", "squid"] and d <= sight_range * GameData.TILE_SIZE
				var advancing := order_mode in [OrderMode.ATTACK_MOVE, OrderMode.PATROL, OrderMode.GUARD] and d <= eff_r + 120.0
				if can_pursue and (close_attack or advancing):
					return _follow_route(target_entity.position, delta, true)
				target_entity = null

	if order_mode in [OrderMode.ATTACK_MOVE, OrderMode.PATROL]:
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

	if order_mode == OrderMode.GUARD and global_position.distance_to(target_pos) > 48.0:
		return _follow_route(target_pos, delta)

	return false

func has_firing_line(target: EntityBase, weapon: Dictionary) -> bool:
	if weapon.get("proj_type") not in ["torpedo", "depth_charge", "echo", "grip"]: return true
	return world_ref.battle_map.clear_water_line(position, target.position, target)

func _try_terror_infest(target: EntityBase, dist: float, w_range: float) -> bool:
	if entity_id != "terror_drone" or not (target is Unit):
		return false
	var host := target as Unit
	if dist <= w_range + host.radius and host.can_be_infested_by(team):
		return host.infest_with(self)
	return false

func _aim_and_fire(enemy: EntityBase, w: Dictionary, delta: float) -> void:
	_aim_and_fire_pos(enemy.global_position, w, delta, enemy)

func _aim_and_fire_pos(aim_pos: Vector2, w: Dictionary, delta: float, target: EntityBase = null) -> void:
	if w.proj_type == "air_strike" and world_ref.fx.has_sortie(self): return
	var aim_ang: float = global_position.angle_to_point(aim_pos)
	if has_turret:
		_turret_angle = rotate_toward(_turret_angle, aim_ang, delta * 8.5)
	else:
		_hull_angle = rotate_toward(_hull_angle, aim_ang, delta * 8.5)

	if _fire_cd <= 0.0:
		var angle_diff: float = absf(angle_difference(_turret_angle if has_turret else _hull_angle, aim_ang))
		if angle_diff <= 0.35:
			_fire_cd += float(w["cooldown"]) * get_cooldown_mult()
			var muzzle: Vector2 = global_position + Vector2.RIGHT.rotated(_turret_angle if has_turret else _hull_angle) * (radius + 2.0)
			var dmg: float = float(w["damage"]) * get_damage_mult()
			if w.proj_type == "detonate":
				_destroy(team)
				return
			if target != null:
				world_ref.fire_weapon(self, target, w, muzzle, dmg)
			else:
				world_ref.fire_weapon_at_pos(self, aim_pos, w, muzzle, dmg)
			if entity_id == "wing": _begin_return(true)

func _step_along_path(delta: float) -> bool:
	if deployed:
		return false
	if path.is_empty() or path_idx >= path.size():
		return false
	while path_idx < path.size() and position.distance_squared_to(path[path_idx]) < 100.0:
		path_idx += 1
	if _arrived(): return false
	var waypoint := path[path_idx]
	if not is_air and not is_naval():
		var forward := position.direction_to(waypoint)
		var side := forward.orthogonal() * GameData.TILE_SIZE
		if not _passable(waypoint + side) and not _passable(waypoint - side):
			for front: Unit in world_ref.nearby_units(position, radius + world_ref._max_unit_radius + 10.0):
				if front == self or not front.is_alive or front.is_air or front.path_idx >= front.path.size() or not world_ref.allied(team, front.team): continue
				var offset := front.position - position
				if offset.dot(forward) <= 0 or offset.length() > radius + front.radius + 10.0: continue
				if forward.dot(front.position.direction_to(front.path[front.path_idx])) > 0.5:
					return false
	if not _passable(waypoint) or not _move_direct(position.direction_to(waypoint), delta, position.distance_to(waypoint)):
		# The route changed under this unit (bridge, new building).
		path.clear()
		_repath_timer = 0.0
		return false
	return true

func _passable(point: Vector2) -> bool:
	if is_air: return true
	var map: BattleMap = world_ref.battle_map
	var cell := map.world_to_cell(point)
	if is_naval(): return map.water_passable(cell, entity_id == "ferry")
	return map.is_walkable_tile(cell)

func _move_direct(dir: Vector2, delta: float, remaining := INF) -> bool:
	var sep: Vector2 = world_ref.compute_separation_force(self)
	if sep.dot(dir) < 0.0 and is_zero_approx(sep.cross(dir)):
		sep = dir.orthogonal() * sep.length()
	var move_dir: Vector2 = (dir + sep.limit_length() * 0.65).normalized()
	if move_dir == Vector2.ZERO:
		return false
	if can_chrono_blink and _blink_cd <= 0.0 and (order_mode == OrderMode.MOVE or order_mode == OrderMode.ATTACK_MOVE):
		var rem_dist: float = global_position.distance_to(target_pos)
		if rem_dist > 175.0:
			var jump_dir: Vector2 = (target_pos - global_position).normalized()
			var jump_pt: Vector2 = global_position + jump_dir * minf(rem_dist, 210.0)
			var land_cell: Vector2i = world_ref.battle_map.find_nearest_walkable(world_ref.battle_map.world_to_cell(jump_pt), 4)
			if Logistics.has_space(world_ref, land_cell):
				var old_p := global_position
				position = world_ref.battle_map.cell_to_world(land_cell)
				_blink_cd = 2.8
				world_ref.fx.spawn_beam(old_p, position, Color(0.45, 0.94, 1.0), 3.0)
				_request_path(target_pos)
				return true

	var cur_speed: float = move_speed * get_speed_mult() * (0.45 if chrono_slow_timer > 0.0 else 1.0)
	if pace > 0.0:
		cur_speed = minf(cur_speed, pace)
	var step := minf(cur_speed * delta, remaining)
	var next_pos: Vector2 = global_position + move_dir * step
	var bmap: BattleMap = world_ref.battle_map
	if not _passable(next_pos):
		move_dir = dir
		next_pos = global_position + dir * step
		if not _passable(next_pos): return false
	var world_sz: Vector2 = bmap.get_world_size()
	next_pos.x = clampf(next_pos.x, 12.0, world_sz.x - 12.0)
	next_pos.y = clampf(next_pos.y, 12.0, world_sz.y - 12.0)
	if next_pos == position: return false
	position = next_pos
	_hull_angle = rotate_toward(_hull_angle, move_dir.angle(), delta * 9.0)
	return true

func _check_crush_infantry() -> void:
	for u: Unit in world_ref.nearby_units(position, radius + world_ref._max_unit_radius * 0.5):
		if u == self or not u.is_alive or u.is_air or world_ref.allied(u.team, team) or not u.crushable:
			continue
		if global_position.distance_squared_to(u.global_position) <= (radius + u.radius * 0.5) * (radius + u.radius * 0.5):
			world_ref.fx.spawn_popup(u.global_position, "碾压!", Color(1.0, 0.45, 0.25))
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
		world_ref.fx.spawn_explosion(global_position, radius * 1.4, not is_infantry)
	if parasite_team >= 0:
		_release_parasite(true)

func _draw() -> void:
	if chrono_primed:
		draw_arc(Vector2.ZERO, radius + 8.0, 0, TAU, 32, Color("ff954e"), 2.0)
	if chrono_lock > 0.0:
		draw_arc(Vector2.ZERO, radius + 5.0, 0, TAU * chrono_lock / GameData.UNITS.chrono_legion.weapon.cooldown, 32, Color("55ffe4"), 2.5)
	if controlled_unit != null and controlled_unit.visible:
		draw_dashed_line(Vector2.ZERO, controlled_unit.position - position, Color("d2a0ff"), 1.5, 5.0)
	if controller != null:
		draw_arc(Vector2.ZERO, radius + 3.0, 0.0, TAU, 24, Color("d2a0ff"), 2.0)
		draw_rect(Rect2(-5, -radius - 13, 10, 4), get_team_color())
	# Ground shadow for air units (Rocketeer / Kirov)
	if is_parachuting():
		var canopy := Vector2(0, -air_altitude - 18)
		draw_circle(Vector2.ZERO, radius, Color(0, 0, 0, 0.32))
		for side in [-1, 1]:
			draw_line(canopy + Vector2(13 * side, 0), _hull_sprite.position, Color("dfebef"), 1.0)
		draw_arc(canopy, 9.0, PI, TAU, 20, get_team_color(), 9.0)
		draw_line(canopy - Vector2(14, 0), canopy + Vector2(14, 0), Color.WHITE, 2.0)
	elif is_air:
		var sh_off := Vector2(4.0, air_altitude)
		if entity_id == "kirov":
			draw_circle(sh_off, radius * 0.85, Color(0.0, 0.0, 0.0, 0.34))
		else:
			draw_circle(sh_off, radius * 0.65, Color(0.0, 0.0, 0.0, 0.34))

	elif not cloaked:
		var size := radius * 0.72 if is_infantry else radius
		draw_set_transform(Vector2(size * 0.28, size * 0.18), 0.0, Vector2(1.25, 0.64))
		draw_circle(Vector2.ZERO, size, Color("08101966"), true, -1.0, true)
		draw_circle(Vector2.ZERO, size * 0.8, Color("08101966"), true, -1.0, true)
		draw_set_transform(Vector2.ZERO)

	if deployed and entity_id == "desolator":
		draw_circle(Vector2.ZERO, def_data.weapon.splash, Color(0.52, 1.0, 0.16, 0.16))
		draw_arc(Vector2.ZERO, def_data.weapon.splash, 0, TAU, 48, Color("94e84e"), 1.5)
	if deployed and entity_id == "gi":
		for i in range(6):
			var ang: float = float(i) * TAU / 6.0
			var p := Vector2.from_angle(ang) * 11.0
			draw_circle(p, 3.2, Color(0.68, 0.60, 0.42))
			draw_circle(p, 2.0, Color(0.80, 0.72, 0.52))

	# Harvester cargo bar
	if can_harvest and (selected or cargo > 0):
		var ratio: float = clampf(float(cargo) / float(harvest_capacity), 0.0, 1.0)
		draw_rect(Rect2(-11, radius + 4, 22, 3), Color(0.08, 0.08, 0.10, 0.85))
		draw_rect(Rect2(-11, radius + 4, 22 * ratio, 3), Color(0.98, 0.78, 0.16))

	# Mirage cloaked shimmer badge for friendly team
	if cloaked and team == GameData.Team.PLAYER:
		draw_arc(Vector2.ZERO, radius + 3.0, 0.0, TAU, 16, Color(0.45, 0.95, 0.85, 0.55), 1.5)
	if sonar_mark > 0.0:
		draw_arc(Vector2.ZERO, radius + 5.0, 0.0, TAU, 24, Color("68f9fb"), 1.5)
	if grip_left > 0.0:
		draw_arc(Vector2.ZERO, radius + 2.0, 0.0, TAU, 24, Color("df8af2"), 2.0)

	# Terror Drone parasitic hazard marker
	if parasite_team >= 0:
		var pulse: float = 0.55 + 0.45 * sin(Time.get_ticks_msec() * 0.018)
		var mark := Vector2(radius - 2.0, -radius + 2.0)
		draw_arc(Vector2.ZERO, radius + 3.0, 0.0, TAU, 16, Color(1.0, 0.24, 0.16, pulse), 1.8)
		draw_circle(mark, 4.5, Color(0.95, 0.16, 0.12, pulse))
		draw_line(mark - Vector2(3, 3), mark + Vector2(3, 3), Color(1.0, 0.92, 0.65), 1.4)
		draw_line(mark - Vector2(-3, 3), mark + Vector2(-3, 3), Color(1.0, 0.92, 0.65), 1.4)

	if not disguise.is_empty() and hidden_from(0):
		if world_ref.team_state.size() > 2:
			draw_rect(Rect2(-5, -radius - 15, 10, 4), GameData.COLORS[disguise.team])
		return
	draw_set_transform(_hull_sprite.position - Vector2(0, _sprite_lift))
	_draw_selection_and_hp(Vector2(radius + 2.0, radius + 2.0 + _sprite_lift * 0.8), radius * 2.1)
