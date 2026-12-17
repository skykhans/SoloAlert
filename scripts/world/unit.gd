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

var def_data: Dictionary = {}
var move_speed: float = 70.0
var is_infantry: bool = false
var is_air: bool = false
var fuel := 30.0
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
var _blink_cd: float = 0.0

var order_mode: int = OrderMode.IDLE
var target_pos: Vector2 = Vector2.ZERO
var target_entity: EntityBase = null
var target_ore_cell: Vector2i = Vector2i(-1, -1)
var target_refinery: Building = null
var target_bridge_id: int = -1

var cargo: int = 0
var harvest_capacity: int = 700
var _harvest_tick: float = 0.0
var _unload_tick: float = 0.0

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
var _killed_by_legion: bool = false

var _hull_sprite: Sprite2D
var _turret_sprite: Sprite2D
var _disguise_sprite: Sprite2D

var bucket := Vector2i.MIN

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		world_ref.index_unit(self)

func is_unit() -> bool:
	return true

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
	_hull_sprite.texture = SpriteAtlas.get_unit_hull(entity_id, faction)
	_hull_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_hull_sprite)

	if has_turret:
		_turret_sprite = Sprite2D.new()
		_turret_sprite.texture = SpriteAtlas.get_unit_turret(entity_id, faction)
		_turret_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(_turret_sprite)

	if can_cloak:
		_disguise_sprite = Sprite2D.new()
		_disguise_sprite.texture = SpriteAtlas.get_misc("mirage_tree")
		_disguise_sprite.visible = false
		add_child(_disguise_sprite)

	if can_harvest:
		order_mode = OrderMode.HARVEST

func is_repair_vehicle() -> bool:
	return entity_id == "ifv" and not passengers.is_empty() and passengers[0].id == "engineer"

func get_active_weapon() -> Dictionary:
	if entity_id == "ifv" and not passengers.is_empty():
		var rider: Dictionary = GameData.UNITS[passengers[0].id]
		return rider.get("deployed_weapon", rider.get("weapon", {}))
	if landed or returning: return {}
	if deployed and def_data.has("deployed_weapon"):
		return def_data["deployed_weapon"]
	return def_data.get("weapon", {})

func get_speed_mult() -> float:
	return super.get_speed_mult() * (0.78 if parasite_team >= 0 else 1.0)

func can_be_infested_by(attacker_team: int) -> bool:
	return is_alive and not is_infantry and not is_air and not bool(def_data.get("is_drone", false)) and parasite_team < 0 and world_ref != null and not world_ref.allied(team, attacker_team)

func infest_with(drone: Unit) -> bool:
	if not can_be_infested_by(drone.team) or iron_curtain_timer > 0.0:
		return false
	parasite_team = drone.team
	parasite_faction = drone.faction
	parasite_hp = maxf(40.0, drone.hp)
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

func purge_parasite() -> void:
	if parasite_team < 0:
		return
	parasite_team = -1
	parasite_hp = 0.0
	if world_ref != null and world_ref.fx != null:
		world_ref.fx.spawn_popup(global_position, "清除寄生无人机!", Color(0.35, 0.98, 0.55))
	AudioSynth.play("repair", -2.0)
	queue_redraw()

func take_damage(amount: float, damage_type: String, attacker_team: int, attacker_ref: EntityBase = null) -> void:
	if attacker_ref != null and attacker_ref.entity_id == "chrono_legion":
		_killed_by_legion = true
	else:
		_killed_by_legion = false
	var dmg: float = amount
	if deployed:
		dmg *= 0.65
	super.take_damage(dmg, damage_type, attacker_team, attacker_ref)

var orders: Array = []
var pace := 0.0
var patrol_end := Vector2.ZERO
var leader: Unit

func issue(mode: int, value: Variant, append := false, speed := 0.0) -> void:
	var cmd := {"mode": mode, "value": value, "speed": speed}
	if append and order_mode not in [OrderMode.IDLE, OrderMode.GUARD]:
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
	return other is Building and entity_id not in ["cutter", "ferry"] and Logistics.can_service(other, self)

func _process_service(delta: float) -> bool:
	if is_instance_valid(target_entity) and not target_entity.is_queued_for_deletion() and can_order_service(order_mode, target_entity):
		var reach := Logistics.VEHICLE_RANGE if order_mode == OrderMode.SERVICE else Logistics.FACILITY_RANGE
		if position.distance_to(target_entity.position) <= reach:
			path.clear()
			return false
		return _approach_entity(reach, delta)
	target_entity = null
	order_mode = OrderMode.IDLE
	return false

func _approach_entity(reach: float, delta: float) -> bool:
	if (_arrived() or _repath_timer <= 0) and target_pos != target_entity.position:
		path.clear()
	if path.is_empty(): target_pos = target_entity.position
	return _approach_work_site(target_pos, reach, delta)

func _approach_goal(delta: float) -> bool:
	# A waypoint can be reached just outside the actual service or unloading radius.
	if _arrived():
		if not _move_direct(position.direction_to(_path_goal), delta):
			path.clear()
			return false
		return true
	return _step_along_path(delta)

func can_charge(tower: EntityBase) -> bool:
	return entity_id == "tesla_trooper" and is_instance_valid(tower) and tower.is_alive and tower.entity_id == "tesla_coil" and tower.team == team and not world_ref.has_sufficient_power(team)

func charging_in_range() -> bool:
	return order_mode == OrderMode.CHARGE and can_charge(target_entity) and position.distance_to(target_entity.position) <= def_data.weapon.range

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
	if entity_id in ["ferry", "cutter"]:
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
	if not is_instance_valid(leader) or not leader.is_alive or leader.is_queued_for_deletion():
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
	if deployed and entity_id == "gi":
		deployed = false
		queue_redraw()
	target_entity = null
	target_pos = dest
	order_mode = OrderMode.MOVE
	_request_path(dest)

func order_attack_move(dest: Vector2) -> void:
	if deployed and entity_id == "gi":
		deployed = false
		queue_redraw()
	target_entity = null
	target_pos = dest
	order_mode = OrderMode.ATTACK_MOVE
	_request_path(dest)

func can_target(enemy: EntityBase) -> bool:
	if not is_instance_valid(enemy) or not enemy.is_alive: return false
	if can_capture and enemy.is_building():
		return enemy.entity_id != "outpost" and (not world_ref.allied(enemy.team, team) or enemy.hp < enemy.max_hp)
	var w: Dictionary = def_data.get("weapon", {}) if entity_id == "wing" else get_active_weapon()
	if w.is_empty(): return false
	if enemy is Unit and enemy.is_air: return w.get("can_hit_air", false)
	return not w.get("air_only", false)

func order_attack(enemy: EntityBase) -> void:
	if not can_target(enemy): return
	if can_capture and enemy.is_building():
		var point: Vector2 = world_ref.battle_map.approach_point(position, enemy.position, enemy.radius + 26.0)
		if point == Vector2.INF: return
		order_move(point)
		target_entity = enemy
		order_mode = OrderMode.CAPTURE_OR_REPAIR
		return
	if deployed and entity_id == "gi":
		var eff_r: float = float(get_active_weapon().get("range", 180.0)) + (enemy.radius if enemy.is_building() else 0.0)
		if global_position.distance_to(enemy.global_position) > eff_r:
			deployed = false
			queue_redraw()
	target_entity = enemy
	order_mode = OrderMode.ATTACK_TARGET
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
	var teleport := faction == "allied" and cargo > 0
	var dock := Vector2.INF
	if is_instance_valid(ref) and ref.is_alive and not ref.is_queued_for_deletion() and ref.team == team and ref.entity_id == "refinery":
		dock = world_ref.battle_map.approach_point(position, ref.position, ref.radius + 32.0, teleport)
	if dock == Vector2.INF:
		ref = world_ref.find_nearest_refinery(team, position, teleport)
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
		if position.distance_to(target_refinery.position) <= target_refinery.radius + 32.0: return "正在卸矿"
		return "运矿回厂"
	if order_mode != OrderMode.HARVEST: return "暂停采矿"
	if world_ref.battle_map.ore_amounts.has(world_ref.battle_map.world_to_cell(position)): return "正在采矿"
	return "前往矿点"

func order_stop() -> void:
	orders.clear()
	pace = 0.0
	leader = null
	path.clear()
	path_idx = 0
	target_entity = null
	target_bridge_id = -1
	order_mode = OrderMode.IDLE

func order_guard() -> void:
	order_stop()
	target_pos = global_position
	order_mode = OrderMode.GUARD

func trigger_deploy() -> bool:
	if entity_id == "wing":
		returning = not landed
		return returning
	if capacity > 0:
		if passengers.is_empty():
			return false
		var aboard := passengers.size()
		Logistics.unload(self)
		return passengers.size() < aboard
	if not can_deploy:
		return false
	if entity_id == "gi":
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
	if entity_id in ["cutter", "ferry"]:
		path = world_ref.battle_map.water_route(position, dest, entity_id == "ferry")
		path_idx = 0
		return
	if is_air or entity_id == "wing":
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

func parking_position() -> Vector2:
	return airfield.position + Vector2(air_slot % 2 - 0.5, air_slot / 2 - 0.5) * 40.0

func _flight(delta: float) -> bool:
	if not is_instance_valid(airfield) or airfield.is_queued_for_deletion() or airfield.team != team:
		world_ref.reserve_air_slot(self)
	if landed:
		if airfield == null or position.distance_to(airfield.position) > 40:
			returning = true
		elif fuel < 30:
			if airfield.is_powered(): fuel = minf(30.0, fuel + 6.0 * delta)
			return true
		elif order_mode == OrderMode.IDLE:
			return true
		landed = false
		is_air = true
		z_index = 25
	air_altitude = move_toward(air_altitude, 24, 32 * delta)
	fuel = maxf(0, fuel - delta)
	if airfield != null and fuel * move_speed <= position.distance_to(parking_position()): returning = true
	if fuel <= 0: returning = true
	if not returning: return false
	if airfield == null:
		if fuel <= 0: take_damage(delta * 12, "siege", team)
		return true
	var pad := parking_position()
	position = position.move_toward(pad, move_speed * delta)
	air_altitude = minf(air_altitude, position.distance_to(pad) * 0.27)
	if position == pad:
		order_stop()
		landed = true
		returning = false
		is_air = false
		z_index = 0
	return true

func _physics_process(delta: float) -> void:
	if not is_alive or world_ref == null:
		return

	advance_cooldown(delta)
	_repath_timer = maxf(0.0, _repath_timer - delta)
	_blink_cd = maxf(0.0, _blink_cd - delta)
	_scan_timer -= delta

	# Self-healing (Tanya / Apocalypse Tank)
	var self_heal: float = float(def_data.get("self_heal", 0.0))
	if self_heal > 0.0 and hp < max_hp:
		heal(self_heal * delta)

	# Terror Drone parasitic internal damage
	if parasite_team >= 0 and is_alive:
		if iron_curtain_timer > 0.0:
			parasite_team = -1
			parasite_hp = 0.0
			world_ref.fx.spawn_popup(global_position, "铁幕粉碎寄生体!", Color(1.0, 0.45, 0.30))
			queue_redraw()
		else:
			_parasite_tick -= delta
			if _parasite_tick <= 0.0:
				_parasite_tick += 0.65
				world_ref.fx.spawn_smoke(global_position, true)
				var tick_dmg: float = 42.0 * (1.25 if parasite_rank >= 1 else 1.0)
				take_damage(tick_dmg, "chrono", parasite_team, null)
				if not is_alive:
					return

	var moved: bool = false
	if order_mode == OrderMode.IDLE:
		pace = 0.0
		while order_mode == OrderMode.IDLE and not orders.is_empty():
			_execute(orders.pop_front())
	if is_repair_vehicle(): Logistics.service(self, delta)
	if entity_id == "wing" and _flight(delta):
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

	# Smoothly apply visuals
	if _hull_sprite != null:
		_hull_sprite.rotation = _hull_angle
	if _turret_sprite != null:
		_turret_sprite.rotation = _turret_angle

	# Fog visibility for enemy units
	if not world_ref.allied(team, 0):
		var vis: bool = world_ref.fog_of_war.is_world_visible(global_position)
		if cloaked and vis:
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
	if faction == "soviet" and _scan_timer <= 0.0 and _fire_cd <= 0.0:
		_scan_timer = 0.25
		var w := get_active_weapon()
		var foe: EntityBase = world_ref.find_best_target(position, w.range, team, true, w)
		if foe != null: _aim_and_fire(foe, w, delta)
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
		_unload_tick += delta
		if _unload_tick >= 0.35:
			_unload_tick = 0.0
			if cargo > 0:
				var stats: Dictionary = world_ref.team_state[team].stats
				stats.ore_delivered = stats.get("ore_delivered", 0) + cargo
				world_ref.add_credits(team, cargo)
				if team == GameData.Team.PLAYER or world_ref.fog_of_war.is_world_visible(global_position):
					world_ref.fx.spawn_popup(global_position + Vector2(0, -18), "+$" + str(cargo), Color(0.98, 0.85, 0.22))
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
	if bmap.ore_amounts.has(cur_cell):
		target_ore_cell = cur_cell
		_collect_ore(cur_cell, delta)
		return false

	if target_ore_cell.x < 0 and _repath_timer > 0.0 and path.is_empty(): return false
	if not bmap.ore_amounts.has(target_ore_cell) or not bmap.can_walk_between(cur_cell, target_ore_cell):
		target_ore_cell = bmap.find_nearest_ore_cell(global_position, 65, true)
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
	if world_ref.allied(b.team, team) and b.hp >= b.max_hp:
		target_entity = null
		order_mode = OrderMode.IDLE
		return false
	var dist: float = global_position.distance_to(b.global_position)
	if dist <= b.radius + 26.0:
		if world_ref.allied(b.team, team):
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

func _process_combat_and_move(delta: float) -> bool:
	var w: Dictionary = get_active_weapon()
	var has_weapon: bool = not w.is_empty()
	var w_range: float = float(w.get("range", 140.0))
	var min_range: float = float(w.get("min_range", 0.0))

	if order_mode == OrderMode.MOVE:
		# Pure move order: follow path to destination
		var moved := _follow_route(target_pos, delta)
		if _arrived():
			order_mode = OrderMode.IDLE
		if has_turret:
			_turret_angle = rotate_toward(_turret_angle, _hull_angle, delta * 5.0)
		return moved

	if order_mode == OrderMode.ATTACK_GROUND:
		if not has_weapon:
			order_mode = OrderMode.IDLE
			return false
		var dist: float = global_position.distance_to(target_pos)
		if dist <= w_range and dist >= min_range:
			_aim_and_fire_pos(target_pos, w, delta)
			return false
		elif dist < min_range:
			var away := (global_position - target_pos).normalized()
			_move_direct(away if away.length_squared() > 0.01 else Vector2.RIGHT, delta)
			return true
		else:
			return _follow_route(target_pos, delta)

	if order_mode == OrderMode.ATTACK_TARGET:
		var invalid_air: bool = is_instance_valid(target_entity) and target_entity.is_unit() and (target_entity as Unit).is_air and not bool(w.get("can_hit_air", false))
		var invalid_ground: bool = is_instance_valid(target_entity) and bool(w.get("air_only", false)) and (not target_entity.is_unit() or not (target_entity as Unit).is_air)
		if not is_instance_valid(target_entity) or not target_entity.is_alive or world_ref.allied(target_entity.team, team) or not has_weapon or invalid_air or invalid_ground:
			target_entity = null
			order_mode = OrderMode.IDLE
		else:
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
			if has_weapon and dist <= effective_range and dist >= min_range:
				_aim_and_fire(target_entity, w, delta)
				return false
			elif has_weapon and dist < min_range:
				# V3 launcher backs away slightly if enemy too close
				var away := (global_position - target_entity.global_position).normalized()
				_move_direct(away if away.length_squared() > 0.01 else Vector2.RIGHT, delta)
				return true
			else:
				return _follow_route(target_entity.global_position, delta, true)

	# Auto-acquire enemies in IDLE, GUARD, or ATTACK_MOVE
	if has_weapon:
		if not is_instance_valid(target_entity) or not target_entity.is_alive or world_ref.allied(target_entity.team, team) or not world_ref.spotted(target_entity, team) or (target_entity.is_unit() and (target_entity as Unit).is_air and not bool(w.get("can_hit_air", false))):
			target_entity = null
		if target_entity == null and _scan_timer <= 0.0:
			_scan_timer = 0.25
			var scan_r: float = w_range + 65.0 if order_mode != OrderMode.IDLE else w_range + 35.0
			target_entity = world_ref.find_best_target(global_position, scan_r, team, false, w)
		if target_entity != null:
			var d: float = global_position.distance_to(target_entity.global_position)
			if _try_terror_infest(target_entity, d, w_range):
				return false
			var eff_r: float = w_range + (target_entity.radius if target_entity.is_building() else 0.0)
			if d < min_range:
				target_entity = null
			elif d <= eff_r:
				_aim_and_fire(target_entity, w, delta)
				return false
			elif order_mode in [OrderMode.ATTACK_MOVE, OrderMode.PATROL] or (order_mode == OrderMode.GUARD and global_position.distance_to(target_pos) < 160.0):
				if d <= eff_r + 120.0:
					return _follow_route(target_entity.global_position, delta, true)
			else:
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
			if target != null:
				world_ref.fire_weapon(self, target, w, muzzle, dmg)
			else:
				world_ref.fire_weapon_at_pos(self, aim_pos, w, muzzle, dmg)

func _step_along_path(delta: float) -> bool:
	if deployed:
		return false
	if path.is_empty() or path_idx >= path.size():
		return false
	while path_idx < path.size() and position.distance_squared_to(path[path_idx]) < 100.0:
		path_idx += 1
	if _arrived(): return false
	var waypoint := path[path_idx]
	if not _passable(waypoint) or not _move_direct(position.direction_to(waypoint), delta):
		# The route changed under this unit (bridge, new building).
		path.clear()
		_repath_timer = 0.0
		return false
	return true

func _passable(point: Vector2) -> bool:
	if is_air: return true
	var map: BattleMap = world_ref.battle_map
	var cell := map.world_to_cell(point)
	if entity_id in ["cutter", "ferry"]: return map.water_passable(cell, entity_id == "ferry")
	return map.is_walkable_tile(cell)

func _move_direct(dir: Vector2, delta: float) -> bool:
	var sep: Vector2 = world_ref.compute_separation_force(self)
	var move_dir: Vector2 = (dir + sep.limit_length() * 0.65).normalized()
	if move_dir == Vector2.ZERO:
		return false
	if can_chrono_blink and _blink_cd <= 0.0 and (order_mode == OrderMode.MOVE or order_mode == OrderMode.ATTACK_MOVE):
		var rem_dist: float = global_position.distance_to(target_pos)
		if rem_dist > 175.0:
			var jump_dir: Vector2 = (target_pos - global_position).normalized()
			var jump_pt: Vector2 = global_position + jump_dir * minf(rem_dist, 210.0)
			var land_cell: Vector2i = world_ref.battle_map.find_nearest_walkable(world_ref.battle_map.world_to_cell(jump_pt), 4)
			if world_ref.battle_map.is_walkable_tile(land_cell):
				var old_p := global_position
				position = world_ref.battle_map.cell_to_world(land_cell)
				_blink_cd = 2.8
				world_ref.fx.spawn_beam(old_p, position, Color(0.45, 0.94, 1.0), 3.0)
				_request_path(target_pos)
				return true

	var cur_speed: float = move_speed * get_speed_mult() * (0.45 if chrono_slow_timer > 0.0 else 1.0)
	if pace > 0.0:
		cur_speed = minf(cur_speed, pace)
	var next_pos: Vector2 = global_position + move_dir * cur_speed * delta
	var bmap: BattleMap = world_ref.battle_map
	if not _passable(next_pos):
		next_pos = global_position + dir * cur_speed * delta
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
		if u == self or not u.is_alive or world_ref.allied(u.team, team) or not u.crushable:
			continue
		if global_position.distance_squared_to(u.global_position) <= (radius + u.radius * 0.5) * (radius + u.radius * 0.5):
			world_ref.fx.spawn_popup(u.global_position, "碾压!", Color(1.0, 0.45, 0.25))
			u.take_damage(9999.0, "cannon", team, self)

func _on_destroyed(attacker_team: int) -> void:
	Logistics.lose_passengers(self, attacker_team)
	if world_ref != null and world_ref.fx != null:
		world_ref.fx.spawn_explosion(global_position, radius * 1.4, not is_infantry)
	if parasite_team >= 0 and not _killed_by_legion and world_ref != null:
		var p_team: int = parasite_team
		var p_fac: String = parasite_faction
		var p_hp: float = parasite_hp
		var p_rank: int = parasite_rank
		var p_xp: float = parasite_xp
		parasite_team = -1
		var emerged: Unit = world_ref.spawn_unit(p_team, "terror_drone", global_position, p_fac)
		emerged.vet_rank = p_rank
		emerged.xp = p_xp
		if p_rank == 1:
			emerged.max_hp = round(emerged.base_max_hp * 1.25)
		elif p_rank >= 2:
			emerged.max_hp = round(emerged.base_max_hp * 1.55)
		emerged.hp = clampf(p_hp, 40.0, emerged.max_hp)
		emerged.gain_xp(120.0)
		if world_ref.fx != null:
			world_ref.fx.spawn_popup(global_position, "寄生体脱壳而出!", Color(1.0, 0.35, 0.25))

func _draw() -> void:
	# Ground shadow for air units (Rocketeer / Kirov)
	if is_air:
		var sh_off := Vector2(4.0, air_altitude)
		if entity_id == "kirov":
			draw_circle(sh_off, radius * 0.85, Color(0.0, 0.0, 0.0, 0.34))
		else:
			draw_circle(sh_off, radius * 0.65, Color(0.0, 0.0, 0.0, 0.34))

	# GI Sandbags when deployed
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

	# Terror Drone parasitic hazard marker
	if parasite_team >= 0:
		var pulse: float = 0.55 + 0.45 * sin(Time.get_ticks_msec() * 0.018)
		var mark := Vector2(radius - 2.0, -radius + 2.0)
		draw_arc(Vector2.ZERO, radius + 3.0, 0.0, TAU, 16, Color(1.0, 0.24, 0.16, pulse), 1.8)
		draw_circle(mark, 4.5, Color(0.95, 0.16, 0.12, pulse))
		draw_line(mark - Vector2(3, 3), mark + Vector2(3, 3), Color(1.0, 0.92, 0.65), 1.4)
		draw_line(mark - Vector2(-3, 3), mark + Vector2(-3, 3), Color(1.0, 0.92, 0.65), 1.4)

	_draw_selection_and_hp(Vector2(radius + 2.0, radius + 2.0), radius * 2.1)
