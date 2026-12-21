extends "res://tests/lib/feature_test_base.gd"

const FIELD := Vector2i(42, 42)

func run_suite() -> void:
	await verify_field_commands()
	verify_force_clearance()
	verify_targeting_and_recovery()
	await verify_field_art()

func field() -> Vector2:
	main._start_match({"map_id":"ore_valley", "seed":2026, "player_faction":"allied", "troops":0, "fog_enabled":false})
	w.process_mode = Node.PROCESS_MODE_DISABLED
	for y in range(-12, 13):
		for x in range(-12, 13): w.battle_map.set_tile(FIELD + Vector2i(x, y), GameData.TileType.GRASS)
	var center := w.battle_map.cell_to_world(FIELD)
	w.camera.jump_to(center)
	w.animation_bounds = w.fx._visible_rect(105.0)
	return center

func verify_field_commands() -> void:
	var center := field()
	var tank := w.spawn_unit(0, "grizzly_tank", center - Vector2(150, 0))
	var soldier := w.spawn_unit(0, "gi", center - Vector2(150, 60))
	var gun := w.spawn_unit(0, "v3_launcher", center - Vector2(150, -60))
	var squad: Array[Unit] = [gun, soldier, tank]
	var slots := w.commands.formation_slots(squad, center)
	check(slots.size() == 3 and slots[tank].x > slots[soldier].x and slots[soldier].x > slots[gun].x, "Small mixed squads retain three distinct combat ranks")
	for u in squad: w._add_to_selection(u)
	hud._refresh_selection_panel()
	check(hud._types.visible and hud._types.get_child_count() == 3, "Mixed company offers one filter per type")
	hud._types.get_child(2).pressed.emit()
	check(w.selected_entities == [tank], "Type filter preserves the corresponding units")
	var cam := w.camera
	cam.toggle_tracking(w._get_selected_units())
	cam._pan(Vector2.ZERO, 0.2)
	check(cam.tracking == [tank] and cam.position.x < center.x, "Camera tracks the group center with sidebar clearance")
	cam._pan(Vector2.DOWN, 0.05)
	check(cam.tracking.is_empty(), "Manual panning releases camera lock")
	var wheel := InputEventMouseButton.new()
	wheel.pressed = true
	wheel.position = cam.get_viewport_rect().size * 0.4
	for level in [RTSCamera.MAX_ZOOM, RTSCamera.MIN_ZOOM]:
		wheel.button_index = MOUSE_BUTTON_WHEEL_UP if level == RTSCamera.MAX_ZOOM else MOUSE_BUTTON_WHEEL_DOWN
		for i in 15: cam.handle_camera_input(wheel)
		cam._pan(Vector2.ZERO, 1.0)
		check(is_equal_approx(cam.zoom.x, level), "Zoom stops at %.1f" % level)
	cam.jump_to(center)
	var bay := w.place_building(0, "war_factory", FIELD + Vector2i(1, -4), true)
	var exit := w.ground_exit(bay, tank.radius)
	check(exit == w.production.footprint_exit(bay.grid_origin, bay.grid_size, tank.radius, true) and w.production.exit_lane(bay.position, exit, tank.radius, true) != Vector2.INF, "Factory preview agrees with the live exit and rollout lane")
	var click := InputEventMouseButton.new()
	click.position = w.get_canvas_transform() * bay.position
	w.commands.set_cursor_mode(BattleWorld.CursorMode.FOLLOW)
	w.commands.on_left_press(click)
	check(tank.stance == Unit.Stance.GUARD and tank.order_mode == Unit.OrderMode.ATTACK_MOVE and not tank.path.is_empty(), "Protecting a factory issues a reachable guard post")
	tank.order_stop()
	tank.order_move(center)
	tank.issue(Unit.OrderMode.GUARD, center + Vector2(60,0), true)
	check(tank.stance == Unit.Stance.HOLD and tank.orders[0].mode == Unit.OrderMode.GUARD, "Queued post does not change the preceding stance")
	tank._fire_cd = 0.6
	tank._last_reload = 1.2
	check(w.save_match() and w.load_match(), "Reload a queued guard post")
	tank = w.selected_entities[0]
	check(tank.orders[0].mode == Unit.OrderMode.GUARD and tank.orders[0].value == center + Vector2(60,0) and SelectionInspector.assignment(tank).contains("50%"), "Guard location and reload progress survive save and load")
	tank.order_mode = Unit.OrderMode.IDLE
	tank._resume_orders(0.03)
	check(tank.stance == Unit.Stance.GUARD, "Guard stance starts when the queued command runs")
	w.commands.cycle_attention(true)
	check(w.selected_entities.size() == 1 and w.selected_entities[0].entity_id == "war_factory", "Locate the idle vehicle factory")
	tank.hp -= 10
	w.commands.cycle_attention(false)
	check(w.selected_entities == [tank], "Locate a damaged unit")
	w.place_building(0, "barracks", FIELD + Vector2i(-6, -6), true)
	check(w.enqueue_item(0, "gi") and w.enqueue_item(0, "engineer"), "Queue two distinct units")
	var times := w.production.completion_times(0, "infantry")
	check(times.has("engineer") and times.engineer > times.gi, "ETA includes orders ahead on the production line")
	w.get_queue(0, "infantry")[0].paused = true
	check(w.production.completion_times(0, "infantry").is_empty(), "A paused queue does not promise an ETA")
	await get_tree().process_frame

func verify_force_clearance() -> void:
	var center := field()
	var map := w.battle_map
	var tank := w.spawn_unit(0, "grizzly_tank", center - Vector2(120, 0))
	w._clear_selection()
	w._add_to_selection(tank)
	map.set_tile(FIELD, GameData.TileType.TREE)
	mouse_order(center - Vector2(0, 24), MOUSE_BUTTON_LEFT, Vector2.ZERO, false, true)
	check(tank.target_pos == center, "A shot into the canopy targets the occupied tree cell")
	for i in 12:
		tank._physics_process(0.1)
		w.fx._process(0.1)
	check(map.get_tile(FIELD) == GameData.TileType.DIRT and map.is_walkable_tile(FIELD), "A forced tank round clears the tree and opens the path")
	var grass := FIELD + Vector2i(5, 0)
	map.set_tile(grass + Vector2i.RIGHT, GameData.TileType.ORE)
	map.set_tile(grass + Vector2i.DOWN, GameData.TileType.ROAD)
	w.apply_area_damage(map.cell_to_world(grass) + Vector2(15, 15), 4, 80, "cannon", 0, tank, false, true)
	check(map.get_tile(grass) == GameData.TileType.DIRT and map.get_tile(grass + Vector2i.RIGHT) == GameData.TileType.ORE and map.get_tile(grass + Vector2i.DOWN) == GameData.TileType.ROAD, "A corner hit clears grass while leaving ore and roads alone")
	var house := w.place_building(GameData.Team.NEUTRAL, "outpost", FIELD + Vector2i(0, 4), true)
	var plant := w.place_building(0, "power_plant", FIELD + Vector2i(3, 4), true)
	w.apply_area_damage(house.position, 160, 99999, "siege", 0, tank)
	check(house.hp == house.max_hp and plant.hp == plant.max_hp, "Ordinary splash preserves civilian and friendly buildings")
	w.command(KEY_C)
	mouse_order(house.position)
	check(tank.target_pos == house.position, "Force-fire mode picks the neutral building")
	w.apply_area_damage(tank.target_pos, 160, 99999, "siege", 0, tank, false, true)
	check(not house.is_alive and plant.hp == plant.max_hp and map.is_buildable_tile(house.grid_origin), "Only the directly targeted protected building is demolished")
	Profile.put("repair_threshold", 50)
	plant.hp = plant.max_hp * 0.51
	w.apply_area_damage(plant.position, 20, 100, "siege", 0, tank, false, true)
	check(plant.hp < plant.max_hp * 0.5 and not plant.is_repairing, "Deliberate demolition does not trigger automatic repairs")
	plant.is_repairing = true
	w.apply_area_damage(plant.position, 20, 10, "siege", 0, tank, false, true)
	check(not plant.is_repairing, "A direct hit also stops active repairs")
	Profile.put("repair_threshold", 0)
	w.apply_area_damage(plant.position, 20, 99999, "siege", 0, tank, false, true)
	check(not plant.is_alive and map.is_buildable_tile(plant.grid_origin) and tank.xp == 0 and w.team_state[0].stats.buildings_destroyed == 0, "Clearing own and neutral structures frees land without kill credit")
	check(w.save_match() and w.load_match() and w.battle_map.get_tile(FIELD) == GameData.TileType.DIRT and w.battle_map.get_tile(grass) == GameData.TileType.DIRT, "Cleared terrain survives reload")

func verify_targeting_and_recovery() -> void:
	var center := field()
	var aa := w.spawn_unit(0, "hq9", center)
	var lift := w.spawn_unit(1, "transport_heli", center + Vector2(80, 0))
	var bomber := w.spawn_unit(1, "kirov", center + Vector2(105, 0))
	var weapon := aa.get_active_weapon()
	check(w.find_best_target(center, 340, 0, false, weapon, aa) == bomber, "AA prioritizes the armed bomber over the closer transport")
	bomber.incoming_damage = bomber.hp
	check(w.find_best_target(center, 340, 0, false, weapon, aa) == lift, "Reserved lethal damage redirects the next shooter")
	var miner := w.spawn_unit(0, "harvester", center + Vector2(0, 70))
	var tank := w.spawn_unit(0, "grizzly_tank", center + Vector2(0, 120))
	var enemy := w.spawn_unit(1, "rhino_tank", tank.position + Vector2(90, 0))
	tank.issue(Unit.OrderMode.FOLLOW, miner)
	tank._scan_timer = 0
	tank._physics_process(0.1)
	check(tank.target_entity == enemy and tank.leader == miner and tank.order_mode == Unit.OrderMode.FOLLOW, "Ground escort engages an attacker without abandoning the miner")
	tank._fire_cd = 0.5
	tank._last_reload = 1.0
	var info := SelectionInspector.assignment(tank)
	check(info.contains(enemy.display_name) and info.contains("50%"), "Inspector includes live enemy name and reload fraction")
	enemy.hide()
	check(not SelectionInspector.assignment(tank).contains(enemy.display_name), "Inspector conceals a lost target")
	enemy.show()
	var gun := w.spawn_unit(0, "v3_launcher", enemy.position + Vector2(0, 65))
	gun.order_guard()
	var dist := gun.position.distance_to(enemy.position)
	gun._physics_process(0.05)
	check(gun.position.distance_to(enemy.position) > dist, "Guard artillery moves away from an enemy inside the minimum range")
	var depot := w.place_building(0, "service", FIELD + Vector2i(-8, 2), true)
	Profile.config.set_value("options", "retreat_hp", 0.3)
	tank.hp = tank.max_hp * 0.31
	tank.take_damage(20, "cannon", 1, enemy)
	check(tank.order_mode == Unit.OrderMode.SEEK_SERVICE and tank.target_entity == depot, "Crossing the configured damage threshold sends armor to a reachable depot")
	Profile.config.erase_section_key("options", "retreat_hp")
	check(tank.impact_mark.is_finite() and not w.fx._sparks.is_empty(), "Armor records an impact and emits sparks")
	w.fx._process(0.5)
	check(w.fx._sparks.is_empty() and not w.fx._spark_pool.is_empty(), "Expired sparks return to the pool")

func verify_field_art() -> void:
	var center := field()
	var site := w.place_building(0, "war_factory", FIELD, true)
	var walker := w.spawn_unit(0, "engineer", site.position + Vector2.UP * 35)
	for dir in 8:
		walker._hull_angle = dir * TAU / 8
		walker._update_facing(0.03, true)
		check(walker._hull_sprite.frame_coords.y == dir and walker._hull_sprite.frame_coords.x in range(1,9), "Directional gait %d" % dir)
	site._reveal_behind()
	check(site._sprite.material == site._cutaway and site._cutaway != null, "The building reveals a unit behind its facade")
	walker.position = site.position + Vector2.DOWN * 66
	site._reveal_behind()
	check(site._sprite.material == SpriteAtlas.detail_material, "An unobstructed building restores the shared material")
	site.hp -= 50
	walker.order_attack(site)
	walker._physics_process(0.05)
	check(not walker.is_alive and site.hp == site.max_hp and not w.fx._entries.is_empty() and w.fx._entries[0].repair, "A repair pose survives engineer consumption")
	w.fx._process(1.0)
	check(w.fx._entries.is_empty(), "Work animation expires")
	var map := w.battle_map
	var cell := FIELD - Vector2i(6, 6)
	map.set_tile(cell, GameData.TileType.ORE)
	var full := map._ore_stock.get_pixelv(cell).r
	map.harvest_cell(cell)
	check(map._ore_stock.get_pixelv(cell).r < full, "Mining updates the ore render mask")
	map.set_tile(cell, GameData.TileType.DUNE)
	var warm := map.reflected_light(cell)
	map.set_tile(cell, GameData.TileType.SNOW)
	check(map.reflected_light(cell).b > warm.b, "Snow reflects cooler light than dunes")
	var layer := w.unit_layer
	var high := layer.reserve(center, 32, true)
	var low := layer.reserve(center, 32, true)
	check(absf(high.y - low.y) >= 24, "Veteran pips and dense health bars occupy separate rows")
	for x in range(-10,11):
		for y in range(4,12): map.set_tile(FIELD + Vector2i(x,y), GameData.TileType.WATER)
	var shore := FIELD + Vector2i(0, 2)
	var dock := w.place_building(0, "dock", shore, true)
	var first := EntityBase.Logistics.launch_position(w, shore, dock.grid_size, "cutter")
	w.spawn_unit(0, "cutter", first)
	var launch := EntityBase.Logistics.launch_position(w, shore, dock.grid_size, "cutter")
	check(launch != first and launch.is_finite() and launch == EntityBase.Logistics.launch_position(w, shore, dock.grid_size, "cutter", true), "Dock preview and launch both route around a moored ship")
	var ship := w.spawn_unit(0, "carrier", center + Vector2(-160, 230))
	var escort := w.spawn_unit(0, "cutter", center + Vector2(-160, 250))
	var ships: Array[Unit] = [ship, escort]
	var slots := w.commands.formation_slots(ships, center + Vector2(100, 240))
	check(slots.size() == 2 and slots[ship].distance_to(slots[escort]) > 120, "A carrier reserves hull clearance for its escort")
	if DisplayServer.get_name() != "headless":
		var flyer := w.spawn_unit(0, "sky_trooper", center - Vector2(80,0))
		var other := w.spawn_unit(0, "sky_trooper", center - Vector2(140,0))
		var texture := flyer._hull_sprite.texture
		layer.refresh()
		await RenderingServer.frame_post_draw
		check(layer._meshes.has(texture) and layer._meshes[texture].visible_instance_count == 2, "Two airborne soldiers share a draw batch")
		other.hide()
		layer.refresh()
		await RenderingServer.frame_post_draw
		check(layer._meshes[texture].visible_instance_count == 1, "Hidden aircraft leave the batch")
