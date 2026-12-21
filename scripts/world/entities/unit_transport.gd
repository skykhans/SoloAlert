extends RefCounted
## Stateless transport, IFV weapon mount, boarding, travel check, and escort follow behaviour.

const MOUNT_TINTS := {"pla":Color("56a572"), "pathfinder":Color("ffca58"), "phase_ranger":Color("54ecff"),
	"pulse_scout":Color("cf89ff"), "sky_lancer":Color("ffb346"), "arc_guard":Color("79eade")}

static func refresh_ifv_mount(u: Unit) -> void:
	u._rider_arms = {}
	var rider_id: String = "" if u.passengers.is_empty() else u.passengers[0].id
	u.sight_range = u.def_data.sight + (3 if rider_id == "spy" else 0)
	u.def_data.detect_spy = rider_id != "" and GameData.UNITS[rider_id].get("detect_spy", false)
	if rider_id != "" and rider_id != "guard_dog" and rider_id != "spy":
		var rider: Dictionary = GameData.UNITS[rider_id]
		u._rider_arms = GameData.faction_item(rider, rider.faction, "")
	u._cache_arms()
	var mount := "repair" if u.is_repair_vehicle() else str(u.get_active_weapon().proj_type)
	if rider_id == "flak_trooper" or rider_id == "sniper" or rider_id == "guard_dog" or rider_id == "spy":
		mount = rider_id
	if rider_id == "phase_ranger": mount = "sniper"
	if rider_id == "pulse_scout": mount = "radiation"
	u._turret_sprite.self_modulate = MOUNT_TINTS.get(rider_id, Color.WHITE)
	u._turret_sprite.texture = SpriteAtlas.get_unit_turret(u.entity_id, u.faction, "" if mount == "rocket" else mount)
	if not _mount_supports(u, u.order_mode, u.target_entity): u._clear_current_order()
	for i in range(u.orders.size() - 1, -1, -1):
		if not _mount_supports(u, u.orders[i].mode, u.orders[i].value): u.orders.remove_at(i)

static func _mount_supports(u: Unit, mode: int, target: Variant) -> bool:
	match mode:
		Unit.OrderMode.SERVICE: return u.is_repair_vehicle()
		Unit.OrderMode.ATTACK_TARGET: return is_instance_valid(target) and u.can_target(target)
		Unit.OrderMode.ATTACK_GROUND: return GameData.can_force_fire(u.get_active_weapon())
	return true

static func order_board(u: Unit, arg: Variant) -> void:
	if is_instance_valid(arg) and EntityBase.Logistics.accepts(arg, u):
		var pickup := EntityBase.Logistics.boarding_point(u, arg)
		if pickup == Vector2.INF: return
		u.order_move(pickup)
		u.target_pos = arg.position
		u.target_entity = arg
		u.order_mode = Unit.OrderMode.BOARD

static func process_board(u: Unit, delta: float) -> bool:
	if not is_instance_valid(u.target_entity) or u.target_entity.is_queued_for_deletion() or not EntityBase.Logistics.accepts(u.target_entity, u):
		u.target_entity = null
		u.order_mode = Unit.OrderMode.IDLE
		return false
	if u.position.distance_to(u.target_entity.position) <= u.target_entity.radius + 35.0:
		EntityBase.Logistics.board(u, u.target_entity)
		return false
	return u._approach_entity(u.target_entity.radius + 35.0, delta)

static func can_travel_to(u: Unit, dest: Vector2) -> bool:
	var map: BattleMap = u.world_ref.battle_map
	var cell := map.world_to_cell(dest)
	if not map.in_bounds(cell): return false
	if u.def_data.get("is_air", false): return true
	if u.uses_water_paths():
		var route := map.water_route(u.position, dest, u.amphibious())
		return not route.is_empty() and map.world_to_cell(route[-1]) == cell
	return map.can_walk_between(map.find_nearest_walkable(map.world_to_cell(u.position), 4), cell)

static func can_follow(u: Unit, other: Unit) -> bool:
	if not other.is_alive or not u.world_ref.allied(u.team, other.team): return false
	var cursor := other
	var seen := {}
	while is_instance_valid(cursor):
		if cursor == u or seen.has(cursor): return false
		if cursor.order_mode != Unit.OrderMode.FOLLOW: break
		seen[cursor] = true
		cursor = cursor.leader
	return true

static func order_follow(u: Unit, arg: Variant) -> void:
	if is_instance_valid(arg) and can_follow(u, arg):
		u.order_move(arg.global_position)
		u.leader = arg
		u.order_mode = Unit.OrderMode.FOLLOW

static func process_follow(u: Unit, delta: float) -> bool:
	if not is_instance_valid(u.leader) or not u.leader.is_alive or u.leader.is_queued_for_deletion() or not u.world_ref.allied(u.team, u.leader.team):
		u.leader = null
		u.order_mode = Unit.OrderMode.IDLE
		return false
	u.target_pos = u.leader.position
	if u.position.distance_to(u.target_pos) < 65.0:
		if not u.orders.is_empty():
			u.leader = null
			u.order_mode = Unit.OrderMode.IDLE
		return false
	if u._repath_timer <= 0.0 and (u.path.is_empty() or u._arrived()) and not can_travel_to(u, u.target_pos):
		u.leader = null
		u.order_mode = Unit.OrderMode.IDLE
		return false
	return u._follow_route(u.target_pos, delta, true)
