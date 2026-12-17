class_name BattleWorld
extends Node2D
## Core RTS match simulation, selection, orders, production queues, power, and win/loss controller.

signal hud_dirty
signal match_finished(victory: bool, stats: Dictionary)
signal status_message(text: String, color: Color)
signal pause_requested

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
}

var events := preload("res://scripts/world/field_events.gd").new()
var battle_map: BattleMap
var fog_of_war: FogOfWar
var fx: ProjectileFX
var camera: RTSCamera
var commanders: Dictionary = {}
var ai_commander: SkirmishAI:
	get: return commanders[1]
var spawn_points: Array[Vector2i] = []

var buildings_layer: Node2D
var units_layer: Node2D
var tactical_overlay: Node2D

var buildings: Array[Building] = []
var units: Array[Unit] = []
const BUCKET_SIZE := 96.0
var _buckets := {}
var _max_unit_radius := 0.0
var selected_entities: Array[EntityBase] = []
var control_groups: Dictionary = {} # int (0..9) -> Array[EntityBase]

const FORMATIONS := ["方阵", "横队", "纵队", "保持队形"]
var formation := 0
var cursor_mode: int = CursorMode.NORMAL
var match_ended: bool = false
var elapsed_time: float = 0.0

# Team state dictionaries indexed by GameData.Team (0 = Player, 1 = Enemy)
var team_state: Dictionary = {}

# Input tracking
var _box_selecting: bool = false
var _box_start_screen: Vector2 = Vector2.ZERO
var _box_end_screen: Vector2 = Vector2.ZERO
var _last_click_time: int = 0
var _last_clicked_entity: EntityBase = null
var _last_select_key: int = -1
var _last_select_time: int = 0
var _hq_cycle_idx: int = 0
var _harv_cycle_idx: int = 0

var _fog_timer: float = 0.0
var _victory_timer: float = 0.0
var _low_power_warned: bool = false
var last_alert_pos: Vector2 = Vector2.ZERO
var alert_ping_timer: float = 0.0
var _alert_notify_cd: float = 0.0
var match_config: Dictionary
var _next_autosave: float
var load_error := ""
const AUTOSAVE_INTERVAL := 120.0

func _ready() -> void:
	battle_map = BattleMap.new()
	battle_map.z_index = 0
	battle_map.bridge_destroyed.connect(_on_bridge_destroyed)
	battle_map.bridge_repaired.connect(_on_bridge_repaired)
	add_child(battle_map)
	events.world = self
	events.z_index = 35
	add_child(events)

	buildings_layer = Node2D.new()
	buildings_layer.z_index = 10
	add_child(buildings_layer)

	units_layer = Node2D.new()
	units_layer.z_index = 20
	add_child(units_layer)

	fx = ProjectileFX.new()
	fx.z_index = 30
	fx.world_ref = self
	add_child(fx)

	fog_of_war = FogOfWar.new()
	fog_of_war.z_index = 40
	add_child(fog_of_war)

	tactical_overlay = Node2D.new()
	tactical_overlay.z_index = 50
	tactical_overlay.draw.connect(_draw_tactical_overlay)
	add_child(tactical_overlay)

	camera = RTSCamera.new()
	add_child(camera)

func start_match(config: Dictionary) -> void:
	_clear_world()
	match_ended = false
	elapsed_time = 0.0
	cursor_mode = CursorMode.NORMAL
	_low_power_warned = false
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

	events.reset(seed_val)
	battle_map.setup_map(map_id, seed_val)
	fog_of_war.set_fog_enabled(fog_on)
	camera.configure_bounds(battle_map.get_world_size())

	var seats: Array = config.get("seats", [{"faction":p_fac, "side":0, "spawn":0}, {"faction":e_fac, "side":1, "spawn":1}])
	spawn_points = battle_map.prepare_spawns(seats, seed_val)
	team_state.clear()
	for t in seats.size():
		team_state[t] = _make_team_state(seats[t].faction, start_credits)
		team_state[t].country = seats[t].get("country", GameData.COUNTRIES[seats[t].faction][0])
		team_state[t].side = int(seats[t].side)
		team_state[t].style = int(seats[t].get("style", 0))
	for t in team_state:
		_spawn_starting_base(t, get_team_faction(t), spawn_points[t])

	var sites := {"oil":Vector2i(26, 24), "hospital":Vector2i(56, 56), "depot":Vector2i(34, 61), "outpost":Vector2i(24, 57)}
	for id in sites:
		for offset in range(10):
			var c: Vector2i = sites[id] + Vector2i(offset, 0)
			if battle_map.is_buildable_tile(c) and battle_map.is_buildable_tile(c + Vector2i.ONE) and battle_map.is_buildable_tile(c + Vector2i.DOWN) and battle_map.is_buildable_tile(c + Vector2i.RIGHT):
				place_building(GameData.Team.NEUTRAL, id, c, true)
				break

	_setup_commanders(ai_diff)
	for t in team_state:
		_recompute_power(t)
	_update_fog()

	var p_hq := find_first_building(GameData.Team.PLAYER, "con_yard")
	if p_hq != null:
		camera.jump_to(p_hq.global_position)
	hud_dirty.emit()

# -----------------------------------------------------------------------------
# Save & Load Match State (JSON)
# -----------------------------------------------------------------------------
const SAVE_PATH: String = "user://saves/quicksave.json"

const AUTO_PATH := "user://saves/auto.json"
const SLOTS := {SAVE_PATH: "快速存档", "user://saves/1.json": "存档 1", "user://saves/2.json": "存档 2", "user://saves/3.json": "存档 3", AUTO_PATH: "自动存档"}
const Snapshot := preload("res://scripts/world/snapshot.gd")

func save_match(path: String = SAVE_PATH) -> bool:
	var dir_path: String = path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_path))

	var b_list: Array = []
	for b in buildings:
		if not is_instance_valid(b) or not b.is_alive:
			continue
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
	for u in units:
		if not is_instance_valid(u) or not u.is_alive:
			continue
		u_list.append({
			"id": u.entity_id,
			"team": u.team,
			"faction": u.faction,
			"x": u.global_position.x,
			"y": u.global_position.y,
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
	for c: Vector2i in battle_map.ore_amounts.keys():
		ore_list.append([c.x, c.y, battle_map.get_tile(c), int(battle_map.ore_amounts[c])])

	var br_list: Array = []
	for br in battle_map.bridges:
		br_list.append({"id": int(br["id"]), "hp": float(br["hp"]), "intact": bool(br["intact"])})

	var data := {
		"version": 2,
		"config": match_config,
		"snapshot": Marshalls.variant_to_base64(Snapshot.capture(self)),
		"map_id": battle_map.map_id,
		"seed": match_config.seed,
		"elapsed": elapsed_time,
		"fog_enabled": fog_of_war.fog_enabled,
		"fog_b64": Marshalls.raw_to_base64(fog_of_war.state),
		"cam_x": camera.position.x,
		"cam_y": camera.position.y,
		"cam_zoom": camera.zoom.x,
		"ai_diff": ai_commander.difficulty,
		"team_state": team_state,
		"ore": ore_list,
		"bridges": br_list,
		"buildings": b_list,
		"units": u_list,
	}

	var f := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "", true, true))
	f.flush()
	var ok := f.get_error() == OK
	f.close()
	if not ok or DirAccess.rename_absolute(path + ".tmp", path) != OK:
		DirAccess.remove_absolute(path + ".tmp")
		return false
	status_message.emit("战局已保存 · " + str(SLOTS.get(path, path.get_file())), Color(0.35, 0.95, 0.45))
	return true

func _known_roster(data: Dictionary, snapshot: Dictionary) -> bool:
	for building in data.buildings:
		if not GameData.BUILDINGS.has(building.id): return false
	for unit in data.units:
		if not GameData.UNITS.has(unit.id): return false
	for state in data.team_state.values():
		if not GameData.COUNTRIES.has(state.faction): return false
		if state.has("country") and state.country not in GameData.COUNTRIES[state.faction]: return false
		if state.ready_building != "":
			var ready: Dictionary = GameData.BUILDINGS.get(state.ready_building, {})
			if ready.get("tab") not in ["main", "defense"]: return false
			if state.has("ready_faction") and (not GameData.COUNTRIES.has(state.ready_faction) or ready.faction not in ["both", state.ready_faction]): return false
		for item in state.queues.building:
			if GameData.BUILDINGS.get(item.id, {}).get("tab") not in ["main", "defense"]: return false
		for track in ["infantry", "vehicle"]:
			for item in state.queues[track]:
				if GameData.UNITS.get(item.id, {}).get("tab") != track: return false
	for e in snapshot.get("entities", []):
		for passenger in e.passengers:
			if not GameData.UNITS.has(passenger.id): return false
	return true

static func is_skirmish_save(data: Dictionary) -> bool:
	# Older saves also carry a mode flag and a separate scripted-session state.
	var config: Dictionary = data.get("config", {})
	if config.get("mode", "skirmish") != "skirmish" or data.get("campaign", {}).get("active", false): return false
	var n: int = data.team_state.size()
	var seat_count: int = config.seats.size() if config.has("seats") else 2
	if n < 2 or n > GameData.Team.NEUTRAL or n != seat_count: return false
	for i in n:
		if not data.team_state.has(str(i)): return false
	return true

func load_match(path: String = SAVE_PATH) -> bool:
	load_error = "存档无法读取"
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
	if not data.has_all(["version", "map_id", "team_state", "units", "buildings", "seed"]) or int(data.version) not in [1, 2]:
		return false
	if not is_skirmish_save(data):
		load_error = "仅支持 1 名玩家与 1～7 名本地 AI 的遭遇战存档。"
		return false
	var snapshot: Dictionary = {}
	if data.version == 2:
		var saved = Marshalls.base64_to_variant(data.get("snapshot", ""))
		if not saved is Dictionary or not saved.has("entities") or saved.entities.size() != data.units.size() + data.buildings.size():
			return false
		snapshot = saved
	Snapshot.migrate(data, snapshot)
	if not _known_roster(data, snapshot):
		load_error = "存档中的单位、建筑或阵营与当前规则不兼容。原存档已保留。"
		return false
	load_error = ""

	_clear_world()
	match_ended = false
	elapsed_time = float(data.get("elapsed", 0.0))
	cursor_mode = CursorMode.NORMAL
	last_alert_pos = Vector2.ZERO
	alert_ping_timer = 0.0
	match_config = data.get("config", {"seed": data.seed, "map_id": data.map_id, "player_faction": data.team_state["0"].faction,
		"enemy_faction": data.team_state["1"].faction, "ai_difficulty": data.ai_diff, "fog_enabled": data.fog_enabled})
	match_config.erase("mode")
	match_config.erase("mission_id")
	_next_autosave = (floorf(elapsed_time / AUTOSAVE_INTERVAL) + 1.0) * AUTOSAVE_INTERVAL
	events.reset(int(data.seed))
	battle_map.setup_map(data.map_id, int(data.seed))
	spawn_points = battle_map.prepare_spawns(match_config.get("seats", [{"spawn":0}, {"spawn":1}]), int(data.seed))
	fog_of_war.set_fog_enabled(bool(data.get("fog_enabled", true)))
	camera.configure_bounds(battle_map.get_world_size())

	# Restore ore cells accurately
	for c: Vector2i in battle_map.ore_amounts.keys().duplicate():
		battle_map.set_tile(c, GameData.TileType.DIRT)
	for entry in data.get("ore", []):
		if entry is Array and entry.size() >= 4:
			var cell := Vector2i(int(entry[0]), int(entry[1]))
			battle_map.set_tile(cell, int(entry[2]))
			battle_map.ore_amounts[cell] = int(entry[3])

	# Restore bridge intact/broken state
	for br_st in data.get("bridges", []):
		var bid: int = int(br_st["id"])
		var br: Dictionary = battle_map.get_bridge_by_id(bid)
		if not br.is_empty():
			br["hp"] = float(br_st["hp"])
			var intact: bool = bool(br_st["intact"])
			br["intact"] = intact
			if not intact:
				for c: Vector2i in br["cells"]:
					battle_map.set_tile(c, GameData.TileType.WATER)
	if battle_map._shore_overlay != null:
		battle_map._shore_overlay.queue_redraw()

	# Restore team state
	var ts_raw: Dictionary = data.get("team_state", {})
	team_state.clear()
	for key in ts_raw:
		team_state[int(key)] = ts_raw[key]
		if not ts_raw[key].has("country"):
			team_state[int(key)].country = GameData.COUNTRIES[ts_raw[key].faction][0]

	# Restore buildings
	for bd in data.get("buildings", []):
		var t: int = int(bd["team"])
		var b := Building.new()
		b.setup(str(bd["id"]), t, str(bd["faction"]), Vector2i(int(bd["gx"]), int(bd["gy"])), self)
		b.max_hp = float(bd.get("max_hp", b.max_hp))
		b.hp = float(bd.get("hp", b.max_hp))
		b.vet_rank = int(bd.get("vet_rank", 0))
		b.xp = float(bd.get("xp", 0.0))
		b.is_primary = bool(bd.get("is_primary", false))
		b.is_repairing = bool(bd.get("is_repairing", false))
		b.rally_point = Vector2(float(bd.get("rx", b.position.x)), float(bd.get("ry", b.position.y)))
		b.died.connect(_on_entity_died)
		buildings_layer.add_child(b)
		buildings.append(b)
		battle_map.set_building_footprint(b.grid_origin, b.grid_size, true)

	# Restore units
	for ud in data.get("units", []):
		var t: int = int(ud["team"])
		var u := spawn_unit(t, str(ud["id"]), Vector2(float(ud["x"]), float(ud["y"])), ud["faction"])
		u.max_hp = float(ud.get("max_hp", u.max_hp))
		u.hp = float(ud.get("hp", u.max_hp))
		u.vet_rank = int(ud.get("vet_rank", 0))
		u.xp = float(ud.get("xp", 0.0))
		u.cargo = int(ud.get("cargo", 0))
		u.deployed = bool(ud.get("deployed", false))
		u.order_mode = int(ud.get("order_mode", Unit.OrderMode.IDLE))
		u.target_pos = Vector2(float(ud.get("tx", u.position.x)), float(ud.get("ty", u.position.y)))
		if snapshot.is_empty() and u.order_mode in [Unit.OrderMode.MOVE, Unit.OrderMode.ATTACK_MOVE]:
			u._request_path(u.target_pos)

	# Restore Fog
	var b64: String = str(data.get("fog_b64", ""))
	if b64 != "" and fog_of_war.fog_enabled:
		var raw_bytes: PackedByteArray = Marshalls.base64_to_raw(b64)
		if raw_bytes.size() == fog_of_war.state.size():
			fog_of_war.state = raw_bytes
			fog_of_war._sync_image()

	_setup_commanders(data.ai_diff)
	if not snapshot.is_empty():
		Snapshot.restore(self, snapshot)
	for t in team_state:
		if get_ready_building(t) != "" and not team_state[t].has("ready_faction"):
			team_state[t].ready_faction = production_faction(t, GameData.BUILDINGS[get_ready_building(t)])
		_recheck_production(t)
		_recompute_power(t)
	_update_fog()

	var z: float = clampf(float(data.get("cam_zoom", 1.0)), RTSCamera.MIN_ZOOM, RTSCamera.MAX_ZOOM)
	camera.zoom = Vector2(z, z)
	camera.jump_to(Vector2(float(data.get("cam_x", 500.0)), float(data.get("cam_y", 500.0))))
	hud_dirty.emit()
	status_message.emit("已读取存档，欢迎回到指挥部!", Color(0.45, 0.90, 1.0))
	return true

func _setup_commanders(diff: String) -> void:
	for t in team_state:
		if t == 0: continue
		var ai := SkirmishAI.new()
		add_child(ai)
		commanders[t] = ai
		ai.setup(self, t, get_team_faction(t), diff)

func allied(a: int, b: int) -> bool:
	if a == b: return true
	if not team_state.has(a) or not team_state.has(b): return false
	return team_state[a].get("side", a) == team_state[b].get("side", b)

func _make_team_state(fac: String, start_credits: int) -> Dictionary:
	return {
		"faction": fac,
		"credits": start_credits,
		"power_produced": 0,
		"power_consumed": 0,
		"queues": {
			"building": [],
			"infantry": [],
			"vehicle": [],
		},
		"ready_building": "",
		"superweapon_timer": GameData.SUPERWEAPON_COOLDOWN,
		"superweapon_ready": false,
		"support_timer": GameData.SUPPORT_COOLDOWN,
		"support_ready": false,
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
	formation = 0
	_box_selecting = false
	_last_clicked_entity = null
	_last_select_key = -1
	_hq_cycle_idx = 0
	_harv_cycle_idx = 0
	_fog_timer = 0.0
	_victory_timer = 0.0
	battle_map._ore_regen_timer = 0.0
	for ai in commanders.values():
		remove_child(ai)
		ai.queue_free()
	commanders.clear()
	if fx != null:
		fx.clear_all()
	for b in buildings:
		if is_instance_valid(b):
			b.queue_free()
	for u in units:
		if is_instance_valid(u):
			u.queue_free()
	buildings.clear()
	units.clear()
	_buckets.clear()
	_max_unit_radius = 0.0
	selected_entities.clear()
	control_groups.clear()

func _spawn_starting_base(t: int, fac: String, spawn_cell: Vector2i) -> void:
	var hq := place_building(t, "con_yard", spawn_cell - Vector2i(1, 1), true)
	var center: Vector2 = hq.global_position if hq != null else battle_map.cell_to_world(spawn_cell)
	var starter_inf: String = "gi" if fac == "allied" else "conscript"
	for i in range(3):
		var offset := Vector2(float(i - 1) * 28.0, 68.0 if t == GameData.Team.PLAYER else -68.0)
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

func add_credits(t: int, amount: int) -> void:
	if amount <= 0:
		return
	var final_amt: int = amount
	if commanders.has(t):
		final_amt = int(round(float(amount) * commanders[t].get_income_multiplier()))
	team_state[t]["credits"] = int(team_state[t]["credits"]) + final_amt
	team_state[t]["stats"]["credits_earned"] = int(team_state[t]["stats"]["credits_earned"]) + final_amt
	if t == GameData.Team.PLAYER:
		hud_dirty.emit()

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
	return int(team_state[t]["power_produced"])

func get_power_consumed(t: int) -> int:
	return int(team_state[t]["power_consumed"])

func has_sufficient_power(t: int) -> bool:
	return get_power_produced(t) >= get_power_consumed(t)

func is_radar_online(t: int) -> bool:
	return has_building_type(t, "radar") and has_sufficient_power(t)

func get_team_buildings(t: int) -> Array[Building]:
	var res: Array[Building] = []
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.team == t:
			res.append(b)
	return res

func get_team_units(t: int) -> Array[Unit]:
	var res: Array[Unit] = []
	for u in units:
		if is_instance_valid(u) and u.is_alive and u.team == t:
			res.append(u)
	return res

func has_building_type(t: int, b_id: String) -> bool:
	return count_building_type(t, b_id) > 0

func count_building_type(t: int, b_id: String, faction := "both") -> int:
	var c: int = 0
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.team == t and b.entity_id == b_id and (faction == "both" or b.faction == faction):
			c += 1
	return c

func count_unit_type(t: int, u_id: String) -> int:
	var c: int = 0
	for u in units:
		if is_instance_valid(u) and u.is_alive and u.team == t and u.entity_id == u_id:
			c += 1
	return c

func find_first_building(t: int, b_id: String) -> Building:
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.team == t and b.entity_id == b_id:
			return b
	return null

func find_primary_building(t: int, b_id: String, faction := "both") -> Building:
	var first: Building
	for b in buildings:
		if b.team != t or not b.is_alive or b.entity_id != b_id: continue
		if faction != "both" and b.faction != faction: continue
		if b.is_primary: return b
		if first == null: first = b
	return first

func find_nearest_refinery(t: int, from_pos: Vector2) -> Building:
	var best: Building = null
	var best_d: float = INF
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.team == t and b.entity_id == "refinery":
			var d: float = from_pos.distance_squared_to(b.global_position)
			if d < best_d:
				best_d = d
				best = b
	return best

func has_tech_requirements(t: int, reqs: Array) -> bool:
	for req_tag in reqs:
		var found: bool = false
		for b in buildings:
			if is_instance_valid(b) and b.is_alive and b.team == t:
				if b.entity_id == str(req_tag) or str(b.def_data.get("provides", "")) == str(req_tag):
					found = true
					break
		if not found:
			return false
	return true

func roster_allows(t: int, item: Dictionary) -> bool:
	if item.tab in ["neutral", "none"]: return false
	if item.has("country") and item.country != team_state[t].country: return false
	return item.faction in ["both", get_team_faction(t)] or find_primary_building(t, GameData.producer_for(item), item.faction) != null

func production_faction(t: int, item: Dictionary) -> String:
	if item.faction != "both": return item.faction
	# A shared icon represents a single variant until its batch is finished.
	if get_ready_building(t) == item.id and team_state[t].has("ready_faction"):
		return team_state[t].ready_faction
	for entry in get_queue(t, get_track_for_item(item.id)):
		if entry.id == item.id and entry.has("faction"): return entry.faction
	var source := find_primary_building(t, GameData.producer_for(item))
	return source.faction if source != null else get_team_faction(t)

func production_roster(t: int, tab: String) -> Dictionary:
	var catalog: Dictionary = GameData.BUILDINGS if tab in ["main", "defense"] else GameData.UNITS
	var roster := {}
	for item in catalog.values():
		if item.tab == tab and roster_allows(t, item):
			roster[item.id] = production_faction(t, item)
	return roster

func _has_production_access(t: int, item: Dictionary, origin: String) -> bool:
	if item.faction not in ["both", origin] or not roster_allows(t, item): return false
	return find_primary_building(t, GameData.producer_for(item), origin) != null and has_tech_requirements(t, item.requires)

func can_queue_item(t: int, item_id: String) -> bool:
	var d: Dictionary = GameData.BUILDINGS.get(item_id, GameData.UNITS.get(item_id, {}))
	if d.is_empty() or not _has_production_access(t, d, production_faction(t, d)): return false
	return item_id != "wing" or count_unit_type(t, item_id) + get_item_queue_count(t, item_id) < GameData.AIR_SLOTS * count_building_type(t, "airfield")

func _clear_ready_building(t: int) -> void:
	team_state[t].ready_building = ""
	team_state[t].erase("ready_faction")
	if t == GameData.Team.PLAYER and cursor_mode == CursorMode.PLACE_BUILDING:
		set_cursor_mode(CursorMode.NORMAL)

func _recheck_production(t: int) -> void:
	if t == GameData.Team.NEUTRAL: return
	var slots := GameData.AIR_SLOTS * count_building_type(t, "airfield") - count_unit_type(t, "wing")
	var refund := 0
	for track in ["building", "infantry", "vehicle"]:
		var q := get_queue(t, track)
		var catalog: Dictionary = GameData.BUILDINGS if track == "building" else GameData.UNITS
		var i := 0
		while i < q.size():
			var entry: Dictionary = q[i]
			var item: Dictionary = catalog[entry.id]
			if not entry.has("faction"): entry.faction = production_faction(t, item)
			if not _has_production_access(t, item, entry.faction) or (entry.id == "wing" and slots <= 0):
				refund += int(entry.paid)
				q.remove_at(i)
				continue
			if entry.id == "wing": slots -= 1
			i += 1
	var ready := get_ready_building(t)
	if ready != "" and find_primary_building(t, "con_yard", team_state[t].ready_faction) == null:
		refund += int(GameData.BUILDINGS[ready].cost)
		_clear_ready_building(t)
	if refund > 0: refund_credits(t, refund)

# -----------------------------------------------------------------------------
# Production Queues
# -----------------------------------------------------------------------------
func get_track_for_item(item_id: String) -> String:
	if GameData.BUILDINGS.has(item_id):
		return "building"
	elif GameData.UNITS.has(item_id):
		return str(GameData.UNITS[item_id]["tab"])
	return ""

func get_queue(t: int, track: String) -> Array:
	return team_state[t]["queues"][track]

func get_queue_size(t: int, track: String) -> int:
	return (team_state[t]["queues"][track] as Array).size()

func get_ready_building(t: int) -> String:
	return str(team_state[t]["ready_building"])

func get_item_queue_count(t: int, item_id: String) -> int:
	var track: String = get_track_for_item(item_id)
	if track == "":
		return 0
	var cnt: int = 0
	for entry: Dictionary in team_state[t]["queues"][track]:
		if entry["id"] == item_id:
			cnt += 1
	if track == "building" and get_ready_building(t) == item_id:
		cnt += 1
	return cnt

func get_active_queue_entry(t: int, track: String) -> Dictionary:
	var q: Array = team_state[t]["queues"][track]
	if q.is_empty():
		return {}
	return q[0]

func enqueue_item(t: int, item_id: String) -> bool:
	var track := get_track_for_item(item_id)
	if track == "": return false
	var q := get_queue(t, track)
	if not q.is_empty() and q[0].id == item_id and q[0].paused:
		q[0].paused = false
		if t == GameData.Team.PLAYER: hud_dirty.emit()
		return true
	if not can_queue_item(t, item_id): return false
	if track == "building":
		if get_ready_building(t) != "" or q.size() >= 1:
			return false
	else:
		if q.size() >= 12:
			return false
	var d: Dictionary = GameData.BUILDINGS[item_id] if GameData.BUILDINGS.has(item_id) else GameData.UNITS[item_id]
	q.append({
		"id": item_id,
		"faction": production_faction(t, d),
		"cost": int(d["cost"]),
		"paid": 0,
		"progress": 0.0,
		"duration": float(d["build_time"]),
		"paused": false,
	})
	if t == GameData.Team.PLAYER:
		AudioSynth.play("click")
		hud_dirty.emit()
	return true

func toggle_pause_or_cancel(t: int, item_id: String) -> void:
	var track: String = get_track_for_item(item_id)
	if track == "":
		return
	var q: Array = team_state[t]["queues"][track]
	if track == "building" and get_ready_building(t) == item_id:
		# Cancel ready building and refund full cost
		var refund: int = int(GameData.BUILDINGS[item_id]["cost"])
		_clear_ready_building(t)
		refund_credits(t, refund)
		if t == GameData.Team.PLAYER:
			AudioSynth.play("sell")
			hud_dirty.emit()
		return

	# Remove last matching entry in queue; if front entry and already paused -> cancel & refund paid!
	for i in range(q.size() - 1, -1, -1):
		var entry: Dictionary = q[i]
		if entry["id"] == item_id:
			if i == 0 and not bool(entry["paused"]) and float(entry["progress"]) > 0.01:
				entry["paused"] = true
			else:
				refund_credits(t, int(entry["paid"]))
				q.remove_at(i)
			if t == GameData.Team.PLAYER:
				AudioSynth.play("click")
				hud_dirty.emit()
			return

func cancel_queue(t: int, track: String) -> void:
	var q: Array = team_state[t]["queues"][track]
	for entry: Dictionary in q:
		refund_credits(t, int(entry["paid"]))
	q.clear()
	if track == "building" and get_ready_building(t) != "":
		var b_id: String = get_ready_building(t)
		refund_credits(t, int(GameData.BUILDINGS[b_id]["cost"]))
		_clear_ready_building(t)
	if t == GameData.Team.PLAYER:
		hud_dirty.emit()

func _process_queues(delta: float) -> void:
	for t in team_state:
		var power_mult: float = 1.0 if has_sufficient_power(t) else 0.45

		var bq := get_queue(t, "building")
		if not bq.is_empty():
			var cy_count := maxi(1, count_building_type(t, "con_yard", bq[0].faction))
			var cy_mult: float = minf(2.0, 1.0 + float(cy_count - 1) * 0.25) * power_mult
			if _advance_queue_entry(t, bq[0], delta * cy_mult):
				var built: Dictionary = bq.pop_front()
				team_state[t].ready_building = built.id
				team_state[t].ready_faction = built.faction
				if t == GameData.Team.PLAYER:
					AudioSynth.play("ready")
					status_message.emit("建造完成: %s (点击图标放置在地图上)" % GameData.faction_item(GameData.BUILDINGS[built.id], built.faction, team_state[t].country).name, Color(0.35, 0.95, 0.45))
					hud_dirty.emit()

		for track in ["infantry", "vehicle"]:
			var q := get_queue(t, track)
			if q.is_empty(): continue
			var entry: Dictionary = q[0]
			var producer := GameData.producer_for(GameData.UNITS[entry.id])
			var fac_count := maxi(1, count_building_type(t, producer, entry.faction))
			var speed_mult: float = minf(2.0, 1.0 + float(fac_count - 1) * 0.25) * power_mult
			if _advance_queue_entry(t, entry, delta * speed_mult):
				q.remove_at(0)
				_spawn_produced_unit(t, entry.id, find_primary_building(t, producer, entry.faction))
				if t == GameData.Team.PLAYER:
					AudioSynth.play("ready")
					hud_dirty.emit()

func _advance_queue_entry(t: int, entry: Dictionary, eff_delta: float) -> bool:
	if bool(entry["paused"]):
		return false
	var dur: float = maxf(0.5, float(entry["duration"]))
	var total_cost: int = int(entry["cost"])
	var prev_prog: float = float(entry["progress"])
	var next_prog: float = minf(1.0, prev_prog + eff_delta / dur)
	var desired_paid: int = int(floor(next_prog * float(total_cost)))
	var paid: int = int(entry["paid"])
	var owed: int = desired_paid - paid
	if owed > 0:
		var avail: int = get_credits(t)
		if avail <= 0:
			return false
		if avail < owed:
			team_state[t]["credits"] = 0
			entry["paid"] = paid + avail
			entry["progress"] = float(paid + avail) / total_cost
			if t == GameData.Team.PLAYER:
				hud_dirty.emit()
			return false
		team_state[t]["credits"] = avail - owed
		entry["paid"] = desired_paid
		if t == GameData.Team.PLAYER:
			hud_dirty.emit()
	entry["progress"] = next_prog
	return next_prog >= 1.0

func _spawn_produced_unit(t: int, u_id: String, fac_b: Building) -> void:
	var prod_b_id := fac_b.entity_id
	var exit_pos: Vector2 = fac_b.global_position + Vector2(0.0, fac_b.get_pixel_half_size().y + 20.0)
	var exit_cell: Vector2i = battle_map.find_nearest_walkable(battle_map.world_to_cell(exit_pos), 5)
	if prod_b_id == "dock": exit_cell = battle_map.water_exit(fac_b.grid_origin)
	var spawn_world: Vector2 = fac_b.position if prod_b_id == "airfield" else battle_map.cell_to_world(exit_cell)
	var u: Unit = spawn_unit(t, u_id, spawn_world, fac_b.faction)
	if u != null:
		team_state[t]["stats"]["units_built"] = int(team_state[t]["stats"]["units_built"]) + 1
		if u.can_harvest or fac_b.rally_point == fac_b.position: return
		var rally := fac_b.rally_point
		if prod_b_id == "dock" and not battle_map.water_passable(battle_map.world_to_cell(rally), u.entity_id == "ferry"): return
		if prod_b_id in ["barracks", "war_factory"]:
			rally += Vector2(randf_range(-24.0, 24.0), randf_range(-24.0, 24.0))
		u.order_move(rally)

# -----------------------------------------------------------------------------
# Building Placement, Selling, Repairing & Unit Spawning
# -----------------------------------------------------------------------------
func can_place_building(t: int, b_id: String, origin: Vector2i) -> bool:
	if b_id == "dock" and battle_map.water_exit(origin).x < 0: return false
	var def: Dictionary = GameData.get_building_def(b_id)
	if def.is_empty():
		return false
	var sz: Vector2i = def["size"]
	for dy in range(sz.y):
		for dx in range(sz.x):
			var c := origin + Vector2i(dx, dy)
			if not battle_map.is_buildable_tile(c):
				return false
			# Avoid overlapping units
			var cell_center: Vector2 = battle_map.cell_to_world(c)
			for u in nearby_units(cell_center, _max_unit_radius + 14.0):
				if is_instance_valid(u) and u.is_alive and not u.is_air and u.global_position.distance_to(cell_center) < (u.radius + 14.0):
					return false

	# Must be within build radius of at least one friendly building (except initial spawn)
	var center_world := Vector2(origin.x * GameData.TILE_SIZE + sz.x * 16.0, origin.y * GameData.TILE_SIZE + sz.y * 16.0)
	var max_dist: float = float(GameData.BUILD_RADIUS_TILES * GameData.TILE_SIZE)
	var team_bs: Array[Building] = get_team_buildings(t)
	if team_bs.is_empty():
		return true
	for b in team_bs:
		if b.entity_id != "outpost" and b.global_position.distance_to(center_world) <= max_dist:
			return true
	return false

func place_building(t: int, b_id: String, origin: Vector2i, is_free_spawn: bool = false, origin_faction := "") -> Building:
	if not is_free_spawn:
		if get_ready_building(t) != b_id or not can_place_building(t, b_id, origin): return null
		origin_faction = team_state[t].ready_faction
	elif origin_faction.is_empty():
		origin_faction = get_team_faction(t)
	var b := Building.new()
	b.setup(b_id, t, origin_faction, origin, self)
	b.died.connect(_on_entity_died)
	buildings_layer.add_child(b)
	buildings.append(b)
	battle_map.set_building_footprint(origin, b.grid_size, true)

	if not is_free_spawn:
		team_state[t]["stats"]["buildings_built"] = int(team_state[t]["stats"]["buildings_built"]) + 1
		_clear_ready_building(t)
		if t == GameData.Team.PLAYER:
			AudioSynth.play("place")

	# Auto-set primary if first of its kind
	if b_id in ["con_yard", "barracks", "war_factory", "dock", "airfield"] and count_building_type(t, b_id) == 1:
		b.is_primary = true

	# Ore Refinery includes a complimentary Harvester!
	if bool(b.def_data.get("spawns_harvester", false)):
		var h_cell: Vector2i = battle_map.find_nearest_walkable(origin + Vector2i(1, b.grid_size.y), 5)
		spawn_unit(t, "harvester", battle_map.cell_to_world(h_cell), b.faction)

	_recompute_power(t)
	_update_fog()
	if t == GameData.Team.PLAYER:
		hud_dirty.emit()
	return b

func can_deploy_at(center_cell: Vector2i, ignore_unit: Unit = null) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var c := center_cell + Vector2i(dx, dy)
			if not battle_map.is_buildable_tile(c): return false
			var cell_center: Vector2 = battle_map.cell_to_world(c)
			for u in nearby_units(cell_center, _max_unit_radius + 14.0):
				if is_instance_valid(u) and u.is_alive and u != ignore_unit and not u.is_air and u.global_position.distance_to(cell_center) < (u.radius + 14.0):
					return false
	return true

func deploy_mcv(mcv: Unit) -> bool:
	if mcv == null or not mcv.is_alive or mcv.entity_id != "mcv":
		return false
	var center_cell := battle_map.world_to_cell(mcv.global_position)
	if not can_deploy_at(center_cell, mcv):
		if mcv.team == GameData.Team.PLAYER:
			status_message.emit("无法展开基地车: 周围地形不平坦或被占用!", Color(1.0, 0.45, 0.25))
		return false
	var origin := center_cell - Vector2i.ONE
	var t: int = mcv.team
	_remove_entity(mcv)
	var yard := place_building(t, "con_yard", origin, true, mcv.faction)
	yard.hp = yard.max_hp * mcv.get_hp_ratio()
	if t == GameData.Team.PLAYER:
		AudioSynth.play("place")
	return true

func sell_building(b: Building) -> void:
	if b == null or not b.is_alive or b.def_data.tab == "neutral": return
	EntityBase.Logistics.unload(b)
	if not b.passengers.is_empty(): return
	var refund: int = int(round(float(b.cost) * 0.5 * maxf(0.25, b.get_hp_ratio())))
	var t: int = b.team
	refund_credits(t, refund)
	fx.spawn_popup(b.global_position, "+$" + str(refund), Color(0.98, 0.85, 0.22))
	if t == GameData.Team.PLAYER:
		AudioSynth.play("sell")
	_remove_entity(b)
	_recompute_power(t)
	_update_fog()
	hud_dirty.emit()

func _ensure_primary(t: int, b_id: String, preferred_faction := "") -> void:
	if t == GameData.Team.NEUTRAL or b_id not in ["con_yard", "barracks", "war_factory", "dock", "airfield"]:
		return
	var fallback: Building = null
	for b in buildings:
		if not is_instance_valid(b) or not b.is_alive or b.team != t or b.entity_id != b_id:
			continue
		if b.is_primary:
			return
		if fallback == null or (preferred_faction != "" and b.faction == preferred_faction and fallback.faction != preferred_faction):
			fallback = b
	if fallback != null:
		fallback.is_primary = true
		fallback.queue_redraw()

func capture_building(b: Building, new_team: int) -> void:
	var old_team: int = b.team
	var stolen_tech: bool = b.faction != get_team_faction(new_team) and b.entity_id in ["con_yard", "barracks", "war_factory", "airfield", "dock"]
	EntityBase.Logistics.unload(b)
	b.capture_by(new_team)
	_ensure_primary(old_team, b.entity_id, b.faction)
	_ensure_primary(new_team, b.entity_id, b.faction)
	_recheck_production(old_team)
	if old_team == GameData.Team.PLAYER:
		_forget_entity(b)
	_recompute_power(old_team)
	_recompute_power(new_team)
	_update_fog()
	if stolen_tech and new_team == GameData.Team.PLAYER:
		status_message.emit("已接管%s，可使用该设施的生产选项。" % b.display_name, Color(1.0, 0.85, 0.25))
	hud_dirty.emit()

func spawn_unit(t: int, u_id: String, pos: Vector2, origin_faction := "") -> Unit:
	var u := Unit.new()
	var faction: String = GameData.UNITS[u_id].faction
	if faction == "both": faction = get_team_faction(t) if origin_faction.is_empty() else origin_faction
	u.setup(u_id, t, faction, pos, self)
	u.died.connect(_on_entity_died)
	units_layer.add_child(u)
	u._scan_timer = (units.size() % 8) * 0.03125
	units.append(u)
	_max_unit_radius = maxf(_max_unit_radius, u.radius)
	index_unit(u)
	u.set_notify_local_transform(true)
	if u_id == "kirov" and t == GameData.Team.PLAYER:
		status_message.emit("基洛夫空艇已出厂 · Kirov Reporting!", Color(1.0, 0.45, 0.28))
	return u

func _recompute_power(t: int) -> void:
	if t == GameData.Team.NEUTRAL: return
	var prod: int = 0
	var cons: int = 0
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.team == t:
			if b.power_delta >= 0:
				prod += b.power_delta
			else:
				cons += -b.power_delta
	team_state[t]["power_produced"] = prod
	team_state[t]["power_consumed"] = cons

	if t == GameData.Team.PLAYER:
		var sufficient: bool = prod >= cons
		if not sufficient and not _low_power_warned:
			_low_power_warned = true
			AudioSynth.play("low_power")
			status_message.emit("电力不足! 建造速度降低且高级防御/雷达已停机!", Color(1.0, 0.35, 0.25))
		elif sufficient:
			_low_power_warned = false

		var radar_on: bool = is_radar_online(t)
		if radar_on and not bool(team_state[t]["radar_was_online"]):
			AudioSynth.play("radar_on")
			status_message.emit("雷达系统已上线!", Color(0.35, 0.90, 1.0))
		team_state[t]["radar_was_online"] = radar_on

# -----------------------------------------------------------------------------
# Superweapons
# -----------------------------------------------------------------------------
func _resolve_special_building(t: int, primary_id: String, alt_id: String) -> String:
	if has_building_type(t, primary_id):
		return primary_id
	if has_building_type(t, alt_id):
		return alt_id
	return ""

func get_superweapon_info(t: int) -> Dictionary:
	var native_id: String = "weather_controller" if get_team_faction(t) == "allied" else "nuclear_silo"
	var alt_id: String = "nuclear_silo" if native_id == "weather_controller" else "weather_controller"
	var resolved: String = _resolve_special_building(t, native_id, alt_id)
	var sw_id: String = resolved if resolved != "" else native_id
	var has_sw: bool = resolved != ""
	return {
		"exists": has_sw,
		"id": sw_id,
		"type": "weather_storm" if sw_id == "weather_controller" else "nuke",
		"name": "闪电风暴" if sw_id == "weather_controller" else "战术核弹",
		"ready": has_sw and bool(team_state[t]["superweapon_ready"]),
		"timer": float(team_state[t]["superweapon_timer"]),
	}

func get_ready_superweapon(t: int) -> String:
	var info := get_superweapon_info(t)
	if bool(info["ready"]):
		return str(info["type"])
	return ""

func fire_superweapon(t: int, target_pos: Vector2) -> bool:
	var info := get_superweapon_info(t)
	if not bool(info["ready"]):
		return false
	team_state[t]["superweapon_ready"] = false
	team_state[t]["superweapon_timer"] = GameData.SUPERWEAPON_COOLDOWN
	var sw_type: String = str(info["type"])
	if sw_type == "nuke":
		fx.launch_nuke(target_pos, t)
	else:
		fx.launch_weather_storm(target_pos, t)
	if fog_of_war.fog_enabled:
		fog_of_war.reveal_circle(battle_map.world_to_cell(target_pos), 7)
	if t == GameData.Team.PLAYER:
		cursor_mode = CursorMode.NORMAL
		hud_dirty.emit()
	return true

func get_support_info(t: int) -> Dictionary:
	var native_id: String = "chronosphere" if get_team_faction(t) == "allied" else "iron_curtain"
	var alt_id: String = "iron_curtain" if native_id == "chronosphere" else "chronosphere"
	var resolved: String = _resolve_special_building(t, native_id, alt_id)
	var sup_id: String = resolved if resolved != "" else native_id
	var has_sup: bool = resolved != ""
	return {
		"exists": has_sup,
		"id": sup_id,
		"type": "chrono_warp" if sup_id == "chronosphere" else "iron_curtain",
		"name": "时空传送" if sup_id == "chronosphere" else "铁幕护盾",
		"ready": has_sup and bool(team_state[t].get("support_ready", false)),
		"timer": float(team_state[t].get("support_timer", GameData.SUPPORT_COOLDOWN)),
	}

func fire_support_power(t: int, target_pos: Vector2) -> bool:
	var info := get_support_info(t)
	if not bool(info["ready"]):
		return false
	team_state[t]["support_ready"] = false
	team_state[t]["support_timer"] = GameData.SUPPORT_COOLDOWN
	var sup_type: String = str(info["type"])

	if sup_type == "chrono_warp":
		var candidates: Array[Unit] = []
		if t == GameData.Team.PLAYER:
			candidates = _get_selected_units().filter(func(u): return u.entity_id not in ["cutter", "wing"])
		else:
			var pool := get_team_units(t)
			for u in pool:
				if not u.can_harvest and u.entity_id not in ["mcv", "cutter", "wing"]:
					candidates.append(u)
		var max_count: int = mini(8, candidates.size())
		if max_count == 0:
			if t == GameData.Team.PLAYER:
				status_message.emit("时空传送就绪，但没有可传送的战斗部队!", Color(0.55, 0.85, 1.0))
			team_state[t]["support_ready"] = true
			team_state[t]["support_timer"] = 0.0
			return false
		var destinations: Array = []
		for i in range(max_count):
			var u: Unit = candidates[i]
			var angle: float = float(i) * TAU / float(max_count)
			var desired := target_pos + Vector2.from_angle(angle) * (0.0 if i == 0 else 36.0)
			var dest: Vector2 = desired
			var valid := true
			if not u.is_air and u.entity_id != "ferry":
				var c := battle_map.find_nearest_walkable(battle_map.world_to_cell(desired), 5)
				if not battle_map.is_walkable_tile(c):
					valid = false
				else:
					dest = battle_map.cell_to_world(c)
			elif u.entity_id == "ferry":
				var fc := battle_map.world_to_cell(desired)
				if not battle_map.water_passable(fc, true):
					var c := battle_map.find_nearest_walkable(fc, 5)
					if not battle_map.is_walkable_tile(c):
						valid = false
					else:
						dest = battle_map.cell_to_world(c)
			if valid:
				destinations.append({"unit": u, "dest": dest})
		if destinations.is_empty():
			if t == GameData.Team.PLAYER:
				status_message.emit("目标区域无法着陆，超时空传送已取消!", Color(1.0, 0.55, 0.25))
			team_state[t]["support_ready"] = true
			team_state[t]["support_timer"] = 0.0
			return false
		for entry in destinations:
			var u: Unit = entry.unit
			var dest: Vector2 = entry.dest
			fx.spawn_beam(u.global_position, dest, Color(0.40, 0.92, 1.0), 3.2)
			u.position = dest
			u.path.clear()
			u.order_mode = Unit.OrderMode.IDLE
		fx.spawn_popup(target_pos, "超时空传送!", Color(0.45, 0.94, 1.0))
		AudioSynth.play("prism", 1.0)
	else:
		# Iron Curtain 14s invulnerability in 140px radius
		var rad2: float = 140.0 * 140.0
		for u in get_team_units(t):
			if not u.is_infantry and u.global_position.distance_squared_to(target_pos) <= rad2:
				u.iron_curtain_timer = 14.0
				u.queue_redraw()
		for b in get_team_buildings(t):
			if b.global_position.distance_squared_to(target_pos) <= rad2 + b.radius * b.radius:
				b.iron_curtain_timer = 14.0
				b.queue_redraw()
		fx.spawn_popup(target_pos, "铁幕护盾激活 (14秒无敌)!", Color(1.0, 0.36, 0.30))
		AudioSynth.play("tesla", 1.0)

	if t == GameData.Team.PLAYER:
		cursor_mode = CursorMode.NORMAL
		hud_dirty.emit()
	return true

func _process_superweapons(delta: float) -> void:
	for t in team_state:
		var sw_native: String = "weather_controller" if get_team_faction(t) == "allied" else "nuclear_silo"
		var sw_alt: String = "nuclear_silo" if sw_native == "weather_controller" else "weather_controller"
		var sw_id: String = _resolve_special_building(t, sw_native, sw_alt)
		if sw_id == "":
			team_state[t]["superweapon_timer"] = GameData.SUPERWEAPON_COOLDOWN
			team_state[t]["superweapon_ready"] = false
		elif not bool(team_state[t]["superweapon_ready"]) and has_sufficient_power(t):
			var rem: float = float(team_state[t]["superweapon_timer"]) - delta
			if rem <= 0.0:
				team_state[t]["superweapon_timer"] = 0.0
				team_state[t]["superweapon_ready"] = true
				if t == GameData.Team.PLAYER:
					AudioSynth.play("ready")
					status_message.emit("超级武器充能完毕! 点击超武按钮选择打击目标!", Color(1.0, 0.85, 0.25))
					hud_dirty.emit()
			else:
				team_state[t]["superweapon_timer"] = rem

		var sup_native: String = "chronosphere" if get_team_faction(t) == "allied" else "iron_curtain"
		var sup_alt: String = "iron_curtain" if sup_native == "chronosphere" else "chronosphere"
		var sup_id: String = _resolve_special_building(t, sup_native, sup_alt)
		if sup_id == "":
			team_state[t]["support_timer"] = GameData.SUPPORT_COOLDOWN
			team_state[t]["support_ready"] = false
		elif not bool(team_state[t].get("support_ready", false)) and has_sufficient_power(t):
			var srem: float = float(team_state[t].get("support_timer", GameData.SUPPORT_COOLDOWN)) - delta
			if srem <= 0.0:
				team_state[t]["support_timer"] = 0.0
				team_state[t]["support_ready"] = true
				if t == GameData.Team.PLAYER:
					AudioSynth.play("ready")
					status_message.emit("战术支援超武充能完毕!", Color(0.45, 0.92, 1.0))
					hud_dirty.emit()
			else:
				team_state[t]["support_timer"] = srem

# -----------------------------------------------------------------------------
# Combat, Targeting, Separation & Damage
# -----------------------------------------------------------------------------
func spotted(target: EntityBase, observer: int) -> bool:
	if target is Unit and target.cloaked and not has_nearby_detector(target.position, observer, 105.0):
		return false
	if not fog_of_war.fog_enabled: return true
	if allied(observer, 0): return fog_of_war.is_world_visible(target.position)
	return target in commanders[observer]._contacts

func find_best_target(from_pos: Vector2, max_range: float, my_team: int, prefer_units: bool, weapon: Dictionary = {}) -> EntityBase:
	var best: EntityBase = null
	var best_score: float = INF
	var r2: float = max_range * max_range
	var min_range: float = float(weapon.get("min_range", 0.0))
	var min_r2: float = min_range * min_range
	var can_hit_air: bool = bool(weapon.get("can_hit_air", false))
	var air_only: bool = bool(weapon.get("air_only", false))

	for u in nearby_units(from_pos, max_range):
		var d2 := from_pos.distance_squared_to(u.global_position)
		if d2 > r2 or (min_range > 0.0 and d2 < min_r2) or not u.is_alive or allied(u.team, my_team):
			continue
		if u.is_air and not can_hit_air:
			continue
		if not u.is_air and air_only:
			continue
		if spotted(u, my_team):
			var sc: float = d2 * (0.75 if prefer_units else 0.90)
			if bool(weapon.get("prefer_vehicles", false)) and u is Unit and (u as Unit).can_be_infested_by(my_team):
				sc *= 0.25
			if sc < best_score:
				best_score = sc
				best = u

	if air_only:
		return best

	for b in buildings:
		if not is_instance_valid(b) or not b.is_alive or b.team == GameData.Team.NEUTRAL or allied(b.team, my_team):
			continue
		var center_dist: float = from_pos.distance_to(b.global_position)
		var dist: float = center_dist - b.radius
		if dist <= max_range and (min_range <= 0.0 or center_dist >= min_range) and spotted(b, my_team):
			var sc: float = dist * dist * (1.25 if prefer_units else 1.0)
			if sc < best_score:
				best_score = sc
				best = b
	return best

func has_nearby_detector(pos: Vector2, observer_team: int, detect_range: float) -> bool:
	var r2: float = detect_range * detect_range
	for u in nearby_units(pos, detect_range):
		if is_instance_valid(u) and u.is_alive and allied(u.team, observer_team):
			if u.global_position.distance_squared_to(pos) <= r2:
				return true
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and allied(b.team, observer_team):
			if b.global_position.distance_squared_to(pos) <= r2:
				return true
	return false

func get_nearby_prism_towers(source_tower: Building, link_range: float) -> Array[Building]:
	var res: Array[Building] = []
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b != source_tower and b.team == source_tower.team:
			if b.entity_id == "prism_tower" and b.is_powered():
				if b.global_position.distance_to(source_tower.global_position) <= link_range:
					res.append(b)
	return res

func _play_weapon_audio(proj_type: String, attacker: EntityBase, muzzle_pos: Vector2) -> void:
	var audible: bool = attacker.team == GameData.Team.PLAYER or fog_of_war.is_world_visible(muzzle_pos)
	if not audible:
		return
	if proj_type == "bullet":
		AudioSynth.play("bullet", -6.0)
	elif proj_type == "rocket" or proj_type == "v3_missile":
		AudioSynth.play("rocket", -3.0)
	elif proj_type == "prism" or proj_type == "heat_ray":
		AudioSynth.play("prism", -2.0)
	elif proj_type == "tesla":
		AudioSynth.play("tesla", -2.0)
	else:
		AudioSynth.play("cannon", -3.0)

func fire_weapon(attacker: EntityBase, target: EntityBase, weapon: Dictionary, muzzle_pos: Vector2, dmg_override: float = -1.0) -> void:
	if attacker == null or target == null or not target.is_alive:
		return
	var dmg: float = dmg_override if dmg_override > 0.0 else float(weapon.get("damage", 20.0))
	var dmg_type: String = str(weapon.get("damage_type", "cannon"))
	var proj_type: String = str(weapon.get("proj_type", "shell"))
	var splash: float = float(weapon.get("splash", 0.0))

	_play_weapon_audio(proj_type, attacker, muzzle_pos)

	# Instant beam / lightning weapons
	if proj_type == "prism" or proj_type == "heat_ray" or proj_type == "chrono_beam":
		var beam_col := Color(0.55, 0.94, 1.0) if proj_type == "prism" else (Color(0.35, 0.95, 1.0) if proj_type == "chrono_beam" else Color(1.0, 0.55, 0.18))
		fx.spawn_beam(muzzle_pos, target.global_position, beam_col, 3.0)
		if proj_type == "chrono_beam":
			target.chrono_slow_timer = 2.4
		if splash > 1.0:
			apply_area_damage(target.global_position, splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)))
		else:
			target.take_damage(dmg, dmg_type, attacker.team, attacker)
		# Prism Tank chain splits!
		var splits: int = int(weapon.get("chain_splits", 0))
		if splits > 0:
			var count: int = 0
			for u in units:
				if count >= splits:
					break
				if is_instance_valid(u) and u.is_alive and not allied(u.team, attacker.team) and u != target:
					if u.is_air and not bool(weapon.get("can_hit_air", false)):
						continue
					if u.global_position.distance_to(target.global_position) <= 110.0:
						fx.spawn_beam(target.global_position, u.global_position, Color(0.65, 0.96, 1.0), 1.8)
						u.take_damage(dmg * 0.50, dmg_type, attacker.team, attacker)
						count += 1
		return
	elif proj_type == "tesla":
		fx.spawn_tesla_arc(muzzle_pos, target.global_position, 3.0)
		if splash > 1.0:
			apply_area_damage(target.global_position, splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)))
		else:
			target.take_damage(dmg, dmg_type, attacker.team, attacker)
		return
	elif proj_type == "dual_shell":
		var perp := Vector2.RIGHT.rotated(muzzle_pos.angle_to_point(target.global_position)).orthogonal() * 5.0
		fx.spawn_projectile(muzzle_pos + perp, target, target.global_position + perp, weapon, attacker.team, dmg * 0.55, attacker)
		fx.spawn_projectile(muzzle_pos - perp, target, target.global_position - perp, weapon, attacker.team, dmg * 0.55, attacker)
		return

	fx.spawn_projectile(muzzle_pos, target, target.global_position, weapon, attacker.team, dmg, attacker)

func fire_weapon_at_pos(attacker: EntityBase, target_pos: Vector2, weapon: Dictionary, muzzle_pos: Vector2, dmg_override: float = -1.0) -> void:
	if attacker == null or not attacker.is_alive:
		return
	var dmg: float = dmg_override if dmg_override > 0.0 else float(weapon.get("damage", 20.0))
	var dmg_type: String = str(weapon.get("damage_type", "cannon"))
	var proj_type: String = str(weapon.get("proj_type", "shell"))
	var splash: float = float(weapon.get("splash", 0.0))
	var eff_splash: float = maxf(splash, 18.0)

	_play_weapon_audio(proj_type, attacker, muzzle_pos)

	if proj_type == "prism" or proj_type == "heat_ray" or proj_type == "chrono_beam":
		var beam_col := Color(0.55, 0.94, 1.0) if proj_type == "prism" else (Color(0.35, 0.95, 1.0) if proj_type == "chrono_beam" else Color(1.0, 0.55, 0.18))
		fx.spawn_beam(muzzle_pos, target_pos, beam_col, 3.0)
		apply_area_damage(target_pos, eff_splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)), true)
		return
	elif proj_type == "tesla":
		fx.spawn_tesla_arc(muzzle_pos, target_pos, 3.0)
		apply_area_damage(target_pos, eff_splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)), true)
		return
	elif proj_type == "dual_shell":
		var perp := Vector2.RIGHT.rotated(muzzle_pos.angle_to_point(target_pos)).orthogonal() * 5.0
		fx.spawn_projectile(muzzle_pos + perp, null, target_pos + perp, weapon, attacker.team, dmg * 0.55, attacker, true)
		fx.spawn_projectile(muzzle_pos - perp, null, target_pos - perp, weapon, attacker.team, dmg * 0.55, attacker, true)
		return

	fx.spawn_projectile(muzzle_pos, null, target_pos, weapon, attacker.team, dmg, attacker, true)

func apply_area_damage(center: Vector2, splash_rad: float, base_dmg: float, dmg_type: String, attacker_team: int, attacker_ref: EntityBase = null, hit_air: bool = false, force_fire: bool = false) -> void:
	for u in nearby_units(center, splash_rad + _max_unit_radius):
		if not is_instance_valid(u) or not u.is_alive or allied(u.team, attacker_team):
			continue
		if u.is_air and not hit_air:
			continue
		var d: float = center.distance_to(u.global_position)
		if d <= splash_rad + u.radius:
			var falloff: float = lerpf(1.0, 0.40, clampf(d / maxf(1.0, splash_rad), 0.0, 1.0))
			u.take_damage(base_dmg * falloff, dmg_type, attacker_team, attacker_ref)
	for b in buildings.duplicate():
		if not is_instance_valid(b) or not b.is_alive or b.team == GameData.Team.NEUTRAL:
			continue
		var friendly_demolish: bool = force_fire and allied(b.team, attacker_team) and b.entity_id == "wall" and center.distance_to(b.global_position) <= b.radius + maxf(18.0, splash_rad * 0.5)
		if allied(b.team, attacker_team) and not friendly_demolish:
			continue
		var d: float = maxf(0.0, center.distance_to(b.global_position) - b.radius * 0.65)
		if d <= splash_rad or friendly_demolish:
			var falloff: float = lerpf(1.0, 0.45, clampf(d / maxf(1.0, splash_rad), 0.0, 1.0))
			b.take_damage(base_dmg * falloff, dmg_type, attacker_team, attacker_ref)
	if battle_map != null and (dmg_type in ["siege", "cannon", "c4", "rocket"] or (force_fire and dmg_type in ["prism", "tesla"])):
		battle_map.damage_bridge_near(center, splash_rad, base_dmg * 0.55)
	if battle_map != null and (force_fire or dmg_type in ["siege", "cannon", "c4", "rocket"]):
		var cell := battle_map.world_to_cell(center)
		var radius := ceili(splash_rad / GameData.TILE_SIZE)
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				var c := cell + Vector2i(x, y)
				if battle_map.cell_to_world(c).distance_to(center) <= splash_rad: battle_map.destroy_tree(c)

func index_unit(u: Unit) -> void:
	var cell := Vector2i((u.position / BUCKET_SIZE).floor())
	if cell == u.bucket: return
	if _buckets.has(u.bucket): _buckets[u.bucket].erase(u)
	u.bucket = cell
	if not _buckets.has(cell): _buckets[cell] = []
	_buckets[cell].append(u)

# Broad phase only. Callers still check exact distance and movement layer.
func nearby_units(pos: Vector2, radius: float) -> Array[Unit]:
	var lo := Vector2i(((pos - Vector2.ONE * radius) / BUCKET_SIZE).floor())
	var hi := Vector2i(((pos + Vector2.ONE * radius) / BUCKET_SIZE).floor())
	var nearby: Array[Unit] = []
	for y in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var cell := Vector2i(x, y)
			if _buckets.has(cell): nearby.append_array(_buckets[cell])
	return nearby

func compute_separation_force(u: Unit) -> Vector2:
	var push := Vector2.ZERO
	var check_r: float = u.radius * 2.2
	var check_r2: float = check_r * check_r
	for other in nearby_units(u.position, check_r):
		if other == u or not is_instance_valid(other) or not other.is_alive or other.is_air != u.is_air:
			continue
		var diff: Vector2 = u.global_position - other.global_position
		var d2: float = diff.length_squared()
		if d2 <= 0.01:
			push.x += 1.0 if u.get_instance_id() < other.get_instance_id() else -1.0
		elif d2 < check_r2:
			var d: float = sqrt(d2)
			push += (diff / d) * ((check_r - d) / check_r)
	return push

func notify_under_attack(ent: EntityBase) -> void:
	if ent == null or not is_instance_valid(ent):
		return
	last_alert_pos = ent.global_position
	alert_ping_timer = 4.5
	if _alert_notify_cd <= 0.0:
		_alert_notify_cd = 6.5
		AudioSynth.play("alert", 0.0)
		status_message.emit("警报: 我方 [%s] 遭到攻击! 按 [%s] 立即定位" % [ent.display_name, Profile.key_name(KEY_SPACE)], Color(1.0, 0.34, 0.28))

func _on_bridge_destroyed(_bridge_id: int, center: Vector2) -> void:
	fx.spawn_explosion(center, 72.0, false)
	AudioSynth.play("explosion", 1.0)
	status_message.emit("战术警报: 钢铁大桥已被炸毁! 地面通行中断 (工程师可修复)", Color(1.0, 0.62, 0.22))

func _on_bridge_repaired(_bridge_id: int, center: Vector2) -> void:
	fx.spawn_popup(center, "桥梁修复完毕!", Color(0.35, 1.0, 0.45))
	status_message.emit("工程师已修复钢铁大桥，地面通道恢复!", Color(0.35, 0.95, 0.45))

func _on_entity_died(entity: EntityBase, killer_team: int) -> void:
	if is_instance_valid(entity.last_attacker) and entity.last_attacker.is_alive and not allied(entity.last_attacker.team, entity.team):
		entity.last_attacker.gain_xp(entity.xp_reward)
	if entity.is_building():
		var b := entity as Building
		if team_state.has(killer_team) and not allied(killer_team, b.team):
			team_state[killer_team]["stats"]["buildings_destroyed"] = int(team_state[killer_team]["stats"]["buildings_destroyed"]) + 1
		var lost_team: int = b.team
		_remove_entity(b)
		_recompute_power(lost_team)
		_update_fog()
		hud_dirty.emit()
	else:
		var u := entity as Unit
		team_state[u.team]["stats"]["units_lost"] = int(team_state[u.team]["stats"]["units_lost"]) + 1
		if team_state.has(killer_team) and not allied(killer_team, u.team):
			team_state[killer_team]["stats"]["units_killed"] = int(team_state[killer_team]["stats"].get("units_killed", 0)) + 1
		_remove_entity(u)
		hud_dirty.emit()

func _forget_entity(ent: EntityBase) -> void:
	if ent in selected_entities:
		ent.set_selected(false)
		selected_entities.erase(ent)
	for g in control_groups.keys():
		(control_groups[g] as Array).erase(ent)

func _remove_entity(ent: EntityBase) -> void:
	_forget_entity(ent)
	if ent.is_building():
		var b := ent as Building
		buildings.erase(b)
		_ensure_primary(b.team, b.entity_id, b.faction)
		_recheck_production(b.team)
		battle_map.set_building_footprint(b.grid_origin, b.grid_size, false)
	else:
		var u := ent as Unit
		u.set_notify_local_transform(false)
		_buckets[u.bucket].erase(u)
		units.erase(u)
	if is_instance_valid(ent):
		ent.queue_free()

# -----------------------------------------------------------------------------
# Simulation Loop, Fog & Win/Loss
# -----------------------------------------------------------------------------
func _process(delta: float) -> void:
	if match_ended or team_state.is_empty():
		return
	elapsed_time += delta
	if elapsed_time >= _next_autosave:
		_next_autosave += AUTOSAVE_INTERVAL
		if not save_match(AUTO_PATH):
			status_message.emit("自动存档失败", Color.ORANGE_RED)
	alert_ping_timer = maxf(0.0, alert_ping_timer - delta)
	_alert_notify_cd = maxf(0.0, _alert_notify_cd - delta)
	events.tick(delta)
	_process_queues(delta)
	_process_superweapons(delta)

	_fog_timer += delta
	if _fog_timer >= 0.16:
		_fog_timer = 0.0
		_update_fog()

	_victory_timer += delta
	if _victory_timer >= 0.65:
		_victory_timer = 0.0
		_check_win_loss()

	if cursor_mode != CursorMode.NORMAL or _box_selecting or not selected_entities.is_empty():
		tactical_overlay.queue_redraw()

func _update_fog() -> void:
	if team_state.keys().any(func(t): return allied(0,t) and has_building_type(t, "spy_satellite") and has_sufficient_power(t)):
		fog_of_war.reveal_all()
		for b in buildings:
			if is_instance_valid(b) and b.is_alive:
				b.visible = true
		return
	var sources: Array = []
	for b in buildings:
		if is_instance_valid(b) and b.is_alive:
			if allied(b.team, 0):
				sources.append({"cell": battle_map.world_to_cell(b.global_position), "sight": b.sight_range})
			else:
				# Enemy buildings remain visible once explored in shroud!
				var explored: bool = false
				for dy in range(b.grid_size.y):
					for dx in range(b.grid_size.x):
						if fog_of_war.is_cell_explored(b.grid_origin + Vector2i(dx, dy)):
							explored = true
							break
					if explored:
						break
				b.visible = explored
	for u in units:
		if is_instance_valid(u) and u.is_alive and allied(u.team, 0):
			sources.append({"cell": battle_map.world_to_cell(u.global_position), "sight": u.sight_range})
	fog_of_war.recompute(sources)

func remaining_bases(t: int) -> int:
	var total := count_unit_type(t, "mcv")
	for b in get_team_buildings(t):
		if b.def_data.tab != "neutral" and b.entity_id != "wall":
			total += 1
	return total

func _check_win_loss() -> void:
	if match_ended:
		return
	var p_alive := false
	var e_alive := false
	for t in team_state:
		if remaining_bases(t) == 0: continue
		if allied(0, t): p_alive = true
		else: e_alive = true
	if p_alive and not e_alive:
		match_ended = true
		AudioSynth.play("ready")
		match_finished.emit(true, _build_summary(true))
	elif not p_alive:
		match_ended = true
		AudioSynth.play("alert")
		match_finished.emit(false, _build_summary(false))

func _sum_alliance_stats(ally_with_player: bool) -> Dictionary:
	var totals := {"units_built": 0, "units_lost": 0, "units_killed": 0, "buildings_built": 0, "buildings_destroyed": 0, "credits_earned": 0}
	for t in team_state:
		if allied(GameData.Team.PLAYER, t) != ally_with_player:
			continue
		var st: Dictionary = team_state[t].get("stats", {})
		for k: String in totals:
			totals[k] = int(totals[k]) + int(st.get(k, 0))
	return totals

func _build_summary(victory: bool) -> Dictionary:
	return {
		"victory": victory,
		"elapsed": elapsed_time,
		"player_stats": team_state[GameData.Team.PLAYER]["stats"],
		"enemy_stats": team_state[GameData.Team.ENEMY]["stats"] if team_state.has(GameData.Team.ENEMY) else _sum_alliance_stats(false),
		"ally_stats": _sum_alliance_stats(true),
		"opponent_stats": _sum_alliance_stats(false),
	}

# -----------------------------------------------------------------------------
# Player Input, Selection, Placement & Orders
# -----------------------------------------------------------------------------
func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED:
		_box_selecting = false
		_last_clicked_entity = null
		_last_select_key = -1
		tactical_overlay.queue_redraw()

func set_cursor_mode(mode: int) -> void:
	if mode == CursorMode.PLACE_BUILDING and get_ready_building(GameData.Team.PLAYER).is_empty(): return
	_box_selecting = false
	_last_clicked_entity = null
	cursor_mode = mode
	tactical_overlay.queue_redraw()

func handle_world_input(event: InputEvent) -> void:
	if match_ended:
		return

	if camera != null and (event is InputEventMouseButton or event is InputEventMouseMotion):
		camera.handle_camera_input(event)

	if event is InputEventKey and event.pressed and not event.echo:
		_handle_hotkey(event as InputEventKey)
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_on_left_press(mb)
			else:
				_on_left_release(mb)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			cancel_action()

	elif event is InputEventMouseMotion and _box_selecting:
		_box_end_screen = _battle_pixel(event.position)
		tactical_overlay.queue_redraw()

func _handle_hotkey(ev: InputEventKey) -> void:
	var kc: int = Profile.command(ev.keycode)
	if kc >= KEY_0 and kc <= KEY_9:
		var grp: int = kc - KEY_0
		if ev.ctrl_pressed:
			_last_select_key = -1
			var members := selected_entities.filter(func(e): return e.team == GameData.Team.PLAYER)
			if members.is_empty(): return
			control_groups[grp] = members
			status_message.emit("已编队: 第 %d 战斗群 (%d 个单位)" % [grp, members.size()], Color(0.55, 0.85, 1.0))
			AudioSynth.play("click")
		else:
			_select_control_group(grp, ev.shift_pressed)
		return

	command(kc)

func command(kc: int) -> void:
	if kc != KEY_T: _last_select_key = -1
	match kc:
		KEY_K, KEY_L:
			var mode := CursorMode.REPAIR if kc == KEY_K else CursorMode.SELL
			set_cursor_mode(CursorMode.NORMAL if cursor_mode == mode else mode)
			hud_dirty.emit()
		KEY_T:
			var now := Time.get_ticks_msec()
			_select_same_type(_get_selected_units(), _last_select_key == KEY_T and now - _last_select_time < 350)
			_last_select_key = KEY_T
			_last_select_time = now
			hud_dirty.emit()
		KEY_P: set_cursor_mode(CursorMode.PATROL)
		KEY_F: set_cursor_mode(CursorMode.FOLLOW)
		KEY_V:
			formation = (formation + 1) % FORMATIONS.size()
			status_message.emit("队形 · " + FORMATIONS[formation], Color.SKY_BLUE)
		KEY_A:
			if not _get_selected_units().is_empty():
				set_cursor_mode(CursorMode.ATTACK_MOVE)
				status_message.emit("攻击移动模式: 左键点击目标区域", Color(1.0, 0.45, 0.25))
		KEY_C:
			if not _get_selected_units().is_empty():
				set_cursor_mode(CursorMode.FORCE_FIRE)
				status_message.emit("强行开火模式: 左键点击地面/桥梁/树木 (或按 Ctrl+左键)", Color(1.0, 0.62, 0.18))
		KEY_X:
			scatter_selected_units()
		KEY_B:
			select_combat_army()
		KEY_N:
			cycle_harvester()
		KEY_S:
			for u in _get_selected_units():
				u.order_stop()
			if not _get_selected_units().is_empty():
				AudioSynth.play("select")
		KEY_G:
			for u in _get_selected_units():
				u.order_guard()
			if not _get_selected_units().is_empty():
				AudioSynth.play("select")
		KEY_D:
			for e in selected_entities.duplicate():
				if e is Building and e.team == 0:
					e.activate()
					return
			var deployed_any: bool = false
			for u in _get_selected_units():
				if u.trigger_deploy():
					deployed_any = true
			if deployed_any:
				hud_dirty.emit()
		KEY_H:
			cycle_con_yard()
		KEY_SPACE:
			if last_alert_pos != Vector2.ZERO:
				camera.jump_to(last_alert_pos)
		KEY_ESCAPE:
			if cursor_mode != CursorMode.NORMAL:
				set_cursor_mode(CursorMode.NORMAL)
			elif not selected_entities.is_empty():
				_clear_selection()
				hud_dirty.emit()
			else:
				pause_requested.emit()

func cycle_con_yard() -> Building:
	var hqs: Array[Building] = []
	for b in get_team_buildings(GameData.Team.PLAYER):
		if b.entity_id == "con_yard":
			hqs.append(b)
	if not hqs.is_empty():
		var target_hq: Building = hqs[_hq_cycle_idx % hqs.size()]
		_hq_cycle_idx += 1
		camera.jump_to(target_hq.global_position)
		_clear_selection()
		_add_to_selection(target_hq)
		AudioSynth.play("select")
		hud_dirty.emit()
		return target_hq
	if not get_team_units(GameData.Team.PLAYER).is_empty():
		camera.jump_to(get_team_units(GameData.Team.PLAYER)[0].global_position)
	return null

func select_combat_army() -> int:
	var combat: Array[Unit] = []
	var centroid := Vector2.ZERO
	for u in get_team_units(GameData.Team.PLAYER):
		if not u.can_harvest and u.entity_id != "mcv":
			combat.append(u)
			centroid += u.global_position
	if combat.is_empty():
		return 0
	centroid /= float(combat.size())
	var already_selected: bool = selected_entities.size() == combat.size() and combat.all(func(u): return u in selected_entities)
	if already_selected:
		camera.jump_to(centroid)
		return combat.size()
	_clear_selection()
	for u in combat:
		_add_to_selection(u)
	AudioSynth.play("select")
	status_message.emit("全军集结: %d 个作战单位 (再按聚焦镜头)" % combat.size(), Color(0.55, 0.88, 1.0))
	hud_dirty.emit()
	return combat.size()

func cycle_harvester() -> Unit:
	var idle_h: Array[Unit] = []
	var busy_h: Array[Unit] = []
	for u in get_team_units(GameData.Team.PLAYER):
		if u.can_harvest:
			if u.order_mode == Unit.OrderMode.IDLE:
				idle_h.append(u)
			else:
				busy_h.append(u)
	var harvs: Array[Unit] = idle_h + busy_h
	if harvs.is_empty():
		for u in get_team_units(GameData.Team.PLAYER):
			if u.entity_id == "mcv":
				_clear_selection()
				_add_to_selection(u)
				camera.jump_to(u.global_position)
				hud_dirty.emit()
				return u
		return null
	var target_h: Unit = harvs[_harv_cycle_idx % harvs.size()]
	_harv_cycle_idx += 1
	_clear_selection()
	_add_to_selection(target_h)
	camera.jump_to(target_h.global_position)
	AudioSynth.play("select")
	status_message.emit("采矿车 (%d/%d) · 载矿 $%d" % [(_harv_cycle_idx - 1) % harvs.size() + 1, harvs.size(), target_h.cargo], Color(0.98, 0.82, 0.25))
	hud_dirty.emit()
	return target_h

func dispatch_unit_repair(world_pos: Vector2) -> bool:
	var ent := _pick_entity_at(world_pos)
	if not (ent is Unit) or ent.team != GameData.Team.PLAYER:
		return false
	var target_u := ent as Unit
	if target_u.hp >= target_u.max_hp and target_u.parasite_team < 0:
		return false
	if target_u.def_data.get("is_air", false): return false
	var facility_ids: Array = ["hospital"] if target_u.is_infantry else ["service", "depot"]
	var best_helper: Unit = null
	var best_hd: float = INF
	for u in get_team_units(GameData.Team.PLAYER):
		if not target_u.is_infantry and u.is_repair_vehicle() and u != target_u:
			var d: float = u.global_position.distance_squared_to(target_u.global_position)
			if d < best_hd:
				best_hd = d
				best_helper = u
	if best_helper != null:
		best_helper.order_move(target_u.global_position)
		fx.spawn_move_marker(target_u.global_position, false)
		status_message.emit("已派遣%s支援 [%s]" % [best_helper.display_name, target_u.display_name], Color(0.35, 0.96, 0.55))
		return true
	var best_fac: Building = null
	var best_fd: float = INF
	for b in get_team_buildings(GameData.Team.PLAYER):
		if b.entity_id in facility_ids:
			var d: float = b.global_position.distance_squared_to(target_u.global_position)
			if d < best_fd:
				best_fd = d
				best_fac = b
	if best_fac != null and not target_u.is_air:
		target_u.order_move(best_fac.global_position)
		fx.spawn_move_marker(best_fac.global_position, false)
		status_message.emit("[%s] 正在前往 [%s] 维修复原" % [target_u.display_name, best_fac.display_name], Color(0.35, 0.96, 0.55))
		return true
	return false

func _select_control_group(grp: int, additive := false) -> void:
	if not control_groups.has(grp):
		return
	var arr: Array = control_groups[grp]
	var alive_list: Array[EntityBase] = []
	for e in arr:
		if is_instance_valid(e) and e.is_alive and e.team == GameData.Team.PLAYER:
			alive_list.append(e)
	control_groups[grp] = alive_list
	if alive_list.is_empty():
		return
	if not additive: _clear_selection()
	for e in alive_list:
		_add_to_selection(e)
	AudioSynth.play("select")
	var now: int = Time.get_ticks_msec()
	if not additive and _last_select_key == grp and (now - _last_select_time) < 350:
		camera.jump_to(alive_list[0].global_position)
	_last_select_key = -1 if additive else grp
	_last_select_time = now
	hud_dirty.emit()

func _select_same_type(examples: Array, whole_map: bool) -> void:
	if examples.is_empty(): return
	var types := {}
	for unit in examples:
		types[[unit.entity_id, unit.faction]] = true
	var screen := get_viewport_rect()
	screen.size.x -= RTSCamera.SIDEBAR_WIDTH
	var transform_to_screen := get_canvas_transform()
	var matches: Array[Unit] = []
	for unit in get_team_units(GameData.Team.PLAYER):
		if not types.has([unit.entity_id, unit.faction]) or not unit.visible: continue
		if whole_map or screen.has_point(transform_to_screen * unit.global_position):
			matches.append(unit)
	if matches.is_empty(): return
	_clear_selection()
	for unit in matches: _add_to_selection(unit)
	AudioSynth.play("select")

func _on_left_press(mb: InputEventMouseButton) -> void:
	_last_select_key = -1
	var world_pos := get_canvas_transform().affine_inverse() * mb.position
	match cursor_mode:
		CursorMode.PLACE_BUILDING:
			var built_id := get_ready_building(GameData.Team.PLAYER)
			var cell := _get_placement_origin(world_pos, built_id)
			if place_building(GameData.Team.PLAYER, built_id, cell) != null:
				if mb.shift_pressed and built_id == "wall":
					enqueue_item(GameData.Team.PLAYER, "wall")
			else:
				AudioSynth.play("alert")
				status_message.emit("无法建造: 必须在己方建筑辐射范围内且地形平坦无障碍!", Color(1.0, 0.38, 0.25))
			return
		CursorMode.FOLLOW:
			var leader := _pick_entity_at(world_pos) as Unit
			if leader != null and allied(leader.team, GameData.Team.PLAYER):
				for unit in _get_selected_units():
					if unit != leader:
						unit.issue(Unit.OrderMode.FOLLOW, leader, mb.shift_pressed)
			set_cursor_mode(CursorMode.NORMAL)
			return
		CursorMode.ATTACK_MOVE, CursorMode.PATROL:
			var sel_units := _get_selected_units()
			if not sel_units.is_empty():
				_formation_order(sel_units, world_pos, Unit.OrderMode.PATROL if cursor_mode == CursorMode.PATROL else Unit.OrderMode.ATTACK_MOVE, mb.shift_pressed)
				fx.spawn_move_marker(world_pos, true)
				AudioSynth.play("attack")
			set_cursor_mode(CursorMode.NORMAL)
			return
		CursorMode.FORCE_FIRE:
			issue_force_fire_order(world_pos, mb.shift_pressed)
			set_cursor_mode(CursorMode.NORMAL)
			return
		CursorMode.REPAIR:
			var b := _pick_building_at(world_pos, GameData.Team.PLAYER)
			if b != null:
				if b.hp < b.max_hp or b.is_repairing:
					b.is_repairing = not b.is_repairing
					AudioSynth.play("click")
			elif dispatch_unit_repair(world_pos):
				AudioSynth.play("click")
			return
		CursorMode.SELL:
			var b := _pick_building_at(world_pos, GameData.Team.PLAYER)
			if b != null:
				sell_building(b)
				set_cursor_mode(CursorMode.NORMAL)
			return
		CursorMode.SUPERWEAPON:
			if fire_superweapon(GameData.Team.PLAYER, world_pos):
				status_message.emit("超级武器已发射!", Color(1.0, 0.85, 0.22))
			return
		CursorMode.SUPPORT:
			if fire_support_power(GameData.Team.PLAYER, world_pos):
				status_message.emit("战术支援已触发!", Color(0.45, 0.94, 1.0))
			return

	_box_selecting = true
	_box_start_screen = mb.position
	_box_end_screen = mb.position
	tactical_overlay.queue_redraw()

func _battle_pixel(pixel: Vector2) -> Vector2:
	return pixel.clamp(Vector2.ZERO, get_viewport_rect().size - Vector2(RTSCamera.SIDEBAR_WIDTH, 0))

func _on_left_release(mb: InputEventMouseButton) -> void:
	if not _box_selecting:
		return
	_box_selecting = false
	_hq_cycle_idx = 0
	_harv_cycle_idx = 0
	_box_end_screen = _battle_pixel(mb.position)
	var drag_dist: float = _box_start_screen.distance_to(_box_end_screen)

	if drag_dist < 8.0 and _box_end_screen == mb.position:
		var world_pos := get_canvas_transform().affine_inverse() * mb.position
		if mb.ctrl_pressed:
			_last_clicked_entity = null
			issue_force_fire_order(world_pos, mb.shift_pressed)
		else:
			handle_click(world_pos, mb.shift_pressed)
	elif drag_dist >= 8.0:
		_last_clicked_entity = null
		_handle_box_select(mb.shift_pressed)
	tactical_overlay.queue_redraw()
	hud_dirty.emit()

func handle_click(world_pos: Vector2, shift_held := false, orders_only := false) -> void:
	var clicked: EntityBase = _pick_entity_at(world_pos)
	var now: int = Time.get_ticks_msec()

	if not selected_entities.is_empty() and _try_order(world_pos, clicked, shift_held):
		_last_clicked_entity = null
		return
	if orders_only: return
	if clicked == null:
		_last_clicked_entity = null
		if not shift_held:
			_clear_selection()
		return

	if clicked.team != GameData.Team.PLAYER:
		_last_clicked_entity = null
		if not shift_held:
			_clear_selection()
			_add_to_selection(clicked)
		return

	# Double click unit -> select all visible player units of same type!
	if not shift_held and clicked.is_unit() and clicked == _last_clicked_entity and (now - _last_click_time) < 380:
		_select_same_type([clicked], false)
		_last_clicked_entity = null
		return

	_last_clicked_entity = null if shift_held else clicked
	_last_click_time = now

	if shift_held:
		if clicked in selected_entities:
			clicked.set_selected(false)
			selected_entities.erase(clicked)
		else:
			_add_to_selection(clicked)
	else:
		_clear_selection()
		_add_to_selection(clicked)
		# Click a Production facility -> also set Primary building!
		if clicked.is_building() and clicked.entity_id in ["con_yard", "barracks", "war_factory", "dock", "airfield"]:
			for b in buildings:
				if is_instance_valid(b) and b.team == GameData.Team.PLAYER and b.entity_id == clicked.entity_id:
					b.is_primary = (b == clicked)
					b.queue_redraw()
	AudioSynth.play("select")

func _handle_box_select(shift_held: bool) -> void:
	var rect_screen := Rect2(_box_start_screen, _box_end_screen - _box_start_screen).abs()
	var xform_inv: Transform2D = get_viewport().get_canvas_transform().affine_inverse()
	var tl: Vector2 = xform_inv * rect_screen.position
	var br: Vector2 = xform_inv * rect_screen.end
	var world_rect := Rect2(tl, br - tl).abs()

	if not shift_held:
		_clear_selection()

	var picked_units: int = 0
	for u in get_team_units(GameData.Team.PLAYER):
		if world_rect.has_point(u.global_position):
			_add_to_selection(u)
			picked_units += 1

	# Only select buildings in box if no units were caught
	if picked_units == 0:
		for b in get_team_buildings(GameData.Team.PLAYER):
			if world_rect.intersects(b.get_selection_rect()):
				_add_to_selection(b)

	if not selected_entities.is_empty():
		AudioSynth.play("select")

func cancel_action() -> void:
	_last_clicked_entity = null
	if _box_selecting:
		_box_selecting = false
		tactical_overlay.queue_redraw()
	elif cursor_mode != CursorMode.NORMAL:
		set_cursor_mode(CursorMode.NORMAL)
	else:
		_clear_selection()
	hud_dirty.emit()

func issue_force_fire_order(world_pos: Vector2, append := false) -> void:
	var sel_units := _get_selected_units()
	if sel_units.is_empty():
		return
	var clicked_ent: EntityBase = _pick_entity_at(world_pos)
	var fire_pos: Vector2 = clicked_ent.global_position if clicked_ent != null else world_pos
	var armed := false
	for u in sel_units:
		if not u.get_active_weapon().is_empty():
			u.issue(Unit.OrderMode.ATTACK_GROUND, fire_pos, append)
			armed = true
	if armed:
		fx.spawn_move_marker(fire_pos, true)
		AudioSynth.play("attack")

func _try_order(world_pos: Vector2, clicked: EntityBase, append: bool) -> bool:
	var sel_units := _get_selected_units()
	if sel_units.is_empty():
		if clicked != null: return false
		var assigned := false
		for e in selected_entities:
			if e.team == GameData.Team.PLAYER and e.entity_id in ["barracks", "war_factory", "dock", "airfield"]:
				(e as Building).rally_point = world_pos
				e.queue_redraw()
				assigned = true
		if assigned:
			fx.spawn_move_marker(world_pos, false)
			AudioSynth.play("move")
		return assigned

	if clicked != null:
		var issued := false
		var hostile := clicked.team != GameData.Team.NEUTRAL and not allied(clicked.team, GameData.Team.PLAYER)
		var serviceable := clicked.is_building() and clicked.entity_id != "outpost" and (
			clicked.team == GameData.Team.NEUTRAL or (clicked.team == GameData.Team.PLAYER and clicked.hp < clicked.max_hp))
		for u in sel_units:
			if hostile or (u.can_capture and serviceable):
				u.issue(Unit.OrderMode.ATTACK_TARGET, clicked, append)
			elif u.can_harvest and clicked.team == u.team and clicked.entity_id == "refinery":
				u.issue(Unit.OrderMode.RETURN_ORE, clicked, append)
			elif clicked.capacity > 0 and EntityBase.Logistics.accepts(clicked, u):
				u.issue(Unit.OrderMode.BOARD, clicked, append)
			else:
				continue
			issued = true
		if issued:
			fx.spawn_move_marker(clicked.global_position, hostile)
			AudioSynth.play("attack" if hostile else "move")
		return issued

	# Engineer repair broken bridge
	var broken_br_id: int = battle_map.find_broken_bridge_at(world_pos)
	if broken_br_id != -1:
		var sent_br: bool = false
		for u in sel_units:
			if u.can_capture:
				u.issue(Unit.OrderMode.REPAIR_BRIDGE, broken_br_id, append)
				sent_br = true
		if sent_br:
			fx.spawn_move_marker(world_pos, false)
			AudioSynth.play("move")
			return true

	# Harvester clicked ore/gem tile
	var cell: Vector2i = battle_map.world_to_cell(world_pos)
	if battle_map.ore_amounts.has(cell):
		var ordered_harv: bool = false
		for u in sel_units:
			if u.can_harvest:
				u.issue(Unit.OrderMode.HARVEST, cell, append)
				ordered_harv = true
		if ordered_harv:
			fx.spawn_move_marker(world_pos, false)
			AudioSynth.play("move")
			return true

	_formation_order(sel_units, world_pos, Unit.OrderMode.MOVE, append)
	fx.spawn_move_marker(world_pos, false)
	AudioSynth.play("move")
	return true

func _formation_order(squad: Array[Unit], center: Vector2, mode: int, append: bool) -> void:
	var n := squad.size()
	var cols := ceili(sqrt(n))
	if formation == 1: cols = n
	if formation == 2: cols = 1
	var origin := Vector2.ZERO
	var speed := INF
	for u in squad:
		origin += u.global_position / n
		speed = minf(speed, u.move_speed * u.get_speed_mult())
	for i in n:
		var off := Vector2(i % cols - (cols - 1) * 0.5, i / cols - ((n - 1) / cols) * 0.5) * 34.0
		if formation == 3:
			off = squad[i].global_position - origin
		var dest := (center + off).clamp(Vector2.ONE * 16, battle_map.get_world_size() - Vector2.ONE * 16)
		if squad[i].entity_id not in ["ferry", "cutter"] and not squad[i].def_data.get("is_air", false) and not battle_map.is_walkable_tile(battle_map.world_to_cell(dest)):
			dest = battle_map.cell_to_world(battle_map.find_nearest_walkable(battle_map.world_to_cell(dest), 8))
		squad[i].issue(mode, dest, append, speed)

func _pick_entity_at(world_pos: Vector2) -> EntityBase:
	var hit: Unit
	var best := INF
	var padding := 7.0 / camera.zoom.x
	for u in nearby_units(world_pos, _max_unit_radius + padding):
		if not u.is_alive or not u.visible: continue
		var distance := u.global_position.distance_squared_to(world_pos)
		if distance > best or distance > (u.radius + padding) ** 2: continue
		if not allied(0, u.team) and not spotted(u, 0): continue
		if distance == best and (u.z_index < hit.z_index or (u.z_index == hit.z_index and u.get_index() < hit.get_index())): continue
		best = distance
		hit = u
	if hit != null: return hit
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.visible:
			if b.get_selection_rect().has_point(world_pos):
				return b
	return null

func _pick_building_at(world_pos: Vector2, filter_team: int) -> Building:
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.team == filter_team:
			if b.get_selection_rect().has_point(world_pos):
				return b
	return null

func _clear_selection() -> void:
	for e in selected_entities:
		if is_instance_valid(e):
			e.set_selected(false)
	selected_entities.clear()

func _add_to_selection(e: EntityBase) -> void:
	if e not in selected_entities:
		selected_entities.append(e)
		e.set_selected(true)

func _get_selected_units() -> Array[Unit]:
	var res: Array[Unit] = []
	for e in selected_entities:
		if is_instance_valid(e) and e.is_alive and e.team == GameData.Team.PLAYER and e.is_unit():
			res.append(e as Unit)
	return res

func _get_placement_origin(world_pos: Vector2, b_id: String) -> Vector2i:
	var def: Dictionary = GameData.get_building_def(b_id)
	var sz: Vector2i = def.get("size", Vector2i(2, 2))
	var center_cell: Vector2i = battle_map.world_to_cell(world_pos)
	return center_cell - Vector2i(sz.x / 2, sz.y / 2)

func scatter_selected_units() -> int:
	var sel_units := _get_selected_units()
	if sel_units.is_empty():
		return 0
	var movable: Array[Unit] = []
	var centroid := Vector2.ZERO
	for u in sel_units:
		if u.entity_id == "wing" and u.landed:
			continue
		movable.append(u)
		centroid += u.global_position
	if movable.is_empty():
		return 0
	centroid /= float(movable.size())
	var world_bounds: Vector2 = battle_map.get_world_size()
	for i in range(movable.size()):
		var u: Unit = movable[i]
		var offset: Vector2 = u.global_position - centroid
		var dir: Vector2 = offset.normalized() if offset.length_squared() > 4.0 else Vector2.from_angle(float(i) * 2.39996 + u._hull_angle)
		var desired: Vector2 = (u.global_position + dir * 72.0).clamp(Vector2.ONE * 16.0, world_bounds - Vector2.ONE * 16.0)
		var dest: Vector2 = desired
		if u.entity_id in ["cutter", "ferry"]:
			if not battle_map.water_passable(battle_map.world_to_cell(desired), u.entity_id == "ferry"):
				dest = u.global_position
		elif not u.is_air:
			for step_d: float in [72.0, 48.0]:
				var probe: Vector2 = (u.global_position + dir * step_d).clamp(Vector2.ONE * 16.0, world_bounds - Vector2.ONE * 16.0)
				var pc := battle_map.world_to_cell(probe)
				if battle_map.is_walkable_tile(pc):
					dest = battle_map.cell_to_world(pc)
					break
			if not battle_map.is_walkable_tile(battle_map.world_to_cell(dest)):
				var c := battle_map.find_nearest_walkable(battle_map.world_to_cell(desired), 5)
				dest = battle_map.cell_to_world(c)
		u.issue(Unit.OrderMode.MOVE, dest, false)
	fx.spawn_move_marker(centroid, false)
	AudioSynth.play("move")
	return movable.size()

func _draw_unit_orders() -> void:
	for u in _get_selected_units():
		var prev_pt: Vector2 = u.global_position
		var mode_col := Color(0.32, 0.90, 1.0, 0.72)
		var dest: Variant = null
		match u.order_mode:
			Unit.OrderMode.MOVE:
				dest = u.target_pos
				mode_col = Color(0.28, 0.92, 0.45, 0.72)
			Unit.OrderMode.ATTACK_MOVE:
				dest = u.target_pos
				mode_col = Color(1.0, 0.34, 0.24, 0.78)
			Unit.OrderMode.ATTACK_GROUND:
				dest = u.target_pos
				mode_col = Color(1.0, 0.62, 0.16, 0.85)
			Unit.OrderMode.PATROL:
				dest = u.target_pos
				mode_col = Color(1.0, 0.86, 0.24, 0.76)
				tactical_overlay.draw_dashed_line(u.patrol_end, u.target_pos, Color(1.0, 0.86, 0.24, 0.45), 1.5, 6.0)
				tactical_overlay.draw_circle(u.patrol_end, 3.0, Color(1.0, 0.86, 0.24, 0.65))
			Unit.OrderMode.ATTACK_TARGET, Unit.OrderMode.CAPTURE_OR_REPAIR, Unit.OrderMode.BOARD:
				if is_instance_valid(u.target_entity) and u.target_entity.is_alive:
					dest = u.target_entity.global_position
					mode_col = Color(1.0, 0.22, 0.20, 0.86) if not allied(u.target_entity.team, u.team) else Color(0.38, 0.95, 0.55, 0.78)
			Unit.OrderMode.FOLLOW:
				if is_instance_valid(u.leader) and u.leader.is_alive:
					dest = u.leader.global_position
					mode_col = Color(0.45, 0.88, 1.0, 0.74)
			Unit.OrderMode.HARVEST:
				if u.target_ore_cell != Vector2i(-1, -1):
					dest = battle_map.cell_to_world(u.target_ore_cell)
					mode_col = Color(0.95, 0.80, 0.20, 0.68)
			Unit.OrderMode.RETURN_ORE:
				if is_instance_valid(u.target_refinery):
					dest = u.target_refinery.global_position
					mode_col = Color(0.95, 0.80, 0.20, 0.68)
			Unit.OrderMode.REPAIR_BRIDGE:
				if u.target_bridge_id != -1:
					var br: Dictionary = battle_map.get_bridge_by_id(u.target_bridge_id)
					if not br.is_empty():
						dest = br["center"]
						mode_col = Color(0.35, 0.95, 0.55, 0.78)
		if dest is Vector2:
			var dpos := dest as Vector2
			tactical_overlay.draw_dashed_line(prev_pt, dpos, mode_col, 1.5, 6.0)
			tactical_overlay.draw_circle(dpos, 3.5, mode_col)
			if u.order_mode == Unit.OrderMode.ATTACK_GROUND:
				tactical_overlay.draw_arc(dpos, 10.0, 0.0, TAU, 16, mode_col, 1.5)
			prev_pt = dpos
		for cmd: Dictionary in u.orders:
			var val = cmd.get("value", null)
			var q_pt: Variant = null
			if val is Vector2:
				q_pt = val
			elif val is Vector2i:
				q_pt = battle_map.cell_to_world(val)
			elif is_instance_valid(val):
				q_pt = (val as Node2D).global_position
			if q_pt is Vector2:
				var qp := q_pt as Vector2
				var q_col := Color(1.0, 0.58, 0.18, 0.78) if int(cmd.get("mode", 0)) in [Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.ATTACK_TARGET, Unit.OrderMode.ATTACK_GROUND] else Color(0.45, 0.92, 1.0, 0.72)
				tactical_overlay.draw_dashed_line(prev_pt, qp, q_col, 1.3, 5.0)
				tactical_overlay.draw_rect(Rect2(qp - Vector2(3, 3), Vector2(6, 6)), q_col)
				prev_pt = qp

func _draw_tactical_overlay() -> void:
	# 1. Green drag selection rectangle (in world coordinates)
	if _box_selecting:
		var rect_screen := Rect2(_box_start_screen, _box_end_screen - _box_start_screen).abs()
		var xform_inv: Transform2D = get_viewport().get_canvas_transform().affine_inverse()
		var tl: Vector2 = xform_inv * rect_screen.position
		var br: Vector2 = xform_inv * rect_screen.end
		var wr := Rect2(tl, br - tl).abs()
		tactical_overlay.draw_rect(wr, Color(0.20, 0.95, 0.35, 0.14), true)
		tactical_overlay.draw_rect(wr, Color(0.25, 1.0, 0.40, 0.90), false, 1.8)

	# 1b. Selected unit active orders and queued waypoints
	if not selected_entities.is_empty():
		_draw_unit_orders()

	# 2. Building footprint placement ghost + build radius circles
	var mouse_world: Vector2 = get_global_mouse_position()
	if cursor_mode == CursorMode.PLACE_BUILDING:
		var pending_build_id := get_ready_building(GameData.Team.PLAYER)
		var rad_px: float = float(GameData.BUILD_RADIUS_TILES * GameData.TILE_SIZE)
		for b in get_team_buildings(GameData.Team.PLAYER):
			tactical_overlay.draw_arc(b.global_position, rad_px, 0.0, TAU, 36, Color(0.25, 0.78, 1.0, 0.25), 1.5)

		var def: Dictionary = GameData.get_building_def(pending_build_id)
		var sz: Vector2i = def.get("size", Vector2i(2, 2))
		var origin: Vector2i = _get_placement_origin(mouse_world, pending_build_id)
		var overall_ok: bool = can_place_building(GameData.Team.PLAYER, pending_build_id, origin)
		var ts: int = GameData.TILE_SIZE

		for dy in range(sz.y):
			for dx in range(sz.x):
				var c := origin + Vector2i(dx, dy)
				var tile_ok: bool = battle_map.is_buildable_tile(c) and overall_ok
				var col := Color(0.20, 0.95, 0.35, 0.42) if tile_ok else Color(0.98, 0.20, 0.20, 0.48)
				var r := Rect2(c.x * ts, c.y * ts, ts, ts)
				tactical_overlay.draw_rect(r, col, true)
				tactical_overlay.draw_rect(r, col.lightened(0.4), false, 1.5)

	elif cursor_mode in [CursorMode.ATTACK_MOVE, CursorMode.PATROL, CursorMode.FOLLOW, CursorMode.FORCE_FIRE]:
		var reticle_col := Color(1.0, 0.58, 0.14) if cursor_mode == CursorMode.FORCE_FIRE else Color(1.0, 0.25, 0.20)
		tactical_overlay.draw_arc(mouse_world, 16.0, 0.0, TAU, 20, Color(reticle_col.r, reticle_col.g, reticle_col.b, 0.85), 2.0)
		tactical_overlay.draw_line(mouse_world - Vector2(22, 0), mouse_world + Vector2(22, 0), reticle_col, 1.8)
		tactical_overlay.draw_line(mouse_world - Vector2(0, 22), mouse_world + Vector2(0, 22), reticle_col, 1.8)
		if cursor_mode == CursorMode.FORCE_FIRE:
			tactical_overlay.draw_circle(mouse_world, 4.0, Color(1.0, 0.72, 0.18, 0.90))

	elif cursor_mode == CursorMode.SUPERWEAPON:
		var col := Color(1.0, 0.30, 0.15) if get_team_faction(GameData.Team.PLAYER) == "soviet" else Color(0.35, 0.85, 1.0)
		tactical_overlay.draw_arc(mouse_world, 185.0, 0.0, TAU, 40, Color(col.r, col.g, col.b, 0.65), 2.5)
		tactical_overlay.draw_arc(mouse_world, 24.0, 0.0, TAU, 20, col, 2.0)
		tactical_overlay.draw_line(mouse_world - Vector2(36, 0), mouse_world + Vector2(36, 0), col, 2.0)
		tactical_overlay.draw_line(mouse_world - Vector2(0, 36), mouse_world + Vector2(0, 36), col, 2.0)

	elif cursor_mode == CursorMode.SUPPORT:
		var scol := Color(0.35, 0.92, 1.0) if get_team_faction(GameData.Team.PLAYER) == "allied" else Color(1.0, 0.26, 0.22)
		tactical_overlay.draw_arc(mouse_world, 140.0, 0.0, TAU, 36, Color(scol.r, scol.g, scol.b, 0.72), 2.2)
		tactical_overlay.draw_circle(mouse_world, 10.0, Color(scol.r, scol.g, scol.b, 0.45))
