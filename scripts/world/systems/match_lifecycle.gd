extends RefCounted
## Match setup, team initialization and teardown shared by new games and restores.

var world: BattleWorld

func _init(w: BattleWorld) -> void:
	world = w

func reset_streams(match_seed: int) -> void:
	world.weather.configure(world)
	world.events.reset(match_seed)
	world.combat_rng.seed = match_seed ^ 0x41C6
	world.ai_rng.seed = match_seed ^ 0x70D3

func start(config: Dictionary) -> void:
	clear()
	var p_fac: String = str(config.get("player_faction", "allied"))
	var e_fac: String = str(config.get("enemy_faction", "soviet"))
	var map_id: String = str(config.get("map_id", "twin_bridges"))
	var ai_diff: String = str(config.get("ai_difficulty", "normal"))
	var start_credits: int = int(config.get("starting_credits", 5000))
	var fog_on: bool = bool(config.get("fog_enabled", true))
	var seed_val: int = int(config.get("seed", randi()))
	world.match_config = config.duplicate(true)
	world.match_config.seed = seed_val
	reset_streams(seed_val)
	world.match_config.map_size = BattleMap.size_for(map_id, config.get("seats", []).size())
	world.battle_map.setup_map(map_id, seed_val, false, world.match_config.map_size)
	world.fog_of_war.set_fog_enabled(fog_on, world.battle_map.side)
	world.camera.configure_bounds(world.battle_map.get_world_size())

	var seats: Array = config.get("seats", [{"faction":p_fac, "side":0, "spawn":0}, {"faction":e_fac, "side":1, "spawn":1}])
	world.spawn_points = world.battle_map.prepare_spawns(seats, seed_val, true)
	for t in seats.size():
		world.team_state[t] = _make_team_state(seats[t].faction, start_credits)
		world.team_state[t].country = seats[t].get("country", GameData.COUNTRIES[seats[t].faction][0])
		world.team_state[t].side = int(seats[t].side)
		world.team_state[t].style = int(seats[t].get("style", 0))
	rebuild_team_sides()

	for t in world.team_state:
		_spawn_starting_base(t, world.get_team_faction(t), world.spawn_points[t])

	_place_sites(map_id)
	setup_commanders(ai_diff)
	for t in world.team_state:
		world._recompute_power(t)
	world._update_fog()

	world.report.sample(world)
	world.camera.jump_to(world.battle_map.cell_to_world(world.spawn_points[GameData.Team.PLAYER]))
	world.hud_dirty.emit()

func _place_sites(map_id: String) -> void:
	if map_id == "metro": _place_city_blocks()
	var sites := {"oil":Vector2i(26, 24), "hospital":Vector2i(56, 56), "depot":Vector2i(34, 61), "outpost":Vector2i(24, 57)}
	if world.battle_map.side == BattleMap.LARGE:
		sites = BattleMap.MapGenerator.large_sites(map_id)
	elif map_id == "ring_road":
		sites = {"oil":Vector2i(40, 23), "hospital":Vector2i(59, 40), "depot":Vector2i(23, 42), "outpost":Vector2i(42, 59), "airstrip":Vector2i(41, 17)}
	else:
		sites.airstrip = Vector2i(39, 25) if map_id in ["split_coast", "tidal_bay"] else Vector2i(41, 17)
	var occupied := {}
	for unit in world.units:
		occupied[world.battle_map.world_to_cell(unit.position)] = true
	for id in sites:
		var cell := world.battle_map.nearest_buildable(sites[id], GameData.BUILDINGS[id].size, 9, occupied)
		if cell.x >= 0: world.place_building(GameData.Team.NEUTRAL, id, cell, true)

	if map_id == "ring_road":
		var factor := world.battle_map.side / BattleMap.W
		for block in [Vector2i(38, 34), Vector2i(45, 49), Vector2i(38, 49), Vector2i(45, 34)]:
			for offset in [Vector2i(-3, -2), Vector2i(2, -2), Vector2i(-3, 2)]:
				var cell := world.battle_map.nearest_buildable(block * factor + offset, GameData.BUILDINGS.outpost.size, 2, occupied)
				if cell.x >= 0: world.place_building(GameData.Team.NEUTRAL, "outpost", cell, true)
		for point in [Vector2i(31, 42), Vector2i(52, 42)]:
			var site := world.battle_map.nearest_buildable(point * factor, GameData.BUILDINGS.oil.size, 3, occupied)
			if site.x >= 0: world.place_building(GameData.Team.NEUTRAL, "oil", site, true)
	else:
		_place_contested_sites(map_id, occupied)

func _place_city_blocks() -> void:
	# Twelve residential blocks, four reserved for mines. Keep both carriageways clear.
	var scale_factor := world.battle_map.side / BattleMap.W
	var lots := [Vector2i(2,2), Vector2i(6,6)] if scale_factor == 1 else [Vector2i(4,4), Vector2i(14,14), Vector2i(4,14), Vector2i(14,4)]
	for row in 2:
		for col in 4:
			if row == 1 and col in [1,3]: continue
			var block := Vector2i(22 + col * 10, 22 + row * 10) * scale_factor
			for lot: Vector2i in lots:
				var cell := block + lot
				world.place_building(GameData.Team.NEUTRAL, "outpost", cell, true)
				world.place_building(GameData.Team.NEUTRAL, "outpost", Vector2i.ONE * (world.battle_map.side - 2) - cell, true)

# Mirror both the oil and its two garrisons around the map centre.
func _place_contested_sites(map_id: String, occupied: Dictionary) -> void:
	const ANCHORS := {
		"twin_bridges":[Vector2i(33, 51), Vector2i(69, 45)],
		"ore_valley":[Vector2i(37, 32), Vector2i(46, 76)],
		"iron_fortress":[Vector2i(34, 42), Vector2i(59, 81)],
		"split_coast":[Vector2i(36, 30), Vector2i(81, 48)],
		"tidal_bay":[Vector2i(31, 24), Vector2i(49, 49)],
		"polar_sound":[Vector2i(28, 83)],
		"coral_sea":[Vector2i(49, 51)],
	}
	var origin := Vector2i(32, 23) * (world.battle_map.side / BattleMap.W)
	if map_id in ANCHORS: origin = ANCHORS[map_id][-1 if world.battle_map.side == BattleMap.LARGE else 0]
	var edge := Vector2i.ONE * world.battle_map.side
	for offset: Vector2i in [Vector2i.ZERO, Vector2i(-4, -2), Vector2i(3, 2)]:
		var id := "oil" if offset == Vector2i.ZERO else "outpost"
		var size: Vector2i = GameData.BUILDINGS[id].size
		var cell := world.battle_map.nearest_buildable(origin + offset, size, 10, occupied, true)
		if cell.x < 0: continue
		world.place_building(GameData.Team.NEUTRAL, id, cell, true)
		world.place_building(GameData.Team.NEUTRAL, id, edge - size - cell, true)

func setup_commanders(diff: String) -> void:
	for t in world.team_state:
		if t == 0: continue
		var ai := SkirmishAI.new()
		world.add_child(ai)
		world.commanders[t] = ai
		var difficulty: String = world.match_config.seats[t].get("difficulty", diff) if world.match_config.has("seats") else diff
		ai.setup(world, t, world.get_team_faction(t), difficulty)

func rebuild_team_sides() -> void:
	# Lobby matches reserve side zero even when restoring an older team selection.
	var skirmish := world.match_config.has("seats") and world.match_config.has("rules")
	for t: int in world.team_state:
		if skirmish:
			var side := 0 if t == 0 else (1 if world.match_config.rules.get("coalition", false) else int(world.team_state[t].side))
			if t > 0 and side == 0: side = t
			world.team_state[t].side = side
			world.match_config.seats[t].side = side
		if t >= 0 and t < 9:
			world._team_sides[t] = int(world.team_state[t].get("side", t))

func _make_team_state(fac: String, start_credits: int) -> Dictionary:
	return {
		"faction": fac,
		"credits": start_credits,
		"funding_cursor": 0,
		"power_produced": 0,
		"blackout": 0.0,
		"radar_jam": 0.0,
		"power_consumed": 0,
		"queues": {
			"building": [],
			"infantry": [],
			"vehicle": [], "air": [], "naval": [], "defense": [],
		},
		"ready_building": "", "ready_defense": "",
		"national_drop": GameData.SUPPORT_COOLDOWN,
		"stolen_plans": [],
		"training_sites": [],
		"power_timers": {},
		"radar_was_online": false,
		"stats": {
			"units_built": 0,
			"units_lost": 0,
			"units_killed": 0,
			"buildings_built": 0,
			"buildings_destroyed": 0,
			"credits_earned": 0,
		},
	}

func clear() -> void:
	world.finish_autosave()
	world.match_ended = false
	world.elapsed_time = 0.0
	world._next_autosave = BattleWorld.AUTOSAVE_INTERVAL
	world.selected_power = ""
	world.chrono_origin = Vector2.INF
	world.cursor_mode = BattleWorld.CursorMode.NORMAL
	world._low_power_warned = false
	world.base_alerts.clear()
	world.last_alert_pos = Vector2.ZERO
	world.alert_ping_timer = 0.0
	world._alert_notify_cd = 0.0
	world.report = BattleWorld.MatchReport.new()
	world.battle_log.clear()
	world.event_log_changed.emit()
	world.formation_locked = true
	world.fleet_locked = false
	world.formation = 0
	world.placement_track = "building"
	world.spectating = false
	world.rally_seconds = 0.0
	world._box_selecting = false
	world._wall_start = Vector2i(-1, -1)
	world._last_clicked_entity = null
	world._last_select_key = -1
	world._hq_cycle_idx = 0
	world._harv_cycle_idx = 0
	world._harvest_warning = ""
	world.tactical_overlay.preview_slots.clear()
	world._fog_timer = 0.0
	world._victory_timer = 0.0
	world._sensor_warnings.clear()
	world.battle_map._ore_regen_timer = 0.0
	for ai in world.commanders.values():
		world.remove_child(ai)
		ai.queue_free()
	world.commanders.clear()
	if world.fx != null:
		world.fx.clear_all()
	for b in world.buildings:
		if is_instance_valid(b):
			b._registered = false
			b.queue_free()
	for u in world.units:
		if is_instance_valid(u):
			u._registered = false
			u.set_notify_local_transform(false)
			u.queue_free()
	world.buildings.clear()
	world.units.clear()
	world.team_state.clear()
	world._units_by_team.clear()
	world._harvesters_by_team.clear()
	world._buildings_by_team.clear()
	world._unit_counts.clear()
	world._bldg_counts.clear()
	world._fog_specials.clear()
	world._bldg_vis_fog_ver = -1
	world._bldg_vis_dirty = true
	world._bldg_vis_had_zones = false
	world._site_agents.clear()
	world._ai_obs_cache.clear()
	world.spatial.clear()
	world.unit_layer.reset()
	world.selected_entities.clear()
	world.control_groups.clear()
	world._team_sides.fill(-1)

func _spawn_starting_base(t: int, fac: String, spawn_cell: Vector2i) -> void:
	var center := world.battle_map.cell_to_world(spawn_cell)
	if world.match_config.get("mobile_start", false):
		world.spawn_unit(t, "mcv", center, fac)
	else:
		world.place_building(t, "con_yard", spawn_cell - Vector2i.ONE, true)
	var starter_inf: String = GameData.FACTIONS[fac].rifleman
	for i in int(world.match_config.get("troops", 3)):
		var offset := Vector2(float(i % 3 - 1) * 28.0, 68.0 * (1 if (i < 3) == (t == 0) else -1))
		var u := world.spawn_unit(t, starter_inf, center + offset)
		if u != null:
			u.order_guard()
