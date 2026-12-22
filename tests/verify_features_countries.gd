extends "res://tests/lib/feature_test_base.gd"

func run_suite() -> void:
	verify_standard_rules()
	verify_catalog()
	verify_country_rosters()
	verify_china_visuals()
	verify_spy_origin()
	verify_pla()
	verify_grand_cannon()
	verify_pla_specialists()
	verify_pla_armor()
	verify_pla_air()
	verify_china_bomber()
	verify_pla_spy_carrier()
	verify_china_technology()
	verify_china_support()
	verify_hainan()
	verify_uavs()
	verify_national_support()
	verify_blueprints()

func verify_uavs() -> void:
	for id in GameData.UAVS:
		var def: Dictionary = GameData.UNITS[id]
		main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":def.faction, "troops":0, "fog_enabled":false})
		w.place_building(0, "war_factory", Vector2i(20, 61), true)
		check(not w.enqueue_item(0, id), "UAV needs its own technology " + id)
		w.place_building(0, "joint_command" if id == "wing_loong" else "tech_center", Vector2i(24, 61), true)
		check(w.enqueue_item(0, id) and w.get_queue_size(0, "air") == 1, "UAV enters air queue " + id)
		w._process_queues(60)
		var drone: Unit = w.units.back()
		var victim := w.spawn_unit(1, "rhino_tank", drone.position + Vector2.RIGHT * 150)
		var aa := w.spawn_unit(1, "flak_track", victim.position + Vector2.DOWN * 50)
		check(drone.entity_id == id and drone.is_air and drone.airfield == null and not victim.can_target(drone) and aa.can_target(drone), "UAV is airborne and vulnerable to anti-air fire " + id)
		drone.order_attack(victim)
		for i in 10: drone._physics_process(0.05)
		w.fx._process(1.0)
		check(victim.hp < victim.max_hp and not drone.returning and w.save_match() and w.load_match() and w.count_unit_type(0, id) == 1, "UAV attacks, stays airborne and survives reload " + id)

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
	check(w.enqueue_item(0,"wing") and w.get_queue_size(0,"air") == 5, "A fifth Black Eagle can wait for a free pad")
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
		"allied": {"main":"airfield spy_satellite ore_purifier", "defense":"pillbox patriot prism_tower weather_controller chronosphere shroud_generator grand_cannon", "infantry":"gi spy sky_trooper tanya chrono_legion sniper phase_ranger pulse_scout", "vehicle":"mq9 ifv grizzly_tank mirage_tank prism_tank wing transport_heli aa_cruiser dolphin carrier tank_destroyer"},
		"china": {"main":"joint_command air_base", "defense":"guard_post missile_battery df5c", "infantry":"pla pathfinder pla_at pla_marine pla_marksman", "vehicle":"type99 type08 type11 weishi hq9 j20 wing_loong hainan type022 type055 h6k"},
		"soviet": {"main":"nuclear_reactor radar cloning_center", "defense":"sentry_gun flak_cannon tesla_coil nuclear_silo iron_curtain sensor", "infantry":"conscript flak_trooper tesla_trooper demolition psion desolator terrorist sky_lancer arc_guard", "vehicle":"terror_drone flak_track rhino_tank okhotnik v3_launcher tesla_tank apocalypse_tank kirov submarine squid missile_ship demo_truck"}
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
				if id in ["cutter", "ferry", "carrier", "hainan", "type022", "type055", "submarine", "aa_cruiser", "dolphin", "squid", "missile_ship"]: producer = "dock"
				if GameData.producer_for(d) != producer: errors.append(id)
	check(errors.is_empty() and seen.size() == GameData.UNITS.size() + GameData.BUILDINGS.size(), "Exact catalog with one producer per ID %s" % [errors])
	for catalog in [GameData.UNITS, GameData.BUILDINGS]:
		var ranges := {}
		for item in catalog.values():
			if not item.has("weapon"): continue
			if item.weapon.range in ranges: errors.append([ranges[item.weapon.range], item.id])
			ranges[item.weapon.range] = item.id
	check(errors.is_empty(), "Distinct main weapon ranges within units and within defenses %s" % [errors])
	check(GameData.COUNTRIES == {"allied":["美国", "英国", "法国", "德国", "韩国"], "soviet":["俄罗斯", "伊拉克", "古巴", "利比亚"], "china":["中国"]}, "Ten countries mapped to their factions")

func verify_china_visuals() -> void:
	var missing := []
	for item in GameData.BUILDINGS.values() + GameData.UNITS.values():
		if item.tab == "neutral" or GameData.producer_faction(item, "中国") not in ["china", "both"]: continue
		var key := SpriteAtlas.portrait_key(item.id, "china")
		if not SpriteAtlas.has_portrait(key) or not SpriteAtlas.portrait_image(key).get_used_rect().has_area():
			missing.append(item.id)
	check(missing.is_empty(), "Every native Chinese design has a portrait %s" % [missing])
	var shared := []
	for id in ["engineer", "guard_dog", "spy", "harvester", "mcv", "ferry", "cutter", "submarine", "carrier", "transport_heli"]:
		var china := SpriteAtlas.get_unit_hull(id, "china").get_image()
		var origin: String = GameData.UNITS[id].faction
		for side in (["allied", "soviet"] if origin == "both" else [origin]):
			var other := SpriteAtlas.get_unit_hull(id, side).get_image()
			if china.get_size() == other.get_size():
				var a := BitMap.new()
				var b := BitMap.new()
				a.create_from_image_alpha(china)
				b.create_from_image_alpha(other)
				if a.convert_to_image().get_data() == b.convert_to_image().get_data(): shared.append(id)
	check(shared.is_empty(), "Chinese variants have independent silhouettes %s" % [shared])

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
			for id in ["power_plant", "barracks", "refinery", "war_factory", GameData.FACTIONS[faction].radar, "tech_center"]:
				w.place_building(0, id, cell, true)
				cell.x += 4
			if country == "中国": w.place_building(0, "air_base", cell, true)
			w.place_building(0, "dock", Vector2i(12,52), true)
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
					if slot.id == "carrier":
						slot.btn.mouse_entered.emit()
						if not hud._tooltip_label.text.contains("60.00" if country == "中国" else "55.47"): errors.append("carrier range")
						if not hud._tooltip_label.text.contains("1.63 格/秒" if country == "中国" else "1.50 格/秒"): errors.append("carrier speed")
						slot.btn.mouse_exited.emit()
					shown.append(slot.id)
			for d in all_items:
				var allowed: bool = not d.get("requires_plan", false) and d.tab not in ["none", "neutral"] and d.faction in ["both", faction] and d.get("country", country) == country
				if country == "中国" and d.id in ["spy", "carrier", "submarine", "transport_heli", "spy_satellite", "nuclear_reactor"]: allowed = true
				if allowed != (d.id in shown) or allowed != w.can_queue_item(0, d.id): errors.append("available " + d.id)
				if not allowed and w.enqueue_item(0, d.id): errors.append("bypass " + d.id)
			var ai := SkirmishAI.new()
			ai.setup(w, 0, faction, "normal")
			for i in 12:
				for id in [ai._pick_infantry(), ai._pick_vehicle()]:
					if not w.can_queue_item(0, id): errors.append("AI " + id)
			ai.free()
			var advanced: String = {"allied":"prism_tank", "soviet":"apocalypse_tank", "china":"weishi"}[faction]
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
	var seats := [{"country":"中国", "faction":"china", "side":0, "spawn":0}, {"country":"中国", "faction":"china", "side":1, "spawn":1}]
	main._start_match({"map_id":"tidal_bay", "seed":2026, "seats":seats, "troops":0})
	w.place_building(0, "barracks", Vector2i(16, 61), true)
	w.place_building(1, "barracks", Vector2i(56, 15), true)
	check(w.ai_commander._pick_infantry() == "pla" and w.enqueue_item(0, "pla") and not w.enqueue_item(0, "conscript"), "China trains PLA in place of conscripts for both commanders")
	w._process_queues(10)
	check(w.count_unit_type(0, "pla") == 1 and w.units.back().display_name == "解放军", "PLA production completes from the starting barracks")
	var pos := w.battle_map.cell_to_world(Vector2i(39, 54))
	var lead := w.spawn_unit(0, "pla", pos)
	var best_hp := 0
	var best_dps := 0.0
	for other in GameData.UNITS.values():
		if other.tab != "infantry" or other.id == "pla": continue
		best_hp = maxi(best_hp, roundi(other.hp * GameData.HEALTH_SCALE))
		if other.has("weapon"): best_dps = maxf(best_dps, float(other.weapon.damage) / other.weapon.cooldown)
	var gun := lead.get_active_weapon()
	check(lead.max_hp >= 3 * best_hp and gun.damage / gun.cooldown >= 3 * best_dps, "PLA triples the highest other infantry health and base DPS without support")
	check(GameData.faction_item(GameData.UNITS.harvester, "china", "中国").weapon.damage == GameData.UNITS.conscript.weapon.damage, "PLA firepower does not transfer to harvesters")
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

func verify_pla_specialists() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "player_faction":"china", "fog_enabled":false})
	var beach := w.battle_map.cell_to_world(Vector2i(35, 60))
	var sea := w.battle_map.cell_to_world(Vector2i(35, 42))
	var marine := w.spawn_unit(0, "pla_marine", beach)
	marine.order_move(sea)
	for step in 320:
		marine._physics_process(0.05)
		if marine.position.distance_to(sea) < 10: break
	var ship := w.spawn_unit(1, "cutter", sea + Vector2.RIGHT * 100)
	check(marine.swimming() and marine.position.distance_to(sea) < 10 and not marine.uses_c4(ship), "Marines swim offshore without gaining demolition charges")
	var jet := w.spawn_unit(1, "kirov", sea)
	var tank := w.spawn_unit(1, "rhino_tank", beach)
	var soldier := w.spawn_unit(1, "conscript", beach)
	var boat := w.spawn_unit(0, "type022", sea)
	var escort := w.spawn_unit(0, "type055", sea)
	check(boat.can_target(ship) and not boat.can_target(jet) and not boat.can_target(tank), "Type 022 engages surface vessels only among units")
	check(escort.can_target(tank) and escort.can_target(jet) and escort.get_active_weapon(jet).air_only, "Type 055 switches from shore bombardment to air defense")
	var gunner := w.spawn_unit(0, "pla_at", beach)
	var marksman := w.spawn_unit(0, "pla_marksman", beach)
	check(gunner.can_target(tank) and not gunner.can_target(soldier) and marksman.can_target(soldier) and not marksman.can_target(tank), "Chinese infantry specialists respect their target classes")
	var assault := w.spawn_unit(0, "type11", beach)
	check(assault.can_target(w.find_first_building(1, "con_yard")) and not assault.can_target(jet), "Type 11 assaults buildings with its ground cannon")

func verify_pla_armor() -> void:
	var seats := [{"country":"俄罗斯", "faction":"soviet", "side":0, "spawn":0}, {"country":"中国", "faction":"china", "side":1, "spawn":1}]
	main._start_match({"map_id":"ore_valley", "seed":2026, "seats":seats, "troops":0, "fog_enabled":false, "starting_credits":10000})
	w.place_building(1, "war_factory", Vector2i(56, 15), true)
	check(w.can_queue_item(1, "type99") and not w.enqueue_item(1, "weishi"), "Chinese factories provide early armor before command upgrades")
	w.place_building(1, "joint_command", Vector2i(56, 20), true)
	check(w.ai_commander._pick_vehicle() == "type99" and w.enqueue_item(1, "type99") and not w.enqueue_item(1, "weishi"), "The AI builds a Type 99 first")
	w.place_building(1, "tech_center", Vector2i(61, 20), true)
	check(w.ai_commander._pick_vehicle() == "weishi" and w.enqueue_item(1, "weishi") and not w.can_queue_item(1, "rhino_tank") and not w.can_queue_item(1, "v3_launcher"), "China develops its own armor and artillery")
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

func verify_china_support() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "player_faction":"china", "troops":0, "fog_enabled":false, "starting_credits":10000})
	check(GameData.UNITS.type99.name == "99式坦克" and not w.can_queue_item(0, "df5c"), "Type 99 display name and Chinese strategic technology gate")
	var base := w.place_building(0, "air_base", Vector2i(16, 61), true)
	var second := w.place_building(0, "air_base", Vector2i(20, 61), true)
	w.place_building(0, "tech_center", Vector2i(24, 61), true)
	w.place_building(0, "df5c", Vector2i(28, 61), true)
	w._process_superweapons(GameData.SUPERWEAPON_COOLDOWN)
	check(not base.drop_ready() and not w.power_ready(0, "df5c"), "Blackout pauses Y-20 and DF-5C")
	w.place_building(0, "nuclear_reactor", Vector2i(32, 61), true)
	check(w.can_queue_item(0, "df5c") and not w.can_queue_item(0, "nuclear_silo"), "Chinese lab unlocks its own strategic missile")
	w._process_superweapons(GameData.SUPPORT_COOLDOWN)
	base.activate()
	var target := w.battle_map.cell_to_world(Vector2i(39, 54))
	check(w.cursor_mode == BattleWorld.CursorMode.AIRDROP and w.launch_airdrop(base, target) and not second.drop_ready(), "Y-20 launches from Chinese bases with one national cooldown")
	var squad := w.get_team_units(0).filter(func(u): return u.is_parachuting())
	check(squad.size() == 4 and squad.all(func(u): return u.entity_id == "pla" and u.vet_rank == 0) and w.fx._airlifts.size() == 1, "Y-20 carries four PLA infantry without US veterancy")
	w.set_cursor_mode(BattleWorld.CursorMode.NORMAL)
	check(w.save_match() and w.load_match() and w.team_state[0].power_timers.df5c == GameData.SUPERWEAPON_COOLDOWN - GameData.SUPPORT_COOLDOWN and not w.find_first_building(0, "air_base").drop_ready(), "Chinese strategic and airlift cooldowns survive save and load")
	w._process_superweapons(GameData.SUPERWEAPON_COOLDOWN)
	w.select_power("df5c")
	check(w.selected_power == "df5c" and w.fire_power(0, "df5c", target) and w.fx._nukes.size() == 1 and not w.power_ready(0, "df5c"), "DF-5C launches a nuclear strike and consumes its charge")
	var destroyer := w.spawn_unit(0, "type055", target)
	var attacker := w.spawn_unit(1, "missile_ship", target + Vector2.RIGHT * 260)
	w.fire_weapon(attacker, destroyer, attacker.get_active_weapon(), attacker.position)
	destroyer._physics_process(0.05)
	check(w.fx._projectiles.size() == 1 and w.fx._beams.back().color == Color("39eaff") and destroyer._fire_cd > 0.0, "Type 055 laser intercepts one incoming missile per cycle")

func verify_china_technology() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":"china", "starting_credits":10000})
	w.place_building(0, "dock", Vector2i(12, 52), true)
	check(not w.can_queue_item(0, "spy_satellite") and not w.can_queue_item(0, "nuclear_reactor"), "Chinese strategic buildings require radar")
	w.place_building(0, "joint_command", Vector2i(25, 61), true)
	check(w.enqueue_item(0, "nuclear_reactor") and w.enqueue_item(0, "submarine"), "China can order nuclear power and an attack submarine")
	w._process_queues(60)
	check(w.save_match() and w.load_match(), "Chinese ready reactor and submarine survive save/load")
	var sub := w.get_team_units(0).filter(func(u): return u.entity_id == "submarine")[0] as Unit
	check(sub.display_name == "攻击型核潜艇" and sub._is_submerged and sub.sight_range == 10 and sub.move_speed > GameData.UNITS.submarine.speed, "China deploys a distinct nuclear attack submarine")
	var yard := w.find_first_building(0, "con_yard")
	var site := w.battle_map.nearest_buildable(yard.grid_origin + Vector2i(4, 0), Vector2i(3, 2), 4, {})
	var reactor := w.place_building(0, "nuclear_reactor", site)
	check(reactor != null and reactor.display_name == "核电厂" and reactor.power_delta == 10 * GameData.BUILDINGS.power_plant.power, "Chinese reactor supplies ten times the power of a standard plant")
	check(w.enqueue_item(0, "spy_satellite"), "China can order the satellite")
	w._process_queues(60)
	site = w.battle_map.nearest_buildable(yard.grid_origin + Vector2i(0, -4), Vector2i(2, 2), 4, {})
	var satellite := w.place_building(0, "spy_satellite", site)
	var enemy := w.find_first_building(1, "con_yard")
	check(satellite != null and satellite.is_powered() and w.fog_of_war.is_world_visible(enemy.position), "Powered Chinese satellite reveals the enemy base")

func verify_pla_spy_carrier() -> void:
	var seats := [{"country":"中国", "faction":"china", "side":0, "spawn":0}, {"country":"俄罗斯", "faction":"soviet", "side":1, "spawn":1}]
	main._start_match({"map_id":"tidal_bay", "seed":2026, "seats":seats, "troops":0, "starting_credits":10000})
	w.place_building(0, "barracks", Vector2i(20, 61), true)
	w.place_building(0, "dock", Vector2i(12, 52), true)
	check(not w.can_queue_item(0, "spy") and not w.can_queue_item(0, "carrier"), "Chinese spies and carriers require radar and lab respectively")
	w.place_building(0, "joint_command", Vector2i(25, 61), true)
	check(w.enqueue_item(0, "spy") and not w.can_queue_item(0, "carrier"), "Native Chinese barracks unlock spies with radar")
	w.place_building(0, "tech_center", Vector2i(30, 61), true)
	check(w.enqueue_item(0, "carrier") and not w.can_queue_item(0, "missile_ship"), "Chinese docks build their own carriers")
	w._process_queues(1.0)
	check(w.save_match() and w.load_match() and w.get_active_queue_entry(0, "infantry").faction == "china" and w.get_active_queue_entry(0, "naval").faction == "china", "Both domestic orders retain their sources across save/load")
	w._process_queues(60.0)
	var spy: Unit = w.get_team_units(0).filter(func(u): return u.entity_id == "spy")[0]
	var carrier: Unit = w.get_team_units(0).filter(func(u): return u.entity_id == "carrier")[0]
	check(spy.faction == "china" and carrier.faction == "china" and carrier._hull_sprite.texture != SpriteAtlas.get_unit_hull("carrier", "allied"), "Chinese spy and carrier use their own faction's livery")
	check(carrier.display_name == "福建舰" and SpriteAtlas.portrait_image("china_carrier").get_width() >= 1024, "Chinese carrier uses the full Fujian portrait")
	var soldier := w.spawn_unit(1, "conscript", spy.position + Vector2.RIGHT * 80)
	spy.order_attack(soldier)
	var ship := w.spawn_unit(1, "missile_ship", carrier.position + Vector2.RIGHT * 200)
	w.fire_weapon(carrier, ship, carrier.get_active_weapon(), carrier.position)
	check(w.fx.planes.size() == 3 and w.save_match() and w.load_match(), "Fujian launches three J-35s and saves them in flight")
	check(w.fx.planes.size() == 3 and w.fx.planes.all(func(p): return p.jet == SpriteAtlas.get_unit_hull("j35", "china") and p.carrier._deck_count == 0), "Restored Fujian has three airborne J-35s and an empty deck")
	var jet := w.fx.planes[0]
	var aa := w.spawn_unit(1, "flak_track", jet.position + Vector2.RIGHT * 150)
	check(jet.hidden_from(1) and not jet.hidden_from(0) and not w.fx.intercept(aa, aa.def_data.anti_air_weapon), "Outbound J-35s evade distant interception")
	var detector := w.spawn_unit(1, "conscript", jet.position + Vector2.RIGHT * 50)
	check(not jet.hidden_from(1) and w.fx.intercept(aa, aa.def_data.anti_air_weapon), "Nearby enemies reveal J-35s to air defense")
	w._remove_entity(detector)
	spy = w.get_team_units(0).filter(func(u): return u.entity_id == "spy")[0]
	ship = w.get_team_units(1).filter(func(u): return u.entity_id == "missile_ship")[0]
	var lab := w.place_building(1, "tech_center", Vector2i(54, 19), true)
	check(spy.disguise.id == "conscript" and spy.can_target(lab), "Disguised Chinese spy can infiltrate enemy labs")
	w.production.infiltrate(spy, lab)
	w.fx._process(2.0)
	check(w.can_queue_item(0, GameData.LAB_BLUEPRINTS.china.soviet) and ship.hp < ship.max_hp and jet.returning and not jet.hidden_from(1), "Infiltration grants the Russian blueprint and returning J-35s are visible")

func verify_hainan() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":"china", "troops":0})
	w.place_building(0, "dock", Vector2i(12, 52), true)
	check(not w.can_queue_item(0, "hainan"), "Hainan requires joint command")
	w.place_building(0, "joint_command", Vector2i(25, 61), true)
	check(w.enqueue_item(0, "hainan") and not w.can_queue_item(0, "carrier"), "Hainan unlocks before Fujian")
	w._process_queues(60.0)
	var host: Unit = w.get_team_units(0).filter(func(u): return u.entity_id == "hainan")[0]
	check(not host.amphibious() and SpriteAtlas.portrait_image("hainan").get_width() >= 1024, "Hainan has its own full portrait and stays afloat")
	var map := w.battle_map
	var cell := Vector2i(40, 41)
	for d in BattleMap.CARDINALS: map.set_tile(cell + d, GameData.TileType.WATER)
	map.set_tile(cell, GameData.TileType.WATER)
	host.position = map.cell_to_world(cell)
	for id in ["pla", "type99"]:
		check(EntityBase.Logistics.board(w.spawn_unit(0, id, host.position), host), "Hainan embarks " + id)
	check(not host.trigger_deploy() and host.passengers.size() == 2, "Open sea prevents disembarkation")
	var enemy := w.spawn_unit(1, "cutter", host.position + Vector2.RIGHT * 160)
	w.fire_weapon(host, enemy, host.get_active_weapon(), host.position)
	check(w.fx.planes.size() == 2 and w.save_match() and w.load_match(), "Hainan saves both helicopters and its passengers")
	host = w.get_team_units(0).filter(func(u): return u.entity_id == "hainan")[0]
	check(w.fx.planes.size() == 2 and w.fx.planes.all(func(p): return p.carrier == host and p.jet == SpriteAtlas.get_unit_hull("z18", "china") and p.rotor != null and not p.stealth), "Both restored Z-18s use Hainan as their home ship")
	host.order_stop()
	check(w.fx.sortie_phase(host) == "air_return", "Stop recalls both helicopters")
	for i in [1, 2]: map.set_tile(cell + Vector2i.RIGHT * i, GameData.TileType.GRASS)
	check(host.trigger_deploy() and host.passengers.is_empty() and w.count_unit_type(0, "type99") == 1, "Hainan lands infantry and armor on a connected beach")
	w._remove_entity(host)
	check(w.fx.planes.is_empty(), "Losing Hainan removes its air wing")

func verify_china_bomber() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":"china", "troops":0, "starting_credits":10000})
	w.place_building(0, "war_factory", Vector2i(20, 61), true)
	check(not w.can_queue_item(0, "h6k"), "H-6K requires a combat lab")
	w.place_building(0, "tech_center", Vector2i(24, 61), true)
	check(not w.can_queue_item(0, "kirov") and w.enqueue_item(0, "h6k") and w.get_active_queue_entry(0, "air").faction == "china", "Chinese factory queues an H-6K without an air base")
	w._process_queues(60)
	var bomber_unit: Unit = w.units.back()
	check(bomber_unit.entity_id == "h6k" and bomber_unit.is_air and bomber_unit.faction == "china" and bomber_unit.get_active_weapon().proj_type == "bomb", "China produces a heavy bomber with high explosive bombs")
	w.spawn_unit(0, "kirov", bomber_unit.position + Vector2.RIGHT * 128, "soviet")
	check(w.save_match() and w.load_match() and w.get_team_units(0).map(func(u): return u.faction) == ["china", "soviet"], "H-6K and captured-factory Kirov retain their origins on reload")
	w.enqueue_item(0, "h6k")
	w._process_queues(1.0)
	w.save_match()
	var old: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	old.version = 10
	old.units[0].id = "kirov"
	var order: Dictionary = old.team_state["0"].queues.air[0]
	order.id = "kirov"
	var file := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(old))
	file.close()
	check(w.load_match() and w.get_team_units(0).map(func(u): return u.entity_id) == ["h6k", "kirov"], "Version 10 migrates only Chinese bombers")
	var restored := w.get_active_queue_entry(0, "air")
	check(restored.id == "h6k" and restored.paid == order.paid, "Version 10 retains the paid Chinese bomber order")
	var target := w.get_team_buildings(1)[0]
	for bomber in w.get_team_units(0):
		bomber.position = target.position + Vector2.LEFT * 48
		var before := target.hp
		w.fire_weapon(bomber, target, bomber.get_active_weapon(), bomber.position)
		w.fx._process(1.0)
		check(is_equal_approx(before - target.hp, 400.0 * GameData.get_damage_multiplier("siege", target.armor_type)), "%s bomber deals full bomb damage on a direct hit" % bomber.faction)

func verify_pla_air() -> void:
	var seats := [{"country":"美国", "faction":"allied", "side":0, "spawn":0}, {"country":"中国", "faction":"china", "side":1, "spawn":1}]
	main._start_match({"map_id":"ore_valley", "seed":2026, "seats":seats, "troops":0, "fog_enabled":false, "starting_credits":20000})
	w.place_building(1, "war_factory", Vector2i(56, 15), true)
	check(not w.can_queue_item(1, "air_base") and not w.can_queue_item(1, "hq9"), "Radar gates Chinese air defenses and air base")
	w.place_building(1, "joint_command", Vector2i(56, 20), true)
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
	check(w.fx._interceptables[0].has("interceptor"), "HQ-9 launches at an incoming missile after reloading")
	for tick in 12: w.fx._update_projectiles(0.05)
	check(not w.fx.has_interceptables() and hq.hp == hq.max_hp, "HQ-9 intercepts incoming missiles at long range")
	var base := w.place_building(1, "air_base", Vector2i(48, 32), true)
	check(not w.can_queue_item(1, "j20") and base.offers_drop(), "Chinese air base offers Y-20 drops before the lab unlocks fighters")
	w.place_building(1, "tech_center", Vector2i(61, 20), true)
	for i in 3: w.place_building(1, "power_plant", Vector2i(61 + 3 * i, 24), true)
	var foreign := w.place_building(0, "airfield", Vector2i(52, 32), true)
	w.capture_building(foreign, 1)
	check(not foreign.offers_drop(), "A captured US base cannot deploy veterans or a Y-20 for China")
	check(w.enqueue_item(1, "j20", true) and w.get_item_queue_count(1, "j20") == 5 and w.enqueue_item(1, "wing"), "Chinese and captured Allied aircraft share an uncapped queue")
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
	var squad := w.get_team_units(0).filter(func(u): return u.is_parachuting())
	check(squad.size() == 4 and squad.all(func(u): return u.vet_rank == 1), "US airfields deploy four veteran riflemen")
	check(not w.launch_airdrop(second, target) and strip.drop_ready(), "National cooldown shared across airfields and separate from neutral strip")
	w._process_superweapons(5.0)
	check(w.save_match() and w.load_match() and is_equal_approx(w.find_first_building(0, "airfield").drop_remaining(), GameData.SUPPORT_COOLDOWN - 5.0) and w.find_first_building(0, "airstrip").drop_ready(), "National and captured airstrip timers stay independent after loading")

func verify_grand_cannon() -> void:
	var seats := [{"country":"法国", "faction":"allied", "side":0, "spawn":0}, {"faction":"soviet", "side":1, "spawn":1}]
	main._start_match({"map_id":"ore_valley", "seed":2026, "seats":seats, "troops":0, "fog_enabled":false})
	w.place_building(0, "power_plant", Vector2i(24, 40), true)
	var gun := w.place_building(0, "grand_cannon", Vector2i(28, 40), true)
	w.camera.jump_to(gun.position)
	var victim := w.spawn_unit(1, "rhino_tank", gun.position + Vector2.RIGHT * 480)
	var neighbor := w.spawn_unit(1, "rhino_tank", victim.position + Vector2.DOWN * 72)
	var near := w.spawn_unit(1, "rhino_tank", gun.position + Vector2.RIGHT * 72)
	gun._process_defense_weapon(1.0)
	check(gun.max_hp == 2000 and w.fx._projectiles.size() == 1 and w.fx._explosions.any(func(e): return e.shock), "Grand cannon fires a heavy round at fifteen tiles")
	w.fx._update_projectiles(1.5)
	check(victim.hp < victim.max_hp and neighbor.hp < neighbor.max_hp and near.hp == near.max_hp, "Cannon damages clustered armor and cannot pick the point-blank tank")
