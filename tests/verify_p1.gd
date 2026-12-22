extends Node
## Comprehensive headless verification suite for P1 (Tasks 06-11):
## 06: Runtime stat verification across all buildings, units, and faction/country variants
## 07: Combat rules, target filtering, min_range, deploy, splash, armor matrix, veterancy, multi-shot & cadence
## 08: Full economy cash-flow ledger, mixed ore+gem cap, oil/crates/sell/repair/last-credit/multi-queue/AI multipliers
## 09: Prerequisites, power, multi-factory speed, primary promotion, rally points, air slots & mid-queue interruptions
## 10: Exhaustive unit abilities & building synergies (success, invalid target, cancel, save/load, HUD state/cooldown)
## 11: Nine-country rules across Player, AI, default skirmish configs, and Save/Load

var failures := 0
var main: MainController
var w: BattleWorld
var hud: BattleHUD

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)
	else:
		print("[PASS] ", label)

func _ready() -> void:
	call_deferred("run")

func run() -> void:
	if not OS.get_user_data_dir().replace("\\", "/").contains("/.godot/test-profile/"):
		printerr("Use the isolated test profile in tests/verify_features.ps1")
		get_tree().quit(2)
		return
	AudioSynth.set_muted(true)
	Profile.config.clear()
	Profile.bindings.clear()
	main = preload("res://scenes/main.tscn").instantiate()
	add_child(main)
	w = main._battle_world
	hud = main._battle_hud
	await get_tree().process_frame

	verify_task06_stats()
	verify_task07_combat()
	verify_task08_economy()
	verify_task09_production_power()
	verify_catalog_production()
	verify_task10_abilities()
	verify_task11_countries()

	main.queue_free()
	await get_tree().process_frame
	print("P1 failures: ", failures)
	if failures == 0:
		print("ALL TESTS PASSED!")
	get_tree().quit(int(failures > 0))

func _start_clean(cfg: Dictionary = {}) -> void:
	var base := {
		"map_id": "ore_valley",
		"seed": 2026,
		"fog_enabled": false,
		"starting_credits": 20000,
		"ai_difficulty": "normal",
	}
	for k in cfg:
		base[k] = cfg[k]
	main._start_match(base)

func _find_spot(t: int, b_id: String, around: Vector2i = Vector2i(-1, -1)) -> Vector2i:
	var center := around
	if center.x < 0:
		var bs := w.get_team_buildings(t)
		if bs.is_empty(): return Vector2i(-1, -1)
		center = w.battle_map.world_to_cell(bs[0].global_position)
	for r in range(2, GameData.BUILD_RADIUS_TILES):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := center + Vector2i(dx, dy)
				if w.can_place_building(t, b_id, c):
					return c
	return Vector2i(-1, -1)

# =============================================================================
# TASK 06: Stats Audit & Runtime Parity Across All Buildings and Units
# =============================================================================
func verify_task06_stats() -> void:
	_start_clean({"seats": [
		{"country": "美国", "faction": "allied", "side": 0, "spawn": 0},
		{"country": "俄罗斯", "faction": "soviet", "side": 1, "spawn": 1},
		{"country": "韩国", "faction": "allied", "side": 0, "spawn": 2},
	]})
	var b_errors := []
	for id in GameData.BUILDINGS:
		var d: Dictionary = GameData.BUILDINGS[id]
		var factions: Array = ["allied", "soviet"] if d.faction == "both" else [d.faction]
		for fac in factions:
			var t := 0 if fac == "allied" else 1
			var expected := GameData.faction_item(d, fac, w.team_state[t].country)
			var b := Building.new()
			b.setup(id, t, fac, Vector2i(30, 30), w)
			if b.display_name != str(expected.name): b_errors.append(id + ":name")
			if b.cost != int(expected.cost): b_errors.append(id + ":cost")
			if not is_equal_approx(b.max_hp, float(expected.hp)): b_errors.append(id + ":hp")
			if b.armor_type != str(expected.armor): b_errors.append(id + ":armor")
			if b.power_delta != int(expected.power): b_errors.append(id + ":power")
			if b.sight_range != int(expected.sight): b_errors.append(id + ":sight")
			if b.capacity != int(expected.get("capacity", 0)): b_errors.append(id + ":capacity")
			var wdef: Dictionary = b.def_data.get("weapon", {})
			print("STAT_B|%s|%s|%s|%d|%.4f|%.0f|%s|%d|%d|%d|%.0f|%.2f|%.0f" % [
				id, fac, b.display_name, b.cost, float(expected.build_time), b.max_hp, b.armor_type,
				b.sight_range, b.power_delta, b.capacity,
				float(wdef.get("range", 0.0)), float(wdef.get("cooldown", 0.0)), float(wdef.get("damage", 0.0))
			])
			b.free()
	check(b_errors.is_empty(), "06 All %d buildings match GameData runtime fields %s" % [GameData.BUILDINGS.size(), b_errors])

	var u_errors := []
	for id in GameData.UNITS:
		var d: Dictionary = GameData.UNITS[id]
		var variants := []
		if id == "wing":
			variants = [{"t": 0, "fac": "allied"}, {"t": 2, "fac": "allied"}]
		elif d.faction == "both":
			variants = [{"t": 0, "fac": "allied"}, {"t": 1, "fac": "soviet"}]
		else:
			variants = [{"t": 0 if d.faction == "allied" else 1, "fac": d.faction}]
		for v in variants:
			var t: int = v.t
			var fac: String = v.fac
			var expected := GameData.faction_item(d, fac, w.team_state[t].country)
			var u := w.spawn_unit(t, id, Vector2(1200, 1200), fac)
			if u.display_name != str(expected.name): u_errors.append(id + ":name")
			if not is_equal_approx(u.max_hp, float(expected.hp)): u_errors.append(id + ":hp")
			if u.armor_type != str(expected.armor): u_errors.append(id + ":armor")
			if not is_equal_approx(u.move_speed, float(expected.speed)): u_errors.append(id + ":speed")
			if u.sight_range != int(expected.sight): u_errors.append(id + ":sight")
			if u.capacity != int(expected.get("capacity", 0)): u_errors.append(id + ":capacity")
			if u.can_harvest and u.harvest_capacity != int(expected.get("harvest_capacity", 700)): u_errors.append(id + ":hcap")
			var wdef: Dictionary = u.def_data.get("weapon", {}) if id == "wing" else u.get_active_weapon()
			print("STAT_U|%s|%s|%s|%s|%d|%.4f|%.0f|%s|%.0f|%d|%d|%.0f|%.0f|%.2f|%.0f" % [
				id, fac, w.team_state[t].country, u.display_name, int(expected.cost), float(expected.build_time),
				u.max_hp, u.armor_type, u.move_speed, u.sight_range,
				u.harvest_capacity if u.can_harvest else u.capacity,
				float(wdef.get("range", 0.0)), float(wdef.get("min_range", 0.0)),
				float(wdef.get("cooldown", 0.0)), float(wdef.get("damage", 0.0))
			])
			w._remove_entity(u)
	check(u_errors.is_empty(), "06 All %d units and variants match GameData runtime fields %s" % [GameData.UNITS.size(), u_errors])

	# Runtime discrepancy verification for Task 06:
	# 1) Harvester yield at the configured 0.42 s interval
	var ore_c := Vector2i(36, 36)
	var gem_c := Vector2i(38, 36)
	w.battle_map.set_tile(ore_c, GameData.TileType.ORE)
	w.battle_map.set_tile(gem_c, GameData.TileType.GEM)
	var h_ore := w.spawn_unit(0, "harvester", w.battle_map.cell_to_world(ore_c))
	h_ore.order_harvest_cell(ore_c)
	for _i in 42: h_ore._physics_process(0.1) # 4.2s -> 10 scoops * 28 = 280
	var ore_gained := h_ore.cargo
	var h_gem := w.spawn_unit(0, "harvester", w.battle_map.cell_to_world(gem_c))
	h_gem.order_harvest_cell(gem_c)
	for _i in 42: h_gem._physics_process(0.1) # 4.2s -> 10 scoops * 58 = 580
	var gem_gained := h_gem.cargo
	check(ore_gained == 280 and gem_gained == 580, "06 Harvester measured 4.2s yield: ORE=%d (66.7/s), GEM=%d (138.1/s)" % [ore_gained, gem_gained])

	# 2) Apocalypse Tank dual_shell effective volley damage = 2 * 0.55 * 148 = 162.8 (* armor)
	var apoc := w.spawn_unit(1, "apocalypse_tank", Vector2(1400, 1400))
	var dummy := w.spawn_unit(0, "ifv", Vector2(1500, 1400)) # medium armor: cannon mult = 1.0
	dummy.max_hp = 5000.0; dummy.hp = 5000.0
	w.fire_weapon(apoc, dummy, apoc.get_active_weapon(), apoc.global_position)
	for _i in 20: w.fx._process(0.05)
	var apoc_volley := 5000.0 - dummy.hp
	check(is_equal_approx(apoc_volley, 148.0 * 1.10 * 0.81), "06 Apocalypse dual_shell deals 1.10x a single hit (%.2f)" % apoc_volley)

	# 3) Tanya C4 effective damage = 1400 * 10.0 = 14000 vs building
	var tanya := w.spawn_unit(0, "tanya", Vector2(1600, 1400))
	var b_tgt := w.place_building(1, "con_yard", Vector2i(52, 43), true)
	b_tgt.max_hp = 20000.0; b_tgt.hp = 20000.0
	tanya.position = b_tgt.global_position + Vector2(-50, 0)
	tanya.order_attack(b_tgt)
	tanya._physics_process(0.05)
	var c4_dealt := 20000.0 - b_tgt.hp
	check(is_equal_approx(c4_dealt, 14000.0 * 0.81), "06 Tanya C4 retains the building multiplier (%.1f)" % c4_dealt)

# =============================================================================
# TASK 07: Combat Targeting, Min Range, Deploy, Splash, Armor, Vet & Cadence
# =============================================================================
func verify_task07_combat() -> void:
	_start_clean()
	var origin := Vector2(1300, 1300)

	# 7a. Target types & dynamic takeoff invalidation
	var g_tank := w.spawn_unit(0, "grizzly_tank", origin)
	var kirov := w.spawn_unit(1, "kirov", origin + Vector2(120, 0))
	var sky := w.spawn_unit(1, "sky_trooper", origin + Vector2(100, 0))
	g_tank.order_attack(kirov)
	check(g_tank.order_mode == Unit.OrderMode.IDLE and w.find_best_target(origin, 200, 0, true, g_tank.get_active_weapon()) == null,
		"07 Ground-only tank refuses air target orders and auto-acquire")

	# Landed wing targeted by ground tank -> takes off -> tank drops invalid air target
	var enemy_af := w.place_building(1, "airfield", Vector2i(46, 40), true)
	var e_wing := w.spawn_unit(1, "wing", enemy_af.position)
	var tank_vs_wing := w.spawn_unit(0, "grizzly_tank", enemy_af.position + Vector2(-110, 0))
	tank_vs_wing.order_attack(e_wing)
	check(tank_vs_wing.order_mode == Unit.OrderMode.ATTACK_TARGET and tank_vs_wing.target_entity == e_wing,
		"07 Ground tank can target landed aircraft")
	e_wing.order_move(enemy_af.position + Vector2(200, 0))
	e_wing._physics_process(0.05) # takes off -> is_air = true
	tank_vs_wing._physics_process(0.05)
	check(e_wing.is_air and tank_vs_wing.target_entity == null and tank_vs_wing.order_mode == Unit.OrderMode.GUARD,
		"07 Ground tank drops aircraft target once it becomes airborne")

	# air_only defenses ignore ground units and buildings
	_start_clean()
	var pat := w.place_building(0, "patriot", Vector2i(36, 36), true)
	var flk := w.place_building(1, "flak_cannon", Vector2i(40, 36), true)
	var e_rhino := w.spawn_unit(1, "rhino_tank", pat.global_position + Vector2(80, 0))
	check(w.find_best_target(pat.global_position, 330, 0, true, pat.def_data.weapon) == null, "07 Patriot air_only ignores ground tank")
	var e_air := w.spawn_unit(1, "sky_trooper", pat.global_position + Vector2(140, 0))
	check(w.find_best_target(pat.global_position, 330, 0, true, pat.def_data.weapon) == e_air, "07 Patriot air_only locks air target")
	var p_air := w.spawn_unit(0, "sky_trooper", flk.global_position + Vector2(120, 0))
	check(w.find_best_target(flk.global_position, 300, 1, true, flk.def_data.weapon) == p_air, "07 Flak Cannon air_only locks air target")

	# Prism tank chain split must NOT hit air units
	var ptank := w.spawn_unit(0, "prism_tank", Vector2(1000, 1600))
	var g1 := w.spawn_unit(1, "rhino_tank", Vector2(1150, 1600))
	var g2 := w.spawn_unit(1, "conscript", Vector2(1210, 1600))
	var air_near := w.spawn_unit(1, "kirov", Vector2(1180, 1600))
	var air_hp := air_near.hp
	w.fire_weapon(ptank, g1, ptank.get_active_weapon(), ptank.global_position)
	check(g2.hp < g2.max_hp and air_near.hp == air_hp, "07 Prism tank chain splits hit ground neighbor but never air units")

	# Unarmed units refuse combat chase
	var mcv := w.spawn_unit(0, "mcv", Vector2(900, 1600))
	var eng_u := w.spawn_unit(0, "engineer", Vector2(930, 1600))
	mcv.order_attack(g1)
	eng_u.order_attack(g1)
	check(mcv.order_mode == Unit.OrderMode.IDLE and eng_u.order_mode == Unit.OrderMode.IDLE, "07 Unarmed units ignore attack orders on enemy units")

	# 7b. Minimum range (V3 launcher min_range = 95.0)
	_start_clean()
	var v3 := w.spawn_unit(1, "v3_launcher", Vector2(1300, 1300))
	var too_close := w.spawn_unit(0, "grizzly_tank", Vector2(1355, 1300)) # 55px < 95
	var in_band := w.spawn_unit(0, "grizzly_tank", Vector2(1520, 1300)) # 220px in [95, 355]
	check(w.find_best_target(v3.position, 355, 1, false, v3.get_active_weapon()) == in_band,
		"07 V3 find_best_target skips enemy inside min_range and picks valid target")
	w._remove_entity(in_band)
	v3.order_attack(too_close)
	var shots_before := w.fx._projectiles.size()
	v3._physics_process(0.05)
	check(w.fx._projectiles.size() == shots_before and v3.position.distance_to(too_close.position) > 55.0,
		"07 V3 inside min_range backs away without firing")
	for _i in 30: v3._physics_process(0.05)
	check(v3.position.distance_to(too_close.position) >= 94.0 and w.fx._projectiles.size() > shots_before,
		"07 V3 fires once backed beyond min_range (dist=%.1f)" % v3.position.distance_to(too_close.position))
	# V3 ATTACK_GROUND inside min_range also backs away before firing
	var v3_ag := w.spawn_unit(1, "v3_launcher", Vector2(1600, 1600))
	var ag_pt := v3_ag.position + Vector2(45, 0)
	v3_ag.order_attack_ground(ag_pt)
	var ag_shots0 := w.fx._projectiles.size()
	v3_ag._physics_process(0.05)
	var ag_backed := v3_ag.position.distance_to(ag_pt) > 45.0 and w.fx._projectiles.size() == ag_shots0
	for _i in 30: v3_ag._physics_process(0.05)
	check(ag_backed and v3_ag.position.distance_to(ag_pt) >= 94.0 and w.fx._projectiles.size() > ag_shots0,
		"07 V3 ATTACK_GROUND inside min_range backs away before firing")

	# Non-homing V3 missile vs homing Grizzly shell
	_start_clean()
	var v3_nh := w.spawn_unit(1, "v3_launcher", Vector2(1100, 1300))
	var runner := w.spawn_unit(0, "ifv", Vector2(1380, 1300))
	var runner_hp := runner.hp
	w.fire_weapon(v3_nh, runner, v3_nh.get_active_weapon(), v3_nh.global_position)
	runner.position = Vector2(1380, 1520) # moves 220px away before impact
	for _i in 40: w.fx._process(0.05)
	check(runner.hp == runner_hp, "07 V3 missile is non-homing and misses displaced target")

	var hom_tank := w.spawn_unit(0, "grizzly_tank", Vector2(1100, 1450))
	var hom_tgt := w.spawn_unit(1, "rhino_tank", Vector2(1240, 1450))
	var hom_hp := hom_tgt.hp
	w.fire_weapon(hom_tank, hom_tgt, hom_tank.get_active_weapon(), hom_tank.global_position)
	hom_tgt.position = Vector2(1240, 1560)
	for _i in 20: w.fx._process(0.05)
	check(hom_tgt.hp < hom_hp, "07 Tank shell homes onto moving target")

	# 7c. GI movement & deploy damage reduction + stays deployed in-range
	var gi := w.spawn_unit(0, "gi", Vector2(1300, 1600))
	var gi_raw_hp := gi.hp
	gi.take_damage(40.0, "cannon", 1)
	var undep_dmg := gi_raw_hp - gi.hp
	gi.hp = gi.max_hp
	gi.trigger_deploy()
	gi.take_damage(40.0, "cannon", 1)
	var dep_dmg := gi.max_hp - gi.hp
	check(is_equal_approx(undep_dmg, 17.82) and is_equal_approx(dep_dmg, undep_dmg * 0.65),
		"07 GI deploy cuts incoming damage by 35%% (%.2f -> %.2f)" % [undep_dmg, dep_dmg])
	gi.order_attack_ground(gi.position + Vector2(150, 0))
	check(gi.deployed, "07 Deployed GI stays deployed when force-firing within deployed range")
	var e_dep_b := w.place_building(1, "con_yard", Vector2i(46, 50), true) # radius ~43.2
	gi.position = e_dep_b.global_position + Vector2(-215, 0) # > 195 but <= 195 + 43.2
	gi.order_attack(e_dep_b)
	check(gi.deployed, "07 Deployed GI stays deployed when attacking building within range+radius")
	gi.order_attack_ground(gi.position + Vector2(260, 0))
	check(not gi.deployed, "07 Deployed GI undeploys when force-firing beyond deployed range")

	# 7d. Splash falloff exact math (units 1.0->0.40 & buildings 1.0->0.45) + garrison multi-shot
	_start_clean()
	var c_pos := Vector2(1300, 1300)
	var u0 := w.spawn_unit(1, "ifv", c_pos)
	var u30 := w.spawn_unit(1, "ifv", c_pos + Vector2(30, 0))
	var u60 := w.spawn_unit(1, "ifv", c_pos + Vector2(60, 0))
	var u90 := w.spawn_unit(1, "ifv", c_pos + Vector2(90, 0)) # d=90 > 60+12 -> 0
	for u in [u0, u30, u60, u90]: u.max_hp = 1000.0; u.hp = 1000.0
	w.apply_area_damage(c_pos, 60.0, 100.0, "cannon", 0)
	var b_sp := w.place_building(1, "wall", Vector2i(46, 40), true) # 1x1 radius = 14.4
	b_sp.max_hp = 1000.0; b_sp.hp = 1000.0
	var b_dist_center := b_sp.global_position + Vector2(30.0 + b_sp.radius * 0.65, 0) # effective d = 30 -> falloff lerpf(1.0, 0.45, 0.5) = 0.725
	w.apply_area_damage(b_dist_center, 60.0, 100.0, "cannon", 0)
	check(is_equal_approx(1000.0 - u0.hp, 81.0) and is_equal_approx(1000.0 - u30.hp, 81.0 * 0.7) and is_equal_approx(1000.0 - u60.hp, 81.0 * 0.4) and u90.hp == 1000.0 and is_equal_approx(1000.0 - b_sp.hp, 81.0 * 0.725),
		"07 Area splash applies attack and defense once before linear falloff")

	# Garrison multi-passenger immediate fire (2 GIs fire 2 shots without 1s idle penalty)
	_start_clean()
	var g_house := w.place_building(0, "outpost", Vector2i(40, 46), true)
	EntityBase.Logistics.board(w.spawn_unit(0, "gi", g_house.position), g_house)
	EntityBase.Logistics.board(w.spawn_unit(0, "gi", g_house.position), g_house)
	g_house._process(0.5) # no enemy yet -> _fire_cd must stay 0.0!
	var cd_idle := g_house._fire_cd
	var g_foe := w.spawn_unit(1, "rhino_tank", g_house.position + Vector2(120, 0))
	var p_pre := w.fx._projectiles.size()
	g_house._process(0.05) # fires 2 shots immediately!
	check(cd_idle == 0.0 and w.fx._projectiles.size() == p_pre + 2, "07 Garrisoned outpost fires immediately on enemy entry (2 passengers -> 2 shots)")

	# 7e. Full Armor Multiplier Matrix
	var armor_ok := true
	var targets := {
		"light": w.spawn_unit(1, "conscript", Vector2(1600, 1300)),
		"medium": w.spawn_unit(1, "ifv", Vector2(1640, 1300)),
		"heavy": w.spawn_unit(1, "rhino_tank", Vector2(1680, 1300)),
		"building": w.place_building(1, "power_plant", Vector2i(55, 42), true),
	}
	for dtype in GameData.ARMOR_MULTIPLIERS:
		for atype in targets:
			var tgt: EntityBase = targets[atype]
			tgt.max_hp = 10000.0; tgt.hp = 10000.0
			tgt.take_damage(100.0, dtype, 0)
			var expected_mult := float(GameData.ARMOR_MULTIPLIERS[dtype][atype])
			if dtype != "iron": expected_mult *= 0.81
			var expected_dmg := maxf(1.0, 100.0 * expected_mult) if expected_mult > 0.0 else 0.0
			if not is_equal_approx(10000.0 - tgt.hp, expected_dmg):
				armor_ok = false
				printerr("Armor mismatch %s vs %s: got %.2f expected %.2f" % [dtype, atype, 10000.0 - tgt.hp, expected_dmg])
	check(armor_ok, "07 Complete damage matrix verified against all four armor classes")

	# 7f. Veterancy multipliers & Elite self-heal
	var vt := w.spawn_unit(0, "grizzly_tank", Vector2(1200, 1200))
	var base_hp := vt.max_hp
	vt.gain_xp(350.0)
	var r1_ok := vt.vet_rank == 1 and is_equal_approx(vt.max_hp, round(base_hp * 1.25)) and is_equal_approx(vt.get_damage_mult(), 1.25) and is_equal_approx(vt.get_cooldown_mult(), 0.85) and is_equal_approx(vt.get_speed_mult(), 1.15)
	vt.gain_xp(650.0)
	var r2_ok := vt.vet_rank == 2 and is_equal_approx(vt.max_hp, round(base_hp * 1.55)) and is_equal_approx(vt.get_damage_mult(), 1.55) and is_equal_approx(vt.get_cooldown_mult(), 0.65) and is_equal_approx(vt.get_speed_mult(), 1.25)
	vt.hp -= 50.0
	var hp_pre := vt.hp
	vt._process(2.0)
	check(r1_ok and r2_ok and is_equal_approx(vt.hp - hp_pre, vt.max_hp * 0.04), "07 Veterancy rank 1/2 stats and elite 2% HP/s self-heal verified")

	# 7g. Fixed-position 10-shot cadence matrix (units, buildings, ranks, step sizes, speeds, mid-save/load)
	var scenarios := [
		{"id": "gi", "b": false, "dep": false, "rank": 0, "tgt": "conscript", "dist": 100.0},
		{"id": "gi", "b": false, "dep": true, "rank": 0, "tgt": "conscript", "dist": 150.0},
		{"id": "gi", "b": false, "dep": false, "rank": 2, "tgt": "conscript", "dist": 100.0},
		{"id": "grizzly_tank", "b": false, "dep": false, "rank": 0, "tgt": "rhino_tank", "dist": 140.0},
		{"id": "grizzly_tank", "b": false, "dep": false, "rank": 1, "tgt": "rhino_tank", "dist": 140.0},
		{"id": "grizzly_tank", "b": false, "dep": false, "rank": 2, "tgt": "rhino_tank", "dist": 140.0},
		{"id": "rhino_tank", "b": false, "dep": false, "rank": 0, "tgt": "grizzly_tank", "dist": 140.0},
		{"id": "prism_tank", "b": false, "dep": false, "rank": 0, "tgt": "rhino_tank", "dist": 200.0},
		{"id": "apocalypse_tank", "b": false, "dep": false, "rank": 0, "tgt": "grizzly_tank", "dist": 150.0},
		{"id": "v3_launcher", "b": false, "dep": false, "rank": 0, "tgt": "rhino_tank", "dist": 200.0},
		{"id": "pillbox", "b": true, "dep": false, "rank": 0, "tgt": "conscript", "dist": 100.0},
		{"id": "pillbox", "b": true, "dep": false, "rank": 0, "tgt": "rhino_tank", "dist": 100.0},
		{"id": "sentry_gun", "b": true, "dep": false, "rank": 0, "tgt": "gi", "dist": 100.0},
		{"id": "sentry_gun", "b": true, "dep": false, "rank": 0, "tgt": "grizzly_tank", "dist": 100.0},
		{"id": "tesla_coil", "b": true, "dep": false, "rank": 0, "tgt": "grizzly_tank", "dist": 180.0},
		{"id": "prism_tower", "b": true, "dep": false, "rank": 0, "tgt": "rhino_tank", "dist": 180.0},
		{"id": "grand_cannon", "b": true, "dep": false, "rank": 0, "tgt": "rhino_tank", "dist": 210.0},
		{"id": "patriot", "b": true, "dep": false, "rank": 0, "tgt": "kirov", "dist": 220.0},
		{"id": "flak_cannon", "b": true, "dep": false, "rank": 0, "tgt": "kirov", "dist": 220.0},
		{"id": "phase_ranger", "b": false, "dep": false, "rank": 1, "tgt": "conscript", "dist": 140.0},
		{"id": "pulse_scout", "b": false, "dep": false, "rank": 1, "tgt": "conscript", "dist": 140.0},
		{"id": "sky_lancer", "b": false, "dep": false, "rank": 1, "tgt": "sky_trooper", "dist": 140.0},
		{"id": "arc_guard", "b": false, "dep": false, "rank": 1, "tgt": "grizzly_tank", "dist": 160.0},
	]
	var cadence_ok := true
	for sc in scenarios:
		var r := _measure_10_attacks(sc.id, sc.b, sc.dep, sc.rank, sc.tgt, sc.dist, 60, 1.0, false)
		print("CADENCE|%s|dep=%s|r=%d|tgt=%s|hz=60|spd=1.0|reload=false|first=%.4f|ten_span=%.4f|per_hit=%.2f|rem=%.2f" % [
			sc.id, str(sc.dep), sc.rank, sc.tgt, r.first_hit, r.ten_span, r.per_hit, r.rem_hp
		])
		if sc.id in ["pillbox", "sentry_gun"]:
			var factor := 1.25 if sc.tgt in ["gi", "conscript"] else 0.18
			check(is_equal_approx(r.per_hit, GameData.BUILDINGS[sc.id].weapon.damage * factor * 0.81), "07 %s armor effectiveness against %s" % [sc.id, sc.tgt])
		if r.hits != 10 or absf(r.ten_span - r.expected_span) > 0.05:
			cadence_ok = false
			printerr("Cadence mismatch for %s: hits=%d span=%.4f exp=%.4f" % [sc.id, r.hits, r.ten_span, r.expected_span])
	check(cadence_ok, "07 10-attack cadence and damage verified across %d unit/building/rank profiles" % scenarios.size())

	# Step-size (20/30/60/120 Hz), speed (1.0x/1.5x/2.0x), and mid-sequence save/load invariance
	var inv_ok := true
	for id in ["gi", "grizzly_tank", "prism_tank", "apocalypse_tank"]:
		var ref := _measure_10_attacks(id, false, false, 0, "rhino_tank", 130.0, 60, 1.0, false)
		for hz in [20, 30, 60, 120]:
			var m := _measure_10_attacks(id, false, false, 0, "rhino_tank", 130.0, hz, 1.0, false)
			var tol := (1.0 / float(hz)) + 0.002
			if m.hits != 10 or not is_equal_approx(m.per_hit, ref.per_hit) or not is_equal_approx(m.rem_hp, ref.rem_hp) or absf(m.ten_span - ref.expected_span) > tol:
				inv_ok = false
				printerr("Hz invariance fail %s @ %dHz: span=%.4f exp=%.4f rem=%.2f ref=%.2f" % [id, hz, m.ten_span, ref.expected_span, m.rem_hp, ref.rem_hp])
		for spd in [1.0, 1.5, 2.0]:
			var m := _measure_10_attacks(id, false, false, 0, "rhino_tank", 130.0, 60, spd, false)
			if m.hits != 10 or not is_equal_approx(m.rem_hp, ref.rem_hp) or absf(m.ten_span - ref.expected_span) > 0.025:
				inv_ok = false
				printerr("Speed invariance fail %s @ %.1fx" % [id, spd])
		var mr := _measure_10_attacks(id, false, false, 0, "rhino_tank", 130.0, 60, 1.0, true)
		if id == "grizzly_tank":
			print("CADENCE_INV|%s|reload=true|first=%.4f|ten_span=%.4f|per_hit=%.2f|rem=%.2f" % [id, mr.first_hit, mr.ten_span, mr.per_hit, mr.rem_hp])
		if mr.hits != 10 or not is_equal_approx(mr.per_hit, ref.per_hit) or not is_equal_approx(mr.rem_hp, ref.rem_hp) or absf(mr.ten_span - ref.expected_span) > 0.025:
			inv_ok = false
			printerr("Mid-reload invariance fail %s: hits=%d span=%.4f exp=%.4f rem=%.2f ref=%.2f" % [id, mr.hits, mr.ten_span, ref.expected_span, mr.rem_hp, ref.rem_hp])
	Engine.time_scale = 1.0
	check(inv_ok, "07 Combat cadence, single-hit damage & remaining HP invariant across 20/30/60/120 Hz, 1x/1.5x/2x and mid-fight save/load")

func _measure_10_attacks(atk_id: String, is_b: bool, dep: bool, rank: int, tgt_id: String, dist: float, hz: int, spd: float, mid_reload: bool) -> Dictionary:
	var atk_fac := "soviet" if (GameData.BUILDINGS.get(atk_id, GameData.UNITS.get(atk_id, {})).get("faction", "allied") == "soviet") else "allied"
	var tgt_fac := "allied" if atk_fac == "soviet" else "soviet"
	_start_clean({"player_faction": atk_fac, "enemy_faction": tgt_fac})
	Engine.time_scale = spd
	# Provide ample power for building defenses
	w.place_building(0, "power_plant", Vector2i(14, 66), true)
	w.place_building(0, "power_plant", Vector2i(17, 66), true)
	var atk_pos := Vector2(1280, 1280)
	var attacker: EntityBase
	var expected_cd := 1.0
	if is_b:
		var b := w.place_building(0, atk_id, Vector2i(40, 40), true)
		atk_pos = b.global_position
		attacker = b
		expected_cd = float(b.def_data.weapon.cooldown)
	else:
		var u := w.spawn_unit(0, atk_id, atk_pos)
		u._hull_angle = 0.0
		u._turret_angle = 0.0
		if dep: u.trigger_deploy()
		attacker = u
		expected_cd = float(u.get_active_weapon().cooldown)
	if rank == 1: attacker.gain_xp(350.0)
	elif rank == 2: attacker.gain_xp(1000.0)
	expected_cd *= attacker.get_cooldown_mult()

	var target := w.spawn_unit(1, tgt_id, atk_pos + Vector2(dist, 0))
	target.max_hp = 20000.0
	target.hp = 20000.0
	target.def_data = target.def_data.duplicate(true)
	target.def_data.erase("weapon")
	target.def_data.erase("self_heal")
	target.order_stop()
	if not is_b:
		(attacker as Unit).order_attack(target)

	var dt := 1.0 / float(hz)
	var sim_t := 0.0
	var prev_hp := target.hp
	var hit_times: Array[float] = []
	var first_dmg := 0.0
	var reloaded := false
	var max_steps := int(ceil((expected_cd * 12.0 + 5.0) * float(hz)))
	for _step in max_steps:
		sim_t += dt
		if is_b:
			(attacker as Building)._process(dt)
		else:
			(attacker as Unit)._physics_process(dt)
		w.fx._process(dt)
		if target.hp < prev_hp:
			var delta_hp := prev_hp - target.hp
			if hit_times.is_empty():
				first_dmg = delta_hp
			hit_times.append(sim_t)
			prev_hp = target.hp
			if hit_times.size() == 10:
				break
			if mid_reload and not reloaded and hit_times.size() == 5:
				reloaded = true
				w.save_match()
				w.load_match()
				# Rebind references after reload
				for e in (w.buildings if is_b else w.units):
					if e.team == 0 and e.entity_id == atk_id and e.global_position.distance_to(atk_pos) < 8.0:
						attacker = e
						break
				for u in w.units:
					if u.team == 1 and u.entity_id == tgt_id and u.global_position.distance_to(atk_pos + Vector2(dist, 0)) < 8.0:
						target = u
						target.def_data = target.def_data.duplicate(true)
						target.def_data.erase("weapon")
						target.def_data.erase("self_heal")
						break
				prev_hp = target.hp
	Engine.time_scale = 1.0
	return {
		"hits": hit_times.size(),
		"first_hit": hit_times[0] if not hit_times.is_empty() else -1.0,
		"ten_span": (hit_times[9] - hit_times[0]) if hit_times.size() >= 10 else -1.0,
		"expected_span": expected_cd * 4.0 + Unit.BURST_INTERVAL if atk_id == "grizzly_tank" and rank == 2 else expected_cd * 9.0,
		"per_hit": first_dmg,
		"rem_hp": target.hp,
	}

# =============================================================================
# TASK 08: Full Economy Cash-Flow Ledger & Edge Cases
# =============================================================================
func verify_task08_economy() -> void:
	var start_cash := 2000
	_start_clean({"starting_credits": start_cash, "ai_difficulty": "brutal"})
	var income := 0
	var refunds := 0
	var prod_spend := 0
	var repair_spend := 0

	# 8a. Mixed ORE + GEM full load (700 cap) + blocked south tile teleport fallback
	var ref_spot := _find_spot(0, "refinery")
	var ref := w.place_building(0, "refinery", ref_spot, true)
	var harv: Unit = w.get_team_units(0).filter(func(u): return u.can_harvest)[0]
	var ore_c := Vector2i(36, 40)
	var gem_c := Vector2i(38, 40)
	w.battle_map.set_tile(ore_c, GameData.TileType.ORE)
	w.battle_map.set_tile(gem_c, GameData.TileType.GEM)
	harv.position = w.battle_map.cell_to_world(ore_c)
	harv.order_harvest_cell(ore_c)
	for _i in 42: harv._physics_process(0.1) # 10 * 28 = 280
	var mid_cargo := harv.cargo
	harv.position = w.battle_map.cell_to_world(gem_c)
	harv.order_harvest_cell(gem_c)
	for _i in 40:
		harv._physics_process(0.1)
		if harv.order_mode == Unit.OrderMode.RETURN_ORE: break
	check(mid_cargo == 280 and harv.cargo == 700 and harv.order_mode == Unit.OrderMode.RETURN_ORE,
		"08 Mixed ORE(280)+GEM caps strictly at harvest_capacity 700 and triggers return")

	# Block the default south refinery drop tile with a wall to verify perimeter teleport fallback
	var south_cell := ref.grid_origin + Vector2i(1, ref.grid_size.y)
	w.place_building(0, "wall", south_cell, true)
	for _i in 10: harv._physics_process(0.1)
	income += 700
	check(harv.cargo == 0 and w.team_state[0].stats.get("ore_delivered", 0) == 700 and w.get_credits(0) == start_cash + income,
		"08 Allied Chrono Harvester teleports to open perimeter tile and unloads exact $700")

	# Soviet armed harvester drives back on ground & defends itself
	var s_ref := w.place_building(1, "refinery", _find_spot(1, "refinery"), true)
	var s_harv: Unit = w.get_team_units(1).filter(func(u): return u.can_harvest)[0]
	s_harv.position = s_ref.global_position + Vector2(-180, 0)
	s_harv.cargo = 300
	s_harv.order_return_refinery(s_ref)
	var before_s_pos := s_harv.position
	s_harv._physics_process(0.1)
	var s_no_tp := s_harv.position.distance_to(before_s_pos) < 20.0
	var s_foe := w.spawn_unit(0, "conscript", s_harv.position + Vector2(80, 0))
	s_harv._scan_timer = 0.0
	for _i in 10:
		s_harv._physics_process(0.1)
		w.fx._process(0.1)
	check(s_no_tp and s_foe.hp < s_foe.max_hp, "08 Soviet armed harvester travels by ground and fires at nearby enemy")

	# 8b. Oil well (+100/5s) & Supply crate (+500)
	var oil := w.find_first_building(GameData.Team.NEUTRAL, "oil")
	w.capture_building(oil, 0)
	oil._process(5.0)
	income += 100
	var collector := w.get_team_units(0)[0]
	w.events.crates = [{"pos": collector.global_position, "kind": 0}]
	w.events.tick(0.3)
	income += 500
	check(w.get_credits(0) == start_cash + income and w.team_state[0].stats.credits_earned == income,
		"08 Oil well (+100) and supply crate (+500) credited and tracked in stats")

	# 8c. Sell building refunds (100%, 50%, 10% floor) & neutral non-sellable
	var plant_cost: int = GameData.BUILDINGS.power_plant.cost
	var full_refund := roundi(plant_cost * 0.5)
	var earned_before_sell := int(w.team_state[0].stats.credits_earned)
	var b_full := w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	w.sell_building(b_full)
	refunds += full_refund
	var b_half := w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	b_half.hp = b_half.max_hp * 0.5
	w.sell_building(b_half)
	refunds += roundi(plant_cost * 0.25)
	var b_low := w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	b_low.hp = b_low.max_hp * 0.10
	w.sell_building(b_low)
	refunds += roundi(plant_cost * 0.125)
	w.sell_building(oil) # neutral tab cannot be sold
	check(oil.is_alive and int(w.team_state[0].stats.credits_earned) == earned_before_sell and w.get_credits(0) == start_cash + income + refunds,
		"08 Sell refunds scale with health down to the 25% floor, neutral un-sellable, credits_earned unchanged")

	# 8d. Building repair: full-HP click ignored, exact 4HP/credit, last-credit stop, capture clears _repair_credit
	var yard := w.find_first_building(0, "con_yard")
	w.set_cursor_mode(BattleWorld.CursorMode.REPAIR)
	w.camera.jump_to(yard.global_position)
	w.camera.force_update_scroll()
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = true
	mb.position = w.get_canvas_transform() * yard.global_position
	w.handle_world_input(mb)
	check(not yard.is_repairing, "08 Repair click ignores already full-HP building")
	w.set_cursor_mode(BattleWorld.CursorMode.NORMAL)

	yard.hp -= 40.0
	yard.is_repairing = true
	for _i in 20: yard._process(0.1)
	repair_spend += 10
	check(yard.hp == yard.max_hp and not yard.is_repairing and w.get_credits(0) == start_cash + income + refunds - repair_spend,
		"08 Repair 40 HP spends exact 10 credits and auto-stops at full HP")

	# Last credit repair
	var stash := w.get_credits(0)
	w.team_state[0].credits = 1
	yard.hp -= 40.0
	yard.is_repairing = true
	yard._process(0.2)
	var last_rep_ok := w.get_credits(0) == 0 and is_equal_approx(yard.hp, yard.max_hp - 36.0) and not yard.is_repairing
	w.team_state[0].credits = stash - 1
	repair_spend += 1
	yard.hp = yard.max_hp
	check(last_rep_ok, "08 Last-credit repair heals exact 4 HP, stops at 0 with no negative balance")

	# Capture resets prepaid repair credit
	var pp_cap := w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	pp_cap.hp -= 1.0
	pp_cap.is_repairing = true
	pp_cap._process(0.1) # pays 1 credit, leaves _repair_credit = 3.0
	repair_spend += 1
	var had_credit := is_equal_approx(pp_cap._repair_credit, 3.0)
	w.capture_building(pp_cap, 1)
	check(had_credit and is_equal_approx(pp_cap._repair_credit, 0.0), "08 Capture clears prepaid building repair credit")

	# Last credit, then the exact remaining balance
	stash = w.get_credits(0)
	w.team_state[0].credits = 1
	w.enqueue_item(0, "power_plant")
	w._process_queues(10.0)
	var one_ok := w.get_credits(0) == 0 and int(w.get_active_queue_entry(0, "building").paid) == 1 and w.get_ready_building(0) == ""
	w.team_state[0].credits = plant_cost - 1
	w._process_queues(10.0)
	var exact_finish_ok := w.get_credits(0) == 0 and w.get_ready_building(0) == "power_plant"
	w.toggle_pause_or_cancel(0, "power_plant")
	w.team_state[0].credits = stash
	check(one_ok and exact_finish_ok, "08 Production stalls after $1 and finishes with the exact remaining balance")

	# Pause -> zero progress/spend -> resume -> partial cancel exact refund
	w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	var pre_pause_cash := w.get_credits(0)
	w.enqueue_item(0, "barracks")
	w._process_queues(2.0)
	var paid_mid := pre_pause_cash - w.get_credits(0)
	var prog_mid := float(w.get_active_queue_entry(0, "building").progress)
	w.toggle_pause_or_cancel(0, "barracks") # pause
	w._process_queues(5.0)
	var frozen_ok: bool = bool(w.get_active_queue_entry(0, "building").paused) and is_equal_approx(float(w.get_active_queue_entry(0, "building").progress), prog_mid) and w.get_credits(0) == pre_pause_cash - paid_mid
	w.enqueue_item(0, "barracks") # resume
	w._process_queues(1.0)
	var resumed_ok: bool = not bool(w.get_active_queue_entry(0, "building").paused) and float(w.get_active_queue_entry(0, "building").progress) > prog_mid
	w.toggle_pause_or_cancel(0, "barracks") # pause
	w.toggle_pause_or_cancel(0, "barracks") # cancel & refund exact paid
	check(frozen_ok and resumed_ok and w.get_credits(0) == pre_pause_cash, "08 Pause freezes progress/spend, resume continues, cancel refunds exact paid")

	# Multi-queue simultaneous shortage
	w.place_building(0, "barracks", _find_spot(0, "barracks"), true)
	w.place_building(0, "war_factory", _find_spot(0, "war_factory"), true)
	stash = w.get_credits(0)
	w.team_state[0].credits = 60
	w.enqueue_item(0, "power_plant")
	w.enqueue_item(0, "gi")          # 150
	w.enqueue_item(0, "grizzly_tank")# 700
	w._process_queues(10.0)
	var b_paid := int(w.get_active_queue_entry(0, "building").paid)
	var i_paid := int(w.get_active_queue_entry(0, "infantry").paid)
	var v_paid := int(w.get_active_queue_entry(0, "vehicle").paid)
	var broke_ok := w.get_credits(0) == 0 and (b_paid + i_paid + v_paid) == 60 and w.get_ready_building(0) == ""
	w.team_state[0].credits = stash - 60
	w._process_queues(30.0)
	prod_spend += plant_cost + 150 + 700
	check(broke_ok and w.get_ready_building(0) == "power_plant" and w.get_credits(0) == start_cash + income + refunds - prod_spend - repair_spend,
		"08 Multi-queue simultaneous shortage stalls at exact $60 paid, resumes with exact total cost")

	# Cancel ready building -> full refund
	w.toggle_pause_or_cancel(0, "power_plant")
	refunds += plant_cost
	check(w.get_credits(0) == start_cash + income + refunds - prod_spend - repair_spend,
		"08 Exact end-to-end ledger holds: end == start + income + refunds - prod - repair (%d)" % w.get_credits(0))

	# 8f. AI income multipliers across Easy / Normal / Brutal (and 1.0x refunds)
	var ai_ok := true
	for diff_case in [["easy", 0.78], ["normal", 1.0], ["brutal", 1.35]]:
		var diff: String = diff_case[0]
		var mult: float = diff_case[1]
		_start_clean({"starting_credits": 1000, "ai_difficulty": diff})
		w.add_credits(1, 100)
		w.add_credits(1, 500)
		w.add_credits(1, 700)
		var exp_inc := int(round(100.0 * mult)) + int(round(500.0 * mult)) + int(round(700.0 * mult))
		var ai_pp := w.place_building(1, "power_plant", _find_spot(1, "power_plant"), true)
		w.sell_building(ai_pp)
		if w.get_credits(1) != 1000 + exp_inc + full_refund or int(w.team_state[1].stats.credits_earned) != exp_inc:
			ai_ok = false
			printerr("AI income fail %s: credits=%d exp=%d earned=%d exp_inc=%d" % [diff, w.get_credits(1), 1000 + exp_inc + full_refund, int(w.team_state[1].stats.credits_earned), exp_inc])
	check(ai_ok, "08 AI income multipliers (0.78 / 1.0 / 1.35) apply to income only, never to refunds")

# =============================================================================
# TASK 09: Prerequisites, Power, Multi-Factory, Primary, Rally, Air Slots, Interrupts
# =============================================================================
func verify_catalog_production() -> void:
	for faction in GameData.COUNTRIES:
		_start_clean({"player_faction":faction, "starting_credits":100000})
		var center := w.spawn_points[0]
		for i in 6: w.place_building(0, "power_plant", Vector2i(28 + i * 3, 55), true)
		var bay := center + Vector2i(6, 0)
		for x in range(-1, 3):
			for y in range(-3, 2): w.battle_map.set_tile(bay + Vector2i(x, y), GameData.TileType.WATER)
		var order := ["power_plant", "refinery", "dock", "barracks", "war_factory", GameData.FACTIONS[faction].radar, "tech_center"]
		for d in GameData.BUILDINGS.values() + GameData.UNITS.values():
			if w.roster_allows(0, d) and d.id not in order: order.append(d.id)
		var exits: Array[Unit] = []
		for id in order:
			var building := GameData.BUILDINGS.has(id)
			if not building and not exits.is_empty():
				for guard in exits: w._remove_entity(guard)
				exits.clear()
			var d: Dictionary = GameData.BUILDINGS[id] if building else GameData.UNITS[id]
			var unit_count := w.units.size()
			var balance := w.get_credits(0)
			var track := w.get_track_for_item(id)
			if not w.enqueue_item(0, id):
				check(false, "09 Queue %s %s" % [faction,id])
				continue
			w._process_queues(d.build_time / 2.0)
			var entry := w.get_active_queue_entry(0, track)
			var ok: bool = entry.progress == 0.5 and balance - w.get_credits(0) == floori(d.cost * 0.5)
			w._process_queues(d.build_time / 2.0)
			ok = ok and w.get_credits(0) == balance - d.cost and w.get_queue_size(0, track) == 0
			var result: EntityBase
			if building:
				var power: int = w.team_state[0].power_produced - w.team_state[0].power_consumed
				result = w.place_building(0, id, bay if id == "dock" else _find_spot(0, id))
				if id in ["barracks", "war_factory"]:
					# Keep the catalog's later buildings clear of the production exit.
					exits.append(w.spawn_unit(0, "grizzly_tank", w.ground_exit(result as Building, 20.0)))
				ok = ok and w.team_state[0].power_produced - w.team_state[0].power_consumed == power + d.power
			else:
				if w.units.size() > unit_count: result = w.units[unit_count]
				# Clear both the original and any clone before the next independent order.
				while w.units.size() > unit_count: w._remove_entity(w.units.back())
			ok = ok and result != null and result.entity_id == id and result.faction == faction and result.hp == roundi(d.hp * 1.25)
			check(ok, "09 Production ledger, completion and placement %s %s" % [faction, id])

func verify_task09_production_power() -> void:
	# 9a. Soviet nuclear_reactor provides power_plant
	_start_clean({"player_faction": "soviet", "enemy_faction": "allied"})
	var sp := w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	w.place_building(0, "refinery", _find_spot(0, "refinery"), true)
	w.place_building(0, "barracks", _find_spot(0, "barracks"), true)
	w.place_building(0, "radar", _find_spot(0, "radar"), true)
	w.place_building(0, "nuclear_reactor", _find_spot(0, "nuclear_reactor"), true)
	w.sell_building(sp)
	check(w.can_queue_item(0, "refinery") and w.can_queue_item(0, "barracks") and w.get_power_produced(0) == 1130,
		"09 Nuclear Reactor satisfies power_plant prerequisite (+1100 power)")

	# 9b. Low power speed (0.45x), defenses, radar, spy_satellite, superweapons, airfield refuel
	_start_clean({"player_faction": "allied", "enemy_faction": "soviet", "fog_enabled": true})
	var p_pp := w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true) # +110 (total 140)
	w.place_building(0, "refinery", _find_spot(0, "refinery"), true) # -35
	w.place_building(0, "barracks", _find_spot(0, "barracks"), true) # -20
	var spy := w.place_building(0, "spy_satellite", _find_spot(0, "spy_satellite"), true)
	var pill := w.place_building(0, "pillbox", _find_spot(0, "pillbox"), true) # -15 (doesn't require power)
	var ptow := w.place_building(0, "prism_tower", _find_spot(0, "prism_tower"), true) # -55 (requires power)
	var af := w.place_building(0, "airfield", _find_spot(0, "airfield"), true) # -30 (requires power)
	w.place_building(0, "war_factory", _find_spot(0, "war_factory"), true)
	w.place_building(0, "tech_center", _find_spot(0, "tech_center"), true)
	w.place_building(0, "weather_controller", _find_spot(0, "weather_controller"), true)
	check(not w.has_sufficient_power(0) and not w.is_radar_online(0) and pill.is_powered() and not ptow.is_powered() and not af.is_powered(),
		"09 Low power disables radar/prism/airfield while non-powered pillbox stays active")

	# Superweapon paused & airfield refuel halted & queue slowed to 0.45x during low power
	var sw_before := float(w.team_state[0].power_timers.weather_controller)
	w._process_superweapons(5.0)
	var wing := w.spawn_unit(0, "wing", af.position)
	wing.fuel = 10.0
	wing._physics_process(1.0)
	w.enqueue_item(0, "gi") # dur=2.8
	w._process_queues(1.0)
	var lp_prog := float(w.get_active_queue_entry(0, "infantry").progress)
	w.cancel_queue(0, "infantry")
	check(is_equal_approx(float(w.team_state[0].power_timers.weather_controller), sw_before) and is_equal_approx(wing.fuel, 10.0) and is_equal_approx(lp_prog, 0.45 / 2.8),
		"09 Low power pauses superweapon & airfield refuel and slows queue to exact 0.45x")

	# Restore power -> full speed, refuel, spy satellite global reveal, superweapon ticks
	for _p in 5: w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	w._process_superweapons(5.0)
	wing._physics_process(1.0)
	w.enqueue_item(0, "gi")
	w._process_queues(1.0)
	var fp_prog := float(w.get_active_queue_entry(0, "infantry").progress)
	# Mid-queue power loss: destroy power plants while GI is half-built -> slows to 0.45x without double charge or reset
	var mid_paid := int(w.get_active_queue_entry(0, "infantry").paid)
	var mid_cash := w.get_credits(0)
	for b in w.get_team_buildings(0).duplicate():
		if b.entity_id == "power_plant": b.take_damage(99999.0, "siege", 1)
	w._process_queues(1.0)
	var after_drop_prog := float(w.get_active_queue_entry(0, "infantry").progress)
	var mid_drop_ok := not w.has_sufficient_power(0) and is_equal_approx(after_drop_prog - fp_prog, 0.45 / 2.8) and w.get_credits(0) >= 0
	for _p in 5: w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	for _step in 10: w._process_queues(0.5)
	var mid_finish_ok := w.get_queue_size(0, "infantry") == 0 and w.get_credits(0) == mid_cash - (150 - mid_paid)
	check(w.has_sufficient_power(0) and w.is_radar_online(0) and w.fog_of_war.is_cell_visible(Vector2i(75, 10)) and is_equal_approx(wing.fuel, 16.0) and is_equal_approx(fp_prog, 1.0 / 2.8) and float(w.team_state[0].power_timers.weather_controller) < sw_before and mid_drop_ok and mid_finish_ok,
		"09 Mid-queue power loss slows cleanly (0.45x), power restore finishes with exact remaining charge")

	# 9c. Every additional facility contributes another 25% of base speed.
	_start_clean()
	for _p in 4: w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	w.place_building(0, "barracks", _find_spot(0, "barracks"), true)
	w.enqueue_item(0, "gi")
	w._process_queues(1.0)
	var p1 := float(w.get_active_queue_entry(0, "infantry").progress)
	w.cancel_queue(0, "infantry")
	w.place_building(0, "barracks", _find_spot(0, "barracks"), true)
	w.enqueue_item(0, "gi")
	w._process_queues(1.0)
	var p2 := float(w.get_active_queue_entry(0, "infantry").progress)
	w.cancel_queue(0, "infantry")
	for _k in 4: w.place_building(0, "barracks", _find_spot(0, "barracks"), true)
	w.enqueue_item(0, "gi")
	w._process_queues(1.0)
	var p6 := float(w.get_active_queue_entry(0, "infantry").progress)
	w.cancel_queue(0, "infantry")
	check(is_equal_approx(p2 / p1, 1.25) and is_equal_approx(p6 / p1, 2.25),
		"09 One, two and six barracks scale production speed 1.0x -> 1.25x -> 2.25x")

	# Multiple ConYards speed up building construction (1.0x -> 1.25x)
	w.enqueue_item(0, "power_plant")
	w._process_queues(1.0)
	var cy1 := float(w.get_active_queue_entry(0, "building").progress)
	w.cancel_queue(0, "building")
	w.place_building(0, "con_yard", _find_spot(0, "con_yard"), true)
	w.enqueue_item(0, "power_plant")
	w._process_queues(1.0)
	var cy2 := float(w.get_active_queue_entry(0, "building").progress)
	w.cancel_queue(0, "building")
	check(is_equal_approx(cy2 / cy1, 1.25), "09 Multiple ConYards scale building speed 1.0x -> 1.25x")

	# 9d. Primary promotion on destruction & rally point exit
	_start_clean()
	var bar_a := w.place_building(0, "barracks", Vector2i(10, 62), true)
	var bar_b := w.place_building(0, "barracks", Vector2i(18, 62), true)
	bar_b.rally_point = bar_b.global_position + Vector2(0, 120)
	w.handle_click(bar_b.position)
	check(not bar_b.is_primary and w.selected_entities == [bar_b], "09 First click inspects barracks")
	w.handle_click(bar_b.position)
	check(bar_b.is_primary and not bar_a.is_primary, "09 Second click sets primary barracks")
	w.enqueue_item(0, "gi")
	w._process_queues(10.0)
	var spawned_b: Unit = w.units.back()
	check(spawned_b.position.distance_to(bar_b.position) < 120.0 and spawned_b.order_mode == Unit.OrderMode.MOVE and spawned_b.target_pos.distance_to(bar_b.rally_point) <= 36.0,
		"09 Unit exits primary barracks and moves to its rally point")
	bar_b.take_damage(99999.0, "siege", 1)
	check(bar_a.is_primary, "09 Destroying primary barracks auto-promotes surviving barracks")

	# 9e. Prerequisite loss mid-queue vs ready_building & airfield slot reduction
	_start_clean()
	for _p in 3: w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	w.place_building(0, "refinery", _find_spot(0, "refinery"), true)
	w.place_building(0, "barracks", _find_spot(0, "barracks"), true)
	w.place_building(0, "war_factory", _find_spot(0, "war_factory"), true)
	var rad := w.place_building(0, "airfield", _find_spot(0, "airfield"), true)
	var cash0 := w.get_credits(0)
	w.enqueue_item(0, "tech_center")
	w.enqueue_item(0, "sky_trooper")
	w._process_queues(1.5)
	var paid_before := cash0 - w.get_credits(0)
	rad.take_damage(99999.0, "siege", 1)
	check(paid_before > 0 and w.get_credits(0) == cash0 and w.get_queue_size(0, "building") == 0 and w.get_queue_size(0, "infantry") == 0,
		"09 Losing radar mid-queue cancels dependent building & unit orders and refunds exact paid amount")
	# Rebuild radar -> no permanent blockage
	rad = w.place_building(0, "airfield", _find_spot(0, "airfield"), true)
	check(w.enqueue_item(0, "tech_center") and w.enqueue_item(0, "sky_trooper"), "09 Rebuilding lost prerequisite unblocks queues cleanly")
	w._process_queues(30.0)
	check(w.get_ready_building(0) == "tech_center", "09 Tech center completes cleanly after recovery")
	# Losing radar after building is READY keeps ready_building until ConYard is lost
	rad.take_damage(99999.0, "siege", 1)
	check(w.get_ready_building(0) == "tech_center", "09 Ready building remains placeable if prerequisite lost while ConYard survives")
	var pre_pack_cash := w.get_credits(0)
	w.find_first_building(0, "con_yard").activate() # pack last ConYard -> refunds ready building
	check(w.get_ready_building(0) == "" and w.get_credits(0) == pre_pack_cash + int(GameData.BUILDINGS.tech_center.cost),
		"09 Packing last ConYard cancels ready building and refunds exact cost")

	# Airfield slot limit with existing + queued planes across 2 airfields
	_start_clean({"map_id": "tidal_bay"})
	for _p in 3: w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	var af1 := w.place_building(0, "airfield", _find_spot(0, "airfield"), true)
	var af2 := w.place_building(0, "airfield", _find_spot(0, "airfield"), true)
	w.spawn_unit(0, "wing", af1.position)
	w.spawn_unit(0, "wing", af1.position)
	for _i in 6: check(w.enqueue_item(0, "wing"), "09 Enqueue wing slot %d/8" % (_i + 3))
	check(w.enqueue_item(0, "wing"), "09 Ninth wing can queue behind eight occupied or pending pads")
	var pre_af_cash := w.get_credits(0)
	w._process_queues(2.0)
	var paid_w0 := int(w.get_active_queue_entry(0, "air").paid)
	af2.take_damage(99999.0, "siege", 1)
	check(w.get_queue_size(0, "air") == 7 and w.get_credits(0) == pre_af_cash - paid_w0,
		"09 Losing a spare airfield retains all orders and partial payment")
	for _step in 30: w._process_queues(1.0)
	check(w.count_unit_type(0, "wing") == 4 and w.get_queue_size(0, "air") == 5 and w.get_active_queue_entry(0, "air").paid == 0,
		"09 A full airfield suspends the next order without charging it")
	w._remove_entity(w.units.back())
	w._process_queues(60)
	check(w.count_unit_type(0, "wing") == 4 and w.get_queue_size(0, "air") == 4 and w.units.back().airfield == af1,
		"09 A freed pad resumes exactly one waiting fighter")

	# Dock rally point: water accepted by cutter, land ignored by cutter but accepted by ferry
	var dock := w.place_building(0, "dock", Vector2i(12, 52), true)
	dock.rally_point = w.battle_map.cell_to_world(Vector2i(12, 60)) # land cell
	w.enqueue_item(0, "cutter")
	w.enqueue_item(0, "ferry")
	for _step in 30: w._process_queues(1.0)
	var ferry_u: Unit = w.units[-1]
	var cutter_u: Unit = w.units[-2]
	check(cutter_u.entity_id == "cutter" and cutter_u.order_mode == Unit.OrderMode.IDLE and ferry_u.entity_id == "ferry" and ferry_u.order_mode == Unit.OrderMode.MOVE,
		"09 Land dock rally ignored by water-only ship but followed by amphibious ferry")

# =============================================================================
# TASK 10: Exhaustive Unit Abilities & Building Synergies
# (Success, Invalid Target, Cancel, Save/Load, HUD Prompt/State/Cooldown)
# =============================================================================
func verify_task10_abilities() -> void:
	# 10a. GI deploy/undeploy + HUD + save/load
	_start_clean()
	var gi := w.spawn_unit(0, "gi", Vector2(1200, 1200))
	w._clear_selection(); w._add_to_selection(gi); hud._refresh_hud()
	var hud_undep := hud._selection_detail.text.contains("机动行军")
	gi.trigger_deploy(); hud._refresh_hud()
	var hud_dep := hud._selection_detail.text.contains("沙袋部署中")
	w.save_match(); w.load_match()
	gi = w.get_team_units(0).filter(func(u): return u.entity_id == "gi" and u.deployed)[0]
	gi.order_move(gi.position + Vector2(80, 0)) # cancel deploy via move
	check(hud_undep and hud_dep and not gi.deployed, "10 GI deploy/HUD/save-load/undeploy-on-move verified")

	# 10b. MCV deploy / ConYard pack (invalid terrain, blocked by unit, HP ratio, save/load)
	var mcv_c := Vector2i(30, 50)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			w.battle_map.set_tile(mcv_c + Vector2i(dx, dy), GameData.TileType.GRASS)
	var mcv := w.spawn_unit(0, "mcv", w.battle_map.cell_to_world(mcv_c))
	mcv.hp = mcv.max_hp * 0.5
	var blocker := w.spawn_unit(0, "gi", w.battle_map.cell_to_world(mcv_c + Vector2i(1, 0)))
	check(not mcv.trigger_deploy() and mcv.is_alive, "10 MCV deploy rejected when another unit blocks 3x3 footprint")
	w._remove_entity(blocker)
	w.battle_map.set_tile(mcv_c + Vector2i(1, 1), GameData.TileType.WATER)
	check(not mcv.trigger_deploy() and mcv.is_alive, "10 MCV deploy rejected on water/unbuildable tile")
	w.battle_map.set_tile(mcv_c + Vector2i(1, 1), GameData.TileType.GRASS)
	check(mcv.trigger_deploy(), "10 MCV deploys cleanly on clear 3x3 grass")
	var new_cy := w.buildings.back() as Building
	var ratio_ok := is_equal_approx(new_cy.get_hp_ratio(), 0.5)
	new_cy.activate() # pack back to MCV
	var packed_mcv := w.units.back() as Unit
	w.save_match(); w.load_match()
	packed_mcv = w.get_team_units(0).filter(func(u): return u.entity_id == "mcv")[0]
	check(ratio_ok and is_equal_approx(packed_mcv.get_hp_ratio(), 0.5), "10 MCV<->ConYard preserves HP ratio and survives save/load")

	# 10c. Engineer capture, repair building, repair bridge (invalid, mid-heal abort, cancel, save/load)
	_start_clean({"map_id": "twin_bridges"})
	var eng := w.spawn_unit(0, "engineer", Vector2(1000, 1800))
	var full_ally := w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	var neut_house := w.find_first_building(GameData.Team.NEUTRAL, "outpost")
	var intact_br := w.battle_map.bridges[0]
	eng.order_attack(full_ally)
	check(eng.order_mode == Unit.OrderMode.IDLE, "10 Engineer refuses full-HP friendly building")
	eng.order_attack(neut_house)
	check(eng.order_mode == Unit.OrderMode.IDLE, "10 Engineer refuses civilian outpost")
	eng.order_repair_bridge(int(intact_br.id))
	check(eng.order_mode == Unit.OrderMode.IDLE, "10 Engineer refuses already-intact bridge")

	# Mid-way target healed to full HP before arrival -> engineer aborts without suiciding
	full_ally.hp -= 200.0
	eng.position = full_ally.global_position + Vector2(140, 0)
	eng.order_attack(full_ally)
	check(eng.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR, "10 Engineer accepts damaged friendly building")
	full_ally.hp = full_ally.max_hp
	eng._physics_process(0.05)
	check(eng.is_alive and eng.order_mode == Unit.OrderMode.IDLE, "10 Engineer aborts without suiciding if building is already healed")

	# Damaged repair success + mid-way cancel + save/load
	full_ally.hp -= 200.0
	eng.order_attack(full_ally)
	eng.order_stop() # cancel mid-way
	check(eng.order_mode == Unit.OrderMode.IDLE and eng.target_entity == null, "10 Engineer mid-way cancel clears order cleanly")
	eng.order_attack(full_ally)
	w.save_match(); w.load_match()
	eng = w.get_team_units(0).filter(func(u): return u.entity_id == "engineer")[0]
	full_ally = w.find_first_building(0, "power_plant")
	eng.position = full_ally.global_position + Vector2(20, 0)
	eng._physics_process(0.05)
	check(full_ally.hp == full_ally.max_hp and not eng.is_alive, "10 Engineer repair order survives save/load and heals building to full")

	# 10d. IFV passenger role switch (engineer, gi, chrono_legion, invalid boarding, blocked unload, HUD, save/load)
	_start_clean()
	var ifv := w.spawn_unit(0, "ifv", Vector2(1200, 1200))
	w._clear_selection(); w._add_to_selection(ifv); hud._refresh_hud()
	var empty_deploy_disabled := hud._cmd_deploy_btn.disabled and not ifv.trigger_deploy()
	var air_u := w.spawn_unit(0, "sky_trooper", ifv.position + Vector2(16, 0))
	var tank_u := w.spawn_unit(0, "grizzly_tank", ifv.position + Vector2(16, 0))
	var foe_inf := w.spawn_unit(1, "conscript", ifv.position + Vector2(16, 0))
	var invalid_board_ok := not EntityBase.Logistics.board(air_u, ifv) and not EntityBase.Logistics.board(tank_u, ifv) and not EntityBase.Logistics.board(foe_inf, ifv)

	var rider_gi := w.spawn_unit(0, "gi", ifv.position + Vector2(80, 0))
	rider_gi.issue(Unit.OrderMode.BOARD, ifv)
	rider_gi.order_stop() # cancel mid-board
	rider_gi._physics_process(0.1)
	var cancel_board_ok := ifv.passengers.is_empty() and rider_gi.is_alive

	rider_gi.position = ifv.position + Vector2(16, 0)
	rider_gi.hp -= 30.0
	rider_gi.gain_xp(400.0)
	var saved_gi_hp := rider_gi.hp
	EntityBase.Logistics.board(rider_gi, ifv)
	var second_gi := w.spawn_unit(0, "gi", ifv.position + Vector2(16, 0))
	var full_reject_ok := not EntityBase.Logistics.board(second_gi, ifv)
	hud._refresh_hud()
	var hud_gi_mode := hud._selection_detail.text.contains("美国大兵 · 机枪") and not hud._cmd_deploy_btn.disabled
	var gi_weapon_ok := int(ifv.get_active_weapon().damage) == int(GameData.UNITS.gi.deployed_weapon.damage)
	w.save_match(); w.load_match()
	ifv = w.get_team_units(0).filter(func(u): return u.entity_id == "ifv")[0]
	var load_ifv_ok := ifv.passengers.size() == 1 and int(ifv.get_active_weapon().damage) == int(GameData.UNITS.gi.deployed_weapon.damage)
	ifv.trigger_deploy()
	var unloaded_gi: Unit = w.units.back()
	check(empty_deploy_disabled and invalid_board_ok and cancel_board_ok and full_reject_ok and hud_gi_mode and gi_weapon_ok and load_ifv_ok and unloaded_gi.vet_rank == 1 and is_equal_approx(unloaded_gi.hp, saved_gi_hp) and int(ifv.get_active_weapon().damage) == 48,
		"10 IFV role switch, invalid boarding, cancel, HUD, save/load & exact unload state verified")

	# 10e. Mirage Tank cloak (success, reveal <105px, break on move/fire, HUD, save/load)
	_start_clean({"fog_enabled": false})
	var mirage := w.spawn_unit(0, "mirage_tank", Vector2(1300, 1300))
	for _i in 14: mirage._physics_process(0.1) # 1.4s >= 1.25s
	w._clear_selection(); w._add_to_selection(mirage); hud._refresh_hud()
	var cloak_ok := mirage.cloaked and hud._selection_detail.text.contains("已伪装") and not w.spotted(mirage, 1)
	var detector := w.spawn_unit(1, "conscript", mirage.position + Vector2(85, 0))
	var reveal_ok := w.spotted(mirage, 1)
	w._remove_entity(detector)
	w.save_match(); w.load_match()
	mirage = w.get_team_units(0).filter(func(u): return u.entity_id == "mirage_tank")[0]
	var cloak_saved_ok := mirage.cloaked
	mirage.order_move(mirage.position + Vector2(120, 0))
	mirage._physics_process(0.1)
	var move_uncloak := not mirage.cloaked
	mirage.order_stop()
	for _i in 14: mirage._physics_process(0.1)
	var recloak_ok := mirage.cloaked
	var m_foe := w.spawn_unit(1, "rhino_tank", mirage.position + Vector2(140, 0))
	mirage.order_attack(m_foe)
	for _i in 5: mirage._physics_process(0.1)
	var fire_uncloak := not mirage.cloaked
	check(cloak_ok and reveal_ok and cloak_saved_ok and move_uncloak and recloak_ok and fire_uncloak,
		"10 Mirage Tank cloak, close reveal (<105px), HUD, save/load, move-break & fire-break verified")

	# 10f. Terror Drone infest, invalid targets, cancel, iron curtain crush, burst-out rank/XP/faction
	_start_clean()
	var td := w.spawn_unit(1, "terror_drone", Vector2(1200, 1200))
	var p_gi := w.spawn_unit(0, "gi", td.position + Vector2(15, 0))
	var p_air := w.spawn_unit(0, "sky_trooper", td.position + Vector2(15, 0))
	var p_ic_tank := w.spawn_unit(0, "grizzly_tank", td.position + Vector2(15, 0))
	p_ic_tank.iron_curtain_timer = 10.0
	var td_invalid_ok := not p_gi.infest_with(td) and not p_air.infest_with(td) and not p_ic_tank.infest_with(td) and td.is_alive
	# Mid-way cancel
	var host := w.spawn_unit(0, "grizzly_tank", td.position + Vector2(160, 0))
	td.order_attack(host)
	td.order_stop()
	td._physics_process(0.1)
	var td_cancel_ok := td.is_alive and host.parasite_team == -1
	# Infest with rank 1 drone -> save/load -> kill host -> burst out preserves rank 1 max_hp + awards XP
	td.gain_xp(350.0) # vet_rank = 1, max_hp = 175
	td.position = host.position + Vector2(12, 0)
	td.order_attack(host)
	td._physics_process(0.05)
	w._clear_selection(); w._add_to_selection(host); hud._refresh_hud()
	var td_hud_ok := host.parasite_team == 1 and hud._selection_detail.text.contains("恐怖机器人寄生")
	# Second drone cannot re-infest already infested host
	var td2 := w.spawn_unit(1, "terror_drone", host.position + Vector2(12, 0))
	var no_double_infest := not host.infest_with(td2) and td2.is_alive
	w._remove_entity(td2)
	w.save_match(); w.load_match()
	host = w.get_team_units(0).filter(func(u): return u.entity_id == "grizzly_tank" and u.parasite_team == 1)[0]
	host.take_damage(9999.0, "cannon", 1)
	var emerged: Unit = w.get_team_units(1).filter(func(u): return u.entity_id == "terror_drone")[-1]
	var burst_ok := emerged.vet_rank == 1 and is_equal_approx(emerged.max_hp, round(emerged.base_max_hp * 1.25)) and emerged.xp >= 470.0 and emerged.faction == "soviet"
	# Iron curtain crushes parasite
	var host2 := w.spawn_unit(0, "grizzly_tank", Vector2(1400, 1200))
	var td3 := w.spawn_unit(1, "terror_drone", host2.position + Vector2(12, 0))
	host2.infest_with(td3)
	host2.iron_curtain_timer = 14.0
	host2._physics_process(0.05)
	check(td_invalid_ok and td_cancel_ok and td_hud_ok and no_double_infest and burst_ok and host2.parasite_team == -1,
		"10 Terror Drone infest, invalid targets, cancel, HUD, save/load, rank/XP burst-out & Iron Curtain purge verified")

	# 10g. Chrono Legionnaire blink (>175px, 2.8s CD, water reject, cancel, HUD, save/load) & slow
	_start_clean({"map_id": "tidal_bay"})
	var cl := w.spawn_unit(0, "chrono_legion", w.battle_map.cell_to_world(Vector2i(14, 62)))
	var cl_start := cl.position
	cl.order_move(cl_start + Vector2(100, 0)) # <= 175px -> walk, no blink
	cl._physics_process(0.05)
	var no_short_blink := cl._blink_cd <= 0.0
	cl.order_move(w.battle_map.cell_to_world(Vector2i(20, 42))) # deep water (>4 tiles from land)
	var cl_pre_water := cl.position
	cl._physics_process(0.05)
	var water_tile_safe := w.battle_map.is_walkable_tile(w.battle_map.world_to_cell(cl.position))
	cl.position = cl_start
	cl._blink_cd = 0.0
	cl.order_move(cl_start + Vector2(260, 0)) # > 175px on land -> blink!
	cl._physics_process(0.05)
	var blinked := cl.position.distance_to(cl_start) > 150.0 and cl._blink_cd > 2.5
	w._clear_selection(); w._add_to_selection(cl); hud._refresh_hud()
	var cl_hud_ok := hud._selection_detail.text.contains("冷却")
	cl.order_stop() # cancel mid-move
	var saved_cd := cl._blink_cd
	var slow_tgt := w.spawn_unit(1, "terror_drone", cl.position + Vector2(100, 0))
	w.fire_weapon(cl, slow_tgt, cl.get_active_weapon(), cl.position)
	w.save_match(); w.load_match()
	cl = w.get_team_units(0).filter(func(u): return u.entity_id == "chrono_legion")[0]
	slow_tgt = w.get_team_units(1).filter(func(u): return u.entity_id == "terror_drone")[0]
	check(no_short_blink and water_tile_safe and blinked and cl_hud_ok and is_equal_approx(cl._blink_cd, saved_cd) and slow_tgt.chrono_slow_timer > 2.0,
		"10 Chrono Legionnaire blink (>175px), water guard, HUD cooldown, slow & save/load verified")

	# 10h. Tanya C4 approach from afar, Iron Curtain block, cancel, save/load
	_start_clean()
	var e_bar := w.place_building(1, "barracks", Vector2i(48, 40), true)
	var tan := w.spawn_unit(0, "tanya", e_bar.global_position + Vector2(-150, 0))
	tan.order_attack(e_bar)
	var mid_pos_before := tan.position
	for _i in 6: tan._physics_process(0.1) # must run CLOSER, not stop at 150px to shoot pistols!
	var runs_for_c4 := tan.position.distance_to(e_bar.global_position) < mid_pos_before.distance_to(e_bar.global_position) - 30.0 and e_bar.hp == e_bar.max_hp
	w.save_match(); w.load_match()
	tan = w.get_team_units(0).filter(func(u): return u.entity_id == "tanya")[0]
	e_bar = w.find_first_building(1, "barracks")
	for _i in 30:
		if not is_instance_valid(e_bar) or not e_bar.is_alive: break
		tan._physics_process(0.1)
	var c4_destroyed := not is_instance_valid(e_bar) or not e_bar.is_alive
	# Iron curtain blocks C4 & mid-way cancel stops Tanya cleanly
	var ic_bar := w.place_building(1, "barracks", Vector2i(44, 40), true)
	tan.position = ic_bar.global_position + Vector2(-130, 0)
	tan.order_attack(ic_bar)
	tan.order_stop()
	tan._physics_process(0.1)
	var tan_cancel_ok := tan.order_mode == Unit.OrderMode.IDLE and ic_bar.hp == ic_bar.max_hp
	ic_bar.iron_curtain_timer = 10.0
	tan.position = ic_bar.global_position + Vector2(-40, 0)
	tan._fire_cd = 0.0
	tan.order_attack(ic_bar)
	tan._physics_process(0.05)
	w._clear_selection(); w._add_to_selection(tan); hud._refresh_hud()
	var tan_hud_ok := hud._selection_detail.text.contains("C4 爆破")
	check(runs_for_c4 and c4_destroyed and tan_cancel_ok and tan_hud_ok and ic_bar.is_alive and ic_bar.hp == ic_bar.max_hp,
		"10 Tanya runs up from afar for C4, cancels cleanly, shows HUD cooldown, survives save/load, and Iron Curtain blocks C4")

	# 10i. Tank crush rules (crushable vs non-crushable)
	var crusher := w.spawn_unit(0, "apocalypse_tank", Vector2(1500, 1500))
	var crush_gi := w.spawn_unit(1, "gi", Vector2(1500, 1500))
	crush_gi.trigger_deploy() # deployed GI is still crushable
	var no_crush_tesla := w.spawn_unit(1, "tesla_trooper", Vector2(1500, 1500))
	var no_crush_tanya := w.spawn_unit(1, "tanya", Vector2(1500, 1500))
	var no_crush_ic := w.spawn_unit(1, "conscript", Vector2(1500, 1500))
	no_crush_ic.iron_curtain_timer = 10.0
	crusher._check_crush_infantry()
	check(not crush_gi.is_alive and no_crush_tesla.is_alive and no_crush_tanya.is_alive and no_crush_ic.is_alive,
		"10 Tank crushes crushable infantry (incl. deployed GI) and spares tesla/tanya/shielded")

	# 10j. Building synergies: Prism Tower +40%/helper cap 3, Chronosphere invalid water guard, Iron Curtain non-infantry rule
	_start_clean({"map_id": "tidal_bay"})
	for _p in 6: w.place_building(0, "power_plant", _find_spot(0, "power_plant"), true)
	var pt_main := w.place_building(0, "prism_tower", Vector2i(20, 62), true)
	var pt_tgt := w.spawn_unit(1, "rhino_tank", pt_main.global_position + Vector2(160, 0))
	pt_tgt.max_hp = 10000.0; pt_tgt.hp = 10000.0
	pt_main._process_defense_weapon(0.05) # solo: 145 * 1.05 (prism vs heavy) = 152.25
	var dmg_solo := 10000.0 - pt_tgt.hp
	w.place_building(0, "prism_tower", Vector2i(18, 62), true) # helper 1
	w.place_building(0, "prism_tower", Vector2i(22, 62), true) # helper 2
	w.place_building(0, "prism_tower", Vector2i(20, 60), true) # helper 3
	var spare_tower := w.place_building(0, "prism_tower", Vector2i(20, 65), true)
	pt_main._fire_cd = 0.0
	pt_tgt.hp = 10000.0
	pt_main._process_defense_weapon(0.05) # max 3 helpers = 1 + 1.2 = 2.2x -> 145 * 2.2 * 1.05 = 334.95
	var dmg_linked := 10000.0 - pt_tgt.hp
	check(w.get_nearby_prism_towers(pt_main, 230.0) == [spare_tower], "Only the three nearest relays spend their cooldown")
	check(w.get_nearby_prism_towers(spare_tower, 230.0).is_empty(), "A second shot cannot reuse the same relays")
	# Far (>230px) helper excluded from Prism synergy
	var pt_far := w.place_building(0, "prism_tower", Vector2i(32, 62), true) # 12 tiles = 384px > 230
	check(is_equal_approx(dmg_solo, 145.0 * 1.05 * 0.81) and is_equal_approx(dmg_linked, dmg_solo * 2.2) and not (pt_far in w.get_nearby_prism_towers(pt_main, 230.0)),
		"10 Prism Tower synergy scales +40%%/tower up to 3 helpers and excludes far towers (%.2f -> %.2f)" % [dmg_solo, dmg_linked])

	# Chronosphere invalid target (deep water for tank) preserves charge
	w.place_building(0, "chronosphere", _find_spot(0, "chronosphere"), true)
	w.team_state[0].power_timers.chronosphere = 0.0
	var warp_tank := w.spawn_unit(0, "grizzly_tank", w.battle_map.cell_to_world(Vector2i(14, 62)))
	var warp_orig := warp_tank.position
	w._clear_selection(); w._add_to_selection(warp_tank)
	var deep_water := w.battle_map.cell_to_world(Vector2i(30, 42))
	var water_rejected: bool = not w.fire_power(0, "chronosphere", deep_water) and w.power_ready(0, "chronosphere") and warp_tank.position == warp_orig
	var land_dest := w.battle_map.cell_to_world(Vector2i(18, 22))
	var land_ok: bool = w.fire_power(0, "chronosphere", land_dest) and not w.power_ready(0, "chronosphere") and warp_tank.position.distance_to(land_dest) < 48.0
	check(water_rejected and land_ok, "10 Chronosphere rejects unlandable deep water and warps cleanly to valid land")

	# Iron Curtain shields vehicles/buildings only, not infantry
	w.place_building(1, "power_plant", _find_spot(1, "power_plant"), true)
	w.place_building(1, "iron_curtain", _find_spot(1, "iron_curtain"), true)
	w.team_state[1].power_timers.iron_curtain = 0.0
	var ic_pos := w.battle_map.cell_to_world(Vector2i(66, 22))
	var ic_inf := w.spawn_unit(1, "conscript", ic_pos)
	var ic_veh := w.spawn_unit(1, "rhino_tank", ic_pos + Vector2(24, 0))
	w.fire_power(1, "iron_curtain", ic_pos)
	check(ic_veh.iron_curtain_timer == 14.0 and ic_inf.iron_curtain_timer == 0.0,
		"10 Iron Curtain grants 14s shield to vehicles and excludes infantry")

	# 10k. Blocked IFV unload preserves passenger, Wing return/refuel/HUD/save-load, Spy Satellite fog restore & Nuclear Reactor meltdown
	var trapped_ifv := w.spawn_unit(0, "ifv", w.battle_map.cell_to_world(Vector2i(30, 42))) # middle of ocean!
	EntityBase.Logistics.board(w.spawn_unit(0, "gi", trapped_ifv.position), trapped_ifv)
	trapped_ifv.trigger_deploy() # no walkable land within radius 3 -> passenger must be preserved!
	check(trapped_ifv.passengers.size() == 1, "10 Blocked transport unload preserves passenger without data loss")

	var af_u := w.place_building(0, "airfield", _find_spot(0, "airfield"), true)
	var w_u := w.spawn_unit(0, "wing", af_u.position)
	w._clear_selection(); w._add_to_selection(w_u); hud._refresh_hud()
	var wing_hud_landed := hud._selection_detail.text.contains("待命") and w_u.ready_for_orders()
	w_u.order_move(af_u.position + Vector2(280, 0))
	for _i in 10: w_u._physics_process(0.1)
	hud._refresh_hud()
	var wing_hud_fly := hud._selection_detail.text.contains("飞行中") and w_u.is_air and w_u.fuel < 30.0
	w_u.trigger_deploy()
	hud._refresh_hud()
	var wing_hud_ret := hud._selection_detail.text.contains("返航") and w_u.returning
	w.save_match(); w.load_match()
	w_u = w.get_team_units(0).filter(func(u): return u.entity_id == "wing")[0]
	var wing_reload_ret := w_u.returning and w_u.is_air
	for _i in 40: w_u._physics_process(0.1)
	check(wing_hud_landed and wing_hud_fly and wing_hud_ret and wing_reload_ret and w_u.landed and w_u.fuel == 30.0,
		"10 Wing takeoff, HUD state, manual return, save/load & refuel cycle verified")

	# Spy Satellite loses global vision when destroyed; Nuclear Reactor explodes on death
	w.fog_of_war.set_fog_enabled(true)
	var spy_b := w.place_building(0, "spy_satellite", _find_spot(0, "spy_satellite"), true)
	var spy_on := w.fog_of_war.is_cell_visible(Vector2i(75, 10))
	spy_b.take_damage(99999.0, "siege", 1)
	w._update_fog()
	var spy_off := not w.fog_of_war.is_cell_visible(Vector2i(75, 10))
	var nr := w.place_building(1, "nuclear_reactor", _find_spot(1, "nuclear_reactor"), true)
	var nr_victim := w.spawn_unit(1, "rhino_tank", nr.global_position + Vector2(70, 0))
	nr.take_damage(99999.0, "siege", 0)
	check(spy_on and spy_off and nr_victim.hp < nr_victim.max_hp,
		"10 Spy Satellite fog restore on loss & Nuclear Reactor death meltdown verified")

# =============================================================================
# TASK 11: Nine Countries Across Player, AI, Default Skirmish, and Save/Load
# =============================================================================
func verify_task11_countries() -> void:
	var countries: Array = GameData.ALL_COUNTRIES
	check(countries.size() == 10, "11 Exactly 10 countries defined")

	# 11a. Player & AI rules for all countries + cross-country capture
	var c_errors := []
	for country_v in countries:
		var country: String = str(country_v)
		var fac := GameData.country_faction(country)
		var seats := [
			{"country": country, "faction": fac, "side": 0, "spawn": 0},
			{"country": country, "faction": fac, "side": 1, "spawn": 1},
		]
		_start_clean({"map_id": "tidal_bay", "seats": seats})
		hud._refresh_hud()
		if hud._country_label.text != country:
			c_errors.append(country + ":hud_name")
		# Unlock full tech tree for both player (0) and AI (1)
		for t in [0, 1]:
			var base_c := w.spawn_points[t]
			var off := Vector2i(4, 0) if t == 0 else Vector2i(-4, 0)
			for idx in 6:
				var bid: String = ["power_plant", "refinery", "barracks", "war_factory", GameData.FACTIONS[fac].radar, "tech_center"][idx]
				w.place_building(t, bid, base_c + Vector2i(off.x + (idx % 3) * (3 if t == 0 else -3), (idx / 3) * 3 - 2), true)
		# Capture a Soviet war factory for non-Soviet countries -> tesla_tank MUST still be blocked!
		if country != "俄罗斯":
			var sov_wf := w.place_building(0, "war_factory", Vector2i(22, 62), true, "soviet")
			w.handle_click(sov_wf.position)
			w.handle_click(sov_wf.position)
		var exclusive := {"俄罗斯":"tesla_tank", "英国":"sniper", "法国":"grand_cannon", "德国":"tank_destroyer", "伊拉克":"desolator", "古巴":"terrorist", "利比亚":"demo_truck", "中国":"pla"}
		for t in [0, 1]:
			for nation in exclusive:
				if w.can_queue_item(t, exclusive[nation]) != (nation == country):
					c_errors.append(country + ":" + exclusive[nation])
			if country in exclusive and not w.enqueue_item(t, exclusive[country]):
				c_errors.append(country + ":enqueue")
		var expect_tesla: bool = (country == "俄罗斯")
		if w.can_queue_item(0, "tesla_tank") != expect_tesla or w.can_queue_item(1, "tesla_tank") != expect_tesla:
			c_errors.append(country + ":tesla_gate")
		# Check AI never picks tesla_tank unless 俄罗斯
		var ai: SkirmishAI = w.commanders[1]
		for _k in 30:
			var pick := ai._pick_vehicle()
			if pick == "tesla_tank" and not expect_tesla:
				c_errors.append(country + ":ai_picked_tesla")
		# The Korean missile upgrade must not mutate other countries' aircraft.
		if fac == "allied":
			var p_wing := w.spawn_unit(0, "wing", Vector2(800, 1900))
			var a_wing := w.spawn_unit(1, "wing", Vector2(2000, 700))
			var exp_wname := "黑鹰战机" if country == "韩国" else "入侵者战机"
			if p_wing.display_name != exp_wname or a_wing.display_name != exp_wname:
				c_errors.append(country + ":wing_name")
			var expected_damage := 240 if country == "韩国" else 55
			if p_wing.max_hp != 413.0 or a_wing.max_hp != 413.0 or p_wing.move_speed != 195.0 or p_wing.def_data.weapon.damage != expected_damage or a_wing.def_data.weapon.damage != expected_damage or GameData.UNITS.wing.weapon.damage != 55:
				c_errors.append(country + ":wing_stats")
		print("COUNTRY|%s|%s|%s" % [country, fac, GameData.country_description(country)])
	check(c_errors.is_empty(), "11 All countries verified for Player, AI, HUD and captured-factory gating %s" % [c_errors])

	# 11b. Default faction-only skirmish configs assign 美国 / 俄罗斯 properly
	var def_ok := true
	_start_clean({"player_faction": "allied", "enemy_faction": "soviet"})
	if w.team_state[0].country != "美国" or w.team_state[1].country != "俄罗斯":
		def_ok = false
	_start_clean({"player_faction": "soviet", "enemy_faction": "allied"})
	w.place_building(0, "war_factory", _find_spot(0, "war_factory"), true)
	w.place_building(0, "tech_center", _find_spot(0, "tech_center"), true)
	if w.team_state[0].country != "俄罗斯" or w.team_state[1].country != "美国" or not w.can_queue_item(0, "tesla_tank"):
		def_ok = false
	check(def_ok, "11 Default faction skirmish configs assign 美国/俄罗斯 and unlock Soviet tesla_tank cleanly")

	# 11c. Save/Load & Restart persistence across 8 distinct non-default countries + legacy fallback
	var multi_seats := [
		{"country": "德国", "faction": "allied", "side": 0, "spawn": 0},
		{"country": "伊拉克", "faction": "soviet", "side": 1, "spawn": 1},
		{"country": "韩国", "faction": "allied", "side": 0, "spawn": 2},
		{"country": "古巴", "faction": "soviet", "side": 1, "spawn": 3},
		{"country": "英国", "faction": "allied", "side": 0, "spawn": 4},
		{"country": "利比亚", "faction": "soviet", "side": 1, "spawn": 5},
		{"country": "法国", "faction": "allied", "side": 0, "spawn": 6},
		{"country": "俄罗斯", "faction": "soviet", "side": 1, "spawn": 7},
	]
	_start_clean({"seats": multi_seats})
	w.spawn_unit(2, "wing", w.battle_map.cell_to_world(w.spawn_points[2])) # Korean AI Black Eagle
	w.save_match()
	w.load_match()
	var persist_ok := true
	for i in multi_seats.size():
		if w.team_state[i].country != multi_seats[i].country:
			persist_ok = false
	var loaded_kor_wing: Unit = w.get_team_units(2).filter(func(u): return u.entity_id == "wing")[0]
	if loaded_kor_wing.display_name != "黑鹰战机" or loaded_kor_wing.def_data.weapon.damage != 240:
		persist_ok = false
	main._restart_match()
	for i in multi_seats.size():
		if w.team_state[i].country != multi_seats[i].country:
			persist_ok = false
	check(persist_ok, "11 All 8 distinct countries and Korean Black Eagle name survive save/load and restart")

	# Legacy save without country field defaults to 美国 / 俄罗斯
	w.save_match()
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	for k in raw.team_state:
		raw.team_state[k].erase("country")
	var f := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(raw))
	f.close()
	w.load_match()
	var fallback_ok := true
	for i in multi_seats.size():
		var exp_c := "美国" if multi_seats[i].faction == "allied" else "俄罗斯"
		if w.team_state[i].country != exp_c:
			fallback_ok = false
	check(fallback_ok, "11 Legacy save missing country defaults cleanly to 美国 / 俄罗斯 by faction")
