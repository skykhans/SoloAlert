extends RefCounted
## Stateless unit order issuance, command execution, targeting validation, and deployment actions.

const UnitTransport := preload("res://scripts/world/entities/unit_transport.gd")
const UnitService := preload("res://scripts/world/entities/unit_service.gd")
const UnitAircraft := preload("res://scripts/world/entities/unit_aircraft.gd")

static func issue(u: Unit, mode: int, value: Variant, append := false, speed := 0.0, plan := {}) -> void:
	var cmd := {"mode": mode, "value": value, "speed": speed}
	if not plan.is_empty(): cmd.maneuver = plan
	if u._is_wing and not u.ready_for_orders():
		if not append: u.orders.clear()
		u.orders.append(cmd)
		return
	if append and (u.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD] or not u.orders.is_empty()):
		u.orders.append(cmd)
		return
	u.orders.clear()
	execute(u, cmd)

static func execute(u: Unit, cmd: Dictionary) -> void:
	u.pace = cmd.speed
	u.focus_armor = ""
	u.leader = null
	var arg = cmd.value
	match cmd.mode:
		Unit.OrderMode.GUARD:
			u.stance = Unit.Stance.GUARD
			u.order_attack_move(arg)
		Unit.OrderMode.MOVE: u.order_move(arg, cmd.get("maneuver", {}))
		Unit.OrderMode.ATTACK_MOVE: u.order_attack_move(arg, cmd.get("maneuver", {}))
		Unit.OrderMode.ATTACK_TARGET:
			if is_instance_valid(arg): u.order_attack(arg)
		Unit.OrderMode.ATTACK_GROUND: u.order_attack_ground(arg)
		Unit.OrderMode.REPAIR_BRIDGE: u.order_repair_bridge(arg)
		Unit.OrderMode.HARVEST: u.order_harvest_cell(arg)
		Unit.OrderMode.RETURN_ORE:
			if is_instance_valid(arg): u.order_return_refinery(arg)
		Unit.OrderMode.PATROL:
			u.patrol_end = u.global_position
			u.order_attack_move(arg)
			u.order_mode = Unit.OrderMode.PATROL
		Unit.OrderMode.SERVICE, Unit.OrderMode.SEEK_SERVICE: UnitService.order_service(u, cmd.mode, arg)
		Unit.OrderMode.CHARGE: UnitService.order_charge(u, arg)
		Unit.OrderMode.BOARD: UnitTransport.order_board(u, arg)
		Unit.OrderMode.FOLLOW: UnitTransport.order_follow(u, arg)

static func can_target(u: Unit, enemy: EntityBase) -> bool:
	if not is_instance_valid(enemy) or not enemy.is_alive or enemy.is_queued_for_deletion() or u.controlled_unit != null: return false
	if u.can_capture and enemy.is_building():
		return enemy.entity_id != "outpost" and (not u.world_ref.allied(enemy.team, u.team) or enemy.hp < enemy.max_hp or not enemy.demolition.is_empty())
	if u.world_ref.allied(u.team, enemy.team): return false
	if enemy is Unit and enemy.hidden_from(u.team): return false
	if u.entity_id == "spy":
		if enemy.team == GameData.Team.NEUTRAL: return false
		if enemy is Unit: return enemy.is_infantry and not enemy.is_air and enemy.entity_id not in ["guard_dog", "spy"]
		return u.world_ref.can_infiltrate(u.team, enemy)
	var w: Dictionary = u.def_data.weapon if u._is_wing or u.is_parachuting() else u.get_active_weapon(enemy)
	return not w.is_empty() and enemy.can_be_hit_by(w)

static func order_attack(u: Unit, enemy: EntityBase) -> void:
	if not can_target(u, enemy): return
	if u.entity_id == "spy" and enemy is Unit:
		u._clear_current_order()
		u.disguise = {"id": enemy.entity_id, "faction": enemy.faction, "team": enemy.team}
		u._last_vis_masked = -1
		if u.team == GameData.Team.PLAYER: u.world_ref.status_message.emit(u.tr("UNIT_DISGUISE") % enemy.display_name, Color.SKY_BLUE)
		return
	if (u.can_capture or u.entity_id == "spy") and enemy.is_building():
		var point: Vector2 = u.world_ref.battle_map.approach_point(u.position, enemy.position, enemy.radius + 26.0)
		if point == Vector2.INF: return
		u.order_move(point)
		u.target_entity = enemy
		u.order_mode = Unit.OrderMode.CAPTURE_OR_REPAIR
		return
	if u.deployed:
		var eff_r: float = u.field_range(u.get_active_weapon().get("range", 180.0)) + (enemy.radius if enemy.is_building() else 0.0)
		if u.entity_id == "desolator" or u.global_position.distance_to(enemy.global_position) > eff_r:
			u.deployed = false
			u.queue_redraw()
	u.target_entity = enemy
	u.focus_armor = enemy.armor_type
	u.order_mode = Unit.OrderMode.ATTACK_TARGET
	var weapon := u.get_active_weapon(enemy)
	var reach := u.field_range(weapon.get("range", 0.0))
	if u.uses_c4(enemy):
		reach = enemy.radius + 26.0
	elif enemy.is_building():
		reach += enemy.radius
	if u.position.distance_to(enemy.position) <= reach and u.has_firing_line(enemy, weapon):
		u.path.clear()
		u.path_idx = 0
		u._repath_timer = 0.0
	else:
		u._request_path(enemy.global_position)

static func deployment_available(u: Unit) -> bool:
	if u.is_parachuting() or u.chrono_lock > 0.0: return false
	if u.controlled_unit != null: return true
	if u.entity_id == "mcv" and (u.parasite_team >= 0 or not u.demolition.is_empty()): return false
	if u._is_wing: return not u.landed and not u.returning
	if u.capacity > 0: return not u.passengers.is_empty()
	return u.can_deploy

static func trigger_deploy(u: Unit) -> bool:
	if not deployment_available(u): return false
	if u.controlled_unit != null:
		u.release_control()
		return true
	if u._is_wing:
		UnitAircraft.begin_return(u)
		return true
	if u.capacity > 0:
		var aboard := u.passengers.size()
		EntityBase.Logistics.unload(u)
		return u.passengers.size() < aboard
	if u.entity_id in ["gi", "desolator"]:
		u.deployed = not u.deployed
		if u.deployed:
			u.order_stop()
		AudioSynth.play("click")
		u.queue_redraw()
		return true
	elif u.entity_id == "mcv" and u.world_ref != null:
		return u.world_ref.deploy_mcv(u)
	return false
