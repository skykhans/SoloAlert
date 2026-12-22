extends "res://tests/lib/feature_test_base.gd"

const FIELD := Vector2i(42, 42)

func run_suite() -> void:
	verify_weather()
	verify_battle_effects()
	verify_environment_visuals()
	await verify_combat_visuals()
	verify_street_damage()
	await verify_field_commands()
	verify_force_clearance()
	verify_targeting_and_recovery()
	await verify_field_art()

func verify_weather() -> void:
	main._start_match({"map_id":"ore_valley", "seed":2025, "rules":{"weather":true}, "troops":0})
	var center := w.battle_map.cell_to_world(FIELD)
	var tank := w.spawn_unit(0, "grizzly_tank", center)
	var scout := w.spawn_unit(0, "mq9", center)
	var sight := tank.field_sight()
	w.elapsed_time = 60
	w.weather.update(w)
	check(tank.field_sight() == sight - 2 and scout.field_sight() == scout.sight_range, "Rain affects ground visibility only")
	w.elapsed_time = 180
	w.weather.update(w)
	check(scout.field_sight() == 7, "Sand limits long range reconnaissance")
	w.elapsed_time = 300
	w.weather.update(w)
	for i in 6: w.battle_map.set_tile(FIELD + Vector2i(i,2), GameData.TileType.GRASS)
	var car := w.spawn_unit(0, "ifv", center + Vector2.DOWN * 64)
	car.order_move(car.position + Vector2.RIGHT * 150)
	for i in 14: car._physics_process(0.05)
	check(car._ground_speed > 0 and car._ground_speed <= car.move_speed * 0.73, "Snow slows wheeled vehicles")
	check(car._wheels and not tank._wheels, "Snow distinguishes wheeled and tracked vehicles")
	w.elapsed_time = 420
	w.weather.update(w)
	w._update_fog()
	check(tank.field_sight() < sight and scout.field_sight() == scout.sight_range, "Night preserves scout vision")
	w.place_building(0, "power_plant", Vector2i(16,60), true)
	w.place_building(0, "airfield", Vector2i(20,60), true)
	check(tank.field_sight() == sight, "Powered radar restores night vision")
	w.spawn_unit(1, "okhotnik", center + Vector2.RIGHT * 192)
	w.ai_commander._observe()
	check(w.ai_commander.has_contact(tank), "A scout sees the tank at night")
	w.elapsed_time = 540
	w.weather.update(w)
	w._update_fog()
	w.ai_commander._observe()
	check(not w.ai_commander.has_contact(tank), "Fog hides the same tank from AI reconnaissance")
	check(scout.field_sight() == 4 and not w.fog_of_war.is_cell_visible(FIELD + Vector2i(6,0)), "Dense fog limits radar and UAV observation")
	check(w.save_match() and w.load_match() and w.weather.kind == w.weather.FOG, "Loading restores the current front")
	w.elapsed_time = 600
	w.weather.update(w)
	check(w.weather.kind == w.weather.CLEAR, "A clear interval follows each front")
	center = field()
	check(not w.weather.enabled, "Weather rules are opt in")
	var wheeled := w.spawn_unit(0, "mcv", center, "china")
	var tracked := w.spawn_unit(0, "mcv", center + Vector2.RIGHT * 180, "allied")
	check(wheeled._wheels and not tracked._wheels, "MCV chassis follows the production origin")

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
	var focus := tank.selection_position().x + RTSCamera.SIDEBAR_WIDTH * 0.5 / cam.zoom.x
	check(cam.tracking == [tank] and is_equal_approx(cam.position.x, lerpf(center.x, focus, 1.0 - exp(-1.6))), "Camera tracks the group center with sidebar clearance")
	var wheel := InputEventMouseButton.new()
	wheel.pressed = true
	wheel.position = cam.get_viewport_rect().size * 0.4
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	cam.handle_camera_input(wheel)
	check(cam.tracking == [tank], "Mouse wheel preserves camera lock")
	cam._pan(Vector2.DOWN, 0.05)
	check(cam.tracking.is_empty(), "Manual panning releases camera lock")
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
	check(w.save_match() and w.load_match(), "Reload a queued guard post")
	tank = w.selected_entities[0]
	check(tank.orders[0].mode == Unit.OrderMode.GUARD and tank.orders[0].value == center + Vector2(60,0) and is_equal_approx(tank._fire_cd, 0.6) and SelectionInspector.assignment(tank).contains("装填中"), "Guard location and reload state survive save and load")
	tank.order_mode = Unit.OrderMode.IDLE
	tank._resume_orders(0.03)
	check(tank.stance == Unit.Stance.GUARD, "Guard stance starts when the queued command runs")
	w.commands.cycle_attention(true)
	check(w.selected_entities.size() == 1 and w.selected_entities[0].entity_id == "war_factory", "Locate the idle vehicle factory")
	tank.hp -= 10
	w.commands.cycle_attention(false)
	check(w.selected_entities == [tank], "Locate a damaged unit")
	w.place_building(0, "power_plant", FIELD + Vector2i(-10, -6), true)
	w.place_building(0, "barracks", FIELD + Vector2i(-6, -6), true)
	check(w.enqueue_item(0, "gi") and w.enqueue_item(0, "engineer"), "Queue two distinct units")
	press_key(KEY_E)
	hud._refresh_hud()
	for slot in hud._item_slots:
		if slot.id in ["gi", "engineer"]:
			check(slot.badge.text == ("" if slot.id == "gi" else "x1") and not slot.has("eta"), "Only queued counts appear on " + slot.id)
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
	var info := SelectionInspector.assignment(tank)
	check(info.contains(enemy.display_name) and info.ends_with("装填中") and "%" not in info, "Inspector includes enemy name and plain reload status")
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
	check(absf(high.y - low.y) >= 32, "Veteran badges and dense health bars occupy separate rows")
	for x in range(-10,11):
		for y in range(4,12): map.set_tile(FIELD + Vector2i(x,y), GameData.TileType.WATER)
	var dock := w.place_building(0, "dock", FIELD + Vector2i(0, 4), true)
	var first := EntityBase.Logistics.launch_position(w, dock.grid_origin, dock.grid_size, "cutter")
	w.spawn_unit(0, "cutter", first)
	var launch := EntityBase.Logistics.launch_position(w, dock.grid_origin, dock.grid_size, "cutter")
	check(launch != first and launch.is_finite() and launch == EntityBase.Logistics.launch_position(w, dock.grid_origin, dock.grid_size, "cutter", true), "Dock preview and launch both route around a moored ship")
	var ship := w.spawn_unit(0, "carrier", center + Vector2(-160, 230))
	var escort := w.spawn_unit(0, "cutter", center + Vector2(-160, 250))
	var ships: Array[Unit] = [ship, escort]
	var slots := w.commands.formation_slots(ships, center + Vector2(0, 240))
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

func verify_street_damage() -> void:
	main._start_match({"map_id":"metro", "seed":2026, "troops":0, "fog_enabled":false})
	var map := w.battle_map
	var block := 0
	while block < 16 and not map.is_walkable_tile(map.world_to_cell(map._street_corner(block))): block += 1
	var p := map._street_corner(block)
	w.apply_area_damage(p, 6, 80, "cannon", 0)
	var mask := 1 << (block * 3)
	check(map.broken_props == mask and map.is_walkable_tile(map.world_to_cell(p)), "An accurate hit breaks the lamp without blocking the road or removing the fence")
	check(w.save_match() and w.load_match() and w.battle_map.broken_props == mask, "Destroyed street furniture survives a save round trip")

func verify_combat_visuals() -> void:
	var center := field()
	var fx := w.fx
	var soldier := w.spawn_unit(0, "gi", center)
	var tank := w.spawn_unit(0, "grizzly_tank", center + Vector2(-90, 50))
	soldier.take_damage(5, "bullet", 1, tank)
	soldier._ground_speed = 48
	soldier._update_facing(0.05, true)
	check(soldier._hull_sprite.frame_coords.x == SpriteAtlas.PRONE and soldier._hull_sprite.position != Vector2.ZERO and soldier.position == center, "Suppressed troops crawl and stagger without moving their hit position")
	soldier._prone = 0
	soldier._hull_angle = 0
	soldier.order_attack_ground(center + Vector2.RIGHT * 120)
	w.battle_map.set_tile(FIELD + Vector2i(1, 1), GameData.TileType.TREE)
	soldier._update_facing(0.2, false)
	check(soldier._hull_sprite.frame_coords.x == SpriteAtlas.KNEEL, "A rifleman shoots low beside cover")
	var plant := w.place_building(0, "power_plant", FIELD + Vector2i(-6, -5), true)
	var post := w.place_building(0, "pillbox", FIELD + Vector2i(3, -3), true)
	var site := w.place_building(0, "war_factory", FIELD + Vector2i(6, 0), true)
	site.reveal_construction()
	var foundation := site._sprite.region_rect.size.y
	site._process(0.28)
	check(site._sprite.region_rect.size.y > foundation and site._sprite.region_enabled, "The structural frame grows above the foundation")
	var jet := w.spawn_unit(0, "wing", center + Vector2(40, -100))
	jet.is_air = true
	jet.air_altitude = 32
	jet._update_facing(0.5, true)
	fx.spawn_projectile(jet.position - Vector2(260, 0), jet, jet.position, GameData.UNITS.hq9.weapon, 1)
	var rocket := fx._projectiles.back() as Dictionary
	fx._update_projectiles(rocket.dur * 0.4)
	jet._update_facing(0.18, true)
	check(jet._evasion > 0 and fx._sparks.any(func(s): return s.kind == ProjectileFX.Fragment.FLARE) and rocket.target == jet, "A threatened fighter breaks and deploys decoys without changing the missile target")
	for x in range(-8, 9):
		for y in range(4, 10): w.battle_map.set_tile(FIELD + Vector2i(x, y), GameData.TileType.WATER)
	var ship := w.spawn_unit(0, "type055", center + Vector2(-120, 180))
	for priority in [false, true]:
		var width := w.unit_layer.bar_width(tank, priority)
		check(w.unit_layer.bar_width(soldier, priority) < width and width < w.unit_layer.bar_width(ship, priority), "Infantry, tank and ship health bars follow model size")
	check(w.unit_layer.bar_width(tank, true) > w.unit_layer.bar_width(tank, false), "Selected tanks get a wider bar")
	ship.hp *= 0.24
	ship._update_facing(0.1, true)
	var sub := w.spawn_unit(1, "submarine", center + Vector2(120, 180))
	fx.spawn_projectile(sub.position, ship, ship.position, GameData.UNITS.submarine.weapon, 1, -1, sub)
	fx.spawn_projectile(ship.position, null, center + Vector2(100, 160), GameData.UNITS.type055.weapon, 0, -1, ship)
	fx.cannon_blast(tank.position + Vector2.RIGHT * 18, Vector2.RIGHT, 10, true, tank.position)
	fx.spawn_explosion(center + Vector2(70, 165), 34)
	fx.spawn_explosion(center + Vector2(140, 64), 48)
	Profile.config.set_value("options", "weather", w.weather.NIGHT)
	plant.machinery.queue_redraw()
	post.machinery.queue_redraw()
	w.unit_layer.refresh()
	fx._process(0.06)
	check(fx._tracks.any(func(m): return m.has("wake") and m.pos != m.end), "A homing torpedo leaves a trail along its actual movement")
	check(fx._plumes.size() == 1 and fx._sparks.any(func(s): return s.kind == ProjectileFX.Fragment.BRASS), "Firing ejects a casing and heats the muzzle")
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		fx._process(0.12)
		await RenderingServer.frame_post_draw
	Profile.config.erase_section_key("options", "weather")
	fx._update_decay_lists(1.5)
	check(fx._sparks.is_empty() and fx._plumes.is_empty() and fx._tracks.is_empty(), "Transient combat effects expire together")

func verify_environment_visuals() -> void:
	var center := field()
	for id in ["mcv","harvester"]:
		var truck := w.spawn_unit(0,id,center)
		var views := {}
		for i in 12:
			truck._hull_angle = i * TAU / 12
			truck._update_facing(0.05,false)
			var hull := truck._hull_sprite
			views[Vector2i(hull.frame,int(hull.flip_h))] = true
		check(views.size() == 12 and truck._hull_sprite.get_rect().size == Vector2.ONE * SpriteAtlas.TRUCK_PX, id + " has twelve distinct views at one atlas scale")
	var radar := w.place_building(0,"radar",FIELD + Vector2i(3,2),true)
	var motor := radar.machinery
	var initial := motor.clock
	motor.advance(0.1,false)
	check(motor.clock == initial and motor._coast > 0, "The radar coasts independently of its power clock")
	motor.advance(0.9,false)
	var stopped := motor._coast
	motor.advance(0.1,false)
	check(not motor.lit and motor._coast == stopped, "Blackout stops the dish and extinguishes the lights")
	motor.advance(0.1,true)
	check(motor.lit and motor.clock > initial, "Power restoration restarts the dish")
	var fx := w.fx
	var field_layer := w.unit_layer.field
	w.unit_layer.refresh()
	fx.spawn_explosion(center,48,true)
	var wave := ProjectileFX.wave_radius(fx._explosions.back())
	fx._update_decay_lists(0.12)
	check(ProjectileFX.wave_radius(fx._explosions.back()) > wave and field_layer.flocks.size() == 1, "A ground burst expands and flushes a flock")
	var tank := w.spawn_unit(0,"grizzly_tank",center + Vector2.DOWN * 90)
	tank.take_damage(9999,"siege",1)
	fx._update_decay_lists(11)
	check(fx._wrecks.size() == 1 and fx._wrecks[0].has("turret") and tank not in w.units, "A detached turret and cooled hull survive the simulated unit")
	fx._update_decay_lists(ProjectileFX.WRECK_SECONDS)
	check(fx._wrecks.is_empty(), "Vehicle debris expires")
	fx.spawn_nuke_blast(center,ProjectileFX.BLAST_RADIUS)
	fx._update_decay_lists(1.6)
	check(fx._explosions.is_empty() and fx._mushrooms.size() == 1, "The mushroom cloud outlasts the nuclear shock front")
	fx._update_decay_lists(ProjectileFX.CLOUD_SECONDS)
	check(fx._mushrooms.is_empty(), "The cloud dissipates")
	fx.spawn_nuke_blast(center,ProjectileFX.BLAST_RADIUS)
	field()
	check(fx._mushrooms.is_empty() and field_layer.flocks.is_empty() and field_layer.shore.is_empty(), "Restart discards transient scenery")

func verify_battle_effects() -> void:
	var center := field()
	var tank := w.spawn_unit(0, "grizzly_tank", center)
	tank._update_facing(0.05, false)
	tank._hull_angle += 0.23
	tank._update_facing(0.05, false)
	check(tank._tread_phase.x != tank._tread_phase.y, "Pivoting turns the two treads in opposite directions")
	w.battle_map.set_tile(FIELD, GameData.TileType.MARSH)
	w.fx.leave_tracks(center - Vector2.RIGHT * 18, center)
	check(w.fx._tracks.back().mud, "Marsh crossings throw mud")
	w.fx._scar(center, 12.0)
	w.fx._scar(center + Vector2.LEFT, 12.0)
	check(w.fx._craters.size() == 1 and w.fx._craters[0].burn == 1 and w.fx._craters[0].radius > 12.0, "Repeated shelling spreads a single scorched area")
	var infantry := w.spawn_unit(0, "gi", center + Vector2.RIGHT * 96)
	infantry.take_damage(5, "bullet", 1)
	infantry.take_damage(5, "bullet", 1)
	check(infantry._prone > 1.0, "Repeated hits suppress the infantry squad")
	var ship := w.spawn_unit(0, "carrier", center + Vector2.UP * 150)
	var plane := w.fx.launch_sortie(ship, ship.position, tank, tank.position, 10, true)
	check(ship._deck_count == 2, "Launching vacates one deck spot")
	plane.recall()
	w.fx._update_projectiles(0.1)
	check(ship._deck_count == 3, "Recovery replenishes deck aircraft")
	var jet := w.spawn_unit(0, "wing", center)
	jet.is_air = true
	jet.air_altitude = 24
	jet.hp = jet.max_hp * 0.2
	jet._hull_angle = 1.0
	jet._update_facing(0.12, true)
	check(w.fx._beams.size() == 2 and not w.fx._smokes.is_empty(), "A damaged turning jet leaves two wingtip trails and smoke")
