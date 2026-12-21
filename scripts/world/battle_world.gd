class_name BattleWorld
extends Node2D
## Core RTS match simulation, selection, orders, production queues, power, and win/loss controller.

signal hud_dirty
signal production_finished(id: String)
signal match_finished(victory: bool, stats: Dictionary)
signal commander_eliminated(text: String, color: Color)
signal status_message(text: String, color: Color)
signal event_log_changed

enum CursorMode {
	NORMAL,
	PLACE_BUILDING,
	ATTACK_MOVE,
	REPAIR,
	SELL,
	SUPERWEAPON,
	SUPPORT,
	PATROL,
	FOLLOW,
	FORCE_FIRE,
	AIRDROP,
}

const MatchReport := preload("res://scripts/world/systems/match_report.gd")
const MatchOutcome := preload("res://scripts/world/systems/match_outcome.gd")
var report := MatchReport.new()
var combat_rng := RandomNumberGenerator.new()
var ai_rng := RandomNumberGenerator.new()
const ProductionSystem := preload("res://scripts/world/systems/production_system.gd")
const CommandController := preload("res://scripts/world/systems/command_controller.gd")
const SAVE_PATH: String = "user://saves/quicksave.json"
const AUTO_PATH := "user://saves/auto.json"
const AUTO_HISTORY := [AUTO_PATH, "user://saves/auto_1.json", "user://saves/auto_2.json"]
var _autosave := Thread.new()
const SLOTS := {SAVE_PATH: "BATTLE_QUICK", "user://saves/1.json": "BATTLE_SLOT_1", "user://saves/2.json": "BATTLE_SLOT_2", "user://saves/3.json": "BATTLE_SLOT_3", AUTO_PATH: "BATTLE_AUTO", AUTO_HISTORY[1]: "BATTLE_AUTO_1", AUTO_HISTORY[2]: "BATTLE_AUTO_2"}
const MATCH_LIMIT := 45 * 60
const DRAW := -1
const AUTOSAVE_INTERVAL := 120.0
const BUCKET_SIZE := SpatialIndex.BUCKET_SIZE
const FORMATIONS := ["BATTLE_SQUARE", "BATTLE_LINE", "BATTLE_COLUMN", "BATTLE_RETAIN", "BATTLE_WEDGE"]
const PRIMARY_BUILDINGS := {"con_yard": true, "barracks": true, "war_factory": true, "dock": true, "airfield": true, "air_base": true, "cloning_center": true}

var events := preload("res://scripts/world/field_events.gd").new()
var spatial := SpatialIndex.new()
var target_search := CombatSystem.TargetSearch.new()
var production: ProductionSystem
var commands: CommandController
var battle_map: BattleMap
var fog_of_war: FogOfWar
var fx: ProjectileFX
var camera: RTSCamera
var commanders: Dictionary = {}
var ai_commander: SkirmishAI:
	get: return commanders[1]
var spawn_points: Array[Vector2i] = []

var ground_entities: Node2D
var animation_bounds := Rect2()
var unit_layer := preload("res://scripts/world/systems/unit_layer.gd").new()
var tactical_overlay: TacticalOverlay
var _sensor_warnings := {}

var buildings: Array[Building] = []
var units: Array[Unit] = []
var _units_by_team: Dictionary = {} # int -> Array[Unit]
var _buildings_by_team: Dictionary = {} # int -> Array[Building]
var _unit_counts: Dictionary = {} # int -> Dictionary[String, int]
var _bldg_counts: Dictionary = {} # int -> Dictionary[String, int]
var _site_agents: Array[Unit] = [] # spies, engineers, and tesla troopers for O(k) building-loss cleanup
var _ai_obs_cache: Dictionary = {} # side -> {time, contacts, contact_set} shared across allied AIs per tick
var _empty_units: Array[Unit] = []
var _empty_buildings: Array[Building] = []
var _buckets: Dictionary:
	get: return spatial.buckets
var _max_unit_radius: float:
	get: return spatial.max_unit_radius
	set(v): spatial.max_unit_radius = v
var selected_entities: Array[EntityBase] = []
var control_groups: Dictionary = {} # int (0..9) -> Array[EntityBase]

var formation_locked := true
var formation := 0
var placement_track := "building"
var selected_power := ""
var chrono_origin := Vector2.INF
const SUPPORT_RADIUS := 140.0
var cursor_mode: int = CursorMode.NORMAL
var match_ended: bool = false
var elapsed_time: float = 0.0

# Team state dictionaries indexed by GameData.Team (0..7 = skirmish seats)
var team_state: Dictionary = {}
# Flat team -> alliance side lookup (-1 for inactive / neutral)
var _team_sides := PackedInt32Array()

# Input tracking
var _box_selecting: bool = false
var _wall_start := Vector2i(-1, -1)
var _box_start_screen: Vector2 = Vector2.ZERO
var _box_end_screen: Vector2 = Vector2.ZERO
var _last_click_time: int = 0
var _last_clicked_entity: EntityBase = null
var _last_select_key: int = -1
var _last_select_time: int = 0
var _hq_cycle_idx: int = 0
var _harv_cycle_idx: int = 0
var _harvest_warning := ""

var _fog_timer: float = 0.0
var _fog_specials: Array[Building] = []
var _victory_timer: float = 0.0
var _low_power_warned: bool = false
var base_alerts := {}
var last_alert_pos: Vector2 = Vector2.ZERO
var battle_log: Array[Dictionary] = []
var rally_ping := Vector2.ZERO
var rally_seconds := 0.0
var spectating := false
var alert_ping_timer: float = 0.0
var _alert_notify_cd: float = 0.0
var match_config: Dictionary
var _next_autosave: float
var load_error := ""

func _init() -> void:
	production = ProductionSystem.new(self)
	commands = CommandController.new(self)

func _ready() -> void:
	_team_sides.resize(9)
	_team_sides.fill(-1)

	battle_map = BattleMap.new()
	battle_map.z_index = 0
	battle_map.bridge_destroyed.connect(_on_bridge_destroyed)
	battle_map.bridge_repaired.connect(_on_bridge_repaired)
	add_child(battle_map)

	events.world = self
	events.z_index = 35
	add_child(events)

	ground_entities = Node2D.new()
	ground_entities.z_index = 10
	ground_entities.y_sort_enabled = true
	add_child(ground_entities)
	battle_map.tile_layer.reparent(ground_entities)
	battle_map.tile_layer.y_sort_enabled = true

	fx = ProjectileFX.new()
	fx.z_index = 30
	fx.world_ref = self
	add_child(fx)

	fog_of_war = FogOfWar.new()
	fog_of_war.z_index = 40
	add_child(fog_of_war)

	unit_layer.world = self
	unit_layer.z_index = 36
	add_child(unit_layer)

	tactical_overlay = TacticalOverlay.new()
	tactical_overlay.z_index = 50
	tactical_overlay.world = self
	add_child(tactical_overlay)

	camera = RTSCamera.new()
	add_child(camera)

func reset_streams(match_seed: int) -> void:
	events.reset(match_seed)
	combat_rng.seed = match_seed ^ 0x41C6
	ai_rng.seed = match_seed ^ 0x70D3

func start_match(config: Dictionary) -> void:
	_clear_world()
	match_ended = false
	elapsed_time = 0.0
	selected_power = ""
	chrono_origin = Vector2.INF
	cursor_mode = CursorMode.NORMAL
	_low_power_warned = false
	base_alerts.clear()
	last_alert_pos = Vector2.ZERO
	alert_ping_timer = 0.0
	_alert_notify_cd = 0.0

	var p_fac: String = str(config.get("player_faction", "allied"))
	var e_fac: String = str(config.get("enemy_faction", "soviet"))
	var map_id: String = str(config.get("map_id", "twin_bridges"))
	var ai_diff: String = str(config.get("ai_difficulty", "normal"))
	var start_credits: int = int(config.get("starting_credits", 5000))
	var fog_on: bool = bool(config.get("fog_enabled", true))
	var seed_val: int = int(config.get("seed", randi()))
	match_config = config.duplicate(true)
	match_config.seed = seed_val
	_next_autosave = AUTOSAVE_INTERVAL

	reset_streams(seed_val)
	match_config.map_size = BattleMap.size_for(map_id, config.get("seats", []).size())
	battle_map.setup_map(map_id, seed_val, false, match_config.map_size)
	fog_of_war.set_fog_enabled(fog_on, battle_map.side)
	camera.configure_bounds(battle_map.get_world_size())

	var seats: Array = config.get("seats", [{"faction":p_fac, "side":0, "spawn":0}, {"faction":e_fac, "side":1, "spawn":1}])
	spawn_points = battle_map.prepare_spawns(seats, seed_val, true)
	team_state.clear()
	for t in seats.size():
		team_state[t] = _make_team_state(seats[t].faction, start_credits)
		team_state[t].country = seats[t].get("country", GameData.COUNTRIES[seats[t].faction][0])
		team_state[t].side = int(seats[t].side)
		team_state[t].style = int(seats[t].get("style", 0))
	_rebuild_team_sides()

	for t in team_state:
		_spawn_starting_base(t, get_team_faction(t), spawn_points[t])

	if map_id == "metro": _place_city_blocks()
	var sites := {"oil":Vector2i(26, 24), "hospital":Vector2i(56, 56), "depot":Vector2i(34, 61), "outpost":Vector2i(24, 57)}
	if battle_map.side == BattleMap.LARGE:
		sites = BattleMap.MapGenerator.large_sites(map_id)
	elif map_id == "ring_road":
		sites = {"oil":Vector2i(40, 23), "hospital":Vector2i(59, 40), "depot":Vector2i(23, 42), "outpost":Vector2i(42, 59), "airstrip":Vector2i(41, 17)}
	else:
		sites.airstrip = Vector2i(39, 25) if map_id in ["split_coast", "tidal_bay"] else Vector2i(41, 17)
	var occupied := {}
	for unit in units:
		occupied[battle_map.world_to_cell(unit.position)] = true
	for id in sites:
		var cell := battle_map.nearest_buildable(sites[id], GameData.BUILDINGS[id].size, 9, occupied)
		if cell.x >= 0: place_building(GameData.Team.NEUTRAL, id, cell, true)

	if map_id == "ring_road":
		var factor := battle_map.side / BattleMap.W
		for block in [Vector2i(38, 34), Vector2i(45, 49), Vector2i(38, 49), Vector2i(45, 34)]:
			for offset in [Vector2i(-3, -2), Vector2i(2, -2), Vector2i(-3, 2)]:
				var cell := battle_map.nearest_buildable(block * factor + offset, GameData.BUILDINGS.outpost.size, 2, occupied)
				if cell.x >= 0: place_building(GameData.Team.NEUTRAL, "outpost", cell, true)
		for point in [Vector2i(31, 42), Vector2i(52, 42)]:
			var site := battle_map.nearest_buildable(point * factor, GameData.BUILDINGS.oil.size, 3, occupied)
			if site.x >= 0: place_building(GameData.Team.NEUTRAL, "oil", site, true)
	else:
		_place_contested_sites(map_id, occupied)

	_setup_commanders(ai_diff)
	for t in team_state:
		_recompute_power(t)
	_update_fog()

	report.sample(self)
	camera.jump_to(battle_map.cell_to_world(spawn_points[GameData.Team.PLAYER]))
	hud_dirty.emit()

func _place_city_blocks() -> void:
	# Twelve residential blocks, four reserved for mines. Keep both carriageways clear.
	var scale_factor := battle_map.side / BattleMap.W
	var lots := [Vector2i(2,2), Vector2i(6,6)] if scale_factor == 1 else [Vector2i(4,4), Vector2i(14,14), Vector2i(4,14), Vector2i(14,4)]
	for row in 2:
		for col in 4:
			if row == 1 and col in [1,3]: continue
			var block := Vector2i(22 + col * 10, 22 + row * 10) * scale_factor
			for lot: Vector2i in lots:
				var cell := block + lot
				place_building(GameData.Team.NEUTRAL, "outpost", cell, true)
				place_building(GameData.Team.NEUTRAL, "outpost", Vector2i.ONE * (battle_map.side - 2) - cell, true)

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
	var origin := Vector2i(32, 23) * (battle_map.side / BattleMap.W)
	if map_id in ANCHORS: origin = ANCHORS[map_id][-1 if battle_map.side == BattleMap.LARGE else 0]
	var edge := Vector2i.ONE * battle_map.side
	for offset: Vector2i in [Vector2i.ZERO, Vector2i(-4, -2), Vector2i(3, 2)]:
		var id := "oil" if offset == Vector2i.ZERO else "outpost"
		var size: Vector2i = GameData.BUILDINGS[id].size
		var cell := battle_map.nearest_buildable(origin + offset, size, 10, occupied, true)
		if cell.x < 0: continue
		place_building(GameData.Team.NEUTRAL, id, cell, true)
		place_building(GameData.Team.NEUTRAL, id, edge - size - cell, true)

# Save & Load Delegation
# -----------------------------------------------------------------------------
func save_match(path: String = SAVE_PATH) -> bool:
	finish_autosave()
	var ok := MatchPersistence.write_file(MatchPersistence.capture(self), path)
	if ok: _saved(path)
	return ok

func _saved(path: String) -> void:
	status_message.emit(tr("FILE_SAVED") + tr(SLOTS.get(path, path.get_file())), Color(0.35, 0.95, 0.45))

func _start_autosave() -> void:
	var data := MatchPersistence.capture(self)
	if _autosave.start(MatchPersistence.write_file.bind(data, AUTO_PATH)) != OK:
		status_message.emit(tr("BATTLE_AUTOSAVE_FAILED"), Color.ORANGE_RED)

func finish_autosave() -> bool:
	if not _autosave.is_started(): return false
	var ok: bool = _autosave.wait_to_finish()
	if ok: _saved(AUTO_PATH)
	else: status_message.emit(tr("BATTLE_AUTOSAVE_FAILED"), Color.ORANGE_RED)
	return ok

func _exit_tree() -> void:
	finish_autosave()

func load_match(path: String = SAVE_PATH) -> bool:
	finish_autosave()
	return MatchPersistence.load_match(self, path)

static func is_skirmish_save(data: Dictionary) -> bool:
	return MatchPersistence.is_skirmish_save(data)

func _valid_wall_line(line: Variant) -> bool:
	return MatchPersistence.valid_wall_line(line, battle_map.side)

func _setup_commanders(diff: String) -> void:
	for t in team_state:
		if t == 0: continue
		var ai := SkirmishAI.new()
		add_child(ai)
		commanders[t] = ai
		var difficulty: String = match_config.seats[t].get("difficulty", diff) if match_config.has("seats") else diff
		ai.setup(self, t, get_team_faction(t), difficulty)

func rule_enabled(key: String) -> bool:
	return match_config.get("rules", {}).get(key, true)

func color_index(t: int) -> int:
	if t == GameData.Team.NEUTRAL or not match_config.has("seats"): return t
	return int(match_config.seats[t].get("color", t))

func _rebuild_team_sides() -> void:
	_team_sides.fill(-1)
	# Lobby matches reserve side zero even when restoring an older team selection.
	var skirmish := match_config.has("seats") and match_config.has("rules")
	for t: int in team_state:
		if skirmish:
			var side := 0 if t == 0 else (1 if match_config.rules.get("coalition", false) else int(team_state[t].side))
			if t > 0 and side == 0: side = t
			team_state[t].side = side
			match_config.seats[t].side = side
		if t >= 0 and t < 9:
			_team_sides[t] = int(team_state[t].get("side", t))

func team_side(t: int) -> int:
	if t >= 0 and t < 9:
		return _team_sides[t]
	return -1

func allied(a: int, b: int) -> bool:
	if a == b: return true
	if a < 0 or b < 0 or a >= 9 or b >= 9: return false
	var sa := _team_sides[a]
	return sa >= 0 and sa == _team_sides[b]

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

func _clear_world() -> void:
	finish_autosave()
	report = MatchReport.new()
	battle_log.clear()
	event_log_changed.emit()
	formation_locked = true
	formation = 0
	placement_track = "building"
	spectating = false
	rally_seconds = 0.0
	_box_selecting = false
	_wall_start = Vector2i(-1, -1)
	_last_clicked_entity = null
	_last_select_key = -1
	_hq_cycle_idx = 0
	_harv_cycle_idx = 0
	_harvest_warning = ""
	tactical_overlay.preview_slots.clear()
	_fog_timer = 0.0
	_victory_timer = 0.0
	_sensor_warnings.clear()
	battle_map._ore_regen_timer = 0.0
	for ai in commanders.values():
		remove_child(ai)
		ai.queue_free()
	commanders.clear()
	if fx != null:
		fx.clear_all()
	for b in buildings:
		if is_instance_valid(b):
			b._registered = false
			b.queue_free()
	for u in units:
		if is_instance_valid(u):
			u._registered = false
			u.set_notify_local_transform(false)
			u.queue_free()
	buildings.clear()
	units.clear()
	_units_by_team.clear()
	_buildings_by_team.clear()
	_unit_counts.clear()
	_bldg_counts.clear()
	_fog_specials.clear()
	_site_agents.clear()
	_ai_obs_cache.clear()
	spatial.clear()
	unit_layer.reset()
	selected_entities.clear()
	control_groups.clear()

func _spawn_starting_base(t: int, fac: String, spawn_cell: Vector2i) -> void:
	var center := battle_map.cell_to_world(spawn_cell)
	if match_config.get("mobile_start", false):
		spawn_unit(t, "mcv", center, fac)
	else:
		place_building(t, "con_yard", spawn_cell - Vector2i.ONE, true)
	var starter_inf: String = GameData.FACTIONS[fac].rifleman
	for i in int(match_config.get("troops", 3)):
		var offset := Vector2(float(i % 3 - 1) * 28.0, 68.0 * (1 if (i < 3) == (t == 0) else -1))
		var u := spawn_unit(t, starter_inf, center + offset)
		if u != null:
			u.order_guard()

# -----------------------------------------------------------------------------
# Economy, Power & Tech Queries
# -----------------------------------------------------------------------------
func get_team_faction(t: int) -> String:
	return "neutral" if t == GameData.Team.NEUTRAL else str(team_state[t]["faction"])

func get_credits(t: int) -> int:
	return int(team_state[t]["credits"])

func refund_credits(t: int, amount: int) -> void:
	team_state[t].credits += amount
	if t == GameData.Team.PLAYER: hud_dirty.emit()

func add_credits(t: int, amount: int) -> int:
	if amount <= 0:
		return 0
	var final_amt: int = amount
	if commanders.has(t):
		final_amt = int(round(float(amount) * commanders[t].get_income_multiplier()))
	team_state[t]["credits"] = int(team_state[t]["credits"]) + final_amt
	team_state[t]["stats"]["credits_earned"] = int(team_state[t]["stats"]["credits_earned"]) + final_amt
	if t == GameData.Team.PLAYER:
		hud_dirty.emit()
	return final_amt

func deliver_ore(t: int, cargo: int) -> int:
	var stats: Dictionary = team_state[t].stats
	stats.ore_delivered = stats.get("ore_delivered", 0) + cargo
	var purifier := find_first_building(t, "ore_purifier")
	var bonus := 0
	if purifier != null and purifier.is_powered():
		bonus = roundi(cargo * float(purifier.def_data.ore_bonus))
		stats.ore_bonus = stats.get("ore_bonus", 0) + bonus
	return add_credits(t, cargo + bonus)

func spend_credits(t: int, amount: int) -> bool:
	if amount <= 0:
		return true
	var cur: int = int(team_state[t]["credits"])
	if cur < amount:
		return false
	team_state[t]["credits"] = cur - amount
	if t == GameData.Team.PLAYER:
		hud_dirty.emit()
	return true

func get_power_produced(t: int) -> int:
	if team_state[t].blackout > 0.0: return 0
	return int(team_state[t]["power_produced"])

func get_power_consumed(t: int) -> int:
	return int(team_state[t]["power_consumed"])

func has_sufficient_power(t: int) -> bool:
	var st: Dictionary = team_state[t]
	return st.blackout <= 0.0 and int(st["power_produced"]) >= int(st["power_consumed"])

func is_radar_online(t: int) -> bool:
	return team_state[t].radar_jam <= 0.0 and has_tech_requirements(t, ["radar"]) and has_sufficient_power(t)

func _register_unit(u: Unit) -> void:
	var t := u.team
	var arr: Array[Unit]
	if _units_by_team.has(t):
		arr = _units_by_team[t]
	else:
		arr = [] as Array[Unit]
		_units_by_team[t] = arr
	u._team_idx = arr.size()
	arr.append(u)
	var counts: Dictionary
	if _unit_counts.has(t):
		counts = _unit_counts[t]
	else:
		counts = {}
		_unit_counts[t] = counts
	counts[u.entity_id] = int(counts.get(u.entity_id, 0)) + 1
	if (u.entity_id == "spy" or u.can_capture or u.entity_id == "tesla_trooper") and not _site_agents.has(u):
		_site_agents.append(u)
	u._registered = true

func _unregister_unit_from(u: Unit, t: int) -> void:
	if u.entity_id == "spy" or u.can_capture or u.entity_id == "tesla_trooper":
		_site_agents.erase(u)
	if _units_by_team.has(t):
		var arr: Array[Unit] = _units_by_team[t]
		var idx := u._team_idx
		if idx >= 0 and idx < arr.size() and arr[idx] == u:
			var last_idx := arr.size() - 1
			if idx != last_idx:
				var swapped := arr[last_idx]
				arr[idx] = swapped
				swapped._team_idx = idx
			arr.pop_back()
	u._team_idx = -1
	if _unit_counts.has(t):
		var counts: Dictionary = _unit_counts[t]
		var cur: int = int(counts.get(u.entity_id, 0)) - 1
		if cur > 0:
			counts[u.entity_id] = cur
		else:
			counts.erase(u.entity_id)

func _register_building(b: Building) -> void:
	var t := b.team
	if t != GameData.Team.NEUTRAL:
		team_state[t].established = true
	var arr: Array[Building]
	if _buildings_by_team.has(t):
		arr = _buildings_by_team[t]
	else:
		arr = [] as Array[Building]
		_buildings_by_team[t] = arr
	b._team_idx = arr.size()
	arr.append(b)
	var counts: Dictionary
	if _bldg_counts.has(t):
		counts = _bldg_counts[t]
	else:
		counts = {}
		_bldg_counts[t] = counts
	counts[b.entity_id] = int(counts.get(b.entity_id, 0)) + 1
	b._registered = true
	if b.entity_id in ["spy_satellite", "shroud_generator", "sensor"]:
		_fog_specials.append(b)
	if b._b_bucket < 0:
		spatial.index_building(b)

func _unregister_building_from(b: Building, t: int) -> void:
	if b.entity_id in ["spy_satellite", "shroud_generator", "sensor"]:
		_fog_specials.erase(b)
	if _buildings_by_team.has(t):
		var arr: Array[Building] = _buildings_by_team[t]
		var idx := b._team_idx
		if idx >= 0 and idx < arr.size() and arr[idx] == b:
			var last_idx := arr.size() - 1
			if idx != last_idx:
				var swapped := arr[last_idx]
				arr[idx] = swapped
				swapped._team_idx = idx
			arr.pop_back()
	b._team_idx = -1
	if _bldg_counts.has(t):
		var counts: Dictionary = _bldg_counts[t]
		var cur: int = int(counts.get(b.entity_id, 0)) - 1
		if cur > 0:
			counts[b.entity_id] = cur
		else:
			counts.erase(b.entity_id)

func _unregister_entity(ent: EntityBase) -> void:
	if not ent._registered:
		return
	ent._registered = false
	if ent.is_building():
		var b := ent as Building
		_unregister_building_from(b, b.team)
		spatial.remove_building(b)
	else:
		_unregister_unit_from(ent as Unit, ent.team)

func _on_entity_team_changed(ent: EntityBase, old_t: int, new_t: int) -> void:
	if not ent._registered or old_t == new_t:
		return
	if ent.is_building():
		var b := ent as Building
		b.reinforce_group = -1
		_unregister_building_from(b, old_t)
		_register_building(b)
	else:
		var u := ent as Unit
		u._light_tile = -1
		_unregister_unit_from(u, old_t)
		_register_unit(u)

func _team_units_ref(t: int) -> Array[Unit]:
	return _units_by_team[t] if _units_by_team.has(t) else _empty_units

func _team_buildings_ref(t: int) -> Array[Building]:
	return _buildings_by_team[t] if _buildings_by_team.has(t) else _empty_buildings

func get_team_buildings(t: int) -> Array[Building]:
	var res: Array[Building] = []
	if _buildings_by_team.has(t):
		res.assign(_buildings_by_team[t])
	return res

func get_team_units(t: int) -> Array[Unit]:
	var res: Array[Unit] = []
	if _units_by_team.has(t):
		res.assign(_units_by_team[t])
	return res

func has_building_type(t: int, b_id: String) -> bool:
	return _bldg_counts.has(t) and _bldg_counts[t].has(b_id)

func count_building_type(t: int, b_id: String, faction := "both") -> int:
	if not _bldg_counts.has(t) or not _bldg_counts[t].has(b_id):
		return 0
	if faction == "both":
		return int(_bldg_counts[t][b_id])
	var c: int = 0
	for b in _team_buildings_ref(t):
		if b.is_alive and b.entity_id == b_id and b.faction == faction:
			c += 1
	return c

func count_unit_type(t: int, u_id: String) -> int:
	if not _unit_counts.has(t):
		return 0
	return int(_unit_counts[t].get(u_id, 0))

func find_first_building(t: int, b_id: String) -> Building:
	if not has_building_type(t, b_id):
		return null
	for b in _team_buildings_ref(t):
		if b.is_alive and b.entity_id == b_id:
			return b
	return null

func find_primary_building(t: int, b_id: String, faction := "both") -> Building:
	if not has_building_type(t, b_id):
		return null
	var first: Building
	for b in _team_buildings_ref(t):
		if not b.is_alive or b.entity_id != b_id: continue
		if faction != "both" and b.faction != faction: continue
		if b.is_primary: return b
		if first == null: first = b
	return first

func find_nearest_refinery(t: int, from_pos: Vector2, teleport := false, speed := 0.0) -> Building:
	if not has_building_type(t, "refinery"):
		return null
	var best: Building = null
	var best_time := INF
	var best_d := INF
	for b in _team_buildings_ref(t):
		if b.is_alive and b.entity_id == "refinery":
			var d := from_pos.distance_to(b.position)
			var eta := 0.0
			if speed > 0.0:
				var travel := 0.0 if teleport else maxf(0.0, d - b.radius - 32.0) / speed
				var queue := b.unload_queue()
				var wait := 0.0 if queue.is_empty() else queue.size() * Unit.UNLOAD_SECONDS - queue[0]._unload_tick
				# Trucks already on approach occupy the next unloading slots.
				var arrivals: Array[float] = []
				for truck in _team_units_ref(t):
					if truck.order_mode != Unit.OrderMode.RETURN_ORE or truck.target_refinery != b or truck.unload_since >= 0 or truck.cargo <= 0: continue
					var arrival := 0.0 if truck.faction == "allied" else maxf(0.0, truck.position.distance_to(b.position) - b.radius - 32.0) / (truck.move_speed * truck.get_speed_mult())
					if arrival <= travel: arrivals.append(arrival)
				arrivals.sort()
				for arrival in arrivals: wait = maxf(wait, arrival) + Unit.UNLOAD_SECONDS
				eta = maxf(travel, wait)
			if (eta < best_time or (eta == best_time and d < best_d)) and battle_map.approach_point(from_pos, b.position, b.radius + 32.0, teleport) != Vector2.INF:
				best_time = eta
				best_d = d
				best = b
	return best

# -----------------------------------------------------------------------------
# Production, Placement & Power Delegation
# -----------------------------------------------------------------------------
func has_tech_requirements(t: int, reqs: Array) -> bool:
	return production.has_tech_requirements(t, reqs)

func roster_allows(t: int, item: Dictionary) -> bool:
	return production.roster_allows(t, item)

func production_faction(t: int, item: Dictionary) -> String:
	return production.production_faction(t, item)

func production_roster(t: int, tab: String) -> Dictionary:
	return production.production_roster(t, tab)

func _has_production_access(t: int, item: Dictionary, origin: String) -> bool:
	return production.has_production_access(t, item, origin)

func can_infiltrate(t: int, site: Building) -> bool:
	return production.can_infiltrate(t, site)

func infiltrate(spy: Unit, site: Building) -> void:
	production.infiltrate(spy, site)

func can_queue_item(t: int, item_id: String) -> bool:
	return production.can_queue_item(t, item_id)

func air_slots_full(t: int, id: String) -> bool:
	return id in GameData.FIGHTERS and has_building_type(t, GameData.UNITS[id].producer) and production.free_air_slots(t, id) <= 0

func occupied_air_slots(base: Building) -> Array[int]:
	return production.occupied_air_slots(base)

func reserve_air_slot(plane: Unit) -> void:
	production.reserve_air_slot(plane)

func _recheck_production(t: int) -> void:
	production.recheck_production(t)

func get_track_for_item(item_id: String) -> String:
	return GameData.production_track(item_id)

func get_queue(t: int, track: String) -> Array:
	return production.get_queue(t, track)

func get_queue_size(t: int, track: String) -> int:
	return production.get_queue_size(t, track)

func get_ready_building(t: int, track := "building") -> String:
	return production.get_ready_building(t, track)

func get_item_queue_count(t: int, item_id: String) -> int:
	return production.get_item_queue_count(t, item_id)

func get_active_queue_entry(t: int, track: String) -> Dictionary:
	return production.get_active_queue_entry(t, track)

func enqueue_item(t: int, item_id: String, batch := false) -> bool:
	return production.enqueue_item(t, item_id, batch)

func toggle_pause_or_cancel(t: int, item_id: String, batch := false) -> void:
	production.toggle_pause_or_cancel(t, item_id, batch)

func cancel_queue(t: int, track: String) -> void:
	production.cancel_queue(t, track)

func _process_queues(delta: float) -> void:
	production.process_queues(delta)

func ground_exit(factory: Building, radius: float) -> Vector2:
	return production.ground_exit(factory, radius)

func _spawn_produced_unit(t: int, u_id: String, fac_b: Building) -> bool:
	return production.spawn_produced_unit(t, u_id, fac_b)

func _clone_infantry(original: Unit) -> void:
	production.clone_infantry(original)

func can_place_building(t: int, b_id: String, origin: Vector2i) -> bool:
	return production.can_place_building(t, b_id, origin)

func place_building(t: int, b_id: String, origin: Vector2i, is_free_spawn: bool = false, origin_faction := "") -> Building:
	return production.place_building(t, b_id, origin, is_free_spawn, origin_faction)

func can_deploy_at(center_cell: Vector2i, ignore_unit: Unit = null) -> bool:
	return production.can_deploy_at(center_cell, ignore_unit)

func deploy_mcv(mcv: Unit) -> bool:
	return production.deploy_mcv(mcv)

func sale_value(b: Building) -> int:
	return production.sale_value(b)

func sell_building(b: Building) -> void:
	production.sell_building(b)

func _ensure_primary(t: int, b_id: String, preferred_faction := "") -> void:
	production.ensure_primary(t, b_id, preferred_faction)

func capture_building(b: Building, new_team: int) -> void:
	production.capture_building(b, new_team)

func spawn_unit(t: int, u_id: String, pos: Vector2, origin_faction := "") -> Unit:
	var u := Unit.new()
	var faction := GameData.producer_faction(GameData.UNITS[u_id], team_state[t].country, origin_faction)
	if faction == "both": faction = get_team_faction(t) if origin_faction.is_empty() else origin_faction
	u.setup(u_id, t, faction, pos, self)
	u.died.connect(_on_entity_died)
	ground_entities.add_child(u)
	var phase: int = units.size() & 3
	u._scan_interval = 0.20 + float((units.size() * 5) % 13) * 0.0125
	u._repath_interval = 0.41 + float(phase) * 0.03
	u._scan_timer = (units.size() & 7) * 0.03125
	units.append(u)
	_register_unit(u)
	if u._is_wing: reserve_air_slot(u)
	spatial.max_unit_radius = maxf(spatial.max_unit_radius, u.radius)
	spatial.index_unit(u)
	u.set_notify_local_transform(true)
	if u_id == "kirov" and t == GameData.Team.PLAYER:
		status_message.emit(tr("BATTLE_KIROV"), Color(1.0, 0.45, 0.28))
	return u

func launch_airdrop(site: Building, target: Vector2) -> bool:
	return production.launch_airdrop(site, target)

func _tick_sabotage(delta: float) -> void:
	production.tick_sabotage(delta)

func _recompute_power(t: int) -> void:
	production.recompute_power(t)

func _sync_power_status(t: int, was_offline: bool) -> void:
	production.sync_power_status(t, was_offline)

# -----------------------------------------------------------------------------
# Superweapons
# -----------------------------------------------------------------------------
func power_ready(t: int, id: String) -> bool:
	return team_state[t].power_timers.get(id) == 0.0 and has_sufficient_power(t)

func fire_power(t: int, id: String, target_pos: Vector2, squad: Array[Unit] = []) -> bool:
	if not power_ready(t, id) or not battle_map.in_bounds(battle_map.world_to_cell(target_pos)): return false
	if GameData.BUILDINGS[id].has("superweapon"):
		if id == "nuclear_silo": fx.launch_nuke(target_pos, t)
		else: fx.launch_weather_storm(target_pos, t)
		if fog_of_war.fog_enabled and allied(t, GameData.Team.PLAYER):
			fog_of_war.reveal_circle(battle_map.world_to_cell(target_pos), 7)
	elif not _apply_support(t, id, target_pos, squad):
		return false
	team_state[t].power_timers[id] = GameData.POWER_COOLDOWNS[id]
	if t == GameData.Team.PLAYER:
		set_cursor_mode(CursorMode.NORMAL)
		hud_dirty.emit()
	return true

func chrono_area(center: Vector2) -> Array[Unit]:
	var squad: Array[Unit] = []
	for u in nearby_units(center, SUPPORT_RADIUS):
		if u.team == GameData.Team.PLAYER and u.is_alive and not u.is_air and not u._is_air_def and center.distance_squared_to(u.position) <= SUPPORT_RADIUS * SUPPORT_RADIUS:
			squad.append(u)
	squad.sort_custom(func(a: Unit, b: Unit):
		var da := center.distance_squared_to(a.position)
		var db := center.distance_squared_to(b.position)
		return da < db if da != db else a.get_index() < b.get_index())
	return squad.slice(0, 8)

func _warp_destination(u: Unit, desired: Vector2, reserved: Dictionary) -> Vector2:
	var center := battle_map.world_to_cell(desired)
	for r in range(6):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r: continue
				var cell := center + Vector2i(dx, dy)
				if cell in reserved or not battle_map.in_bounds(cell): continue
				if u.uses_water_paths():
					if not battle_map.water_passable(cell, u.amphibious()): continue
				elif not battle_map.is_walkable_tile(cell): continue
				var point := battle_map.cell_to_world(cell)
				var free := true
				for other in nearby_units(point, u.radius + spatial.max_unit_radius):
					if other == u or not other.is_alive or other.is_air != u.is_air: continue
					if point.distance_squared_to(other.position) < (u.radius + other.radius) * (u.radius + other.radius):
						free = false
						break
				if not free: continue
				reserved[cell] = true
				return point
	return Vector2.INF

func _apply_support(t: int, id: String, target_pos: Vector2, squad: Array[Unit]) -> bool:
	if id == "chronosphere":
		var candidates: Array[Unit] = []
		if t == GameData.Team.PLAYER:
			squad = chrono_area(chrono_origin) if chrono_origin != Vector2.INF else _get_selected_units()
		for u in squad:
			if u.team == t and u.is_alive and not u.is_air and not u._is_air_def: candidates.append(u)
		var max_count: int = mini(8, candidates.size())
		if max_count == 0:
			if t == GameData.Team.PLAYER:
				chrono_origin = Vector2.INF
				status_message.emit(tr("BATTLE_CHRONO_EMPTY"), Color(0.55, 0.85, 1.0))
			return false
		var destinations: Array = []
		var reserved := {}
		for i in range(max_count):
			var u: Unit = candidates[i]
			var angle: float = float(i) * TAU / float(max_count)
			var desired := target_pos + Vector2.from_angle(angle) * (0.0 if i == 0 else 36.0)
			var dest := _warp_destination(u, desired, reserved)
			if dest != Vector2.INF:
				destinations.append({"unit": u, "dest": dest})
		if destinations.is_empty():
			if t == GameData.Team.PLAYER:
				status_message.emit(tr("BATTLE_CHRONO_BLOCKED"), Color(1.0, 0.55, 0.25))
			return false
		for entry in destinations:
			var u: Unit = entry.unit
			var dest: Vector2 = entry.dest
			fx.spawn_beam(u.position, dest, Color(0.40, 0.92, 1.0), 3.2)
			fx.phase_shift(u, u.position, dest)
			u.position = dest
			u.order_stop()
			if u.grip_left > 0.0: u.break_grip()
		for entry in destinations:
			var moved: Unit = entry.unit
			moved.check_control_link()
			if moved.controller != null: moved.controller.check_control_link()
		fx.spawn_popup(target_pos, tr("BATTLE_CHRONO"), Color(0.45, 0.94, 1.0))
		AudioSynth.play_at(self, "prism", target_pos, 1.0, 0.05, true)
		if t == GameData.Team.PLAYER: AudioSynth.play_eva("chronosphere", true)
	else:
		var rad2 := SUPPORT_RADIUS * SUPPORT_RADIUS
		for u in nearby_units(target_pos, SUPPORT_RADIUS):
			if not u.is_alive or u.is_air or u._is_air_def or u.position.distance_squared_to(target_pos) > rad2:
				continue
			if u.controller != null and (u.team == t or u.original_team == t):
				u.controller.release_control()
			if u.is_infantry:
				if not allied(t, u.team):
					fx.spawn_tesla_arc(u.position + Vector2.UP * 36, u.position)
					u.take_damage(u.hp, "iron", t)
				continue
			if u.team == t:
				u.iron_curtain_timer = 14.0
				u.chrono_slow_timer = 0.0
				u.chrono_primed = false
				u.chrono_lock = 0.0
				if u.parasite_team >= 0: u.purge_parasite()
				if u.grip_left > 0.0: u.break_grip()
				if not u.demolition.is_empty(): u.disarm()
				u._wake_process()
				u.queue_redraw()
		for b in _team_buildings_ref(t):
			var reach: float = SUPPORT_RADIUS + b.radius
			if b.is_alive and b.position.distance_squared_to(target_pos) <= reach * reach:
				b.iron_curtain_timer = 14.0
				if not b.demolition.is_empty(): b.disarm()
				b.queue_redraw()
		fx.spawn_popup(target_pos, tr("BATTLE_SHIELD"), Color(1.0, 0.36, 0.30))
		AudioSynth.play_at(self, "tesla", target_pos, 1.0, 0.05, true)
		if t == GameData.Team.PLAYER: AudioSynth.play_eva("iron_curtain", true)
	return true

func _process_superweapons(delta: float) -> void:
	for t in team_state:
		var st: Dictionary = team_state[t]
		var has_pow := has_sufficient_power(t)
		if st.country == "美国":
			if not has_building_type(t, "airfield"):
				st.national_drop = GameData.SUPPORT_COOLDOWN
			elif has_pow and st.national_drop > 0.0:
				st.national_drop = maxf(0.0, st.national_drop - delta)
				if t == GameData.Team.PLAYER and st.national_drop == 0.0:
					AudioSynth.play("ready")
					AudioSynth.play_eva("reinforcements")
					status_message.emit(tr("BATTLE_DROP_READY"), Color.LIGHT_GREEN)
					hud_dirty.emit()
		if not has_pow: continue
		var timers: Dictionary = st.power_timers
		if timers.is_empty(): continue
		for id in timers:
			if timers[id] <= 0.0: continue
			timers[id] = maxf(0.0, timers[id] - delta)
			if t == GameData.Team.PLAYER and timers[id] == 0.0:
				AudioSynth.play("ready")
				AudioSynth.play_eva("superweapon_ready")
				status_message.emit(tr("BATTLE_CHARGED") % GameData.BUILDINGS[id].name, Color.LIGHT_GREEN)
				hud_dirty.emit()

# -----------------------------------------------------------------------------
# Spatial & Combat Delegation
# -----------------------------------------------------------------------------
func index_unit(u: Unit) -> void:
	spatial.index_unit(u)

func nearby_units(pos: Vector2, radius: float) -> Array[Unit]:
	return spatial.nearby_units(pos, radius)

func compute_separation_force(u: Unit) -> Vector2:
	return spatial.compute_separation_force(u)

func spotted(target: EntityBase, observer: int) -> bool:
	return CombatSystem.spotted(self, target, observer)

func find_best_target(from_pos: Vector2, max_range: float, my_team: int, prefer_units: bool, weapon: Dictionary = {}, shooter: Unit = null) -> EntityBase:
	return CombatSystem.find_best_target(self, from_pos, max_range, my_team, prefer_units, weapon, shooter)

func specialist_detects(target: Unit, observer: int, sensor: String) -> bool:
	return CombatSystem.specialist_detects(self, target, observer, sensor)

func has_nearby_detector(pos: Vector2, observer_team: int, detect_range: float) -> bool:
	return CombatSystem.has_nearby_detector(self, pos, observer_team, detect_range)

func get_nearby_prism_towers(source_tower: Building, link_range: float) -> Array[Building]:
	return CombatSystem.get_nearby_prism_towers(self, source_tower, link_range)

func fire_weapon(attacker: EntityBase, target: EntityBase, weapon: Dictionary, muzzle_pos: Vector2, dmg_override: float = -1.0) -> void:
	CombatSystem.fire_weapon(self, attacker, target, weapon, muzzle_pos, dmg_override)

func fire_weapon_at_pos(attacker: EntityBase, target_pos: Vector2, weapon: Dictionary, muzzle_pos: Vector2, dmg_override: float = -1.0) -> void:
	CombatSystem.fire_weapon_at_pos(self, attacker, target_pos, weapon, muzzle_pos, dmg_override)

func apply_area_damage(center: Vector2, splash_rad: float, base_dmg: float, dmg_type: String, attacker_team: int, attacker_ref: EntityBase = null, hit_air: bool = false, force_fire: bool = false, air_only := false) -> void:
	CombatSystem.apply_area_damage(self, center, splash_rad, base_dmg, dmg_type, attacker_team, attacker_ref, hit_air, force_fire, air_only)

# -----------------------------------------------------------------------------
# Alerts & Entity Lifecycle
# -----------------------------------------------------------------------------
func log_event(text: String, point: Vector2, color: Color, attack := false) -> void:
	battle_log.push_front({"time":elapsed_time, "text":text, "pos":point, "color":color, "attack":attack})
	if battle_log.size() > 30: battle_log.pop_back()
	event_log_changed.emit()

func notify_under_attack(ent: EntityBase, attacker: EntityBase = null) -> void:
	if ent == null or not is_instance_valid(ent):
		return
	last_alert_pos = ent.position
	alert_ping_timer = 4.5
	if ent is Building:
		var dir := Vector2.ZERO
		if is_instance_valid(attacker) and attacker.position != ent.position:
			dir = Vector2.from_angle(snappedf(ent.position.angle_to_point(attacker.position), PI / 4.0))
		base_alerts[ent.position] = {"direction": dir, "until": elapsed_time + 12.0}
	if not _recent_attack_near(ent.position):
		log_event(tr("LOG_ATTACK") % ent.display_name, ent.position, Color.SALMON, true)
	if _alert_notify_cd <= 0.0:
		_alert_notify_cd = 6.5
		AudioSynth.play("alert", 0.0)
		AudioSynth.play_eva("base_under_attack", true)
		status_message.emit(tr("BATTLE_ATTACKED") % [ent.display_name, Profile.key_name(KEY_SPACE)], Color(1.0, 0.34, 0.28))

func _check_harvesters() -> void:
	var reason := ""
	var point := Vector2.ZERO
	if count_unit_type(0, "harvester") > 0:
		for u in _team_units_ref(0):
			if not u.can_harvest: continue
			if u.order_mode == Unit.OrderMode.IDLE:
				reason = "HARVEST_PAUSED"
			elif u.waiting_for_ore_route():
				if u.order_mode == Unit.OrderMode.RETURN_ORE:
					reason = "HARVEST_NO_REFINERY"
				else:
					# A fresh truck or a completed unload has not searched for ore yet.
					if u._repath_timer <= 0.0 or not u.path.is_empty(): continue
					reason = "HARVEST_DEPLETED" if battle_map.ore_amounts.is_empty() else "HARVEST_NO_ORE"
			else: continue
			point = u.position
			break
	if reason == _harvest_warning: return
	_harvest_warning = reason
	if reason.is_empty(): return
	_harv_cycle_idx = 0
	var text := tr("HARVEST_WARNING") % [tr(reason), Profile.key_name(KEY_N)]
	log_event(text, point, Color.GOLD)
	status_message.emit(text, Color.GOLD)

func _recent_attack_near(point: Vector2) -> bool:
	for event in battle_log:
		if elapsed_time - event.time >= 6.5: break
		if event.attack and point.distance_squared_to(event.pos) < 160.0 * 160.0: return true
	return false

func _on_bridge_destroyed(_bridge_id: int, center: Vector2) -> void:
	log_event(tr("LOG_BRIDGE_DOWN"), center, Color.ORANGE)
	fx.spawn_explosion(center, 72.0, false)
	var axis := Vector2.from_angle(PI / 4.0 if battle_map.side == BattleMap.W else 0.0)
	for i in [-2, -1, 1, 2]:
		fx._spawn_burst(center + axis * (i * BattleMap.TS), 92, 0.82 + absf(i) * 0.18, true)
	status_message.emit(tr("BATTLE_BRIDGE_DESTROYED"), Color(1.0, 0.62, 0.22))

func _on_bridge_repaired(_bridge_id: int, center: Vector2) -> void:
	log_event(tr("BATTLE_BRIDGE_RESTORED"), center, Color.LIGHT_GREEN)
	fx.spawn_popup(center, tr("BATTLE_BRIDGE_RESTORED"), Color(0.35, 1.0, 0.45))
	status_message.emit(tr("BATTLE_ENGINEER_BRIDGE"), Color(0.35, 0.95, 0.45))

func _on_entity_died(entity: EntityBase, killer_team: int) -> void:
	if killer_team == 0 and entity.team != GameData.Team.NEUTRAL and not allied(0, entity.team): report.record_kill(entity)
	if is_instance_valid(entity.last_attacker) and entity.last_attacker.is_alive and entity.last_attacker.team == killer_team and not allied(killer_team, entity.team):
		entity.last_attacker.gain_xp(entity.xp_reward)
	if entity.is_building():
		var b := entity as Building
		if b.team == GameData.Team.PLAYER and b.entity_id != "wall":
			log_event(tr("LOG_LOST") % b.display_name, b.position, Color.ORANGE_RED)
		if team_state.has(killer_team) and not allied(killer_team, b.team):
			team_state[killer_team]["stats"]["buildings_destroyed"] = int(team_state[killer_team]["stats"]["buildings_destroyed"]) + 1
		var lost_team: int = b.team
		_remove_entity(b)
		_recompute_power(lost_team)
		_update_fog()
		hud_dirty.emit()
	else:
		var u := entity as Unit
		record_losses(u.team, killer_team, 1)
		_remove_entity(u)
		hud_dirty.emit()
	if entity.is_building() or entity.entity_id == "mcv" or entity.capacity > 0:
		check_elimination(entity.team, entity.position)

func record_losses(team: int, killer_team: int, count: int) -> void:
	team_state[team].stats.units_lost += count
	if team_state.has(killer_team) and not allied(killer_team, team):
		team_state[killer_team].stats.units_killed += count

func _forget_entity(ent: EntityBase) -> void:
	if ent.selected:
		if cursor_mode == CursorMode.AIRDROP and (ent.entity_id == "airstrip" or ent.entity_id == "airfield"):
			set_cursor_mode(CursorMode.NORMAL)
		ent.set_selected(false)
		selected_entities.erase(ent)
	for g in control_groups:
		var grp: Array = control_groups[g]
		if not grp.is_empty():
			grp.erase(ent)

func _remove_entity(ent: EntityBase) -> void:
	ent.is_alive = false
	_forget_entity(ent)
	_unregister_entity(ent)
	if ent.is_building():
		var b := ent as Building
		buildings.erase(b)
		for agent in _site_agents:
			if not is_instance_valid(agent) or not agent.is_alive: continue
			if agent.entity_id == "spy" or agent.can_capture: agent.cancel_site_orders(b)
			if b.entity_id == "tesla_coil" and agent.entity_id == "tesla_trooper": agent.cancel_charging(b)
		_ensure_primary(b.team, b.entity_id, b.faction)
		_recheck_production(b.team)
		battle_map.set_building_footprint(b.grid_origin, b.grid_size, false)
	else:
		var u := ent as Unit
		if u._aw_is_air_strike or u._is_cutter: fx.remove_sortie(u)
		if u.entity_id == "squid": u.target_entity = null
		if u.controlled_unit != null: u.release_control()
		if u.controller != null: u.controller.release_control()
		u.set_notify_local_transform(false)
		spatial.remove_unit(u)
		units.erase(u)
	if is_instance_valid(ent):
		ent.queue_free()

# -----------------------------------------------------------------------------
# Simulation Loop, Fog & Win/Loss
# -----------------------------------------------------------------------------
func request_support(point: Vector2) -> void:
	if spectating: return
	rally_ping = point
	rally_seconds = 15.0
	var sent := 0
	for t in commanders:
		if allied(0, t): sent += commanders[t]._tactical.send_support(point, _team_units_ref(t))
	status_message.emit(tr("BATTLE_PING") % sent, Color.AQUAMARINE)
	log_event(tr("BATTLE_PING") % sent, point, Color.AQUAMARINE)
	AudioSynth.play("move")
	tactical_overlay.queue_redraw()

func _process(delta: float) -> void:
	if _autosave.is_started() and not _autosave.is_alive(): finish_autosave()
	if match_ended or team_state.is_empty():
		return
	elapsed_time += delta
	animation_bounds = fx._visible_rect(105.0)
	animation_bounds.size.x -= RTSCamera.SIDEBAR_WIDTH / camera.zoom.x
	unit_layer.refresh()
	_ai_obs_cache.clear()
	report.sample(self)
	battle_map.advance_water_and_wind(elapsed_time)
	if elapsed_time >= _next_autosave and not _autosave.is_started():
		_next_autosave += AUTOSAVE_INTERVAL
		_start_autosave()
	if rally_seconds > 0.0:
		rally_seconds = maxf(0.0, rally_seconds - delta)
		tactical_overlay.queue_redraw()
	if not base_alerts.is_empty():
		for point in base_alerts.keys():
			if base_alerts[point].until <= elapsed_time: base_alerts.erase(point)
	if alert_ping_timer > 0.0:
		alert_ping_timer = maxf(0.0, alert_ping_timer - delta)
	if _alert_notify_cd > 0.0:
		_alert_notify_cd = maxf(0.0, _alert_notify_cd - delta)
	if rule_enabled("crates"): events.tick(delta)
	_tick_sabotage(delta)
	_process_queues(delta)
	_process_superweapons(delta)

	_fog_timer += delta
	if _fog_timer >= 0.16:
		_fog_timer = 0.0
		_update_fog()

	_victory_timer += delta
	if _victory_timer >= 0.65 or elapsed_time >= MATCH_LIMIT:
		_victory_timer = 0.0
		_check_harvesters()
		_check_win_loss()

	if cursor_mode != CursorMode.NORMAL or _box_selecting or not selected_entities.is_empty():
		tactical_overlay.queue_redraw()

func shroud_zones(observer: int) -> Array:
	var zones := []
	if fog_of_war.fog_enabled:
		for b in _fog_specials:
			if b.entity_id == "shroud_generator" and b.is_alive and not allied(observer, b.team) and b.is_powered():
				var s: int = b.sight_range
				zones.append({"cell": battle_map.world_to_cell(b.position), "sight": s, "r2": s * s})
	return zones

func _inside_shroud(pos: Vector2, zones: Array) -> bool:
	if zones.is_empty(): return false
	var cell := battle_map.world_to_cell(pos)
	for zone in zones:
		var r2: int = zone.r2 if zone.has("r2") else int(zone.sight) * int(zone.sight)
		if cell.distance_squared_to(zone.cell) <= r2: return true
	return false

func _update_fog() -> void:
	var satellite := false
	var zones := []
	var prev_warn_count := _sensor_warnings.size()
	_sensor_warnings.clear()
	var fog_on := fog_of_war.fog_enabled
	for b in _fog_specials:
		if not is_instance_valid(b) or not b.is_alive:
			continue
		var is_ally := allied(b.team, 0)
		if b.entity_id == "spy_satellite":
			if is_ally and not satellite and b.is_powered():
				satellite = true
		elif b.entity_id == "shroud_generator":
			if fog_on and not is_ally and b.is_powered():
				var s: int = b.sight_range
				zones.append({"cell": battle_map.world_to_cell(b.position), "sight": s, "r2": s * s})
		elif b.entity_id == "sensor":
			if is_ally:
				_sensor_warnings.merge(incoming_orders(b))
	if fog_on:
		fog_of_war.recompute_from_entities(buildings, units, self, satellite, zones)
	var has_zones := not zones.is_empty()
	for b in buildings:
		var is_ally := allied(b.team, 0)
		if is_ally:
			b.visible = true
			continue
		if not fog_on:
			b.visible = true
			continue
		b.visible = false
		if has_zones and not fog_of_war.is_cell_explored(battle_map.world_to_cell(b.position)) and _inside_shroud(b.position, zones):
			continue
		for dy in b.grid_size.y:
			if b.visible: break
			for dx in b.grid_size.x:
				if fog_of_war.is_cell_explored(b.grid_origin + Vector2i(dx, dy)):
					b.visible = true
					break
	if prev_warn_count > 0 or not _sensor_warnings.is_empty():
		tactical_overlay.queue_redraw()

func incoming_orders(sensor: Building) -> Dictionary:
	var warnings := {}
	if not sensor.is_alive or not sensor.is_powered(): return warnings
	var reach := float(sensor.sight_range * GameData.TILE_SIZE)
	var reach2 := reach * reach
	var tile2 := float(GameData.TILE_SIZE * GameData.TILE_SIZE)
	var spos := sensor.position
	for t: int in _units_by_team:
		if allied(sensor.team, t): continue
		for u: Unit in _units_by_team[t]:
			if not u.is_alive or u.returning: continue
			var goal: Vector2
			match u.order_mode:
				Unit.OrderMode.ATTACK_TARGET, Unit.OrderMode.CAPTURE_OR_REPAIR:
					if not is_instance_valid(u.target_entity) or not u.target_entity.is_alive or not allied(sensor.team, u.target_entity.team): continue
					goal = u.target_entity.position
				Unit.OrderMode.FOLLOW:
					if not is_instance_valid(u.leader) or not u.leader.is_alive or not allied(u.team, u.leader.team): continue
					goal = u.leader.position
				Unit.OrderMode.ATTACK_GROUND, Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.MOVE, Unit.OrderMode.PATROL:
					goal = u.target_pos
				_: continue
			if goal.distance_squared_to(spos) > reach2 or u.position.distance_squared_to(goal) < tile2: continue
			if u.hidden_from(sensor.team): continue
			var cell := battle_map.world_to_cell(goal)
			if not warnings.has(cell): warnings[cell] = goal.direction_to(u.position)
	return warnings

func remaining_bases(t: int) -> int:
	var count := _team_buildings_ref(t).size()
	if count > 0 or team_state[t].get("established", false) or not match_config.get("mobile_start", false):
		return count
	# A mobile start has no buildings until the first deployment.
	if count_unit_type(t, "mcv") > 0: return 1
	for carrier in _team_units_ref(t):
		for passenger in carrier.passengers:
			if passenger.id == "mcv": return 1
	return 0

func check_elimination(t: int, point: Vector2) -> void:
	if match_ended or t == GameData.Team.NEUTRAL or team_state[t].get("eliminated", false) or remaining_bases(t) > 0: return
	team_state[t].eliminated = true
	# Resolve temporary ownership before removing this commander's forces.
	for unit in units:
		if unit.parasite_team == t: Unit.UnitEffects.clear_parasite(unit)
		if unit.controller != null and (unit.team == t or unit.original_team == t):
			unit.controller.release_control()
	for unit in get_team_units(t): _remove_entity(unit)
	var commander := tr("SEAT_PLAYER") if t == 0 else tr("SEAT_AI") % t
	var message := tr("BATTLE_ELIMINATED") % [commander, team_state[t].country]
	var color: Color = GameData.COLORS[color_index(t)]
	commander_eliminated.emit(message, color)
	log_event(message, point, color)
	_update_fog()
	_check_win_loss()

static func score(stats: Dictionary) -> int:
	return MatchOutcome.score(stats)

func surviving_sides() -> Dictionary:
	return MatchOutcome.surviving_sides(self)

func leading_side(bases: Dictionary) -> int:
	return MatchOutcome.leading_side(self, bases)

func _check_win_loss() -> void:
	MatchOutcome.check_win_loss(self)

func _sum_alliance_stats(ally_with_player: bool) -> Dictionary:
	return MatchOutcome.sum_alliance_stats(self, ally_with_player)

func _build_summary(victory: bool) -> Dictionary:
	return MatchOutcome.build_summary(self, victory)

# -----------------------------------------------------------------------------
# Player Input, Selection & Command Delegation
# -----------------------------------------------------------------------------
func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_box_selecting = false
		_wall_start = Vector2i(-1, -1)
		_last_clicked_entity = null
		_last_select_key = -1
		if tactical_overlay != null:
			tactical_overlay.queue_redraw()

func select_power(id: String) -> void:
	commands.select_power(id)

func set_cursor_mode(mode: int) -> void:
	commands.set_cursor_mode(mode)

func handle_world_input(event: InputEvent) -> void:
	commands.handle_world_input(event)

func _handle_hotkey(ev: InputEventKey) -> void:
	commands.handle_hotkey(ev)

func command(kc: int) -> void:
	commands.command(kc)

func cycle_con_yard() -> Building:
	return commands.cycle_con_yard()

func select_combat_army() -> int:
	return commands.select_combat_army()

func cycle_harvester() -> Unit:
	return commands.cycle_harvester()

func dispatch_unit_repair(world_pos: Vector2, append := false) -> bool:
	return commands.dispatch_unit_repair(world_pos, append)

func _select_control_group(grp: int, additive := false) -> void:
	commands.select_control_group(grp, additive)

func _select_same_type(examples: Array, whole_map: bool) -> void:
	commands.select_same_type(examples, whole_map)

func battlefield_cursor(world_pos: Vector2) -> Control.CursorShape:
	return commands.battlefield_cursor(world_pos)

func issue_map_target(world_pos: Vector2, append: bool) -> bool:
	return commands.issue_map_target(world_pos, append)

func _on_left_press(mb: InputEventMouseButton) -> void:
	commands.on_left_press(mb)

func _battle_pixel(pixel: Vector2) -> Vector2:
	return commands.battle_pixel(pixel)

func _wall_line(end: Vector2i) -> Array:
	return commands.wall_line(end)

func _place_wall_segment(t: int, line: Array) -> void:
	commands.place_wall_segment(t, line)

func _on_left_release(mb: InputEventMouseButton) -> void:
	commands.on_left_release(mb)

func handle_click(world_pos: Vector2, shift_held := false, orders_only := false) -> void:
	commands.handle_click(world_pos, shift_held, orders_only)

func _handle_box_select(shift_held: bool) -> void:
	commands.handle_box_select(shift_held)

func cancel_action() -> void:
	commands.cancel_action()

func issue_force_fire_order(world_pos: Vector2, append := false) -> void:
	commands.issue_force_fire_order(world_pos, append)

func _order_feedback(point: Vector2, total: int, issued: int, blocked := 0, full := 0, hostile := false) -> void:
	commands.order_feedback(point, total, issued, blocked, full, hostile)

func _follow_order(leader: Unit, append: bool) -> void:
	commands.follow_order(leader, append)

func _try_order(world_pos: Vector2, clicked: EntityBase, append: bool) -> bool:
	return commands.try_order(world_pos, clicked, append)

func _formation_order(squad: Array[Unit], center: Vector2, mode: int, append: bool) -> void:
	commands.formation_order(squad, center, mode, append)

func _pick_entity_at(world_pos: Vector2) -> EntityBase:
	return commands.pick_entity_at(world_pos)

func _pick_building_at(world_pos: Vector2, filter_team: int) -> Building:
	return commands.pick_building_at(world_pos, filter_team)

func _clear_selection() -> void:
	commands.clear_selection()

func _add_to_selection(e: EntityBase) -> void:
	commands.add_to_selection(e)

func _get_selected_units() -> Array[Unit]:
	return commands.get_selected_units()

func _get_placement_origin(world_pos: Vector2, b_id: String) -> Vector2i:
	return commands.get_placement_origin(world_pos, b_id)

func scatter_selected_units() -> int:
	return commands.scatter_selected_units()
