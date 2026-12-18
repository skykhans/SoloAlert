extends RefCounted
## Stateless aircraft flight, airfield return/rearm, and paradrop descent behaviour.

static func begin_descent(u: Unit, height: float = Unit.DROP_HEIGHT) -> void:
	u.is_air = true
	u.air_altitude = height
	u.z_index = 25
	u._hull_sprite.position.y = -u.air_altitude
	u.queue_redraw()

static func descend(u: Unit, delta: float) -> void:
	u.air_altitude = move_toward(u.air_altitude, 0.0, BattleMap.TS * delta)
	u._hull_sprite.position.y = -u.air_altitude
	if u.air_altitude == 0.0:
		u.is_air = false
		u.z_index = 0
	u.queue_redraw()

static func parking_position(u: Unit) -> Vector2:
	return u.airfield.position + Vector2(u.air_slot % 2 - 0.5, u.air_slot / 2 - 0.5) * 40.0

static func has_air_slot(u: Unit) -> bool:
	return is_instance_valid(u.airfield) and u.airfield.is_alive and not u.airfield.is_queued_for_deletion() and u.airfield.team == u.team

static func ready_for_orders(u: Unit) -> bool:
	return has_air_slot(u) and not u.returning and u._fire_cd <= 0.0 and (not u.landed or u.fuel >= Unit.MAX_FUEL)

static func begin_return(u: Unit, resume_attack := false) -> void:
	if u.returning: return
	if resume_attack and u.orders.is_empty():
		if u.order_mode == Unit.OrderMode.ATTACK_TARGET and is_instance_valid(u.target_entity) and u.can_target(u.target_entity):
			u.orders.append({"mode": Unit.OrderMode.ATTACK_TARGET, "value": u.target_entity, "speed": u.pace})
		elif u.order_mode == Unit.OrderMode.ATTACK_MOVE:
			u.orders.append({"mode": Unit.OrderMode.ATTACK_MOVE, "value": u.target_pos, "speed": u.pace})
	u._clear_current_order()
	u.returning = true
	u._set_cloaked(false)

static func flight(u: Unit, delta: float) -> bool:
	if not has_air_slot(u):
		u.world_ref.reserve_air_slot(u)
		begin_return(u, true)
	if u.landed:
		if u.returning or u.position.distance_to(u.airfield.position) > 40:
			begin_return(u)
		elif u.fuel < Unit.MAX_FUEL or u._fire_cd > 0.0:
			if u.airfield.is_powered():
				u.fuel = minf(Unit.MAX_FUEL, u.fuel + 6.0 * delta)
				u._fire_cd = maxf(0.0, u._fire_cd - delta)
			return true
		elif u.order_mode == Unit.OrderMode.IDLE:
			return true
		u.landed = false
		u.is_air = true
		if u.entity_id == "j20" and not u.returning: u._set_cloaked(true)
		u.z_index = 25
	u.air_altitude = move_toward(u.air_altitude, 24, 32 * delta)
	u.fuel = maxf(0, u.fuel - delta)
	if u.fuel <= 0 or (u.airfield != null and u.fuel * u.move_speed <= u.position.distance_to(parking_position(u))): begin_return(u, true)
	if not u.returning: return false
	if u.airfield == null:
		if u.fuel <= 0:
			u._fuel_dmg_acc += delta * 12.0
			var chunk := floorf(u._fuel_dmg_acc)
			if chunk >= 1.0:
				u._fuel_dmg_acc -= chunk
				u.take_damage(chunk, "siege", u.team)
		return true
	var pad := parking_position(u)
	u._hull_angle = rotate_toward(u._hull_angle, u.position.angle_to_point(pad), delta * 9.0)
	u.position = u.position.move_toward(pad, u.move_speed * delta)
	u.air_altitude = minf(u.air_altitude, u.position.distance_to(pad) * 0.27)
	if u.position == pad:
		u._clear_current_order()
		u.landed = true
		u.returning = false
		u.is_air = false
		u.z_index = 1
	return true
