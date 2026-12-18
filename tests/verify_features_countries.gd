extends "res://tests/lib/feature_test_base.gd"

func run_suite() -> void:
	verify_standard_rules()
	verify_catalog()
	verify_country_rosters()
	verify_national_support()
	verify_blueprints()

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
		"both": {"main":"power_plant refinery barracks war_factory tech_center service dock", "defense":"wall", "none":"con_yard", "neutral":"oil hospital depot outpost airstrip", "infantry":"engineer guard_dog spy", "vehicle":"harvester mcv ferry cutter"},
		"allied": {"main":"airfield spy_satellite ore_purifier", "defense":"pillbox patriot prism_tower weather_controller chronosphere shroud_generator grand_cannon", "infantry":"gi sky_trooper tanya chrono_legion sniper phase_ranger pulse_scout", "vehicle":"ifv grizzly_tank mirage_tank prism_tank wing transport_heli aa_cruiser dolphin carrier tank_destroyer"},
		"soviet": {"main":"nuclear_reactor radar cloning_center", "defense":"sentry_gun flak_cannon tesla_coil nuclear_silo iron_curtain sensor", "infantry":"conscript flak_trooper tesla_trooper demolition psion desolator terrorist sky_lancer arc_guard", "vehicle":"terror_drone flak_track rhino_tank v3_launcher tesla_tank apocalypse_tank kirov submarine squid missile_ship demo_truck"}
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
				if id in ["cutter", "ferry", "carrier", "submarine", "aa_cruiser", "dolphin", "squid", "missile_ship"]: producer = "dock"
				if GameData.producer_for(d) != producer: errors.append(id)
	check(errors.is_empty() and seen.size() == GameData.UNITS.size() + GameData.BUILDINGS.size(), "Exact catalog with one producer per ID %s" % [errors])
	check(GameData.COUNTRIES == {"allied":["美国", "英国", "法国", "德国", "韩国"], "soviet":["苏联", "伊拉克", "古巴", "利比亚"]}, "Nine countries mapped to their factions")

func verify_country_rosters() -> void:
	var all_items := GameData.BUILDINGS.values() + GameData.UNITS.values()
	for faction in GameData.COUNTRIES:
		for country in GameData.COUNTRIES[faction]:
			var seats := [{"country":country, "faction":faction, "side":0, "spawn":0}, {"faction":"soviet", "side":1, "spawn":1}]
			main._start_match({"map_id":"tidal_bay", "seed":2026, "seats":seats})
			var errors := []
			var starter := "gi" if faction == "allied" else "conscript"
			if not w.get_team_units(0).all(func(u): return u.entity_id == starter and u.faction == faction): errors.append("starting units")
			for d in all_items:
				if w.can_queue_item(0, d.id) != (d.id in ["power_plant", "wall"]): errors.append("start " + d.id)
			var cell := Vector2i(16, 61)
			for id in ["power_plant", "barracks", "refinery", "war_factory", "airfield" if faction == "allied" else "radar", "tech_center"]:
				w.place_building(0, id, cell, true)
				cell.x += 4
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
