class_name CampaignController
extends Node
## Manages 3 scripted Red Alert campaign missions with custom starting forces, waves, and objectives.

var world_ref: Node = null
var active: bool = false
var mission_id: String = ""
var tutorial_step := 0
var _wave_idx: int = 0
var _reinf_sent: bool = false
var _mission_timer: float = 0.0
var _objective_text: String = ""

func reset() -> void:
	active = false
	mission_id = ""
	_wave_idx = 0
	_reinf_sent = false
	_mission_timer = 0.0
	_objective_text = ""

func start_mission(world: Node, m_id: String) -> void:
	world_ref = world
	active = true
	mission_id = m_id
	tutorial_step = 0
	_wave_idx = 0
	_reinf_sent = false
	_mission_timer = 0.0

	match mission_id:
		"tutorial":
			_refresh_objective_text()
		"iron_hold":
			_setup_iron_hold()
		"bridgehead":
			_setup_bridgehead()
		"red_storm":
			_setup_red_storm()
		_:
			active = false

func get_objective_text() -> String:
	return _objective_text

func serialize() -> Dictionary:
	return {
		"active": active,
		"mission_id": mission_id,
		"wave_idx": _wave_idx,
		"tutorial_step": tutorial_step,
		"reinf_sent": _reinf_sent,
		"mission_timer": _mission_timer,
	}

func deserialize(d: Dictionary) -> void:
	active = bool(d.get("active", false))
	mission_id = str(d.get("mission_id", ""))
	tutorial_step = int(d.get("tutorial_step", 0))
	_wave_idx = int(d.get("wave_idx", 0))
	_reinf_sent = bool(d.get("reinf_sent", false))
	_mission_timer = float(d.get("mission_timer", 0.0))
	_refresh_objective_text()

func _process(delta: float) -> void:
	if not active or world_ref == null or world_ref.match_ended:
		return
	_mission_timer += delta
	match mission_id:
		"tutorial":
			_tick_tutorial()
		"iron_hold":
			_tick_iron_hold()
		"bridgehead":
			_tick_bridgehead()
		"red_storm":
			_tick_red_storm()

const GUIDE := ["在右栏建筑页点击发电厂，完工后再次点选并放在基地旁", "在建筑页建造矿石精炼厂，放在矿区附近",
	"等待采矿车采集并运回第一批矿石", "建造并放置兵营", "切换到步兵页，训练一名美国大兵", "左键拖框选择步兵", "左键点击远处空地，指挥步兵移动"]

func _tick_tutorial() -> void:
	var stats: Dictionary = world_ref.team_state[0].stats
	var done := false
	match tutorial_step:
		0: done = world_ref.has_building_type(0, "power_plant")
		1: done = world_ref.has_building_type(0, "refinery")
		2: done = stats.get("ore_delivered", 0) > 0
		3: done = world_ref.has_building_type(0, "barracks")
		4: done = world_ref.count_unit_type(0, "gi") > 3
		5: done = world_ref.selected_entities.any(func(e): return e.entity_id == "gi")
		6: done = world_ref.get_team_units(0).any(func(u): return u.entity_id == "gi" and u.order_mode == Unit.OrderMode.MOVE)
	if done:
		if tutorial_step == GUIDE.size() - 1:
			world_ref.match_ended = true
			world_ref.match_finished.emit(true, world_ref._build_summary(true))
		else:
			tutorial_step += 1
			_refresh_objective_text()
			AudioSynth.play("ready")

func _setup_iron_hold() -> void:
	var p_hq: Building = world_ref.find_first_building(GameData.Team.PLAYER, "con_yard")
	var base: Vector2i = p_hq.grid_origin if p_hq != null else Vector2i(11, 67)
	world_ref.place_building(GameData.Team.PLAYER, "power_plant", base + Vector2i(4, 0), true)
	world_ref.place_building(GameData.Team.PLAYER, "power_plant", base + Vector2i(4, 3), true)
	world_ref.place_building(GameData.Team.PLAYER, "refinery", base + Vector2i(-4, 0), true)
	world_ref.place_building(GameData.Team.PLAYER, "barracks", base + Vector2i(0, -3), true)
	world_ref.place_building(GameData.Team.PLAYER, "pillbox", base + Vector2i(4, -2), true)
	world_ref.place_building(GameData.Team.PLAYER, "pillbox", base + Vector2i(2, -4), true)

	var hq_pos: Vector2 = p_hq.global_position
	world_ref.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", hq_pos + Vector2(110, -80))
	world_ref.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", hq_pos + Vector2(145, -45))
	world_ref.spawn_unit(GameData.Team.PLAYER, "gi", hq_pos + Vector2(85, -100))

	# Enemy forward base
	var e_hq: Building = world_ref.find_first_building(GameData.Team.ENEMY, "con_yard")
	var eb: Vector2i = e_hq.grid_origin if e_hq != null else Vector2i(70, 14)
	world_ref.place_building(GameData.Team.ENEMY, "power_plant", eb + Vector2i(-3, 0), true)
	world_ref.place_building(GameData.Team.ENEMY, "war_factory", eb + Vector2i(-4, 3), true)
	world_ref.place_building(GameData.Team.ENEMY, "sentry_gun", eb + Vector2i(-3, 6), true)

	world_ref.status_message.emit("战役01 [钢铁防线]: 坚守基地 180 秒，摧毁或占领敌方建造厂！", Color(0.55, 0.88, 1.0))
	_refresh_objective_text()

func _tick_iron_hold() -> void:
	var p_hq: Building = world_ref.find_first_building(GameData.Team.PLAYER, "con_yard")
	var target_pos: Vector2 = p_hq.global_position if p_hq != null else world_ref.battle_map.cell_to_world(world_ref.battle_map.player_spawn)
	var e_spawn: Vector2 = world_ref.battle_map.cell_to_world(world_ref.battle_map.enemy_spawn)

	if _wave_idx == 0 and _mission_timer >= 18.0:
		_wave_idx = 1
		_spawn_wave(e_spawn, target_pos, ["conscript", "conscript", "conscript", "rhino_tank", "rhino_tank", "terror_drone"])
		world_ref.status_message.emit("警报: 苏军第 1 波先头部队正在逼近!", Color(1.0, 0.36, 0.25))
	elif not _reinf_sent and _mission_timer >= 60.0:
		_reinf_sent = true
		world_ref.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", target_pos + Vector2(-95, 70))
		world_ref.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", target_pos + Vector2(-60, 85))
		world_ref.spawn_unit(GameData.Team.PLAYER, "sky_trooper", target_pos + Vector2(-110, 45))
		world_ref.status_message.emit("增援抵达: 盟军装甲小队与火箭飞行兵加入防守!", Color(0.35, 0.95, 0.45))
		AudioSynth.play("ready")
	elif _wave_idx == 1 and _mission_timer >= 78.0:
		_wave_idx = 2
		_spawn_wave(e_spawn, target_pos, ["rhino_tank", "rhino_tank", "rhino_tank", "v3_launcher", "flak_trooper", "flak_trooper"])
		world_ref.status_message.emit("警报: 苏军第 2 波重装攻城部队来袭!", Color(1.0, 0.36, 0.25))
	elif _wave_idx == 2 and _mission_timer >= 135.0:
		_wave_idx = 3
		_spawn_wave(e_spawn, target_pos, ["apocalypse_tank", "apocalypse_tank", "rhino_tank", "kirov", "flak_track"])
		world_ref.status_message.emit("最终警报: 苏军天启坦克与基洛夫空艇总攻开始!", Color(1.0, 0.22, 0.20))

	if _mission_timer >= 180.0 and not world_ref.has_building_type(GameData.Team.ENEMY, "con_yard") and world_ref.remaining_bases(0) > 0:
		world_ref.match_ended = true
		AudioSynth.play("ready")
		world_ref.match_finished.emit(true, world_ref._build_summary(true))
	_refresh_objective_text()

func _setup_bridgehead() -> void:
	# Blow up both bridges at mission start!
	for br in world_ref.battle_map.bridges:
		world_ref.battle_map.damage_bridge_near(br["center"], 80.0, 9999.0)

	var p_hq: Building = world_ref.find_first_building(GameData.Team.PLAYER, "con_yard")
	var base: Vector2i = p_hq.grid_origin if p_hq != null else Vector2i(10, 70)
	world_ref.place_building(GameData.Team.PLAYER, "power_plant", base + Vector2i(4, 0), true)
	world_ref.place_building(GameData.Team.PLAYER, "refinery", base + Vector2i(4, 3), true)
	world_ref.place_building(GameData.Team.PLAYER, "barracks", base + Vector2i(-3, 0), true)
	world_ref.place_building(GameData.Team.PLAYER, "war_factory", base + Vector2i(-4, 3), true)

	var hp: Vector2 = p_hq.global_position
	world_ref.spawn_unit(GameData.Team.PLAYER, "engineer", hp + Vector2(90, -50))
	world_ref.spawn_unit(GameData.Team.PLAYER, "engineer", hp + Vector2(115, -50))
	world_ref.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", hp + Vector2(105, -90))
	world_ref.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", hp + Vector2(140, -90))
	world_ref.spawn_unit(GameData.Team.PLAYER, "sky_trooper", hp + Vector2(70, -110))
	world_ref.spawn_unit(GameData.Team.PLAYER, "sky_trooper", hp + Vector2(95, -110))

	# Enemy fortified nuclear base
	var e_hq: Building = world_ref.find_first_building(GameData.Team.ENEMY, "con_yard")
	var eb: Vector2i = e_hq.grid_origin if e_hq != null else Vector2i(71, 11)
	world_ref.place_building(GameData.Team.ENEMY, "nuclear_reactor", eb + Vector2i(-4, 0), true)
	world_ref.place_building(GameData.Team.ENEMY, "nuclear_silo", eb + Vector2i(-4, 3), true)
	world_ref.place_building(GameData.Team.ENEMY, "tesla_coil", eb + Vector2i(-2, 6), true)
	world_ref.place_building(GameData.Team.ENEMY, "flak_cannon", eb + Vector2i(-5, 6), true)

	world_ref.status_message.emit("战役02 [断桥奇袭]: 240秒内修桥或空降摧毁/占领敌军核弹发射井!", Color(0.55, 0.88, 1.0))
	_refresh_objective_text()

func _tick_bridgehead() -> void:
	if not world_ref.has_building_type(GameData.Team.ENEMY, "nuclear_silo"):
		world_ref.match_ended = true
		AudioSynth.play("ready")
		world_ref.match_finished.emit(true, world_ref._build_summary(true))
		return
	if _mission_timer >= 240.0:
		var p_hq: Building = world_ref.find_first_building(GameData.Team.PLAYER, "con_yard")
		if p_hq != null:
			world_ref.fx.launch_nuke(p_hq.global_position, GameData.Team.ENEMY)
		world_ref.match_ended = true
		AudioSynth.play("alert")
		world_ref.match_finished.emit(false, world_ref._build_summary(false))
		return
	_refresh_objective_text()

func _setup_red_storm() -> void:
	var p_hq: Building = world_ref.find_first_building(GameData.Team.PLAYER, "con_yard")
	var base: Vector2i = p_hq.grid_origin if p_hq != null else Vector2i(10, 70)
	world_ref.place_building(GameData.Team.PLAYER, "nuclear_reactor", base + Vector2i(4, 0), true)
	world_ref.place_building(GameData.Team.PLAYER, "refinery", base + Vector2i(4, 3), true)
	world_ref.place_building(GameData.Team.PLAYER, "war_factory", base + Vector2i(-4, 0), true)
	world_ref.place_building(GameData.Team.PLAYER, "tech_center", base + Vector2i(-4, 3), true)
	world_ref.place_building(GameData.Team.PLAYER, "iron_curtain", base + Vector2i(0, -3), true)
	world_ref.team_state[GameData.Team.PLAYER]["support_ready"] = true
	world_ref.team_state[GameData.Team.PLAYER]["support_timer"] = 0.0

	var hp: Vector2 = p_hq.global_position
	for i in range(3):
		world_ref.spawn_unit(GameData.Team.PLAYER, "apocalypse_tank", hp + Vector2(85 + i * 38, -75))
	world_ref.spawn_unit(GameData.Team.PLAYER, "v3_launcher", hp + Vector2(95, -120))
	world_ref.spawn_unit(GameData.Team.PLAYER, "v3_launcher", hp + Vector2(135, -120))
	world_ref.spawn_unit(GameData.Team.PLAYER, "flak_track", hp + Vector2(180, -80))
	world_ref.spawn_unit(GameData.Team.PLAYER, "kirov", hp + Vector2(60, -145))
	world_ref.spawn_unit(GameData.Team.PLAYER, "kirov", hp + Vector2(130, -155))

	# Heavy Allied Prism Fortress
	var e_hq: Building = world_ref.find_first_building(GameData.Team.ENEMY, "con_yard")
	var eb: Vector2i = e_hq.grid_origin if e_hq != null else Vector2i(71, 11)
	world_ref.place_building(GameData.Team.ENEMY, "power_plant", eb + Vector2i(-3, 0), true)
	world_ref.place_building(GameData.Team.ENEMY, "power_plant", eb + Vector2i(-3, 3), true)
	world_ref.place_building(GameData.Team.ENEMY, "tech_center", eb + Vector2i(0, 4), true)
	world_ref.place_building(GameData.Team.ENEMY, "prism_tower", eb + Vector2i(-4, 5), true)
	world_ref.place_building(GameData.Team.ENEMY, "prism_tower", eb + Vector2i(-2, 6), true)
	world_ref.place_building(GameData.Team.ENEMY, "patriot", eb + Vector2i(-5, 3), true)
	world_ref.spawn_unit(GameData.Team.ENEMY, "prism_tank", e_hq.global_position + Vector2(-95, 70))
	world_ref.spawn_unit(GameData.Team.ENEMY, "mirage_tank", e_hq.global_position + Vector2(-60, 90))

	world_ref.status_message.emit("战役03 [红色风暴]: 铁幕护盾已就绪！率天启与基洛夫踏平盟军光棱要塞!", Color(1.0, 0.52, 0.30))
	_refresh_objective_text()

func _tick_red_storm() -> void:
	_refresh_objective_text()

func _spawn_wave(origin: Vector2, dest: Vector2, unit_ids: Array) -> void:
	for i in range(unit_ids.size()):
		var off := Vector2(float(i % 4 - 1) * 32.0, float(i / 4) * 32.0)
		var u: Unit = world_ref.spawn_unit(GameData.Team.ENEMY, str(unit_ids[i]), origin + off)
		if u != null:
			u.order_attack_move(dest + off)

func _refresh_objective_text() -> void:
	match mission_id:
		"tutorial":
			_objective_text = "训练 %d/%d · %s" % [tutorial_step + 1, GUIDE.size(), GUIDE[tutorial_step]]
		"iron_hold":
			var rem: int = maxi(0, 180 - int(_mission_timer))
			_objective_text = "坚守基地 %02d:%02d  ·  敌军 %d / 3 波  ·  摧毁或占领敌方建造厂" % [rem / 60, rem % 60, _wave_idx]
		"bridgehead":
			var rem2: int = maxi(0, 240 - int(_mission_timer))
			_objective_text = "任务目标: 摧毁/占领敌方核弹井 (剩余 %02d:%02d)" % [rem2 / 60, rem2 % 60]
		"red_storm":
			var e_cnt: int = world_ref.remaining_bases(GameData.Team.ENEMY)
			_objective_text = "任务目标: 彻底摧毁盟军要塞 (剩余建筑和基地车: %d)" % e_cnt
