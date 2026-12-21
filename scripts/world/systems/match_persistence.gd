class_name MatchPersistence
extends RefCounted
## JSON save/load serialization, integrity validation, and state restoration for BattleWorld.

const Snapshot := preload("res://scripts/world/systems/snapshot.gd")

const Validation := preload("res://scripts/world/systems/snapshot_validation.gd")
const Migration := preload("res://scripts/world/systems/save_migration.gd")

static func capture(world: BattleWorld) -> Dictionary:
	var all: Array = []
	var b_list: Array = []
	for b in world.buildings:
		if not is_instance_valid(b) or not b.is_alive:
			continue
		all.append(b)
		b_list.append({
			"id": b.entity_id,
			"team": b.team,
			"faction": b.faction,
			"gx": b.grid_origin.x,
			"gy": b.grid_origin.y,
			"hp": b.hp,
			"max_hp": b.max_hp,
			"vet_rank": b.vet_rank,
			"xp": b.xp,
			"is_primary": b.is_primary,
			"is_repairing": b.is_repairing,
			"rx": b.rally_point.x,
			"ry": b.rally_point.y,
		})

	var u_list: Array = []
	for u in world.units:
		if not is_instance_valid(u) or not u.is_alive:
			continue
		all.append(u)
		u_list.append({
			"id": u.entity_id,
			"team": u.team,
			"faction": u.faction,
			"x": u.position.x,
			"y": u.position.y,
			"hp": u.hp,
			"max_hp": u.max_hp,
			"vet_rank": u.vet_rank,
			"xp": u.xp,
			"cargo": u.cargo,
			"deployed": u.deployed,
			"order_mode": u.order_mode,
			"tx": u.target_pos.x,
			"ty": u.target_pos.y,
		})

	var ore_list: Array = []
	for c: Vector2i in world.battle_map.ore_amounts:
		ore_list.append([c.x, c.y, world.battle_map.get_tile(c), int(world.battle_map.ore_amounts[c])])

	var br_list: Array = []
	for br in world.battle_map.bridges:
		br_list.append({"id": int(br["id"]), "hp": float(br["hp"]), "intact": bool(br["intact"])})

	return {
		"version": Snapshot.VERSION,
		"config": world.match_config.duplicate(true),
		"snapshot": Snapshot.capture_entities(world, all),
		"map_id": world.battle_map.map_id,
		"seed": world.match_config.seed,
		"elapsed": world.elapsed_time,
		"fog_enabled": world.fog_of_war.fog_enabled,
		"fog": world.fog_of_war.state.duplicate(),
		"cam_x": world.camera.position.x,
		"cam_y": world.camera.position.y,
		"ai_diff": world.ai_commander.difficulty,
		"team_state": world.team_state.duplicate(true),
		"ore": ore_list,
		"bridges": br_list,
		"buildings": b_list,
		"units": u_list,
	}

# Only captured values cross the thread boundary.
static func write_file(data: Dictionary, path: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK: return false
	data.preview = _preview(data)
	data.fog_b64 = Marshalls.raw_to_base64(data.fog)
	data.erase("fog")
	data.snapshot = Marshalls.variant_to_base64(data.snapshot)
	var f := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "", false, true))
	f.flush()
	var ok := f.get_error() == OK
	f.close()
	if ok and path == BattleWorld.AUTO_PATH: ok = _rotate_history()
	if not ok or DirAccess.rename_absolute(path + ".tmp", path) != OK:
		DirAccess.remove_absolute(path + ".tmp")
		return false
	return true

static func _rotate_history() -> bool:
	var slots := BattleWorld.AUTO_HISTORY
	if not FileAccess.file_exists(slots[0]): return true
	# Keep the latest save readable until the replacement is ready.
	var staging: String = slots[1] + ".tmp"
	var ok := DirAccess.copy_absolute(slots[0], staging) == OK
	if ok and FileAccess.file_exists(slots[1]): ok = DirAccess.rename_absolute(slots[1], slots[2]) == OK
	if ok: ok = DirAccess.rename_absolute(staging, slots[1]) == OK
	if not ok and FileAccess.file_exists(staging): DirAccess.remove_absolute(staging)
	return ok

const PREVIEW_SIZE := 48

static func _preview(data: Dictionary) -> String:
	var side: int = data.config.get("map_size", BattleMap.W)
	var colors := MinimapView.terrain_colors(data.map_id)
	var grid: PackedInt32Array = data.snapshot.grid
	var fog: PackedByteArray = data.fog
	var pixels := PackedByteArray()
	pixels.resize(PREVIEW_SIZE * PREVIEW_SIZE * 4)
	for y in PREVIEW_SIZE:
		for x in PREVIEW_SIZE:
			var i := (y * side / PREVIEW_SIZE) * side + x * side / PREVIEW_SIZE
			var color := colors[grid[i]]
			if data.fog_enabled and fog[i] == FogOfWar.Vis.UNEXPLORED: color = MinimapView._UNEXPLORED_COLOR
			elif data.fog_enabled and fog[i] == FogOfWar.Vis.SHROUD: color = color.darkened(0.48)
			pixels.encode_u32((y * PREVIEW_SIZE + x) * 4, color.to_abgr32())
	return Marshalls.raw_to_base64(pixels)

static func valid_origin(record: Dictionary, item: Dictionary, state: Dictionary) -> bool:
	if item.is_empty() or state.is_empty(): return false
	var country: String = state.get("country", GameData.COUNTRIES[state.faction][0])
	var faction := GameData.producer_faction(item, country, record.get("faction", ""))
	var origin: String = record.get("faction", state.faction if faction == "both" else faction)
	if not GameData.COUNTRIES.has(origin) or faction not in ["both", origin]: return false
	return GameData.country_allows(item, country)

static func valid_wall_line(line: Variant, side: int) -> bool:
	if not line is Array or line.is_empty() or line.size() > side: return false
	var previous := Vector2i.ZERO
	var step := Vector2i.ZERO
	for i in line.size():
		var point = line[i]
		if not point is Array or point.size() != 2: return false
		for n in point:
			if not (n is int or n is float) or n != floor(n): return false
		if point[0] < 0 or point[0] >= side or point[1] < 0 or point[1] >= side: return false
		var cell := Vector2i(point[0], point[1])
		if i == 1:
			step = cell - previous
			if step.length_squared() != 1: return false
		elif i > 1 and cell - previous != step: return false
		previous = cell
	return true

static func known_roster(data: Dictionary, snapshot: Dictionary) -> bool:
	var cfg = data.get("config", {})
	if not cfg is Dictionary: return false
	var seats = cfg.get("seats", [])
	if not seats is Array: return false
	var used_spawns := {}
	var colors := {}
	var troops = cfg.get("troops", 3)
	if not Validation._finite_number(troops) or troops != int(troops) or int(troops) not in [0, 3, 6]: return false
	if not cfg.get("rules", {}) is Dictionary: return false
	for enabled in cfg.get("rules", {}).values():
		if not enabled is bool: return false
	for key in data.team_state:
		var state = data.team_state[key]
		if not state is Dictionary: return false
		if not GameData.COUNTRIES.has(state.get("faction", "")): return false
		var style = state.get("style", 0)
		if not Validation._finite_number(style) or style != int(style) or int(style) not in SkirmishAI.Style.values(): return false
		for timer in ["blackout", "radar_jam"]:
			if not Validation._finite_number(state.get(timer, -1)) or state[timer] < 0 or state[timer] > GameData.SABOTAGE_DURATION: return false
		if not state.get("power_timers") is Dictionary: return false
		for id in state.power_timers:
			var left = state.power_timers[id]
			if id not in GameData.POWER_COOLDOWNS or not Validation._finite_number(left) or left < 0 or left > GameData.POWER_COOLDOWNS[id]: return false
		var cooldown = state.get("national_drop", GameData.SUPPORT_COOLDOWN)
		if not (cooldown is float or cooldown is int) or not is_finite(cooldown) or cooldown < 0 or cooldown > GameData.SUPPORT_COOLDOWN: return false
		if not state.get("stolen_plans") is Array: return false
		if not state.get("training_sites") is Array: return false
		for producer in state.training_sites:
			if producer not in GameData.TRAINING_SITES or state.training_sites.count(producer) != 1: return false
		for id in state.stolen_plans:
			if id not in GameData.LAB_BLUEPRINTS[state.faction].values(): return false
			if state.stolen_plans.count(id) != 1: return false
		if state.has("country") and state.country not in GameData.COUNTRIES[state.faction]: return false
		if not seats.is_empty():
			var idx := int(key)
			if idx < 0 or idx >= seats.size() or not seats[idx] is Dictionary: return false
			var seat: Dictionary = seats[idx]
			if seat.get("faction", "") != state.faction or (state.has("country") and seat.get("country", state.country) != state.country): return false
			if seat.get("difficulty", "normal") not in SkirmishAI.DIFFICULTIES: return false
			if seat.get("style", 0) != style: return false
			var color = seat.get("color", idx)
			if not Validation._finite_number(color) or color != int(color) or color < 0 or color >= 8 or colors.has(int(color)): return false
			colors[int(color)] = true
			var spawn = seat.get("spawn")
			if not Validation._finite_number(spawn) or spawn < 0 or spawn >= GameData.Team.NEUTRAL or spawn != int(spawn): return false
			if used_spawns.has(int(spawn)): return false
			used_spawns[int(spawn)] = true
		if not state.get("queues") is Dictionary or not state.queues.has_all(GameData.TRACKS): return false
		var factories := {}
		for site in data.buildings:
			if site is Dictionary and site.get("id") == "war_factory" and site.get("team") == int(key):
				if not Validation._finite_number(site.get("gx")) or not Validation._finite_number(site.get("gy")): return false
				factories["factory_%d_%d" % [site.gx, site.gy]] = site.get("faction")
		var cursor = state.get("funding_cursor", 0)
		if not Validation._finite_number(cursor) or cursor != int(cursor) or cursor < 0 or cursor >= state.queues.size(): return false
		var assigned := {}
		for line in state.queues:
			if line not in GameData.TRACKS and not factories.has(line): return false
			var track: String = line if line in GameData.TRACKS else "vehicle"
			if not state.queues[line] is Array: return false
			var structure: bool = track in GameData.STRUCTURE_TRACKS
			var catalog: Dictionary = GameData.BUILDINGS if structure else GameData.UNITS
			if state.queues[line].size() > (1 if structure else 12): return false
			if structure:
				var id = state.get("ready_" + track)
				if not id is String: return false
				if id != "":
					var ready: Dictionary = catalog.get(id, {})
					if ready.get("tab") not in ["main", "defense"] or GameData.production_track(id) != track: return false
					if not state.queues[line].is_empty(): return false
					var source: String = GameData.READY_ORIGIN[track]
					if not valid_origin({"faction":state[source]} if state.has(source) else {}, ready, state): return false
			for entry in state.queues[line]:
				if not entry is Dictionary or not entry.has_all(["id", "cost", "duration", "paid", "progress"]): return false
				var item: Dictionary = catalog.get(entry.id, {})
				if not valid_origin(entry, item, state): return false
				if line != track and entry.get("factory") != line: return false
				if entry.has("factory") and (track != "vehicle" or not factories.has(entry.factory) or factories[entry.factory] != entry.get("faction")): return false
				if entry.has("factory"):
					if assigned.get(entry.factory, line) != line: return false
					assigned[entry.factory] = line
				if item.get("requires_plan", false) and entry.id not in state.stolen_plans: return false
				if GameData.production_track(entry.id) != track or (structure and item.tab not in ["main", "defense"]): return false
				if entry.cost != item.cost or not is_equal_approx(entry.duration, item.build_time): return false
				if entry.paid < 0 or entry.paid > item.cost or entry.progress < 0 or entry.progress > 1: return false
				if entry.has("wall_line") and (entry.id != "wall" or not valid_wall_line(entry.wall_line, int(cfg.get("map_size", BattleMap.W)))): return false
	var entities: Array = data.buildings + data.units
	for i in entities.size():
		if not entities[i] is Dictionary or not entities[i].has_all(["id", "team"]): return false
		var entity: Dictionary = entities[i]
		var origin_team := int(entity.team) if snapshot.is_empty() else int(snapshot.entities[i].get("original_team", entity.team))
		var owner: Dictionary = data.team_state.get(str(origin_team), {})
		var catalog: Dictionary = GameData.BUILDINGS if i < data.buildings.size() else GameData.UNITS
		var item: Dictionary = catalog.get(entity.id, {})
		if item.is_empty(): return false
		if i >= data.buildings.size() and not valid_origin(entity, item, owner): return false
		if not snapshot.is_empty() and not _valid_manifest(item, snapshot.entities[i].passengers, owner): return false
	return true

static func _valid_manifest(host: Dictionary, passengers: Array, owner: Dictionary) -> bool:
	if passengers.size() > host.get("capacity", 0): return false
	for passenger in passengers:
		var rider: Dictionary = GameData.UNITS.get(passenger.id, {})
		if not valid_origin(passenger, rider, owner) or not EntityBase.Logistics.can_carry(host.id, rider): return false
		if passenger.has("passengers") and not _valid_manifest(rider, passenger.passengers, owner): return false
	return true

static func is_skirmish_save(data: Dictionary) -> bool:
	var config: Dictionary = data.get("config", {})
	if config.get("mode", "skirmish") != "skirmish" or data.get("campaign", {}).get("active", false): return false
	var n: int = data.team_state.size()
	var seat_count: int = config.seats.size() if config.has("seats") else 2
	if n < 2 or n > GameData.Team.NEUTRAL or n != seat_count: return false
	for i in n:
		if not data.team_state.has(str(i)): return false
	return true

static func load_match(world: BattleWorld, path: String) -> bool:
	world.load_error = world.tr("FILE_UNREADABLE")
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
	var data: Dictionary = parsed
	if not data.has_all(["version", "map_id", "team_state", "units", "buildings", "seed"]) or int(data.version) not in range(1, Snapshot.VERSION + 1):
		return false
	if not is_skirmish_save(data):
		world.load_error = world.tr("FILE_SKIRMISH")
		return false
	var ai_diff: String = str(data.get("ai_diff", "normal"))
	if ai_diff not in SkirmishAI.DIFFICULTIES: ai_diff = "normal"
	var map_size: int = int(data.get("config", {}).get("map_size", BattleMap.W)) if data.get("config", {}) is Dictionary else BattleMap.W
	if map_size not in [BattleMap.size_for(data.map_id, 2), BattleMap.LARGE] or not GameData.WorldDefs.LANDSCAPES.has(data.map_id): return false
	var snapshot: Dictionary = {}
	if data.version >= 2:
		var saved = Marshalls.base64_to_variant(data.get("snapshot", ""))
		if not saved is Dictionary or not Validation.valid_links(data, saved):
			world.load_error = world.tr("FILE_CORRUPT")
			return false
		snapshot = saved
	var returned := Migration.migrate(data, snapshot)
	if returned < 0 or not known_roster(data, snapshot):
		world.load_error = world.tr("FILE_INCOMPATIBLE")
		return false
	if data.version < 9: Migration.upgrade_health(data, snapshot)
	world.load_error = ""

	world._clear_world()
	world.match_ended = false
	world.elapsed_time = float(data.get("elapsed", 0.0))
	world.selected_power = ""
	world.chrono_origin = Vector2.INF
	world.cursor_mode = BattleWorld.CursorMode.NORMAL
	world.last_alert_pos = Vector2.ZERO
	world.alert_ping_timer = 0.0
	world.match_config = data.get("config", {"seed": data.seed, "map_id": data.map_id, "player_faction": data.team_state["0"].faction,
		"enemy_faction": data.team_state["1"].faction, "ai_difficulty": ai_diff, "fog_enabled": bool(data.get("fog_enabled", true))})
	world.match_config.erase("mode")
	world.match_config.erase("mission_id")
	world._next_autosave = (floorf(world.elapsed_time / BattleWorld.AUTOSAVE_INTERVAL) + 1.0) * BattleWorld.AUTOSAVE_INTERVAL
	world.reset_streams(int(data.seed))
	var has_snapshot := not snapshot.is_empty()
	world.battle_map.setup_map(data.map_id, int(data.seed), false, map_size)
	world.spawn_points = world.battle_map.prepare_spawns(world.match_config.get("seats", [{"spawn":0}, {"spawn":1}]), int(data.seed), false)
	world.fog_of_war.set_fog_enabled(bool(data.get("fog_enabled", true)), map_size)
	world.camera.configure_bounds(world.battle_map.get_world_size())

	# Restore ore cells accurately
	for c: Vector2i in world.battle_map.ore_amounts.keys():
		world.battle_map.set_tile(c, GameData.TileType.DIRT)
	for entry in data.get("ore", []):
		if entry is Array and entry.size() >= 4:
			var cell := Vector2i(int(entry[0]), int(entry[1]))
			world.battle_map.set_tile(cell, int(entry[2]))
			world.battle_map.ore_amounts[cell] = int(entry[3])

	# Restore bridge intact/broken state
	for br_st in data.get("bridges", []):
		var bid: int = int(br_st["id"])
		var br: Dictionary = world.battle_map.get_bridge_by_id(bid)
		if not br.is_empty():
			br["hp"] = float(br_st["hp"])
			var intact: bool = bool(br_st["intact"])
			br["intact"] = intact
			if not intact:
				for c: Vector2i in br["cells"]:
					world.battle_map.set_tile(c, GameData.TileType.WATER)
	if world.battle_map._shore_overlay != null:
		world.battle_map._shore_overlay.queue_redraw()

	# Restore team state
	var ts_raw: Dictionary = data.get("team_state", {})
	world.team_state.clear()
	for key in ts_raw:
		world.team_state[int(key)] = ts_raw[key]
		ts_raw[key].erase("priority_track")
		ts_raw[key].funding_cursor = int(ts_raw[key].get("funding_cursor", 0))
		if not ts_raw[key].has("national_drop"): world.team_state[int(key)].national_drop = GameData.SUPPORT_COOLDOWN
		if not ts_raw[key].has("country"):
			world.team_state[int(key)].country = GameData.COUNTRIES[ts_raw[key].faction][0]
		if world.match_config.has("seats"):
			var seat: Dictionary = world.match_config.seats[int(key)]
			seat.country = world.team_state[int(key)].country
			for field in ["spawn", "side", "style", "color"]:
				if seat.has(field): seat[field] = int(seat[field])
	world._rebuild_team_sides()

	# Restore buildings
	for bd in data.get("buildings", []):
		var t: int = int(bd["team"])
		var b := Building.new()
		b.setup(str(bd["id"]), t, str(bd["faction"]), Vector2i(int(bd["gx"]), int(bd["gy"])), world)
		b.max_hp = float(bd.get("max_hp", b.max_hp))
		b.hp = float(bd.get("hp", b.max_hp))
		b.vet_rank = int(bd.get("vet_rank", 0))
		b.xp = float(bd.get("xp", 0.0))
		b.is_primary = bool(bd.get("is_primary", false))
		b.is_repairing = bool(bd.get("is_repairing", false))
		b.rally_point = Vector2(float(bd.get("rx", b.position.x)), float(bd.get("ry", b.position.y)))
		b.died.connect(world._on_entity_died)
		world.ground_entities.add_child(b)
		world.buildings.append(b)
		world._register_building(b)
		world.battle_map.set_building_footprint(b.grid_origin, b.grid_size, true)

	if not has_snapshot:
		world.battle_map._sync_all_tiles()
		world.battle_map._rebuild_astar()

	# Restore units
	for ud in data.get("units", []):
		var t: int = int(ud["team"])
		var u := world.spawn_unit(t, str(ud["id"]), Vector2(float(ud["x"]), float(ud["y"])), ud["faction"])
		u.max_hp = float(ud.get("max_hp", u.max_hp))
		u.hp = float(ud.get("hp", u.max_hp))
		u.vet_rank = int(ud.get("vet_rank", 0))
		if u.vet_rank >= 2 and u.hp < u.max_hp:
			u._wake_process()
		u.xp = float(ud.get("xp", 0.0))
		u.cargo = int(ud.get("cargo", 0))
		u.deployed = bool(ud.get("deployed", false))
		u._deploy_progress = float(u.deployed)
		u.order_mode = int(ud.get("order_mode", Unit.OrderMode.IDLE))
		u.target_pos = Vector2(float(ud.get("tx", u.position.x)), float(ud.get("ty", u.position.y)))
		if not has_snapshot and u.order_mode in [Unit.OrderMode.MOVE, Unit.OrderMode.ATTACK_MOVE]:
			u._request_path(u.target_pos)

	# Restore Fog
	var b64: String = str(data.get("fog_b64", ""))
	if b64 != "" and world.fog_of_war.fog_enabled:
		var raw_bytes: PackedByteArray = Marshalls.base64_to_raw(b64)
		if raw_bytes.size() == world.fog_of_war.state.size():
			world.fog_of_war.state = raw_bytes
			world.fog_of_war._sync_image(true)

	world._setup_commanders(ai_diff)
	if has_snapshot:
		Snapshot.restore(world, snapshot)
	for t in world.team_state:
		for track in GameData.STRUCTURE_TRACKS:
			var ready := world.get_ready_building(t, track)
			var source: String = GameData.READY_ORIGIN[track]
			if ready != "" and not world.team_state[t].has(source):
				world.team_state[t][source] = world.production_faction(t, GameData.BUILDINGS[ready])
		world._recheck_production(t)
		world._recompute_power(t)
	world._update_fog()

	world.camera.jump_to(Vector2(float(data.get("cam_x", 500.0)), float(data.get("cam_y", 500.0))))
	world.hud_dirty.emit()
	var message := world.tr("FILE_REFUND") % returned if returned > 0 else world.tr("FILE_LOADED")
	world.status_message.emit(message, Color(0.45, 0.90, 1.0))
	return true
