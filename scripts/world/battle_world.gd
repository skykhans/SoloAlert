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

const Snapshot := preload("res://scripts/world/systems/snapshot.gd")
const SAVE_PATH: String = "user://saves/quicksave.json"
const AUTO_PATH := "user://saves/auto.json"
const SLOTS := {SAVE_PATH: "快速存档", "user://saves/1.json": "存档 1", "user://saves/2.json": "存档 2", "user://saves/3.json": "存档 3", AUTO_PATH: "自动存档"}
const AUTOSAVE_INTERVAL := 120.0
const BUCKET_SIZE := SpatialIndex.BUCKET_SIZE
const FORMATIONS := ["方阵", "横队", "纵队", "保持队形"]
const PRIMARY_BUILDINGS := {"con_yard": true, "barracks": true, "war_factory": true, "dock": true, "airfield": true, "cloning_center": true}

var events := preload("res://scripts/world/field_events.gd").new()
var spatial := SpatialIndex.new()
var battle_map: BattleMap
var fog_of_war: FogOfWar
var fx: ProjectileFX
var camera: RTSCamera
var commanders: Dictionary = {}
var ai_commander: SkirmishAI:
	get: return commanders[1]
var spawn_points: Array[Vector2i] = []

var ground_entities: Node2D
var tactical_overlay: TacticalOverlay
var _sensor_warnings := {}

var buildings: Array[Building] = []
var units: Array[Unit] = []
var _buckets: Dictionary:
	get: return spatial.buckets
var _max_unit_radius: float:
	get: return spatial.max_unit_radius
	set(v): spatial.max_unit_radius = v
var selected_entities: Array[EntityBase] = []
var control_groups: Dictionary = {} # int (0..9) -> Array[EntityBase]

var formation := 0
var selected_power := ""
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

var _fog_timer: float = 0.0
var _victory_timer: float = 0.0
var _low_power_warned: bool = false
var last_alert_pos: Vector2 = Vector2.ZERO
var alert_ping_timer: float = 0.0
var _alert_notify_cd: float = 0.0
var match_config: Dictionary
var _next_autosave: float
var load_error := ""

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

	fx = ProjectileFX.new()
	fx.z_index = 30
	fx.world_ref = self
	add_child(fx)

	fog_of_war = FogOfWar.new()
	fog_of_war.z_index = 40
	add_child(fog_of_war)

	tactical_overlay = TacticalOverlay.new()
	tactical_overlay.z_index = 50
	tactical_overlay.world = self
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
	battle_map.setup_map(map_id, seed_val, false)
	fog_of_war.set_fog_enabled(fog_on)
	camera.configure_bounds(battle_map.get_world_size())
	camera.zoom = RTSCamera.FIELD_ZOOM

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
# Save & Load Delegation
# -----------------------------------------------------------------------------
func save_match(path: String = SAVE_PATH) -> bool:
	return MatchPersistence.save_match(self, path)

func load_match(path: String = SAVE_PATH) -> bool:
	return MatchPersistence.load_match(self, path)

static func is_skirmish_save(data: Dictionary) -> bool:
	return MatchPersistence.is_skirmish_save(data)

func _valid_wall_line(line: Variant) -> bool:
	return MatchPersistence.valid_wall_line(line)

func _setup_commanders(diff: String) -> void:
	for t in team_state:
		if t == 0: continue
		var ai := SkirmishAI.new()
		add_child(ai)
		commanders[t] = ai
		ai.setup(self, t, get_team_faction(t), diff)

func _rebuild_team_sides() -> void:
	_team_sides.fill(-1)
	for t: int in team_state:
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
			b.queue_free()
	for u in units:
		if is_instance_valid(u):
			u.set_notify_local_transform(false)
			u.queue_free()
	buildings.clear()
	units.clear()
	spatial.clear()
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
	var st: Dictionary = team_state[t]
	return st.blackout <= 0.0 and int(st["power_produced"]) >= int(st["power_consumed"])

func is_radar_online(t: int) -> bool:
	return team_state[t].radar_jam <= 0.0 and has_tech_requirements(t, ["radar"]) and has_sufficient_power(t)

func get_team_buildings(t: int) -> Array[Building]:
	var res: Array[Building] = []
	for b in buildings:
		if b.is_alive and b.team == t:
			res.append(b)
	return res

func get_team_units(t: int) -> Array[Unit]:
	var res: Array[Unit] = []
	for u in units:
		if u.is_alive and u.team == t:
			res.append(u)
	return res

func has_building_type(t: int, b_id: String) -> bool:
	for b in buildings:
		if b.is_alive and b.team == t and b.entity_id == b_id:
			return true
	return false

func count_building_type(t: int, b_id: String, faction := "both") -> int:
	var c: int = 0
	for b in buildings:
		if b.is_alive and b.team == t and b.entity_id == b_id and (faction == "both" or b.faction == faction):
			c += 1
	return c

func count_unit_type(t: int, u_id: String) -> int:
	var c: int = 0
	for u in units:
		if u.is_alive and u.team == t and u.entity_id == u_id:
			c += 1
	return c

func find_first_building(t: int, b_id: String) -> Building:
	for b in buildings:
		if b.is_alive and b.team == t and b.entity_id == b_id:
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
		if b.is_alive and b.team == t and b.entity_id == "refinery":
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
		var tag := str(req_tag)
		var found: bool = false
		for b in buildings:
			if b.is_alive and b.team == t:
				if b.entity_id == tag or b._provides == tag:
					found = true
					break
		if not found:
			return false
	return true

func roster_allows(t: int, item: Dictionary) -> bool:
	var tab: String = item.tab
	if tab == "neutral" or tab == "none": return false
	if item.has("country") and item.country != team_state[t].country: return false
	if item.id in team_state[t].stolen_plans: return true
	var item_fac: String = item.faction
	return item_fac == "both" or item_fac == get_team_faction(t) or find_primary_building(t, GameData.producer_for(item), item_fac) != null

func production_faction(t: int, item: Dictionary) -> String:
	if item.faction != "both": return item.faction
	if get_ready_building(t) == item.id and team_state[t].has("ready_faction"):
		return team_state[t].ready_faction
	for entry in get_queue(t, get_track_for_item(item.id)):
		if entry.id == item.id and entry.has("faction"): return entry.faction
	var source := find_primary_building(t, GameData.producer_for(item))
	return source.faction if source != null else get_team_faction(t)

func production_roster(t: int, tab: String) -> Dictionary:
	var catalog: Dictionary = GameData.BUILDINGS if (tab == "main" or tab == "defense") else GameData.UNITS
	var roster := {}
	for item in catalog.values():
		if item.tab == tab and roster_allows(t, item):
			roster[item.id] = production_faction(t, item)
	return roster

func _has_production_access(t: int, item: Dictionary, origin: String) -> bool:
	if (item.faction != "both" and item.faction != origin) or not roster_allows(t, item): return false
	if item.id in team_state[t].stolen_plans: return has_building_type(t, "barracks")
	if find_primary_building(t, GameData.producer_for(item), origin) == null: return false
	return has_tech_requirements(t, item.requires)

func can_infiltrate(t: int, site: Building) -> bool:
	if not site.is_alive or site.is_queued_for_deletion() or site.team == GameData.Team.NEUTRAL or allied(t, site.team): return false
	var bid := site.entity_id
	if bid == "tech_center": return GameData.LAB_BLUEPRINTS[site.faction] not in team_state[t].stolen_plans
	if GameData.TRAINING_SITES.has(bid): return bid not in team_state[t].training_sites
	if bid == "power_plant" or bid == "nuclear_reactor": return team_state[site.team].blackout <= 0.0
	if bid == "radar" or bid == "airfield": return is_radar_online(site.team)
	if GameData.POWER_COOLDOWNS.has(bid):
		return team_state[site.team].power_timers[bid] < GameData.POWER_COOLDOWNS[bid]
	return bid == "refinery" and get_credits(site.team) > 0

func infiltrate(spy: Unit, site: Building) -> void:
	var t := spy.team
	if not spy.is_alive or spy.entity_id != "spy" or not can_infiltrate(t, site): return
	var report: String
	var bid := site.entity_id
	if bid == "tech_center":
		var specialist: String = GameData.LAB_BLUEPRINTS[site.faction]
		team_state[t].stolen_plans.append(specialist)
		report = "窃取蓝图 · 兵营解锁%s" % GameData.UNITS[specialist].name
	elif GameData.TRAINING_SITES.has(bid):
		team_state[t].training_sites.append(bid)
		report = "获取训练资料 · 新生产的作战%s从老兵等级开始" % GameData.TRAINING_SITES[bid]
	elif bid == "power_plant" or bid == "nuclear_reactor":
		team_state[site.team].blackout = GameData.SABOTAGE_DURATION
		_recompute_power(site.team)
		_update_fog()
		report = "敌方电网停机 %d 秒" % GameData.SABOTAGE_DURATION
	elif bid == "radar" or bid == "airfield":
		team_state[site.team].radar_jam = GameData.SABOTAGE_DURATION
		if site.team == GameData.Team.PLAYER:
			team_state[site.team].radar_was_online = false
			fog_of_war.reset_fog()
			_update_fog()
		else:
			commanders[site.team].forget_intel()
		report = "清除敌方侦察记录 · 雷达离线 %d 秒" % GameData.SABOTAGE_DURATION
	elif GameData.POWER_COOLDOWNS.has(bid):
		team_state[site.team].power_timers[bid] = GameData.POWER_COOLDOWNS[bid]
		if site.team == GameData.Team.PLAYER and selected_power == bid:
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
		var qs: Dictionary = team_state[t]["queues"]
		var bq: Array = qs["building"]
		var iq: Array = qs["infantry"]
		var vq: Array = qs["vehicle"]
		if bq.is_empty() and iq.is_empty() and vq.is_empty():
			continue
		var power_mult: float = 1.0 if has_sufficient_power(t) else 0.45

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

		for q in [iq, vq]:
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
	if prod_b_id == "barracks" or prod_b_id == "war_factory":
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
			var cell_center: Vector2 = battle_map.cell_to_world(c)
			for u in nearby_units(cell_center, spatial.max_unit_radius + 14.0):
				if u.is_alive and (not u.is_air or u.is_parachuting()) and u.position.distance_squared_to(cell_center) < (u.radius + 14.0) * (u.radius + 14.0):
					return false

	var center_world := Vector2(origin.x * GameData.TILE_SIZE + sz.x * 16.0, origin.y * GameData.TILE_SIZE + sz.y * 16.0)
	var max_dist2: float = float(GameData.BUILD_RADIUS_TILES * GameData.TILE_SIZE) ** 2
	var has_team_b := false
	for b in buildings:
		if b.is_alive and b.team == t:
			has_team_b = true
			if b.entity_id != "outpost" and b.position.distance_squared_to(center_world) <= max_dist2:
				return true
	return not has_team_b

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

	if PRIMARY_BUILDINGS.has(b_id) and count_building_type(t, b_id) == 1:
		b.is_primary = true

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
			for u in nearby_units(cell_center, spatial.max_unit_radius + 14.0):
				if u.is_alive and u != ignore_unit and (not u.is_air or u.is_parachuting()) and u.position.distance_squared_to(cell_center) < (u.radius + 14.0) * (u.radius + 14.0):
					return false
	return true

func deploy_mcv(mcv: Unit) -> bool:
	if mcv == null or not mcv.is_alive or mcv.entity_id != "mcv" or not mcv.deployment_available():
		return false
	var center_cell := battle_map.world_to_cell(mcv.position)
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
	fx.spawn_popup(b.position, "+$" + str(refund), Color(0.98, 0.85, 0.22))
	if t == GameData.Team.PLAYER:
		AudioSynth.play("sell")
	_remove_entity(b)
	_recompute_power(t)
	_update_fog()
	hud_dirty.emit()

func _ensure_primary(t: int, b_id: String, preferred_faction := "") -> void:
	if t == GameData.Team.NEUTRAL or not PRIMARY_BUILDINGS.has(b_id):
		return
	var fallback: Building = null
	for b in buildings:
		if not b.is_alive or b.team != t or b.entity_id != b_id:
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
			if GameData.producer_for(item) == b.entity_id or b._provides in item.requires:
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
	spatial.max_unit_radius = maxf(spatial.max_unit_radius, u.radius)
	spatial.index_unit(u)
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
		var bo: float = state["blackout"]
		if bo > 0.0:
			var was_offline := not has_sufficient_power(t)
			bo = maxf(0.0, bo - delta)
			state["blackout"] = bo
			if bo == 0.0:
				_sync_power_status(t, was_offline)
				_update_fog()
				hud_dirty.emit()
		var rj: float = state["radar_jam"]
		if rj > 0.0:
			var was_offline := not has_sufficient_power(t)
			rj = maxf(0.0, rj - delta)
			state["radar_jam"] = rj
			if rj == 0.0:
				_sync_power_status(t, was_offline)
				_update_fog()
				hud_dirty.emit()

func _recompute_power(t: int) -> void:
	if t == GameData.Team.NEUTRAL: return
	var was_offline := not has_sufficient_power(t)
	var prod: int = 0
	var cons: int = 0
	var timers := {}
	var old_timers: Dictionary = team_state[t].power_timers
	for b in buildings:
		if b.is_alive and b.team == t:
			if GameData.POWER_COOLDOWNS.has(b.entity_id):
				timers[b.entity_id] = old_timers.get(b.entity_id, GameData.POWER_COOLDOWNS[b.entity_id])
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
			fx.spawn_beam(u.position, dest, Color(0.40, 0.92, 1.0), 3.2)
			u.position = dest
			u.order_stop()
			if u.grip_left > 0.0: u.break_grip()
		for entry in destinations:
			var moved: Unit = entry.unit
			moved.check_control_link()
			if moved.controller != null: moved.controller.check_control_link()
		fx.spawn_popup(target_pos, "超时空传送!", Color(0.45, 0.94, 1.0))
		AudioSynth.play("prism", 1.0)
	else:
		var rad2: float = 140.0 * 140.0
		for u in nearby_units(target_pos, 140.0):
			if u.team == t and u.is_alive and not u.is_infantry and u.position.distance_squared_to(target_pos) <= rad2:
				u.iron_curtain_timer = 14.0
				u.chrono_slow_timer = 0.0
				u.chrono_primed = false
				u.chrono_lock = 0.0
				if u.parasite_team >= 0: u.purge_parasite()
				if u.controller != null: u.controller.release_control()
				if u.grip_left > 0.0: u.break_grip()
				if not u.demolition.is_empty(): u.disarm()
				u._wake_process()
				u.queue_redraw()
		for b in buildings:
			if b.is_alive and b.team == t and b.position.distance_squared_to(target_pos) <= rad2 + b.radius * b.radius:
				b.iron_curtain_timer = 14.0
				if not b.demolition.is_empty(): b.disarm()
				b.queue_redraw()
		fx.spawn_popup(target_pos, "铁幕护盾激活 (14秒无敌)!", Color(1.0, 0.36, 0.30))
		AudioSynth.play("tesla", 1.0)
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
					status_message.emit("空降部队就绪 · 选中空指部后按部署键", Color.LIGHT_GREEN)
					hud_dirty.emit()
		if not has_pow: continue
		var timers: Dictionary = st.power_timers
		if timers.is_empty(): continue
		for id in timers:
			if timers[id] <= 0.0: continue
			timers[id] = maxf(0.0, timers[id] - delta)
			if t == GameData.Team.PLAYER and timers[id] == 0.0:
				AudioSynth.play("ready")
				status_message.emit("%s充能完毕" % GameData.BUILDINGS[id].name, Color.LIGHT_GREEN)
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
func notify_under_attack(ent: EntityBase) -> void:
	if ent == null or not is_instance_valid(ent):
		return
	last_alert_pos = ent.position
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
		spatial.remove_unit(u)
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
	if alert_ping_timer > 0.0:
		alert_ping_timer = maxf(0.0, alert_ping_timer - delta)
	if _alert_notify_cd > 0.0:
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
			if b.entity_id == "shroud_generator" and b.is_alive and not allied(observer, b.team) and b.is_powered():
				zones.append({"cell": battle_map.world_to_cell(b.position), "sight": b.sight_range})
	return zones

func _inside_shroud(pos: Vector2, zones: Array) -> bool:
	if zones.is_empty(): return false
	var cell := battle_map.world_to_cell(pos)
	for zone in zones:
		var s: int = zone.sight
		if cell.distance_squared_to(zone.cell) <= s * s: return true
	return false

func _update_fog() -> void:
	var satellite := false
	for b in buildings:
		if b.is_alive and allied(b.team, 0) and b.entity_id == "spy_satellite" and b.is_powered():
			satellite = true
			break
	var zones := shroud_zones(0)
	if fog_of_war.fog_enabled:
		fog_of_war.recompute_from_entities(buildings, units, self, satellite, zones)
	var prev_warn_count := _sensor_warnings.size()
	_sensor_warnings.clear()
	for b in buildings:
		var is_ally := allied(b.team, 0)
		b.visible = is_ally
		if is_ally and b.entity_id == "sensor":
			_sensor_warnings.merge(incoming_orders(b))
		if is_ally: continue
		if not fog_of_war.fog_enabled:
			b.visible = true
			continue
		if not fog_of_war.is_cell_explored(battle_map.world_to_cell(b.position)) and _inside_shroud(b.position, zones):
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
	for u in units:
		if not u.is_alive or allied(sensor.team, u.team) or u.returning: continue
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
	var total := count_unit_type(t, "mcv")
	for b in buildings:
		if b.is_alive and b.team == t and b.def_data.tab != "neutral" and b.entity_id != "wall":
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
	if what == NOTIFICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_box_selecting = false
		_wall_start = Vector2i(-1, -1)
		_last_clicked_entity = null
		_last_select_key = -1
		if tactical_overlay != null:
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
		camera.jump_to(target_hq.position)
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
	if not troops.is_empty(): camera.jump_to(troops[0].position)
	return null

func select_combat_army() -> int:
	var combat: Array[Unit] = []
	var centroid := Vector2.ZERO
	for u in get_team_units(GameData.Team.PLAYER):
		if not u.can_harvest and u.entity_id != "mcv":
			combat.append(u)
			centroid += u.position
	if combat.is_empty():
		return 0
	centroid /= float(combat.size())
	var already_selected: bool = selected_entities.size() == combat.size() and combat.all(func(u): return u.selected)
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
				camera.jump_to(u.position)
				hud_dirty.emit()
				return u
		return null
	var target_h: Unit = harvs[_harv_cycle_idx % harvs.size()]
	_harv_cycle_idx += 1
	_clear_selection()
	_add_to_selection(target_h)
	camera.jump_to(target_h.position)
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
		for member in alive_list: center += member.position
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

	if not shift_held and clicked.is_unit() and clicked == _last_clicked_entity and (now - _last_click_time) < 380:
		_select_same_type([clicked], false)
		_last_clicked_entity = null
		return

	_last_clicked_entity = null if shift_held else clicked
	_last_click_time = now

	if shift_held:
		if clicked.selected:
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
	var fire_pos: Vector2 = clicked_ent.position if clicked_ent != null else world_pos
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
	var reach := ceili((radius + spatial.max_unit_radius) * BattleMap.INV_TS) - 1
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
	for u in squad: origin += u.position / n
	var speed := INF
	var destinations := {}
	var reserved := {}
	for i in n:
		var u := squad[i]
		var off := Vector2(i % cols - (cols - 1) * 0.5, i / cols - ((n - 1) / cols) * 0.5) * 34.0
		if formation == 3: off = u.position - origin
		var dest := (center + off).clamp(Vector2.ONE * 16, battle_map.get_world_size() - Vector2.ONE * 16)
		if not u.is_naval() and not u._is_air_def:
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
	for u in nearby_units(world_pos, spatial.max_unit_radius + padding + Unit.DROP_HEIGHT):
		if not u.is_alive or not u.visible: continue
		var distance := u.selection_position().distance_squared_to(world_pos)
		if distance > best: continue
		if distance > (u.radius + padding) ** 2 and not u.hits_hull(world_pos): continue
		if not allied(0, u.team) and not spotted(u, 0): continue
		if distance == best and (u.z_index < hit.z_index or (u.z_index == hit.z_index and u.get_index() < hit.get_index())): continue
		best = distance
		hit = u
	if hit != null: return hit
	for b in buildings:
		if b.is_alive and b.visible and b.hit_test(world_pos):
			return b
	return null

func _pick_building_at(world_pos: Vector2, filter_team: int) -> Building:
	for b in buildings:
		if b.is_alive and b.team == filter_team and b.hit_test(world_pos):
			return b
	return null

func _clear_selection() -> void:
	if cursor_mode == CursorMode.AIRDROP: set_cursor_mode(CursorMode.NORMAL)
	for e in selected_entities:
		if is_instance_valid(e):
			e.set_selected(false)
	selected_entities.clear()

func _add_to_selection(e: EntityBase) -> void:
	if not e.selected:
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
		centroid += u.position
	if movable.is_empty():
		return 0
	centroid /= float(movable.size())
	var world_bounds: Vector2 = battle_map.get_world_size()
	for i in range(movable.size()):
		var u: Unit = movable[i]
		var offset: Vector2 = u.position - centroid
		var dir: Vector2 = offset.normalized() if offset.length_squared() > 4.0 else Vector2.from_angle(float(i) * 2.39996 + u._hull_angle)
		var desired: Vector2 = (u.position + dir * 72.0).clamp(Vector2.ONE * 16.0, world_bounds - Vector2.ONE * 16.0)
		var dest: Vector2 = desired
		if u.is_naval():
			if not battle_map.water_passable(battle_map.world_to_cell(desired), u.entity_id == "ferry"):
				dest = u.position
		elif not u._is_air_def:
			for step_d: float in [72.0, 48.0]:
				var probe: Vector2 = (u.position + dir * step_d).clamp(Vector2.ONE * 16.0, world_bounds - Vector2.ONE * 16.0)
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
