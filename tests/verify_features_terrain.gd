extends "res://tests/lib/feature_test_base.gd"

const T := GameData.TileType
const FEATURES := {
	"metro":[T.ROAD, T.TREE], "sky_pass":[T.CLIFF, T.HIGHLAND],
	"mangrove":[T.MARSH, T.POOL], "oasis":[T.DUNE, T.POOL],
	"frostfall":[T.SNOW, T.ICE], "caldera":[T.LAVA, T.HIGHLAND],
}

func run_suite() -> void:
	verify_preview()
	await verify_fields()
	verify_vegetation()
	verify_movement()
	verify_highland()

func verify_preview() -> void:
	var lobby := main._lobby_screen
	var index := GameData.MAPS.find_custom(func(item): return item.id == "mangrove")
	_select(lobby._map_picker, index)
	var preview := BattleMap.new()
	preview.setup_map("mangrove", lobby._map_seed, false, BattleMap.size_for("mangrove", lobby._roster.seats.size()))
	lobby._start_btn.pressed.emit()
	check(w.battle_map.grid == preview.grid, "Preview and match use the same terrain seed")
	preview.free()
	for id in ["iron_fortress", "ring_road"]:
		for size in [BattleMap.W, BattleMap.LARGE]:
			var map := BattleMap.new()
			map.setup_map(id, 1337, false, size)
			check(map.grid.has(T.HIGHLAND) and map.grid.has(T.CLIFF), "Playable elevated ground on %s / %d" % [id, size])
			map.free()

func verify_fields() -> void:
	for id in FEATURES:
		for count in [4,8]:
			for sample in [1337,7331,20261218]:
				var seats := []
				for i in count:
					seats.append({"spawn":(i + sample) % 8, "side":i, "faction":"allied"})
				main._start_match({"map_id":id, "seats":seats, "seed":sample, "mobile_start":true, "troops":6})
				var map := w.battle_map
				var label := "%s / %d / %d" % [id, count, sample]
				var valid := not map.has_water() and MinimapView.terrain_colors(id).size() == T.size()
				for tile in FEATURES[id]: valid = valid and map.grid.has(tile)
				var reversed := map.grid.duplicate()
				reversed.reverse()
				check(valid and reversed == map.grid, "Mirrored terrain and resources " + label)
				var routes := true
				for i in count:
					var start := w.spawn_points[i]
					var pos := map.cell_to_world(start)
					var mine := map.find_nearest_ore_cell(pos, 15, true)
					var mcv := w.get_team_units(i)[0]
					routes = routes and w.can_deploy_at(start, mcv) and mine.x >= 0 \
						and not map.find_path(pos, map.cell_to_world(mine)).is_empty() \
						and not map.find_path(pos, map.cell_to_world(w.spawn_points[(i+1) % count])).is_empty()
				for center in map.ore_spawners:
					routes = routes and map.ore_amounts.has(center) and map.can_walk_between(w.spawn_points[0], center)
				check(routes, "Deploy, mine, contest resources and reach opponents " + label)
				var sites := w.count_building_type(8, "airstrip") == 1
				for b in w.buildings:
					for y in b.grid_size.y:
						for x in b.grid_size.x:
							var tile := map.get_tile(b.grid_origin + Vector2i(x,y))
							sites = sites and tile in [T.GRASS, T.DIRT, T.HIGHLAND]
				check(sites, "Neutral sites leave roads and terrain clear " + label)
				if sample == 7331:
					var before := map.grid.duplicate()
					var ore := map.ore_amounts.duplicate()
					check(w.save_match() and w.load_match() and map.grid == before and map.ore_amounts == ore, "Terrain save round trip " + label)
				await get_tree().process_frame

func verify_vegetation() -> void:
	main._start_match({"map_id":"metro", "seed":1337})
	var map := w.battle_map
	var court := Vector2i(24, 28)
	check(map.get_tile(court) == T.TREE, "City courtyard starts with a tree")
	w.apply_area_damage(map.cell_to_world(court), 18, 40, "cannon", 0, null, false, true)
	check(map.get_tile(court) == T.DIRT and map._terrain_mask.get_pixelv(court).r == 1, "Courtyard loses both tree and decorative turf")
	main._start_match({"map_id":"mangrove", "seed":1337})
	check(map.cleared_plants.is_empty(), "Cleared plants do not carry over to another match")
	var index := map.grid.find(T.MARSH)
	var reeds := Vector2i(index % map.side, index / map.side)
	w.apply_area_damage(map.cell_to_world(reeds), 18, 40, "cannon", 0, null, false, true)
	check(w.save_match() and w.load_match() and map.get_tile(reeds) == T.MARSH and not map.is_buildable_tile(reeds)
		and map._terrain_mask.get_pixelv(reeds) == Color(1,1,0,0), "Marsh keeps its terrain and cleared reeds on reload")

func verify_movement() -> void:
	main._start_match({"map_id":"mangrove", "seed":1337})
	var map := w.battle_map
	var center := Vector2i(41,41)
	var pos := map.cell_to_world(center)
	var tank := w.spawn_unit(0, "grizzly_tank", pos)
	for tile in [T.MARSH,T.DUNE,T.SNOW,T.ICE]:
		map.set_tile(center, tile)
		tank.position = pos
		var speed: float = {T.MARSH:0.6,T.DUNE:0.8,T.SNOW:0.75,T.ICE:1.15}[tile]
		tank._move_direct(Vector2.RIGHT, 0.08)
		check(absf(tank.position.distance_to(pos) - tank.move_speed * 0.08 * speed) < 0.001 \
			and is_equal_approx(map.astar.get_point_weight_scale(center), 1.0 / speed) \
			and not map.is_buildable_tile(center), "Ground speed, path cost and foundations on " + T.keys()[tile])
	for tile in [T.LAVA,T.POOL]:
		map.set_tile(center, tile)
		check(not map.is_walkable_tile(center) and map.astar.is_point_solid(center) and not map.water_passable(center, true), "Blocked terrain " + T.keys()[tile])
	for y in range(39,44):
		for x in range(36,47): map.set_tile(Vector2i(x,y), T.GRASS)
	var start := pos - Vector2(128,0)
	var finish := pos + Vector2(128,0)
	var direct := map.find_path(start, finish)
	for x in range(39,44): map.set_tile(Vector2i(x,41), T.MARSH)
	check(direct.has(pos) and not map.find_path(start, finish).has(pos), "Updated wetland costs invalidate a direct cached route")

func verify_highland() -> void:
	main._start_match({"map_id":"sky_pass", "seed":1337})
	var map := w.battle_map
	var cell := Vector2i(40,45)
	map.set_tile(cell, T.HIGHLAND)
	var p := map.cell_to_world(cell)
	var tank := w.spawn_unit(0, "grizzly_tank", p)
	var reach := tank._aw_range
	var target := w.spawn_unit(1, "conscript", p + Vector2(reach + 16, 0))
	var far := cell + Vector2i(tank.sight_range + 2, 0)
	w._update_fog()
	tank._scan_timer = 0
	tank._acquire_enemy(tank.get_active_weapon())
	check(map.is_buildable_tile(cell) and w.fog_of_war.is_cell_visible(far) and tank.target_entity == target \
		and tank.field_range(reach) == reach + BattleMap.TS and tank.field_range(30) == 30, "Highland grants ground vision and ranged acquisition only")
	map.set_tile(cell, T.GRASS)
	w._update_fog()
	check(not w.fog_of_war.is_cell_visible(far) and tank.field_range(reach) == reach, "Leaving high ground restores base sight and range")
	map.set_tile(cell, T.HIGHLAND)
	var plane := w.spawn_unit(0, "kirov", p)
	check(plane.field_sight() == plane.sight_range and plane.field_range(reach) == reach, "Aircraft do not receive terrain bonuses")
