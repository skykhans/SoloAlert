extends RefCounted
## Indices refer to the concatenated building and unit lists in this save only.
const COMMON := ["passengers", "iron_curtain_timer", "chrono_slow_timer", "_fire_cd", "_turret_angle"]
const STRUCTURE := ["oil_timer", "_smoke_timer", "_build_flash", "_repair_credit"]
const MOBILE := ["fuel", "landed", "returning", "is_air", "air_altitude", "z_index", "pace", "patrol_end", "target_ore_cell", "target_bridge_id", "_harvest_tick", "_unload_tick", "path", "path_idx",
	"_path_goal", "_repath_timer", "_blink_cd", "_scan_timer", "_cloak_idle_time", "cloaked", "_hull_angle",
	"parasite_team", "parasite_faction", "parasite_hp", "parasite_rank", "parasite_xp", "_parasite_tick"]
const WORLD := ["formation", "last_alert_pos", "alert_ping_timer", "_alert_notify_cd", "_low_power_warned", "_victory_timer", "_fog_timer"]
const EVENTS := ["crates", "next_drop", "tick_left"]
const AI := ["_last_seen", "_memory_time", "_scout_index", "_scout_cd", "_attack_cd", "_think_timer", "_expansion_target"]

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
			state.target = ids.get(e.target_entity, -1)
			state.leader = ids.get(e.leader, -1)
			state.orders = e.orders.duplicate(true)
			for cmd in state.orders:
				if typeof(cmd.value) == TYPE_OBJECT:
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
