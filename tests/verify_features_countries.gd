extends "res://tests/lib/feature_test_base.gd"

func run_suite() -> void:
	verify_standard_rules()
	verify_catalog()
	verify_country_rosters()
	verify_spy_origin()
	verify_pla()
	verify_pla_armor()
	verify_pla_air()
	verify_pla_spy_carrier()
	verify_national_support()
	verify_blueprints()

func verify_spy_origin() -> void:
	main._start_match({"map_id":"ore_valley", "player_faction":"soviet", "enemy_faction":"allied", "seed":2026})
	w.place_building(0, "barracks", Vector2i(20, 64), true)
	w.place_building(0, "radar", Vector2i(24, 64), true)
	check(not w.enqueue_item(0, "spy") and not w.production.production_roster(0, "infantry").has("spy"), "Soviet barracks cannot train spies")
	var barracks := w.place_building(1, "barracks", Vector2i(52, 15), true)
	w.capture_building(barracks, 0)
	check(w.enqueue_item(0, "spy") and w.get_active_queue_entry(0, "infantry").faction == "allied", "Capturing Allied barracks grants spy training")
	w._process_queues(60.0)
	check(w.count_unit_type(0, "spy") == 1, "The captured barracks delivers the spy")
	w.enqueue_item(0, "spy")
	w._process_queues(1.0)
	w.save_match()
	var old: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	old.version = 6
	old.team_state["0"].queues.infantry[0].faction = "soviet"
	for unit in old.units:
		if unit.id == "spy": unit.faction = "soviet"
	var file := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(old))
	file.close()
	check(w.load_match() and w.count_unit_type(0, "spy") == 1 and w.get_active_queue_entry(0, "infantry").faction == "allied", "Legacy spies and training orders load with Allied origin")

func verify_blueprints() -> void:
	for faction in ["allied", "soviet"]:
		main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":faction, "starting_credits":10000})
		w.place_building(0, "barracks", Vector2i(20, 64), true)
		var expected := ["phase_ranger", "pulse_scout"] if faction == "allied" else ["sky_lancer", "arc_guard"]
		for i in 2:
			var lab := w.place_building(1, "tech_center", Vector2i(50 + i * 6, 15), true, "allied" if i == 0 else "soviet")
			w.production.infiltrate(w.spawn_unit(0, "spy", lab.position), lab)
			check(not w.production.can_infiltrate(0, lab) and w.enqueue_item(0, expected[i]), "Blueprint unlocks once for " + expected[i])
			w._process_queues(60)
			check(w.units.back().entity_id == expected[i] and w.units.back().vet_rank == 1, "Stolen plan trains a veteran " + expected[i])
		check(w.save_match() and w.load_match() and w.team_state[0].stolen_plans == expected, "Both lab plans survive restore for " + faction)

		w.enqueue_item(0, expected[1])
		w._process_queues(1.0)
		w.save_match()
		var old: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
		old.version = 5
		var legacy: Dictionary = old.team_state["0"]
		legacy.stolen_plans = ["chrono_legion", "psion"] if faction == "allied" else ["sky_trooper", "tesla_trooper"]
		var entry: Dictionary = legacy.queues.infantry[0]
		entry.id = legacy.stolen_plans[1]
		entry.faction = "soviet"
		var file := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
		file.store_string(JSON.stringify(old))
		file.close()
		check(w.load_match() and w.team_state[0].stolen_plans == expected and w.get_item_queue_count(0, expected[1]) == 1 and w.get_active_queue_entry(0, "infantry").paid == entry.paid, "Version 5 plans and paid orders migrate for " + faction)

		if faction == "soviet":
			old.version = 4
			legacy.stolen_plans = ["chrono_legion", "psion"]
			entry.merge({"id":"psion", "cost":950, "duration":8.0, "paid":760, "progress":0.8}, true)
			var total := int(legacy.credits) + 760
			file = FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
			file.store_string(JSON.stringify(old))
			file.close()
			check(w.load_match() and w.team_state[0].stolen_plans == expected and w.get_credits(0) + w.get_active_queue_entry(0, "infantry").paid == total, "Version 4 foreign plan keeps the paid balance")
			w._process_queues(20)
			check(w.units.back().entity_id == "arc_guard" and w.get_credits(0) == total - 480, "The converted order completes at its new cost")

func verify_standard_rules() -> void:
	var seats := [{"country":"韩国", "faction":"allied", "side":0, "spawn":0}, {"country":"伊拉克", "faction":"soviet", "side":1, "spawn":1}]
	main._start_match({"seed":7331, "map_id":"tidal_bay", "seats":seats, "ai_difficulty":"brutal", "fog_enabled":false})
	check(not w.can_queue_item(0,"gate") and not w.can_queue_item(0,"institute"), "Standard rules exclude optional systems")
	check(not w.roster_allows(1, GameData.UNITS.tesla_tank) and not w.roster_allows(0,GameData.BUILDINGS.outpost), "Country and neutral roster gates")
	for t in 2:
		var cash := w.get_credits(t)
		w.enqueue_item(t,"power_plant")
		w._process_queues(2)
		w.toggle_pause_or_cancel(t,"power_plant")
		var entry := w.get_active_queue_entry(t,"building")
		var paid: int = entry.paid
		check(entry.paused and w.enqueue_item(t,"power_plant") and not entry.paused and entry.paid == paid, "Resume paid production")
		w._process_queues(20)
		w.cancel_queue(t,"building")
		check(w.get_credits(t) == cash and w.team_state[t].stats.credits_earned == 0, "Refund restores exact balance without income")
	var initial := w.get_credits(0)
	w.team_state[0].credits = 17
	w.enqueue_item(0, "power_plant")
	w._process_queues(20)
	var partial := w.get_active_queue_entry(0, "building")
	check(partial.paid == 17 and is_equal_approx(partial.progress, 17.0 / partial.cost) and w.get_credits(0) == 0, "Production stops at the paid fraction")
	w._process_queues(20)
	check(w.get_ready_building(0) == "" and partial.paid == 17, "No construction while broke")
	w.refund_credits(0, initial - 17)
	w._process_queues(20)
	check(w.get_ready_building(0) == "power_plant" and w.get_credits(0) == initial - partial.cost, "Resuming charges only the outstanding amount")
	w.cancel_queue(0, "building")
	var house := w.find_first_building(8,"outpost")
	var soldier := w.spawn_unit(0,"gi",house.position + Vector2(55,0))
	w._add_to_selection(soldier)
	w.handle_click(house.position)
	soldier._physics_process(0.1)
	check(house.team == 0 and house.passengers.size() == 1, "Click occupies civilian building")
	house.activate()
	check(house.team == 8 and house.passengers.is_empty(), "Evacuation returns building to neutral")
	var car := w.spawn_unit(0,"ifv",Vector2(515,1890))
	EntityBase.Logistics.board(w.spawn_unit(0,"engineer",car.position),car)
	check(car.is_repair_vehicle() and car.get_active_weapon().is_empty(), "Engineer changes vehicle role")
	car.trigger_deploy()
	check(not car.is_repair_vehicle() and not car.get_active_weapon().is_empty(), "Unload restores default role")
	var track := w.spawn_unit(1,"flak_track",Vector2(2000,670))
	for i in 5: EntityBase.Logistics.board(w.spawn_unit(1,"conscript",track.position),track)
	check(track.passengers.size() == 5 and not EntityBase.Logistics.accepts(track,w.get_team_units(1)[0]), "Transport capacity enforced")
	w.place_building(0,"airfield",Vector2i(6,68),true)
	for i in 4: w.enqueue_item(0,"wing")
	check(w.get_queue_size(0,"air") == 4 and not w.enqueue_item(0,"wing"), "Queued aircraft reserve the available slots")
	w._process_queues(60)
	check(w.units.back().display_name == "黑鹰战机", "Country variant used at production")
	w.place_building(0,"refinery",Vector2i(15,60),true)
	var miner: Unit = w.units.back()
	miner.position = Vector2(1200, 2100)
	miner.cargo = 100
	miner.order_return_refinery()
	miner._physics_process(0.5)
	check(miner.cargo == 0 and w.team_state[0].stats.ore_delivered == 100, "Allied miner returns cargo across the map")

func verify_catalog() -> void:
	const EXPECTED := {
		"both": {"main":"power_plant refinery barracks war_factory tech_center service dock", "defense":"wall", "none":"con_yard", "neutral":"oil hospital depot outpost airstrip", "infantry":"engineer guard_dog", "vehicle":"harvester mcv ferry cutter"},
		"allied": {"main":"airfield spy_satellite ore_purifier", "defense":"pillbox patriot prism_tower weather_controller chronosphere shroud_generator grand_cannon", "infantry":"gi spy sky_trooper tanya chrono_legion sniper phase_ranger pulse_scout", "vehicle":"ifv grizzly_tank mirage_tank prism_tank wing transport_heli aa_cruiser dolphin carrier tank_destroyer"},
		"soviet": {"main":"nuclear_reactor radar air_base cloning_center", "defense":"sentry_gun flak_cannon tesla_coil nuclear_silo iron_curtain sensor", "infantry":"conscript pla flak_trooper tesla_trooper demolition psion desolator terrorist sky_lancer arc_guard", "vehicle":"terror_drone flak_track rhino_tank type99 v3_launcher weishi hq9 j20 tesla_tank apocalypse_tank kirov submarine squid missile_ship demo_truck"}
	}
	var seen := []
	var errors := []
	for faction in EXPECTED:
		for tab in EXPECTED[faction]:
			var catalog := GameData.UNITS if tab in ["infantry", "vehicle"] else GameData.BUILDINGS
			for id in EXPECTED[faction][tab].split(" "):
				var d: Dictionary = catalog.get(id, {})
				if id in seen or d.is_empty() or d.id != id or d.tab != tab or d.faction != faction:
					errors.append(id)
					continue
				seen.append(id)
				var producer := "con_yard"
				if tab == "infantry": producer = "barracks"
				if tab == "vehicle": producer = "airfield" if id == "wing" else "war_factory"
				if id == "j20": producer = "air_base"
				if id in ["cutter", "ferry", "carrier", "submarine", "aa_cruiser", "dolphin", "squid", "missile_ship"]: producer = "dock"
				if GameData.producer_for(d) != producer: errors.append(id)
	check(errors.is_empty() and seen.size() == GameData.UNITS.size() + GameData.BUILDINGS.size(), "Exact catalog with one producer per ID %s" % [errors])
	check(GameData.COUNTRIES == {"allied":["美国", "英国", "法国", "德国", "韩国"], "soviet":["苏联", "伊拉克", "古巴", "利比亚", "中国"]}, "Ten countries mapped to their factions")

func verify_country_rosters() -> void:
	var all_items := GameData.BUILDINGS.values() + GameData.UNITS.values()
	for faction in GameData.COUNTRIES:
		for country in GameData.COUNTRIES[faction]:
			var seats := [{"country":country, "faction":faction, "side":0, "spawn":0}, {"faction":"soviet", "side":1, "spawn":1}]
			main._start_match({"map_id":"tidal_bay", "seed":2026, "seats":seats})
			var errors := []
			var starter := "gi" if faction == "allied" else "conscript"
			if country == "中国": starter = "pla"
			if not w.get_team_units(0).all(func(u): return u.entity_id == starter and u.faction == faction): errors.append("starting units")
			for d in all_items:
				if w.can_queue_item(0, d.id) != (d.id in ["power_plant", "wall"]): errors.append("start " + d.id)
			var cell := Vector2i(16, 61)
			for id in ["power_plant", "barracks", "refinery", "war_factory", "airfield" if faction == "allied" else "radar", "tech_center"]:
				w.place_building(0, id, cell, true)
				cell.x += 4
			if country == "中国": w.place_building(0, "air_base", cell, true)
			w.place_building(0, "dock", Vector2i(12,54), true)
			var shown := []
			for tab in ["main", "defense", "infantry", "vehicle", "naval", "air"]:
				if tab in ["naval", "air"]:
					hud._vehicle_buttons[tab].pressed.emit()
				else:
					hud._switch_tab(tab)
				for slot in hud._item_slots:
					if hud.active_tab == "vehicle" and GameData.production_track(slot.id) != tab: errors.append("group " + slot.id)
					if slot.id in shown or slot.btn.disabled: errors.append("slot " + slot.id)
					if slot.btn.get_child(0).texture != SpriteAtlas.get_icon(slot.id, faction, country): errors.append("icon " + slot.id)
					shown.append(slot.id)
			for d in all_items:
				var allowed: bool = not d.get("requires_plan", false) and d.tab not in ["none", "neutral"] and d.faction in ["both", faction] and d.get("country", country) == country
				if country == "中国" and d.id == "conscript": allowed = false
				if country == "中国" and d.id in ["spy", "carrier"]: allowed = true
				if allowed != (d.id in shown) or allowed != w.can_queue_item(0, d.id): errors.append("available " + d.id)
				if not allowed and w.enqueue_item(0, d.id): errors.append("bypass " + d.id)
			var ai := SkirmishAI.new()
			ai.setup(w, 0, faction, "normal")
			for i in 12:
				for id in [ai._pick_infantry(), ai._pick_vehicle()]:
					if not w.can_queue_item(0, id): errors.append("AI " + id)
			ai.free()
			var advanced := "prism_tank" if faction == "allied" else "apocalypse_tank"
			w.enqueue_item(0, advanced)
			var lab := w.find_first_building(0, "tech_center")
			var before := w.get_credits(0)
			w._process_queues(1)
			w.sell_building(lab)
			if w.get_item_queue_count(0, advanced) != 0 or w.get_credits(0) != before + lab.cost / 2: errors.append("sold lab refund")
			for d in all_items:
				if "tech_center" in d.requires and w.enqueue_item(0, d.id): errors.append("lost tech " + d.id)
			check(errors.is_empty(), "%s roster, sidebar, national restrictions and prerequisites %s" % [country, errors])

func verify_pla() -> void:
	var seats := [{"country":"中国", "faction":"soviet", "side":0, "spawn":0}, {"country":"中国", "faction":"soviet", "side":1, "spawn":1}]
	main._start_match({"map_id":"tidal_bay", "seed":2026, "seats":seats, "troops":0})
	w.place_building(0, "barracks", Vector2i(16, 61), true)
	w.place_building(1, "barracks", Vector2i(56, 15), true)
	check(w.ai_commander._pick_infantry() == "pla" and w.enqueue_item(0, "pla") and not w.enqueue_item(0, "conscript"), "China trains PLA in place of conscripts for both commanders")
	w._process_queues(10)
	check(w.count_unit_type(0, "pla") == 1 and w.units.back().display_name == "解放军", "PLA production completes from the starting barracks")
	var pos := w.battle_map.cell_to_world(Vector2i(39, 54))
	var lead := w.spawn_unit(0, "pla", pos)
	var second := w.spawn_unit(0, "pla", pos + Vector2(32, 0))
	var third := w.spawn_unit(0, "pla", pos + Vector2(0, 97))
	w.spawn_unit(1, "pla", pos + Vector2(64, 0))
	w._add_to_selection(lead)
	hud._refresh_selection_panel()
	lead._aim_and_fire_pos(pos + Vector2.RIGHT * 90, lead.get_active_weapon(), 1.0)
	check(is_equal_approx(lead._fire_cd, 0.48) and hud._selection_detail.text.contains("未生效"), "An enemy and a third soldier outside three tiles do not grant support")
	third.position.y -= 1
	hud._refresh_selection_panel()
	lead._fire_cd = 0
	lead._aim_and_fire_pos(pos + Vector2.RIGHT * 90, lead.get_active_weapon(), 1.0)
	check(is_equal_approx(lead._fire_cd, 0.36) and hud._selection_detail.text.contains("已生效"), "Three friendly soldiers at the inclusive boundary shorten actual firing intervals")
	var house := w.find_first_building(8, "outpost")
	check(EntityBase.Logistics.board(second, house) and not lead.has_squad_support(), "Garrisoning a PLA soldier removes field support")
	var strip := w.find_first_building(8, "airstrip")
	w.capture_building(strip, 0)
	strip._process(GameData.SUPPORT_COOLDOWN)
	check(w.launch_airdrop(strip, pos) and not lead.has_squad_support(), "PLA reinforcements do not count while parachuting")
	check(w.save_match() and w.load_match() and w.find_first_building(0, "outpost").passengers[0].id == "pla", "China restores its garrison and airborne reinforcements")
	var airborne := w.get_team_units(0).filter(func(u): return u.is_parachuting())
	for u in airborne: u._physics_process(2.0)
	check(airborne.size() == 4 and airborne.all(func(u): return u.entity_id == "pla" and u.has_squad_support()), "The four paratroopers support each other after landing")

func verify_pla_armor() -> void:
	var seats := [{"country":"苏联", "faction":"soviet", "side":0, "spawn":0}, {"country":"中国", "faction":"soviet", "side":1, "spawn":1}]
	main._start_match({"map_id":"ore_valley", "seed":2026, "seats":seats, "troops":0, "fog_enabled":false, "starting_credits":10000})
	w.place_building(1, "war_factory", Vector2i(56, 15), true)
	check(not w.enqueue_item(1, "type99") and not w.enqueue_item(1, "weishi"), "China needs more than a factory for its national vehicles")
	w.place_building(1, "radar", Vector2i(56, 20), true)
	check(w.ai_commander._pick_vehicle() == "type99" and w.enqueue_item(1, "type99") and not w.enqueue_item(1, "weishi"), "Radar unlocks the Type 99 first")
	w.place_building(1, "tech_center", Vector2i(61, 20), true)
	check(w.ai_commander._pick_vehicle() == "weishi" and w.enqueue_item(1, "weishi") and w.can_queue_item(1, "rhino_tank") and w.can_queue_item(1, "v3_launcher"), "The lab adds Weishi alongside the Soviet roster")
	w._process_queues(60)
	w._process_queues(60)
	check(w.count_unit_type(1, "type99") == 1 and w.count_unit_type(1, "weishi") == 1, "Both national vehicles leave the factory")
	var map := w.battle_map
	for x in range(28, 48):
		for y in range(35, 45): map.set_tile(Vector2i(x, y), GameData.TileType.GRASS)
	var start := map.cell_to_world(Vector2i(29, 36))
	var tank := w.spawn_unit(1, "type99", start)
	var goal := start + Vector2.RIGHT * 448
	var enemy := w.spawn_unit(0, "rhino_tank", start + Vector2.DOWN * 128)
	tank.order_move(goal)
	tank.issue(Unit.OrderMode.MOVE, goal + Vector2.DOWN * 64, true)
	for i in 10: tank._physics_process(0.05)
	check(tank.position.x > start.x + 32 and tank.target_pos == goal and tank.orders.size() == 1 and w.fx._projectiles.size() == 1 and w.fx._projectiles[0].target == enemy, "Type 99 fires across its route without stopping or replacing queued moves")
	w.fx._process(1.0)
	check(enemy.hp < enemy.max_hp and tank._turret_sprite.frame != tank._hull_sprite.frame, "The independent turret hits a flanking target")
	var launcher := w.spawn_unit(1, "weishi", start + Vector2.DOWN * 240)
	var center := launcher.position + Vector2.RIGHT * 320
	launcher.order_attack_ground(launcher.position + Vector2.RIGHT * 80)
	launcher._physics_process(0.05)
	check(w.fx._projectiles.is_empty(), "Weishi cannot fire inside its minimum range")
	launcher.order_attack_ground(center)
	for i in 10: launcher._physics_process(0.05)
	var impacts := {}
	for p in w.fx._projectiles: impacts[p.end] = true
	check(impacts.size() == 5 and impacts.has(center) and w.fx._projectiles.all(func(p): return p.force_fire), "Weishi force fire covers five distinct points")
	w.fx._process(0.5)
	check(w.save_match() and w.load_match() and w.fx._projectiles.size() == 5 and w.fx._projectiles.all(func(p): return impacts.has(p.end)), "All five ballistic destinations survive mid-flight restore")
	var defender := w.spawn_unit(0, "flak_track", center)
	check(w.fx.intercept(defender, defender.def_data.anti_air_weapon) and w.fx._projectiles.size() == 4, "Air defense removes one rocket per interception")
	w.fx._process(2.0)
	check(defender.hp < defender.max_hp and not w.fx.has_interceptables(), "Remaining rockets deal splash damage and clear interception state")
	launcher = w.get_team_units(1).filter(func(u): return u.entity_id == "weishi" and u.order_mode == Unit.OrderMode.ATTACK_GROUND)[0]
	launcher.order_attack(defender)
	launcher._physics_process(0.05)
	check(w.fx._projectiles.is_empty(), "Switching from force fire to a target preserves the salvo cooldown")
	launcher._fire_cd = 0
	launcher._physics_process(0.05)
	var before := defender.hp
	defender.position += Vector2.DOWN * 160
	check(w.fx._projectiles.size() == 5 and w.fx._projectiles.all(func(p): return not p.force_fire and impacts.has(p.end)), "Directed attacks use the same five ballistic impact points")
	w.fx._process(2.0)
	check(defender.hp == before, "A vehicle can evade a salvo after launch")

func verify_pla_spy_carrier() -> void:
	var seats := [{"country":"中国", "faction":"soviet", "side":0, "spawn":0}, {"country":"苏联", "faction":"soviet", "side":1, "spawn":1}]
	main._start_match({"map_id":"tidal_bay", "seed":2026, "seats":seats, "troops":0, "starting_credits":10000})
	w.place_building(0, "barracks", Vector2i(20, 61), true)
	w.place_building(0, "dock", Vector2i(12, 54), true)
	check(not w.can_queue_item(0, "spy") and not w.can_queue_item(0, "carrier"), "Chinese spies and carriers require radar and lab respectively")
	w.place_building(0, "radar", Vector2i(25, 61), true)
	check(w.enqueue_item(0, "spy") and not w.can_queue_item(0, "carrier"), "Native Chinese barracks unlock spies with radar")
	w.place_building(0, "tech_center", Vector2i(30, 61), true)
	check(w.enqueue_item(0, "carrier") and w.can_queue_item(0, "missile_ship"), "Chinese docks build both capital ships")
	w._process_queues(1.0)
	check(w.save_match() and w.load_match() and w.get_active_queue_entry(0, "infantry").faction == "soviet" and w.get_active_queue_entry(0, "naval").faction == "soviet", "Both domestic orders retain their sources across save/load")
	w._process_queues(60.0)
	var spy: Unit = w.get_team_units(0).filter(func(u): return u.entity_id == "spy")[0]
	var carrier: Unit = w.get_team_units(0).filter(func(u): return u.entity_id == "carrier")[0]
	check(spy.faction == "soviet" and carrier.faction == "soviet" and carrier._hull_sprite.texture != SpriteAtlas.get_unit_hull("carrier", "allied"), "Chinese spy and carrier use their own faction's livery")
	var soldier := w.spawn_unit(1, "conscript", spy.position + Vector2.RIGHT * 80)
	spy.order_attack(soldier)
	var ship := w.spawn_unit(1, "missile_ship", carrier.position + Vector2.RIGHT * 200)
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	check(w.fx.planes.size() == 3 and w.save_match() and w.load_match(), "Chinese carrier launches a three-plane strike and saves it in flight")
	spy = w.get_team_units(0).filter(func(u): return u.entity_id == "spy")[0]
	ship = w.get_team_units(1).filter(func(u): return u.entity_id == "missile_ship")[0]
	var lab := w.place_building(1, "tech_center", Vector2i(54, 19), true)
	check(spy.disguise.id == "conscript" and spy.can_target(lab), "Disguised Chinese spy can infiltrate enemy labs")
	w.production.infiltrate(spy, lab)
	w.fx._process(2.0)
	check(w.can_queue_item(0, GameData.LAB_BLUEPRINTS.soviet.soviet) and ship.hp < ship.max_hp and w.fx.planes.size() == 3, "Infiltration grants the Soviet blueprint and the restored strike hits before recovery")

func verify_pla_air() -> void:
	var seats := [{"country":"美国", "faction":"allied", "side":0, "spawn":0}, {"country":"中国", "faction":"soviet", "side":1, "spawn":1}]
	main._start_match({"map_id":"ore_valley", "seed":2026, "seats":seats, "troops":0, "fog_enabled":false, "starting_credits":20000})
	w.place_building(1, "war_factory", Vector2i(56, 15), true)
	check(not w.can_queue_item(1, "air_base") and not w.can_queue_item(1, "hq9"), "Radar gates Chinese air defenses and air base")
	w.place_building(1, "radar", Vector2i(56, 20), true)
	var jet_target := w.spawn_unit(0, "transport_heli", Vector2(1056, 1100))
	w.ai_commander._contacts.assign([jet_target])
	check(w.ai_commander._pick_vehicle() == "hq9" and w.enqueue_item(1, "hq9") and w.can_queue_item(1, "air_base"), "China counters aircraft with mobile HQ-9")
	w._process_queues(60)
	var hq: Unit = w.units.back()
	var truck := w.spawn_unit(0, "harvester", hq.position + Vector2.DOWN * 300)
	jet_target.position = hq.position + Vector2.DOWN * 340
	check(hq.entity_id == "hq9" and hq.can_target(jet_target) and not hq.can_target(truck), "HQ-9 only engages airborne targets")
	hq.order_attack(jet_target)
	for i in 8: hq._physics_process(0.05)
	w.fx._process(1.0)
	check(jet_target.hp < jet_target.max_hp, "HQ-9 hits aircraft beyond ten tiles")
	w.fx.spawn_projectile(truck.position, hq, hq.position, GameData.UNITS.v3_launcher.weapon, 0, 100, truck)
	hq._physics_process(0.05)
	check(w.fx.has_interceptables(), "Interception shares the launcher's reload")
	hq._physics_process(1.2)
	check(not w.fx.has_interceptables(), "HQ-9 intercepts incoming missiles at long range")
	var base := w.place_building(1, "air_base", Vector2i(48, 32), true)
	check(not w.can_queue_item(1, "j20") and not base.offers_drop(), "Chinese air base needs a lab for fighters and does not grant American drops")
	w.place_building(1, "tech_center", Vector2i(61, 20), true)
	w.place_building(1, "nuclear_reactor", Vector2i(61, 24), true)
	var foreign := w.place_building(0, "airfield", Vector2i(52, 32), true)
	w.capture_building(foreign, 1)
	check(w.enqueue_item(1, "j20", true) and w.get_item_queue_count(1, "j20") == 4 and not w.enqueue_item(1, "j20") and w.enqueue_item(1, "wing"), "Captured Allied slots remain separate from four Chinese slots")
	w._process_queues(60)
	var jet: Unit = w.units.back()
	check(jet.landed and jet.airfield == base and jet.position == jet.parking_position(), "J-20 remains parked at its own base")
	var target := w.place_building(0, "power_plant", Vector2i(31, 32), true)
	jet.order_attack(target)
	jet._physics_process(0.1)
	check(jet.is_air and jet.cloaked and jet.hidden_from(0) and not jet.visible and not jet.hidden_from(1), "Outbound fighter is hidden from enemy vision")
	check(w.save_match() and w.load_match(), "Stealth sortie saves and loads")
	jet = w.get_team_units(1).filter(func(u): return u.entity_id == "j20")[0]
	target = w.find_first_building(0, "power_plant")
	var detector := w.spawn_unit(0, "ifv", jet.position + Vector2.DOWN * 90)
	check(jet.cloaked and jet.airfield.entity_id == "air_base" and detector.can_target(jet), "Close defenders can reveal and target the restored fighter")
	for i in 50:
		jet._physics_process(0.05)
		if jet.returning: break
	check(jet.returning and not jet.cloaked and jet.visible and jet.orders.size() == 1, "Firing reveals the fighter and schedules another sortie")
	w.fx._process(1.0)
	check(target.hp < target.max_hp, "The precision missile hits the selected ground target")
	for i in 50:
		jet._physics_process(0.05)
		if jet.landed: break
	w.team_state[1].blackout = 5.0
	var fuel := jet.fuel
	jet._physics_process(1.0)
	check(jet.landed and jet.fuel == fuel and not jet.ready_for_orders(), "Blackout pauses J-20 refueling")
	w.team_state[1].blackout = 0.0
	jet._physics_process(4.0)
	jet._physics_process(0.1)
	check(jet.cloaked and jet.trigger_deploy() and jet.returning and not jet.cloaked, "Rearmed J-20 cloaks again and manual recall reveals it")
	w.sell_building(jet.airfield)
	jet._physics_process(0.05)
	check(jet.airfield == null and w.get_item_queue_count(1, "j20") == 0 and w.get_item_queue_count(1, "wing") == 1, "Loss of air base cancels only J-20 orders and cannot divert to Allied slots")

func verify_national_support() -> void:
	var seats := [{"country":"美国", "faction":"allied", "side":0, "spawn":0}, {"country":"英国", "faction":"allied", "side":1, "spawn":1}]
	main._start_match({"map_id":"split_coast", "seed":2026, "seats":seats})
	var first := w.place_building(0, "airfield", Vector2i(16, 61), true)
	var second := w.place_building(0, "airfield", Vector2i(20, 61), true)
	var foreign := w.place_building(1, "airfield", Vector2i(24, 61), true)
	var strip := w.find_first_building(GameData.Team.NEUTRAL, "airstrip")
	w.capture_building(strip, 0)
	strip._process(GameData.SUPPORT_COOLDOWN)
	w._process_superweapons(GameData.SUPPORT_COOLDOWN)
	check(not first.drop_ready() and strip.drop_ready() and not foreign.offers_drop(), "Low power pauses national support only")
	for i in 3: w.place_building(0, "power_plant", Vector2i(28 + i * 3, 61), true)
	w._process_superweapons(GameData.SUPPORT_COOLDOWN)
	var target := w.battle_map.cell_to_world(Vector2i(39, 54))
	check(first.drop_ready() and second.drop_ready() and w.launch_airdrop(first, target), "Powered airfields offer a national drop")
	check(not w.launch_airdrop(second, target) and strip.drop_ready(), "National cooldown shared across airfields and separate from neutral strip")
	w._process_superweapons(5.0)
	check(w.save_match() and w.load_match() and is_equal_approx(w.find_first_building(0, "airfield").drop_remaining(), GameData.SUPPORT_COOLDOWN - 5.0) and w.find_first_building(0, "airstrip").drop_ready(), "National and captured airstrip timers stay independent after loading")
