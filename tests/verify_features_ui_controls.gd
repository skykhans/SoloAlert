extends "res://tests/lib/feature_test_base.gd"

func run_suite() -> void:
	await verify_lobby_and_hud()
	await verify_command_tools()
	await verify_primary_and_unload()
	await verify_sidebar()
	verify_radar_deposits()
	await verify_building_unlocks()
	await verify_production_tabs()
	await verify_vehicle_groups()
	await verify_portraits()
	verify_battlefield_cursor()
	verify_focus_target()
	await verify_group_badges()
	await verify_maneuvers()
	verify_field_feedback()
	verify_deployment_motion()
	await verify_controls()
	verify_edge_follow()
	verify_battle_shake()
	verify_ground_motion()
	await verify_shortcuts()
	await verify_frame_input()
	verify_timing()
	verify_unit_effects()
	verify_building_aspect()
	await verify_battle_presentation()

func verify_command_tools() -> void:
	main._show_lobby()
	var lobby := main._lobby_screen
	lobby._show_setup(true)
	await get_tree().process_frame
	var input := lobby._seed_input
	input.grab_focus()
	input.text = "4294967296"
	input.text_changed.emit(input.text)
	check(lobby._start_btn.disabled and lobby._copy_seed.disabled, "Out-of-range seeds cannot start or copy")
	var preview := lobby._map_preview_rect.texture
	input.text = "4294967295"
	input.text_changed.emit(input.text)
	input.text_submitted.emit(input.text)
	check(lobby._map_seed == 4294967295 and preview != lobby._map_preview_rect.texture, "Submitting the full unsigned seed refreshes the preview")
	click_menu(lobby._setup, tr("SEED_REROLL"))
	check(input.text == str(lobby._map_seed) and not lobby._start_btn.disabled, "Reroll synchronizes the displayed seed")
	var old := Profile.bindings
	Profile.bindings = {KEY_D:KEY_F6, KEY_A:KEY_F7}
	click_menu(lobby._setup, tr("MENU_GUIDE"))
	await get_tree().process_frame
	var guide := lobby.find_children("*", "AcceptDialog", true, false).filter(func(d): return d.visible)[0] as AcceptDialog
	var text := "".join(guide.find_children("*", "Label", true, false).map(func(label): return label.text))
	check(text.count("F6") == 3 and text.count("F7") == 2, "Guide uses the latest bindings in instructions and key list")
	guide.hide()
	Profile.bindings = old
	click_menu(lobby._setup, tr("TECH_TITLE"))
	await get_tree().process_frame
	const TechTree := preload("res://scripts/ui/dialogs/tech_tree.gd")
	var tech := lobby.get_child(-1) as TechTree
	check(tech.visible and tech.size.x < 1280 and tech.size.y < 720, "Technology browser fits minimum resolution")
	for nation in GameData.ALL_COUNTRIES:
		_select(tech.countries, GameData.ALL_COUNTRIES.find(nation))
		for group in tech.catalog.get_root().get_children():
			for entry in group.get_children():
				entry.select(0)
				var id: String = entry.get_metadata(0).id
				if id == "j20":
					var path := tech.details.get_parsed_text()
					check(path.contains("联合作战中心") and path.contains("空军基地") and path.contains("作战实验室") and path.count("建造厂") == 1, "J-20 shows both prerequisite branches without duplicates")
				if id == "pathfinder" and nation == "俄罗斯":
					check(tech.details.text.contains("占领盟军") and tech.details.text.contains("解放军作战实验室"), "Blueprint shows how to acquire a spy and the target lab")
	tech.hide()
	await get_tree().process_frame
	input.text = "0"
	input.text_changed.emit(input.text)
	lobby._start_btn.pressed.emit()
	check(w.match_config.seed == 0, "A manually entered zero seed reaches the battle")
	main._start_match({"map_id":"ore_valley", "seed":411, "troops":0})
	hud._set_paused(true)
	await get_tree().process_frame
	var seed_link := hud._pause_overlay.find_children("*", "LinkButton", true, false)[0] as LinkButton
	check(seed_link.text.ends_with("411"), "Pause menu exposes the active battle seed")
	click_menu(hud._pause_overlay, tr("TECH_TITLE"))
	await get_tree().process_frame
	tech = hud.get_child(-1) as TechTree
	check(tech.visible and tech.country == w.team_state[0].country, "Pause menu opens the current country's tree")
	tech.get_ok_button().pressed.emit()
	await get_tree().process_frame
	check(get_tree().paused and hud._pause_overlay.visible, "Closing the tree leaves the battle paused")
	hud._set_paused(false)
	var yard := w.find_first_building(0, "con_yard")
	var power := w.place_building(0, "power_plant", Vector2i(15, 60), true)
	var mb := InputEventMouseButton.new()
	mb.position = w.get_canvas_transform() * power.position
	w.set_cursor_mode(BattleWorld.CursorMode.SELL)
	w.commands.on_left_press(mb)
	check(not get_tree().paused and w.remaining_bases(0) == 1, "An ordinary sale completes without prompting")
	mb.position = w.get_canvas_transform() * yard.position
	var funds := w.get_credits(0)
	for confirm in [false, true]:
		w.set_cursor_mode(BattleWorld.CursorMode.SELL)
		w.commands.on_left_press(mb)
		var prompt := hud.get_child(-1) as ConfirmationDialog
		check(prompt != null and prompt.visible and get_tree().paused and w.get_credits(0) == funds, "Final sale waits for the player's decision")
		if prompt == null: return
		if confirm: prompt.get_ok_button().pressed.emit()
		else: prompt.get_cancel_button().pressed.emit()
		await get_tree().process_frame
		check(w.match_ended == confirm and get_tree().paused == confirm and w.remaining_bases(0) == int(not confirm), "Only a confirmed final sale eliminates the player")
	main._show_lobby()

func verify_portraits() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":"china"})
	w.place_building(0, "war_factory", Vector2i(20, 61), true)
	hud._switch_tab("vehicle")
	await get_tree().process_frame
	await get_tree().process_frame
	var slot: Dictionary = hud._item_slots.filter(func(s): return s.id == "type99")[0]
	mouse_at_pixel(slot.btn.get_global_rect().get_center(), MOUSE_BUTTON_MIDDLE)
	await get_tree().process_frame
	check(get_tree().paused and hud._portrait_overlay != null and w.get_queue_size(0, "vehicle") == 0, "Inspect production portrait without ordering")
	if hud._portrait_overlay:
		var image: TextureRect = hud._portrait_overlay.find_children("*", "TextureRect", true, false)[0]
		check(image.texture.get_width() > 600 and image.size.y > 400, "Inspection uses original large art")
		press_key(KEY_ESCAPE)
	check(not get_tree().paused and hud._portrait_overlay == null, "Escape resumes play after inspection")
	var tank := w.spawn_unit(0, "type99", Vector2(800, 1800))
	w._add_to_selection(tank)
	hud._refresh_selection_panel()
	hud._selection_portrait.pressed.emit()
	check(hud._selection_portrait.visible and hud._portrait_overlay != null, "Selection portrait opens the large artwork")
	await get_tree().process_frame
	mouse_at_pixel(hud.get_viewport_rect().get_center())
	check(not get_tree().paused and hud._portrait_overlay == null, "Click closes inspection")

func verify_building_aspect() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	for id in GameData.BUILDINGS:
		var site := Building.new()
		site.setup(id, 0, "allied", Vector2i(32, 32), w)
		_check_structure(site)
		site.free()
	for id in GameData.UNITS:
		var unit := Unit.new()
		var faction: String = GameData.UNITS[id].faction
		unit.setup(id, 0, "allied" if faction == "both" else faction, Vector2.ZERO, w)
		Unit.UnitVisuals.tilt_hull(unit, 0.23)
		for sprite: Sprite2D in [unit._hull_sprite, unit._turret_sprite]:
			if not sprite: continue
			var projected := sprite.transform.scaled(w.camera.zoom)
			var frame := sprite.texture.get_size() / Vector2(sprite.hframes, sprite.vframes)
			check(is_equal_approx(projected.x.length(), projected.y.length()) and is_zero_approx(projected.x.normalized().dot(projected.y.normalized())) and frame.x == frame.y, "Undistorted unit frame for " + id)
		unit.free()
	main._start_match({"map_id":"metro", "seed":2026, "fog_enabled":false})
	for site in w.buildings:
		if site.entity_id == "outpost": _check_structure(site)

func _check_structure(site: Building) -> void:
	var base := Vector2(site.grid_size) * BattleMap.TS
	var sprite := site._sprite
	var scale := sprite.scale * w.camera.zoom
	check(is_equal_approx(scale.x, scale.y) and (sprite.texture.get_size() * scale).is_equal_approx(base * w.camera.zoom.x), "Source aspect and tile dimensions for " + site.entity_id)
	check(is_equal_approx(site.get_selection_rect().end.y, site.position.y + base.y * 0.5), "Near edge remains anchored for " + site.entity_id)
	if site.entity_id in ["war_factory", "barracks"]:
		var door := Building.Visuals.FACTORY_DOOR if site.entity_id == "war_factory" else Building.Visuals.BARRACKS_DOOR
		var end := site.machinery.transform * Vector2(door.get_center().x, door.end.y)
		check(site.machinery.door_exit().is_equal_approx(end), "Production preview and animated door agree")

func verify_battle_presentation() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "fog_enabled":false})
	w.process_mode = Node.PROCESS_MODE_DISABLED
	var fx := w.fx
	var map := w.battle_map
	var center := map.cell_to_world(Vector2i(42,42))
	w.camera.jump_to(center)
	var yard := w.place_building(0, "war_factory", Vector2i(38,38), true)
	yard.reveal_construction(0)
	for ratio in [0.7, 0.45, 0.2, 1.0]:
		var puffs := fx._smokes.size()
		yard.hp = yard.max_hp * ratio
		yard._process(0.6)
		var level: int = {0.7:1, 0.45:2, 0.2:3, 1.0:0}[ratio]
		check(yard.machinery.damage_stage == level, "Damage and repair stage %d" % level)
		check(fx._smokes.size() == puffs + int(level >= 2), "Smoke emission at damage stage %d" % level)
		await get_tree().process_frame
	var land := Vector2i(46, 40)
	map.set_tile(land, GameData.TileType.DIRT)
	var tank := w.spawn_unit(0, "grizzly_tank", map.cell_to_world(land) - Vector2.RIGHT * 140)
	w.fire_weapon_at_pos(tank, map.cell_to_world(land), tank.def_data.weapon, tank.position)
	check(fx._tracks.size() == 2 and fx._tracks[0].dust.y * fx._tracks[1].dust.y < 0, "Tank muzzle kicks up dust on both sides")
	fx._process(0.15)
	await get_tree().process_frame
	fx._process(0.21)
	check(fx._craters.size() == 1 and fx._explosions.back().shock, "Shell impact produces a ground crater and shock wave")
	var water := Vector2i(42,44)
	map.set_tile(water, GameData.TileType.WATER)
	var ship := w.spawn_unit(0, "cutter", map.cell_to_world(water))
	ship.take_damage(99999, "siege", 1)
	check(ship not in w.units and fx._wrecks.size() == 1 and fx._explosions.back().water and fx._craters.size() == 1, "Sinking ship leaves the simulation immediately and makes no crater")
	var heli := w.spawn_unit(0, "transport_heli", map.cell_to_world(land))
	var losses: int = w.team_state[0].stats.units_lost
	heli.take_damage(99999, "siege", 1)
	check(heli not in w.units and fx._falling.size() == 1, "Airborne hull falls independently of the removed aircraft")
	fx._process(0.2)
	await get_tree().process_frame
	var impact: Vector2 = fx._falling[0].end
	map.set_tile(map.world_to_cell(impact), GameData.TileType.DIRT)
	var witness := w.spawn_unit(0, "gi", impact)
	fx._process(0.4)
	check(fx._falling.is_empty() and fx._craters.size() == 2 and witness.hp == witness.max_hp and w.team_state[0].stats.units_lost == losses + 1, "Crash lands once without damage or a second kill")
	await get_tree().process_frame
	fx._process(1.2)
	await get_tree().process_frame
	fx._process(18.0)
	check(fx._wrecks.is_empty() and fx._craters.size() == 2 and fx._tracks.is_empty(), "Ground scars outlast wrecks and dust")
	fx.clear_all()
	check(fx._craters.is_empty(), "Ground scars reset with the battle")
	w.notify_under_attack(yard)
	var count := w.battle_log.size()
	w.notify_under_attack(yard)
	check(w.battle_log.size() == count and w.battle_log.front().pos == yard.position, "Repeated hits at the same location merge")
	for i in 32: w.log_event("Event %d" % i, center, Color.GOLD)
	w.camera.jump_to(Vector2.ZERO)
	await get_tree().process_frame
	mouse_at_pixel(hud._log_toggle.get_global_rect().get_center())
	await get_tree().process_frame
	await get_tree().process_frame
	var log_list := hud._log_list
	check(log_list.visible and log_list.item_count == 30 and log_list.get_item_text(0).ends_with("Event 31"), "Battle log opens newest first with 30 records")
	mouse_at_pixel(log_list.global_position + log_list.get_item_rect(0).get_center() + Vector2(17,10))
	check(w.camera.position.is_equal_approx(center), "Clicking a report moves the camera to its original position")
	var ambient := AudioSynth.ambience
	for tile in [GameData.TileType.WATER, GameData.TileType.MARSH, GameData.TileType.DUNE, GameData.TileType.SNOW, GameData.TileType.HIGHLAND, GameData.TileType.LAVA]:
		map.set_tile(water, tile)
		var previous := ambient.current
		ambient.sample(map, map.cell_to_world(water))
		var clip: AudioStreamWAV = ambient._voices[0].stream
		check(ambient.current != previous and clip.loop_mode == AudioStreamWAV.LOOP_FORWARD and clip.loop_end * 2 == clip.data.size(), "Looping terrain audio · " + ambient.current)
	AudioSynth.stop_battle_audio()
	check(ambient.current == "" and ambient._voices.all(func(p): return not p.playing), "Leaving battle stops both ambient voices")
	main._restart_match()
	check(w.battle_log.is_empty() and not log_list.visible and log_list.item_count == 0, "Restart clears battle reports")
	check(w.save_match(), "Save before a new event")
	w.log_event("After save", center, Color.RED)
	check(w.load_match() and w.battle_log.is_empty(), "Loading clears events from the previous timeline")

func verify_unit_effects() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	check(w.camera.zoom.is_equal_approx(RTSCamera.FIELD_ZOOM), "New matches use the battlefield zoom")
	var yard := w.find_first_building(0, "con_yard")
	var base := yard._sprite.position.y + yard._visual_size.y * 0.5
	yard.reveal_construction()
	yard._process(0.3)
	check(yard._sprite.region_enabled and is_equal_approx(yard._sprite.position.y + yard._sprite.region_rect.size.y * yard._sprite.scale.y * 0.5, base), "Construction reveal preserves ground contact")
	yard._process(0.3)
	check(not yard._sprite.region_enabled, "Construction completes with full artwork")
	var pos := yard.position + Vector2(100,0)
	var tank := w.spawn_unit(0, "grizzly_tank", pos)
	tank._update_facing(0.1, false)
	tank.position += Vector2(16,0)
	tank._update_facing(0.1, true)
	check(w.fx._tracks.size() == 1, "Moving armor leaves tracks")
	var soldier := w.spawn_unit(1, "conscript", tank.position + Vector2(90,0))
	soldier._move_direct(Vector2.RIGHT, 0.1)
	soldier._update_facing(0.1, true)
	var step := soldier._hull_sprite.frame
	soldier._move_direct(Vector2.RIGHT, 0.1)
	soldier._update_facing(0.1, true)
	check(step > 0 and soldier._hull_sprite.frame != step, "Infantry advance through walking poses")
	soldier._aim_and_fire(tank, soldier.get_active_weapon(), 1.0)
	soldier._update_facing(0.04, false)
	check(soldier._hull_sprite.frame_coords.x == SpriteAtlas.FIRING_FRAME, "Firing interrupts the walking pose")
	soldier._update_facing(0.2, false)
	soldier._update_facing(0.04, false)
	check(soldier._hull_sprite.frame_coords.x == 0 and soldier._hull_sprite.position.length() < 0.5, "Infantry return to standing after recoil")
	tank._aim_and_fire(soldier, tank.get_active_weapon(), 1.0)
	tank._update_facing(0.05, false)
	check(tank._turret_sprite.position != tank._turret_rest, "Firing starts recoil")
	tank._update_facing(0.2, false)
	check(tank._turret_sprite.position == tank._turret_rest, "Turret returns to its mount without drift")
	tank.take_damage(5, "bullet", 1, soldier)
	check(tank._direction_left > 0 and tank._hit_direction == Vector2.RIGHT, "Incoming fire shows the attack bearing")
	soldier.position = tank.position - Vector2.RIGHT * 90
	tank._process(0.6)
	check(tank._direction_left == 0 and tank._hit_direction == Vector2.RIGHT, "Indicator expires without tracking the shooter")
	soldier.take_damage(5, "bullet", 0)
	soldier._update_facing(0.05, false)
	check(soldier._hull_sprite.frame_coords.x == SpriteAtlas.KNEEL, "Hit infantry take cover")
	soldier._advance_status(0.22)
	soldier._update_facing(0.22, false)
	check(soldier._hull_sprite.frame_coords.x == SpriteAtlas.PRONE, "Hit infantry drop prone")
	soldier._advance_status(0.4)
	soldier._update_facing(0.4, false)
	check(soldier._hull_sprite.frame_coords.x == SpriteAtlas.RISE, "Infantry rise from cover")
	soldier.take_damage(9999, "bullet", 0)
	check(w.fx._wrecks.size() == 1, "Visible casualty leaves a temporary ground effect")
	w.fx._process(8.0)
	check(w.fx._wrecks.is_empty() and w.fx._tracks.is_empty(), "Temporary ground effects expire")
	var house := w.find_first_building(8, "outpost")
	var origin := house.position
	EntityBase.Logistics.board(w.spawn_unit(0, "gi", origin), house)
	house.take_damage(9999, "siege", 1)
	var survivor := w.units.back() as Unit
	check(survivor.entity_id == "gi" and survivor.order_mode == Unit.OrderMode.MOVE and survivor.target_pos.distance_to(origin) > survivor.position.distance_to(origin), "Survivors run clear of a collapsing house")
	check(w.fx._wrecks.size() == 1 and w.fx._wrecks[0].has("size"), "Building leaves a collapsing facade")
	w.fx._process(12.1)
	check(w.fx._wrecks.is_empty(), "Rubble fades after twelve seconds")
	var factory := w.place_building(0, "war_factory", Vector2i(30,30), true)
	check(w.production.spawn_produced_unit(0, "grizzly_tank", factory), "Factory has room to deploy")
	var produced := w.units.back() as Unit
	var exit := produced.position
	check(factory.machinery.door_time > 0 and produced._exit_offset != Vector2.ZERO, "Factory opens its door at rollout")
	produced._update_facing(0.25, false)
	produced._update_facing(0.4, false)
	factory._process(0.9)
	check(factory.machinery.door_time == 0 and produced.position == exit and produced._hull_sprite.position.is_zero_approx() and produced._turret_sprite.position.is_equal_approx(produced._turret_rest), "Rollout finishes without moving the logical spawn or turret mount")
	EntityBase.Logistics._restore(produced, 1.0)
	check(produced._weld_left > 0, "Vehicle service starts welding")
	produced._update_facing(0.2, false)
	check(produced._weld_left == 0, "Welding ends when service stops")
	var radar := w.place_building(0, "radar", Vector2i(34,30), true)
	var angle := radar.machinery.clock
	w.team_state[0].blackout = 1.0
	radar._process(0.1)
	check(radar.machinery.clock == angle, "Radar stops during a blackout")
	w.team_state[0].blackout = 0.0
	w.team_state[0].power_produced = 9999
	radar._process(0.1)
	check(radar.machinery.clock > angle, "Radar resumes on power restoration")
	var gun := w.place_building(0, "pillbox", Vector2i(37,30), true)
	var target := w.spawn_unit(1, "conscript", gun.position + Vector2.LEFT * 110)
	gun._process_defense_weapon(0.05)
	var shot: Dictionary = w.fx._projectiles.back()
	check(shot.target == target and shot.pos.is_equal_approx(gun.visual_muzzle()) and shot.pos.x < gun.position.x, "Defense fire starts at the aimed barrel")
	gun.machinery.advance(0.2, true)
	check(gun.machinery.kick == 0 and gun.visual_muzzle().x < shot.pos.x, "The barrel settles after recoil")
	w.fx.phase_shift(produced, exit, exit + Vector2.RIGHT * 100)
	w.fx.transfer_ore(exit, factory.position, true)
	check(w.fx._echoes.size() == 2 and w.fx._transfers.size() == 1, "Visible teleport endpoints and ore transfer are animated")
	w.fx._process(Unit.UNLOAD_SECONDS + 0.5)
	check(w.fx._echoes.is_empty() and w.fx._transfers.is_empty(), "Transfer effects expire")

func click_menu(panel: Control, caption: String) -> void:
	for button in panel.find_children("*", "Button", true, false):
		if button.text == caption and button.is_visible_in_tree():
			mouse_at_pixel(button.get_global_rect().get_center())
			return
	check(false, "Missing menu button: " + caption)

func verify_lobby_and_hud() -> void:
	var lobby := main._lobby_screen
	await get_tree().process_frame
	check(controls_fit(lobby), "Lobby fits design viewport")
	check(lobby._backdrop.texture.resource_path == "res://art/armored_sunset.png", "Main menu shows the red tank")
	click_menu(lobby._menu, tr("MENU_SKIRMISH"))
	await get_tree().process_frame
	check(lobby._setup.visible and not lobby._menu.visible, "Skirmish button opens setup")
	check(lobby._backdrop.texture.resource_path == "res://art/armored_dawn.png", "Skirmish setup shows the blue harbor")
	var roster := lobby._roster
	var rows := roster.rows
	await get_tree().process_frame
	var panel_rect: Rect2 = lobby._setup.get_child(0).get_global_rect()
	check(rows[0].team.disabled and rows[0].team.text == "1", "Player always commands team one alone")
	_set_opponents(lobby, 7)
	await get_tree().process_frame
	await get_tree().process_frame
	check(controls_fit(lobby) and rows[7].row.is_visible_in_tree() and rows[7].row.get_viewport() == lobby.get_viewport(), "Eight seats fit directly on the skirmish page")
	check(roster.seats.size() == 8 and not lobby._start_btn.disabled, "Eight seats configurable")
	var coalition: CheckBox = lobby._setup.find_children("*", "CheckBox", true, false).filter(func(b): return b.text == "电脑联军")[0]
	check(coalition.button_pressed and rows[7].team.disabled and rows[7].team.text == "2" and roster.resolved_seats().slice(1).all(func(s): return s.side == 1), "Enemy AI share one team by default")
	coalition.button_pressed = false
	check(rows[7].team.text == "8" and rows.slice(1).all(func(row): return not row.team.disabled and row.team.get_item_text(0) == "2"), "Manual teams exclude team one for every AI")
	_select(rows[2].team, 3)
	coalition.button_pressed = true
	check(roster.resolved_seats()[2].side == 1 and roster.seats[2].side == 4, "Coalition preserves the custom computer teams")
	_select(lobby._map_picker, 1)
	await get_tree().process_frame
	check(rows[7].spawn.text == "东岸偏南" and controls_fit(lobby), "Polar Sound fits all eight seats")
	var preview := lobby._map_preview_rect
	check(preview.texture != null and rows[7].row.get_global_rect().end.x < preview.global_position.x and panel_rect.encloses(preview.get_global_rect()), "Map preview fits to the right of the roster")
	click_menu(lobby._setup, tr("MENU_GUIDE"))
	await get_tree().process_frame
	var guide := lobby.find_children("*", "AcceptDialog", true, false).filter(func(d): return d.title == tr("MENU_GUIDE"))[0] as AcceptDialog
	check(guide.visible and guide.size.x <= lobby.size.x and guide.size.y <= lobby.size.y, "Guide opens within the screen")
	guide.get_ok_button().pressed.emit()
	await get_tree().process_frame
	check(not guide.visible and lobby._setup.visible, "Closing guide returns to setup")
	_select(rows[2].spawn, 1)
	check(roster.seats[1].spawn == 2 and roster.seats[2].spawn == 1 and rows[1].spawn.selected == 2, "Occupied spawns swap without duplicates")
	_select(rows[2].spawn, 2)
	_select(rows[7].style, 2)
	_select(lobby._map_picker, 2)
	await get_tree().process_frame
	check(rows[7].spawn.text == "南岸偏东" and lobby._setup.get_child(0).get_global_rect() == panel_rect, "Changing map and count keeps the roster in place and updates spawn names")
	_select(lobby._map_picker, 0)
	_select(rows[0].country, GameData.ALL_COUNTRIES.find("韩国"))
	_select(rows[1].country, GameData.ALL_COUNTRIES.find("伊拉克"))
	check(rows[0].country.tooltip_text.contains("黑鹰战机") and rows[1].country.tooltip_text.contains("辐射工兵") and rows[0].country.get_popup().get_item_tooltip(GameData.ALL_COUNTRIES.find("俄罗斯")).contains("磁暴坦克"), "Roster shows national specialties")
	var seats := roster.seats.duplicate(true)
	_set_opponents(lobby, 1)
	_set_opponents(lobby, 7)
	check(roster.seats == seats, "Reducing then restoring the roster keeps every seat's choices")
	seats = roster.resolved_seats()
	_select(rows[0].country, GameData.ALL_COUNTRIES.find("美国"))
	_select(rows[1].country, GameData.ALL_COUNTRIES.find("俄罗斯"))
	_select(rows[7].style, 1)
	_set_opponents(lobby, 1)
	click_menu(lobby._setup, tr("MENU_BACK"))
	check(lobby._menu.visible and not lobby._setup.visible, "Back returns to the main menu")
	check(lobby._backdrop.texture.resource_path == "res://art/armored_sunset.png", "Back restores the red tank")
	var dialog := preload("res://scripts/ui/dialogs/settings.gd").new()
	lobby.add_child(dialog)
	dialog.popup_centered()
	var key_button: Button = dialog.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("action", 0) == KEY_A)[0]
	key_button.pressed.emit()
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_S
	dialog._input(key)
	check(dialog.waiting == key_button and not dialog.draft.has(KEY_A), "Reject conflicting key assignments")
	var free_key: int = range(KEY_A, KEY_Z + 1).filter(func(k): return not Profile.COMMANDS.has(k))[0]
	key.keycode = free_key
	dialog._input(key)
	dialog.confirmed.emit()
	dialog.hide()
	var disk := ConfigFile.new()
	check(disk.load(Profile.FILE) == OK and disk.get_value("options", "keys")[KEY_A] == free_key and Profile.command(free_key) == KEY_A and Profile.command(KEY_A) == 0, "Key reassignment persists")
	for map in GameData.MAPS:
		main._start_match({"map_id":map.id, "seed":7331, "seats":seats, "ai_difficulty":"brutal"})
		await get_tree().process_frame
		check(w.commanders.size() == 7 and w.buildings.size() == {"ring_road":27, "metro":67}.get(map.id, 19) and w.units.size() == 24 and w.count_building_type(8, "airstrip") == 1, "Eight bases and a neutral airstrip · " + map.id)
		check(w.allied(1, 2) and not w.allied(0, 2) and not w.fog_of_war.is_cell_visible(w.spawn_points[2]), "Player has no coalition vision · " + map.id)
		_check_large_map(map.id)
	# The formation test below requires unobstructed ground at its fixed waypoints.
	main._start_match({"map_id":"iron_fortress", "seed":7331, "seats":seats, "ai_difficulty":"brutal"})
	await get_tree().process_frame
	check(BattleMap.size_for("ring_road", 4) == 84 and BattleMap.size_for("ring_road", 5) == 168 and BattleMap.size_for("coral_sea", 2) == 168, "Map scale follows game size and naval layout")
	check(controls_fit(hud) and hud._repair_btn.text.contains(Profile.key_name(KEY_K)), "Battle HUD fits and shows the repair shortcut")
	var left_edge := hud.get_viewport_rect().size.x - RTSCamera.SIDEBAR_WIDTH
	check(hud._sidebar.global_position.x == left_edge and hud._pages.main.scroll.get_global_rect().end.y >= hud.size.y - 15 and not hud._selection_panel.visible, "Production runs to the bottom with no idle command block")
	hud._on_status_message("雷达系统已上线".repeat(20), Color.WHITE)
	await get_tree().process_frame
	var banner := hud._alert_label
	check(banner.get_line_count() > 1 and banner.get_global_rect().end.x < left_edge, "Long reports wrap before the sidebar")
	hud._on_status_message("雷达系统已上线", Color.WHITE)
	await get_tree().process_frame
	var ink := banner.get_theme_font("font").get_string_size(banner.text, HORIZONTAL_ALIGNMENT_LEFT, -1, banner.get_theme_font_size("font_size"))
	check(banner.get_line_count() == 1 and absf(banner.size.x - ink.x - banner.get_theme_stylebox("normal").get_minimum_size().x) <= 1, "Short reports shrink back to text and frame padding")
	var icon: Button = hud._item_slots[0].btn
	icon.mouse_entered.emit()
	check(hud._tooltip_label.visible and not hud._selection_panel.visible, "Build details appear on hover")
	icon.mouse_exited.emit()
	check(not hud._tooltip_label.visible and not hud._selection_panel.visible, "Leaving a build icon clears the hover readout")
	w.selected_entities.assign([w.get_team_units(0)[0]])
	hud._refresh_hud()
	check(hud._selection_panel.visible and hud._cmd_deploy_btn.visible, "Selected infantry expose their deploy action")
	w.selected_entities.clear()
	hud._refresh_hud()
	var power: Button = hud._item_slots.filter(func(slot): return slot.id == "power_plant")[0].btn
	var point := power.get_global_rect().get_center()
	var cash := w.get_credits(0)
	mouse_at_pixel(point)
	w._process_queues(0.5)
	var paid := cash - w.get_credits(0)
	check(paid > 0 and w.get_item_queue_count(0, "power_plant") == 1 and not w._box_selecting, "Sidebar click queues production without selecting the field")
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT)
	w._process_queues(0.5)
	check(w.get_active_queue_entry(0, "building").get("paused", false) and w.get_credits(0) == cash - paid, "First right click holds production and spending")
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT)
	check(w.get_queue_size(0, "building") == 0 and w.get_credits(0) == cash, "Second right click cancels and refunds paid credits")
	mouse_at_pixel(hud._repair_btn.get_global_rect().get_center())
	check(w.cursor_mode == BattleWorld.CursorMode.REPAIR, "Repair button and hotkey activate the same tool")
	mouse_at_pixel(hud._sell_btn.get_global_rect().get_center())
	check(w.cursor_mode == BattleWorld.CursorMode.SELL and not hud._repair_btn.button_pressed, "Sell button replaces repair without issuing a map order")
	w.cancel_action()
	var friend := w.get_team_units(2)[0]
	friend.take_damage(100, "siege", 1)
	check(friend.hp == friend.max_hp and w.find_best_target(friend.position, 100, 1, true) == null, "No targeting or damage across alliance")
	var ai := w.commanders[3] as SkirmishAI
	ai._observe()
	check(ai._contacts.is_empty(), "Unscouted bases hidden from AI")
	var scout := w.get_team_units(3)[0]
	scout.position = w.buildings[0].position + Vector2(70, 0)
	ai._observe()
	check(w.buildings[0] in ai._contacts, "Scout reveals enemy")
	for controller in w.commanders.values(): controller._tick_ai()
	w._process_queues(10.0)
	for controller in w.commanders.values(): controller._tick_ai()
	check(w.get_team_buildings(7).size() > 1, "Last AI can build")
	var squad := w.get_team_units(0)
	var tank := w.spawn_unit(0, "ifv", squad[0].position + Vector2(0, 64))
	squad.append(tank)
	w.control_groups[1] = squad
	w._select_control_group(1)
	w.formation = 3
	w.handle_click(Vector2(1300, 1150))
	w.handle_click(Vector2(1450, 1150), true)
	check(tank.pace == squad[0].move_speed and tank.orders.size() == 1 and tank.target_pos - squad[0].target_pos == tank.position - squad[0].position, "Mixed formation and queued waypoint")
	squad[1].issue(Unit.OrderMode.FOLLOW, tank)
	squad[2].issue(Unit.OrderMode.PATROL, squad[2].position + Vector2(90, 0))
	var engineer := w.spawn_unit(0, "engineer", tank.position)
	engineer.order_attack(w.buildings[1])
	tank.iron_curtain_timer = 8.0
	w.fx.launch_weather_storm(friend.position, 1)
	w._next_autosave = 0.0
	w._process(0.01)
	w.finish_autosave()
	check(FileAccess.file_exists(w.AUTO_PATH), "Automatic save")
	check(w.save_match(w.SAVE_PATH) and w.save_match(w.SAVE_PATH), "Manual slot can be overwritten")
	main._start_match({"seed": 111})
	await get_tree().process_frame
	var pause_button: Button = hud.get_node("%TopRow").get_child(-1)
	check(pause_button.size == hud._mute_btn.size and pause_button.tooltip_text.contains("暂停"), "Header sound and pause buttons match")
	w._add_to_selection(w.get_team_units(0)[0])
	w.command(KEY_K)
	press_key(KEY_ESCAPE)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and not w.selected_entities.is_empty(), "Escape cancels the active tool first")
	press_key(KEY_ESCAPE)
	press_key(KEY_ESCAPE)
	check(w.selected_entities.is_empty() and not get_tree().paused and not hud._pause_overlay.visible, "Escape clears selection without opening the pause menu")
	mouse_at_pixel(pause_button.get_global_rect().get_center())
	press_key(KEY_ESCAPE)
	check(not get_tree().paused and not hud._pause_overlay.visible, "Escape dismisses an open pause menu")
	mouse_at_pixel(pause_button.get_global_rect().get_center())
	await get_tree().process_frame
	check(get_tree().paused and controls_fit(hud), "Pause menu fits viewport")
	_check_audio_controls()
	var load_button: Button = hud._pause_overlay.find_children("*", "Button", true, false).filter(func(b): return b.text == "读取战局")[0]
	load_button.pressed.emit()
	var picker := hud.get_child(-1) as AcceptDialog
	var auto_slot: Button = picker.find_children("*", "Button", true, false).filter(func(b): return b.text.begins_with("自动存档"))[0]
	check(picker.visible and not auto_slot.disabled and auto_slot.text.contains("$"), "Save previews open while paused")
	auto_slot.pressed.emit()
	check(not get_tree().paused and not hud._pause_overlay.visible, "Loading from pause resumes battle")
	check(w.team_state[0].country == "韩国" and w.team_state[1].country == "伊拉克", "Countries and standard rules persist")
	check(w.commanders.size() == 7 and w.control_groups[1].size() == 4 and w.selected_entities.size() == 4, "Restores all seats and groups")
	squad = w.get_team_units(0)
	check(squad[1].leader == squad[3] and squad[3].orders.size() == 1 and squad[2].order_mode == Unit.OrderMode.PATROL, "Restores patrol, follow and queue")
	check(squad[4].target_entity == w.buildings[1] and squad[3].iron_curtain_timer == 8.0 and w.fx._storms.size() == 1, "Restores engineer, shield and active effects")
	main._restart_match()
	check(w.match_config.seed == 7331 and w.commanders.size() == 7 and w.elapsed_time == 0, "Restart uses loaded setup")
	for b in w.buildings.duplicate():
		if b.team != 0: b.take_damage(99999, "siege", 0)
	w._check_win_loss()
	check(w.match_ended and hud._end_overlay.title.text == "对战胜利" and hud._end_overlay.subtitle.text == "VICTORY", "Solo player wins when all coalition bases fall")
	check(hud._eliminations.get_child_count() == 7, "All seven defeated commanders keep separate banners on the victory screen")
	var aligned := true
	for label in hud._end_overlay.ranking.get_children():
		var commander: bool = label.get_index() % hud._end_overlay.ranking.columns == 1
		aligned = aligned and label.horizontal_alignment == (HORIZONTAL_ALIGNMENT_LEFT if commander else HORIZONTAL_ALIGNMENT_CENTER)
	check(aligned, "Only the commander column is left aligned, including its header")
	main._show_lobby()

func _check_large_map(id: String) -> void:
	var map := w.battle_map
	var min_distance := INF
	var served := true
	for c in w.spawn_points:
		for other in w.spawn_points:
			if c != other: min_distance = minf(min_distance, c.distance_to(other))
		var mine := map.find_nearest_ore_cell(map.cell_to_world(c), 15)
		served = served and mine.x >= 0 and map.can_walk_between(map.find_nearest_walkable(c), mine)
	check(map.side == 168 and min_distance >= 45 and served, "Separated bases with accessible ore · " + id)
	if id not in ["coral_sea", "polar_sound", "split_coast", "tidal_bay"]: return
	if id in ["coral_sea", "polar_sound"]:
		check(map.grid.count(GameData.TileType.WATER) > map.grid.size() / 2, "Open sea covers most of the map · " + id)
	var exits: Array[Vector2] = []
	for t in 8:
		var base := w.spawn_points[t]
		for dy in range(-10,11):
			for dx in range(-10,11):
				var p := base + Vector2i(dx,dy)
				if w.can_place_building(t, "dock", p):
					exits.append(map.cell_to_world(map.water_exit(p)))
					break
			if exits.size() > t: break
		if exits.size() <= t: break
	var connected := exits.size() == 8
	for dest in exits.slice(1):
		var route := map.water_route(exits[0], dest, false)
		connected = connected and not route.is_empty() and route[-1] == dest
	check(connected, "All eight starting docks share a navigable sea · " + id)

func verify_primary_and_unload() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	w.camera.edge_scroll_enabled = false
	var yard := w.find_first_building(0, "con_yard")
	w.camera.jump_to(yard.position)
	mouse_order(yard.position)
	await get_tree().process_frame
	await get_tree().process_frame
	var label := hud._selection_detail
	var detail := label.get_global_rect()
	var deploy := hud._cmd_deploy_btn.get_global_rect()
	var width := label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x
	check(width <= detail.size.x or label.get_line_count() > 1, "Long construction yard instructions wrap next to the deploy button")
	check(hud._cmd_deploy_btn.is_visible_in_tree() and detail.end.x <= deploy.position.x and hud._selection_panel.get_global_rect().encloses(deploy), "Construction yard details leave room for the deploy button")
	mouse_order(yard.position, MOUSE_BUTTON_RIGHT)
	var first := w.place_building(0, "barracks", Vector2i(16, 62), true)
	var second := w.place_building(0, "barracks", Vector2i(21, 62), true)
	w.place_building(0, "power_plant", Vector2i(10, 62), true)
	w.place_building(0, "power_plant", Vector2i(10, 66), true)
	w.place_building(0, "airfield", Vector2i(12, 62), true)
	w.camera.jump_to(first.position)
	await get_tree().process_frame
	await get_tree().process_frame
	var icons: Array = hud._item_slots.slice(0, 2).map(func(slot): return slot.btn.get_global_rect())
	check(icons[0].end.x <= icons[1].position.x and icons[0].position.y == icons[1].position.y and hud._radar_frame.get_global_rect().end.y <= icons[0].position.y, "Radar above two columns of production icons")
	w.place_building(0, "chronosphere", Vector2i(26, 62), true)
	hud._refresh_hud()
	await get_tree().process_frame
	await get_tree().process_frame
	var support: Button = hud._power_buttons.chronosphere
	check(support.is_visible_in_tree() and support.text.ends_with(tr("HUD_CHARGING")) and ":" not in support.tooltip_text and hud._item_slots.slice(0, 2).map(func(slot): return slot.btn.get_global_rect()) == icons, "Support charge status has no timer and keeps icons in place")
	mouse_order(second.position)
	check(w.selected_entities == [second] and first.is_primary and not second.is_primary, "First click inspects a secondary barracks")
	mouse_order(second.position)
	check(w.selected_entities == [second] and second.is_primary and not first.is_primary, "Second click switches the primary barracks")
	mouse_order(second.position, MOUSE_BUTTON_RIGHT)
	var carrier := w.spawn_unit(0, "ifv", first.position + Vector2(0, 120))
	var house := w.find_first_building(GameData.Team.NEUTRAL, "outpost")
	for host: EntityBase in [carrier, house]:
		w.camera.jump_to(host.position)
		check(EntityBase.Logistics.board(w.spawn_unit(0, "gi", host.position), host), "Board " + host.entity_id)
		mouse_order(host.position)
		check(w.selected_entities == [host] and host.passengers.size() == 1, "First click selects loaded " + host.entity_id)
		mouse_order(host.position)
		check(host.passengers.is_empty() and w.units.back().entity_id == "gi", "Second click unloads " + host.entity_id)
		if host == carrier:
			check(w.selected_entities == [carrier], "Unloading keeps the vehicle selected")
			mouse_order(host.position, MOUSE_BUTTON_RIGHT)
		else:
			check(house.team == GameData.Team.NEUTRAL and w.selected_entities.is_empty(), "Evacuation releases the neutral building and clears selection")

func verify_building_unlocks() -> void:
	for faction in ["allied", "soviet"]:
		main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":faction, "starting_credits":10000})
		w.camera.edge_scroll_enabled = false
		var radar := "airfield" if faction == "allied" else "radar"
		var radar_name: String = GameData.BUILDINGS[radar].name
		var ids := hud._item_slots.map(func(slot): return slot.id)
		check(ids.slice(0, 3) == ["power_plant", "refinery", "barracks"] and ids.find("war_factory") < ids.find("tech_center") and ids.find(radar) < ids.find("tech_center"), "Construction order follows prerequisites · " + faction)
		var dock_slot: Dictionary = hud._item_slots[ids.find("dock")]
		var dock: Button = dock_slot.btn
		var lab: Button = hud._item_slots[ids.find("tech_center")].btn
		await get_tree().process_frame
		await get_tree().process_frame
		dock.mouse_entered.emit()
		check(dock.disabled and "矿石精炼厂" in hud._tooltip_label.text, "Dock explains missing refinery")
		check(dock_slot.icon.material is ShaderMaterial and dock_slot.name_label.modulate != Color.WHITE and dock_slot.cost_label.get_theme_color("font_color").s < 0.1, "Locked dock has a grayscale portrait and muted labels")
		dock.mouse_exited.emit()
		var scroll: ScrollContainer = hud._pages.main.scroll
		scroll.ensure_control_visible(lab)
		await get_tree().process_frame
		mouse_at_pixel(lab.get_global_rect().get_center())
		check(lab.disabled and "战车工厂" in hud._alert_label.text and radar_name in hud._alert_label.text, "Locked lab click names both requirements · " + faction)
		w.place_building(0, "power_plant", Vector2i(8,60), true)
		w.place_building(0, "refinery", Vector2i(15,60), true)
		w.place_building(0, "barracks", Vector2i(6,63), true)
		w.place_building(0, "war_factory", Vector2i(16,64), true)
		lab.mouse_entered.emit()
		check(not dock.disabled and lab.disabled and radar_name in hud._tooltip_label.text and "战车工厂" not in hud._tooltip_label.text, "Only missing radar provider remains · " + faction)
		check(dock_slot.icon.material == null and dock_slot.name_label.modulate == Color.WHITE and dock_slot.cost_label.get_theme_color("font_color") == Color("ffcf60"), "Unlock restores the portrait and gold price")
		lab.mouse_exited.emit()
		w.place_building(0, radar, Vector2i(6,56), true)
		mouse_at_pixel(lab.get_global_rect().get_center())
		w._process_queues(60)
		mouse_at_pixel(lab.get_global_rect().get_center())
		check(not lab.disabled and w.get_ready_building(0) == "tech_center" and w.cursor_mode == BattleWorld.CursorMode.PLACE_BUILDING, "Unlocked lab enters placement from sidebar · " + faction)
		mouse_order(w.battle_map.cell_to_world(Vector2i(12,58)))
		check(w.has_building_type(0, "tech_center"), "Lab placed on land · " + faction)
		scroll.ensure_control_visible(dock)
		await get_tree().process_frame
		mouse_at_pixel(dock.get_global_rect().get_center())
		w._process_queues(60)
		mouse_at_pixel(dock.get_global_rect().get_center())
		var shore := w.battle_map.cell_to_world(Vector2i(13,53))
		w.camera.jump_to(shore)
		await get_tree().process_frame
		var deep := w.battle_map.cell_to_world(Vector2i(13,46))
		check(w.battlefield_cursor(deep) == Control.CURSOR_FORBIDDEN and w.battlefield_cursor(shore) == Control.CURSOR_CROSS, "Dock cursor matches deep water and shore previews")
		mouse_order(deep)
		check(w.get_ready_building(0) == "dock" and hud._alert_label.text == tr("ORDER_DOCK_HINT"), "Deep water keeps the paid dock ready")
		var far := w._get_placement_origin(w.battle_map.cell_to_world(Vector2i(62,53)), "dock")
		check(w.production.placement_error(0, "dock", far) == tr("ORDER_TOO_FAR"), "Shore alignment respects construction radius")
		var preview := w._get_placement_origin(shore, "dock")
		check(w.can_place_building(0, "dock", preview) and not w.can_place_building(0, "dock", Vector2i(12,52)), "Water click previews a legal land footprint")
		var blocker := w.spawn_unit(0, "engineer", w.battle_map.cell_to_world(preview))
		var shifted := w._get_placement_origin(shore, "dock")
		check(shifted != preview and w.can_place_building(0, "dock", shifted), "Shore alignment skips occupied land")
		w._remove_entity(blocker)
		mouse_order(shore)
		var built := w.find_first_building(0, "dock")
		check(built != null and built.grid_origin == preview and w.can_queue_item(0, "ferry"), "Dock lands at preview with ship production · " + faction)
	main._start_match({"map_id":"ore_valley", "seed":2026})
	w.place_building(0, "refinery", Vector2i(15,60), true)
	hud._on_slot_left_click("dock", false)
	check(w.get_queue_size(0, "building") == 0 and "水域" in hud._alert_label.text, "Land-only map rejects unusable shipyard before charging")

func verify_production_tabs() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":"allied"})
	await get_tree().process_frame
	await get_tree().process_frame
	var tabs := hud._tab_buttons
	check(not tabs.main.disabled and not tabs.defense.disabled and tabs.infantry.disabled and tabs.vehicle.disabled, "A yard opens only construction and defenses")
	mouse_at_pixel(tabs.infantry.get_global_rect().get_center())
	press_key(KEY_E)
	check(hud.active_tab == "main" and tabs.infantry.mouse_default_cursor_shape == Control.CURSOR_FORBIDDEN, "Locked infantry ignores mouse and E")
	w.place_building(0, "power_plant", Vector2i(6,62), true)
	w.enqueue_item(0, "barracks")
	w._process_queues(0.5)
	check(tabs.infantry.disabled and w.get_queue_size(0,"building") == 1, "Building a barracks does not enable infantry early")
	w._process_queues(60)
	check(tabs.infantry.disabled and w.get_ready_building(0) == "barracks", "An unplaced barracks is not a producer")
	var first := w.place_building(0, "barracks", Vector2i(12,58))
	mouse_at_pixel(tabs.infantry.get_global_rect().get_center())
	check(hud.active_tab == "infantry" and not tabs.infantry.disabled, "Placed barracks enables infantry clicks")
	var second := w.place_building(0, "barracks", Vector2i(16,62), true)
	w.sell_building(first)
	check(hud.active_tab == "infantry", "A second barracks keeps the current tab active")
	w.capture_building(second, 1)
	check(tabs.infantry.disabled and hud.active_tab == "main", "Capture of the last barracks closes its page")
	w.capture_building(second, 0)
	press_key(KEY_E)
	check(hud.active_tab == "infantry", "Recapture restores the hotkey")
	second.take_damage(99999, "siege", 1)
	check(tabs.infantry.disabled and tabs.main.button_pressed, "Destroyed barracks locks infantry immediately")
	var dock := w.place_building(0, "dock", Vector2i(12,54), true)
	press_key(KEY_R)
	check(tabs.vehicle.button_pressed and hud._vehicle_buttons.naval.button_pressed, "Shipyard alone enables the naval page")
	w.sell_building(dock)
	check(tabs.vehicle.disabled and tabs.main.button_pressed and not hud._vehicle_groups.visible, "Removing the last vehicle producer closes its subgroups")
	var airfield := w.place_building(0, "airfield", Vector2i(16,62), true)
	w.find_first_building(0, "con_yard").take_damage(99999, "siege", 1)
	check(tabs.main.disabled and tabs.defense.disabled and tabs.vehicle.button_pressed and hud._vehicle_buttons.air.button_pressed, "After losing the yard only the surviving airfield stays active")
	w.sell_building(airfield)
	check(tabs.values().all(func(tab): return tab.disabled and not tab.button_pressed) and hud._pages.values().all(func(page): return not page.scroll.visible), "No production facilities leaves all tabs disabled")

func verify_vehicle_groups() -> void:
	main._start_match({"map_id":"tidal_bay", "seed":2026, "player_faction":"allied"})
	w.camera.edge_scroll_enabled = false
	press_key(KEY_R)
	check(hud.active_tab == "main" and hud._tab_buttons.vehicle.disabled, "R cannot open an empty vehicle page")
	w.place_building(0, "war_factory", Vector2i(16,61), true)
	press_key(KEY_R)
	await get_tree().process_frame
	await get_tree().process_frame
	var land: Button = hud._vehicle_buttons.vehicle
	var sea: Button = hud._vehicle_buttons.naval
	var air: Button = hud._vehicle_buttons.air
	check(hud._vehicle_groups.visible and hud._vehicle_groups.get_children() == [land, sea, air] and [land.text, sea.text, air.text] == ["陆军", "海军", "空军"], "R shows land, sea and air in order")
	mouse_at_pixel(sea.get_global_rect().get_center())
	check(land.button_pressed and "船厂" in sea.tooltip_text and "空指部" in air.tooltip_text and sea.mouse_default_cursor_shape == Control.CURSOR_FORBIDDEN, "Locked group stays inactive and names its requirement")
	check(not land.disabled and sea.disabled and air.disabled and hud._item_slots.all(func(s): return GameData.production_track(s.id) == "vehicle"), "Factory enables only land units")
	var dock := w.place_building(0, "dock", Vector2i(12,54), true)
	mouse_at_pixel(sea.get_global_rect().get_center())
	var ships := hud._item_slots.map(func(s): return s.id)
	check(sea.button_pressed and "ferry" in ships and "cutter" in ships and "wing" not in ships and air.disabled, "Shipyard unlocks ships including ferry")
	hud._on_slot_left_click("cutter", false)
	var airfield := w.place_building(0, "airfield", Vector2i(20,61), true)
	mouse_at_pixel(air.get_global_rect().get_center())
	var planes := hud._item_slots.map(func(s): return s.id)
	check(air.button_pressed and planes.size() == 3 and "transport_heli" in planes and "wing" in planes and "mq9" in planes and hud._item_slots[planes.find("mq9")].btn.disabled, "US air group shows the locked MQ-9 until the lab is built")
	await get_tree().process_frame
	await get_tree().process_frame
	var fighter := (hud._item_slots[planes.find("wing")].btn as Button).get_global_rect().get_center()
	mouse_at_pixel(fighter, MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	w._process_queues(1.0)
	press_key(KEY_Q)
	check(not hud._vehicle_groups.visible, "Group row hidden outside R")
	press_key(KEY_R)
	check(air.button_pressed and not air.disabled and air.text == "空军 · 5" and sea.text == "海军 · 1" and w.get_active_queue_entry(0, "naval").progress > 0, "Group counts and progress survive tab switches with more orders than pads")
	mouse_at_pixel(fighter, MOUSE_BUTTON_RIGHT, Vector2.ZERO, true)
	check(w.get_queue_size(0, "air") == 1 and w.get_active_queue_entry(0, "air").paused, "Batch cancel pauses the active plane")
	mouse_at_pixel(fighter, MOUSE_BUTTON_RIGHT)
	check(w.get_queue_size(0, "air") == 0 and not air.disabled, "Full air orders remain cancellable")
	w.sell_building(airfield)
	check(air.disabled and land.button_pressed, "Losing airfield disables air and returns to land")
	sea.pressed.emit()
	w.sell_building(dock)
	check(sea.disabled and land.button_pressed and w.get_queue_size(0, "naval") == 0, "Losing shipyard disables ships and returns to land")
	main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":"soviet"})
	w.place_building(0, "war_factory", Vector2i(16,61), true)
	press_key(KEY_R)
	check(sea.disabled and "水域" in sea.tooltip_text and air.disabled and "作战实验室" in air.tooltip_text, "Land-only map and Soviet air prerequisites explained")
	w.place_building(0, "tech_center", Vector2i(20,61), true)
	air.pressed.emit()
	check(not air.disabled and hud._item_slots.map(func(s): return s.id) == ["okhotnik", "kirov"], "Russian factory and lab unlock heavy UAV and airship")

func verify_battlefield_cursor() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var land := w.battle_map.cell_to_world(Vector2i(39,54))
	var water := w.battle_map.cell_to_world(Vector2i(39,42))
	var yard := w.find_first_building(0, "con_yard")
	var enemy := w.spawn_unit(1, "conscript", land + Vector2(128,0))
	var tank := w.spawn_unit(0, "grizzly_tank", land + Vector2(64,0))
	var soldier := w.spawn_unit(0, "gi", land + Vector2(0,64))
	var field := main._world_viewport_catcher
	var motion := InputEventMouseMotion.new()
	motion.position = w.get_canvas_transform() * yard.position
	get_viewport().push_input(motion, true)
	check(get_viewport().gui_get_hovered_control() == field and field.get_cursor_shape(motion.position) == Control.CURSOR_POINTING_HAND, "Hovering a building shows a pointing finger on the first motion")
	if DisplayServer.get_name() != "headless":
		check(Input.get_current_cursor_shape() == Input.CURSOR_POINTING_HAND, "The window applies the pointing hand immediately")
	check(field.get_cursor_shape(w.get_canvas_transform() * land) == Control.CURSOR_ARROW, "Leaving the building restores the terrain cursor")
	check(hud._repair_btn.get_cursor_shape() == Control.CURSOR_POINTING_HAND and hud._sell_btn.get_cursor_shape() == Control.CURSOR_POINTING_HAND, "Sidebar tools use the pointing hand")
	for slot in hud._item_slots:
		var expected := Control.CURSOR_FORBIDDEN if slot.btn.disabled else Control.CURSOR_POINTING_HAND
		check(slot.btn.get_cursor_shape() == expected, "Build card cursor follows availability for " + slot.id)
	check(w.battlefield_cursor(land) == Control.CURSOR_ARROW and w.battlefield_cursor(tank.position) == Control.CURSOR_POINTING_HAND, "Idle cursor distinguishes terrain from selectable units")
	w._add_to_selection(tank)
	check(w.battlefield_cursor(land) == Control.CURSOR_MOVE and w.battlefield_cursor(water) == Control.CURSOR_FORBIDDEN, "Tank cursor distinguishes visible land from water")
	check(w.battlefield_cursor(enemy.position) == Control.CURSOR_CROSS, "Attack cursor on valid enemy")
	w.camera.jump_to(land)
	var edge := Vector2(16, w.get_viewport_rect().size.y * 0.5)
	check(field.get_cursor_shape(edge) == Control.CURSOR_HELP and field._tool == field.Cursors.arrows[4], "Left edge indicates the actual scroll direction")
	w.camera.jump_to(yard.position)
	motion.position = w.get_canvas_transform() * yard.position
	w.command(KEY_F)
	check(w.battlefield_cursor(soldier.position) == Control.CURSOR_DRAG and w.battlefield_cursor(enemy.position) == Control.CURSOR_FORBIDDEN, "Follow cursor requires an allied leader")
	w.command(KEY_P)
	check(w.battlefield_cursor(land) == Control.CURSOR_MOVE and w.battlefield_cursor(water) == Control.CURSOR_FORBIDDEN, "Patrol cursor checks terrain")
	check(field.get_cursor_shape(w.get_canvas_transform() * land) == Control.CURSOR_HELP and field._tool == field.Cursors.patrol, "Patrol uses paired arrows")
	w.command(KEY_L)
	check(w.battlefield_cursor(yard.position) == Control.CURSOR_POINTING_HAND and w.battlefield_cursor(land) == Control.CURSOR_FORBIDDEN, "Sell cursor requires an owned building")
	check(field.get_cursor_shape(motion.position) == Control.CURSOR_HELP and field._tool == field.Cursors.sell, "Sell cursor on owned yard")
	w.command(KEY_K)
	check(w.battlefield_cursor(yard.position) == Control.CURSOR_FORBIDDEN, "Repair cursor rejects healthy buildings")
	check(field.get_cursor_shape(motion.position) == Control.CURSOR_HELP and field._tool == field.Cursors.blocked_wrench, "Repair mode shows the blocked wrench on intact buildings")
	yard.hp -= 1
	check(w.battlefield_cursor(yard.position) == Control.CURSOR_POINTING_HAND and w.battlefield_cursor(tank.position) == Control.CURSOR_FORBIDDEN, "Repair cursor identifies damage")
	get_viewport().push_input(motion, true)
	if DisplayServer.get_name() != "headless":
		check(Input.get_current_cursor_shape() == Input.CURSOR_HELP, "Window activates the repair tool")
	check(field.get_cursor_shape(motion.position) == Control.CURSOR_HELP and field._tool == field.Cursors.wrench, "A damaged building enables the wrench")
	mouse_order(yard.position)
	check(yard.is_repairing, "Clicking a damaged building starts repairs")
	mouse_order(yard.position)
	check(not yard.is_repairing, "A second repair click cancels repairs")
	w.cancel_action()
	w.place_building(0, "power_plant", yard.grid_origin + Vector2i(4, 0), true)
	w._clear_selection()
	w._add_to_selection(yard)
	w.command(KEY_D)
	var truck := w.selected_entities[0] as Unit
	get_viewport().push_input(motion, true)
	if DisplayServer.get_name() != "headless":
		check(Input.get_current_cursor_shape() == Input.CURSOR_CAN_DROP, "Window activates the deployment tool")
	check(truck != null and field.get_cursor_shape(motion.position) == Control.CURSOR_CAN_DROP, "Packing up the yard gives its selected truck the deployment cursor")
	check(w.battlefield_cursor(land) == Control.CURSOR_MOVE, "The truck keeps the move cursor away from its hull")
	mouse_order(truck.position)
	check(w.selected_entities[0].entity_id == "con_yard" and field.get_cursor_shape(motion.position) == Control.CURSOR_POINTING_HAND, "Deploying restores the normal building cursor")
	w._clear_selection()
	var ship := w.spawn_unit(0, "cutter", water + Vector2(64,0))
	w._add_to_selection(ship)
	check(w.battlefield_cursor(water) == Control.CURSOR_MOVE and w.battlefield_cursor(land) == Control.CURSOR_FORBIDDEN, "Ship cursor distinguishes sea from land")
	w._add_to_selection(w.spawn_unit(0, "transport_heli", land + Vector2(-128,0)))
	check(w.battlefield_cursor(land) == Control.CURSOR_MOVE, "Mixed squad can move if an aircraft can reach the tile")
	w._clear_selection()
	w._add_to_selection(w.spawn_unit(0, "engineer", land + Vector2(-64,0)))
	check(w.battlefield_cursor(enemy.position) == Control.CURSOR_FORBIDDEN and w.battlefield_cursor(yard.position) == Control.CURSOR_DRAG, "Engineer cursor distinguishes invalid attack from building service")

func verify_focus_target() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var center := w.battle_map.cell_to_world(Vector2i(35, 54))
	w.camera.jump_to(center)
	var tank := w.spawn_unit(0, "grizzly_tank", center)
	var partner := w.spawn_unit(0, "grizzly_tank", center + Vector2.DOWN * 48)
	var enemy := w.spawn_unit(1, "rhino_tank", center + Vector2.RIGHT * 128)
	var overlay := w.tactical_overlay
	w._clear_selection()
	w._add_to_selection(tank)
	w._add_to_selection(partner)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = w.get_canvas_transform() * enemy.selection_position()
	press.pressed = true
	main._world_viewport_catcher.get_cursor_shape(press.position)
	overlay._process(0)
	check(overlay.marked_enemies.has(enemy) and not enemy.selected, "Hover shows the enemy selection frame without transferring control")
	get_viewport().push_input(press, true)
	enemy.position += Vector2(0, 58)
	press.pressed = false
	get_viewport().push_input(press, true)
	w.battlefield_cursor(center)
	overlay._process(0)
	check(tank.target_entity == enemy and partner.target_entity == enemy and overlay.marked_enemies.has(enemy) and tank.selected and partner.selected, "Click follows the enemy tank that moved between press and release")
	press_key(KEY_S)
	overlay._process(0)
	check(overlay.marked_enemies.is_empty(), "Stopping clears focus")
	var attack_key: Key = Profile.bindings.get(KEY_A, KEY_A)
	press_key(attack_key)
	check(w.cursor_mode == BattleWorld.CursorMode.ATTACK_MOVE, "Configured attack key starts targeting")
	mouse_order(enemy.position)
	check(tank.order_mode == Unit.OrderMode.ATTACK_TARGET and partner.target_entity == enemy and w.cursor_mode == BattleWorld.CursorMode.NORMAL, "Attack mode on an enemy vehicle gives a focus order")
	var building := w.place_building(1, "power_plant", Vector2i(40, 53), true)
	press_key(attack_key)
	mouse_order(building.position)
	check(tank.target_entity == building and partner.target_entity == building, "Attack mode can select an enemy building")
	press_key(attack_key)
	mouse_order(center + Vector2.DOWN * 128)
	check(tank.order_mode == Unit.OrderMode.ATTACK_MOVE, "Attack mode on empty land still advances")
	press_key(KEY_G)
	tank._physics_process(0.05)
	check(tank.order_mode == Unit.OrderMode.GUARD and tank.target_entity == enemy, "Guard immediately acquires a nearby hostile vehicle")

func verify_field_feedback() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "troops":0, "fog_enabled":false})
	var field := main._world_viewport_catcher
	for frames in [field.Cursors.movements, field.Cursors.targets, field.Cursors.wrenches]:
		check(frames.size() == 4 and frames[0].get_image().get_data() != frames[2].get_image().get_data(), "Command cursor animation changes the rendered pixels")
	var center := w.battle_map.cell_to_world(Vector2i(35, 54))
	w.camera.jump_to(center)
	var tank := w.spawn_unit(0, "grizzly_tank", center)
	var partner := w.spawn_unit(0, "grizzly_tank", center + Vector2.DOWN * 48)
	var enemy := w.spawn_unit(1, "rhino_tank", center + Vector2.RIGHT * 128)
	var hint := field._get_tooltip(w.get_canvas_transform() * enemy.selection_position())
	check(hint.contains(enemy.display_name) and hint.contains(GameData.FACTIONS[enemy.faction].short_name) and hint.contains("%d/%d" % [enemy.hp, enemy.max_hp]), "Enemy tooltip shows type, faction and health")
	w._clear_selection()
	w._add_to_selection(tank)
	w._add_to_selection(partner)
	partner.hp *= 0.5
	press_key(KEY_3, true)
	w.command(KEY_Z)
	hud._refresh_selection_panel()
	check(hud._groups[3][0].text == "3 ×2" and is_equal_approx(hud._groups[3][1].anchor_right, 0.75) and hud._stances[KEY_Z].button_pressed, "Group strength and active stance match the selected troops")
	var yard := w.find_first_building(0, "con_yard")
	var location := yard.position
	yard.take_damage(10.0, "bullet", 1, enemy)
	var direction := Vector2.from_angle(snappedf(location.angle_to_point(enemy.position), PI / 4.0))
	w.fx.spawn_projectile(tank.position, enemy, enemy.position, tank.get_active_weapon(), 0, 40.0, tank)
	var incoming := enemy.incoming_damage
	check(incoming > 0.0 and w.save_match() and w.load_match(), "Save with an incoming shell and an active base alert")
	check(w.base_alerts.has(location) and w.base_alerts[location].direction.is_equal_approx(direction) and is_equal_approx(w.base_alerts[location].until - w.elapsed_time, 12.0), "Radar retains attack direction and duration")
	check(w.control_groups[3][0].stance == Unit.Stance.AGGRESSIVE and is_equal_approx(w.units.back().incoming_damage, incoming), "Load restores stances and counts each in-flight shell once")

func verify_deployment_motion() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "mobile_start":true, "fog_enabled":false, "troops":0,
		"seats":[{"faction":"soviet", "country":"伊拉克", "side":0, "spawn":0}, {"faction":"allied", "side":1, "spawn":1}]})
	var truck := w.get_team_units(0)[0]
	w._clear_selection()
	w._add_to_selection(truck)
	w.command(KEY_D)
	var yard := w.selected_entities[0] as Building
	var motion := yard.get_node("BaseTransition") as Building.BaseTransition
	motion._process(0.7)
	var mid := motion.progress
	check(mid > 0 and mid < 0.5 and not yard._sprite.visible, "MCV unfolds in stages while the yard accepts commands")
	w.place_building(0, "power_plant", yard.grid_origin + Vector2i(0, 4), true)
	w.command(KEY_D)
	truck = w.selected_entities[0]
	motion = truck.get_node("BaseTransition")
	check(motion.progress == mid and not truck._hull_sprite.visible, "Mid-deployment reversal begins at the same pose")
	motion._process(0.2)
	check(motion.progress < mid and motion.progress > 0, "Packing passes through intermediate poses")
	w.command(KEY_D)
	yard = w.selected_entities[0]
	motion = yard.get_node("BaseTransition")
	motion._process(1.65)
	check(yard._sprite.visible and yard.machinery.visible and motion.is_queued_for_deletion(), "Deployed yard takes over cleanly")
	w.command(KEY_D)
	truck = w.selected_entities[0]
	motion = truck.get_node("BaseTransition")
	motion._process(0.65)
	check(is_equal_approx(motion.progress, 0.5), "Full pack takes 1.3 seconds")
	truck.position += Vector2(48, 0)
	motion._process(0.016)
	check(truck._hull_sprite.visible and motion.is_queued_for_deletion(), "Driving away clears the packed yard")
	truck.position = yard.position
	for id in ["gi", "desolator"]:
		var unit := w.spawn_unit(0, id, truck.position + Vector2(128, 0))
		unit.trigger_deploy()
		unit._update_facing(0.35, false)
		check(is_equal_approx(unit._deploy_progress, 0.5) and unit.deployed, id + " deploys gradually")
		unit.trigger_deploy()
		unit._update_facing(0.3, false)
		check(unit._deploy_progress == 0 and not unit.deployed, id + " repacks without lingering effects")
		unit.trigger_deploy()
	w.command(KEY_D)
	check(w.save_match() and w.load_match(), "Save and restore during deployment")
	yard = w.selected_entities[0] as Building
	check(yard != null and yard._sprite.visible and not yard.has_node("BaseTransition"), "Restore the working yard without replaying the transition")
	var infantry := w.get_team_units(0)
	check(infantry.size() == 2 and infantry.all(func(u): return u.deployed and u._deploy_progress == 1), "Restored infantry are fully deployed")

func verify_radar_deposits() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":true})
	var radar := hud._minimap
	var map := w.battle_map
	var fog := w.fog_of_war
	var cell := Vector2i(40, 40)
	var idx := cell.y * map.side + cell.x
	for tile in [GameData.TileType.ORE, GameData.TileType.GEM]:
		for offset in 2:
			map.set_tile(cell + Vector2i.RIGHT * offset, tile)
			fog.state[idx + offset] = 2
		radar._refresh_pixels()
		var light := radar._map_img.get_pixelv(cell)
		var dark := radar._map_img.get_pixelv(cell + Vector2i.RIGHT)
		var team: Color = GameData.COLORS[3 if tile == GameData.TileType.ORE else 4]
		check(light.get_luminance() > dark.get_luminance() * 2 and light.get_luminance() < team.get_luminance() * 0.8, "Patterned deposit below team brightness %d" % tile)
		fog.state[idx] = 1
		fog.state[idx + 1] = 0
		radar._refresh_pixels(true)
		check(radar._map_img.get_pixelv(cell).v < light.v and radar._map_img.get_pixelv(cell + Vector2i.RIGHT).to_rgba32() == MinimapView._UNEXPLORED_COLOR.to_rgba32(), "Fog dims known deposits and hides unexplored ones %d" % tile)
		fog.state[idx] = 2
		while map.ore_amounts.has(cell): map.harvest_cell(cell)
		radar._refresh_pixels()
		check(radar._map_img.get_pixelv(cell) != light, "Depleted mineral disappears from radar %d" % tile)

func verify_sidebar() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	w.place_building(0, "power_plant", Vector2i(6, 62), true)
	w.place_building(0, "barracks", Vector2i(12, 62), true)
	# A captured second yard expands the roster beyond the five visible rows.
	w.place_building(0, "con_yard", Vector2i(25, 62), true, "soviet")
	await get_tree().process_frame
	await get_tree().process_frame
	w.enqueue_item(0, "power_plant")
	var order := w.get_active_queue_entry(0, "building")
	var plant: Dictionary = hud._item_slots.front()
	for progress in [0.0, 0.25, 0.4999, 0.5001, 0.75, 0.99]:
		order.progress = progress
		hud._refresh_hud()
		check(plant.active and plant.progress == progress and plant.badge.text.is_empty() and not plant.has("eta"), "Clockwise shading follows production without numbers at %.4f" % progress)
	order.paused = true
	hud._refresh_hud()
	check(plant.progress == 0.99 and plant.paused and plant.badge.text == "暂停", "Pause preserves the revealed portion")
	w.cancel_queue(0, "building")
	hud._refresh_hud()
	check(not plant.active and plant.progress == 0, "Cancel clears the construction shading")
	var scroll: ScrollContainer = hud._pages.main.scroll
	var zoom := w.camera.zoom
	var meter: Control = hud.get_node("%Meter")
	var tabs: Control = hud.get_node("%Tabs")
	check(tabs.get_index() == meter.get_index() + 1, "Build tabs sit directly below the power meter")
	mouse_at_pixel(hud._item_slots[2].btn.get_global_rect().get_center(), MOUSE_BUTTON_WHEEL_DOWN)
	var offset := scroll.scroll_vertical
	var first: Button = hud._item_slots.front().btn
	press_key(KEY_Q)
	check(offset > 0 and scroll.scroll_vertical == offset and hud._item_slots.front().btn == first and w.camera.zoom == zoom, "Scroll over icons stays in sidebar and same tab keeps position")
	press_key(KEY_E)
	await get_tree().process_frame
	check(hud.active_tab == "infantry" and hud._pages.infantry.scroll.scroll_vertical == 0, "Infantry starts at its own top row")
	press_key(KEY_Q)
	await get_tree().process_frame
	check(hud.active_tab == "main" and scroll.scroll_vertical == offset and hud._item_slots.front().btn == first, "Returning to a longer tab restores its scroll offset")
	press_key(KEY_R)
	press_key(KEY_W)
	press_key(KEY_E)
	await get_tree().process_frame
	check(hud.active_tab == "infantry" and hud._pages.infantry.scroll.scroll_vertical == 0 and hud._item_slots.all(func(slot): return slot.def.tab == "infantry"), "Rapid tab changes keep only the last category")
	var icon: Dictionary = hud._item_slots.filter(func(slot): return slot.id == "gi")[0]
	var point: Vector2 = icon.btn.get_global_rect().get_center()
	var cash := w.get_credits(0)
	mouse_at_pixel(point, MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(w.get_item_queue_count(0, "gi") == 5 and icon.badge.text == "x5", "Shift click queues five and shows one batch count")
	w._process_queues(0.3)
	var paid := cash - w.get_credits(0)
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT)
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT, Vector2.ZERO, true)
	var active := w.get_active_queue_entry(0, "infantry")
	check(paid > 0 and active.get("paused", false) and w.get_queue_size(0, "infantry") == 1 and icon.badge.text == "暂停" and w.get_credits(0) == cash - paid, "Short batch stops at paid order without cancelling it")
	mouse_at_pixel(point, MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(not active.get("paused", true) and w.get_queue_size(0, "infantry") == 1 and active.get("paid") == paid, "Shift resume does not append unintended orders")
	w.enqueue_item(0, "engineer")
	w.enqueue_item(0, "gi")
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT, Vector2.ZERO, true)
	check(w.get_queue_size(0, "infantry") == 2 and w.get_item_queue_count(0, "engineer") == 1 and active.get("paused", false), "Bulk cancellation skips other unit types")
	w._add_to_selection(w.get_team_units(0)[0])
	press_key(KEY_0, true)
	check(w.save_match() and w.load_match(), "Paused mixed queue and group zero round trip")
	hud.bind_world(w)
	check(hud.active_tab == "main" and scroll.scroll_vertical == 0, "Binding a loaded match resets the sidebar")
	press_key(KEY_E)
	await get_tree().process_frame
	await get_tree().process_frame
	w._clear_selection()
	press_key(KEY_0)
	var soldier := w.get_team_units(0)[0]
	var dest := soldier.position + Vector2(120, 0)
	w.handle_click(dest)
	check(w.selected_entities == [soldier] and soldier.order_mode == Unit.OrderMode.MOVE, "Restored group can receive commands immediately")
	w._process_queues(2)
	check(w.get_credits(0) == cash - paid and w.get_active_queue_entry(0, "infantry").get("paused", false), "Paused batch stays frozen after load")
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT, Vector2.ZERO, true)
	check(w.get_credits(0) == cash and w.get_active_queue_entry(0, "infantry").get("id") == "engineer", "Next batch gesture refunds once and preserves unrelated order")
	w.enqueue_item(0, "gi", true)
	w.enqueue_item(0, "gi", true)
	w.enqueue_item(0, "gi", true)
	check(w.get_queue_size(0, "infantry") == 16 and w.enqueue_item(0, "gi", true) and w.get_item_queue_count(0, "gi") == 20, "Mixed infantry batches append without truncation")
	w.place_building(0, "airfield", Vector2i(18, 62), true)
	check(w.enqueue_item(0, "wing", true) and w.enqueue_item(0, "wing", true) and w.get_item_queue_count(0, "wing") == 10, "Air orders can exceed available pads")

	w.enqueue_item(0, "power_plant")
	w.team_state[0].credits = 37
	w._process_queues(1.0)
	var payments := 0
	for track in ["building", "infantry", "air"]:
		payments += int(w.get_active_queue_entry(0, track).paid)
	check(payments == 37 and w.get_credits(0) == 0, "Three concurrent queues never overdraw the available balance")
	var engineer: Dictionary = hud._item_slots.filter(func(slot): return slot.id == "engineer")[0]
	check(engineer.badge.text == "缺资金", "Empty balance shows a production warning")
	w.add_credits(0, 1000)
	w._process_queues(0.5)
	var spent := 0
	for track in ["building", "infantry", "air"]:
		var entry := w.get_active_queue_entry(0, track)
		spent += int(entry.paid)
		check(entry.paid > 0, "Queue resumes when funded · " + track)
	check(spent + w.get_credits(0) == 1037, "Resumed orders conserve total credits")
	for track in ["building", "infantry", "air"]: w.cancel_queue(0, track)
	check(w.get_credits(0) == 1037, "All tracks refund only the amounts paid")

func verify_shortcuts() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "troops":0, "fog_enabled":false})
	var site := w.place_building(0, "barracks", Vector2i(15, 60), true)
	w.enqueue_item(0, "gi")
	press_key(KEY_F1, true)
	press_key(KEY_F1)
	check(w.get_queue_size(0, "infantry") == 2, "Ctrl+F1 stores and F1 repeats the unit queue")
	var squad: Array[Unit] = []
	for i in 3: squad.append(w.spawn_unit(0, "gi", Vector2(800, 1500 + i * 40)))
	press_key(KEY_I)
	press_key(KEY_I)
	check(w.selected_entities == [squad[1]], "Cycle idle troops")
	w.formation = 4
	w._formation_order(squad, Vector2(1250, 1540), Unit.OrderMode.MOVE, false)
	check(squad[0].target_pos.x > squad[1].target_pos.x and squad[1].target_pos.y < squad[2].target_pos.y, "Wedge points toward the destination")
	Profile.put("repair_threshold", 50)
	site.hp = site.max_hp * 0.51
	site.take_damage(100, "siege", 1)
	check(site.is_repairing, "Repair starts at the chosen health threshold")
	site.is_repairing = false
	site.take_damage(1, "siege", 1)
	check(not site.is_repairing, "Manual stop persists below the threshold")
	Profile.put("repair_threshold", 0)
	w.report.sample(w, true)
	preload("res://scripts/ui/dialogs/match_report.gd").open(hud)
	await get_tree().process_frame
	var dialog := hud.get_child(-1) as AcceptDialog
	check(dialog.visible and dialog.size.y < 720, "Personal report fits the minimum viewport")
	dialog.hide()

func verify_controls() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	await get_tree().process_frame
	var center := Vector2(1344,1344)
	var cam := w.camera
	cam.jump_to(center)
	var anchor := center + Vector2(-180, 80)
	for wheel in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		mouse_order(anchor, wheel)
		cam._pan(Vector2.ZERO, 0.6)
		check(cam.position == center and cam.zoom == Vector2(1.0, RTSCamera.DEPTH), "Wheel leaves the battlefield fixed at 1.0x")
	var a := w.spawn_unit(0, "gi", center)
	var b := w.spawn_unit(0, "gi", center + Vector2(60, 0))
	var remote := w.spawn_unit(0, "gi", Vector2(120, 120))
	mouse_order(a.position)
	check(w.selected_entities == [a], "Mouse event position selects one unit")
	mouse_order(a.position)
	check(w.selected_entities.size() == 2 and b.selected and not remote.selected, "Double click selects only on-screen peers")
	mouse_order(b.position, MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(w.selected_entities == [a], "Shift removes selected unit")
	mouse_order(b.position, MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(a.selected and b.selected, "Shift adds an unselected peer")
	press_key(KEY_1, true)
	mouse_order(a.position)
	press_key(KEY_0, true)
	press_key(KEY_T)
	check(a.selected and b.selected and not remote.selected, "Type key selects on-screen peers")
	press_key(KEY_T)
	check(a.selected and b.selected and remote.selected, "Double type key extends to map")
	press_key(KEY_0)
	check(w.selected_entities == [a], "Group zero recalls original selection")
	hud._switch_tab("defense")
	var key := InputEventKey.new()
	key.keycode = KEY_Q
	key.physical_keycode = KEY_D
	key.pressed = true
	get_viewport().push_input(key, true)
	check(hud.active_tab == "main" and not a.deployed, "Logical Q opens construction without also executing physical D")
	press_key(KEY_1, false, true)
	check(w.selected_entities == [a,b], "Shift group adds members without duplicates")
	press_key(KEY_K)
	check(w.cursor_mode == BattleWorld.CursorMode.REPAIR and hud._repair_btn.button_pressed, "Repair shortcut activates sidebar tool")
	press_key(KEY_L)
	check(w.cursor_mode == BattleWorld.CursorMode.SELL and hud._sell_btn.button_pressed and not hud._repair_btn.button_pressed, "Sell replaces repair")
	press_key(KEY_L)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and not hud._sell_btn.button_pressed, "Repeated tool key cancels mode")
	mouse_order(anchor, MOUSE_BUTTON_RIGHT)
	cam.jump_to(center + Vector2(160, 0))
	press_key(KEY_1)
	check(a.selected and b.selected and cam.position == center + Vector2(160, 0), "Control group recall leaves camera in place")
	press_key(KEY_1)
	check(cam.position == (a.position + b.position) / 2.0, "Double tap centers on the group midpoint")
	mouse_order(anchor)
	mouse_order(anchor + Vector2(0, 100), MOUSE_BUTTON_LEFT, Vector2.ZERO, true)
	check(a.orders.size() == 1 and b.orders.size() == 1, "Shift queues a second move for both units")
	press_key(KEY_S)
	check(a.orders.is_empty() and b.orders.is_empty() and b.order_mode == Unit.OrderMode.IDLE, "Stop clears pending orders")
	mouse_order(a.position)
	mouse_order(anchor)
	check(a.order_mode == Unit.OrderMode.MOVE and a.selected, "Left click issues move without deselecting")
	mouse_order(center - Vector2(15, 15), MOUSE_BUTTON_LEFT, Vector2(115, 35))
	check(a.selected and b.selected and b.order_mode == Unit.OrderMode.IDLE, "Dragging selects without issuing a move")
	var opponent := w.spawn_unit(1, "conscript", center + Vector2(120, 0))
	mouse_order(opponent.position)
	check(a.target_entity == opponent and b.target_entity == opponent, "Left click issues group attack")
	mouse_order(anchor, MOUSE_BUTTON_LEFT, Vector2.ZERO, false, true)
	check(a.order_mode == Unit.OrderMode.ATTACK_GROUND, "Control click forces ground attack")
	w.command(KEY_A)
	mouse_order(anchor, MOUSE_BUTTON_RIGHT)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and a.selected, "Right click cancels targeting first")
	mouse_order(anchor, MOUSE_BUTTON_RIGHT)
	check(w.selected_entities.is_empty() and not a.selected, "Right click clears selection")
	var overlapping := w.spawn_unit(0, "engineer", center + Vector2(9,0))
	mouse_order(overlapping.position)
	check(w.selected_entities == [overlapping], "Nearest unit wins overlapping selection circles")
	var edge := Vector2(get_viewport().get_visible_rect().size.x - RTSCamera.SIDEBAR_WIDTH, 300)
	var inverse := w.get_canvas_transform().affine_inverse()
	var visible_unit := w.spawn_unit(0, "engineer", inverse * (edge - Vector2(35,0)))
	var hidden_unit := w.spawn_unit(0, "engineer", inverse * (edge + Vector2(35,0)))
	mouse_order(inverse * (edge - Vector2(55,15)), MOUSE_BUTTON_LEFT, Vector2(128,30))
	check(visible_unit.selected and not hidden_unit.selected and not w._box_selecting, "Drag ends at the sidebar without selecting obscured units")
	var drag := Vector2(55, -34)
	var drag_start := cam.position
	mouse_order(center, MOUSE_BUTTON_MIDDLE, drag)
	check((cam.position - drag_start).is_equal_approx(-drag / cam.zoom) and not cam._middle_dragging, "Middle drag follows screen pixels at zoom")
	cam.jump_to(center)
	mouse_order(center, MOUSE_BUTTON_RIGHT, drag)
	check((cam.position - center).is_equal_approx(-drag / cam.zoom) and visible_unit.selected, "Right drag pans without losing selection")
	mouse_order(center, MOUSE_BUTTON_RIGHT, Vector2(2, 1))
	check(w.selected_entities.is_empty(), "Right click tolerates small pointer motion")
	press_key(KEY_H)
	var yard := w.find_first_building(0, "con_yard")
	check(w.selected_entities == [yard] and Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size - Vector2(RTSCamera.SIDEBAR_WIDTH,0)).has_point(w.get_canvas_transform() * yard.position) and cam.position != center, "Home selects and moves to construction yard")
	cam.jump_to(center)
	w.enqueue_item(0, "power_plant")
	w._process_queues(30)
	w.set_cursor_mode(BattleWorld.CursorMode.PLACE_BUILDING)
	mouse_order(anchor, MOUSE_BUTTON_RIGHT)
	check(w.get_ready_building(0) == "power_plant" and w.cursor_mode == BattleWorld.CursorMode.NORMAL and w.selected_entities == [yard], "Cancel placement retains fully paid building and selection")
	w.cancel_queue(0, "building")
	press_key(KEY_P)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL, "A building alone does not enter patrol targeting")
	w._clear_selection()
	w._add_to_selection(a)
	var held := InputEventMouseButton.new()
	held.button_index = MOUSE_BUTTON_LEFT
	held.position = w.get_canvas_transform() * anchor
	held.pressed = true
	get_viewport().push_input(held, true)
	press_key(KEY_P)
	held.pressed = false
	get_viewport().push_input(held, true)
	check(w.cursor_mode == BattleWorld.CursorMode.PATROL and not w._box_selecting and a.selected, "Mode switch cancels unfinished drag")
	press_key(KEY_G)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and a.order_mode == Unit.OrderMode.GUARD, "Guard exits patrol targeting")
	press_key(KEY_C)
	press_key(KEY_S)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and a.order_mode == Unit.OrderMode.IDLE, "Stop exits forced fire targeting")
	var plant := w.place_building(0, "power_plant", Vector2i(6, 62), true)
	w.place_building(0, "airfield", Vector2i(12, 62), true)
	w.place_building(0, "barracks", Vector2i(16, 62), true)
	var radar := hud._minimap
	var point := radar.get_global_rect().get_center() + Vector2(22, 12)
	var pan := Vector2(-16, 7)
	mouse_order(w.get_canvas_transform().affine_inverse() * point, MOUSE_BUTTON_LEFT, pan)
	check(cam.position.distance_to(radar._local_to_world(point + pan - radar.global_position)) < 1 and not radar._dragging, "Powered minimap drag pans and releases")
	mouse_order(w.get_canvas_transform().affine_inverse() * point, MOUSE_BUTTON_RIGHT)
	check(a.order_mode == Unit.OrderMode.MOVE and a.selected, "Minimap right click issues an order")
	var before_target := cam.position
	w.set_cursor_mode(BattleWorld.CursorMode.ATTACK_MOVE)
	mouse_at_pixel(point)
	check(a.order_mode == Unit.OrderMode.ATTACK_MOVE and cam.position == before_target and not radar._dragging, "Minimap targets attack move without panning")
	w.set_cursor_mode(BattleWorld.CursorMode.PATROL)
	mouse_at_pixel(point, MOUSE_BUTTON_RIGHT)
	check(w.cursor_mode == BattleWorld.CursorMode.NORMAL and a.order_mode == Unit.OrderMode.ATTACK_MOVE and a.selected, "Radar right click cancels targeting only")
	press_key(KEY_S)
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
		held.button_index = button
		held.pressed = true
		get_viewport().push_input(held, true)
		check({MOUSE_BUTTON_LEFT:w._box_selecting, MOUSE_BUTTON_MIDDLE:cam._middle_dragging, MOUSE_BUTTON_RIGHT:cam._right_down}[button], "Drag starts before pause %d" % button)
		hud._set_paused(true)
		var tab_before := hud.active_tab
		press_key(KEY_Q if tab_before != "main" else KEY_R)
		check(hud.active_tab == tab_before and not w._box_selecting and not cam._middle_dragging and not cam._right_down, "Pause clears pointer gestures and locks production tabs %d" % button)
		hud._set_paused(false)
		held.pressed = false
		get_viewport().push_input(held, true)
		check(a.selected and a.order_mode == Unit.OrderMode.IDLE, "Releasing after resume issues no order %d" % button)
	held.button_index = MOUSE_BUTTON_LEFT
	held.position = point
	held.pressed = true
	get_viewport().push_input(held, true)
	check(radar._dragging, "Radar drag starts before pause")
	hud._set_paused(true)
	check(not radar._dragging, "Pause ends radar drag")
	hud._set_paused(false)
	held.pressed = false
	get_viewport().push_input(held, true)
	var old_position := cam.position
	w.sell_building(plant)
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]: mouse_order(w.get_canvas_transform().affine_inverse() * point, button)
	check(not w.is_radar_online(0) and cam.position == old_position and a.order_mode == Unit.OrderMode.IDLE, "Offline radar ignores movement and orders")
	cam.edge_scroll_enabled = false
	Input.action_press("cam_right")
	for speed in [1.0, 1.5, 2.0]:
		Engine.time_scale = speed
		cam.jump_to(center)
		cam._process(0.1 * speed)
		check(is_equal_approx((cam.position.x - center.x) * cam.zoom.x, 0.1 * RTSCamera.PAN_SPEED), "Real-time pan at %sx" % speed)
	Input.action_release("cam_right")
	cam.edge_scroll_enabled = true
	Engine.time_scale = 1.0
	for size in [Vector2(1280, 720), Vector2(1600, 900), Vector2(2560, 1080)]:
		var mid: Vector2 = size / 2
		var valid := true
		for dir in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN, Vector2.ONE]:
			var border: Vector2 = mid + dir * mid
			valid = valid and RTSCamera.edge_direction(border, size) == dir and RTSCamera.edge_direction(border + dir, size) == Vector2.ZERO and RTSCamera.edge_direction(border - dir * RTSCamera.EDGE_MARGIN, size) == Vector2.ZERO
		var seam := Vector2(size.x - RTSCamera.SIDEBAR_WIDTH, mid.y)
		valid = valid and RTSCamera.edge_direction(seam - Vector2.RIGHT, size) == Vector2.RIGHT and RTSCamera.edge_direction(seam + Vector2.RIGHT, size) == Vector2.ZERO
		var gentle := RTSCamera.edge_direction(seam - Vector2(8, 0), size).x
		valid = valid and gentle > 0 and gentle < 1
		var view := SubViewport.new()
		view.size = Vector2i(size)
		add_child(view)
		var camera := RTSCamera.new()
		view.add_child(camera)
		camera.configure_bounds(w.battle_map.get_world_size())
		var field_center := camera.world_bounds * 0.5 + Vector2.RIGHT * RTSCamera.SIDEBAR_WIDTH * 0.5 / camera.zoom.x
		for dir: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			camera.jump_to(field_center)
			var start := camera.position
			var pixel := mid + dir * (mid - Vector2.ONE * 24)
			camera._pan(Vector2.ZERO, 1.0 / 60, camera._edge_input(pixel, 1.0 / 60))
			var first := ((camera.position - start) * camera.zoom).dot(dir)
			for frame in 11: camera._pan(Vector2.ZERO, 1.0 / 60, camera._edge_input(pixel, 1.0 / 60))
			var distance := ((camera.position - start) * camera.zoom).dot(dir)
			valid = valid and first > 0 and first < 2 and distance > 65 and distance < 90
			var released := camera.position
			camera._pan(Vector2.ZERO, 0.2, camera._edge_input(mid, 0.2))
			var drift := ((camera.position - released) * camera.zoom).dot(dir)
			valid = valid and drift > 0 and drift < 18 and camera._edge_velocity == Vector2.ZERO
		camera.jump_to(field_center)
		valid = valid and camera._edge_input(seam, 0.06) == Vector2.ZERO and camera._edge_input(seam + Vector2.RIGHT, 0.1) == Vector2.ZERO
		valid = valid and camera._edge_input(seam, 0.15) == Vector2.RIGHT
		var distances := []
		for fps in [30, 60, 120]:
			camera.jump_to(field_center)
			var origin := camera.position
			for step in fps / 5: camera._pan(Vector2.ZERO, 1.0 / fps, Vector2.ONE)
			distances.append(((camera.position - origin) * camera.zoom).length())
		valid = valid and distances.max() - distances.min() < 0.05 and distances.max() < RTSCamera.EDGE_SPEED * 0.2
		camera.jump_to(Vector2.ZERO)
		valid = valid and camera.scroll_at(Vector2.ZERO) == Vector2.ZERO
		valid = valid and camera.position.is_equal_approx(mid / RTSCamera.FIELD_ZOOM)
		camera.jump_to(camera.world_bounds)
		valid = valid and camera.scroll_at(size) == Vector2.ZERO
		valid = valid and (view.canvas_transform * camera.world_bounds).is_equal_approx(size - Vector2(RTSCamera.SIDEBAR_WIDTH, 0))
		view.free()
		check(valid, "Window and sidebar scroll margins and fixed-scale map corners at %s" % size)
	_check_move_timing()

func verify_edge_follow() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var cam := w.camera
	var width := w.get_viewport_rect().size.x
	var right := width - RTSCamera.SIDEBAR_WIDTH
	var center := w.battle_map.get_world_size() * 0.5
	cam.jump_to(center)
	var field_center := center - Vector2(RTSCamera.SIDEBAR_WIDTH * 0.5 / cam.zoom.x, 0)
	var drift := 0.0
	for tick in 30:
		for sign_x in [-1, 1]:
			var step := Vector2(sign_x, 0) / cam.zoom
			var flank := field_center + step * (right * 0.36 + tick)
			cam.track_movement(flank, flank + step)
		cam._pan(Vector2.ZERO, 1.0 / 60)
		drift = maxf(drift, absf(cam.position.x - center.x) * cam.zoom.x)
	check(drift < 0.01, "Opposite flanks moving apart keep the camera still (peak %.2f px)" % drift)
	for id in ["grizzly_tank", "cutter"]:
		var row := 42 if id == "cutter" else 60
		var edge := w.battle_map.cell_to_world(Vector2i(46, row))
		var start := edge - Vector2(256, 0)
		var beyond := edge + Vector2(96, 0)
		cam.jump_to(edge - Vector2((right - 32 - width / 2) / cam.zoom.x, 0))
		var unit := w.spawn_unit(0, id, start)
		w._clear_selection()
		mouse_order(start)
		check(unit.selected and (w.get_canvas_transform() * beyond).x > right, "%s starts with next destination hidden by the sidebar" % id)
		for target: Vector2 in [edge, beyond]:
			check((w.get_canvas_transform() * target).x < right, "%s can see the next destination at %s" % [id, target])
			mouse_order(target)
			for step in 240:
				unit._physics_process(0.05)
				cam._pan(Vector2.ZERO, 0.05)
				if unit.order_mode == Unit.OrderMode.IDLE: break
			check(unit.position.distance_to(target) < 12 and unit.selected, "%s reaches %s and stays selected" % [id, target])
	var saved := MatchPersistence.capture(w)
	saved.cam_zoom = 0.55
	check(MatchPersistence.write_file(saved, w.SAVE_PATH) and w.load_match() and cam.zoom == RTSCamera.FIELD_ZOOM, "Legacy save cannot change battlefield scale")

func verify_battle_shake() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var cam := w.camera
	cam.edge_scroll_enabled = false
	var center := w.battle_map.get_world_size() * 0.5
	cam.jump_to(center)
	var behind_panel := center + Vector2((cam.get_viewport_rect().size.x - RTSCamera.SIDEBAR_WIDTH) * 0.5 / cam.zoom.x, 0)
	w.fx.spawn_explosion(behind_panel, 52.0)
	cam._process(1.0 / 60)
	check(cam.offset == Vector2.ZERO, "A blast behind the sidebar does not shake the battlefield")
	for fps in [30, 60, 120]:
		var peak := 0.0
		var biggest_step := 0.0
		for frame in fps:
			if frame < fps / 4:
				for hit in 12: w.fx.spawn_explosion(center, 52.0)
			var before := cam.offset
			cam._process(1.0 / fps)
			peak = maxf(peak, (cam.offset * cam.zoom).length())
			biggest_step = maxf(biggest_step, ((cam.offset - before) * cam.zoom).length())
		check(peak > 0 and peak <= 1 and biggest_step <= 1 and cam.offset == Vector2.ZERO and cam.position == center,
			"Salvo at %d Hz settles without drift (peak %.2f px, step %.2f px)" % [fps, peak, biggest_step])
	cam.add_shake(18.0)
	cam._process(1.0 / 60)
	check(cam.offset != Vector2.ZERO, "A nuclear blast retains camera feedback")
	Profile.config.set_value("options", "shake_scale", 0.0)
	cam._process(1.0 / 60)
	check(cam.offset == Vector2.ZERO, "Disabling shake immediately clears an active blast")
	Profile.config.erase_section_key("options", "shake_scale")
	cam.edge_scroll_enabled = true

func verify_ground_motion() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var map := w.battle_map
	for x in range(29, 43):
		for y in range(39, 52): map.set_tile(Vector2i(x, y), GameData.TileType.DIRT)
	for id in ["gi", "grizzly_tank"]:
		var start := map.cell_to_world(Vector2i(30, 40 if id == "gi" else 47))
		var mover := w.spawn_unit(0, id, start)
		var goal := start + Vector2(281, 69)
		mover.order_move(goal)
		mover._physics_process(1.0 / 60)
		check(mover._ground_speed > 0.0 and mover._ground_speed < mover.move_speed * 0.3, id + " accelerates from rest")
		for tick in 30: mover._physics_process(1.0 / 60)
		check(absf(mover._ground_speed - mover.move_speed) < 0.1 and Geometry2D.get_closest_point_to_segment(mover.position, start, goal).distance_to(mover.position) < 1, id + " crosses open ground without zigzagging")
		goal = mover.position + Vector2(-50, 68)
		mover.order_move(goal)
		var aligned := true
		var braked := false
		for tick in 180:
			var before := mover.position
			mover._physics_process(1.0 / 60)
			if mover.order_mode == Unit.OrderMode.IDLE: break
			if before != mover.position:
				aligned = aligned and before.direction_to(mover.position).dot(Vector2.from_angle(mover._hull_angle)) > 0.99
				if mover.position.distance_to(goal) < 4 and mover._ground_speed < mover.move_speed * 0.65: braked = true
		check(aligned and braked and mover.position.distance_to(goal) < 2 and mover.order_mode == Unit.OrderMode.IDLE, id + " turns into a new order and slows to a stop")
	var obstacle := Vector2i(36, 45)
	map.set_tile(obstacle, GameData.TileType.WATER)
	var tank := w.spawn_unit(0, "grizzly_tank", map.cell_to_world(obstacle + Vector2i.LEFT * 4))
	var dest := map.cell_to_world(obstacle + Vector2i.RIGHT * 4)
	tank.order_move(dest)
	var detour := tank.path_idx < tank.path.size() - 1
	for tick in 300:
		tank._physics_process(1.0 / 60)
		detour = detour and map.is_walkable_tile(map.world_to_cell(tank.position))
		if tank.order_mode == Unit.OrderMode.IDLE: break
	check(detour and tank.position.distance_to(dest) < 2, "Steering keeps the planned detour around water")

func _check_move_timing() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	for y in range(45, 49):
		for x in range(28, 41): w.battle_map.set_tile(Vector2i(x, y), GameData.TileType.DIRT)
	var start := w.battle_map.cell_to_world(Vector2i(30, 47))
	var target := start + Vector2(256, 0)
	w.camera.jump_to(start)
	var unit := w.spawn_unit(0, "grizzly_tank", start)
	unit._hull_angle = PI / 2
	mouse_order(start)
	mouse_order(target)
	check(not w.fx._move_markers.is_empty() and w.fx._move_markers.back().pos.is_equal_approx(target), "Move marker in same input dispatch")
	unit._physics_process(1.0 / 60)
	check(unit.position.x > start.x, "Movement starts in first physics step")
	var ticks := 1
	while ticks < 60 and absf(angle_difference(unit._hull_angle, unit.position.angle_to_point(target))) > 0.001:
		unit._physics_process(1.0 / 60)
		ticks += 1
	var stopped := unit.position
	press_key(KEY_S)
	for i in 12: unit._physics_process(1.0 / 60)
	check(ticks >= 14 and ticks <= 18 and unit.position == stopped, "Tank makes a quarter turn in under 0.3s and stops without drift")
	for id in ["grizzly_tank", "cutter"]:
		var row := 42 if id == "cutter" else 60
		main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
		var p := w.battle_map.cell_to_world(Vector2i(40, row)) + Vector2(15, 0)
		var mover := w.spawn_unit(0, id, p)
		var goal := p + Vector2(92, 0)
		mover.order_move(goal)
		mover._physics_process(1.0 / 60)
		check(mover.position.x > p.x, id + " does not backtrack to its starting cell center")
		for frame in 180:
			mover._physics_process(1.0 / 60)
			if mover.order_mode == Unit.OrderMode.IDLE: break
		check(mover.position.distance_to(goal) <= 2.0, id + " stops at the requested point within the destination tile")
	print("TIMING turn_ticks=", ticks, " drift=", stopped.distance_to(unit.position))

func verify_frame_input() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var start := w.battle_map.cell_to_world(Vector2i(30, 47))
	for x in range(28, 41): w.battle_map.set_tile(Vector2i(x,47), GameData.TileType.DIRT)
	w.camera.edge_scroll_enabled = false
	w.camera.jump_to(start)
	var unit := w.spawn_unit(0, "grizzly_tank", start)
	mouse_order(start)
	var speed := Engine.time_scale
	for factor in [1.0, 1.5, 2.0]:
		Engine.time_scale = factor
		await get_tree().physics_frame
		var before := unit.position
		mouse_order(start + Vector2(128, 0))
		mouse_order(start + Vector2(192, 0))
		await get_tree().physics_frame
		check(unit.position.x > before.x and unit.target_pos.is_equal_approx(start + Vector2(192, 0)) and unit.orders.is_empty(), "Latest click moves on the next engine physics frame at %sx" % factor)
		var stop := unit.position
		press_key(KEY_S)
		await get_tree().physics_frame
		check(unit.position == stop and unit.order_mode == Unit.OrderMode.IDLE, "Stop has no extra engine frame of movement at %sx" % factor)
	Engine.time_scale = speed

func verify_timing() -> void:
	for fps in [20, 30, 60, 120]:
		main._start_match({"map_id":"ore_valley", "seed":2026})
		var yard := w.find_first_building(0, "con_yard")
		var cash := w.get_credits(0)
		yard.hp -= 48.0
		yard.is_repairing = true
		for frame in fps: yard._process(1.0 / fps)
		check(w.get_credits(0) == cash - 12 and yard.hp == yard.max_hp and not yard.is_repairing, "Equal repair cost at %d Hz" % fps)
		var soldier := w.spawn_unit(0, "gi", Vector2(1200, 1100))
		soldier.order_attack_ground(soldier.position + Vector2(80, 0))
		for frame in 10 * fps: soldier._physics_process(1.0 / fps)
		check(w.fx._projectiles.size() == ceili(10.0 / soldier.get_active_weapon().cooldown), "Sustained attack cadence at %d Hz" % fps)
	var hq := w.find_first_building(0, "con_yard")
	var before := w.get_credits(0)
	hq.hp -= 4.0
	hq.is_repairing = true
	hq._process(1.0 / 48)
	w.save_match()
	w.load_match()
	hq = w.find_first_building(0, "con_yard")
	hq._process(3.0 / 48)
	check(hq.hp == hq.max_hp and w.get_credits(0) == before - 1, "Load preserves prepaid repair amount")
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(w.SAVE_PATH))
	saved.units[0].id = "obsolete_unit"
	var file := FileAccess.open(w.SAVE_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(saved))
	file.close()
	check(not w.load_match() and w.find_first_building(0, "con_yard") == hq and not hq.is_queued_for_deletion(), "Incompatible roster leaves current match intact")

func _check_audio_controls() -> void:
	check(hud._pause_overlay.find_child("music_volume", true, false) == null, "Pause menu omits music controls")
	var sfx: HSlider = hud._pause_overlay.find_child("sfx_volume", true, false)
	var eva: HSlider = hud._pause_overlay.find_child("eva_volume", true, false)
	var eva_switch: CheckButton = eva.get_parent().get_child(0)
	var speech := AudioServer.get_bus_index("EVA")
	var sfx_switch: CheckButton = sfx.get_parent().get_child(0)
	sfx.value = 0.5
	eva.value = 0.65
	check(AudioSynth.muted and hud._mute_btn.tooltip_text == "恢复声音", "Channel sliders respect master mute")
	hud._mute_btn.pressed.emit()
	check(not AudioSynth.muted and AudioServer.get_bus_index("BGM") == -1 and hud._mute_btn.tooltip_text == "静音", "Unmuting a match does not start music")
	AudioSynth.update_ambience(w)
	check(not AudioSynth.ambience.current.is_empty(), "Camera terrain plays after unmuting")
	var effects := AudioServer.get_bus_index("SFX")
	check(is_equal_approx(AudioServer.get_bus_volume_db(effects), linear_to_db(0.5)), "Effects level matches the slider")
	sfx_switch.button_pressed = false
	AudioSynth.update_ambience(w)
	check(AudioSynth.ambience.current.is_empty(), "Disabling effects stops terrain audio and prevents a restart")
	AudioSynth.play_eva("base_under_attack", true)
	check(["SFX", "UI"].all(func(bus): return AudioServer.is_bus_mute(AudioServer.get_bus_index(bus))) and AudioSynth._eva_player.playing and not AudioServer.is_bus_mute(speech), "Tactical speech still plays with effects off")
	check(is_equal_approx(AudioServer.get_bus_volume_db(speech), linear_to_db(0.65) + 1.0), "Speech volume is independently mixed")
	var disk := ConfigFile.new()
	check(disk.load(Profile.FILE) == OK and disk.get_value("options", "sfx_volume") == 0.5 and is_equal_approx(disk.get_value("options", "eva_volume"), 0.65) and not disk.get_value("options", "sfx"), "Both channel levels and switches persist independently")
	sfx_switch.button_pressed = true
	eva_switch.button_pressed = false
	check(not AudioSynth._eva_player.playing and AudioServer.is_bus_mute(speech) and not AudioServer.is_bus_mute(effects), "Disabling speech stops its pending and playing cues only")
	eva_switch.button_pressed = true
	check(is_equal_approx(eva.value, 0.65) and sfx.value == 0.5, "Re-enabling audio retains both levels")
	hud._mute_btn.pressed.emit()

func verify_group_badges() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2026, "fog_enabled":false})
	var center := w.battle_map.cell_to_world(Vector2i(35, 54))
	w.camera.jump_to(center)
	var tank := w.spawn_unit(0, "grizzly_tank", center)
	var soldier := w.spawn_unit(0, "gi", center + Vector2.RIGHT * 70)
	w._clear_selection()
	w._add_to_selection(tank)
	w._add_to_selection(soldier)
	press_key(KEY_1, true)
	w._clear_selection()
	check(w.unit_layer.group_labels() == {tank:"1", soldier:"1"}, "Group 1 badges remain visible after deselection")
	w._add_to_selection(tank)
	press_key(KEY_3, true)
	check(w.unit_layer.group_labels()[tank] == "1·3", "Multiple group numbers share one plate")
	await get_tree().process_frame
	press_key(KEY_1, true)
	check(not w.unit_layer.group_labels().has(soldier), "Replacing the group removes the old badge")
	check(w.save_match() and w.load_match() and w.unit_layer.group_labels().values() == ["1·3"], "Group badges follow the loaded members")

func verify_maneuvers() -> void:
	main._start_match({"map_id":"split_coast", "seed":2026, "fog_enabled":false})
	var center := w.battle_map.cell_to_world(Vector2i(35, 54))
	w.camera.jump_to(center)
	var tank := w.spawn_unit(0, "grizzly_tank", center)
	var partner := w.spawn_unit(0, "grizzly_tank", center + Vector2.DOWN * 48)
	var enemy := w.spawn_unit(1, "rhino_tank", center + Vector2.RIGHT * 128)
	var aa := w.spawn_unit(1, "flak_track", center + Vector2.RIGHT * 165)
	w._clear_selection()
	w._add_to_selection(tank)
	w._add_to_selection(partner)
	var before := w.camera.position
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	right.position = w.get_canvas_transform() * center
	right.pressed = true
	w.commands.handle_world_input(right)
	var drag := InputEventMouseMotion.new()
	drag.position = right.position + Vector2(110, 0)
	w.commands.handle_world_input(drag)
	check(w.commands.front != Vector2.ZERO, "Right drag previews a formation")
	press_key(KEY_ESCAPE)
	right.pressed = false
	right.position = drag.position
	w.commands.handle_world_input(right)
	check(w.commands.front == Vector2.ZERO and w.selected_entities.size() == 2 and tank.maneuver.is_empty(), "Escape cancels deployment without issuing an order or deselecting")
	press_key(KEY_V, true)
	mouse_order(center + Vector2.DOWN * 90, MOUSE_BUTTON_RIGHT, Vector2(110, 0))
	check(w.camera.position == before and tank.maneuver.get("heading", -1) == 0 and tank.target_pos.y < partner.target_pos.y, "Right drag faces a line without panning")
	check(not w.formation_locked and tank.pace == 0, "Unlocked formation moves independently")
	press_key(KEY_G, true)
	check(tank.priority == 1 and w.find_best_target(center, 220, 0, false, tank._active_weapon, tank) == aa, "Anti-air priority overrides nearest armor")
	press_key(Profile.bindings.get(KEY_A, KEY_A))
	mouse_order(center + Vector2(105,-30), MOUSE_BUTTON_LEFT, w.camera.zoom * Vector2(42,60))
	tank._acquire_enemy(tank._active_weapon)
	check(tank.maneuver.has("area") and tank.target_entity == enemy, "Attack rectangle excludes preferred targets outside")
	w._clear_selection()
	w._add_to_selection(tank)
	tank._hull_angle = 0.0
	mouse_order(center + Vector2.LEFT * 125, MOUSE_BUTTON_RIGHT, Vector2.ZERO, false, true)
	tank._physics_process(0.05)
	check(tank.position.x < center.x and absf(tank._hull_angle) < 0.1 and tank.target_entity != null, "Reversing tank maintains fire toward enemy")
	var fac := w.place_building(0, "war_factory", Vector2i(30,30), true)
	w._clear_selection()
	w._add_to_selection(fac)
	press_key(KEY_4, true, true)
	check(w.production.spawn_produced_unit(0, "grizzly_tank", fac) and w.unit_layer.group_labels().get(w.units.back()) == "4", "Factory reinforces its assigned group")
	check(w.save_match() and w.load_match(), "Maneuvers can be saved and restored")
	check(not w.formation_locked and w.find_first_building(0,"war_factory").reinforce_group == 4 and w.units.any(func(u): return u.priority == 1 and u.maneuver.has("reverse")), "Reinforcement, priority and reverse survive load")
	for i in 6:
		Profile.config.set_value("options", "weather", i)
		w.fx._process(0.01)
		check(w.fx._weather.visible == (i != 0), "Atmosphere layer %d" % i)
		await get_tree().process_frame
	Profile.config.set_value("options", "weather", 0)
	main._start_match({"map_id":"twin_bridges", "seed":2026, "fog_enabled":false})
	var slots := {}
	for i in 8:
		var u := w.spawn_unit(0, "grizzly_tank", w.battle_map.cell_to_world(Vector2i(13 + i, 17)))
		slots[u] = w.battle_map.cell_to_world(Vector2i(65 + i, 67))
	var lanes := w.commands.FormationPlanner.crossings(w.battle_map, slots)
	check(lanes.values().count(w.battle_map.bridges[0].center) == 4 and lanes.values().count(w.battle_map.bridges[1].center) == 4, "Eight tanks split into two bridge columns")
	w.battle_map.bridges[0].intact = false
	check(w.commands.FormationPlanner.crossings(w.battle_map, slots).is_empty(), "Single intact bridge uses normal pathfinding")
