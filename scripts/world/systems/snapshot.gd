extends RefCounted
## Indices refer to the concatenated building and unit lists in this save only.
const VERSION := 7
const OLD_LABS := {"chrono_legion":"allied", "psion":"soviet", "sky_trooper":"allied", "tesla_trooper":"soviet"}
const COMMON := ["passengers", "iron_curtain_timer", "chrono_slow_timer", "_fire_cd", "_turret_angle"]
const STRUCTURE := ["oil_timer", "_smoke_timer", "_build_flash", "_repair_credit"]
const MOBILE := ["unsafe_ore", "avoid_until", "air_slot", "fuel", "landed", "returning", "is_air", "air_altitude", "z_index", "pace", "patrol_end", "target_ore_cell", "target_bridge_id", "_harvest_tick", "_unload_tick", "unload_since", "path", "path_idx",
	"_path_goal", "_repath_timer", "_blink_cd", "_scan_timer", "_cloak_idle_time", "cloaked", "_hull_angle", "_burst_delay",
	"parasite_team", "parasite_faction", "parasite_hp", "parasite_rank", "parasite_xp", "_parasite_tick"]
const WORLD := ["rally_ping", "rally_seconds", "spectating", "formation", "last_alert_pos", "alert_ping_timer", "_alert_notify_cd", "_low_power_warned", "_victory_timer", "_fog_timer"]
const EVENTS := ["crates", "next_drop", "tick_left"]
const AI := ["_known_bases", "_crossing", "_crossing_retry", "_dock_retry", "_last_seen", "_memory_time", "_scout_index", "_scout_cd", "_attack_cd", "_think_timer", "_expansion_target"]

# Validate saved indices before replacing the live world. Only -1 represents a missing entity.
static func _reference(index: Variant, total: int, start := 0) -> bool:
	return index is int and (index == -1 or (index >= start and index < total))

static func _finite_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)

static func _valid_disguise(id: String, mask: Variant, teams: int) -> bool:
	if not mask is Dictionary or id != "spy": return false
	var model: Dictionary = GameData.UNITS.get(mask.get("id"), {})
	if model.get("tab") != "infantry" or model.get("is_air", false) or model.id in ["spy", "guard_dog"]: return false
	if not GameData.COUNTRIES.has(mask.get("faction")) or model.faction not in ["both", mask.faction]: return false
	return mask.get("team") is int and mask.team >= 0 and mask.team < teams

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
	if not snapshot.get("fallout", []) is Array: return false
	for zone in snapshot.get("fallout", []):
		if not zone is Dictionary or not zone.get("center") is Vector2 or not _finite_number(zone.get("left")): return false
		if zone.left <= 0 or zone.left > ProjectileFX.FALLOUT_SECONDS or not data.team_state.has(str(zone.get("team"))): return false
	if not _finite_number(snapshot.speed) or snapshot.speed <= 0 or not _finite_number(snapshot.regen): return false
	if not data.units is Array or not data.buildings is Array: return false
	var count: int = data.buildings.size()
	var total: int = count + data.units.size()
	if not snapshot.entities is Array or snapshot.entities.size() != total: return false
	var side := int(data.get("config", {}).get("map_size", BattleMap.W))
	if not snapshot.grid is PackedInt32Array or snapshot.grid.size() != side * side: return false
	var max_tile: int = GameData.TileType.size() - 1
	for tile_val in snapshot.grid:
		if tile_val < 0 or tile_val > max_tile: return false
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
			if not route[key] is Vector2 or not Rect2(Vector2.ZERO, Vector2.ONE * side * BattleMap.TS).has_point(route[key]): return false
	var slots := {}
	var controllers := {}
	for i in total:
		var state = snapshot.entities[i]
		if not state is Dictionary or not state.get("passengers") is Array or not _reference(state.get("last"), total): return false
		if state.has("demolition"):
			var charge = state.demolition
			if not charge is Dictionary or not _reference(charge.get("attacker"), total, count): return false
			if not charge.get("team") is int or charge.team < 0 or charge.team >= data.team_state.size(): return false
			if not _finite_number(charge.get("damage")) or charge.damage <= 0.0: return false
			if not _finite_number(charge.get("left")) or charge.left <= 0.0 or charge.left > GameData.UNITS.demolition.weapon.fuse: return false
		if state.has("controller") != state.has("original_team"): return false
		if state.has("controller"):
			var index = state.controller
			if i < count or not _reference(index, total, count) or index == -1 or index == i or controllers.has(index): return false
			if not state.original_team is int or state.original_team < 0 or state.original_team >= data.team_state.size(): return false
			var owner: Dictionary = data.units[index - count]
			var subject: Dictionary = data.units[i - count]
			if owner.team != subject.team or owner.team == state.original_team or not GameData.can_control(GameData.UNITS.get(subject.id, {})): return false
			if owner.id == "ifv":
				var host = snapshot.entities[index]
				if not host is Dictionary or not host.get("passengers") is Array or host.passengers.size() != 1: return false
				if not host.passengers[0] is Dictionary or host.passengers[0].get("id") != "psion": return false
			elif owner.id != "psion": return false
			controllers[index] = true
		for passenger in state.passengers:
			if not passenger is Dictionary or not passenger.get("id") is String: return false
			if passenger.has("chrono_primed") and (passenger.chrono_primed != true or not _finite_number(passenger.get("chrono_slow_timer"))): return false
			if passenger.has("disguise") and not _valid_disguise(passenger.id, passenger.disguise, data.team_state.size()): return false
		if i < count:
			if data.buildings[i].id == "airstrip" and (not _finite_number(state.get("drop_left")) or state.drop_left < 0 or state.drop_left > GameData.SUPPORT_COOLDOWN): return false
			continue
		var unit: Dictionary = data.units[i - count]
		if state.has("chrono_primed") and (state.chrono_primed != true or not _finite_number(state.get("chrono_slow_timer")) or state.chrono_slow_timer <= 0.0): return false
		if state.has("disguise") and not _valid_disguise(unit.id, state.disguise, data.team_state.size()): return false
		if state.has("chrono_lock") and (not _finite_number(state.chrono_lock) or state.chrono_lock < 0 or state.chrono_lock > GameData.UNITS.chrono_legion.weapon.cooldown): return false
		for field in ["sonar_mark", "grip_left", "grip_damage"]:
			if state.has(field) and (GameData.UNITS.get(unit.id, {}).get("producer") != "dock" or not _finite_number(state[field]) or state[field] < 0): return false
		if state.has("grip_left") != state.has("gripped_by"): return false
		if state.has("gripped_by"):
			var squid = state.gripped_by
			if not _reference(squid, total, count) or squid == -1 or squid == i or data.units[squid - count].id != "squid": return false
		if state.get("is_air", false) and unit.id in GameData.RIFLEMEN:
			if not _finite_number(state.get("air_altitude")) or state.air_altitude <= 0 or state.air_altitude > Unit.DROP_HEIGHT: return false
		var mode = unit.get("order_mode", Unit.OrderMode.IDLE)
		if state.has("service_since") and (mode != Unit.OrderMode.SEEK_SERVICE or not _finite_number(state.service_since) or state.service_since < 0): return false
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
		if state.has("unload_since") and (not _finite_number(state.unload_since) or state.unload_since < -1.0): return false
		if state.has("airfield"):
			if unit.id not in GameData.FIGHTERS or not _reference(state.airfield, count): return false
			if not _finite_number(state.get("fuel")) or state.fuel < 0 or state.fuel > Unit.MAX_FUEL: return false
			if not state.get("landed") is bool or not state.get("is_air") is bool or not state.get("returning") is bool: return false
			if state.landed == state.is_air or (state.landed and state.returning): return false
			if state.airfield != -1:
				var airfield: Dictionary = data.buildings[state.airfield]
				if airfield.id != GameData.UNITS[unit.id].producer or airfield.team != unit.team or not state.get("air_slot") is int: return false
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
	var carriers := {}
	for shot in snapshot.projectiles:
		if not shot is Dictionary or not _reference(shot.get("target"), total) or not _reference(shot.get("attacker"), total): return false
		if shot.get("type") in ["air_strike", "air_return"]:
			if shot.attacker < count: return false
			var carrier: Dictionary = data.units[shot.attacker - count]
			if carrier.id not in ["carrier", "cutter"] or carrier.team != shot.get("team"): return false
			if carrier.id == "cutter" and (carrier.faction != "allied" or shot.get("force_fire")): return false
			if carriers.get(shot.attacker, 0) >= GameData.UNITS[carrier.id].get("squad_size", 1): return false
			if shot.type == "air_return" and shot.target != shot.attacker: return false
			if shot.has("patrol_time"):
				if carrier.id != "cutter" or shot.type != "air_strike" or shot.target != shot.attacker: return false
				if not _finite_number(shot.patrol_time) or shot.patrol_time <= 0: return false
			var hp = shot.get("plane_hp", GameData.UNITS.carrier.plane_hp)
			if not _finite_number(hp) or hp <= 0 or hp > GameData.UNITS.carrier.plane_hp: return false
			if not shot.get("pos") is Vector2 or not shot.pos.is_finite() or not shot.get("end") is Vector2 or not shot.end.is_finite(): return false
			if not _finite_number(shot.get("damage")) or shot.damage <= 0 or not shot.get("force_fire") is bool: return false
			carriers[shot.attacker] = carriers.get(shot.attacker, 0) + 1
	return true

# Upgrade in memory, keeping entity indices stable for orders, groups and projectiles.
static func migrate(data: Dictionary, snapshot: Dictionary) -> int:
	if data.version < 7:
		# Keep deployed spies. Production rechecks the new barracks origin and refunds unavailable orders.
		for unit in data.units:
			if unit is Dictionary and unit.get("id") == "spy": unit.faction = "allied"
		for entity in snapshot.get("entities", []):
			for rider in entity.passengers:
				if rider.id == "spy": rider.faction = "allied"
	for i in data.buildings.size():
		var building: Dictionary = data.buildings[i]
		if not snapshot.is_empty():
			building.faction = snapshot.entities[i].get("orig_faction", building.faction)
		if building.id == "institute" and int(building.team) == GameData.Team.NEUTRAL:
			building.id = "outpost"
	var returned := 0
	for key in data.team_state:
		var state: Dictionary = data.team_state[key]
		if data.version < 7 and state.get("queues") is Dictionary and state.queues.get("infantry") is Array:
			for entry in state.queues.infantry:
				if entry is Dictionary and entry.get("id") == "spy": entry.faction = "allied"
		for field in ["tech", "research", "research_time"]:
			state.erase(field)
		if not state.has("training_sites"): state.training_sites = []
		for timer in ["blackout", "radar_jam"]:
			if not state.has(timer): state[timer] = 0.0
		if data.version < 4:
			state.power_timers = {}
			var active := {}
			for b in data.buildings:
				if int(b.team) != int(key) or b.id not in GameData.POWER_COOLDOWNS: continue
				var slot := "superweapon" if GameData.BUILDINGS[b.id].has("superweapon") else "support"
				if slot not in active or GameData.BUILDINGS[b.id].faction == state.faction: active[slot] = b.id
			for slot in ["superweapon", "support"]:
				if slot in active:
					var id: String = active[slot]
					state.power_timers[id] = 0.0 if state.get(slot + "_ready", false) else state.get(slot + "_timer", GameData.POWER_COOLDOWNS[id])
				state.erase(slot + "_ready")
				state.erase(slot + "_timer")
		if data.version < 5 and not state.has("ready_defense"):
			if not state.get("ready_building") is String or not state.get("queues") is Dictionary: return -1
			state.ready_defense = ""
			if GameData.production_track(state.ready_building) == "defense":
				state.ready_defense = state.ready_building
				state.ready_building = ""
				if state.has("ready_faction"):
					state.defense_faction = state.ready_faction
					state.erase("ready_faction")
			for track in ["defense", "air", "naval"]: state.queues[track] = []
			for old in ["building", "vehicle"]:
				if not state.queues.get(old) is Array: return -1
				var entries: Array = state.queues[old]
				state.queues[old] = []
				for entry in entries:
					if not entry is Dictionary or not entry.get("id") is String: return -1
					var track := GameData.production_track(entry.id)
					state.queues[track if track in ["defense", "air", "naval"] else old].append(entry)
		if data.version >= 3:
			if data.version < 6 and not _migrate_plans(state): return -1
			continue
		state.stolen_plans = []
		# Keep existing two-tile stations in place. The new airfield needs a larger footprint.
		var refund := 0
		if state.ready_building == "radar" and state.get("ready_faction", state.faction) == "allied":
			refund = GameData.BUILDINGS.radar.cost
			state.ready_building = ""
			state.erase("ready_faction")
		var queue: Array = state.queues.building
		if not queue.is_empty() and queue[0].id == "radar" and queue[0].get("faction", state.faction) == "allied":
			if queue[0].paid >= 0 and queue[0].paid <= GameData.BUILDINGS.radar.cost:
				refund += int(queue.pop_front().paid)
		state.credits += refund
		if int(key) == GameData.Team.PLAYER: returned = refund
	return returned

static func _migrate_plans(state: Dictionary) -> bool:
	if not state.get("stolen_plans") is Array or state.get("faction") not in GameData.LAB_BLUEPRINTS: return false
	if not state.get("queues") is Dictionary or not state.queues.get("infantry") is Array: return false
	var replacements := {}
	var plans := []
	for id in state.stolen_plans:
		if id not in OLD_LABS or id in replacements: return false
		if state.faction == "allied" and id in ["sky_trooper", "tesla_trooper"]: return false
		var next: String = GameData.LAB_BLUEPRINTS[state.faction][OLD_LABS[id]]
		replacements[id] = next
		if next not in plans: plans.append(next)
	state.stolen_plans = plans
	for entry in state.queues.infantry:
		if not entry is Dictionary or not entry.get("id") is String: return false
		if entry.id not in replacements: continue
		var old: Dictionary = GameData.UNITS[entry.id]
		var unit: Dictionary = GameData.UNITS[replacements[entry.id]]
		if entry.get("cost") != old.cost or entry.get("duration") != old.build_time: return false
		if not _finite_number(entry.get("paid")) or entry.paid < 0 or entry.paid > old.cost: return false
		# Early Soviet saves could use the more expensive Allied plans.
		if old.cost != unit.cost:
			if not _finite_number(state.get("credits")): return false
			var paid := floori(float(entry.paid) * unit.cost / old.cost)
			state.credits += entry.paid - paid
			entry.paid = paid
		entry.id = unit.id
		entry.faction = state.faction
		entry.cost = unit.cost
		entry.duration = unit.build_time
	return true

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
		var state := fields(e, COMMON + (MOBILE if e.is_unit() else STRUCTURE))
		state.last = ids.get(e.last_attacker, -1)
		if not e.demolition.is_empty():
			state.demolition = e.demolition.duplicate()
			state.demolition.attacker = ids.get(e.demolition.attacker, -1)
		if e.entity_id == "airstrip": state.drop_left = e.drop_left
		if e.is_unit():
			if e.order_mode == Unit.OrderMode.SEEK_SERVICE and e.service_since >= 0.0: state.service_since = e.service_since
			if e.controller != null and ids.has(e.controller):
				state.controller = ids[e.controller]
				state.original_team = e.original_team
			if not e.disguise.is_empty(): state.disguise = e.disguise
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
		"world": fields(world, WORLD), "ai": world.commanders.values().map(func(ai): return fields(ai, AI)), "regen": world.battle_map._ore_regen_timer,
		"grid": world.battle_map.grid, "projectiles": projectiles, "storms": world.fx._storms, "nukes": world.fx._nukes, "fallout": world.fx._fallout,
		"events": fields(world.events, EVENTS), "rng":world.events.rng.state, "speed": Engine.time_scale}

static func restore(world: Node, data: Dictionary) -> void:
	var all: Array = Array(world.buildings) + Array(world.units)
	all.append(null) # -1 is the empty reference
	for i in data.entities.size():
		var e: Node = all[i]
		var state: Dictionary = data.entities[i]
		apply_fields(e, COMMON + (MOBILE if e.is_unit() else STRUCTURE), state)
		e.last_attacker = all[state.last]
		if state.has("demolition"):
			e.demolition = state.demolition
			e.demolition.attacker = all[state.demolition.attacker]
			e._wake_process()
		if e.iron_curtain_timer > 0.0 or e.chrono_slow_timer > 0.0 or (e.vet_rank >= 2 and e.hp < e.max_hp):
			e._wake_process()
		if e.entity_id == "airstrip": e.drop_left = state.drop_left
		if e.is_unit():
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
