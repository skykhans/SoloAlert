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
	AIRDROP,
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

var ground_entities: Node2D
var tactical_overlay: Node2D
var _sensor_warnings := {}

var buildings: Array[Building] = []
var units: Array[Unit] = []
const BUCKET_SIZE := 96.0
var _buckets := {}
var _max_unit_radius := 0.0
var selected_entities: Array[EntityBase] = []
var control_groups: Dictionary = {} # int (0..9) -> Array[EntityBase]

const FORMATIONS := ["方阵", "横队", "纵队", "保持队形"]
var formation := 0
var selected_power := ""
var cursor_mode: int = CursorMode.NORMAL
var match_ended: bool = false
var elapsed_time: float = 0.0

# Team state dictionaries indexed by GameData.Team (0 = Player, 1 = Enemy)
var team_state: Dictionary = {}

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

	ground_entities = Node2D.new()
	ground_entities.z_index = 10
	ground_entities.y_sort_enabled = true
	add_child(ground_entities)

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
	selected_power = ""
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
	camera.zoom = RTSCamera.FIELD_ZOOM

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
	if map_id == "ring_road":
		sites = {"oil":Vector2i(40, 23), "hospital":Vector2i(59, 40), "depot":Vector2i(23, 42), "outpost":Vector2i(42, 59)}
	sites.airstrip = Vector2i(39, 25) if map_id in ["split_coast", "tidal_bay"] else Vector2i(41, 17)
	for id in sites:
		var cell := battle_map.nearest_buildable(sites[id], GameData.BUILDINGS[id].size, 9)
		if cell.x >= 0: place_building(GameData.Team.NEUTRAL, id, cell, true)

	_setup_commanders(ai_diff)
	for t in team_state:
		_recompute_power(t)
	_update_fog()

	camera.jump_to(battle_map.cell_to_world(spawn_points[GameData.Team.PLAYER]))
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
		"version": Snapshot.VERSION,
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

func _valid_origin(record: Dictionary, item: Dictionary, state: Dictionary) -> bool:
	if item.is_empty() or state.is_empty(): return false
	var origin: String = record.get("faction", state.faction if item.faction == "both" else item.faction)
	if not GameData.COUNTRIES.has(origin) or item.faction not in ["both", origin]: return false
	return not item.has("country") or item.country == state.get("country", GameData.COUNTRIES[state.faction][0])

func _valid_wall_line(line: Variant) -> bool:
	if not line is Array or line.is_empty() or line.size() > maxi(GameData.MAP_WIDTH, GameData.MAP_HEIGHT): return false
	var previous := Vector2i.ZERO
	var step := Vector2i.ZERO
	for i in line.size():
		var point = line[i]
		if not point is Array or point.size() != 2: return false
		for n in point:
			if not (n is int or n is float) or n != floor(n): return false
		if point[0] < 0 or point[0] >= GameData.MAP_WIDTH or point[1] < 0 or point[1] >= GameData.MAP_HEIGHT: return false
		var cell := Vector2i(point[0], point[1])
		if i == 1:
			step = cell - previous
			if step.length_squared() != 1: return false
		elif i > 1 and cell - previous != step: return false
		previous = cell
	return true

func _known_roster(data: Dictionary, snapshot: Dictionary) -> bool:
	var seats: Array = data.get("config", {}).get("seats", [])
	for key in data.team_state:
		var state: Dictionary = data.team_state[key]
		if not GameData.COUNTRIES.has(state.faction): return false
		for timer in ["blackout", "radar_jam"]:
			if not Snapshot._finite_number(state[timer]) or state[timer] < 0 or state[timer] > GameData.SABOTAGE_DURATION: return false
		if not state.get("power_timers") is Dictionary: return false
		for id in state.power_timers:
			var left = state.power_timers[id]
			if id not in GameData.POWER_COOLDOWNS or not Snapshot._finite_number(left) or left < 0 or left > GameData.POWER_COOLDOWNS[id]: return false
		var cooldown = state.get("national_drop", GameData.SUPPORT_COOLDOWN)
		if not (cooldown is float or cooldown is int) or not is_finite(cooldown) or cooldown < 0 or cooldown > GameData.SUPPORT_COOLDOWN: return false
		if not state.get("stolen_plans") is Array: return false
		if not state.training_sites is Array: return false
		for producer in state.training_sites:
			if producer not in GameData.TRAINING_SITES or state.training_sites.count(producer) != 1: return false
		for id in state.stolen_plans:
			if not GameData.LAB_BLUEPRINTS.values().has(id) or state.stolen_plans.count(id) != 1: return false
		if state.has("country") and state.country not in GameData.COUNTRIES[state.faction]: return false
		if not seats.is_empty():
			var seat: Dictionary = seats[int(key)]
			if seat.faction != state.faction or (state.has("country") and seat.get("country", state.country) != state.country): return false
		if state.ready_building != "":
			var ready: Dictionary = GameData.BUILDINGS.get(state.ready_building, {})
			if ready.get("tab") not in ["main", "defense"]: return false
			if ready.has("country") and ready.country != state.get("country"): return false
			if state.has("ready_faction") and (not GameData.COUNTRIES.has(state.ready_faction) or ready.faction not in ["both", state.ready_faction]): return false
		for track in ["building", "infantry", "vehicle"]:
			var catalog: Dictionary = GameData.BUILDINGS if track == "building" else GameData.UNITS
			for entry in state.queues[track]:
				var item: Dictionary = catalog.get(entry.id, {})
				if not _valid_origin(entry, item, state): return false
				if track == "building":
					if item.tab not in ["main", "defense"]: return false
				elif item.tab != track: return false
				if entry.cost != item.cost or not is_equal_approx(entry.duration, item.build_time): return false
				if entry.paid < 0 or entry.paid > item.cost or entry.progress < 0 or entry.progress > 1: return false
				if entry.has("wall_line") and (entry.id != "wall" or not _valid_wall_line(entry.wall_line)): return false
	var entities: Array = data.buildings + data.units
	for i in entities.size():
		var entity: Dictionary = entities[i]
		var origin_team := int(entity.team) if snapshot.is_empty() else int(snapshot.entities[i].get("original_team", entity.team))
		var owner: Dictionary = data.team_state.get(str(origin_team), {})
		var catalog: Dictionary = GameData.BUILDINGS if i < data.buildings.size() else GameData.UNITS
		var item: Dictionary = catalog.get(entity.id, {})
		if item.is_empty(): return false
		if i >= data.buildings.size() and not _valid_origin(entity, item, owner): return false
		if snapshot.is_empty(): continue
		var passengers: Array = snapshot.entities[i].passengers
		if passengers.size() > item.get("capacity", 0): return false
		for passenger in passengers:
			var rider: Dictionary = GameData.UNITS.get(passenger.id, {})
			if not _valid_origin(passenger, rider, owner) or not EntityBase.Logistics.can_carry(entity.id, rider): return false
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
	if not data.has_all(["version", "map_id", "team_state", "units", "buildings", "seed"]) or int(data.version) not in [1, 2, 3, Snapshot.VERSION]:
		return false
	if not is_skirmish_save(data):
		load_error = "仅支持 1 名玩家与 1～7 名本地 AI 的遭遇战存档。"
		return false
	var snapshot: Dictionary = {}
	if data.version >= 2:
		var saved = Marshalls.base64_to_variant(data.get("snapshot", ""))
		if not saved is Dictionary or not Snapshot.valid_links(data, saved):
			load_error = "存档中的单位指令、编队或战局数据已损坏。原存档已保留。"
			return false
		snapshot = saved
	var returned := Snapshot.migrate(data, snapshot)
	if not _known_roster(data, snapshot):
		load_error = "存档中的单位、建筑或阵营与当前规则不兼容。原存档已保留。"
		return false
	load_error = ""

	_clear_world()
	match_ended = false
	elapsed_time = float(data.get("elapsed", 0.0))
	selected_power = ""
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
		if not ts_raw[key].has("national_drop"): team_state[int(key)].national_drop = GameData.SUPPORT_COOLDOWN
		if not ts_raw[key].has("country"):
			team_state[int(key)].country = GameData.COUNTRIES[ts_raw[key].faction][0]
		if match_config.has("seats"):
			match_config.seats[int(key)].country = team_state[int(key)].country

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
		ground_entities.add_child(b)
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
	camera.zoom = Vector2(z, z * RTSCamera.DEPTH)
	camera.jump_to(Vector2(float(data.get("cam_x", 500.0)), float(data.get("cam_y", 500.0))))
	hud_dirty.emit()
	var message := "已读取存档 · 旧雷达站订单退回 $%d" % returned if returned > 0 else "已读取存档，欢迎回到指挥部!"
	status_message.emit(message, Color(0.45, 0.90, 1.0))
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
		"blackout": 0.0,
		"radar_jam": 0.0,
		"power_consumed": 0,
		"queues": {
			"building": [],
			"infantry": [],
			"vehicle": [],
		},
		"ready_building": "",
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
	formation = 0
	_box_selecting = false
	_wall_start = Vector2i(-1, -1)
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
	var center := battle_map.cell_to_world(spawn_cell)
	if match_config.get("mobile_start", false):
		spawn_unit(t, "mcv", center, fac)
	else:
		place_building(t, "con_yard", spawn_cell - Vector2i.ONE, true)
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
	return team_state[t].blackout <= 0.0 and get_power_produced(t) >= get_power_consumed(t)

func is_radar_online(t: int) -> bool:
	return team_state[t].radar_jam <= 0.0 and has_tech_requirements(t, ["radar"]) and has_sufficient_power(t)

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

func find_nearest_refinery(t: int, from_pos: Vector2, teleport := false, speed := 0.0) -> Building:
	var best: Building = null
	var best_time := INF
	var best_d := INF
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.team == t and b.entity_id == "refinery":
			var d := from_pos.distance_to(b.position)
			var eta := 0.0
			if speed > 0.0:
				var travel := 0.0 if teleport else maxf(0.0, d - b.radius - 32.0) / speed
				var queue := b.unload_queue()
				var wait := 0.0 if queue.is_empty() else queue.size() * Unit.UNLOAD_SECONDS - queue[0]._unload_tick
				eta = maxf(travel, wait)
			if (eta < best_time or (eta == best_time and d < best_d)) and battle_map.approach_point(from_pos, b.position, b.radius + 32.0, teleport) != Vector2.INF:
				best_time = eta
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
	if item.id in team_state[t].stolen_plans: return true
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
	if item.id in team_state[t].stolen_plans: return has_building_type(t, "barracks")
	if find_primary_building(t, GameData.producer_for(item), origin) == null: return false
	return has_tech_requirements(t, item.requires)

func can_infiltrate(t: int, site: Building) -> bool:
	if not site.is_alive or site.is_queued_for_deletion() or site.team == GameData.Team.NEUTRAL or allied(t, site.team): return false
	if site.entity_id == "tech_center": return GameData.LAB_BLUEPRINTS[site.faction] not in team_state[t].stolen_plans
	if site.entity_id in GameData.TRAINING_SITES: return site.entity_id not in team_state[t].training_sites
	if site.entity_id in ["power_plant", "nuclear_reactor"]: return team_state[site.team].blackout <= 0.0
	if site.entity_id in ["radar", "airfield"]: return is_radar_online(site.team)
	if site.entity_id in GameData.POWER_COOLDOWNS:
		return team_state[site.team].power_timers[site.entity_id] < GameData.POWER_COOLDOWNS[site.entity_id]
	return site.entity_id == "refinery" and get_credits(site.team) > 0

func infiltrate(spy: Unit, site: Building) -> void:
	var t := spy.team
	if not spy.is_alive or spy.entity_id != "spy" or not can_infiltrate(t, site): return
	var report: String
	if site.entity_id == "tech_center":
		var specialist: String = GameData.LAB_BLUEPRINTS[site.faction]
		team_state[t].stolen_plans.append(specialist)
		report = "窃取蓝图 · 兵营解锁%s" % GameData.UNITS[specialist].name
	elif site.entity_id in GameData.TRAINING_SITES:
		team_state[t].training_sites.append(site.entity_id)
		report = "获取训练资料 · 新生产的作战%s从老兵等级开始" % GameData.TRAINING_SITES[site.entity_id]
	elif site.entity_id in ["power_plant", "nuclear_reactor"]:
		team_state[site.team].blackout = GameData.SABOTAGE_DURATION
		_recompute_power(site.team)
		_update_fog()
		report = "敌方电网停机 %d 秒" % GameData.SABOTAGE_DURATION
	elif site.entity_id in ["radar", "airfield"]:
		team_state[site.team].radar_jam = GameData.SABOTAGE_DURATION
		if site.team == GameData.Team.PLAYER:
			team_state[site.team].radar_was_online = false
			fog_of_war.reset_fog()
			_update_fog()
		else:
			commanders[site.team].forget_intel()
		report = "清除敌方侦察记录 · 雷达离线 %d 秒" % GameData.SABOTAGE_DURATION
	elif site.entity_id in GameData.POWER_COOLDOWNS:
		team_state[site.team].power_timers[site.entity_id] = GameData.POWER_COOLDOWNS[site.entity_id]
		if site.team == GameData.Team.PLAYER and selected_power == site.entity_id:
			set_cursor_mode(CursorMode.NORMAL)
		report = "敌方%s需要重新充能" % site.display_name
	else:
		var amount := mini(get_credits(site.team), GameData.UNITS.harvester.harvest_capacity)
		spend_credits(site.team, amount)
		# This transfers existing cash. Do not apply the AI income multiplier.
		team_state[t].credits += amount
		team_state[t].stats.credits_earned += amount
		report = "窃取资金 $%d" % amount
	if t == GameData.Team.PLAYER: status_message.emit(report, Color.LIGHT_GREEN)
	if site.team == GameData.Team.PLAYER:
		status_message.emit("%s遭到渗透" % site.display_name, Color.ORANGE)
		notify_under_attack(site)
	spy.is_alive = false
	_remove_entity(spy)
	for agent in units:
		if agent.entity_id != "spy": continue
		if agent.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and not agent.can_target(agent.target_entity):
			agent._clear_current_order()
		for i in range(agent.orders.size() - 1, -1, -1):
			var cmd: Dictionary = agent.orders[i]
			if cmd.mode == Unit.OrderMode.ATTACK_TARGET and cmd.value is Building and not agent.can_target(cmd.value):
				agent.orders.remove_at(i)
	hud_dirty.emit()

func can_queue_item(t: int, item_id: String) -> bool:
	var d: Dictionary = GameData.BUILDINGS.get(item_id, GameData.UNITS.get(item_id, {}))
	if d.is_empty() or not _has_production_access(t, d, production_faction(t, d)): return false
	return item_id != "wing" or _free_air_slots(t) > 0

func _free_air_slots(t: int) -> int:
	return GameData.AIR_SLOTS * count_building_type(t, "airfield") - count_unit_type(t, "wing") - get_item_queue_count(t, "wing")

func occupied_air_slots(base: Building) -> Array[int]:
	var slots: Array[int] = []
	for u in units:
		if u.entity_id == "wing" and u.team == base.team and u.airfield == base:
			slots.append(u.air_slot)
	return slots

func reserve_air_slot(plane: Unit) -> void:
	plane.airfield = null
	plane.air_slot = -1
	var nearest := INF
	for b in buildings:
		if b.entity_id != "airfield" or b.team != plane.team: continue
		var distance := b.position.distance_squared_to(plane.position)
		if distance >= nearest: continue
		var occupied := occupied_air_slots(b)
		for slot in GameData.AIR_SLOTS:
			if slot in occupied: continue
			plane.airfield = b
			plane.air_slot = slot
			nearest = distance
			break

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

func enqueue_item(t: int, item_id: String, batch := false) -> bool:
	var track := get_track_for_item(item_id)
	if track == "": return false
	var q := get_queue(t, track)
	if not q.is_empty() and q[0].id == item_id and q[0].paused:
		q[0].paused = false
	else:
		if not can_queue_item(t, item_id): return false
		if track == "building" and get_ready_building(t) != "": return false
		var capacity := 1 if track == "building" else 12
		var count := mini(5 if batch else 1, capacity - q.size())
		if item_id == "wing": count = mini(count, _free_air_slots(t))
		if count <= 0: return false
		var item: Dictionary = GameData.BUILDINGS[item_id] if track == "building" else GameData.UNITS[item_id]
		var source := production_faction(t, item)
		for i in count:
			q.append({
				"id": item_id, "faction": source, "cost": int(item.cost),
				"paid": 0, "progress": 0.0, "duration": float(item.build_time), "paused": false,
			})
	if t == GameData.Team.PLAYER:
		AudioSynth.play("click")
		hud_dirty.emit()
	return true

func toggle_pause_or_cancel(t: int, item_id: String, batch := false) -> void:
	var track := get_track_for_item(item_id)
	if track == "": return
	if track == "building" and get_ready_building(t) == item_id:
		_clear_ready_building(t)
		refund_credits(t, int(GameData.BUILDINGS[item_id].cost))
		if t == GameData.Team.PLAYER: AudioSynth.play("sell")
		return

	# A single gesture may touch the active order only once.
	var q := get_queue(t, track)
	var limit := 5 if batch else 1
	var changed := 0
	var refund := 0
	for i in range(q.size() - 1, -1, -1):
		var entry: Dictionary = q[i]
		if entry.id != item_id: continue
		changed += 1
		if i == 0 and not entry.paused:
			entry.paused = true
		else:
			refund += int(entry.paid)
			q.remove_at(i)
		if changed == limit: break
	if changed == 0: return
	if refund > 0: refund_credits(t, refund)
	elif t == GameData.Team.PLAYER: hud_dirty.emit()
	if t == GameData.Team.PLAYER: AudioSynth.play("click")

func cancel_queue(t: int, track: String) -> void:
	var q := get_queue(t, track)
	var refund := 0
	for entry in q:
		refund += int(entry.paid)
	q.clear()
	if track == "building" and get_ready_building(t) != "":
		refund += int(GameData.BUILDINGS[get_ready_building(t)].cost)
		_clear_ready_building(t)
	if refund > 0: refund_credits(t, refund)
	elif t == GameData.Team.PLAYER: hud_dirty.emit()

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
				if built.has("wall_line"):
					_place_wall_segment(t, built.wall_line)
				elif t == GameData.Team.PLAYER:
					AudioSynth.play("ready")
					status_message.emit("建造完成: %s (点击图标放置在地图上)" % GameData.faction_item(GameData.BUILDINGS[built.id], built.faction, team_state[t].country).name, Color(0.35, 0.95, 0.45))
					hud_dirty.emit()

		for track in ["infantry", "vehicle"]:
			var q := get_queue(t, track)
			if q.is_empty(): continue
			var entry: Dictionary = q[0]
			var producer := GameData.producer_for(GameData.UNITS[entry.id])
			var origin: String = "both" if entry.id in team_state[t].stolen_plans else entry.faction
			var fac_count := maxi(1, count_building_type(t, producer, origin))
			var speed_mult: float = minf(2.0, 1.0 + float(fac_count - 1) * 0.25) * power_mult
			if _advance_queue_entry(t, entry, delta * speed_mult):
				var factory := find_primary_building(t, producer, origin)
				if not _spawn_produced_unit(t, entry.id, factory): continue
				q.remove_at(0)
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

func ground_exit(factory: Building, radius: float) -> Vector2:
	var front := factory.position + Vector2(0.0, factory.get_pixel_half_size().y + 20.0)
	var best := Vector2.INF
	var distance := INF
	for cell in EntityBase.Logistics.exit_cells(factory):
		var point := battle_map.cell_to_world(cell)
		var d := point.distance_squared_to(front)
		if d >= distance or not EntityBase.Logistics.has_space(self, cell, radius): continue
		distance = d
		best = point
	return best

func _spawn_produced_unit(t: int, u_id: String, fac_b: Building) -> bool:
	var prod_b_id := fac_b.entity_id
	var spawn_world := fac_b.position
	if prod_b_id == "dock":
		spawn_world = EntityBase.Logistics.launch_position(fac_b, GameData.UNITS[u_id].radius)
		if spawn_world == Vector2.INF: return false
	elif not GameData.UNITS[u_id].get("is_air", false):
		spawn_world = ground_exit(fac_b, GameData.UNITS[u_id].radius)
		if spawn_world == Vector2.INF: return false
	var u: Unit = spawn_unit(t, u_id, spawn_world, fac_b.faction)
	if prod_b_id in team_state[t].training_sites: u.gain_xp(GameData.VETERAN_XP)
	team_state[t].stats.units_built += 1
	if prod_b_id == "barracks": _clone_infantry(u)
	if u_id == "wing":
		fac_b = u.airfield
		u.position = u.parking_position()
	if u.can_harvest or fac_b.rally_point == fac_b.position: return true
	var rally := fac_b.rally_point
	if prod_b_id == "dock" and not u.can_travel_to(rally): return true
	if prod_b_id in ["barracks", "war_factory"]:
		rally += Vector2(randf_range(-24.0, 24.0), randf_range(-24.0, 24.0))
	u.order_move(rally)
	return true

func _clone_infantry(original: Unit) -> void:
	var centers: Array[Building] = []
	for center in buildings:
		if center.entity_id != "cloning_center" or center.team != original.team or not center.is_alive or not center.is_powered(): continue
		if center.is_primary: centers.push_front(center)
		else: centers.append(center)
	for center in centers:
		for cell in EntityBase.Logistics.exit_cells(center):
			if not EntityBase.Logistics.has_space(self, cell): continue
			var copy := spawn_unit(original.team, original.entity_id, battle_map.cell_to_world(cell), original.faction)
			if original.xp > 0: copy.gain_xp(original.xp)
			team_state[original.team].stats.units_built += 1
			if copy.can_travel_to(center.rally_point): copy.order_move(center.rally_point)
			return
	if original.team == GameData.Team.PLAYER and not centers.is_empty():
		status_message.emit("复制中心出口受阻，本次未复制", Color.ORANGE)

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
				if is_instance_valid(u) and u.is_alive and (not u.is_air or u.is_parachuting()) and u.global_position.distance_to(cell_center) < (u.radius + 14.0):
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
	ground_entities.add_child(b)
	buildings.append(b)
	battle_map.set_building_footprint(origin, b.grid_size, true)

	if not is_free_spawn:
		team_state[t]["stats"]["buildings_built"] = int(team_state[t]["stats"]["buildings_built"]) + 1
		_clear_ready_building(t)
		if t == GameData.Team.PLAYER:
			AudioSynth.play("place")

	# Auto-set primary if first of its kind
	if b_id in ["con_yard", "barracks", "war_factory", "dock", "airfield", "cloning_center"] and count_building_type(t, b_id) == 1:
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
				if is_instance_valid(u) and u.is_alive and u != ignore_unit and (not u.is_air or u.is_parachuting()) and u.global_position.distance_to(cell_center) < (u.radius + 14.0):
					return false
	return true

func deploy_mcv(mcv: Unit) -> bool:
	if mcv == null or not mcv.is_alive or mcv.entity_id != "mcv" or not mcv.deployment_available():
		return false
	var center_cell := battle_map.world_to_cell(mcv.global_position)
	if not can_deploy_at(center_cell, mcv):
		if mcv.team == GameData.Team.PLAYER:
			status_message.emit("无法展开基地车: 周围地形不平坦或被占用!", Color(1.0, 0.45, 0.25))
		return false
	var origin := center_cell - Vector2i.ONE
	var t: int = mcv.team
	var selected := mcv in selected_entities
	_remove_entity(mcv)
	var yard := place_building(t, "con_yard", origin, true, mcv.faction)
	yard.hp = yard.max_hp * mcv.get_hp_ratio()
	if t == GameData.Team.PLAYER:
		if selected: _add_to_selection(yard)
		AudioSynth.play("place")
	return true

func sale_value(b: Building) -> int:
	return roundi(float(b.cost) * 0.5 * maxf(0.25, b.get_hp_ratio()))

func sell_building(b: Building) -> void:
	if not is_instance_valid(b) or not b.is_alive or b.is_queued_for_deletion() or b.def_data.tab == "neutral": return
	EntityBase.Logistics.unload(b)
	if not b.passengers.is_empty(): return
	var refund := sale_value(b)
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
	if t == GameData.Team.NEUTRAL or b_id not in ["con_yard", "barracks", "war_factory", "dock", "airfield", "cloning_center"]:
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
	var new_access := []
	if new_team == GameData.Team.PLAYER:
		for item in GameData.UNITS.values():
			if can_queue_item(new_team, item.id): continue
			if GameData.producer_for(item) == b.entity_id or b.def_data.get("provides") in item.requires:
				new_access.append(item.id)
	EntityBase.Logistics.unload(b)
	b.capture_by(new_team)
	for u in units:
		if b.entity_id == "tesla_coil" and u.entity_id == "tesla_trooper" and u.team == old_team:
			u.cancel_charging(b)
		if u.entity_id != "spy" and (not u.can_capture or allied(old_team, u.team) == allied(new_team, u.team)): continue
		u.cancel_site_orders(b)
	_ensure_primary(old_team, b.entity_id, b.faction)
	_ensure_primary(new_team, b.entity_id, b.faction)
	_recheck_production(old_team)
	if old_team == GameData.Team.PLAYER:
		_forget_entity(b)
	_recompute_power(old_team)
	_recompute_power(new_team)
	_update_fog()
	if new_team == GameData.Team.PLAYER:
		var names := PackedStringArray()
		for id in new_access:
			if not can_queue_item(new_team, id): continue
			var item: Dictionary = GameData.UNITS[id]
			names.append(GameData.faction_item(item, production_faction(new_team, item), team_state[new_team].country).name)
		if not names.is_empty():
			status_message.emit("接管%s · 可生产%s" % [b.display_name, "、".join(names)], Color(1.0, 0.85, 0.25))
	hud_dirty.emit()

func spawn_unit(t: int, u_id: String, pos: Vector2, origin_faction := "") -> Unit:
	var u := Unit.new()
	var faction: String = GameData.UNITS[u_id].faction
	if faction == "both": faction = get_team_faction(t) if origin_faction.is_empty() else origin_faction
	u.setup(u_id, t, faction, pos, self)
	u.died.connect(_on_entity_died)
	ground_entities.add_child(u)
	u._scan_timer = (units.size() % 8) * 0.03125
	units.append(u)
	if u_id == "wing": reserve_air_slot(u)
	_max_unit_radius = maxf(_max_unit_radius, u.radius)
	index_unit(u)
	u.set_notify_local_transform(true)
	if u_id == "kirov" and t == GameData.Team.PLAYER:
		status_message.emit("基洛夫空艇已出厂 · Kirov Reporting!", Color(1.0, 0.45, 0.28))
	return u

func launch_airdrop(site: Building, target: Vector2) -> bool:
	if not is_instance_valid(site) or not site.is_alive or site.is_queued_for_deletion() or not site.drop_ready(): return false
	var zone := EntityBase.Logistics.drop_zone(self, battle_map.world_to_cell(target))
	if zone.is_empty(): return false
	var infantry := "gi" if get_team_faction(site.team) == "allied" else "conscript"
	if site.entity_id == "airfield":
		team_state[site.team].national_drop = GameData.SUPPORT_COOLDOWN
	else:
		site.drop_left = GameData.SUPPORT_COOLDOWN
	for cell in zone:
		var unit := spawn_unit(site.team, infantry, battle_map.cell_to_world(cell))
		unit.begin_descent()
	if site.team == GameData.Team.PLAYER:
		fx.spawn_move_marker(target, false)
		AudioSynth.play("move")
		status_message.emit("空降部队抵达 · %d 人" % zone.size(), Color.LIGHT_GREEN)
		hud_dirty.emit()
	return true

func _tick_sabotage(delta: float) -> void:
	for t in team_state:
		var state: Dictionary = team_state[t]
		for timer in ["blackout", "radar_jam"]:
			if state[timer] <= 0.0: continue
			var was_offline := not has_sufficient_power(t)
			state[timer] = maxf(0.0, state[timer] - delta)
			if state[timer] == 0.0:
				_sync_power_status(t, was_offline)
				_update_fog()
				hud_dirty.emit()

func _recompute_power(t: int) -> void:
	if t == GameData.Team.NEUTRAL: return
	var was_offline := not has_sufficient_power(t)
	var prod: int = 0
	var cons: int = 0
	var timers := {}
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.team == t:
			if b.entity_id in GameData.POWER_COOLDOWNS:
				timers[b.entity_id] = team_state[t].power_timers.get(b.entity_id, GameData.POWER_COOLDOWNS[b.entity_id])
			if b.power_delta >= 0:
				prod += b.power_delta
			else:
				cons += -b.power_delta
	team_state[t].power_timers = timers
	team_state[t]["power_produced"] = prod
	team_state[t]["power_consumed"] = cons
	_sync_power_status(t, was_offline)

func _sync_power_status(t: int, was_offline: bool) -> void:
	var sufficient := has_sufficient_power(t)
	if was_offline and sufficient:
		for u in units:
			if u.team == t and u.entity_id == "tesla_trooper": u.cancel_charging()

	if t == GameData.Team.PLAYER:
		if selected_power != "" and not power_ready(t, selected_power): set_cursor_mode(CursorMode.NORMAL)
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

func _warp_destination(u: Unit, desired: Vector2, reserved: Dictionary) -> Vector2:
	var center := battle_map.world_to_cell(desired)
	for r in range(6):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r: continue
				var cell := center + Vector2i(dx, dy)
				if cell in reserved or not battle_map.in_bounds(cell): continue
				if u.is_naval():
					if not battle_map.water_passable(cell, u.entity_id == "ferry"): continue
				elif not u.is_air and not battle_map.is_walkable_tile(cell): continue
				var point := battle_map.cell_to_world(cell)
				var free := true
				for other in nearby_units(point, u.radius + _max_unit_radius):
					if other == u or not other.is_alive or other.is_air != u.is_air: continue
					if point.distance_to(other.position) < u.radius + other.radius:
						free = false
						break
				if not free: continue
				reserved[cell] = true
				return point
	return Vector2.INF

func _apply_support(t: int, id: String, target_pos: Vector2, squad: Array[Unit]) -> bool:
	if id == "chronosphere":
		var candidates: Array[Unit] = []
		for u in (_get_selected_units() if t == GameData.Team.PLAYER else squad):
			if u.team == t and u.is_alive and not u.is_parachuting() and u.entity_id != "wing": candidates.append(u)
		var max_count: int = mini(8, candidates.size())
		if max_count == 0:
			if t == GameData.Team.PLAYER:
				status_message.emit("时空传送就绪，但没有可传送的战斗部队!", Color(0.55, 0.85, 1.0))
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
				status_message.emit("目标区域无法着陆，超时空传送已取消!", Color(1.0, 0.55, 0.25))
			return false
		for entry in destinations:
			var u: Unit = entry.unit
			var dest: Vector2 = entry.dest
			fx.spawn_beam(u.global_position, dest, Color(0.40, 0.92, 1.0), 3.2)
			u.position = dest
			u.order_stop()
			if u.grip_left > 0.0: u.break_grip()
		# Both ends may be in the same transfer.
		for entry in destinations:
			var moved: Unit = entry.unit
			moved.check_control_link()
			if moved.controller != null: moved.controller.check_control_link()
		fx.spawn_popup(target_pos, "超时空传送!", Color(0.45, 0.94, 1.0))
		AudioSynth.play("prism", 1.0)
	else:
		# Iron Curtain 14s invulnerability in 140px radius
		var rad2: float = 140.0 * 140.0
		for u in get_team_units(t):
			if not u.is_infantry and u.global_position.distance_squared_to(target_pos) <= rad2:
				u.iron_curtain_timer = 14.0
				u.chrono_slow_timer = 0.0
				u.chrono_primed = false
				u.chrono_lock = 0.0
				if u.parasite_team >= 0: u.purge_parasite()
				if u.controller != null: u.controller.release_control()
				if u.grip_left > 0.0: u.break_grip()
				if not u.demolition.is_empty(): u.disarm()
				u.queue_redraw()
		for b in get_team_buildings(t):
			if b.global_position.distance_squared_to(target_pos) <= rad2 + b.radius * b.radius:
				b.iron_curtain_timer = 14.0
				if not b.demolition.is_empty(): b.disarm()
				b.queue_redraw()
		fx.spawn_popup(target_pos, "铁幕护盾激活 (14秒无敌)!", Color(1.0, 0.36, 0.30))
		AudioSynth.play("tesla", 1.0)

	return true

func _process_superweapons(delta: float) -> void:
	for t in team_state:
		if team_state[t].country == "美国":
			if not has_building_type(t, "airfield"):
				team_state[t].national_drop = GameData.SUPPORT_COOLDOWN
			elif has_sufficient_power(t) and team_state[t].national_drop > 0:
				team_state[t].national_drop = maxf(0.0, team_state[t].national_drop - delta)
				if t == GameData.Team.PLAYER and team_state[t].national_drop == 0:
					status_message.emit("空降部队就绪 · 选中空指部后按部署键", Color.LIGHT_GREEN)
					hud_dirty.emit()
		if not has_sufficient_power(t): continue
		var timers: Dictionary = team_state[t].power_timers
		for id in timers:
			if timers[id] <= 0.0: continue
			timers[id] = maxf(0.0, timers[id] - delta)
			if t == GameData.Team.PLAYER and timers[id] == 0.0:
				AudioSynth.play("ready")
				status_message.emit("%s充能完毕" % GameData.BUILDINGS[id].name, Color.LIGHT_GREEN)
				hud_dirty.emit()

# -----------------------------------------------------------------------------
# Combat, Targeting, Separation & Damage
# -----------------------------------------------------------------------------
func spotted(target: EntityBase, observer: int) -> bool:
	if target is Unit and target.hidden_from(observer): return false
	if not fog_of_war.fog_enabled: return true
	if allied(observer, 0): return fog_of_war.is_world_visible(target.position)
	return target in commanders[observer]._contacts

func find_best_target(from_pos: Vector2, max_range: float, my_team: int, prefer_units: bool, weapon: Dictionary = {}, shooter: Unit = null) -> EntityBase:
	var best: EntityBase = null
	var best_score: float = INF
	var r2: float = max_range * max_range
	var min_range: float = float(weapon.get("min_range", 0.0))

	for u in nearby_units(from_pos, max_range):
		var d2 := from_pos.distance_squared_to(u.global_position)
		if d2 > r2 or not u.is_alive or allied(u.team, my_team):
			continue
		var active := shooter.get_active_weapon(u) if shooter != null else weapon
		var active_min: float = active.get("min_range", 0.0)
		if d2 < active_min * active_min: continue
		var reach: float = active.get("range", max_range)
		var needs_chase := shooter != null and d2 > reach * reach
		if needs_chase and shooter.order_mode == Unit.OrderMode.IDLE: continue
		if not u.can_be_hit_by(active) or (shooter != null and not shooter.has_firing_line(u, active)): continue
		if spotted(u, my_team):
			var sc: float = d2 * (0.75 if prefer_units else 0.90)
			if bool(weapon.get("prefer_vehicles", false)) and u is Unit and (u as Unit).can_be_infested_by(my_team):
				sc *= 0.25
			if needs_chase: sc += r2 * 2.0
			if sc < best_score:
				best_score = sc
				best = u

	if weapon.get("air_only", false) or weapon.get("infantry_only", false):
		return best

	for b in buildings:
		if not is_instance_valid(b) or not b.is_alive or b.team == GameData.Team.NEUTRAL or allied(b.team, my_team):
			continue
		if not b.can_be_hit_by(weapon): continue
		var center_dist: float = from_pos.distance_to(b.global_position)
		var dist: float = center_dist - b.radius
		var needs_chase: bool = shooter != null and dist > weapon.get("range", max_range)
		if needs_chase and shooter.order_mode == Unit.OrderMode.IDLE: continue
		if dist <= max_range and (min_range <= 0.0 or center_dist >= min_range) and spotted(b, my_team):
			if shooter != null and not shooter.has_firing_line(b, weapon): continue
			var sc: float = dist * dist * (1.25 if prefer_units else 1.0)
			if needs_chase: sc += r2 * 2.0
			if sc < best_score:
				best_score = sc
				best = b
	return best

func specialist_detects(target: Unit, observer: int, sensor: String) -> bool:
	var radius: int = GameData.UNITS.guard_dog.sight if sensor == "detect_spy" else GameData.UNITS.dolphin.sight
	for detector in nearby_units(target.position, radius * GameData.TILE_SIZE):
		if not detector.is_alive or detector.chrono_lock > 0.0 or not allied(detector.team, observer): continue
		if not detector.def_data.get(sensor, false): continue
		if detector.position.distance_to(target.position) > detector.sight_range * GameData.TILE_SIZE: continue
		if sensor == "sonar" and not battle_map.clear_water_line(detector.position, target.position, target): continue
		return true
	return false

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
			if b.entity_id == "prism_tower" and b._fire_cd <= 0.0 and not b.is_queued_for_deletion() and b.is_powered():
				if b.global_position.distance_to(source_tower.global_position) <= link_range:
					res.append(b)
	var origin := source_tower.global_position
	res.sort_custom(func(a: Building, b: Building):
		var da := origin.distance_squared_to(a.global_position)
		var db := origin.distance_squared_to(b.global_position)
		return da < db if da != db else a.get_index() < b.get_index())
	if res.size() > 3: res.resize(3)
	return res

func _play_weapon_audio(proj_type: String, attacker: EntityBase, muzzle_pos: Vector2) -> void:
	var audible: bool = attacker.team == GameData.Team.PLAYER or fog_of_war.is_world_visible(muzzle_pos)
	if not audible:
		return
	if proj_type in ["bite", "grip", "echo", "charge"]: return
	if proj_type == "bullet":
		AudioSynth.play("bullet", -6.0)
	elif proj_type in ["rocket", "v3_missile", "salvo", "air_strike"]:
		AudioSynth.play("rocket", -3.0)
	elif proj_type in ["prism", "heat_ray", "control"]:
		AudioSynth.play("prism", -2.0)
	elif proj_type == "tesla":
		AudioSynth.play("tesla", -2.0)
	else:
		AudioSynth.play("cannon", -3.0)

func fire_weapon(attacker: EntityBase, target: EntityBase, weapon: Dictionary, muzzle_pos: Vector2, dmg_override: float = -1.0) -> void:
	if attacker == null or target == null or not target.is_alive or allied(attacker.team, target.team) or not target.can_be_hit_by(weapon):
		return
	var dmg: float = dmg_override if dmg_override > 0.0 else float(weapon.get("damage", 20.0))
	var dmg_type: String = str(weapon.get("damage_type", "cannon"))
	var proj_type: String = str(weapon.get("proj_type", "shell"))
	var splash: float = float(weapon.get("splash", 0.0))

	_play_weapon_audio(proj_type, attacker, muzzle_pos)

	if proj_type == "control":
		(attacker as Unit).take_control(target as Unit)
		return
	if proj_type == "charge":
		target.plant_charge(attacker, dmg)
		return

	# Instant beam / lightning weapons
	if proj_type in ["bite", "grip", "echo", "radiation"]:
		var tint := Color("ffd6a1")
		if proj_type == "radiation": tint = Color("94e84e")
		if proj_type == "grip":
			tint = Color("df8af2")
			if target.iron_curtain_timer <= 0.0 and attacker.sonar_mark <= 0.0:
				(target as Unit).grip_left = weapon.cooldown
				(target as Unit).gripped_by = attacker
		elif proj_type == "echo":
			tint = Color("68f9fb")
			if target.iron_curtain_timer <= 0.0:
				var contact := target as Unit
				contact.sonar_mark = weapon.reveal_time
				if is_instance_valid(contact.target_entity) and contact.target_entity is Unit:
					var victim := contact.target_entity as Unit
					if victim.gripped_by == contact: victim.break_grip()
		fx.spawn_beam(muzzle_pos, target.position, tint, 2.0)
		target.take_damage(dmg, dmg_type, attacker.team, attacker)
		return
	if proj_type == "prism" or proj_type == "heat_ray" or proj_type == "chrono_beam":
		var beam_col := Color(0.55, 0.94, 1.0) if proj_type == "prism" else (Color(0.35, 0.95, 1.0) if proj_type == "chrono_beam" else Color(1.0, 0.55, 0.18))
		fx.spawn_beam(muzzle_pos, target.global_position, beam_col, 3.0)
		if proj_type == "chrono_beam" and target is Unit and target.iron_curtain_timer <= 0.0:
			if target.chrono_slow_timer > 0.0 and not target.is_parachuting():
				if target.chrono_primed:
					target.erase_from_time(attacker)
					return
				target.chrono_primed = true
				target.chrono_lock = weapon.cooldown
			target.chrono_slow_timer = 2.4
		if splash > 1.0:
			apply_area_damage(target.global_position, splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)))
		else:
			target.take_damage(dmg, dmg_type, attacker.team, attacker)
		var splits: int = int(weapon.get("chain_splits", 0))
		if splits > 0:
			var origin := target.global_position
			var candidates: Array[Unit] = []
			for u in nearby_units(origin, 110.0):
				if u == target or not u.is_alive or allied(u.team, attacker.team): continue
				if origin.distance_squared_to(u.position) > 110.0 * 110.0: continue
				if u.can_be_hit_by(weapon) and spotted(u, attacker.team): candidates.append(u)
			candidates.sort_custom(func(a: Unit, b: Unit):
				var da := origin.distance_squared_to(a.position)
				var db := origin.distance_squared_to(b.position)
				return da < db if da != db else a.get_index() < b.get_index())
			for u in candidates:
				if splits == 0: break
				if not u.is_alive or allied(u.team, attacker.team): continue
				fx.spawn_beam(origin, u.position, Color(0.65, 0.96, 1.0), 1.8)
				u.take_damage(dmg * 0.50, dmg_type, attacker.team, attacker)
				splits -= 1
		return
	elif proj_type == "tesla":
		fx.spawn_tesla_arc(muzzle_pos, target.global_position, 3.0)
		if splash > 1.0:
			apply_area_damage(target.global_position, splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)))
		else:
			target.take_damage(dmg, dmg_type, attacker.team, attacker)
		return
	_launch_rounds(attacker, target, target.position, weapon, muzzle_pos, dmg)

func fire_weapon_at_pos(attacker: EntityBase, target_pos: Vector2, weapon: Dictionary, muzzle_pos: Vector2, dmg_override: float = -1.0) -> void:
	if attacker == null or not attacker.is_alive or not GameData.can_force_fire(weapon):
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
	_launch_rounds(attacker, null, target_pos, weapon, muzzle_pos, dmg)

func _launch_rounds(attacker: EntityBase, target: EntityBase, point: Vector2, weapon: Dictionary, muzzle: Vector2, damage: float) -> void:
	if weapon.proj_type == "air_strike":
		if not fx.has_sortie(attacker):
			fx.launch_sortie(attacker, muzzle, target, point, damage, target == null)
		return
	if weapon.proj_type in ["dual_shell", "salvo"]:
		var perp := muzzle.direction_to(point).orthogonal() * 5.0
		for side in [-1, 1]:
			var offset := perp * float(side)
			fx.spawn_projectile(muzzle + offset, target, point + offset, weapon, attacker.team, damage * 0.55, attacker, target == null)
	else:
		fx.spawn_projectile(muzzle, target, point, weapon, attacker.team, damage, attacker, target == null)

func apply_area_damage(center: Vector2, splash_rad: float, base_dmg: float, dmg_type: String, attacker_team: int, attacker_ref: EntityBase = null, hit_air: bool = false, force_fire: bool = false, air_only := false) -> void:
	if hit_air:
		for plane in fx.planes.values():
			if allied(plane.carrier.team, attacker_team): continue
			var distance: float = center.distance_to(plane.position)
			if distance <= splash_rad:
				fx.hit_plane(plane, base_dmg * lerpf(1.0, 0.4, distance / splash_rad))
	for u in nearby_units(center, splash_rad + _max_unit_radius):
		if not is_instance_valid(u) or not u.is_alive or allied(u.team, attacker_team):
			continue
		if u.def_data.get("submerged", false) or (u.is_air and not hit_air) or (air_only and not u.is_air):
			continue
		var d: float = center.distance_to(u.global_position)
		if d <= splash_rad + u.radius:
			var falloff: float = lerpf(1.0, 0.40, clampf(d / maxf(1.0, splash_rad), 0.0, 1.0))
			u.take_damage(base_dmg * falloff, dmg_type, attacker_team, attacker_ref)
	if air_only: return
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
	for other in nearby_units(u.position, (u.radius + _max_unit_radius) * 1.1):
		if other == u or not is_instance_valid(other) or not other.is_alive or other.is_air != u.is_air:
			continue
		var check_r := (u.radius + other.radius) * 1.1
		var diff: Vector2 = u.global_position - other.global_position
		var d2: float = diff.length_squared()
		if d2 <= 0.01:
			push.x += 1.0 if u.get_instance_id() < other.get_instance_id() else -1.0
		elif d2 < check_r * check_r:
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
	if is_instance_valid(entity.last_attacker) and entity.last_attacker.is_alive and entity.last_attacker.team == killer_team and not allied(killer_team, entity.team):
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
		record_losses(u.team, killer_team, 1)
		_remove_entity(u)
		hud_dirty.emit()

func record_losses(team: int, killer_team: int, count: int) -> void:
	team_state[team].stats.units_lost += count
	if team_state.has(killer_team) and not allied(killer_team, team):
		team_state[killer_team].stats.units_killed += count

func _forget_entity(ent: EntityBase) -> void:
	if ent in selected_entities:
		if cursor_mode == CursorMode.AIRDROP and ent.entity_id in ["airstrip", "airfield"]: set_cursor_mode(CursorMode.NORMAL)
		ent.set_selected(false)
		selected_entities.erase(ent)
	for g in control_groups.keys():
		(control_groups[g] as Array).erase(ent)

func _remove_entity(ent: EntityBase) -> void:
	_forget_entity(ent)
	if ent.is_building():
		var b := ent as Building
		buildings.erase(b)
		for agent in units:
			if agent.entity_id == "spy" or agent.can_capture: agent.cancel_site_orders(b)
			if b.entity_id == "tesla_coil" and agent.entity_id == "tesla_trooper": agent.cancel_charging(b)
		_ensure_primary(b.team, b.entity_id, b.faction)
		_recheck_production(b.team)
		battle_map.set_building_footprint(b.grid_origin, b.grid_size, false)
	else:
		var u := ent as Unit
		if u.entity_id == "carrier": fx.remove_sortie(u)
		if u.entity_id == "squid": u.target_entity = null
		if u.controlled_unit != null: u.release_control()
		if u.controller != null: u.controller.release_control()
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
	_tick_sabotage(delta)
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

func shroud_zones(observer: int) -> Array:
	var zones := []
	if fog_of_war.fog_enabled:
		for b in buildings:
			if b.entity_id == "shroud_generator" and not allied(observer, b.team) and b.is_alive and b.is_powered():
				zones.append({"cell": battle_map.world_to_cell(b.position), "sight": b.sight_range})
	return zones

func _inside_shroud(pos: Vector2, zones: Array) -> bool:
	if zones.is_empty(): return false
	var cell := battle_map.world_to_cell(pos)
	for zone in zones:
		if cell.distance_squared_to(zone.cell) <= zone.sight * zone.sight: return true
	return false

func _update_fog() -> void:
	var satellite := false
	var sources: Array = []
	for b in buildings:
		if b.is_alive and allied(b.team, 0):
			if b.entity_id == "spy_satellite" and b.is_powered(): satellite = true
			sources.append({"cell": battle_map.world_to_cell(b.position), "sight": b.sight_range})
	for u in units:
		if is_instance_valid(u) and u.is_alive and allied(u.team, 0):
			sources.append({"cell": battle_map.world_to_cell(u.global_position), "sight": u.sight_range})
	var zones := shroud_zones(0)
	fog_of_war.recompute(sources, satellite, zones)
	_sensor_warnings.clear()
	for b in buildings:
		b.visible = allied(b.team, 0)
		if b.visible and b.entity_id == "sensor": _sensor_warnings.merge(incoming_orders(b))
		if not b.visible and not fog_of_war.is_cell_explored(battle_map.world_to_cell(b.position)) and _inside_shroud(b.position, zones): continue
		for dy in b.grid_size.y:
			if b.visible: break
			for dx in b.grid_size.x:
				if fog_of_war.is_cell_explored(b.grid_origin + Vector2i(dx, dy)):
					b.visible = true
					break
	tactical_overlay.queue_redraw()

func incoming_orders(sensor: Building) -> Dictionary:
	var warnings := {}
	if not sensor.is_alive or not sensor.is_powered(): return warnings
	var reach := sensor.sight_range * GameData.TILE_SIZE
	for u in units:
		if not u.is_alive or allied(sensor.team, u.team) or u.hidden_from(sensor.team) or u.returning: continue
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
		if goal.distance_to(sensor.position) > reach or u.position.distance_to(goal) < GameData.TILE_SIZE: continue
		var cell := battle_map.world_to_cell(goal)
		if not warnings.has(cell): warnings[cell] = goal.direction_to(u.position)
	return warnings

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
	var totals := {"units_built": 0, "units_lost": 0, "units_killed": 0, "buildings_built": 0, "buildings_destroyed": 0, "credits_earned": 0, "ore_delivered": 0, "ore_bonus": 0}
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
	if what in [NOTIFICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_box_selecting = false
		_wall_start = Vector2i(-1, -1)
		_last_clicked_entity = null
		_last_select_key = -1
		tactical_overlay.queue_redraw()

func select_power(id: String) -> void:
	if not power_ready(GameData.Team.PLAYER, id): return
	set_cursor_mode(CursorMode.SUPERWEAPON if GameData.BUILDINGS[id].has("superweapon") else CursorMode.SUPPORT)
	selected_power = id
	AudioSynth.play("click")

func set_cursor_mode(mode: int) -> void:
	if mode == CursorMode.PLACE_BUILDING and get_ready_building(GameData.Team.PLAYER).is_empty(): return
	_box_selecting = false
	_wall_start = Vector2i(-1, -1)
	_last_clicked_entity = null
	selected_power = ""
	cursor_mode = mode
	tactical_overlay.queue_redraw()

func handle_world_input(event: InputEvent) -> void:
	if match_ended:
		return

	if camera != null and (event is InputEventMouseButton or event is InputEventMouseMotion):
		if camera.handle_camera_input(event): cancel_action()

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
		KEY_P, KEY_F:
			if _get_selected_units().is_empty(): return
			set_cursor_mode(CursorMode.PATROL if kc == KEY_P else CursorMode.FOLLOW)
			status_message.emit("巡逻 · 点击终点" if kc == KEY_P else "跟随 · 点击己方或盟友单位", Color.SKY_BLUE)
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
		KEY_S, KEY_G:
			var squad := _get_selected_units()
			if squad.is_empty(): return
			if cursor_mode in [CursorMode.ATTACK_MOVE, CursorMode.PATROL, CursorMode.FOLLOW, CursorMode.FORCE_FIRE]:
				set_cursor_mode(CursorMode.NORMAL)
			for u in squad:
				if kc == KEY_S: u.order_stop()
				else: u.order_guard()
			status_message.emit(("停止" if kc == KEY_S else "警戒") + " · %d 个单位" % squad.size(), Color.SKY_BLUE)
			AudioSynth.play("select")
			hud_dirty.emit()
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
	var troops := get_team_units(GameData.Team.PLAYER)
	for unit in troops:
		if unit.entity_id != "mcv": continue
		camera.jump_to(unit.position)
		_clear_selection()
		_add_to_selection(unit)
		hud_dirty.emit()
		return null
	if not troops.is_empty(): camera.jump_to(troops[0].global_position)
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
	var waiting_h: Array[Unit] = []
	var busy_h: Array[Unit] = []
	for u in get_team_units(GameData.Team.PLAYER):
		if u.can_harvest:
			if u.order_mode == Unit.OrderMode.IDLE:
				idle_h.append(u)
			elif u.waiting_for_ore_route():
				waiting_h.append(u)
			else:
				busy_h.append(u)
	var harvs: Array[Unit] = idle_h + waiting_h + busy_h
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
	status_message.emit("采矿车 (%d/%d) · %s · 载矿 $%d" % [(_harv_cycle_idx - 1) % harvs.size() + 1, harvs.size(), target_h.harvest_status(), target_h.cargo], Color(0.98, 0.82, 0.25))
	hud_dirty.emit()
	return target_h

func dispatch_unit_repair(world_pos: Vector2, append := false) -> bool:
	var unit := _pick_entity_at(world_pos) as Unit
	if unit == null or unit.team != GameData.Team.PLAYER or not EntityBase.Logistics.needs_service(unit): return false
	var helpers: Array[Unit] = []
	for u in get_team_units(unit.team):
		if not u.is_repair_vehicle(): continue
		if u.order_mode == Unit.OrderMode.SERVICE and u.target_entity == unit: return true
		if append or u.order_mode not in [Unit.OrderMode.SERVICE, Unit.OrderMode.SEEK_SERVICE]: helpers.append(u)
	var helper := EntityBase.Logistics.nearest_service(unit, helpers) as Unit
	if helper != null:
		helper.issue(Unit.OrderMode.SERVICE, unit, append)
		fx.spawn_move_marker(unit.position, false)
		status_message.emit("已指派%s维修%s" % [helper.display_name, unit.display_name], Color.LIGHT_GREEN)
		return true
	var facility := EntityBase.Logistics.nearest_service(unit, get_team_buildings(unit.team))
	if facility != null:
		unit.issue(Unit.OrderMode.SEEK_SERVICE, facility, append)
		fx.spawn_move_marker(facility.position, false)
		status_message.emit("%s前往%s" % [unit.display_name, facility.display_name], Color.LIGHT_GREEN)
		return true
	var missing := "没有可达的医院" if unit.is_infantry else "没有可用的维修车或可达的维修设施"
	status_message.emit("没有可达的船厂泊位" if unit.is_naval() else missing, Color.ORANGE)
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
		var center := Vector2.ZERO
		for member in alive_list: center += member.global_position
		camera.jump_to(center / alive_list.size())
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
		if whole_map or screen.has_point(transform_to_screen * unit.selection_position()):
			matches.append(unit)
	if matches.is_empty(): return
	_clear_selection()
	for unit in matches: _add_to_selection(unit)
	AudioSynth.play("select")

func battlefield_cursor(world_pos: Vector2) -> Control.CursorShape:
	if cursor_mode == CursorMode.PLACE_BUILDING:
		var id := get_ready_building(GameData.Team.PLAYER)
		return Control.CURSOR_CROSS if can_place_building(0, id, _get_placement_origin(world_pos, id)) else Control.CURSOR_FORBIDDEN
	if cursor_mode != CursorMode.NORMAL or _box_selecting:
		return Control.CURSOR_CROSS
	var target := _pick_entity_at(world_pos)
	if target == null:
		return Control.CURSOR_MOVE if not _get_selected_units().is_empty() else Control.CURSOR_ARROW
	if target.team != GameData.Team.NEUTRAL and not allied(0, target.team):
		for unit in _get_selected_units():
			if unit.can_target(target): return Control.CURSOR_CROSS
	return Control.CURSOR_POINTING_HAND

func issue_map_target(world_pos: Vector2, append: bool) -> bool:
	match cursor_mode:
		CursorMode.AIRDROP:
			var site: Building = selected_entities[0] as Building if selected_entities.size() == 1 else null
			if site == null or site.team != GameData.Team.PLAYER or not site.drop_ready():
				set_cursor_mode(CursorMode.NORMAL)
			elif launch_airdrop(site, world_pos):
				set_cursor_mode(CursorMode.NORMAL)
			else:
				status_message.emit("落区不足，请选择有足够空地的陆地", Color.ORANGE)
		CursorMode.ATTACK_MOVE, CursorMode.PATROL:
			var mode := Unit.OrderMode.PATROL if cursor_mode == CursorMode.PATROL else Unit.OrderMode.ATTACK_MOVE
			_formation_order(_get_selected_units(), world_pos, mode, append)
			set_cursor_mode(CursorMode.NORMAL)
		CursorMode.FORCE_FIRE:
			issue_force_fire_order(world_pos, append)
			set_cursor_mode(CursorMode.NORMAL)
		CursorMode.SUPERWEAPON, CursorMode.SUPPORT:
			var id := selected_power
			if fire_power(GameData.Team.PLAYER, id, world_pos):
				status_message.emit("已使用%s" % GameData.BUILDINGS[id].name, Color.LIGHT_GREEN)
		_:
			return false
	return true

func _on_left_press(mb: InputEventMouseButton) -> void:
	_last_select_key = -1
	var world_pos := get_canvas_transform().affine_inverse() * mb.position
	if issue_map_target(world_pos, mb.shift_pressed): return
	match cursor_mode:
		CursorMode.PLACE_BUILDING:
			var built_id := get_ready_building(GameData.Team.PLAYER)
			var cell := _get_placement_origin(world_pos, built_id)
			if built_id == "wall" and can_place_building(GameData.Team.PLAYER, built_id, cell):
				_wall_start = cell
			elif place_building(GameData.Team.PLAYER, built_id, cell) == null:
				AudioSynth.play("alert")
				var hint := "船厂需要靠近可通航水域" if built_id == "dock" and battle_map.water_exit(cell).x < 0 else "请选择己方建造范围内的无障碍空地"
				status_message.emit(hint, Color.ORANGE)
			return
		CursorMode.FOLLOW:
			_follow_order(_pick_entity_at(world_pos) as Unit, mb.shift_pressed)
			set_cursor_mode(CursorMode.NORMAL)
			return
		CursorMode.REPAIR:
			var b := _pick_building_at(world_pos, GameData.Team.PLAYER)
			if b != null:
				if b.hp < b.max_hp or b.is_repairing:
					b.is_repairing = not b.is_repairing
					AudioSynth.play("click")
			elif dispatch_unit_repair(world_pos, mb.shift_pressed):
				AudioSynth.play("click")
			return
		CursorMode.SELL:
			var b := _pick_building_at(world_pos, GameData.Team.PLAYER)
			if b != null:
				sell_building(b)
				set_cursor_mode(CursorMode.NORMAL)
			return

	_box_selecting = true
	_box_start_screen = mb.position
	_box_end_screen = mb.position
	tactical_overlay.queue_redraw()

func _battle_pixel(pixel: Vector2) -> Vector2:
	return pixel.clamp(Vector2.ZERO, get_viewport_rect().size - Vector2(RTSCamera.SIDEBAR_WIDTH, 0))

# Store grid coordinates as pairs so unfinished lines survive JSON saves.
func _wall_line(end: Vector2i) -> Array:
	var offset := end - _wall_start
	if absi(offset.x) >= absi(offset.y): offset.y = 0
	else: offset.x = 0
	var line := []
	for i in maxi(absi(offset.x), absi(offset.y)) + 1:
		var cell := _wall_start + offset.sign() * i
		line.append([cell.x, cell.y])
	return line

func _place_wall_segment(t: int, line: Array) -> void:
	var point: Array = line.pop_front()
	var origin: String = team_state[t].ready_faction
	if place_building(t, "wall", Vector2i(point[0], point[1])) == null:
		status_message.emit("围墙位置被占用，已完成的墙段可重新放置", Color.ORANGE)
		hud_dirty.emit()
		return
	if not line.is_empty() and enqueue_item(t, "wall"):
		var entry := get_active_queue_entry(t, "building")
		entry.faction = origin
		entry.wall_line = line

func _on_left_release(mb: InputEventMouseButton) -> void:
	if _wall_start.x >= 0:
		var line := _wall_line(battle_map.world_to_cell(get_canvas_transform().affine_inverse() * mb.position))
		_wall_start = Vector2i(-1, -1)
		if _battle_pixel(mb.position) != mb.position: return
		for point in line:
			if not can_place_building(GameData.Team.PLAYER, "wall", Vector2i(point[0], point[1])):
				status_message.emit("围墙路线受阻或超出建造范围，请重新拖选", Color.ORANGE)
				return
		var repeat_single := line.size() == 1 and mb.shift_pressed
		_place_wall_segment(GameData.Team.PLAYER, line)
		if repeat_single: enqueue_item(GameData.Team.PLAYER, "wall")
		return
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

	if not shift_held and not orders_only and selected_entities.size() == 1 and clicked != null and clicked == selected_entities[0] and clicked.team == GameData.Team.PLAYER:
		if clicked is Building:
			if not clicked.passengers.is_empty():
				clicked.activate()
			elif clicked.supports_rally() or clicked.entity_id == "con_yard":
				for b in get_team_buildings(GameData.Team.PLAYER):
					if b.entity_id == clicked.entity_id:
						b.is_primary = b == clicked
						b.queue_redraw()
				status_message.emit("主生产设施 · " + clicked.display_name, Color.LIGHT_GREEN)
				AudioSynth.play("click")
			hud_dirty.emit()
			return
		if clicked is Unit and clicked.deployment_available() and (clicked.entity_id == "mcv" or clicked.capacity > 0 or clicked != _last_clicked_entity or now - _last_click_time >= 380):
			_last_clicked_entity = null
			if clicked.trigger_deploy(): hud_dirty.emit()
			return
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
		if u.visible and world_rect.has_point(u.selection_position()):
			_add_to_selection(u)
			picked_units += 1

	# Only select buildings in box if no units were caught
	if picked_units == 0:
		for b in get_team_buildings(GameData.Team.PLAYER):
			if b.visible and world_rect.intersects(b.get_selection_rect()):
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
	var issued := 0
	for u in sel_units:
		var weapon: Dictionary = u.def_data.weapon if u.entity_id == "wing" else u.get_active_weapon()
		if not GameData.can_force_fire(weapon): continue
		u.issue(Unit.OrderMode.ATTACK_GROUND, fire_pos, append)
		issued += 1
	_order_feedback(fire_pos, sel_units.size(), issued, 0, 0, true)

func _order_feedback(point: Vector2, total: int, issued: int, blocked := 0, full := 0, hostile := false) -> void:
	if issued > 0:
		fx.spawn_move_marker(point, hostile)
		AudioSynth.play("attack" if hostile else "move")
	if issued == total: return
	var summary := "已安排 %d/%d" % [issued, total]
	if blocked > 0: summary += " · 无法到达 %d" % blocked
	if full > 0: summary += " · 余位不足 %d" % full
	if issued + blocked + full < total: summary += " · 不适用 %d" % (total - issued - blocked - full)
	status_message.emit(summary, Color.ORANGE)

func _follow_order(leader: Unit, append: bool) -> void:
	if leader == null or not allied(leader.team, GameData.Team.PLAYER):
		status_message.emit("请选择己方或盟友的单位作为跟随目标", Color.ORANGE)
		return
	var squad := _get_selected_units()
	squad.erase(leader)
	if squad.is_empty():
		status_message.emit("请先选择其他单位跟随目标", Color.ORANGE)
		return
	var sent := 0
	var blocked := 0
	for u in squad:
		if not u.can_follow(leader): continue
		if not u.can_travel_to(leader.position):
			blocked += 1
			continue
		u.issue(Unit.OrderMode.FOLLOW, leader, append)
		sent += 1
	_order_feedback(leader.position, squad.size(), sent, blocked)

func _try_order(world_pos: Vector2, clicked: EntityBase, append: bool) -> bool:
	var sel_units := _get_selected_units()
	if sel_units.is_empty():
		if clicked != null: return false
		var assigned := false
		for e in selected_entities:
			if e is Building and e.team == GameData.Team.PLAYER and e.supports_rally():
				(e as Building).rally_point = world_pos
				e.queue_redraw()
				assigned = true
		if assigned:
			fx.spawn_move_marker(world_pos, false)
			AudioSynth.play("move")
		return assigned

	if clicked != null:
		var issued := 0
		var blocked := 0
		var full := 0
		var hostile := clicked.team != GameData.Team.NEUTRAL and not allied(clicked.team, GameData.Team.PLAYER)
		var serviceable := clicked.is_building() and clicked.entity_id != "outpost" and (
			clicked.team == GameData.Team.NEUTRAL or (clicked.team == GameData.Team.PLAYER and (clicked.hp < clicked.max_hp or not clicked.demolition.is_empty())))
		var service_mode := Unit.OrderMode.SERVICE if clicked is Unit else Unit.OrderMode.SEEK_SERVICE
		var riders: Array[Unit] = []
		if clicked.capacity > 0 and not hostile: riders = EntityBase.Logistics.incoming(clicked, GameData.Team.PLAYER)
		for u in sel_units:
			if hostile or (u.can_capture and serviceable):
				if not u.can_target(clicked): continue
				if (u.can_capture or u.entity_id == "spy") and clicked.is_building() and battle_map.approach_point(u.position, clicked.position, clicked.radius + 26.0) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.ATTACK_TARGET, clicked, append)
			elif u.can_charge(clicked):
				if battle_map.approach_point(u.position, clicked.position, u.def_data.weapon.range) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.CHARGE, clicked, append)
			elif u.can_harvest and clicked.team == u.team and clicked.entity_id == "refinery":
				var teleport := u.faction == "allied" and u.cargo > 0
				if battle_map.approach_point(u.position, clicked.position, clicked.radius + 32.0, teleport) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.RETURN_ORE, clicked, append)
			elif u.can_order_service(service_mode, clicked):
				var point := EntityBase.Logistics.service_point(u, clicked) if clicked is Unit else EntityBase.Logistics.service_point(clicked, u)
				if point == Vector2.INF:
					blocked += 1
					continue
				u.issue(service_mode, clicked, append)
			elif EntityBase.Logistics.compatible(clicked, u):
				if u in riders:
					issued += 1
					continue
				if riders.size() + clicked.passengers.size() >= clicked.capacity:
					full += 1
					continue
				if EntityBase.Logistics.boarding_point(u, clicked) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.BOARD, clicked, append)
				riders.append(u)
			else:
				continue
			issued += 1
		if issued + blocked + full == 0 and not hostile: return false
		_order_feedback(clicked.position, sel_units.size(), issued, blocked, full, hostile)
		return true

	var bridge := battle_map.find_broken_bridge_at(world_pos)
	var cell := battle_map.world_to_cell(world_pos)
	var mining := battle_map.ore_amounts.has(cell)
	if bridge >= 0 or mining:
		var sent := 0
		var blocked := 0
		for u in sel_units:
			if bridge >= 0 and u.can_capture:
				var center: Vector2 = battle_map.get_bridge_by_id(bridge).center
				if battle_map.approach_point(u.position, center, Unit.BRIDGE_REPAIR_RANGE) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.REPAIR_BRIDGE, bridge, append)
			elif mining and u.can_harvest:
				if not u.can_travel_to(world_pos):
					blocked += 1
					continue
				u.issue(Unit.OrderMode.HARVEST, cell, append)
			else: continue
			sent += 1
		if sent + blocked > 0:
			_order_feedback(world_pos, sel_units.size(), sent, blocked)
			return true

	_formation_order(sel_units, world_pos, Unit.OrderMode.MOVE, append)
	return true

func _formation_space(cell: Vector2i, radius: float, reserved: Dictionary) -> bool:
	var reach := ceili((radius + _max_unit_radius) / GameData.TILE_SIZE) - 1
	for y in range(-reach, reach + 1):
		for x in range(-reach, reach + 1):
			var other := cell + Vector2i(x, y)
			if reserved.has(other) and Vector2(x, y).length() * GameData.TILE_SIZE < radius + reserved[other]:
				return false
	return true

func _ground_formation_slot(u: Unit, dest: Vector2, reserved: Dictionary) -> Vector2:
	var cell := battle_map.world_to_cell(dest)
	var start := battle_map.find_nearest_walkable(battle_map.world_to_cell(u.position), 4)
	if battle_map.is_walkable_tile(cell):
		if not battle_map.can_walk_between(start, cell): return Vector2.INF
		if _formation_space(cell, u.radius, reserved): return dest
	for r in range(1, 9):
		var best := Vector2.INF
		var distance := INF
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r: continue
				var candidate := cell + Vector2i(x, y)
				if not _formation_space(candidate, u.radius, reserved) or not battle_map.can_walk_between(start, candidate): continue
				var point := battle_map.cell_to_world(candidate)
				var d := dest.distance_squared_to(point)
				if d < distance:
					best = point
					distance = d
		if best != Vector2.INF: return best
	return Vector2.INF

func _formation_order(squad: Array[Unit], center: Vector2, mode: int, append: bool) -> void:
	var n := squad.size()
	if n == 0: return
	var cols := ceili(sqrt(n))
	if formation == 1: cols = n
	if formation == 2: cols = 1
	var origin := Vector2.ZERO
	for u in squad: origin += u.global_position / n
	var speed := INF
	var destinations := {}
	var reserved := {}
	for i in n:
		var u := squad[i]
		var off := Vector2(i % cols - (cols - 1) * 0.5, i / cols - ((n - 1) / cols) * 0.5) * 34.0
		if formation == 3: off = u.global_position - origin
		var dest := (center + off).clamp(Vector2.ONE * 16, battle_map.get_world_size() - Vector2.ONE * 16)
		if not u.is_naval() and not u.def_data.get("is_air", false):
			dest = _ground_formation_slot(u, dest, reserved)
			if dest == Vector2.INF: continue
			reserved[battle_map.world_to_cell(dest)] = u.radius
		elif not u.can_travel_to(dest): continue
		destinations[u] = dest
		speed = minf(speed, u.move_speed * u.get_speed_mult())
	for u: Unit in destinations: u.issue(mode, destinations[u], append, speed)
	_order_feedback(center, n, destinations.size(), n - destinations.size(), 0, mode == Unit.OrderMode.ATTACK_MOVE)

func _pick_entity_at(world_pos: Vector2) -> EntityBase:
	var hit: Unit
	var best := INF
	var padding := 7.0 / camera.zoom.x
	for u in nearby_units(world_pos, _max_unit_radius + padding + Unit.DROP_HEIGHT):
		if not u.is_alive or not u.visible: continue
		var distance := u.selection_position().distance_squared_to(world_pos)
		if distance > best or distance > (u.radius + padding) ** 2: continue
		if not allied(0, u.team) and not spotted(u, 0): continue
		if distance == best and (u.z_index < hit.z_index or (u.z_index == hit.z_index and u.get_index() < hit.get_index())): continue
		best = distance
		hit = u
	if hit != null: return hit
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.visible:
			if b.hit_test(world_pos):
				return b
	return null

func _pick_building_at(world_pos: Vector2, filter_team: int) -> Building:
	for b in buildings:
		if is_instance_valid(b) and b.is_alive and b.team == filter_team:
			if b.hit_test(world_pos):
				return b
	return null

func _clear_selection() -> void:
	if cursor_mode == CursorMode.AIRDROP: set_cursor_mode(CursorMode.NORMAL)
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
		if u.is_naval():
			if not battle_map.water_passable(battle_map.world_to_cell(desired), u.entity_id == "ferry"):
				dest = u.global_position
		elif not u.def_data.get("is_air", false):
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
			Unit.OrderMode.ATTACK_TARGET, Unit.OrderMode.CAPTURE_OR_REPAIR, Unit.OrderMode.BOARD, Unit.OrderMode.CHARGE, Unit.OrderMode.SERVICE, Unit.OrderMode.SEEK_SERVICE:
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
			elif cmd.mode == Unit.OrderMode.REPAIR_BRIDGE:
				var bridge := battle_map.get_bridge_by_id(val)
				if not bridge.is_empty(): q_pt = bridge.center
			elif is_instance_valid(val):
				q_pt = (val as Node2D).global_position
			if q_pt is Vector2:
				var qp := q_pt as Vector2
				var q_col := Color(1.0, 0.58, 0.18, 0.78) if int(cmd.get("mode", 0)) in [Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.ATTACK_TARGET, Unit.OrderMode.ATTACK_GROUND] else Color(0.45, 0.92, 1.0, 0.72)
				tactical_overlay.draw_dashed_line(prev_pt, qp, q_col, 1.3, 5.0)
				tactical_overlay.draw_rect(Rect2(qp - Vector2(3, 3), Vector2(6, 6)), q_col)
				prev_pt = qp

func _draw_placement_tile(cell: Vector2i, valid: bool) -> void:
	var col := Color(0.20, 0.95, 0.35, 0.42) if valid else Color(0.98, 0.20, 0.20, 0.48)
	var rect := Rect2(Vector2(cell * GameData.TILE_SIZE), Vector2.ONE * GameData.TILE_SIZE)
	tactical_overlay.draw_rect(rect, col, true)
	tactical_overlay.draw_rect(rect, col.lightened(0.4), false, 1.5)

func _draw_tactical_overlay() -> void:
	for cell in _sensor_warnings:
		var dest := battle_map.cell_to_world(cell)
		var dir: Vector2 = _sensor_warnings[cell]
		var tip := dest + dir * 12
		var color := Color("ff9876")
		tactical_overlay.draw_arc(dest, 10, 0, TAU, 16, color, 1.5)
		tactical_overlay.draw_dashed_line(tip, dest + dir * 72, color, 2.0, 6.0)
		for side in [-1, 1]:
			tactical_overlay.draw_line(tip, tip + dir.rotated(0.55 * side) * 10, color, 2.0)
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
		if selected_entities.size() == 1:
			var source := selected_entities[0]
			if source is Unit and source.team == GameData.Team.PLAYER and source.entity_id == "mcv":
				var base_cell := battle_map.world_to_cell(source.position)
				var footprint := Rect2(Vector2(base_cell - Vector2i.ONE) * GameData.TILE_SIZE, Vector2(GameData.BUILDINGS.con_yard.size) * GameData.TILE_SIZE)
				var possible: bool = source.deployment_available() and can_deploy_at(base_cell, source)
				tactical_overlay.draw_rect(footprint, Color("74e49d") if possible else Color("ff725e"), false, 2.0)
			if source is Building and source.team == GameData.Team.PLAYER and source.def_data.has("weapon"):
				var weapon: Dictionary = source.def_data.weapon
				tactical_overlay.draw_arc(source.position, weapon.range, 0.0, TAU, 80, Color(0.38, 0.95, 0.55, 0.65), 1.5)
				if weapon.has("min_range"):
					tactical_overlay.draw_arc(source.position, weapon.min_range, 0.0, TAU, 48, Color.ORANGE_RED, 1.5)
			if source.team == GameData.Team.PLAYER and source.entity_id in ["sensor", "shroud_generator"]:
				tactical_overlay.draw_arc(source.position, source.sight_range * GameData.TILE_SIZE, 0.0, TAU, 60, Color.SKY_BLUE, 1.5)
			if source.team == GameData.Team.PLAYER and (source.entity_id in EntityBase.Logistics.FACILITIES or (source is Unit and source.is_repair_vehicle())):
				var reach := EntityBase.Logistics.service_range(source)
				tactical_overlay.draw_arc(source.position, reach, 0.0, TAU, 60, Color(0.38, 0.95, 0.55, 0.65), 1.5)

	# 2. Building footprint placement ghost + build radius circles
	var mouse_world: Vector2 = get_global_mouse_position()
	if cursor_mode == CursorMode.PLACE_BUILDING:
		var pending_build_id := get_ready_building(GameData.Team.PLAYER)
		var rad_px: float = float(GameData.BUILD_RADIUS_TILES * GameData.TILE_SIZE)
		for b in get_team_buildings(GameData.Team.PLAYER):
			if b.entity_id == "outpost": continue
			tactical_overlay.draw_arc(b.global_position, rad_px, 0.0, TAU, 36, Color(0.25, 0.78, 1.0, 0.25), 1.5)

		var def: Dictionary = GameData.get_building_def(pending_build_id)
		var sz: Vector2i = def.get("size", Vector2i(2, 2))
		var origin: Vector2i = _get_placement_origin(mouse_world, pending_build_id)
		if _wall_start.x >= 0:
			var line := _wall_line(origin)
			var blocked := false
			for point in line:
				var cell := Vector2i(point[0], point[1])
				var valid := can_place_building(GameData.Team.PLAYER, "wall", cell)
				_draw_placement_tile(cell, valid)
				blocked = blocked or not valid
			var label := "路线受阻" if blocked else "%d 段 · 还需 $%d" % [line.size(), (line.size() - 1) * def.cost]
			tactical_overlay.draw_string(fx._ui_font, mouse_world + Vector2(-55, -24), label, HORIZONTAL_ALIGNMENT_CENTER, 110, 14, Color.ORANGE_RED if blocked else Color.WHITE)
			return
		var overall_ok: bool = can_place_building(GameData.Team.PLAYER, pending_build_id, origin)
		for dy in range(sz.y):
			for dx in range(sz.x):
				_draw_placement_tile(origin + Vector2i(dx, dy), overall_ok)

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

	elif cursor_mode == CursorMode.AIRDROP:
		var center := battle_map.world_to_cell(mouse_world)
		if not fog_of_war.is_world_visible(mouse_world):
			tactical_overlay.draw_arc(mouse_world, 32.0, 0.0, TAU, 24, Color.SKY_BLUE, 2.0)
		else:
			var zone := EntityBase.Logistics.drop_zone(self, center)
			if zone.is_empty(): _draw_placement_tile(center, false)
			for cell in zone: _draw_placement_tile(cell, true)
	elif cursor_mode == CursorMode.SUPPORT:
		var scol := Color(0.35, 0.92, 1.0) if get_team_faction(GameData.Team.PLAYER) == "allied" else Color(1.0, 0.26, 0.22)
		tactical_overlay.draw_arc(mouse_world, 140.0, 0.0, TAU, 36, Color(scol.r, scol.g, scol.b, 0.72), 2.2)
		tactical_overlay.draw_circle(mouse_world, 10.0, Color(scol.r, scol.g, scol.b, 0.45))
