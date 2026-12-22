extends "res://tests/lib/feature_test_base.gd"

func run_suite() -> void:
	verify_skirmish()
	verify_elimination()
	verify_legacy_save()
	verify_time_limit()
	await verify_rules_and_allies()
	verify_deployment_rules()
	verify_country_migration()
	verify_health_migration()
	verify_autosave_history()
	verify_report_history()

func verify_report_history() -> void:
	main._start_match({"map_id":"ore_valley", "seed":411, "troops":0, "seats":[
		{"faction":"allied", "side":0, "spawn":0}, {"faction":"soviet", "side":1, "spawn":1},
		{"faction":"china", "side":2, "spawn":2}]})
	var pos := Vector2(1100, 1200)
	var soldier := w.spawn_unit(0, "gi", pos)
	var bus := w.spawn_unit(1, "flak_track", pos + Vector2.RIGHT * 90)
	EntityBase.Logistics.board(w.spawn_unit(1, "conscript", bus.position), bus)
	w.spawn_unit(2, "pla", pos + Vector2.RIGHT * 240)
	w.team_state[1].credits = 200
	w.team_state[2].credits = 700
	w.elapsed_time = 30
	w.report.sample(w)
	check(w.report.enemy_samples[-1] == Vector3(30, 900, 3), "Report aggregates enemy funds and includes passengers")
	bus.take_damage(100000, "siege", 0, soldier)
	w.fx.launch_weather_storm(pos, 1)
	w.elapsed_time = 60
	w.report.sample(w)
	w.report.sample(w, true)
	check(w.report.enemy_samples.size() == 3 and w.report.enemy_samples[-1].z == 1, "An end sample replaces the same timestamp")
	check(w.report.timeline.size() == 2 and w.report.timeline[0].contains(tr("WARNING_STORM")) and w.report.timeline[1].contains("歼敌 2"), "Timeline includes major events and interval casualties")
	var expected := w.report.capture()
	check(w.save_match() and w.load_match() and w.report.capture() == expected, "Both series, combat totals and timeline survive save/load")
	w.elapsed_time = 90
	w.report.sample(w)
	check(w.report.timeline.size() == 2, "Loading does not repeat past combat losses")
	var data := MatchPersistence.capture(w)
	data.snapshot.report.enemy_samples = PackedVector3Array([Vector3(NAN, 0, 0)])
	check(not MatchPersistence.Validation.valid_links(data, data.snapshot), "Reject invalid opposing samples")
	for key in ["enemy_samples", "timeline", "last_combat"]: data.snapshot.report.erase(key)
	check(MatchPersistence.write_file(data, w.SAVE_PATH) and w.load_match(), "Load a report saved before enemy data was tracked")
	w.elapsed_time = 120
	w.report.sample(w)
	check(w.report.samples.size() == 5 and w.report.enemy_samples.size() == 1 and w.report.timeline.is_empty(), "Older saves retain personal history without invented enemy data")

func verify_health_migration() -> void:
	main._start_match({"map_id":"ore_valley", "seed":411, "troops":0, "player_faction":"china"})
	var pos := w.battle_map.cell_to_world(Vector2i(20, 61))
	w.spawn_unit(0, "pla", pos)
	var old := MatchPersistence.capture(w)
	old.version = 8
	old.units.back().hp = 65
	old.units.back().max_hp = 130
	check(MatchPersistence.write_file(old, w.SAVE_PATH) and w.load_match(), "Load a version 8 match with a wounded PLA soldier")
	for cycle in 2:
		if cycle == 1: check(w.save_match() and w.load_match(), "Reload the upgraded save")
		var soldier: Unit = w.units.back()
		check(soldier.max_hp == 1200 and soldier.hp == 600, "Preserve the half-health ratio without stacking upgrades, cycle %d" % cycle)

	var rider := {"id":"pla", "hp":100, "max_hp":400, "rank":1}
	var car := {"id":"ifv", "hp":321, "max_hp":543, "passengers":[rider]}
	var cannon := {"id":"grand_cannon", "hp":500, "max_hp":1000}
	MatchPersistence.Migration.upgrade_health({"version":9, "buildings":[cannon], "units":[]}, {"entities":[{"passengers":[car]}]})
	check(rider.max_hp == 1500 and rider.hp == 375 and car.hp == 321 and car.max_hp == 543 and cannon.hp == 1000, "Version 9 preserves wounds on veteran passengers and cannons without changing ordinary vehicles")

func verify_autosave_history() -> void:
	main._start_match({"map_id":"ore_valley", "seed":411, "troops":0})
	var site := w.place_building(0, "barracks", Vector2i(15, 60), true)
	var pos := site.position + Vector2(120, 0)
	var shooter := w.spawn_unit(0, "gi", pos)
	w.spawn_unit(1, "conscript", pos + Vector2.RIGHT * 60).take_damage(10000, "bullet", 0, shooter)
	w.fx.launch_weather_storm(Vector2(1200, 1200), 1)
	var bus := w.spawn_unit(0, "ifv", pos)
	EntityBase.Logistics.board(w.spawn_unit(0, "gi", pos), bus)
	var deposit: Vector2i = w.battle_map.ore_amounts.keys()[0]
	var amount: int = w.battle_map.ore_amounts[deposit]
	var tile := w.battle_map.get_tile(deposit)
	w.ai_commander._sightings.infantry = {"count": 3, "until": 18.0}
	bus.orders.append({"mode": Unit.OrderMode.FOLLOW, "value": shooter, "speed": 0.0})
	var data := MatchPersistence.capture(w)
	w.ai_commander._sightings.infantry.count = 0
	check(data.snapshot.ai[0]._sightings.infantry.count == 3, "Captured AI observations remain independent")
	check(bus.orders[0].value == shooter and data.snapshot.entities.back().orders[0].ref == data.buildings.size(), "Only the snapshot replaces queued unit references with indices")
	bus.orders.clear()
	w.battle_map.ore_amounts[deposit] = amount - 1
	var original: int = w.battle_map.grid[0]
	w.battle_map.grid[0] = -1
	bus.passengers.clear()
	check(data.snapshot.grid[0] == original and data.snapshot.entities.back().passengers.size() == 1, "Captured terrain and passengers stay detached during background saving")
	w.battle_map.grid[0] = original
	data.snapshot.world.formation = BattleWorld.FORMATIONS.size()
	check(not MatchPersistence.Validation.valid_links(data, data.snapshot), "Reject an unknown formation before restoring the world")
	data.snapshot.world.formation = w.formation
	check(MatchPersistence.write_file(data, w.SAVE_PATH) and data.ore.has([deposit.x, deposit.y, tile, amount]), "Serialize ore from the captured terrain and stock")
	w.battle_map.ore_amounts[deposit] = amount
	bus.pace = 55.0
	bus.patrol_end = pos
	for i in 4:
		w.team_state[0].credits = 5000 + i
		w._next_autosave = 0
		w._process(0.01)
		w.team_state[0].credits = 0
		w.finish_autosave()
	for i in 3:
		check(w.load_match(w.AUTO_HISTORY[i]) and w.get_credits(0) == 5003 - i, "Independent autosave generation %d" % i)
	check(w.units.back().pace == 55.0 and w.units.back().patrol_end == pos and w.units.front().pace == 0.0, "Restore custom and default movement state together")
	check(w.report.kills.get(GameData.UNITS.gi.name) == 1 and w.report.destroyed == GameData.UNITS.conscript.cost, "Player combat accounting survives reload")
	w.fx._update_storms(0.16)
	var strike: Vector2 = w.fx._storms[0].repeat_at
	var rolls := [w.ai_rng.randi(), w.battle_map.ore_rng.randi()]
	check(w.load_match(w.AUTO_PATH), "Restore independent streams")
	w.fx.spawn_smoke(pos, false)
	w.fx._update_storms(0.16)
	check(w.fx._storms[0].repeat_at == strike and rolls == [w.ai_rng.randi(), w.battle_map.ore_rng.randi()], "Cosmetic smoke does not consume simulation rolls")

func verify_country_migration() -> void:
	var seats := [{"country":"中国", "faction":"china", "side":0, "spawn":0}, {"country":"俄罗斯", "faction":"soviet", "side":1, "spawn":1}]
	main._start_match({"map_id":"ore_valley", "seed":2026, "seats":seats})
	w.place_building(0, "war_factory", Vector2i(20, 61), true)
	w.place_building(0, "joint_command", Vector2i(24, 61), true)
	w.enqueue_item(0, "type99")
	w._process_queues(1.0)
	w.save_match()
	var old: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	old.version = 7
	old.config.seats[0].faction = "soviet"
	old.config.seats[1].country = "苏联"
	old.team_state["0"].faction = "soviet"
	old.team_state["1"].country = "苏联"
	var order: Dictionary = old.team_state["0"].queues.vehicle[0]
	order.faction = "soviet"
	for record in old.units + old.buildings:
		if record.team == 0: record.faction = "soviet"
		if record.id == "joint_command": record.id = "radar"
	var file := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(old))
	file.close()
	check(w.load_match() and w.get_team_faction(0) == "china" and w.team_state[1].country == "俄罗斯" and w.match_config.seats[0].faction == "china", "Version 7 separates China and renames Russia")
	check(w.can_queue_item(0, "hq9") and not w.can_queue_item(0, "rhino_tank") and w.get_active_queue_entry(0, "vehicle").paid == order.paid, "Legacy radar becomes Chinese command and keeps paid armor orders")
	w._process_queues(30)
	check(w.units.back().entity_id == "type99" and w.units.back().faction == "china", "Migrated factory delivers Chinese armor")

func verify_deployment_rules() -> void:
	var seats := []
	for i in 8: seats.append({"side":i,"spawn":i,"faction":"allied" if i % 2 == 0 else "soviet"})
	for map in GameData.MAPS:
		main._start_match({"map_id":map.id,"seed":7331,"seats":seats,"mobile_start":true,"troops":6})
		check(w.units.size() == 56 and w.units.all(func(u): return w.battle_map.is_walkable_tile(w.battle_map.world_to_cell(u.position))), "Six starting troops have walkable positions on " + map.id)
		check(w.units.filter(func(u): return u.entity_id == "mcv").all(func(u): return w.can_deploy_at(w.battle_map.world_to_cell(u.position), u)), "Starting squads leave all deployment sites clear on " + map.id)
	main._start_match({"map_id":"ring_road", "seed":7331, "mobile_start":true, "troops":0,
		"rules":{"repack":false, "crates":false, "superweapons":false}})
	check(w.units.size() == 2 and w.deploy_mcv(w.get_team_units(0)[0]), "Zero infantry leaves one deployable MCV per seat")
	var yard := w.find_first_building(0, "con_yard")
	yard.activate()
	w._add_to_selection(yard)
	hud._refresh_selection_panel()
	check(hud._cmd_deploy_btn.disabled and w.has_building_type(0, "con_yard") and w.count_unit_type(0, "mcv") == 0, "Repack switch blocks the action and disables the HUD button")
	w._process(46.0)
	check(w.events.crates.is_empty() and w.events.next_drop == 45.0, "Disabled crates do not advance the first drop")
	check(GameData.POWER_COOLDOWNS.keys().all(func(id): return not w.roster_allows(0, GameData.BUILDINGS[id]) and not w.roster_allows(1, GameData.BUILDINGS[id])), "Superweapon switch excludes all four facilities for both sides")

func verify_rules_and_allies() -> void:
	main._show_lobby()
	var lobby := main._lobby_screen
	lobby._show_setup(true)
	_set_opponents(lobby, 7)
	var rows := lobby._roster.rows
	await get_tree().process_frame
	await get_tree().process_frame
	var popup: PopupMenu = rows[0].country.get_popup()
	mouse_at_pixel(rows[0].country.get_global_rect().get_center())
	await get_tree().process_frame
	check(popup.visible and popup.get_item_text(0) == "解放军 · 中国" and not popup.is_item_disabled(0), "China is the first player country option")
	mouse_at_pixel(Vector2(popup.position) + Vector2(popup.size.x / 2, 16))
	await get_tree().process_frame
	check(rows[0].country.text == "解放军 · 中国" and lobby._roster.seats[0].faction == "china" and rows[0].crest.texture == SpriteAtlas.get_faction_crest("china"), "Selecting China updates the player entry and crest")
	_select(rows[1].country, rows[1].country.item_count - 1)
	_select(rows[0].color, 4)
	_select(rows[1].difficulty, 2)
	_select(rows[0].spawn, 8)
	_select(rows[2].spawn, 8)
	lobby._troops = 6
	lobby._rules.merge({"superweapons":false,"crates":false,"repack":false}, true)
	lobby._start_btn.pressed.emit()
	var seats: Array = w.match_config.seats.duplicate(true)
	var styles := {}
	for commander in w.commanders.values(): styles[commander.style] = true
	check(styles.size() == 7, "Seven computer opponents start with distinct default strategies")
	check(lobby._roster.seats[1].country == "" and seats[0].country == "中国" and seats[0].faction == "china" and w.count_unit_type(0, "pla") == 6, "Random remains last and the player starts with PLA troops")
	var spawns := {}
	for seat in seats: spawns[seat.spawn] = true
	check(spawns.size() == 8 and not spawns.has(8) and seats[1].spawn == 1 and seats[1].country in GameData.COUNTRIES[seats[1].faction], "Mixed fixed and random spawns are unique with a valid country")
	check(w.color_index(0) == 4 and w.color_index(4) == 0 and w.commanders[1].difficulty == "brutal" and w.units.size() == 56, "Swapped colors, individual difficulty and six starting troops")
	check(w.save_match() and w.load_match() and not w.rule_enabled("repack") and not w.rule_enabled("crates") and not w.roster_allows(0, GameData.BUILDINGS.weather_controller) and not w.roster_allows(0, GameData.BUILDINGS.nuclear_silo), "Rule switches survive restore")
	check(range(1, 8).all(func(t): return not w.allied(0, t) and w.allied(1, t) and w.commanders[t].coalition_enemy), "Seven allied opponents face a single player after loading")
	main._restart_match()
	check(w.match_config.seats == seats, "Restart retains drawn seats")
	var restored := preload("res://scenes/ui/lobby_screen.tscn").instantiate()
	add_child(restored)
	check(restored._roster.seats == lobby._roster.seats and restored._troops == 6 and not restored._rules.crates, "Reopening the lobby restores random choices before drawing")
	restored.queue_free()
	main._start_match({"map_id":"ring_road", "seed":3029, "seats":[
		{"side":0,"spawn":0,"faction":"allied"}, {"side":1,"spawn":1,"faction":"soviet"}, {"side":0,"spawn":2,"faction":"allied"}]})
	check(w.count_building_type(8, "outpost") == 13 and w.count_building_type(8, "oil") == 3, "Compact Ring Road contains four garrison blocks and two additional oil sites")
	var point := w.get_team_units(2)[0].position + Vector2(96, 0)
	w.request_support(point)
	check(w.rally_seconds == 15 and w.get_team_units(2).filter(func(u): return u.order_mode == Unit.OrderMode.ATTACK_MOVE).size() == 1, "Ally dispatches half the available guard while keeping defenders")
	var soldier := w.get_team_units(0)[0]
	w._add_to_selection(soldier)
	soldier.order_move(soldier.position + Vector2.RIGHT * 64)
	soldier.issue(Unit.OrderMode.MOVE, soldier.position + Vector2.RIGHT * 96, true)
	var edited := soldier.position + Vector2.RIGHT * 128
	w.commands.edit_waypoint(edited, false)
	check(soldier.orders.size() == 1 and soldier.orders[0].value == edited, "Move nearest queued waypoint")
	w.commands.edit_waypoint(edited, true)
	check(soldier.orders.is_empty() and soldier.order_mode == Unit.OrderMode.MOVE, "Remove waypoint without canceling active move")
	var silo := w.place_building(1, "nuclear_silo", Vector2i(60,16), true)
	hud._refresh_hud()
	check(hud._threats.text.contains(tr("HUD_OFFLINE")), "Enemy superweapon reports a power outage")
	w.place_building(1, "nuclear_reactor", Vector2i(65,16), true)
	w.team_state[1].power_timers.nuclear_silo = 75
	hud._refresh_hud()
	check(hud._threats.text.contains(tr("HUD_CHARGING")) and ":" not in hud._threats.text, "Enemy superweapon shows charging status without a countdown")
	w.team_state[1].power_timers.nuclear_silo = 0.0
	hud._refresh_hud()
	check(hud._threats.text.contains(tr("HUD_READY")), "Enemy superweapon announces readiness")
	w.capture_building(silo, 2)
	hud._refresh_hud()
	check(not hud._threats.visible, "Allied capture clears enemy status")
	for id in GameData.POWER_COOLDOWNS:
		var site := w.place_building(1, id, Vector2i(51, 21), true)
		hud._refresh_hud()
		check(hud._threats.text.contains(GameData.BUILDINGS[id].name), "Enemy facility is announced on HUD: " + id)
		site.take_damage(99999, "siege", 0)
		hud._refresh_hud()
		check(not hud._threats.visible, "Destroyed facility clears its status: " + id)
	for unit in w.get_team_units(0): unit.take_damage(99999, "cannon", 1)
	w.find_first_building(0, "con_yard").take_damage(99999, "siege", 1)
	w._check_win_loss()
	check(w.spectating and not w.match_ended and w.save_match() and w.load_match() and w.spectating, "Eliminated player can keep observing allies across saves")
	w.team_state[1].stats.units_killed = 100
	var standings: Array = w._build_summary(false).standings
	check(standings.size() == 3 and standings[0].seat == 1, "Individual scoring keeps every seat and sorts by points")

func verify_time_limit() -> void:
	main._start_match({"map_id":"ring_road", "seed":3029, "seats":[
		{"side":0,"spawn":0,"faction":"allied"}, {"side":1,"spawn":1,"faction":"soviet"},
		{"side":0,"spawn":2,"faction":"allied"}, {"side":2,"spawn":3,"faction":"soviet"}]})
	w.team_state[0].stats.units_killed = 5
	w.team_state[2].stats.credits_earned = 1500
	w.team_state[1].stats.buildings_destroyed = 1
	w.team_state[3].stats.buildings_destroyed = 1
	w.elapsed_time = BattleWorld.MATCH_LIMIT - 1
	w._check_win_loss()
	check(not w.match_ended and w.save_match() and w.load_match(), "Save and resume before match limit")
	w.elapsed_time += 1
	w._check_win_loss()
	check(w.match_ended and hud._end_overlay.title.text == "积分胜利", "Score combines allies and ranks each opposing side separately")
	check(hud._end_overlay._backdrop.texture.region == Rect2(0,472,835,469), "US victory shows the Allied armor scene")
	main._start_match({"map_id":"ring_road", "seed":3029})
	check(w.leading_side({0:1, 1:2}) == 1, "More remaining bases break equal scores")
	w.elapsed_time = BattleWorld.MATCH_LIMIT
	w._check_win_loss()
	check(w.match_ended and hud._end_overlay.title.text == "积分平局", "Equal score and bases end in a draw")
	check(hud._end_overlay._backdrop.texture.resource_path == "res://art/armored_sunset.png", "Draw retains the neutral backdrop")
	w.base_alerts[Vector2.ZERO] = {"direction": Vector2.UP, "until": w.elapsed_time + 5}
	w._alert_notify_cd = 5.0
	main._restart_match()
	check(w.base_alerts.is_empty() and w._alert_notify_cd == 0.0 and w._next_autosave == BattleWorld.AUTOSAVE_INTERVAL, "Restart clears alerts and schedules the first autosave")
	w.team_state[1].stats.units_killed = 1
	w.elapsed_time = BattleWorld.MATCH_LIMIT
	w._check_win_loss()
	check(w.match_ended and hud._end_overlay.title.text == "积分落败", "Opponent wins on points at time limit")
	check(hud._end_overlay._backdrop.texture.region == Rect2(837,472,835,469), "US defeat shows the wrecked Allied armor scene")

func verify_skirmish() -> void:
	main._show_lobby()
	var lobby := main._lobby_screen
	var buttons := lobby.find_children("*", "Button", true, false)
	var skirmish: Button = buttons.filter(func(b): return b.text == "单人遭遇战")[0]
	var play: Button = buttons.filter(func(b): return b.text.contains("立即出击"))[0]
	lobby._show_setup(false)
	check(skirmish.is_visible_in_tree() and not play.is_visible_in_tree(), "Main menu precedes match configuration")
	skirmish.pressed.emit()
	check(play.is_visible_in_tree() and lobby._roster.rows[0].country.item_count == 11, "Skirmish opens setup with ten countries and random")
	for n in range(1, 8):
		_set_opponents(lobby, n)
		check(not play.disabled and lobby._roster.seats.size() == n + 1, "Configure %d local AI" % n)
		play.pressed.emit()
		check(w.count_unit_type(0, "mcv") == 1 and not w.can_queue_item(0, "power_plant"), "New skirmish starts with a mobile base")
		var start := w.battle_map.cell_to_world(w.spawn_points[0])
		w.handle_click(start)
		check(w.selected_entities.size() == 1 and w.selected_entities[0].entity_id == "mcv", "First click selects the mobile base")
		w.handle_click(start)
		check(w.has_building_type(0, "con_yard") and w.can_queue_item(0, "power_plant") and w.selected_entities == [w.find_first_building(0, "con_yard")], "Second click deploys and selects the yard")
		for commander in w.commanders.values(): commander._tick_ai()
		check(range(1, n + 1).all(func(t): return w.has_building_type(t, "con_yard")), "Each AI deploys its starting base")
		check(w.commanders.size() == n and not w.commanders.has(0) and range(1, n + 1).all(func(i): return w.commanders[i].team == i and w.commanders[i].difficulty == w.match_config.seats[i].difficulty), "Only seat zero is human with %d AI" % n)
		check(w.save_match() and w.load_match() and w.commanders.size() == n, "Load %d local AI" % n)
		main._restart_match()
		check(w.count_unit_type(0, "mcv") == 1 and not w.has_building_type(0, "con_yard"), "Restart restores mobile deployment")
		check(w.team_state.size() == n + 1 and w.commanders.size() == n, "Restart with %d local AI" % n)
		hud.return_to_lobby_requested.emit()
	main._start_match({"map_id":"tidal_bay", "seed":7331, "mobile_start":true, "seats":[
		{"faction":"allied", "side":0, "spawn":0}, {"faction":"soviet", "side":1, "spawn":4}]})
	check(w.has_building_type(8, "depot") and w.units.all(func(u): return w.battle_map.is_walkable_tile(w.battle_map.world_to_cell(u.position))), "Tidal Bay outpost leaves the southern starting squad free")
	main._start_match({"map_id":"twin_bridges", "seed":2026})
	var bridge: Dictionary = w.battle_map.bridges.front()
	w.battle_map.damage_bridge_near(bridge.center, 100, 2000)
	var engineer := w.spawn_unit(0, "engineer", bridge.center + Vector2(0, 90))
	engineer.issue(Unit.OrderMode.REPAIR_BRIDGE, bridge.id)
	w.elapsed_time = 36
	w.save_match()
	w.load_match()
	engineer = w.units.back()
	engineer._physics_process(0.1)
	check(w.battle_map.bridges.front().intact and not engineer.is_alive and w.elapsed_time == 36, "Bridge repair and battle clock resume after loading")
	w.place_building(1, "wall", Vector2i(45, 10), true)
	for b in w.get_team_buildings(1):
		if b.entity_id != "wall": b.take_damage(99999, "siege", 0)
	check(not w.match_ended and w.remaining_bases(1) == 1, "A standing wall is still a building")
	w.find_first_building(1, "wall").take_damage(99999, "siege", 0)
	check(w.match_ended and hud._end_overlay.title.text == "对战胜利" and hud._end_overlay.subtitle.text == "VICTORY", "Last structure immediately triggers victory")
	main._restart_match()
	for b in w.get_team_buildings(0): b.take_damage(99999, "siege", 1)
	check(w.match_ended and hud._end_overlay.title.text == "我方已灭亡", "Losing all buildings immediately shows elimination")

func verify_elimination() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "mobile_start":true, "troops":0,
		"rules":{"coalition":true}, "seats":[{"side":0,"spawn":0,"faction":"china"},
		{"side":1,"spawn":1,"faction":"soviet"}, {"side":1,"spawn":2,"faction":"allied"}]})
	w._check_win_loss()
	check(not w.match_ended, "Initial mobile bases have time to deploy")
	for t in 3: check(w.get_team_units(t)[0].trigger_deploy(), "Deploy seat %d" % t)
	var yard := w.find_first_building(1, "con_yard")
	w.spawn_unit(1, "mcv", yard.position)
	var tank := w.spawn_unit(1, "rhino_tank", yard.position)
	var psion := w.spawn_unit(0, "psion", yard.position + Vector2(90, 0))
	psion.take_control(tank)
	check(tank.team == 0, "Enemy armor is temporarily under player control")
	yard.take_damage(99999, "siege", 0)
	check(not tank.is_alive and psion.controlled_unit == null, "Controlled armor cannot return to an eliminated seat")
	w.status_message.emit("Unit ready", Color.WHITE)
	var message := "电脑 1 · %s 已灭亡" % w.team_state[1].country
	check(not w.match_ended and w.get_team_units(1).is_empty() and hud._eliminations.get_child(0).text == message and w.battle_log[0].text == message, "Elimination names the commander and country independently of ordinary alerts")
	check(w.save_match() and w.load_match() and w.team_state[1].eliminated, "Elimination persists while another opponent survives")
	check(hud._eliminations.get_child_count() == 0, "Reload does not replay old elimination banners")
	var oil := w.find_first_building(8, "oil")
	w.capture_building(oil, 0)
	w.sell_building(w.find_first_building(0, "con_yard"))
	check(not w.match_ended and w.remaining_bases(0) == 1, "A captured oil derrick keeps its owner alive")
	var start := w.battle_map.cell_to_world(w.spawn_points[0])
	var heli := w.spawn_unit(0, "transport_heli", start)
	check(EntityBase.Logistics.board(w.spawn_unit(0, "mcv", start), heli), "Load the spare MCV")
	w.capture_building(oil, 2)
	check(w.match_ended and hud._end_overlay.title.text == "我方已灭亡", "Losing the last site ends play even with an embarked MCV")
	check(hud._eliminations.get_child(0).text == "玩家 · 中国 已灭亡" and hud._eliminations.get_index() > hud._end_overlay.get_index(), "Final elimination remains visible above the results")
	check(hud._end_overlay.ranking.get_children().filter(func(label): return label.text.contains("已灭亡")).size() == 2, "Results retain both fallen commanders after reloading")
	main._restart_match()
	w.get_team_units(0)[0].take_damage(99999, "siege", 1)
	check(w.match_ended, "Losing the initial MCV before deployment ends play")

func verify_legacy_save() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var house := w.find_first_building(8, "outpost")
	var house_cell := house.grid_origin
	var car := w.spawn_unit(0, "ifv", Vector2(850,1500))
	EntityBase.Logistics.board(w.spawn_unit(0, "engineer", car.position), car)
	w._add_to_selection(car)
	w.control_groups[2] = [car]
	var soldier := w.get_team_units(0)[0]
	var enemy := w.get_team_units(1)[0]
	soldier.order_attack(enemy)
	soldier.issue(Unit.OrderMode.ATTACK_TARGET, enemy, true)
	w.fx.spawn_projectile(soldier.position, enemy, enemy.position, soldier.get_active_weapon(), 0, -1, soldier)
	var bar := w.place_building(1, "barracks", Vector2i(55, 24), true)
	w.capture_building(bar, 0)
	w.enqueue_item(0, "conscript")
	w.save_match()
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	var snapshot: Dictionary = Marshalls.base64_to_variant(saved.snapshot)
	saved.version = 2
	var previous_balance := w.get_credits(0)
	saved.team_state["0"].queues.building.append({"id":"radar", "faction":"allied", "cost":800, "duration":7.0, "progress":0.25, "paid":200, "paused":false})
	saved.buildings[w.buildings.find(house)].id = "institute"
	saved.buildings[w.buildings.find(bar)].faction = "allied"
	snapshot.entities[w.buildings.find(bar)].orig_faction = "soviet"
	saved.snapshot = Marshalls.variant_to_base64(snapshot)
	saved.team_state["0"].queues.infantry[0].erase("faction")
	saved.config.mode = "skirmish"
	saved.campaign = {"active":false}
	saved.team_state["0"].research = "old"
	var original := JSON.stringify(saved)
	var file := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
	file.store_string(original)
	file.close()
	check(w.load_match() and FileAccess.get_file_as_string(w.SAVE_PATH) == original, "Load legacy neutral building without rewriting save")
	check(w.get_credits(0) == previous_balance + 200 and w.get_queue_size(0, "building") == 0, "A legacy allied radar order returns only its paid balance")
	check(w.find_first_building(8, "outpost").grid_origin == house_cell and not w.team_state[0].has("research"), "Civilian building replaces retired neutral site in place")
	check(w.control_groups[2][0] == w.selected_entities[0] and w.selected_entities[0].is_repair_vehicle() and w.get_team_units(0)[0].target_entity == w.get_team_units(1)[0], "Migration preserves groups, selection, passengers and target indices")
	w._process_queues(60)
	check(w.units.back().entity_id == "conscript" and w.units.back().faction == "soviet", "Legacy captured facility restores production origin")
	check(w.save_match() and w.load_match(), "Migrated save can be saved and loaded again")
	soldier = w.get_team_units(0)[0]
	enemy = w.get_team_units(1)[0]
	check(soldier.orders[0].value == enemy and w.fx._projectiles[0].attacker == soldier and w.fx._projectiles[0].target == enemy, "Queued target and projectile references survive migration twice")
	var migrated: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	check(not migrated.has("campaign") and not migrated.config.has("mode"), "New saves only contain skirmish state")
	for kind in ["mode", "scripted", "seat_count", "seat_id", "captured", "passenger", "queue", "ready", "wrong_origin", "wrong_country", "queue_origin", "queue_cost", "queue_time", "unit_origin", "national_unit", "seat_country", "wall_line",
		"selected", "group", "leader", "queued_target", "airfield", "projectile", "crossing", "speed", "path", "order_mode", "spawn", "duplicate_spawn"]:
		var invalid := saved.duplicate(true)
		var state: Dictionary = Marshalls.base64_to_variant(saved.snapshot)
		var first: Dictionary = state.entities[saved.buildings.size()]
		match kind:
			"selected": state.selected[0] = state.entities.size()
			"group": state.groups[2][0] = -1
			"leader": first.leader = saved.buildings.size()
			"queued_target": first.orders[0].ref = -2
			"airfield": first.airfield = 0
			"projectile": state.projectiles[0].attacker = state.entities.size()
			"crossing": state.ai[0]._crossing = {"enemy":0, "pickup":Vector2.ZERO, "landing":Vector2.INF, "goal":Vector2.ZERO, "deadline":0.0, "outbound":true}
			"speed": state.speed = 0.0
			"path": first.path = PackedVector2Array([Vector2.INF])
			"order_mode": invalid.units[0].order_mode = 1.5
			"mode": invalid.config.mode = "tutorial"
			"scripted": invalid.campaign.active = true
			"seat_count": invalid.config.seats = [{}]
			"seat_id":
				invalid.team_state["8"] = invalid.team_state["1"]
				invalid.team_state.erase("1")
			"captured":
				for b in invalid.buildings:
					if b.id == "institute": b.team = 0
			"passenger":
				for entity in state.entities:
					if not entity.passengers.is_empty(): entity.passengers[0].id = "obsolete_unit"
			"queue": invalid.team_state["0"].queues.infantry[0].id = "obsolete_unit"
			"ready": invalid.team_state["0"].ready_building = "outpost"
			"wrong_origin":
				invalid.team_state["0"].ready_building = "sentry_gun"
				invalid.team_state["0"].ready_faction = "allied"
			"wrong_country": invalid.team_state["0"].country = "古巴"
			"queue_origin": invalid.team_state["0"].queues.infantry[0].faction = "allied"
			"queue_cost": invalid.team_state["0"].queues.infantry[0].cost = 0
			"queue_time": invalid.team_state["0"].queues.infantry[0].duration = 0
			"unit_origin": invalid.units[0].faction = "soviet"
			"national_unit":
				invalid.units[0].id = "tesla_tank"
				invalid.units[0].faction = "soviet"
			"seat_country": invalid.config.seats = [{"country":"法国", "faction":"allied", "spawn":0}, {"faction":"soviet", "spawn":1}]
			"spawn", "duplicate_spawn":
				invalid.config.seats = [{"faction":"allied", "spawn":0}, {"faction":"soviet", "spawn":8 if kind == "spawn" else 0}]
			"wall_line": invalid.team_state["0"].queues.infantry[0].wall_line = [[10,10]]
		invalid.snapshot = Marshalls.variant_to_base64(state)
		var contents := JSON.stringify(invalid)
		file = FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
		file.store_string(contents)
		file.close()
		check(not w.load_match() and FileAccess.get_file_as_string(w.SAVE_PATH) == contents and w.get_team_units(0)[0] == soldier, "Incompatible %s preserves file and live match" % kind)
