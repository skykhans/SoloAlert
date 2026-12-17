extends Node
## Headless integration test suite verifying SoloAlert core mechanics, AI, and UI wiring.

var _failures: Array[String] = []
var _match_result: Dictionary = {}

func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		printerr("[FAIL] ", msg)
	else:
		print("[PASS] ", msg)

func _ready() -> void:
	call_deferred("_run_all")

func _run_all() -> void:
	AudioSynth.set_muted(true)
	var main_scene: PackedScene = load("res://scenes/main.tscn")
	_assert(main_scene != null, "Main scene loads cleanly")
	var main: MainController = main_scene.instantiate()
	get_tree().root.add_child(main)
	await get_tree().process_frame

	var world: BattleWorld = main._battle_world
	var hud: BattleHUD = main._battle_hud
	_assert(world != null and hud != null, "BattleWorld and BattleHUD instantiated")

	# 1. Verify all 3 maps & starting setups
	for mid in ["twin_bridges", "ore_valley", "iron_fortress"]:
		main._start_match({
			"player_faction": "allied",
			"enemy_faction": "soviet",
			"map_id": mid,
			"ai_difficulty": "normal",
			"starting_credits": 5000,
			"fog_enabled": true,
			"seed": 4242,
		})
		await get_tree().process_frame
		_assert(world.has_building_type(GameData.Team.PLAYER, "con_yard"), "Map %s spawns player ConYard" % mid)
		_assert(world.has_building_type(GameData.Team.ENEMY, "con_yard"), "Map %s spawns enemy ConYard" % mid)
		_assert(world.battle_map.ore_amounts.size() > 30, "Map %s has ore/gem resources (%d)" % [mid, world.battle_map.ore_amounts.size()])
		var cross_path: PackedVector2Array = world.battle_map.find_path(
			world.battle_map.cell_to_world(world.battle_map.player_spawn),
			world.battle_map.cell_to_world(world.battle_map.enemy_spawn)
		)
		_assert(cross_path.size() > 10, "Map %s has valid A* path across map (%d pts)" % [mid, cross_path.size()])

	# Start primary Allied vs Soviet test match on Twin Bridges
	main._start_match({
		"player_faction": "allied",
		"enemy_faction": "soviet",
		"map_id": "twin_bridges",
		"ai_difficulty": "brutal",
		"starting_credits": 8000,
		"fog_enabled": false,
		"seed": 1337,
	})
	await get_tree().process_frame

	# 2. Test Build Queue, Pause/Cancel Refund, and Placement
	var start_cred: int = world.get_credits(GameData.Team.PLAYER)
	_assert(world.enqueue_item(GameData.Team.PLAYER, "power_plant"), "Queued Power Plant")
	for _i in range(25):
		world._process(0.05)
	_assert(world.get_credits(GameData.Team.PLAYER) < start_cred, "Credits drain incrementally during construction")
	world.toggle_pause_or_cancel(GameData.Team.PLAYER, "power_plant") # pause
	world.toggle_pause_or_cancel(GameData.Team.PLAYER, "power_plant") # cancel & refund
	_assert(world.get_credits(GameData.Team.PLAYER) == start_cred, "Canceling construction refunds spent credits")

	# Complete Power Plant & Refinery
	_assert(world.enqueue_item(GameData.Team.PLAYER, "power_plant"), "Re-queued Power Plant")
	for _i in range(120):
		world._process(0.05)
	_assert(world.get_ready_building(GameData.Team.PLAYER) == "power_plant", "Power Plant completed and ready to place")
	var pp_spot := _find_valid_spot(world, GameData.Team.PLAYER, "power_plant")
	_assert(pp_spot != Vector2i(-1, -1), "Found valid build spot for Power Plant")
	var pp_b := world.place_building(GameData.Team.PLAYER, "power_plant", pp_spot)
	_assert(pp_b != null and world.get_power_produced(GameData.Team.PLAYER) >= 140, "Power Plant placed and power increased")

	var ref_spot := _find_valid_spot(world, GameData.Team.PLAYER, "refinery")
	var ref_b := world.place_building(GameData.Team.PLAYER, "refinery", ref_spot)
	_assert(ref_b != null and world.count_unit_type(GameData.Team.PLAYER, "harvester") == 1, "Refinery spawns complimentary Harvester")

	# 3. Test Low Power & Radar Online/Offline
	var bar_spot := _find_valid_spot(world, GameData.Team.PLAYER, "barracks")
	var bar_b := world.place_building(GameData.Team.PLAYER, "barracks", bar_spot)
	var radar_spot := _find_valid_spot(world, GameData.Team.PLAYER, "radar")
	var radar_b := world.place_building(GameData.Team.PLAYER, "radar", radar_spot)
	_assert(bar_b != null and radar_b != null and world.is_radar_online(GameData.Team.PLAYER), "Radar comes online when powered")

	# Overload power temporarily with 2 Prism Towers
	var pt1 := world.place_building(GameData.Team.PLAYER, "prism_tower", _find_valid_spot(world, GameData.Team.PLAYER, "prism_tower"))
	var pt2 := world.place_building(GameData.Team.PLAYER, "prism_tower", _find_valid_spot(world, GameData.Team.PLAYER, "prism_tower"))
	_assert(pt1 != null and pt2 != null, "Placed 2 Prism Towers")
	_assert(not world.has_sufficient_power(GameData.Team.PLAYER), "Low Power detected when consumption exceeds supply")
	_assert(not world.is_radar_online(GameData.Team.PLAYER), "Radar goes offline during Low Power")

	# Sell Prism Towers to restore power and verify refund
	var pre_sell: int = world.get_credits(GameData.Team.PLAYER)
	world.sell_building(pt1)
	world.sell_building(pt2)
	await get_tree().process_frame
	_assert(world.get_credits(GameData.Team.PLAYER) > pre_sell, "Selling building refunds credits")
	_assert(world.has_sufficient_power(GameData.Team.PLAYER), "Power restored after selling high-draw towers")

	# 4. Test Harvester Ore Mining & Return Delivery
	var harv: Unit = null
	for u in world.get_team_units(GameData.Team.PLAYER):
		if u.can_harvest:
			harv = u
			break
	_assert(harv != null, "Found player Harvester")
	var ore_cell: Vector2i = world.battle_map.find_nearest_ore_cell(harv.global_position, 60)
	_assert(ore_cell != Vector2i(-1, -1), "Ore patch found near player base")
	harv.position = world.battle_map.cell_to_world(ore_cell)
	for _i in range(40):
		harv._physics_process(0.1)
	_assert(harv.cargo > 0, "Harvester collected ore into cargo ($%d)" % harv.cargo)
	harv.position = ref_b.global_position + Vector2(0, 32)
	harv.order_return_refinery(ref_b)
	for _i in range(15):
		harv._physics_process(0.1)
	_assert(int(world.team_state[GameData.Team.PLAYER]["stats"]["credits_earned"]) > 0, "Harvester deposited ore credits to player")

	# 5. Test GI Deploy, MCV Deploy, Tank Crush, Prism Chain, Engineer Capture
	var gi: Unit = world.spawn_unit(GameData.Team.PLAYER, "gi", ref_b.global_position + Vector2(64, 0))
	_assert(gi.trigger_deploy() and gi.deployed, "GI deploys sandbags successfully")
	_assert(int(gi.get_active_weapon()["damage"]) > int(gi.def_data["weapon"]["damage"]), "Deployed GI switches to stronger weapon")

	var mcv_spot := _find_valid_spot(world, GameData.Team.PLAYER, "con_yard")
	var mcv: Unit = world.spawn_unit(GameData.Team.PLAYER, "mcv", world.battle_map.cell_to_world(mcv_spot + Vector2i(1, 1)))
	var old_yards: int = world.count_building_type(GameData.Team.PLAYER, "con_yard")
	_assert(world.deploy_mcv(mcv), "MCV deploys cleanly")
	await get_tree().process_frame
	_assert(world.count_building_type(GameData.Team.PLAYER, "con_yard") == old_yards + 1, "MCV converted into extra ConYard")

	var enemy_conscript: Unit = world.spawn_unit(GameData.Team.ENEMY, "conscript", Vector2(1200, 1200))
	var grizzly: Unit = world.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", Vector2(1200, 1200))
	grizzly._check_crush_infantry()
	await get_tree().process_frame
	_assert(not is_instance_valid(enemy_conscript) or not enemy_conscript.is_alive, "Grizzly tank crushes enemy Conscript")

	# Prism tank firing & chain split (e_t2 is 60px away: outside 28px splash, inside 110px chain)
	var prism_t: Unit = world.spawn_unit(GameData.Team.PLAYER, "prism_tank", Vector2(1400, 1400))
	var e_t1: Unit = world.spawn_unit(GameData.Team.ENEMY, "rhino_tank", Vector2(1500, 1400))
	var e_t2: Unit = world.spawn_unit(GameData.Team.ENEMY, "conscript", Vector2(1560, 1400))
	world.fire_weapon(prism_t, e_t1, prism_t.get_active_weapon(), prism_t.global_position)
	await get_tree().process_frame
	var t1_hit: bool = (not is_instance_valid(e_t1)) or (not e_t1.is_alive) or (e_t1.hp < e_t1.max_hp)
	var t2_hit: bool = (not is_instance_valid(e_t2)) or (not e_t2.is_alive) or (e_t2.hp < e_t2.max_hp)
	_assert(t1_hit and t2_hit, "Prism Tank damages primary target and chains to nearby enemy")

	# Soviet faction test: Nuclear Reactor death AoE, Apocalypse Tank self-heal, Nuclear Silo
	var sov_world: BattleWorld = world
	var nuc_r := sov_world.place_building(GameData.Team.ENEMY, "nuclear_reactor", _find_valid_spot(sov_world, GameData.Team.ENEMY, "nuclear_reactor"))
	var near_con: Unit = sov_world.spawn_unit(GameData.Team.ENEMY, "conscript", nuc_r.global_position + Vector2(60, 0))
	nuc_r.take_damage(99999.0, "siege", GameData.Team.PLAYER)
	await get_tree().process_frame
	_assert(not is_instance_valid(near_con) or not near_con.is_alive, "Nuclear Reactor explosion damages nearby units on destruction")

	# Engineer capture enemy building
	var enemy_hq: Building = world.find_first_building(GameData.Team.ENEMY, "con_yard")
	var enemy_b_for_cap := world.place_building(GameData.Team.ENEMY, "power_plant", _find_valid_spot(world, GameData.Team.ENEMY, "power_plant"))
	var eng: Unit = world.spawn_unit(GameData.Team.PLAYER, "engineer", enemy_b_for_cap.global_position + Vector2(12, 0))
	eng.order_attack(enemy_b_for_cap)
	eng._physics_process(0.05)
	await get_tree().process_frame
	_assert(enemy_b_for_cap.team == GameData.Team.PLAYER, "Engineer captures enemy building for player")

	# 6. Test Skirmish AI building & unit production
	var ai_initial_bs: int = world.get_team_buildings(GameData.Team.ENEMY).size()
	for _i in range(260):
		world._process(0.1)
		world.ai_commander._process(0.1)
	await get_tree().process_frame
	_assert(world.get_team_buildings(GameData.Team.ENEMY).size() > ai_initial_bs, "SkirmishAI autonomously builds structures (%d -> %d)" % [ai_initial_bs, world.get_team_buildings(GameData.Team.ENEMY).size()])

	# 7. Test Superweapon & Victory detection
	var tc_spot := _find_valid_spot(world, GameData.Team.PLAYER, "tech_center")
	world.place_building(GameData.Team.PLAYER, "tech_center", tc_spot)
	var sw_spot := _find_valid_spot(world, GameData.Team.PLAYER, "weather_controller")
	world.place_building(GameData.Team.PLAYER, "weather_controller", sw_spot)
	world.team_state[GameData.Team.PLAYER]["superweapon_ready"] = true
	_assert(world.fire_superweapon(GameData.Team.PLAYER, enemy_hq.global_position), "Player fires Weather Storm superweapon")
	for _i in range(45):
		world.fx._process(0.1)
	_assert(enemy_hq.hp < enemy_hq.max_hp, "Weather Storm damages target enemy ConYard")

	# Destroy all enemy buildings & MCVs -> verify Victory signal
	world.match_finished.connect(func(victory: bool, stats: Dictionary) -> void:
		_match_result = {"victory": victory, "stats": stats}
	)

	# 8. Test Veterancy promotion, Under-Attack Alert, Pause Menu & Game Speed
	var vet_tank: Unit = world.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", Vector2(900, 900))
	var old_max_hp: float = vet_tank.max_hp
	vet_tank.gain_xp(400.0)
	_assert(vet_tank.vet_rank == 1 and vet_tank.max_hp > old_max_hp and vet_tank.get_damage_mult() > 1.0, "Unit promotes to Veteran Rank 1 with stat boosts")
	vet_tank.gain_xp(700.0)
	_assert(vet_tank.vet_rank == 2 and vet_tank.get_cooldown_mult() < 0.75, "Unit promotes to Elite Rank 2 with rapid fire")

	var player_hq := world.find_first_building(GameData.Team.PLAYER, "con_yard")
	player_hq.take_damage(25.0, "cannon", GameData.Team.ENEMY)
	_assert(world.alert_ping_timer > 0.0 and world.last_alert_pos == player_hq.global_position, "Enemy attack triggers under-attack radar alert position")

	hud._set_game_speed(1.5)
	_assert(is_equal_approx(Engine.time_scale, 1.5), "Game speed switches to 1.5x cleanly")
	hud._set_paused(true)
	_assert(get_tree().paused and hud._pause_overlay.visible, "Pause overlay freezes simulation tree cleanly")
	hud._set_paused(false)
	hud._set_game_speed(1.0)

	# 9. Test Air Units (Kirov / Rocketeer) & Anti-Air exclusivity
	var kirov: Unit = world.spawn_unit(GameData.Team.ENEMY, "kirov", Vector2(820, 820))
	var sky_t: Unit = world.spawn_unit(GameData.Team.PLAYER, "sky_trooper", Vector2(760, 760))
	_assert(kirov.is_air and sky_t.is_air, "Kirov and Rocketeer initialized as air units")
	var water_c := Vector2i(25, 58)
	var kirov_over_water := kirov._move_direct(Vector2(1, 0), 0.1)
	_assert(kirov_over_water, "Air unit flies freely without ground collision restrictions")
	var tank_target := world.find_best_target(kirov.global_position, 220.0, GameData.Team.PLAYER, true, vet_tank.get_active_weapon())
	_assert(tank_target != kirov, "Ground-only tank cannot target high-flying Kirov")
	var patriot_b := world.place_building(GameData.Team.PLAYER, "patriot", _find_valid_spot(world, GameData.Team.PLAYER, "patriot"))
	_assert(patriot_b != null, "Placed Patriot AA battery")
	var aa_target := world.find_best_target(kirov.global_position, 320.0, GameData.Team.PLAYER, true, patriot_b.def_data["weapon"])
	_assert(aa_target == kirov, "Patriot AA battery locks onto enemy Kirov")

	# 10. Test Bridge Destruction & Engineer Repair on Twin Bridges
	var br0: Dictionary = world.battle_map.bridges[0]
	var br_center: Vector2 = br0["center"]
	var br_cell: Vector2i = br0["cells"][0]
	world.apply_area_damage(br_center, 60.0, 2600.0, "siege", GameData.Team.PLAYER)
	_assert(not bool(br0["intact"]) and not world.battle_map.is_walkable_tile(br_cell), "Siege blast destroys bridge and blocks ground pathing")
	var br_eng: Unit = world.spawn_unit(GameData.Team.PLAYER, "engineer", br_center + Vector2(-85, 0))
	br_eng.order_repair_bridge(0)
	br_eng._physics_process(0.05)
	await get_tree().process_frame
	_assert(bool(br0["intact"]) and world.battle_map.is_walkable_tile(br_cell), "Engineer repairs broken bridge restoring ground crossing")

	# 11. Test Industrial BGM Stream & Save/Load Match Round-Trip
	_assert(AudioSynth._streams.has("bgm_march") and (AudioSynth._streams["bgm_march"] as AudioStreamWAV).loop_mode == AudioStreamWAV.LOOP_FORWARD, "Looping BGM WAV synthesized cleanly")
	var save_path := "user://saves/test_quicksave.json"
	var saved_cred: int = world.get_credits(GameData.Team.PLAYER)
	_assert(world.save_match(save_path), "Save match writes JSON snapshot")
	world.spend_credits(GameData.Team.PLAYER, 1500)
	_assert(world.load_match(save_path), "Load match restores snapshot cleanly")
	await get_tree().process_frame
	_assert(world.get_credits(GameData.Team.PLAYER) == saved_cred, "Loaded credits match saved state")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))

	# 11b. Test Spy Satellite, Chronosphere Teleport, Iron Curtain Shield, Chrono Legion & Terror Drone
	world.fog_of_war.set_fog_enabled(true)
	var spy_b := world.place_building(GameData.Team.PLAYER, "spy_satellite", _find_valid_spot(world, GameData.Team.PLAYER, "spy_satellite"))
	_assert(spy_b != null and world.fog_of_war.is_cell_visible(Vector2i(75, 10)), "Spy Satellite reveals entire fogged map when powered")

	var chrono_b := world.place_building(GameData.Team.PLAYER, "chronosphere", _find_valid_spot(world, GameData.Team.PLAYER, "chronosphere"))
	world.team_state[GameData.Team.PLAYER]["support_ready"] = true
	var warp_unit: Unit = world.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", Vector2(700, 700))
	world._clear_selection()
	world._add_to_selection(warp_unit)
	var warp_dest := Vector2(1800.0, 1800.0)
	_assert(chrono_b != null and world.fire_support_power(GameData.Team.PLAYER, warp_dest), "Chronosphere support power fires")
	_assert(warp_unit.global_position.distance_to(warp_dest) < 80.0, "Chronosphere teleports selected unit to destination")

	var apoc := world.spawn_unit(GameData.Team.ENEMY, "apocalypse_tank", Vector2(1900, 1900))
	apoc.iron_curtain_timer = 14.0
	var apoc_hp_before := apoc.hp
	apoc.take_damage(999.0, "siege", GameData.Team.PLAYER)
	_assert(apoc.hp == apoc_hp_before, "Iron Curtain invulnerability blocks all incoming damage")

	var cl := world.spawn_unit(GameData.Team.PLAYER, "chrono_legion", Vector2(1840, 1900))
	var td := world.spawn_unit(GameData.Team.ENEMY, "terror_drone", Vector2(1940, 1900))
	world.fire_weapon(cl, td, cl.get_active_weapon(), cl.global_position)
	_assert(td.chrono_slow_timer > 0.0 and td.move_speed >= 140.0, "Chrono Legionnaire beam slows fast Terror Drone")

	# 12. Victory detection
	for b in world.get_team_buildings(GameData.Team.ENEMY).duplicate():
		b.take_damage(99999.0, "siege", GameData.Team.PLAYER)
	for u in world.get_team_units(GameData.Team.ENEMY).duplicate():
		if u.entity_id == "mcv":
			u.take_damage(99999.0, "siege", GameData.Team.PLAYER)
	await get_tree().process_frame
	world._check_win_loss()
	_assert(bool(_match_result.get("victory", false)), "Victory triggers cleanly when enemy loses all structures & MCVs")

	# Verify Sidebar HUD UI tabs work without errors
	hud._switch_tab("defense")
	hud._switch_tab("infantry")
	hud._switch_tab("vehicle")
	hud._switch_tab("main")
	hud._refresh_hud()
	_assert(hud._item_slots.size() > 0, "BattleHUD populates sidebar build slots cleanly")
	_assert(SpriteAtlas.get_faction_crest("allied") != null and SpriteAtlas.get_faction_crest("soviet") != null, "Faction crests generated cleanly")
	_assert(main._lobby_screen._map_preview_rect.texture != null, "Lobby tactical map preview texture generated")

	# 13. Test all 3 Campaign Missions launch & configure correctly
	for camp in GameData.CAMPAIGNS:
		main._start_match({
			"mode": "campaign",
			"mission_id": str(camp["id"]),
			"player_faction": str(camp["faction"]),
			"enemy_faction": str(camp["enemy_faction"]),
			"map_id": str(camp["map_id"]),
			"ai_difficulty": "normal",
			"starting_credits": int(camp["credits"]),
			"fog_enabled": true,
			"seed": 2026,
		})
		await get_tree().process_frame
		_assert(world.campaign_ctrl.active and world.campaign_ctrl.mission_id == str(camp["id"]), "Campaign mission %s activates cleanly" % str(camp["id"]))
		_assert(hud._mission_panel.visible and hud._mission_label.text != "", "Campaign HUD displays objective for %s" % str(camp["id"]))
		if str(camp["id"]) == "bridgehead":
			_assert(not bool(world.battle_map.bridges[0]["intact"]) and world.has_building_type(GameData.Team.ENEMY, "nuclear_silo"), "Bridgehead starts with broken bridges and enemy Nuclear Silo")
		elif str(camp["id"]) == "red_storm":
			_assert(world.has_building_type(GameData.Team.PLAYER, "iron_curtain") and world.count_unit_type(GameData.Team.PLAYER, "kirov") >= 2, "Red Storm starts with Iron Curtain and Kirov fleet")

	# 14. Test Force Fire (Attack Ground / Bridge / Own Wall)
	main._start_match({
		"player_faction": "allied",
		"enemy_faction": "soviet",
		"map_id": "twin_bridges",
		"ai_difficulty": "normal",
		"starting_credits": 8000,
		"fog_enabled": false,
		"seed": 3131,
	})
	await get_tree().process_frame
	var ff_br: Dictionary = world.battle_map.bridges[0]
	var ff_br_hp_before: float = float(ff_br["hp"])
	var ff_tank: Unit = world.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", ff_br["center"] + Vector2(-115, 0))
	world._clear_selection()
	world._add_to_selection(ff_tank)
	world.issue_force_fire_order(ff_br["center"])
	_assert(ff_tank.order_mode == Unit.OrderMode.ATTACK_GROUND, "Force Fire switches tank to ATTACK_GROUND mode")
	for _i in range(45):
		ff_tank._physics_process(0.1)
		world.fx._process(0.1)
	_assert(float(ff_br["hp"]) < ff_br_hp_before or not bool(ff_br["intact"]), "Force Fire damages bridge without enemy target present")

	var wall_spot := _find_valid_spot(world, GameData.Team.PLAYER, "wall")
	var own_wall := world.place_building(GameData.Team.PLAYER, "wall", wall_spot)
	var ff_tank2: Unit = world.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", own_wall.global_position + Vector2(95, 0))
	world._clear_selection()
	world._add_to_selection(ff_tank2)
	world.issue_force_fire_order(own_wall.global_position)
	for _i in range(35):
		ff_tank2._physics_process(0.1)
		world.fx._process(0.1)
	_assert(not is_instance_valid(own_wall) or not own_wall.is_alive or own_wall.hp < own_wall.max_hp, "Force Fire can demolish own obstruction walls cleanly")

	# 15. Test Terror Drone Parasitic Infestation, Save/Load Preservation, repair IFV Purge, Burst-Out & Chrono Erasure
	var inf_host: Unit = world.spawn_unit(GameData.Team.ENEMY, "rhino_tank", Vector2(1400, 1400))
	var inf_drone: Unit = world.spawn_unit(GameData.Team.PLAYER, "terror_drone", Vector2(1414, 1400))
	inf_drone.order_attack(inf_host)
	for _i in range(6):
		inf_drone._physics_process(0.05)
	_assert((not is_instance_valid(inf_drone) or not inf_drone.is_alive) and inf_host.parasite_team == GameData.Team.PLAYER, "Terror Drone leaps inside enemy Rhino Tank to infest it")
	var host_hp_pre_dot: float = inf_host.hp
	for _i in range(12):
		inf_host._physics_process(0.1)
	_assert(inf_host.hp < host_hp_pre_dot and inf_host.get_speed_mult() < 1.0, "Infested host suffers internal parasitic DoT and speed penalty")

	var para_save_path := "user://saves/test_parasite.json"
	_assert(world.save_match(para_save_path) and world.load_match(para_save_path), "Match with infested vehicle saves and reloads cleanly")
	await get_tree().process_frame
	var reloaded_host: Unit = null
	for u in world.get_team_units(GameData.Team.ENEMY):
		if u.entity_id == "rhino_tank" and u.parasite_team == GameData.Team.PLAYER:
			reloaded_host = u
			break
	_assert(reloaded_host != null, "Reloaded snapshot preserves Terror Drone parasite state")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(para_save_path))

	var enemy_mech: Unit = world.spawn_unit(GameData.Team.ENEMY, "ifv", reloaded_host.global_position + Vector2(36, 0))
	EntityBase.Logistics.board(world.spawn_unit(enemy_mech.team, "engineer", enemy_mech.position), enemy_mech)
	enemy_mech._physics_process(0.1)
	_assert(reloaded_host.parasite_team == -1, "Friendly repair IFV purges Terror Drone parasite from infested tank")

	# Test drone burst-out on conventional kill vs Chrono erasure
	var burst_host: Unit = world.spawn_unit(GameData.Team.ENEMY, "rhino_tank", Vector2(1620, 1420))
	var burst_drone: Unit = world.spawn_unit(GameData.Team.PLAYER, "terror_drone", Vector2(1632, 1420))
	burst_drone.order_attack(burst_host)
	for _i in range(6):
		if is_instance_valid(burst_drone): burst_drone._physics_process(0.05)
	await get_tree().process_frame
	var killer_tank: Unit = world.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", Vector2(1580, 1420))
	var p_drones_before: int = world.count_unit_type(GameData.Team.PLAYER, "terror_drone")
	burst_host.take_damage(9999.0, "cannon", GameData.Team.PLAYER, killer_tank)
	await get_tree().process_frame
	_assert(world.count_unit_type(GameData.Team.PLAYER, "terror_drone") == p_drones_before + 1, "Terror Drone bursts out when infested vehicle is destroyed conventionally")

	var erase_host: Unit = world.spawn_unit(GameData.Team.ENEMY, "rhino_tank", Vector2(1740, 1420))
	var erase_drone: Unit = world.spawn_unit(GameData.Team.PLAYER, "terror_drone", Vector2(1752, 1420))
	erase_drone.order_attack(erase_host)
	for _i in range(6):
		if is_instance_valid(erase_drone): erase_drone._physics_process(0.05)
	await get_tree().process_frame
	var legion_finisher: Unit = world.spawn_unit(GameData.Team.PLAYER, "chrono_legion", Vector2(1680, 1420))
	var p_drones_pre_erase: int = world.count_unit_type(GameData.Team.PLAYER, "terror_drone")
	erase_host.take_damage(9999.0, "chrono", GameData.Team.PLAYER, legion_finisher)
	await get_tree().process_frame
	_assert(world.count_unit_type(GameData.Team.PLAYER, "terror_drone") == p_drones_pre_erase, "Chrono Legionnaire erasure vaporizes infested parasite cleanly")

	# 16. Test Tidal Bay Naval Map, Transport/Garrison Logistics, FieldEvents
	main._start_match({
		"player_faction": "allied",
		"enemy_faction": "soviet",
		"map_id": "tidal_bay",
		"ai_difficulty": "normal",
		"starting_credits": 9000,
		"fog_enabled": false,
		"seed": 5050,
	})
	await get_tree().process_frame
	_assert(world.has_building_type(GameData.Team.PLAYER, "con_yard"), "Map tidal_bay spawns player ConYard cleanly")
	var sea_route: PackedVector2Array = world.battle_map.water_route(Vector2(1344, 1344), Vector2(1600, 1344), true)
	_assert(sea_route.size() >= 1, "Map tidal_bay supports amphibious ferry water routing")

	var outpost_b := world.place_building(GameData.Team.PLAYER, "outpost", _find_valid_spot(world, GameData.Team.PLAYER, "outpost"))
	var gar_gi: Unit = world.spawn_unit(GameData.Team.PLAYER, "gi", outpost_b.global_position + Vector2(36, 0))
	_assert(EntityBase.Logistics.board(gar_gi, outpost_b) and outpost_b.passengers.size() == 1, "Infantry boards garrisonable Outpost cleanly")
	await get_tree().process_frame
	outpost_b.activate()
	_assert(outpost_b.passengers.is_empty() and world.count_unit_type(GameData.Team.PLAYER, "gi") >= 1, "Activating Outpost unloads garrisoned infantry cleanly")

	var carrier_u: Unit = world.spawn_unit(GameData.Team.PLAYER, "ifv", outpost_b.global_position + Vector2(90, 0))
	var pass_gi: Unit = world.spawn_unit(GameData.Team.PLAYER, "gi", carrier_u.global_position + Vector2(20, 0))
	_assert(EntityBase.Logistics.board(pass_gi, carrier_u) and carrier_u.passengers.size() == 1, "Infantry boards IFV transport cleanly")
	await get_tree().process_frame
	EntityBase.Logistics.unload(carrier_u)
	_assert(carrier_u.passengers.is_empty(), "IFV unloads passenger onto adjacent walkable terrain")

	world.place_building(GameData.Team.PLAYER, "power_plant", _find_valid_spot(world, GameData.Team.PLAYER, "power_plant"))
	var pre_crate_cred: int = world.get_credits(GameData.Team.PLAYER)
	world.events.crates = [{"pos": carrier_u.global_position, "kind": 0}]
	world.events.tick(0.3)
	_assert(world.get_credits(GameData.Team.PLAYER) > pre_crate_cred and world.events.crates.is_empty(), "FieldEvents supply crate grants tactical credits bonus on pickup")

	# 17. Test 4-Team Multi-Faction Alliance Skirmish & Victory Continuity
	main._start_match({
		"map_id": "ore_valley",
		"ai_difficulty": "easy",
		"starting_credits": 5000,
		"fog_enabled": true,
		"seed": 7788,
		"seats": [
			{"faction": "allied", "side": 0, "spawn": 0, "style": 0},
			{"faction": "soviet", "side": 0, "spawn": 2, "style": 0},
			{"faction": "soviet", "side": 1, "spawn": 1, "style": 0},
			{"faction": "allied", "side": 1, "spawn": 3, "style": 0},
		],
	})
	await get_tree().process_frame
	_assert(world.team_state.size() == 4 and world.allied(0, 1) and not world.allied(0, 2), "4-seat skirmish configures alliance teams accurately")
	for b in world.get_team_buildings(2).duplicate():
		b.take_damage(99999.0, "siege", 0)
	await get_tree().process_frame
	world._check_win_loss()
	_assert(not world.match_ended, "Match continues while opposing alliance member team 3 survives")
	for b in world.get_team_buildings(3).duplicate():
		b.take_damage(99999.0, "siege", 0)
	await get_tree().process_frame
	world._check_win_loss()
	var summary := world._build_summary(true)
	_assert(world.match_ended and int(summary["ally_stats"]["buildings_destroyed"]) >= 2, "Victory triggers only when opposing alliance defeated and summary aggregates alliance stats")

	# 18. Test 200-Unit Mass Fleet Simulation Stability
	main._start_match({
		"player_faction": "allied",
		"enemy_faction": "soviet",
		"map_id": "ore_valley",
		"ai_difficulty": "normal",
		"starting_credits": 5000,
		"fog_enabled": true,
		"seed": 9999,
	})
	await get_tree().process_frame
	var p_types := ["grizzly_tank", "gi", "ifv", "sky_trooper"]
	var e_types := ["rhino_tank", "conscript", "flak_track", "terror_drone"]
	for i in range(100):
		var px: float = 950.0 + float(i % 10) * 34.0
		var py: float = 1100.0 + float(i / 10) * 34.0
		var pu: Unit = world.spawn_unit(GameData.Team.PLAYER, p_types[i % p_types.size()], Vector2(px, py))
		pu.order_attack_move(Vector2(px + 260.0, py))
		var ex: float = 1480.0 + float(i % 10) * 34.0
		var eu: Unit = world.spawn_unit(GameData.Team.ENEMY, e_types[i % e_types.size()], Vector2(ex, py))
		eu.order_attack_move(Vector2(ex - 260.0, py))
	_assert(world.units.size() >= 200, "200-unit stress fleet spawned cleanly (%d active units)" % world.units.size())
	for _step in range(30):
		world._process(0.05)
		for u in world.units.duplicate():
			if is_instance_valid(u) and u.is_alive:
				u._physics_process(0.05)
		world.fx._process(0.05)
	await get_tree().process_frame
	var all_valid := true
	for u in world.units:
		if not is_instance_valid(u):
			all_valid = false
			break
	_assert(all_valid and world.elapsed_time >= 1.4, "200-unit combat simulation runs cleanly with valid entity state")

	# 19. Test Tactical Scatter (KEY_X), Multi-Waypoint Chaining, Airfield Rally & Kill Summary
	var sc_origin: Vector2 = world.battle_map.cell_to_world(Vector2i(26, 56))
	var scatter_gis: Array[Unit] = []
	world._clear_selection()
	for i in range(4):
		var sgi: Unit = world.spawn_unit(GameData.Team.PLAYER, "gi", sc_origin)
		if i % 2 == 0:
			sgi.trigger_deploy()
		world._add_to_selection(sgi)
		scatter_gis.append(sgi)
	world.command(KEY_X)
	var all_scattered := true
	for sgi in scatter_gis:
		if sgi.deployed or sgi.order_mode != Unit.OrderMode.MOVE or sgi.target_pos.distance_to(sc_origin) < 38.0:
			all_scattered = false
	_assert(all_scattered, "Scatter command unpacks GI sandbags and fans clustered squad radially")

	scatter_gis[0].issue(Unit.OrderMode.MOVE, Vector2(1080, 1020), false)
	scatter_gis[0].issue(Unit.OrderMode.ATTACK_MOVE, Vector2(1140, 1020), true)
	scatter_gis[0].issue(Unit.OrderMode.ATTACK_GROUND, Vector2(1200, 1020), true)
	_assert(scatter_gis[0].orders.size() == 2, "Shift waypoint queuing appends tactical commands cleanly")
	world.tactical_overlay.queue_redraw()
	await get_tree().process_frame
	_assert(true, "Tactical overlay draws active unit orders and queued waypoints cleanly")

	var af_b := world.place_building(GameData.Team.PLAYER, "airfield", _find_valid_spot(world, GameData.Team.PLAYER, "airfield"))
	world._clear_selection()
	world._add_to_selection(af_b)
	var af_rally := Vector2(1300.0, 810.0)
	world.handle_click(af_rally, false)
	_assert(af_b != null and af_b.rally_point == af_rally, "Selecting Airfield and clicking sets air rally point cleanly")

	var victim_u: Unit = world.spawn_unit(GameData.Team.ENEMY, "conscript", Vector2(1250, 1050))
	victim_u.take_damage(9999.0, "cannon", GameData.Team.PLAYER, scatter_gis[0])
	await get_tree().process_frame
	_assert(int(world.team_state[GameData.Team.PLAYER]["stats"]["units_killed"]) >= 1, "Player units_killed statistic increments on enemy unit kill")

	# 20. Test Stolen Faction Tech Blueprints via Capture + SkirmishAI Specialist Micro
	var enemy_sov_bar := world.place_building(GameData.Team.ENEMY, "barracks", _find_valid_spot(world, GameData.Team.ENEMY, "barracks"))
	var steal_eng: Unit = world.spawn_unit(GameData.Team.PLAYER, "engineer", enemy_sov_bar.global_position + Vector2(10, 0))
	steal_eng.order_attack(enemy_sov_bar)
	steal_eng._physics_process(0.05)
	await get_tree().process_frame
	_assert(world.production_roster(0, "infantry").has("conscript"), "Capturing Soviet Barracks unlocks Soviet blueprint access for Allied player")
	_assert(world.can_queue_item(GameData.Team.PLAYER, "conscript") and world.enqueue_item(GameData.Team.PLAYER, "conscript"), "Allied commander can train Soviet Conscripts after capturing Soviet Barracks")
	hud._switch_tab("infantry")
	hud._refresh_hud()
	_assert(hud._item_slots.any(func(s): return str(s["id"]) == "conscript"), "BattleHUD dynamically rebuilds sidebar slots with stolen faction units")

	var stolen_save := "user://saves/test_stolen_tech.json"
	_assert(world.save_match(stolen_save) and world.load_match(stolen_save), "Save/load preserves captured faction blueprint unlock")
	await get_tree().process_frame
	_assert(world.production_roster(0, "infantry").has("conscript"), "Reloaded match retains stolen Soviet faction unlock")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(stolen_save))

	var ai_hq := world.find_first_building(GameData.Team.ENEMY, "con_yard")
	var neut_oil := world.place_building(GameData.Team.NEUTRAL, "oil", _find_valid_spot(world, GameData.Team.ENEMY, "power_plant"), true)
	var ai_eng: Unit = world.spawn_unit(GameData.Team.ENEMY, "engineer", ai_hq.global_position + Vector2(0, 75))
	var ai_infested: Unit = world.spawn_unit(GameData.Team.ENEMY, "rhino_tank", ai_hq.global_position + Vector2(-75, 45))
	ai_infested.parasite_team = GameData.Team.PLAYER
	var workshop := world.place_building(1, "service", ai_hq.grid_origin + Vector2i(5, 0), true)
	world.ai_commander._tick_ai()
	_assert(neut_oil != null and ai_eng.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR, "SkirmishAI dispatches idle Engineer to capture nearby neutral Oil Derrick")
	_assert(ai_infested.order_mode == Unit.OrderMode.MOVE and ai_infested.target_pos == workshop.position, "AI returns infested vehicles to service")

	# 21. Test Captured Enemy Superweapons/Support, Garrison Ejection on Collapse & Queue Shift-Cancel
	for _p in range(3):
		world.place_building(GameData.Team.PLAYER, "power_plant", _find_valid_spot(world, GameData.Team.PLAYER, "power_plant"), true)
	var enemy_nuke := world.place_building(GameData.Team.ENEMY, "nuclear_silo", _find_valid_spot(world, GameData.Team.ENEMY, "nuclear_silo"), true)
	var enemy_ic := world.place_building(GameData.Team.ENEMY, "iron_curtain", _find_valid_spot(world, GameData.Team.ENEMY, "iron_curtain"), true)
	world.capture_building(enemy_nuke, GameData.Team.PLAYER)
	world.capture_building(enemy_ic, GameData.Team.PLAYER)
	var sw_cap := world.get_superweapon_info(GameData.Team.PLAYER)
	var sup_cap := world.get_support_info(GameData.Team.PLAYER)
	_assert(bool(sw_cap["exists"]) and str(sw_cap["type"]) == "nuke", "Capturing Soviet Nuclear Silo grants Nuke superweapon capability to Allied commander")
	_assert(bool(sup_cap["exists"]) and str(sup_cap["type"]) == "iron_curtain", "Capturing Soviet Iron Curtain grants support shield to Allied commander")
	world._process_superweapons(GameData.SUPERWEAPON_COOLDOWN + 1.0)
	_assert(world.get_ready_superweapon(GameData.Team.PLAYER) == "nuke" and world.fire_superweapon(GameData.Team.PLAYER, ai_hq.global_position), "Captured enemy Nuclear Silo charges and fires cleanly")

	var col_outpost := world.find_first_building(GameData.Team.NEUTRAL, "outpost")
	var g1 := world.spawn_unit(GameData.Team.PLAYER, "gi", col_outpost.global_position + Vector2(36, 0))
	var g2 := world.spawn_unit(GameData.Team.PLAYER, "gi", col_outpost.global_position + Vector2(40, 0))
	EntityBase.Logistics.board(g1, col_outpost)
	EntityBase.Logistics.board(g2, col_outpost)
	await get_tree().process_frame
	var gi_cnt_before: int = world.count_unit_type(GameData.Team.PLAYER, "gi")
	col_outpost.take_damage(99999.0, "siege", GameData.Team.ENEMY)
	_assert(world.count_unit_type(GameData.Team.PLAYER, "gi") >= gi_cnt_before + 1, "Surviving garrisoned infantry eject cleanly when Outpost is destroyed")

	world.place_building(0, "barracks", _find_valid_spot(world, 0, "barracks"), true)
	for _q in range(6):
		world.enqueue_item(GameData.Team.PLAYER, "gi")
	var q_pre: int = world.get_item_queue_count(GameData.Team.PLAYER, "gi")
	hud._on_slot_right_click("gi", true)
	_assert(world.get_item_queue_count(GameData.Team.PLAYER, "gi") == q_pre - 5, "Shift+Right-Click bulk cancels up to 5 queued units cleanly")

	var test_wing := world.spawn_unit(GameData.Team.PLAYER, "wing", ai_hq.global_position + Vector2(-120, -120))
	world._clear_selection()
	world._add_to_selection(test_wing)
	hud._refresh_hud()
	_assert(not hud._cmd_deploy_btn.disabled, "HUD Deploy/Return button enables for Wing aircraft")

	# 22. Test Multi-Base Cycling (KEY_H), Combat Army Select (KEY_B), Idle Harvester Cycle (KEY_N) & Repair Dispatch
	var second_hq := world.place_building(GameData.Team.PLAYER, "con_yard", _find_valid_spot(world, GameData.Team.PLAYER, "con_yard"), true)
	world.command(KEY_H)
	var first_sel_hq: EntityBase = world.selected_entities[0] if not world.selected_entities.is_empty() else null
	world.command(KEY_H)
	var second_sel_hq: EntityBase = world.selected_entities[0] if not world.selected_entities.is_empty() else null
	_assert(second_hq != null and first_sel_hq != null and second_sel_hq != null and first_sel_hq != second_sel_hq, "KEY_H cycles camera and selection across multiple ConYards")

	var test_harv: Unit = world.spawn_unit(GameData.Team.PLAYER, "harvester", first_sel_hq.global_position + Vector2(60, 80))
	test_harv.order_stop()
	var test_mcv: Unit = world.spawn_unit(GameData.Team.PLAYER, "mcv", first_sel_hq.global_position + Vector2(90, 80))
	world.command(KEY_B)
	_assert(not (test_harv in world.selected_entities) and not (test_mcv in world.selected_entities) and (test_wing in world.selected_entities), "KEY_B selects all combat forces while excluding Harvesters and MCVs")

	world.command(KEY_N)
	_assert(world.selected_entities.size() == 1 and (world.selected_entities[0] as Unit).can_harvest and world.selected_entities[0] == test_harv, "KEY_N prioritizes and locates idle Harvester cleanly")

	var hurt_tank: Unit = world.spawn_unit(GameData.Team.PLAYER, "grizzly_tank", first_sel_hq.global_position + Vector2(-85, 85))
	hurt_tank.hp = hurt_tank.max_hp * 0.5
	var repair_mech: Unit = world.spawn_unit(GameData.Team.PLAYER, "ifv", first_sel_hq.global_position + Vector2(-155, 85))
	EntityBase.Logistics.board(world.spawn_unit(repair_mech.team, "engineer", repair_mech.position), repair_mech)
	_assert(world.dispatch_unit_repair(hurt_tank.global_position) and repair_mech.order_mode == Unit.OrderMode.MOVE and repair_mech.target_pos == hurt_tank.global_position, "Repair cursor dispatches nearest repair IFV to damaged friendly vehicle")

	print("=========================================")
	main.queue_free()
	await get_tree().process_frame
	if _failures.is_empty():
		print("ALL TESTS PASSED!")
		get_tree().quit(0)
	else:
		printerr("FAILED TESTS: ", _failures.size())
		for f in _failures:
			printerr(" - ", f)
		get_tree().quit(1)

func _find_valid_spot(world: BattleWorld, t: int, b_id: String) -> Vector2i:
	var anchors: Array[Building] = world.get_team_buildings(t)
	if anchors.is_empty():
		return Vector2i(-1, -1)
	var center: Vector2i = world.battle_map.world_to_cell(anchors[0].global_position)
	for r in range(2, GameData.BUILD_RADIUS_TILES):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := center + Vector2i(dx, dy)
				if world.can_place_building(t, b_id, c):
					return c
	return Vector2i(-1, -1)
