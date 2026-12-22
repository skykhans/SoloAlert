extends "res://tests/lib/feature_test_base.gd"

func run_suite() -> void:
	verify_swimmer()
	verify_patrol_plane()
	verify_naval_weapons()
	verify_carrier_reach()
	verify_fleet_speed()
	verify_fleet_screen()
	verify_shipyard()
	verify_carrier_clearance()
	verify_boarding_slots()
	verify_full_transport()
	verify_partial_unload()
	verify_passengers()
	verify_mcv_transport()
	await verify_field()

func verify_mcv_transport() -> void:
	for id in ["ferry", "transport_heli", "hainan"]:
		main._start_match({"map_id":"split_coast", "seed":2026, "troops":0, "mobile_start":true, "player_faction":"china" if id == "hainan" else "allied", "fog_enabled":false})
		var map := w.battle_map
		var pickup := Vector2i(35, 60)
		var landing := Vector2i(30, 18)
		for center in [pickup, landing]:
			for y in range(-4, 5):
				for x in range(-4, 5): map.set_tile(center + Vector2i(x, y), GameData.TileType.DIRT)
			if id == "hainan": map.set_tile(center, GameData.TileType.WATER)
		var truck := w.get_team_units(0)[0]
		truck.position = map.cell_to_world(pickup + Vector2i.RIGHT)
		truck.hp -= 75
		var hp := truck.hp
		var carrier := w.spawn_unit(0, id, map.cell_to_world(pickup))
		w._clear_selection()
		w._add_to_selection(truck)
		w.handle_click(carrier.selection_position())
		truck._physics_process(0.1)
		check(carrier.passengers.size() == 1 and w.count_unit_type(0, "mcv") == 0 and w.remaining_bases(0) == 1, id + " carries the last MCV without losing the match")
		var apc_id := "type08" if id == "hainan" else "ifv"
		if id != "transport_heli":
			var apc := w.spawn_unit(0, apc_id, carrier.position)
			var engineer := w.spawn_unit(0, "engineer", carrier.position)
			check(EntityBase.Logistics.board(engineer, apc) and EntityBase.Logistics.board(apc, carrier), id + " carries a loaded troop vehicle")
			for cargo in (["pla", "type99"] if id == "hainan" else ["gi", "grizzly_tank"]):
				check(EntityBase.Logistics.board(w.spawn_unit(0, cargo, carrier.position), carrier), id + " adds " + cargo)
			check(carrier.passengers.size() == 4 and EntityBase.Logistics.passenger_count(carrier) == 5, id + " uses four slots and accounts for five riders")
		carrier.position = map.cell_to_world(Vector2i(35, 42))
		check(not carrier.trigger_deploy() and w.save_match() and w.load_match() and w.remaining_bases(0) == 1, id + " keeps the MCV aboard across a mid-sea save")
		carrier = w.get_team_units(0)[0]
		carrier.position = w.battle_map.cell_to_world(landing)
		check(carrier.trigger_deploy() and w.remaining_bases(0) == 1, id + " unloads the sole MCV on land")
		truck = w.get_team_units(0).filter(func(u): return u.entity_id == "mcv")[0]
		if id != "transport_heli":
			var landed: Unit = w.get_team_units(0).filter(func(u): return u.entity_id == apc_id)[0]
			check(carrier.passengers.is_empty() and landed.passengers.size() == 1 and landed.passengers[0].id == "engineer", id + " restores the crew across a sea crossing and reload")
			if apc_id == "ifv": check(landed.is_repair_vehicle(), "Disembarking restores the engineer's repair mount")
			check(landed.trigger_deploy() and w.count_unit_type(0, "engineer") == 1, id + " releases the engineer ashore")
		truck.position = w.battle_map.cell_to_world(landing + Vector2i.RIGHT * 3)
		check(truck.entity_id == "mcv" and truck.hp == hp and truck.trigger_deploy() and w.has_building_type(0, "con_yard"), id + " preserves MCV health and deployment")

func verify_swimmer() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var beach := w.battle_map.cell_to_world(Vector2i(35, 60))
	var sea := w.battle_map.cell_to_world(Vector2i(35, 42))
	var swimmer := w.spawn_unit(0, "tanya", beach)
	check(swimmer.can_travel_to(sea) and not swimmer.is_naval() and not swimmer.swimming(), "Amphibious infantry start ashore and use water routes")
	var group: Array[Unit] = [swimmer]
	w.commands.formation_order(group, sea, Unit.OrderMode.MOVE, false)
	for step in 320:
		swimmer._physics_process(0.05)
		if swimmer.position.distance_to(sea) < 10.0: break
	check(swimmer.swimming() and swimmer.position.distance_to(sea) < 10.0, "Formation order takes the swimmer from shore to deep water")
	var ship := w.spawn_unit(1, "carrier", sea + Vector2(120, 0))
	var sub := w.spawn_unit(1, "submarine", sea + Vector2(128, 64))
	check(not swimmer.uses_c4(sub) and swimmer.uses_c4(ship), "Only surface hulls qualify for demolition")
	swimmer.order_attack(ship)
	swimmer._physics_process(0.05)
	check(ship.hp == ship.max_hp and not swimmer.path.is_empty(), "Inside pistol range, demolition still requires closing on the ship")
	check(w.save_match() and w.load_match(), "Save and restore a swimming attack")
	swimmer = w.get_team_units(0).filter(func(u): return u.entity_id == "tanya")[0]
	ship = w.get_team_units(1).filter(func(u): return u.entity_id == "carrier")[0]
	for step in 60:
		swimmer._physics_process(0.05)
		if not ship.is_alive: break
	check(not ship.is_alive and swimmer.position.distance_to(ship.position) <= ship.radius + 26, "C4 sinks a carrier only at contact")
	swimmer.order_move(beach)
	for step in 360:
		swimmer._physics_process(0.05)
		if swimmer.position.distance_to(beach) < 10.0: break
	check(not swimmer.swimming() and not swimmer._hull_sprite.region_enabled and swimmer.position.distance_to(beach) < 10, "Swimmer returns to land and restores the full infantry sprite")

func verify_patrol_plane() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var sea := w.battle_map.cell_to_world(Vector2i(35, 42))
	var ship := w.spawn_unit(0, "cutter", sea)
	ship.issue(Unit.OrderMode.PATROL, sea + Vector2(288, 0))
	ship._physics_process(0.05)
	w.fx._update_projectiles(0.35)
	check(w.fx.sortie_phase(ship) == "air_patrol" and w.fx.planes[0].position.distance_to(ship.position) > 60, "Destroyer launches a search before any contact")
	check(w.save_match() and w.load_match(), "Restore an airborne patrol")
	ship = w.get_team_units(0).filter(func(u): return u.entity_id == "cutter")[0]
	check(w.fx.sortie_phase(ship) == "air_patrol", "Patrol stays on station after load")
	var sub := w.spawn_unit(1, "submarine", w.fx.planes[0].position + Vector2(72, 0))
	for tick in 28: w.fx._update_projectiles(0.05)
	check(sub.hp < sub.max_hp and w.fx.planes.is_empty(), "Search plane detects, drops a charge and lands")
	w._remove_entity(sub)
	ship._fire_cd = 0
	ship._physics_process(0.05)
	ship.order_stop()
	check(w.fx.sortie_phase(ship) == "air_return", "Stop recalls the patrol plane")
	main._start_match({"map_id":"split_coast", "seed":2026, "player_faction":"china", "fog_enabled":false})
	ship = w.spawn_unit(0, "cutter", sea)
	ship.issue(Unit.OrderMode.PATROL, sea + Vector2(288, 0))
	ship._physics_process(0.05)
	w.fx._update_projectiles(0.35)
	for phase in ["air_patrol", "air_return"]:
		check(w.save_match() and w.load_match(), "Chinese frigate reloads during " + phase)
		ship = w.get_team_units(0).filter(func(u): return u.entity_id == "cutter")[0]
		check(w.fx.sortie_phase(ship) == phase, "Restored Chinese helicopter phase " + phase)
		ship.order_stop()

func verify_carrier_reach() -> void:
	for faction in ["allied", "china"]:
		main._start_match({"map_id":"split_coast", "seed":2026, "troops":0, "player_faction":faction, "fog_enabled":false})
		var port := w.battle_map.cell_to_world(Vector2i(6, 42))
		var carrier := w.spawn_unit(0, "carrier", port)
		var weapon := carrier.get_active_weapon()
		var reach := 1920.0 if faction == "china" else 1775.0
		check(weapon.range == reach and reach >= 355.0 * 5 and weapon.min_range == 95.0, faction + " carrier has at least five times its original strike range and retains its blind zone")
		var ship := w.spawn_unit(1, "missile_ship", port + Vector2.RIGHT * (reach + 1.0))
		carrier.order_attack(ship)
		carrier._physics_process(0.05)
		check(w.fx.planes.is_empty(), faction + " carrier cannot launch beyond maximum range")
		carrier.position = port
		ship.position = port + Vector2.RIGHT * reach
		carrier.order_attack(ship)
		for tick in 10:
			carrier._physics_process(0.05)
			if w.fx.has_sortie(carrier): break
		check(carrier.position == port and w.fx.planes.size() == 3 and carrier._deck_count == 0, faction + " launches three aircraft from the range boundary without moving")
		carrier.gain_xp(GameData.VETERAN_XP)
		check(carrier._deck_count == 1 and w.fx.planes.size() == 3, faction + " promotion adds a deck aircraft without changing an active sortie")
		w.fx._update_projectiles(reach / weapon.speed + 1.0)
		check(ship.hp < ship.max_hp and w.fx.sortie_phase(carrier) == "air_return", faction + " aircraft hit the distant ship and turn home")
		w.fx._update_projectiles(reach / weapon.speed + 1.0)
		check(not w.fx.has_sortie(carrier) and carrier._deck_count == 4, faction + " recovers the long-range sortie")
		w.fire_weapon(carrier, ship, weapon, port)
		check(w.fx.planes.size() == 4 and carrier._deck_count == 0, faction + " veteran launches four planes")
		w.fx.recall_sortie(carrier)
		w.fx._update_projectiles(1.0)
		carrier.gain_xp(1000.0 - carrier.xp)
		check(carrier._deck_count == 5, faction + " elite has five deck aircraft")
		w.fire_weapon(carrier, ship, weapon, port)
		check(w.fx.planes.size() == 5 and w.save_match() and w.load_match(), faction + " elite saves five planes in flight")
		carrier = w.fx.planes[0].carrier
		check(carrier._deck_count == 0 and w.fx.planes.size() == 5, faction + " restores the full elite sortie")
		w.fx.recall_sortie(carrier)
		w.fx._update_projectiles(1.0)
		check(carrier._deck_count == 5, faction + " recovers all five planes")

func verify_fleet_speed() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "troops":0, "player_faction":"china", "fog_enabled":false})
	var start := w.battle_map.cell_to_world(Vector2i(20, 42))
	var boat := w.spawn_unit(0, "type022", start + Vector2.UP * 80)
	var carrier := w.spawn_unit(0, "carrier", start + Vector2.DOWN * 80)
	var fleet: Array[Unit] = [boat, carrier]
	for u in fleet: w._add_to_selection(u)
	w._formation_order(fleet, start + Vector2.RIGHT * 600, Unit.OrderMode.MOVE, false)
	for tick in 10:
		for u in fleet: u._physics_process(0.05)
	check(boat.position.x > carrier.position.x + 30 and boat.pace == 0, "Fast boats pull ahead of a carrier by default")
	press_key(KEY_V, true)
	check(w.fleet_locked and boat.pace == carrier.move_speed and carrier.pace == boat.pace, "Ctrl+V matches the moving fleet to its slowest ship")
	w._formation_order(fleet, start + Vector2.RIGHT * 500, Unit.OrderMode.PATROL, false)
	check(boat.pace == carrier.move_speed and w.save_match() and w.load_match() and w.fleet_locked, "Patrol and save/load preserve fleet speed lock")
	press_key(KEY_V, true)
	check(not w.fleet_locked and w.formation_locked and w.get_team_units(0).all(func(u): return u.pace == 0), "Unlocking a fleet leaves ground formation lock alone")

func verify_naval_weapons() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var sea := w.battle_map.cell_to_world(Vector2i(35, 42))
	var sub := w.spawn_unit(1, "submarine", sea)
	var air_defense := w.spawn_unit(0, "aa_cruiser", sea + Vector2(80, 0))
	var carrier := w.spawn_unit(0, "carrier", sea + Vector2(170, 0))
	var aircraft := w.spawn_unit(1, "kirov", sea)
	check(sub.hidden_from(0) and not air_defense.can_target(sub) and air_defense.can_target(aircraft), "Ordinary surface ships cannot detect submarines and air defense is air-only")
	check(not sub.can_travel_to(w.battle_map.cell_to_world(Vector2i(35, 60))) and not EntityBase.Logistics.can_carry("ferry", sub.def_data), "Submarines cannot drive over land or board a transport")
	var destroyer := w.spawn_unit(0, "cutter", sea - Vector2(96, 0))
	check(not sub.hidden_from(0) and destroyer.can_target(sub) and not carrier.can_target(sub), "Sonar reveals a contact but only anti-submarine weapons engage")
	destroyer.chrono_lock = 1.0
	check(sub.hidden_from(0), "A frozen detector loses sonar contact")
	destroyer.chrono_lock = 0.0
	destroyer.order_attack(sub)
	destroyer._physics_process(0.05)
	check(w.fx._projectiles.size() == 1 and w.fx._projectiles[0].type == "depth_charge", "Destroyer switches from shell to depth charge")
	w.fx._update_projectiles(1.0)
	var health := sub.hp
	w.apply_area_damage(sea, 60, 200, "cannon", 0)
	check(health < sub.max_hp and sub.hp == health, "Ordinary splash does not bypass underwater targeting")
	w.fire_weapon(destroyer, sub, destroyer.get_active_weapon(sub), destroyer.position)
	w.fx._update_projectiles(0.1)
	check(w.fx._projectiles.size() == 1 and is_equal_approx(w.fx._projectiles[0].pos.distance_to(destroyer.position), GameData.UNITS.cutter.depth_charge.speed * 0.1), "Depth charges travel at the configured underwater speed")
	destroyer.chrono_lock = 1.0
	w.fx._update_projectiles(1.0)
	check(w.fx._projectiles.is_empty() and sub.hp == health, "A submerged contact lost before impact cannot be tracked through concealment")
	destroyer.chrono_lock = 0.0
	check(sub.can_target(destroyer) and not sub.can_target(aircraft) and not sub.can_target(w.buildings[0]), "Torpedoes require a naval target")
	var beached := w.spawn_unit(0, "ferry", w.battle_map.cell_to_world(Vector2i(35, 60)))
	check(not sub.can_target(beached), "A beached amphibious transport cannot be hit by a torpedo")
	var shore := beached.position
	beached.position = sea + Vector2(50, 0)
	w.fire_weapon(sub, beached, sub.get_active_weapon(), sea)
	beached.position = sea + Vector2(120, 0)
	w.fx._update_projectiles(0.2)
	check(w.fx._projectiles.size() == 1 and is_equal_approx(w.fx._projectiles[0].pos.distance_to(sea), GameData.UNITS.submarine.weapon.speed * 0.2), "Torpedo follows a receding ship at its configured speed")
	beached.position = shore
	w.fx._update_projectiles(1.0)
	check(beached.hp == beached.max_hp, "A transport that beaches before impact escapes an incoming torpedo")
	sub.position = destroyer.position + Vector2(170, 0)
	w.fire_weapon(destroyer, sub, destroyer.get_active_weapon(sub), destroyer.position)
	check(w.fx.has_sortie(destroyer), "Long-range contact launches an anti-submarine aircraft")
	health = sub.hp
	w.fx._update_projectiles(0.6)
	check(sub.hp < health and w.fx.sortie_phase(destroyer) == "air_return", "Aircraft drops a depth charge and returns")
	w.fx._update_projectiles(1.0)
	sub.position = sea
	var dolphin := w.spawn_unit(0, "dolphin", sea - Vector2(40, 0))
	var squid := w.spawn_unit(1, "squid", air_defense.position - Vector2(20, 0))
	dolphin.order_attack(sub)
	dolphin._physics_process(0.05)
	squid.order_attack(air_defense)
	squid._physics_process(0.05)
	check(sub.sonar_mark > 0 and air_defense.get_speed_mult() < 1.0, "Sonar marks a submerged target and tentacles slow a ship")
	health = air_defense.hp
	air_defense._physics_process(0.25)
	check(air_defense.hp < health, "Grip inflicts damage between hits")
	squid.order_stop()
	check(air_defense.gripped_by == null and air_defense.grip_left == 0.0, "Stopping the squid releases its victim before the next physics tick")
	squid.order_attack(air_defense)
	squid._fire_cd = 0.0
	squid._physics_process(0.05)
	destroyer.position -= Vector2(512, 0)
	dolphin.position -= Vector2(512, 0)
	check(not sub.hidden_from(0) and w.save_match() and w.load_match(), "Mark keeps a contact after the detector leaves")
	sub = w.get_team_units(1).filter(func(u): return u.entity_id == "submarine")[0]
	air_defense = w.get_team_units(0).filter(func(u): return u.entity_id == "aa_cruiser")[0]
	check(sub.sonar_mark > 0 and air_defense.grip_left > 0, "Reload preserves temporary naval effects")
	squid = w.get_team_units(1).filter(func(u): return u.entity_id == "squid")[0]
	dolphin = w.get_team_units(0).filter(func(u): return u.entity_id == "dolphin")[0]
	dolphin.position = squid.position - Vector2(48, 0)
	w.fire_weapon(dolphin, squid, dolphin.get_active_weapon(squid), dolphin.position)
	check(air_defense.grip_left == 0 and air_defense.gripped_by == null, "Sonar breaks a saved grip immediately")
	dolphin.position -= Vector2(512, 0)
	sub.order_move(sea + Vector2(320, 0))
	for i in 50: sub._physics_process(0.05)
	air_defense._physics_process(1.5)
	check(sub.hidden_from(0) and air_defense.get_speed_mult() == 1.0, "Naval effects expire")
	w.fx.clear_all()
	carrier = w.get_team_units(0).filter(func(u): return u.entity_id == "carrier")[0]
	var ship := w.spawn_unit(1, "missile_ship", sea + Vector2(310, 0))
	w.fire_weapon(ship, carrier, ship.get_active_weapon(), ship.position)
	check(w.fx.intercept(air_defense, air_defense.get_active_weapon()) and w.fx._projectiles.size() == 2 and w.fx._projectiles.filter(func(p): return p.has("interceptor")).size() == 1, "A cruiser launches one interceptor at a two-missile salvo")
	for tick in 10: w.fx._update_projectiles(0.05)
	check(w.fx._projectiles.size() == 1 and carrier.hp == carrier.max_hp, "One inbound missile is destroyed before impact")
	w.fx._update_projectiles(2.0)
	check(carrier.hp < carrier.max_hp, "Unintercepted missile inflicts damage")
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	w.fx._update_projectiles(1.0)
	check(ship.hp < ship.max_hp and w.fx.sortie_phase(carrier) == "air_return" and w.fx._projectiles.is_empty(), "Carrier strike changes to a recovery flight after one impact")
	var plane := w.fx.planes[0]
	w.apply_area_damage(plane.position, 30, 25, "rocket", 1, ship, true, false, true)
	check(plane.hp == 73.75 and plane.returning, "Anti-air splash damages a returning aircraft")
	check(w.save_match() and w.load_match(), "Reload with a returning carrier sortie")
	ship = w.get_team_units(1).filter(func(u): return u.entity_id == "missile_ship")[0]
	carrier = w.get_team_units(0).filter(func(u): return u.entity_id == "carrier")[0]
	health = ship.hp
	check(w.fx.planes[0].hp == 73.75, "Reload preserves carrier aircraft damage")
	carrier.position += Vector2(12, 0)
	w.fx._update_projectiles(2.0)
	check(not w.fx.has_sortie(carrier) and ship.hp == health, "Recovery is never a second strike")
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	w.fx._update_projectiles(0.25)
	carrier.order_stop()
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	check(w.fx.planes.size() == 3 and w.fx.sortie_phase(carrier) == "air_return", "Stop recalls the aircraft and blocks a second launch during recovery")
	w.fx._update_projectiles(1.0)
	check(not w.fx.has_sortie(carrier) and ship.hp == health, "A recalled aircraft never drops its payload")
	var tank := w.spawn_unit(1, "apocalypse_tank", sea)
	var heli := w.spawn_unit(0, "transport_heli", sea + Vector2(100, 0))
	check(tank.get_active_weapon(heli).proj_type == "rocket" and tank.get_active_weapon(carrier).proj_type == "dual_shell", "Tank chooses anti-air missiles or twin ground guns")
	var returning := w.fx.launch_sortie(carrier, sea - Vector2.RIGHT * 120, ship, ship.position, 65.0, false)
	returning.recall()
	var aa := tank.get_active_weapon(heli)
	for distance in [120, 40]:
		w.fx.spawn_projectile(sea, null, sea + Vector2(distance, 0), GameData.UNITS.missile_ship.weapon, 0)
	check(w.fx.intercept(tank, aa) and w.fx._projectiles[1].has("interceptor") and not w.fx._projectiles[0].has("interceptor"), "Intercept the earliest impact before a returning aircraft or later missile")
	check(w.fx.intercept(tank, aa) and w.fx._projectiles[0].has("interceptor") and returning.interceptor.is_empty(), "Remaining missile takes priority over recovery")
	w.fx._update_projectiles(0.05)
	check(w.fx._projectiles.is_empty() and w.fx.intercept(tank, aa) and returning.hp == GameData.UNITS.carrier.plane_hp, "A missile in flight has yet to hit the returning aircraft")
	for tick in 6: w.fx._update_projectiles(0.05)
	check(returning.hp > 0 and returning.hp < GameData.UNITS.carrier.plane_hp and w.fx.intercept(tank, aa), "Returning aircraft survives one interception")
	for tick in 5: w.fx._update_projectiles(0.05)
	check(w.fx.planes.is_empty(), "Second interception downs the returning aircraft")
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	tank._physics_process(0.05)
	for tick in 14: w.fx._update_projectiles(0.05)
	check(w.fx.planes.size() == 3 and w.fx.planes.any(func(p): return p.hp < GameData.UNITS.carrier.plane_hp) and tank._fire_cd > 0, "Secondary anti-air weapon damages an aircraft")
	w.fx.remove_sortie(carrier)
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	w.fx._update_projectiles(0.25)
	w._remove_entity(ship)
	w.fx._update_projectiles(0.05)
	check(w.fx.sortie_phase(carrier) == "air_return", "Strike aborts when its target disappears")
	w.fx._update_projectiles(1.0)
	check(not w.fx.has_sortie(carrier), "Aborted aircraft return to the carrier")
	var missile_center: Vector2 = tank.position + Vector2.UP * (aa.range - 1.0)
	w.fx.spawn_projectile(missile_center - Vector2(80, 0), null, missile_center + Vector2(80, 0), GameData.UNITS.missile_ship.weapon, 0)
	w.fx._update_projectiles(w.fx._projectiles[0].dur * 0.5)
	check(w.fx.intercept(tank, aa), "A missile at the horizontal range limit remains interceptable at the top of its arc")
	var ground_hp := carrier.hp
	w.apply_area_damage(carrier.position, 100, 80, "rocket", 1, tank, true, false, true)
	check(heli.hp < heli.max_hp and carrier.hp == ground_hp, "Anti-air splash does not damage surface targets")
	heli.position = carrier.position
	for id in ["flak_trooper", "flak_track", "cutter"]:
		var gunner := w.spawn_unit(1, id, sea)
		var flak := gunner.get_active_weapon(heli)
		var shell := gunner.get_active_weapon(carrier)
		check(flak.proj_type == "flak" and flak.air_only and not heli.can_be_hit_by(shell), "%s selects the right ammunition for each layer" % id)
		health = heli.hp
		w.fire_weapon(gunner, heli, flak, gunner.position)
		w.fx._update_projectiles(1.0)
		check(heli.hp < health and carrier.hp == ground_hp, "%s fires above surface ships without ground splash" % id)
	health = tank.hp
	w.fire_weapon(carrier, tank, carrier.get_active_weapon(tank), carrier.position)
	check(w.fx.has_sortie(carrier), "Carrier launches before sinking")
	w._remove_entity(carrier)
	w.fx._update_projectiles(1.0)
	check(w.fx.planes.is_empty() and w.fx._projectiles.is_empty() and tank.hp == health, "A lost carrier cannot complete an outstanding strike")

func verify_fleet_screen() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "enemy_faction":"allied", "player_faction":"soviet", "fog_enabled":false})
	var ai := w.ai_commander
	var sea := w.battle_map.cell_to_world(Vector2i(35, 42))
	var carrier := w.spawn_unit(1, "carrier", sea)
	var destroyer := w.spawn_unit(1, "cutter", sea + Vector2(64, 0))
	var cruiser := w.spawn_unit(1, "aa_cruiser", sea - Vector2(224, 0))
	var sub := w.spawn_unit(0, "submarine", sea + Vector2(128, 0))
	var aircraft := w.spawn_unit(0, "kirov", sea + Vector2(0, 96))
	carrier.order_attack_move(sea + Vector2(320, 0))
	ai._observe()
	ai._coordinate_fleet(w.get_team_units(1))
	check(destroyer.order_mode == Unit.OrderMode.PATROL and destroyer.target_entity == sub, "Sonar escort patrols ahead and selects the submerged threat")
	check(cruiser.order_mode == Unit.OrderMode.ATTACK_MOVE and cruiser.target_entity == aircraft and cruiser.target_pos.distance_to(carrier.position) <= GameData.TILE_SIZE, "Air escort closes on the carrier and tracks aircraft")
	var endpoint := destroyer.target_pos
	destroyer.position = endpoint
	ai._coordinate_fleet(w.get_team_units(1))
	check(destroyer.order_mode == Unit.OrderMode.PATROL and destroyer.target_pos == endpoint, "Fleet planning preserves the active patrol leg")
	var ferry := w.spawn_unit(1, "ferry", sea + Vector2(320, 0))
	EntityBase.Logistics.board(w.spawn_unit(1, "gi", ferry.position), ferry)
	var beach := w.battle_map.cell_to_world(Vector2i(45, 49))
	ai._crossing = {"enemy":0, "pickup":sea, "landing":beach, "goal":beach, "outbound":true, "deadline":0.0}
	ferry.order_move(beach)
	ai._coordinate_fleet(w.get_team_units(1))
	check(destroyer.order_mode == Unit.OrderMode.ATTACK_MOVE and destroyer.target_pos == ferry.position + Vector2(0, 64), "Loaded outbound transport receives the forward escort")
	check(ferry.order_mode == Unit.OrderMode.MOVE and ferry.target_pos == beach, "Escort planning preserves the transport route")
	var dolphin := w.spawn_unit(1, "dolphin", ferry.position - Vector2(96, 0))
	var squid := w.spawn_unit(0, "squid", ferry.position - Vector2(24, 0))
	squid.order_attack(ferry)
	squid._physics_process(0.05)
	ai._coordinate_fleet(w.get_team_units(1))
	check(ferry.gripped_by == squid and dolphin.target_entity == squid, "Dolphin prioritizes a squid gripping a loaded transport")
	dolphin._physics_process(0.05)
	check(ferry.gripped_by == null and ferry.target_pos == beach and ferry.passengers.size() == 1, "Rescue preserves the loaded ferry's landing order")
	var fleet: Array[Unit] = [ferry]
	ai._pause_crossing(fleet, w.get_team_units(1))
	check(destroyer.order_mode == Unit.OrderMode.IDLE and ferry.passengers.size() == 1, "Blocked crossing releases the escort without unloading")
	ai._coordinate_fleet(w.get_team_units(1))
	check(cruiser.target_pos.distance_to(carrier.position) <= GameData.TILE_SIZE, "Cruiser resumes carrier defense after convoy cancellation")

func verify_carrier_clearance() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":"china", "fog_enabled":false})
	var dock := w.place_building(0, "dock", Vector2i(12, 52), true)
	var launched: Array[Unit] = []
	for id in ["carrier", "cutter", "submarine", "ferry", "hainan", "carrier"]:
		var ok := w.production.spawn_produced_unit(0, id, dock)
		check(ok, "Dock finds open water for " + id)
		if not ok: return
		var ship := w.units.back() as Unit
		for other in launched:
			check(not ship.get_selection_rect().intersects(other.get_selection_rect()), "%s clears the visible hull of %s" % [id, other.entity_id])
		launched.append(ship)

func verify_shipyard() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var map := w.battle_map
	var origin := Vector2i(23, 60)
	for y in range(-4, 5):
		for x in range(-4, 5): map.set_tile(origin + Vector2i(x, y), GameData.TileType.DIRT)
	var slip := origin + Vector2i.UP
	for x in 2:
		for y in 2: map.set_tile(origin + Vector2i(x, y), GameData.TileType.WATER)
	check(w.production.placement_error(0, "dock", origin) == tr("ORDER_DOCK_HINT"), "An isolated 2x2 pool has no launch channel")
	map.set_tile(slip, GameData.TileType.WATER)
	check(map.can_sail_between(slip, origin, false), "Open water connects the slip to the future dock")
	var dock := w.place_building(0, "dock", origin, true)
	check(not map.can_sail_between(slip, origin, false) and not map.water_passable(origin, true), "Ships and amphibious units cannot cross the dock")
	var ferry := w.spawn_unit(0, "ferry", map.cell_to_world(slip))
	var cash := w.get_credits(0)
	w.enqueue_item(0, "cutter")
	w._process_queues(60)
	check(w.count_unit_type(0, "cutter") == 0 and w.get_active_queue_entry(0, "naval").progress == 1.0, "A ship waits at the occupied slip")
	var blocked := slip + Vector2i(0, -2)
	map.set_tile(blocked, GameData.TileType.WATER)
	w._process_queues(1)
	check(w.count_unit_type(0, "cutter") == 0, "Shipyard cannot launch across a strip of land")
	map.set_tile(slip + Vector2i.UP, GameData.TileType.WATER)
	w._process_queues(1)
	var ship: Unit = w.units.back()
	check(ship.entity_id == "cutter" and ship.position != ferry.position and w.get_credits(0) == cash - GameData.UNITS.cutter.cost, "Opening the channel releases the ship with no second payment")
	var garage := w.place_building(0, "service", origin + Vector2i(4, 0), true)
	ship.hp -= 64
	ship.position = map.cell_to_world(blocked)
	check(not EntityBase.Logistics.can_service(garage, ship) and w.dispatch_unit_repair(ship.position) and ship.target_entity == dock, "Repair command finds a reachable water berth instead of a land garage")
	ferry.position = map.cell_to_world(origin + Vector2i(4, 3))
	for i in 30: ship._physics_process(0.05)
	dock._process(1.0)
	check(dock.servicing_count == 1 and ship.hp == ship.max_hp - 32, "Damaged warship enters service at its own port")
	w.capture_building(dock, 1)
	ship._physics_process(0.05)
	dock._process(1.0)
	check(ship.order_mode == Unit.OrderMode.IDLE and ship.hp == ship.max_hp - 32, "Captured port stops repair")
	dock.take_damage(99999, "siege", 0)
	check(map.can_sail_between(slip, origin, false) and map.water_passable(origin, true), "Destroying the dock reopens its water tiles")

func verify_boarding_slots() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var pos := w.battle_map.cell_to_world(Vector2i(23, 65))
	var car := w.spawn_unit(0, "ifv", pos)
	var rider := w.spawn_unit(0, "engineer", pos + Vector2(180, 0))
	var spare := w.spawn_unit(0, "gi", pos + Vector2(96, 0))
	spare.order_guard()
	w._clear_selection()
	w._add_to_selection(rider)
	w._add_to_selection(spare)
	w.handle_click(pos)
	check(rider.order_mode == Unit.OrderMode.BOARD and spare.order_mode == Unit.OrderMode.GUARD, "Final seat goes to one passenger without disturbing the other order")
	rider.order_stop()
	w._clear_selection()
	w._add_to_selection(spare)
	spare.order_move(pos + Vector2(64, 0))
	w.handle_click(pos, true)
	w.handle_click(pos, true)
	check(spare.orders.size() == 1 and EntityBase.Logistics.incoming(car, 0) == [spare], "Stop releases the seat and repeated Shift clicks reserve it once")
	check(w.save_match() and w.load_match(), "Save a seat reserved by a queued order")
	spare = w.selected_entities[0]
	car = spare.orders.front().value as Unit
	w._clear_selection()
	w._add_to_selection(car)
	hud._refresh_hud()
	check(hud._selection_title.text.contains("在途 1") and EntityBase.Logistics.incoming(car, 0) == [spare], "Loaded transport shows one incoming passenger")
	spare.order_stop()
	var house := w.find_first_building(GameData.Team.NEUTRAL, "outpost")
	w._clear_selection()
	for i in house.capacity + 1:
		w._add_to_selection(w.spawn_unit(0, "gi", pos + Vector2(0, i * 24)))
	w.handle_click(house.position)
	check(EntityBase.Logistics.incoming(house, 0).size() == house.capacity, "Garrison reservations stop at available capacity")

	var mount := w.spawn_unit(0, "ifv", pos + Vector2(0, 128))
	var passenger := w.spawn_unit(0, "sniper", mount.position)
	var aircraft := w.spawn_unit(1, "kirov", mount.position + Vector2(160, 0))
	mount.issue(Unit.OrderMode.ATTACK_TARGET, aircraft)
	mount.issue(Unit.OrderMode.MOVE, pos, true)
	mount.issue(Unit.OrderMode.ATTACK_TARGET, aircraft, true)
	passenger.chrono_lock = 0.1
	check(not EntityBase.Logistics.board(passenger, mount), "Frozen infantry cannot clear the effect by boarding")
	passenger.chrono_lock = 0.0
	passenger._fire_cd = 0.25
	check(EntityBase.Logistics.board(passenger, mount) and mount._fire_cd == 0.25, "Boarding preserves the rider's active cooldown")
	check(mount.order_mode == Unit.OrderMode.IDLE and mount.orders.size() == 1 and mount.orders[0].mode == Unit.OrderMode.MOVE, "Changing to a ground weapon removes current and queued air attacks but preserves movement")
	mount._fire_cd = 0.5
	check(mount.trigger_deploy() and w.units.back()._fire_cd == 0.5, "Dismounting preserves the mounted weapon cooldown")
	var bomber := w.spawn_unit(0, "terrorist", mount.position)
	check(EntityBase.Logistics.board(bomber, mount) and mount.get_active_weapon().proj_type == "detonate", "Explosive rider replaces the missile launcher")
	var victim := w.spawn_unit(1, "rhino_tank", mount.position + Vector2(24, 0))
	mount._fire_cd = 0.0
	mount._aim_and_fire(victim, mount.get_active_weapon(), 1.0)
	check(not mount.is_alive and mount.passengers.is_empty() and victim.hp < victim.max_hp, "Mounted detonation consumes the vehicle and rider together")

func verify_full_transport() -> void:
	for id in ["ferry", "hainan"]:
		main._start_match({"map_id":"split_coast", "seed":2026, "troops":0, "player_faction":"china"})
		var cell := Vector2i(35, 60)
		w.battle_map.set_tile(cell, GameData.TileType.WATER)
		var ship := w.spawn_unit(0, id, w.battle_map.cell_to_world(cell))
		var beach := w.battle_map.cell_to_world(cell + Vector2i.RIGHT)
		for i in 10:
			EntityBase.Logistics.board(w.spawn_unit(0, "pla", beach), ship)
		var extra := w.spawn_unit(0, "pla", beach)
		check(ship.passengers.size() == 10 and not EntityBase.Logistics.board(extra, ship), id + " takes ten infantry and refuses an eleventh")
		check(w.save_match() and w.load_match(), id + " saves and restores a full load")
		ship = w.get_team_units(0).filter(func(u): return u.entity_id == id)[0]
		check(ship.passengers.size() == 10 and ship.trigger_deploy() and ship.passengers.is_empty() and w.count_unit_type(0, "pla") == 11, id + " lands all ten infantry after reload")

func verify_partial_unload() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026})
	var map := w.battle_map
	var cell := Vector2i(40, 41)
	var ferry := w.spawn_unit(0, "ferry", map.cell_to_world(cell))
	var miner := w.spawn_unit(0, "harvester", ferry.position)
	miner.cargo = 235
	miner.hp -= 30
	EntityBase.Logistics.board(w.spawn_unit(0, "gi", ferry.position), ferry)
	EntityBase.Logistics.board(miner, ferry)
	EntityBase.Logistics.board(w.spawn_unit(0, "engineer", ferry.position), ferry)
	check(not ferry.trigger_deploy() and ferry.passengers.size() == 3 and hud._alert_label.text.contains("靠岸"), "No unloading into open water")
	map.set_tile(cell + Vector2i.RIGHT, GameData.TileType.GRASS)
	map.set_tile(cell + Vector2i.LEFT * 2, GameData.TileType.GRASS)
	check(ferry.trigger_deploy() and w.units.back().entity_id == "gi" and ferry.passengers.size() == 2 and ferry.passengers[0].id == "harvester", "One unload cannot split passengers across disconnected shores")
	check(not ferry.trigger_deploy() and ferry.passengers.size() == 2, "An occupied shore cannot be bypassed by jumping over water")
	map.set_tile(cell + Vector2i.LEFT * 2, GameData.TileType.WATER)
	check(not ferry.trigger_deploy() and hud._alert_label.text.contains("已占用") and hud._alert_label.text.contains("剩余 2"), "Occupied landing keeps remaining passengers aboard")
	w._clear_selection()
	w._add_to_selection(ferry)
	check(w.save_match() and w.load_match(), "Save a partially unloaded transport")
	ferry = w.selected_entities[0]
	ferry.position = map.cell_to_world(Vector2i(40, 49))
	ferry.trigger_deploy()
	miner = w.units[-2]
	check(ferry.passengers.is_empty() and miner.entity_id == "harvester" and miner.cargo == 235 and miner.hp == miner.max_hp - 30 and w.units[-1].entity_id == "engineer", "New landing preserves manifest order, cargo and health after reload")

func verify_passengers() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var pos := w.battle_map.cell_to_world(Vector2i(30, 30))
	var ferry := w.spawn_unit(0, "ferry", pos)
	var miner := w.spawn_unit(0, "harvester", pos, "soviet")
	miner.cargo = 314
	miner.hp -= 25
	miner.iron_curtain_timer = 2.5
	miner.chrono_slow_timer = 1.5
	miner._fire_cd = 0.5
	var rider := w.spawn_unit(0, "chrono_legion", pos)
	rider.gain_xp(400)
	rider._blink_cd = 2.0
	var logistics := EntityBase.Logistics
	check(logistics.board(miner, ferry) and not logistics.board(miner, ferry) and logistics.board(rider, ferry), "Each passenger boards once")
	w.elapsed_time += 1.0
	check(w.save_match() and w.load_match(), "Mixed passenger manifest survives reload")
	ferry = w.get_team_units(0).filter(func(u): return u.entity_id == "ferry")[0]
	ferry.trigger_deploy()
	miner = w.units[-2]
	rider = w.units[-1]
	check(ferry.passengers.is_empty() and miner.faction == "soviet" and miner.hp == miner.max_hp - 25 and miner.cargo == 314 and rider.vet_rank == 1 and rider.xp == 400, "Unload preserves origin, cargo, damage, experience and rank")
	check(miner.iron_curtain_timer == 1.5 and miner.chrono_slow_timer == 0.5 and miner._fire_cd == 0 and rider._blink_cd == 1, "Passenger timers expire in transit without resets")
	logistics.board(miner, ferry)
	logistics.board(rider, ferry)
	ferry.take_damage(99999, "siege", 1)
	check(w.team_state[0].stats.units_lost == 3 and w.team_state[1].stats.units_killed == 3 and ferry.passengers.is_empty(), "Sunk transport and lost passengers count once")
	var house := w.find_first_building(GameData.Team.NEUTRAL, "outpost")
	var soldier := w.spawn_unit(0, "gi", house.position)
	soldier.hp = 4
	logistics.board(soldier, house)
	house.take_damage(99999, "siege", 1)
	check(w.units.back().hp <= 4 and w.team_state[0].stats.units_lost == 3, "Surviving evacuee is neither healed nor counted as lost")

func verify_field() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "starting_credits":20000, "fog_enabled":false})
	await get_tree().process_frame
	var map := w.battle_map
	var base := w.buildings[0]
	var bay := Vector2i(12,52)
	check(w.can_place_building(0,"dock",bay) and not w.can_place_building(0,"dock", Vector2i(12,54)) and not w.can_place_building(0,"power_plant",bay), "Only the dock can be built on water and it cannot be built on shore")
	w.place_building(0, "power_plant", Vector2i(8,60), true)
	w.place_building(0, "refinery", Vector2i(15,60), true)
	w.enqueue_item(0, "dock")
	w._process_queues(60)
	var dock := w.place_building(0,"dock",bay)
	check(not w.can_place_building(0, "dock", bay), "A second dock cannot overlap the first")
	check(dock != null and w.enqueue_item(0,"cutter"), "Shipyard accepts patrol boat")
	w._process_queues(12.0)
	var ship: Unit = w.units.back()
	ship.order_move(map.cell_to_world(Vector2i(22,42)))
	check(ship.entity_id == "cutter" and ship.path.size() > 8, "Boat launches on navigable water")
	for i in 120: ship._physics_process(0.05)
	check(map.get_tile(map.world_to_cell(ship.position)) == GameData.TileType.WATER and ship.position.distance_to(ship.target_pos) < 35, "Boat follows water route")
	w.enqueue_item(0,"ferry")
	w._process_queues(12)
	var ferry: Unit = w.units.back()
	var car := w.spawn_unit(0, "grizzly_tank", ferry.position + Vector2(0, 32))
	car.hp -= 20
	var car_hp := car.hp
	w._clear_selection()
	w._add_to_selection(car)
	car.parasite_team = 1
	check(not EntityBase.Logistics.accepts(ferry, car), "Boarding cannot clear an infestation")
	car.parasite_team = -1
	w.handle_click(ferry.position)
	car._physics_process(0.1)
	check(ferry.passengers.size() == 1 and car not in w.units, "Vehicle boards amphibious ferry by click")
	ferry.order_move(map.cell_to_world(Vector2i(15,28)))
	for i in 230: ferry._physics_process(0.05)
	w._clear_selection()
	w.handle_click(ferry.position)
	w.handle_click(ferry.position)
	check(ferry.passengers.is_empty() and w.units.back().entity_id == "grizzly_tank" and w.units.back().hp == car_hp and ferry.position.y < 960, "Ferry unloads vehicle on opposite shore")
	w._clear_selection()
	var station := w.place_building(0, "outpost", Vector2i(19,58), true)
	var soldier := w.spawn_unit(0, "gi", station.position + Vector2(56,0))
	soldier.issue(Unit.OrderMode.BOARD, station)
	soldier._physics_process(0.1)
	var foe := w.spawn_unit(1,"conscript", station.position + Vector2(95,0))
	station._process(1.0)
	w.fx._process(1.0)
	check(station.passengers.size() == 1 and foe.hp < foe.max_hp, "Garrison defends occupied structure")
	w.handle_click(station.position)
	w.handle_click(station.position)
	check(station.passengers.is_empty() and w.units.back().entity_id == "gi", "Garrison evacuation")
	var carrier := w.spawn_unit(0, "ifv", Vector2(710,1920))
	var infantry := w.spawn_unit(0, "gi", carrier.position + Vector2(24,0))
	infantry.issue(Unit.OrderMode.BOARD, carrier)
	infantry._physics_process(0.1)
	carrier.trigger_deploy()
	check(carrier.passengers.is_empty() and w.units.back().entity_id == "gi" and infantry not in w.units, "Infantry enters and exits transport")
	var wall_cell := Vector2i(9,57)
	w.place_building(0,"wall",wall_cell,true)
	check(not map.is_walkable_tile(wall_cell), "Wall obstructs paths")
	w._clear_selection()
	w._add_to_selection(base)
	w.command(KEY_D)
	var truck: Unit = w.units.back()
	check(truck.entity_id == "mcv" and truck.trigger_deploy() and w.has_building_type(0, "con_yard"), "Pack and redeploy base")
	var airport := w.place_building(0,"airfield", Vector2i(6,68),true)
	check(w.is_radar_online(0) and w.enqueue_item(0,"wing"), "Air command provides radar and aircraft production")
	w._process_queues(30)
	var plane: Unit = w.units.back()
	for i in 20: plane._physics_process(0.05)
	check(plane.entity_id == "wing" and plane.landed and plane.fuel == 30 and plane.airfield == airport and plane.position == plane.parking_position(), "Plane waits at airport for orders")
	check(not EntityBase.Logistics.accepts(ferry, plane), "Parked aircraft cannot board ferries")
	plane.order_move(airport.position + Vector2(320, 0))
	for i in 20: plane._physics_process(0.05)
	check(plane.is_air and plane.fuel < 30 and plane.position.distance_to(airport.position) > 80, "Takeoff consumes fuel")
	plane.fuel = 0.05
	for i in 180: plane._physics_process(0.05)
	check(plane.landed and plane.fuel == 30.0 and plane.airfield == airport and plane.position == plane.parking_position(), "Low fuel triggers landing and resupply")
	airport.rally_point = airport.position + Vector2(180, 0)
	w.enqueue_item(0,"wing")
	w._process_queues(30)
	var second_plane: Unit = w.units.back()
	second_plane._physics_process(0.05)
	check(second_plane.is_air and second_plane.target_pos == airport.rally_point, "Explicit airport rally launches new aircraft")
	second_plane.trigger_deploy()
	for i in 30: second_plane._physics_process(0.05)
	check(second_plane.landed and second_plane.fuel == 30, "Manual return lands and refuels")
	for id in ["hospital", "depot", "oil"]:
		var site := w.find_first_building(8,id)
		var eng := w.spawn_unit(0,"engineer",site.position + Vector2(50,0))
		eng.order_attack(site)
		eng._physics_process(0.1)
		check(site.team == 0, "Engineer captures " + id)
	var before := w.get_credits(0)
	w.find_first_building(0,"oil")._process(5.0)
	check(w.get_credits(0) == before + 100, "Oil well generates income")
	for id in ["service","hospital","depot"]:
		var source: EntityBase
		if id == "service": source = w.place_building(0,id, Vector2i(31,67), true)
		else: source = w.find_first_building(0,id)
		var patient := w.spawn_unit(0,"gi" if id == "hospital" else "ifv",source.position + Vector2(48,0))
		patient.hp -= 50
		if id != "depot": patient.issue(Unit.OrderMode.SEEK_SERVICE, source)
		EntityBase.Logistics.service(source,1.0)
		check(patient.hp > patient.max_hp - 50, "Recovery by " + id)
	w.place_building(0,"power_plant",Vector2i(8,78),true)
	w.place_building(0,"tech_center",Vector2i(12,75),true)
	w.place_building(0,"barracks",Vector2i(19,75),true)
	w.elapsed_time = 65.0
	w.events.tick(1.0)
	hud._refresh_hud()
	var item: Dictionary = w.events.crates[0]
	w.spawn_unit(0,"gi",item.pos)
	w.events.tick(1.0)
	check(w.events.crates.is_empty(), "Ground pickup consumes crate")
	var forest := Vector2i(8,18)
	map.set_tile(forest, GameData.TileType.TREE)
	w.apply_area_damage(map.cell_to_world(forest), 50.0, 30.0, "siege", 0)
	check(map.is_walkable_tile(forest), "Terrain destruction opens path")
	var passenger := w.spawn_unit(0,"gi",carrier.position + Vector2(40,0))
	passenger.issue(Unit.OrderMode.BOARD, carrier)
	passenger._physics_process(0.1)
	plane.order_move(airport.position + Vector2(180, 0))
	plane._physics_process(0.1)
	var fuel := plane.fuel
	var miner: Unit = w.get_team_units(0).filter(func(u): return u.can_harvest)[0]
	miner.cargo = 200
	miner.order_return_refinery()
	miner.issue(Unit.OrderMode.MOVE, Vector2(500,2000),true)
	miner.position = miner.target_refinery.position + Vector2(60,0)
	w.save_match()
	w.load_match()
	var fleet := w.get_team_units(0)
	check(fleet.any(func(u): return u.entity_id == "wing" and u.is_air and u.fuel == fuel) and fleet.any(func(u): return u.entity_id == "ifv" and u.passengers.size() == 1), "Flight and transport states survive load")
	check(map.is_walkable_tile(forest) and not map.is_walkable_tile(wall_cell), "Terrain and walls survive load")
	miner = fleet.filter(func(u): return u.can_harvest)[0]
	before = w.get_credits(0)
	miner._physics_process(0.4)
	miner._physics_process(0.05)
	check(w.get_credits(0) == before + 200 and miner.order_mode == Unit.OrderMode.MOVE, "Miner resumes unloading and follows queued order")
	w.enqueue_item(0, "cutter")
	w.enqueue_item(0, "wing")
	w._process_queues(1)
	w.find_first_building(0, "dock").take_damage(99999, "siege", 1)
	w._process_queues(1)
	check(w.get_queue_size(0,"air") == 1 and w.team_state[0].queues.air[0].id == "wing", "Losing shipyard preserves aircraft production")
