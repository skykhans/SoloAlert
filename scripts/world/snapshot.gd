extends RefCounted
## Indices refer to the concatenated building and unit lists in this save only.
const COMMON := ["passengers", "iron_curtain_timer", "chrono_slow_timer", "_fire_cd", "_turret_angle"]
const STRUCTURE := ["oil_timer", "drop_left", "_smoke_timer", "_build_flash", "_repair_credit"]
const MOBILE := ["air_slot", "fuel", "landed", "returning", "is_air", "air_altitude", "z_index", "pace", "patrol_end", "target_ore_cell", "target_bridge_id", "_harvest_tick", "_unload_tick", "path", "path_idx",
	"_path_goal", "_repath_timer", "_blink_cd", "_scan_timer", "_cloak_idle_time", "cloaked", "_hull_angle",
	"parasite_team", "parasite_faction", "parasite_hp", "parasite_rank", "parasite_xp", "_parasite_tick"]
const WORLD := ["formation", "last_alert_pos", "alert_ping_timer", "_alert_notify_cd", "_low_power_warned", "_victory_timer", "_fog_timer"]
const EVENTS := ["crates", "next_drop", "tick_left"]
const AI := ["_known_bases", "_crossing", "_crossing_retry", "_dock_retry", "_last_seen", "_memory_time", "_scout_index", "_scout_cd", "_attack_cd", "_think_timer", "_expansion_target"]

# Validate saved indices before replacing the live world. Only -1 represents a missing entity.
static func _reference(index: Variant, total: int, start := 0) -> bool:
	return index is int and (index == -1 or (index >= start and index < total))

static func _finite_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)

static func _valid_order(cmd: Dictionary, buildings: Array, total: int) -> bool:
	if not cmd.get("mode") is int or not _finite_number(cmd.get("speed")) or cmd.speed < 0: return false
	var value = cmd.get("value")
	match cmd.mode:
		Unit.OrderMode.MOVE, Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.ATTACK_GROUND, Unit.OrderMode.PATROL:
			return value is Vector2 and value.is_finite() and not cmd.has("ref")
		Unit.OrderMode.HARVEST: return value is Vector2i and not cmd.has("ref")
		Unit.OrderMode.REPAIR_BRIDGE: return value is int and not cmd.has("ref")
		Unit.OrderMode.FOLLOW, Unit.OrderMode.SERVICE, Unit.OrderMode.RETURN_ORE, Unit.OrderMode.SEEK_SERVICE, Unit.OrderMode.CHARGE, Unit.OrderMode.BOARD, Unit.OrderMode.ATTACK_TARGET:
			if not cmd.has("ref"): return cmd.has("value") and value == null
			var index = cmd.ref
			if not _reference(index, total): return false
			if index == -1: return true
			match cmd.mode:
				Unit.OrderMode.FOLLOW, Unit.OrderMode.SERVICE: return index >= buildings.size()
				Unit.OrderMode.RETURN_ORE: return index < buildings.size() and buildings[index].id == "refinery"
				Unit.OrderMode.SEEK_SERVICE: return index < buildings.size() and buildings[index].id in EntityBase.Logistics.FACILITIES
				Unit.OrderMode.CHARGE: return index < buildings.size() and buildings[index].id == "tesla_coil"
			return true
	return false

static func valid_links(data: Dictionary, snapshot: Dictionary) -> bool:
	if not snapshot.has_all(["entities", "groups", "selected", "ai", "grid", "projectiles", "world", "events", "rng", "storms", "nukes", "regen", "speed"]): return false
	if not snapshot.projectiles is Array or not snapshot.world is Dictionary or not snapshot.events is Dictionary: return false
	if not snapshot.storms is Array or not snapshot.nukes is Array or not snapshot.rng is int: return false
	if not _finite_number(snapshot.speed) or snapshot.speed <= 0 or not _finite_number(snapshot.regen): return false
	if not data.units is Array or not data.buildings is Array: return false
	var count: int = data.buildings.size()
	var total: int = count + data.units.size()
	if not snapshot.entities is Array or snapshot.entities.size() != total: return false
	if not snapshot.grid is PackedInt32Array or snapshot.grid.size() != BattleMap.W * BattleMap.H: return false
	if not snapshot.ai is Array or snapshot.ai.size() != data.team_state.size() - 1: return false
	for i in snapshot.ai.size():
		var ai = snapshot.ai[i]
		if not ai is Dictionary or not _finite_number(ai.get("_crossing_retry", 0.0)): return false
		var route = ai.get("_crossing", {})
		if not route is Dictionary: return false
		if route.is_empty(): continue
		if not route.has_all(["enemy", "pickup", "landing", "goal", "deadline", "outbound"]): return false
		if not route.outbound is bool or not route.get("blocked", false) is bool or not route.get("returning", false) is bool: return false
		if not _finite_number(route.deadline): return false
		if not route.enemy is int or route.enemy < 0 or route.enemy >= data.team_state.size() or route.enemy == i + 1: return false
		for key in ["pickup", "landing", "goal"]:
			if not route[key] is Vector2 or not Rect2(Vector2.ZERO, Vector2(BattleMap.W, BattleMap.H) * BattleMap.TS).has_point(route[key]): return false
	var slots := {}
	for i in total:
		var state = snapshot.entities[i]
		if not state is Dictionary or not state.get("passengers") is Array or not _reference(state.get("last"), total): return false
		if i < count:
			if data.buildings[i].id == "airstrip" and (not _finite_number(state.get("drop_left")) or state.drop_left < 0 or state.drop_left > GameData.SUPPORT_COOLDOWN): return false
			continue
		var unit: Dictionary = data.units[i - count]
		var mode = unit.get("order_mode", Unit.OrderMode.IDLE)
		if not _finite_number(mode) or mode < Unit.OrderMode.IDLE or mode > Unit.OrderMode.SEEK_SERVICE or mode != int(mode): return false
		if not state.get("path") is PackedVector2Array or not state.get("path_idx") is int: return false
		if state.path_idx < 0 or (not state.path.is_empty() and state.path_idx > state.path.size()): return false
		for point: Vector2 in state.path:
			if not point.is_finite(): return false
		if not _reference(state.get("target"), total) or not _reference(state.get("leader"), total, count) or state.leader == i: return false
		if state.target != -1:
			if mode == Unit.OrderMode.SERVICE and state.target < count: return false
			if mode in [Unit.OrderMode.CHARGE, Unit.OrderMode.SEEK_SERVICE, Unit.OrderMode.CAPTURE_OR_REPAIR] and state.target >= count: return false
		if not _reference(state.get("refinery"), count) or (state.refinery != -1 and data.buildings[state.refinery].id != "refinery"): return false
		if state.has("airfield"):
			if unit.id != "wing" or not _reference(state.airfield, count): return false
			if state.airfield != -1:
				if data.buildings[state.airfield].id != "airfield" or not state.get("air_slot") is int: return false
				if state.air_slot < 0 or state.air_slot >= GameData.AIR_SLOTS: return false
				var slot := Vector2i(state.airfield, state.air_slot)
				if slots.has(slot): return false
				slots[slot] = true
		if not state.get("orders") is Array: return false
		for cmd in state.orders:
			if not cmd is Dictionary or not _valid_order(cmd, data.buildings, total): return false
	if not snapshot.groups is Dictionary or not snapshot.selected is Array: return false
	for key in snapshot.groups:
		if not key is int or key < 0 or key > 9: return false
	for members in snapshot.groups.values() + [snapshot.selected]:
		if not members is Array: return false
		for index in members:
			if not index is int or index < 0 or index >= total: return false
	for shot in snapshot.projectiles:
		if not shot is Dictionary or not _reference(shot.get("target"), total) or not _reference(shot.get("attacker"), total): return false
	return true

# Upgrade in memory, keeping entity indices stable for orders, groups and projectiles.
static func migrate(data: Dictionary, snapshot: Dictionary) -> void:
	for i in data.buildings.size():
		var building: Dictionary = data.buildings[i]
		if not snapshot.is_empty():
			building.faction = snapshot.entities[i].get("orig_faction", building.faction)
		if building.id == "institute" and int(building.team) == GameData.Team.NEUTRAL:
			building.id = "outpost"
	for state in data.team_state.values():
		for field in ["tech", "research", "research_time"]:
			state.erase(field)

static func fields(node: Node, keys: Array) -> Dictionary:
	var values := {}
	for key in keys:
		values[key] = node.get(key)
	return values

static func apply_fields(node: Node, keys: Array, values: Dictionary) -> void:
	for key in keys:
		if values.has(key):
			node.set(key, values[key])

static func capture(world: Node) -> Dictionary:
	var entries := []
	var ids := {}
	var all: Array = Array(world.buildings) + Array(world.units)
	for i in all.size():
		ids[all[i]] = i
	for e in all:
		var state := fields(e, COMMON + (MOBILE if e.is_unit() else STRUCTURE))
		state.last = ids.get(e.last_attacker, -1)
		if e.is_unit():
			if e.entity_id == "wing":
				state.airfield = ids.get(e.airfield, -1) if is_instance_valid(e.airfield) and e.airfield.team == e.team else -1
				if state.airfield == -1: state.air_slot = -1
			state.target = ids.get(e.target_entity, -1)
			state.leader = ids.get(e.leader, -1)
			state.orders = e.orders.duplicate(true)
			for cmd in state.orders:
				if typeof(cmd.value) == TYPE_OBJECT or cmd.value == null:
					cmd.ref = ids.get(cmd.value, -1)
					cmd.erase("value")
			state.refinery = ids.get(e.target_refinery, -1)
		entries.append(state)
	var groups := {}
	for key in world.control_groups:
		groups[key] = world.control_groups[key].map(func(e): return ids[e])
	var projectiles: Array = world.fx._projectiles.duplicate(true)
	for p in projectiles:
		p.target = ids.get(p.target, -1)
		p.attacker = ids.get(p.attacker, -1)
	return {"entities": entries, "groups": groups, "selected": world.selected_entities.map(func(e): return ids[e]),
		"world": fields(world, WORLD), "ai": world.commanders.values().map(func(ai): return fields(ai, AI)), "regen": world.battle_map._ore_regen_timer,
		"grid": world.battle_map.grid, "projectiles": projectiles, "storms": world.fx._storms, "nukes": world.fx._nukes,
		"events": fields(world.events, EVENTS), "rng":world.events.rng.state, "speed": Engine.time_scale}

static func restore(world: Node, data: Dictionary) -> void:
	var all: Array = Array(world.buildings) + Array(world.units)
	all.append(null) # -1 is the empty reference
	for i in data.entities.size():
		var e: Node = all[i]
		var state: Dictionary = data.entities[i]
		apply_fields(e, COMMON + (MOBILE if e.is_unit() else STRUCTURE), state)
		e.last_attacker = all[state.last]
		if e.is_unit():
			if state.has("airfield"): e.airfield = all[state.airfield]
			e.target_entity = all[state.target]
			e.leader = all[state.leader]
			e.orders = state.orders
			for cmd in e.orders:
				if cmd.has("ref"):
					cmd.value = all[cmd.ref]
					cmd.erase("ref")
			e.target_refinery = all[state.refinery]
	for key in data.groups:
		world.control_groups[key] = data.groups[key].map(func(i): return all[i])
	for i in data.selected:
		world._add_to_selection(all[i])
	for p in data.projectiles:
		p.target = all[p.target]
		p.attacker = all[p.attacker]
	world.fx._projectiles.assign(data.projectiles)
	world.fx._storms.assign(data.storms)
	world.fx._nukes.assign(data.nukes)
	apply_fields(world, WORLD, data.world)
	apply_fields(world.events, EVENTS, data.events)
	world.events.rng.state = data.rng
	world.events.queue_redraw()
	for i in data.ai.size():
		apply_fields(world.commanders[i + 1], AI, data.ai[i])
	world.battle_map._ore_regen_timer = data.regen
	world.battle_map.grid = data.grid
	world.battle_map._sync_all_tiles()
	world.battle_map._rebuild_astar()
	Engine.time_scale = data.speed
