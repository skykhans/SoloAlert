extends Node
## Targeted regression tests covering core bugfixes, balance adjustments, audio/EVA buses, spatial building grid, and AI anti-stalemate logic.

var failures := 0
var world: BattleWorld

func check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", msg)
	else:
		print("[PASS] ", msg)

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	if not OS.get_user_data_dir().replace("\\", "/").contains("/.godot/test-profile/"):
		printerr("Refusing to write saves to the live user profile.")
		get_tree().quit(2)
		return
	AudioSynth.set_muted(true)
	world = BattleWorld.new()
	add_child(world)
	world.process_mode = Node.PROCESS_MODE_DISABLED

	verify_iron_curtain_and_mind_control()
	verify_remove_entity_same_frame_safety()
	verify_reload_wakes_process()
	verify_ore_regrowth_fairness()
	verify_fuel_crash_dps()
	verify_balance_and_visual_fixes()
	verify_building_spatial_index()
	verify_mass_visibility()
	verify_contested_sites()
	verify_audio_buses_and_eva()
	verify_ai_anti_stalemate()
	verify_command_and_allied_fixes()

	print("Feature failures: %d" % failures)
	get_tree().quit(0 if failures == 0 else 1)

func verify_contested_sites() -> void:
	for map in GameData.MAPS:
		if map.id == "ring_road": continue
		for count in [2, 8]:
			var seats := []
			for i in count: seats.append({"faction":"allied", "spawn":i, "side":i})
			world.start_match({"map_id":map.id, "seats":seats, "seed":7331})
			var edge := Vector2i.ONE * world.battle_map.side
			var pairs := {"oil":0, "outpost":0}
			for site in world.buildings:
				if site.entity_id not in pairs: continue
				var other := edge - site.grid_size - site.grid_origin
				if other == site.grid_origin: continue
				for b in world.buildings:
					if b.grid_origin == other and b.entity_id == site.entity_id:
						pairs[site.entity_id] += 1
						break
			check(pairs.oil == 2 and pairs.outpost == (4 + 24 * (world.battle_map.side / BattleMap.W) if map.id == "metro" else 4), "Mirrored oil fields and garrisons on %s for %d seats" % [map.id, count])

func verify_mass_visibility() -> void:
	var fog := world.fog_of_war
	fog.set_fog_enabled(true)
	var sources := []
	for i in 500:
		sources.append({"cell":Vector2i(i % fog.side, (i * 7 + i / fog.side) % fog.side), "sight": 2 + (i % 8)})
	var jam := [{"cell":Vector2i(2, 7), "sight":20}]
	for satellite in [false, true]:
		fog.reset_fog()
		fog._begin_recompute(satellite, jam)
		for src in sources: fog.reveal_circle(src.cell, src.sight)
		var reference := fog.state.duplicate()
		fog.reset_fog()
		fog.recompute(sources, satellite, jam)
		check(fog.state == reference, "Mass visibility matches individual circles with jamming and satellite=" + str(satellite))

func verify_iron_curtain_and_mind_control() -> void:
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false})
	var pos := world.battle_map.cell_to_world(Vector2i(40, 40))
	# Case 1: Friendly tank controlled by enemy Psion -> Iron Curtain frees AND shields it
	var my_tank := world.spawn_unit(0, "grizzly_tank", pos)
	var enemy_psion := world.spawn_unit(1, "psion", pos + Vector2(64, 0))
	enemy_psion.take_control(my_tank)
	check(my_tank.team == 1 and my_tank.original_team == 0, "Setup: enemy Psion controls player tank")
	world._apply_support(0, "iron_curtain", my_tank.position, [])
	check(my_tank.team == 0 and my_tank.controller == null and my_tank.iron_curtain_timer == 14.0,
		"Iron Curtain frees enemy-controlled friendly tank and grants 14s shield")

	# Case 2: Enemy tank controlled by player Psion -> Iron Curtain releases control WITHOUT giving enemy 14s invulnerability
	var pos2 := world.battle_map.cell_to_world(Vector2i(48, 40))
	var enemy_tank := world.spawn_unit(1, "rhino_tank", pos2)
	var my_psion := world.spawn_unit(0, "psion", pos2 + Vector2(64, 0))
	my_psion.take_control(enemy_tank)
	check(enemy_tank.team == 0 and enemy_tank.original_team == 1, "Setup: player Psion controls enemy tank")
	world._apply_support(0, "iron_curtain", enemy_tank.position, [])
	check(enemy_tank.team == 1 and enemy_tank.controller == null and enemy_tank.iron_curtain_timer == 0.0,
		"Iron Curtain does not grant enemy an invincible tank when releasing mind control")

func verify_remove_entity_same_frame_safety() -> void:
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false})
	var spot := Vector2i(22, 22)
	var reactor := world.place_building(1, "nuclear_reactor", spot, true)
	var bystander := world.spawn_unit(0, "grizzly_tank", reactor.position + Vector2(90, 0))
	var hp_before := bystander.hp
	world.sell_building(reactor)
	check(not reactor.is_alive, "Sold building immediately sets is_alive = false")
	# Same-frame projectile damage must not hit or detonate the sold reactor
	reactor.take_damage(9999.0, "siege", 0)
	check(bystander.hp == hp_before, "Same-frame hit on sold Nuclear Reactor causes zero detonation damage")

func verify_reload_wakes_process() -> void:
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false})
	var pos := world.battle_map.cell_to_world(Vector2i(36, 40))
	var truck := world.spawn_unit(0, "grizzly_tank", pos)
	var demo := world.spawn_unit(1, "demolition", pos + Vector2(24, 0))
	world.fire_weapon(demo, truck, demo.def_data.weapon, demo.position)
	var elite := world.spawn_unit(0, "rhino_tank", pos + Vector2(96, 0))
	elite.vet_rank = 2
	elite.hp = elite.max_hp * 0.5
	var save_path := "user://test_wake_save.json"
	check(world.save_match(save_path) and world.load_match(save_path), "Save/load with active demolition and damaged Elite succeeds")
	var loaded_truck: Unit = null
	var loaded_elite: Unit = null
	for u in world.get_team_units(0):
		if u.entity_id == "grizzly_tank": loaded_truck = u
		elif u.entity_id == "rhino_tank": loaded_elite = u
	check(loaded_truck != null and not loaded_truck.demolition.is_empty() and loaded_truck.is_processing(),
		"Reloaded unit with demolition charge wakes _process immediately")
	check(loaded_elite != null and loaded_elite.vet_rank == 2 and loaded_elite.is_processing(),
		"Reloaded damaged Elite unit wakes _process for auto-regeneration")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))

func verify_ore_regrowth_fairness() -> void:
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false})
	var map := world.battle_map
	check(map.ore_spawners.size() >= 2, "Ore map has multiple spawners")
	# Clear peripheral ore around ALL spawners to DIRT so every spawner can regrow
	for sp in map.ore_spawners:
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				if dx == 0 and dy == 0: continue
				var c := sp + Vector2i(dx, dy)
				if map.in_bounds(c) and map.building_occ[c.y * map.side + c.x] == 0:
					map.set_tile(c, GameData.TileType.DIRT)
	seed(42)
	var regrown_spawners := {}
	for _tick in 6:
		map._regrow_ore()
		for i in map.ore_spawners.size():
			var sp := map.ore_spawners[i]
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					if dx == 0 and dy == 0: continue
					var c := sp + Vector2i(dx, dy)
					if map.in_bounds(c) and map.get_tile(c) == GameData.TileType.ORE:
						regrown_spawners[i] = true
	check(regrown_spawners.size() > 1, "Ore regrowth updates later spawners too instead of exiting on spawner 0 (%d spawners regrew)" % regrown_spawners.size())

func verify_fuel_crash_dps() -> void:
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false})
	var wing := world.spawn_unit(0, "wing", Vector2(900, 900))
	wing.airfield = null
	wing.landed = false
	wing.returning = true
	wing.fuel = 0.0
	var hp0 := wing.hp
	for _i in 60:
		wing._flight(1.0 / 60.0)
	var lost := hp0 - wing.hp
	# 1 second @ 12 DPS with siege vs light (1.0x) = ~12 damage (previously 60!)
	check(lost >= 10.0 and lost <= 14.0, "Out-of-fuel jet crash deals ~12 DPS at 60Hz (lost=%.1f)" % lost)

func verify_balance_and_visual_fixes() -> void:
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false})
	var td_def := GameData.get_unit_def("tank_destroyer")
	var griz_def := GameData.get_unit_def("grizzly_tank")
	var td_dps: float = float(td_def.weapon.damage) / float(td_def.weapon.cooldown)
	var griz_dps: float = float(griz_def.weapon.damage) / float(griz_def.weapon.cooldown)
	check(td_dps > griz_dps * 1.4 and float(td_def.weapon.range) > float(griz_def.weapon.range),
		"Germany Tank Destroyer meaningfully outperforms Grizzly vs armor (DPS %.1f vs %.1f)" % [td_dps, griz_dps])

	# Libya demo_truck destroys full-HP Power Plant (750 HP)
	var pp := world.place_building(1, "power_plant", Vector2i(50, 50), true)
	var truck := world.spawn_unit(0, "demo_truck", pp.position + Vector2(28, 0))
	truck._destroy(0)
	check(not pp.is_alive, "Libya Demo Truck blast destroys full-HP Power Plant")

	# UK sniper one-shots medium-armor infantry (Tesla Trooper 220 HP)
	var sniper := world.spawn_unit(0, "sniper", Vector2(1000, 1000))
	var tesla := world.spawn_unit(1, "tesla_trooper", Vector2(1150, 1000))
	world.fire_weapon(sniper, tesla, sniper.def_data.weapon, sniper.position)
	for _i in 30:
		world.fx._process(0.05)
	check(not tesla.is_alive, "UK Sniper one-shots medium-armor infantry")

	# Chrono Legionnaire cannot target high-flying Kirov
	var legion := world.spawn_unit(0, "chrono_legion", Vector2(1000, 1200))
	var kirov := world.spawn_unit(1, "kirov", Vector2(1060, 1200))
	check(not legion.can_target(kirov), "Chrono Legionnaire cannot erase airborne Kirov")

	# Mirage tank disguise sprite uses linear filtering matching map trees
	var mirage := world.spawn_unit(0, "mirage_tank", Vector2(1200, 1200))
	check(mirage._disguise_sprite != null and mirage._disguise_sprite.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR,
		"Mirage tank disguise tree uses LINEAR texture filtering")

func verify_building_spatial_index() -> void:
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false})
	var b := world.place_building(1, "power_plant", Vector2i(44, 44), true)
	check(b._b_bucket >= 0 and world.spatial.b_grid[b._b_bucket].has(b), "Placed building registered in SpatialIndex.b_grid")
	var tank := world.spawn_unit(0, "grizzly_tank", b.position + Vector2(120, 0))
	var found := world.find_best_target(tank.position, 220.0, 0, true, tank.get_active_weapon(), tank)
	check(found == b, "CombatSystem.find_best_target finds enemy building via spatial b_grid")
	# Capture updates team without dropping spatial index
	world.capture_building(b, 0)
	check(b._b_bucket >= 0 and world.spatial.b_grid[b._b_bucket].has(b), "Captured building remains indexed in SpatialIndex.b_grid")
	# Removal unindexes cleanly
	var old_bucket := b._b_bucket
	world.sell_building(b)
	check(b._b_bucket == -1 and (world.spatial.b_grid[old_bucket] == null or not world.spatial.b_grid[old_bucket].has(b)),
		"Removed building unindexed cleanly from SpatialIndex.b_grid")

func verify_audio_buses_and_eva() -> void:
	check(AudioServer.get_bus_index("SFX") >= 0 and AudioServer.get_bus_index("UI") >= 0
		and AudioServer.get_bus_index("BGM") >= 0 and AudioServer.get_bus_index("EVA") >= 0,
		"AudioSynth sets up dedicated SFX/UI/BGM/EVA buses")
	var master_idx := AudioServer.get_bus_index("Master")
	var has_limiter := false
	for i in range(AudioServer.get_bus_effect_count(master_idx)):
		if AudioServer.get_bus_effect(master_idx, i) is AudioEffectLimiter:
			has_limiter = true
			break
	check(has_limiter, "Master bus has AudioEffectLimiter preventing clipping")
	for track in ["bgm_march", "bgm_allied", "bgm_soviet"]:
		var wav := AudioSynth._ensure_stream(track)
		check(wav != null and wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "BGM track '%s' synthesizes as looping WAV" % track)
	for sfx in ["repair", "victory_stinger", "defeat_stinger"]:
		check(AudioSynth._ensure_stream(sfx) != null, "SFX '%s' synthesizes cleanly" % sfx)
	var eva_cues := [
		"construction_complete", "unit_ready", "low_power", "radar_online",
		"base_under_attack", "insufficient_funds", "building_captured",
		"nuke_launched", "weather_storm", "iron_curtain", "chronosphere",
		"reinforcements", "victory", "defeat", "unit_promoted", "superweapon_ready", "enemy_superweapon"
	]
	var loaded_eva := 0
	for cue in eva_cues:
		if AudioSynth._ensure_eva_stream(cue) != null:
			loaded_eva += 1
	check(loaded_eva == eva_cues.size(), "All %d Chinese EVA voice cues load cleanly (%d/%d)" % [eva_cues.size(), loaded_eva, eva_cues.size()])
	AudioSynth.stop_bgm()
	check(AudioSynth._bgm_player.stream == null, "stop_bgm clears active stream reference")

func verify_ai_anti_stalemate() -> void:
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false, "ai_difficulty": "normal"})
	var ai: SkirmishAI = world.ai_commander
	# 1. AI rebuilds MCV if ConYard is lost while War Factory + Radar exist
	var wf := world.place_building(1, "war_factory", Vector2i(62, 18), true)
	world.place_building(1, "radar", Vector2i(66, 18), true)
	var cy := world.find_first_building(1, "con_yard")
	world._remove_entity(cy)
	world.add_credits(1, 3000)
	check(ai._economy.should_build_expansion_mcv(), "AI queues replacement MCV when ConYard is destroyed and War Factory survives")

	# 2. Multi-anchor find_build_spot works even when first anchor is surrounded
	var spot := ai._economy.find_build_spot("power_plant")
	check(spot.x >= 0 and wf.is_alive, "AI find_build_spot falls back across surviving buildings")

	# 3. Single raider near base does NOT freeze an entire 10-tank offensive army
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false, "ai_difficulty": "normal"})
	ai = world.ai_commander
	ai._attack_cd = 0.0
	var ai_base := world.find_first_building(1, "con_yard").position
	var p_base := world.find_first_building(0, "con_yard").position
	# Single player raider near AI base
	var raider := world.spawn_unit(0, "gi", ai_base + Vector2(-180, 0))
	# Give AI 10 idle rhino tanks
	var tanks: Array[Unit] = []
	for i in 10:
		tanks.append(world.spawn_unit(1, "rhino_tank", ai_base + Vector2(-80, 90 + i * 24)))
	ai._observe()
	ai._coordinate_army()
	var defending := 0
	var attacking_far := 0
	for tk in tanks:
		if tk.order_mode == Unit.OrderMode.ATTACK_MOVE:
			if tk.target_pos.distance_to(raider.position) < 80.0:
				defending += 1
			elif tk.target_pos.distance_to(p_base) < 400.0:
				attacking_far += 1
	check(defending >= 1 and defending <= 3 and attacking_far >= 4,
		"Single raider draws proportional defense (%d) without freezing offensive wave (%d)" % [defending, attacking_far])

	world.elapsed_time = 1200
	ai._contacts.assign([raider])
	ai._known_bases = {p_base: 2500}
	ai._attack_cd = 0
	for tank in tanks: tank.order_attack_move(p_base)
	ai._coordinate_army()
	check(tanks.filter(func(u): return u.target_pos == p_base).size() >= 8, "One raider can recall at most two advancing tanks")
	for tank in tanks: tank.order_stop()
	ai._attack_cd = 0
	ai._coordinate_army()
	check(tanks.any(func(u): return u.target_pos == p_base), "Late reserves attack the last sighted base while guards handle the diversion")

func verify_command_and_allied_fixes() -> void:
	world.start_match({"map_id": "ore_valley", "seed": 2026, "fog_enabled": false, "seats": [
		{"side": 0, "spawn": 0, "faction": "allied", "style": 0},
		{"side": 0, "spawn": 2, "faction": "allied", "style": 0},
		{"side": 1, "spawn": 1, "faction": "soviet", "style": 0},
	]})
	# Mixed selection KEY_D activates building AND deploys GI
	var bar := world.place_building(0, "barracks", Vector2i(18, 66), true)
	var gi := world.spawn_unit(0, "gi", bar.position + Vector2(96, 0))
	world._clear_selection()
	world._add_to_selection(bar)
	world._add_to_selection(gi)
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = KEY_D
	world.commands.handle_hotkey(ev)
	check(gi.deployed, "KEY_D deploys units even when a building is also selected")

	# Engineer can be ordered via player click to repair an allied team's damaged building
	var ally_cy := world.find_first_building(1, "con_yard")
	ally_cy.hp = ally_cy.max_hp * 0.5
	var eng := world.spawn_unit(0, "engineer", ally_cy.position + Vector2(96, 0))
	world._clear_selection()
	world._add_to_selection(eng)
	world.commands.try_order(ally_cy.position, ally_cy, false)
	check(eng.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and eng.target_entity == ally_cy,
		"Player Engineer accepts smart-click repair order on allied team building")
