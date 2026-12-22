extends RefCounted
## Indices refer to the concatenated building and unit lists in this save only.
const VERSION := 12
const COMMON := ["passengers", "iron_curtain_timer", "chrono_slow_timer", "_fire_cd", "_turret_angle"]
const STRUCTURE := COMMON + ["reinforce_group", "oil_timer", "_smoke_timer", "_build_flash", "_repair_credit"]
const MOBILE := COMMON + ["priority", "maneuver", "offensive_start", "focus_armor", "_prone", "unsafe_ore", "avoid_until", "air_slot", "fuel", "landed", "returning", "is_air", "air_altitude", "z_index", "pace", "patrol_end", "target_ore_cell", "target_bridge_id", "_harvest_tick", "_unload_tick", "unload_since", "path", "path_idx",
	"_path_goal", "_repath_timer", "_blink_cd", "_scan_timer", "_cloak_idle_time", "cloaked", "_hull_angle", "_burst_delay",
	"parasite_team", "parasite_faction", "parasite_hp", "parasite_rank", "parasite_xp", "_parasite_tick"]
const WORLD := ["base_alerts", "rally_ping", "rally_seconds", "spectating", "formation_locked", "fleet_locked", "formation", "last_alert_pos", "alert_ping_timer", "_alert_notify_cd", "_low_power_warned", "_victory_timer", "_fog_timer"]
const EVENTS := ["crates", "next_drop", "tick_left"]
const AI := ["failed_waves", "denied_bridge", "denial_until", "_offensive", "_assault", "_sightings", "_known_bases", "_crossing", "_crossing_retry", "_dock_retry", "_last_seen", "_memory_time", "_scout_index", "_scout_cd", "_attack_cd", "_think_timer", "_expansion_target"]

static func fields(node: Node, keys: Array) -> Dictionary:
	var values := {}
	for key in keys:
		var value: Variant = node.get(key)
		values[key] = value.duplicate(true) if value is Array or value is Dictionary else value
	return values

static func apply_fields(node: Node, keys: Array, values: Dictionary) -> void:
	for key in keys:
		if values.has(key):
			node.set(key, values[key])

# Keep the v8 field names. Optional subsystems restore their spawn defaults when absent.
static func _mobile_state(u: Unit, ids: Dictionary) -> Dictionary:
	var state := {
		"_fire_cd": u._fire_cd, "_turret_angle": u._turret_angle, "_hull_angle": u._hull_angle,
		"path": u.path.duplicate(), "path_idx": u.path_idx, "_path_goal": u._path_goal,
		"_repath_timer": u._repath_timer, "_scan_timer": u._scan_timer,
		"target": ids.get(u.target_entity, -1), "leader": ids.get(u.leader, -1), "refinery": ids.get(u.target_refinery, -1),
		"passengers": [] if u.passengers.is_empty() else u.passengers.duplicate(true),
		"orders": [] if u.orders.is_empty() else u.orders.duplicate(true),
	}
	if u.pace != 0.0: state.pace = u.pace
	if u.patrol_end != Vector2.ZERO: state.patrol_end = u.patrol_end
	if u.is_air or u._is_air_def or u.air_altitude != 0.0:
		state.is_air = u.is_air
		state.air_altitude = u.air_altitude
	if u.z_index != 0 or u._is_air_def: state.z_index = u.z_index
	if u.priority: state.priority = u.priority
	if not u.maneuver.is_empty(): state.maneuver = u.maneuver.duplicate()
	if u.stance != Unit.Stance.HOLD: state.stance = u.stance
	if u.offensive_start >= 0.0: state.offensive_start = u.offensive_start
	if not u.focus_armor.is_empty(): state.focus_armor = u.focus_armor
	if u._prone > 0: state._prone = u._prone
	if u.iron_curtain_timer > 0.0: state.iron_curtain_timer = u.iron_curtain_timer
	if u.chrono_slow_timer > 0.0: state.chrono_slow_timer = u.chrono_slow_timer
	if u._burst_delay > 0.0: state._burst_delay = u._burst_delay
	if u._blink_cd > 0.0: state._blink_cd = u._blink_cd
	if u.target_bridge_id >= 0: state.target_bridge_id = u.target_bridge_id
	if u.can_cloak or u.cloaked:
		state._cloak_idle_time = u._cloak_idle_time
		state.cloaked = u.cloaked
	if u._is_wing:
		state.air_slot = u.air_slot
		state.fuel = u.fuel
		state.landed = u.landed
		state.returning = u.returning
	if u.can_harvest:
		state.unsafe_ore = u.unsafe_ore
		state.avoid_until = u.avoid_until
		state.target_ore_cell = u.target_ore_cell
		state._harvest_tick = u._harvest_tick
		state._unload_tick = u._unload_tick
		state.unload_since = u.unload_since
	if u.parasite_team >= 0:
		state.parasite_team = u.parasite_team
		state.parasite_faction = u.parasite_faction
		state.parasite_hp = u.parasite_hp
		state.parasite_rank = u.parasite_rank
		state.parasite_xp = u.parasite_xp
		state._parasite_tick = u._parasite_tick
	return state

# Insertion order is the same as the building and unit lists on disk.
static func capture(world: BattleWorld, ids: Dictionary) -> Dictionary:
	var entries := []
	for e: EntityBase in ids:
		var state := _mobile_state(e, ids) if e is Unit else fields(e, STRUCTURE)
		state.last = ids.get(e.last_attacker, -1)
		if not e.demolition.is_empty():
			state.demolition = e.demolition.duplicate()
			state.demolition.attacker = ids.get(e.demolition.attacker, -1)
		if e is Building and e.entity_id == "airstrip": state.drop_left = e.drop_left
		if e is Unit:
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
			for cmd in state.orders:
				if typeof(cmd.value) == TYPE_OBJECT or cmd.value == null:
					cmd.ref = ids.get(cmd.value, -1)
					cmd.erase("value")
		entries.append(state)
	var groups := {}
	for key in world.control_groups:
		var g_ids := []
		for ent in world.control_groups[key]:
			if ids.has(ent): g_ids.append(ids[ent])
		groups[key] = g_ids
	var projectiles := []
	for shot in world.fx._projectiles:
		var p: Dictionary = shot.duplicate(true)
		p.erase("ground_pos")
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
		if not plane.interceptor.is_empty(): projectiles.back().interceptor = plane.interceptor.duplicate()
	var sel_ids := []
	for ent in world.selected_entities:
		if ids.has(ent): sel_ids.append(ids[ent])
	return {"entities": entries, "groups": groups, "selected": sel_ids,
		"report": world.report.capture(), "world": fields(world, WORLD), "ai": world.commanders.values().map(func(ai): return fields(ai, AI)), "regen": world.battle_map._ore_regen_timer,
		"grid": world.battle_map.grid.duplicate(), "cleared_plants": world.battle_map.cleared_plants.keys(),
		"broken_props": world.battle_map.broken_props,
		"projectiles": projectiles, "storms": world.fx._storms.duplicate(true), "nukes": world.fx._nukes.duplicate(true), "fallout": world.fx._fallout.duplicate(true),
		"events": fields(world.events, EVENTS), "rng":world.events.rng.state,
		"streams":[world.combat_rng.state, world.battle_map.ore_rng.state, world.ai_rng.state], "speed": Engine.time_scale}

static func restore(world: Node, data: Dictionary) -> void:
	var all: Array = Array(world.buildings) + Array(world.units)
	all.append(null) # -1 is the empty reference
	for i in data.entities.size():
		var e: Node = all[i]
		var state: Dictionary = data.entities[i]
		apply_fields(e, MOBILE if e.is_unit() else STRUCTURE, state)
		if e is Building and e._build_flash > 0: e.reveal_construction(e._build_flash)
		e.last_attacker = all[state.last]
		if state.has("demolition"):
			e.demolition = state.demolition
			e.demolition.attacker = all[state.demolition.attacker]
			e._wake_process()
		if e.iron_curtain_timer > 0.0 or e.chrono_slow_timer > 0.0 or (e.vet_rank >= 2 and e.hp < e.max_hp):
			e._wake_process()
		if e.entity_id == "airstrip": e.drop_left = state.drop_left
		if e.is_unit():
			e.stance = state.get("stance", Unit.Stance.HOLD)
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
	world.unit_layer.mark_groups_dirty()
	for i in data.selected:
		world._add_to_selection(all[i])
	for p in data.projectiles:
		p.target = all[p.target]
		p.attacker = all[p.attacker]
		if p.type in ["air_strike", "air_return"]:
			var plane = world.fx.launch_sortie(p.attacker, p.pos, p.target, p.end, p.damage, p.force_fire)
			if p.has("plane_hp"): plane.hp = p.plane_hp
			if p.has("interceptor"): plane.interceptor = p.interceptor
			plane.patrol_time = p.get("patrol_time", 0.0)
			if p.type == "air_return": plane.recall()
		else:
			world.fx._reserve_damage(p, 1.0)
			world.fx._projectiles.append(p)
	world.fx.sync_interceptables()
	world.fx._storms.assign(data.storms)
	world.fx._nukes.assign(data.nukes)
	world.fx._fallout.assign(data.get("fallout", []))
	if data.has("report"): world.report.restore(data.report, world.team_state[0].stats)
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
	world.battle_map.broken_props = data.get("broken_props", 0)
	for c in data.get("cleared_plants", []): world.battle_map.cleared_plants[c] = true
	world.battle_map._sync_all_tiles()
	world.battle_map._rebuild_astar()
	Engine.time_scale = data.speed
