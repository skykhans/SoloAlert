extends RefCounted
## Stateless service/repair approach, Tesla Coil charging, and Engineer/Spy capture & bridge repair behaviour.

static func can_order_service(u: Unit, mode: int, other: EntityBase) -> bool:
	if mode == Unit.OrderMode.SERVICE:
		return other is Unit and EntityBase.Logistics.can_service(u, other)
	return other is Building and EntityBase.Logistics.can_service(other, u)

static func order_service(u: Unit, mode: int, arg: Variant) -> void:
	if is_instance_valid(arg) and can_order_service(u, mode, arg):
		var point := EntityBase.Logistics.service_point(u, arg) if mode == Unit.OrderMode.SERVICE else EntityBase.Logistics.service_point(arg, u)
		if point == Vector2.INF:
			if u.team == GameData.Team.PLAYER: u.world_ref.status_message.emit(u.tr("SERVICE_UNREACHABLE"), Color.ORANGE)
			return
		u.order_move(point)
		u.target_pos = arg.position
		u.target_entity = arg
		u.order_mode = mode
		u.service_since = -1.0

static func process_service(u: Unit, delta: float) -> bool:
	if is_instance_valid(u.target_entity) and not u.target_entity.is_queued_for_deletion() and can_order_service(u, u.order_mode, u.target_entity):
		var repairing := u.order_mode == Unit.OrderMode.SERVICE
		var arrived := u.position.distance_to(u.target_entity.position) <= EntityBase.Logistics.VEHICLE_RANGE if repairing else EntityBase.Logistics.at_facility(u.target_entity, u)
		if arrived:
			u.path.clear()
			return false
		u.service_since = -1.0
		if u.is_naval():
			if not u.path.is_empty(): return u._approach_goal(delta)
			var berth := EntityBase.Logistics.service_point(u.target_entity, u)
			if berth != Vector2.INF:
				u._request_path(berth)
				return false
		else:
			return u._approach_entity(EntityBase.Logistics.service_range(u if repairing else u.target_entity), delta)
	u.target_entity = null
	u.order_mode = Unit.OrderMode.IDLE
	u.service_since = -1.0
	return false

static func can_charge(u: Unit, tower: EntityBase) -> bool:
	return u.entity_id == "tesla_trooper" and is_instance_valid(tower) and tower.is_alive and not tower.is_queued_for_deletion() and tower.entity_id == "tesla_coil" and tower.team == u.team

static func charging_in_range(u: Unit) -> bool:
	return u.is_alive and not u.is_queued_for_deletion() and u.chrono_lock <= 0.0 and u.order_mode == Unit.OrderMode.CHARGE and can_charge(u, u.target_entity) and u.position.distance_to(u.target_entity.position) <= u.def_data.weapon.range

static func order_charge(u: Unit, arg: Variant) -> void:
	if can_charge(u, arg):
		var point: Vector2 = u.world_ref.battle_map.approach_point(u.position, arg.position, u.def_data.weapon.range)
		if point == Vector2.INF: return
		u.order_move(point)
		u.target_entity = arg
		u.order_mode = Unit.OrderMode.CHARGE

static func process_charge(u: Unit, delta: float) -> bool:
	if not can_charge(u, u.target_entity):
		u.target_entity = null
		u.order_mode = Unit.OrderMode.IDLE
		return false
	if not charging_in_range(u): return u._approach_work_site(u.target_entity.position, u.def_data.weapon.range, delta)
	u._hull_angle = u.position.angle_to_point(u.target_entity.position)
	if u._fire_cd <= 0.0:
		u.world_ref.fx.spawn_tesla_arc(u.position, u.target_entity.position, 3.0)
		u._fire_cd += u.def_data.weapon.cooldown * u.get_cooldown_mult()
	return false

static func cancel_charging(u: Unit, tower: Building = null) -> void:
	if u.order_mode == Unit.OrderMode.CHARGE and (tower == null or u.target_entity == tower): u._clear_current_order()
	for i in range(u.orders.size() - 1, -1, -1):
		if u.orders[i].mode == Unit.OrderMode.CHARGE and (tower == null or u.orders[i].value == tower): u.orders.remove_at(i)

static func cancel_site_orders(u: Unit, site: Building) -> void:
	if u.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and u.target_entity == site: u._clear_current_order()
	for i in range(u.orders.size() - 1, -1, -1):
		if u.orders[i].mode == Unit.OrderMode.ATTACK_TARGET and u.orders[i].value == site: u.orders.remove_at(i)

static func order_repair_bridge(u: Unit, bridge_id: int) -> void:
	if not u.can_capture or u.world_ref == null:
		return
	var br: Dictionary = u.world_ref.battle_map.get_bridge_by_id(bridge_id)
	if br.is_empty() or bool(br["intact"]):
		return
	var point: Vector2 = u.world_ref.battle_map.approach_point(u.position, br.center, Unit.BRIDGE_REPAIR_RANGE)
	if point == Vector2.INF: return
	u.order_move(point)
	u.target_bridge_id = bridge_id
	u.order_mode = Unit.OrderMode.REPAIR_BRIDGE

static func process_engineer(u: Unit, delta: float) -> bool:
	if not is_instance_valid(u.target_entity) or not u.target_entity.is_alive or not u.target_entity.is_building() or u.target_entity.is_queued_for_deletion() or u.target_entity.entity_id == "outpost":
		u.target_entity = null
		u.order_mode = Unit.OrderMode.IDLE
		return false
	var b := u.target_entity as Building
	if u.entity_id == "spy":
		if not u.world_ref.can_infiltrate(u.team, b):
			u.target_entity = null
			u.order_mode = Unit.OrderMode.IDLE
			return false
		if u.position.distance_to(b.position) > b.radius + 26.0:
			return u._approach_work_site(b.position, b.radius + 26.0, delta)
		u._fx.finish_work(u, b.position, false)
		u.world_ref.infiltrate(u, b)
		return false
	if u.world_ref.allied(b.team, u.team) and b.hp >= b.max_hp and b.demolition.is_empty():
		u.target_entity = null
		u.order_mode = Unit.OrderMode.IDLE
		return false
	var dist: float = u.global_position.distance_to(b.global_position)
	if dist <= b.radius + 26.0:
		u._fx.finish_work(u, b.position, u.world_ref.allied(b.team, u.team))
		if u.world_ref.allied(b.team, u.team):
			if not b.demolition.is_empty(): b.disarm()
			b.heal(b.max_hp)
			u.world_ref.fx.spawn_popup(b.global_position, u.tr("SERVICE_REPAIRED"), Color(0.35, 1.0, 0.45))
			AudioSynth.play_at(u.world_ref, "repair", b.global_position, 0.0, 0.05, u.team == GameData.Team.PLAYER)
		else:
			var prev_owner := b.team
			u.world_ref.capture_building(b, u.team)
			u.world_ref.fx.spawn_popup(b.global_position, u.tr("SERVICE_CAPTURED"), Color(1.0, 0.85, 0.25))
			AudioSynth.play_at(u.world_ref, "ready", b.global_position, 0.0, 0.05, u.team == GameData.Team.PLAYER or prev_owner == GameData.Team.PLAYER)
			if u.team == GameData.Team.PLAYER or prev_owner == GameData.Team.PLAYER:
				AudioSynth.play_eva("building_captured")
		u.is_alive = false
		u.died.emit(u, u.team)
		return false
	return u._approach_work_site(b.position, b.radius + 26.0, delta)

static func process_engineer_bridge(u: Unit, delta: float) -> bool:
	var br: Dictionary = u.world_ref.battle_map.get_bridge_by_id(u.target_bridge_id)
	if br.is_empty() or bool(br["intact"]):
		u.target_bridge_id = -1
		u.order_mode = Unit.OrderMode.IDLE
		return false
	var br_center: Vector2 = br["center"]
	var dist: float = u.global_position.distance_to(br_center)
	if dist <= Unit.BRIDGE_REPAIR_RANGE:
		if u.world_ref.battle_map.repair_bridge(u.target_bridge_id):
			u._fx.finish_work(u, br_center, true)
			u.world_ref.fx.spawn_popup(br_center, u.tr("SERVICE_BRIDGE"), Color(0.35, 1.0, 0.45))
			AudioSynth.play("ready")
			u.is_alive = false
			u.died.emit(u, u.team)
			return false
	return u._approach_work_site(br_center, Unit.BRIDGE_REPAIR_RANGE, delta)
