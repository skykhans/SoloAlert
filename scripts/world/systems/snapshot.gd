extends RefCounted
## Indices refer to the concatenated building and unit lists in this save only.
const VERSION := 8
const COMMON := ["passengers", "iron_curtain_timer", "chrono_slow_timer", "_fire_cd", "_turret_angle"]
const STRUCTURE := COMMON + ["oil_timer", "_smoke_timer", "_build_flash", "_repair_credit"]
const MOBILE := COMMON + ["unsafe_ore", "avoid_until", "air_slot", "fuel", "landed", "returning", "is_air", "air_altitude", "z_index", "pace", "patrol_end", "target_ore_cell", "target_bridge_id", "_harvest_tick", "_unload_tick", "unload_since", "path", "path_idx",
	"_path_goal", "_repath_timer", "_blink_cd", "_scan_timer", "_cloak_idle_time", "cloaked", "_hull_angle", "_burst_delay",
	"parasite_team", "parasite_faction", "parasite_hp", "parasite_rank", "parasite_xp", "_parasite_tick"]
const WORLD := ["rally_ping", "rally_seconds", "spectating", "formation", "last_alert_pos", "alert_ping_timer", "_alert_notify_cd", "_low_power_warned", "_victory_timer", "_fog_timer"]
const EVENTS := ["crates", "next_drop", "tick_left"]
const AI := ["_known_bases", "_crossing", "_crossing_retry", "_dock_retry", "_last_seen", "_memory_time", "_scout_index", "_scout_cd", "_attack_cd", "_think_timer", "_expansion_target"]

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
	var all: Array = []
	for b in world.buildings:
		if is_instance_valid(b) and b.is_alive: all.append(b)
	for u in world.units:
		if is_instance_valid(u) and u.is_alive: all.append(u)
	for i in all.size():
		ids[all[i]] = i
	for e in all:
		var state := fields(e, MOBILE if e.is_unit() else STRUCTURE)
		state.passengers = e.passengers.duplicate(true)
		state.last = ids.get(e.last_attacker, -1)
		if not e.demolition.is_empty():
			state.demolition = e.demolition.duplicate()
			state.demolition.attacker = ids.get(e.demolition.attacker, -1)
		if e.entity_id == "airstrip": state.drop_left = e.drop_left
		if e.is_unit():
			state.path = e.path.duplicate()
			if e.boarding_since >= 0.0: state.boarding_since = e.boarding_since
			if e.order_mode == Unit.OrderMode.SEEK_SERVICE and e.service_since >= 0.0: state.service_since = e.service_since
			if e.controller != null and ids.has(e.controller):
				state.controller = ids[e.controller]
				state.original_team = e.original_team
			if not e.disguise.is_empty(): state.disguise = e.disguise.duplicate()
			if e.sonar_mark > 0.0: state.sonar_mark = e.sonar_mark
			if e.chrono_lock > 0.0: state.chrono_lock = e.chrono_lock
			if e.chrono_primed: state.chrono_primed = true
			if e.grip_left > 0.0 and ids.has(e.gripped_by):
				state.grip_left = e.grip_left
				state.grip_damage = e.grip_damage
				state.gripped_by = ids[e.gripped_by]
			if e._is_wing:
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
		var g_ids := []
		for ent in world.control_groups[key]:
			if ids.has(ent): g_ids.append(ids[ent])
		groups[key] = g_ids
	var projectiles := []
	for shot in world.fx._projectiles:
		var p: Dictionary = shot.duplicate()
		projectiles.append(p)
		p.target = ids.get(p.target, -1)
		p.attacker = ids.get(p.attacker, -1)
	# Keep the on-disk flight records compatible with existing v4 saves.
	for plane in world.fx.planes:
		if not ids.has(plane.carrier): continue
		projectiles.append({"type": "air_return" if plane.returning else "air_strike", "attacker": ids[plane.carrier],
			"team": plane.carrier.team, "target": ids.get(plane.target, -1), "pos": plane.position, "end": plane.destination,
			"damage": plane.damage, "force_fire": plane.force_fire, "plane_hp": plane.hp})
		if plane.patrol_time > 0.0: projectiles.back().patrol_time = plane.patrol_time
	var sel_ids := []
	for ent in world.selected_entities:
		if ids.has(ent): sel_ids.append(ids[ent])
	return {"entities": entries, "groups": groups, "selected": sel_ids,
		"report": world.report.capture(), "world": fields(world, WORLD), "ai": world.commanders.values().map(func(ai): return fields(ai, AI).duplicate(true)), "regen": world.battle_map._ore_regen_timer,
		"grid": world.battle_map.grid.duplicate(), "projectiles": projectiles, "storms": world.fx._storms.duplicate(true), "nukes": world.fx._nukes.duplicate(true), "fallout": world.fx._fallout.duplicate(true),
		"events": fields(world.events, EVENTS).duplicate(true), "rng":world.events.rng.state,
		"streams":[world.combat_rng.state, world.battle_map.ore_rng.state, world.ai_rng.state], "speed": Engine.time_scale}

static func restore(world: Node, data: Dictionary) -> void:
	var all: Array = Array(world.buildings) + Array(world.units)
	all.append(null) # -1 is the empty reference
	for i in data.entities.size():
		var e: Node = all[i]
		var state: Dictionary = data.entities[i]
		apply_fields(e, MOBILE if e.is_unit() else STRUCTURE, state)
		e.last_attacker = all[state.last]
		if state.has("demolition"):
			e.demolition = state.demolition
			e.demolition.attacker = all[state.demolition.attacker]
			e._wake_process()
		if e.iron_curtain_timer > 0.0 or e.chrono_slow_timer > 0.0 or (e.vet_rank >= 2 and e.hp < e.max_hp):
			e._wake_process()
		if e.entity_id == "airstrip": e.drop_left = state.drop_left
		if e.is_unit():
			if state.has("boarding_since"): e.boarding_since = state.boarding_since
			if state.has("service_since"): e.service_since = state.service_since
			if state.has("controller"):
				e.controller = all[state.controller]
				e.controller.controlled_unit = e
				e.original_team = state.original_team
			if state.has("disguise"): e.disguise = state.disguise
			if state.has("sonar_mark"): e.sonar_mark = state.sonar_mark
			if state.has("chrono_lock"): e.chrono_lock = state.chrono_lock
			e.chrono_primed = state.has("chrono_primed")
			if state.has("grip_left"):
				e.grip_left = state.grip_left
				e.grip_damage = state.get("grip_damage", 0.0)
				e.gripped_by = all[state.gripped_by]
			if e.is_parachuting(): e.begin_descent(e.air_altitude)
			if state.has("airfield"): e.airfield = all[state.airfield]
			e.target_entity = all[state.target]
			e.leader = all[state.leader]
			e.orders = state.orders
			for cmd in e.orders:
				if cmd.has("ref"):
					cmd.value = all[cmd.ref]
					cmd.erase("ref")
			e.target_refinery = all[state.refinery]
			if e.entity_id == "ifv": e.refresh_ifv_mount()
	for key in data.groups:
		world.control_groups[key] = data.groups[key].map(func(i): return all[i])
	for i in data.selected:
		world._add_to_selection(all[i])
	for p in data.projectiles:
		p.target = all[p.target]
		p.attacker = all[p.attacker]
		if p.type in ["air_strike", "air_return"]:
			var plane = world.fx.launch_sortie(p.attacker, p.pos, p.target, p.end, p.damage, p.force_fire)
			if p.has("plane_hp"): plane.hp = p.plane_hp
			plane.patrol_time = p.get("patrol_time", 0.0)
			if p.type == "air_return": plane.recall()
		else:
			world.fx._projectiles.append(p)
	world.fx.sync_interceptables()
	world.fx._storms.assign(data.storms)
	world.fx._nukes.assign(data.nukes)
	world.fx._fallout.assign(data.get("fallout", []))
	if data.has("report"): world.report.restore(data.report)
	apply_fields(world, WORLD, data.world)
	apply_fields(world.events, EVENTS, data.events)
	world.events.rng.state = data.rng
	if data.has("streams"):
		world.combat_rng.state = data.streams[0]
		world.battle_map.ore_rng.state = data.streams[1]
		world.ai_rng.state = data.streams[2]
	world.events.queue_redraw()
	for i in data.ai.size():
		apply_fields(world.commanders[i + 1], AI, data.ai[i])
	world.battle_map._ore_regen_timer = data.regen
	world.battle_map.grid = data.grid
	world.battle_map._sync_all_tiles()
	world.battle_map._rebuild_astar()
	Engine.time_scale = data.speed
