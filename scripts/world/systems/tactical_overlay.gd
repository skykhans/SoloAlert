class_name TacticalOverlay
extends Node2D
## Renders selection box, active/queued unit order paths, sensor alerts, and placement/targeting reticles.

var world: BattleWorld
var hover_enemy: EntityBase
var marked_enemies := {}
var preview_slots := PackedVector2Array()
var _preview_left := 0.0

func update_preview(target: Vector2, delta: float) -> void:
	var front := world.commands.front if world.camera._right_down else Vector2.ZERO
	if front != Vector2.ZERO: target = world.commands.front_origin
	if target == Vector2.INF or world._box_selecting or world.selected_entities.size() < 2:
		preview_slots.clear()
		_preview_left = 0.0
		return
	# Reuse the order planner, but do not run path searches on every pointer event.
	_preview_left -= delta
	if _preview_left > 0.0: return
	_preview_left = 0.10
	var squad := world._get_selected_units()
	preview_slots.clear()
	if squad.size() > 1:
		preview_slots = PackedVector2Array(world.commands.formation_slots(squad, target, true, front).values())

func _weapon_range(center: Vector2, weapon: Dictionary, placement := false) -> void:
	var inner: float = weapon.get("min_range", 0.0)
	if placement:
		var radius: float = (weapon.range + inner) * 0.5
		draw_arc(center, radius, 0.0, TAU, 96, Color("50e4a11a"), weapon.range - inner)
	draw_arc(center, weapon.range, 0.0, TAU, 96, Color("61f28cbf"), 1.5)
	if inner > 0.0: draw_arc(center, inner, 0.0, TAU, 48, Color.ORANGE_RED, 1.5)

func _process(_delta: float) -> void:
	if world.selected_entities.is_empty() and marked_enemies.is_empty(): return
	var targets := {}
	for u in world.selected_entities:
		if u is Unit and u.team == 0 and u.order_mode == Unit.OrderMode.ATTACK_TARGET:
			var enemy: EntityBase = u.target_entity
			if is_instance_valid(enemy) and enemy.is_alive and enemy.visible and world.spotted(enemy, 0):
				targets[enemy] = true
	if not world.selected_entities.is_empty() and is_instance_valid(hover_enemy) and hover_enemy.is_alive and hover_enemy.visible and world.spotted(hover_enemy, 0):
		targets[hover_enemy] = true
	for enemy in marked_enemies:
		if is_instance_valid(enemy) and not targets.has(enemy): enemy.queue_redraw()
	for enemy in targets:
		if not marked_enemies.has(enemy): enemy.queue_redraw()
	marked_enemies = targets

func _draw_china_links() -> void:
	# Draw only the first selected rifleman's actual support links, even during mass selection.
	for source in world.selected_entities:
		if source.team != GameData.Team.PLAYER or source.faction != "china": continue
		if source.entity_id in ["wing_loong", "joint_command", "spy_satellite"] and world.selected_entities.size() == 1:
			if source is Building and not source.machinery.powered: return
			var sight: int = source.field_sight() if source is Unit else world.weather.sight(source, source.sight_range)
			var radius := float(sight * GameData.TILE_SIZE)
			var angle := world.elapsed_time * 1.8
			draw_arc(source.position, radius, angle - 0.48, angle, 24, Color("74f6dc88"), 2)
			draw_line(source.position, source.position + Vector2.from_angle(angle) * radius, Color("74f6dc44"), 1.3)
			return
		if source.entity_id != "pla": continue
		if not source.has_squad_support(): return
		var count := 0
		for other: Unit in world.nearby_units(source.position, Unit.SQUAD_REACH):
			if not source.supported_by(other): continue
			draw_dashed_line(source.position, other.position, Color("76f9d580"), 1.3, 5)
			draw_circle(source.position.lerp(other.position, fposmod(world.elapsed_time, 1.0)), 1.9, Color("acffe3"))
			count += 1
			if count == 2: break
		return

func _draw() -> void:
	if world.rally_seconds > 0:
		draw_arc(world.rally_ping, 28, 0, TAU, 32, Color.AQUAMARINE, 3)
		draw_string(UITheme.FONT, world.rally_ping + Vector2(-32,-36), tr("MAP_TARGET"), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.AQUAMARINE)
	var bmap := world.battle_map
	for cell in world._sensor_warnings:
		var dest := bmap.cell_to_world(cell)
		var dir: Vector2 = world._sensor_warnings[cell]
		var tip := dest + dir * 12.0
		var color := Color("ff9876")
		draw_arc(dest, 10, 0, TAU, 16, color, 1.5)
		draw_dashed_line(tip, dest + dir * 72.0, color, 2.0, 6.0)
		draw_line(tip, tip + dir.rotated(-0.55) * 10.0, color, 2.0)
		draw_line(tip, tip + dir.rotated(0.55) * 10.0, color, 2.0)

	# 1. Green drag selection rectangle (in world coordinates)
	if world.commands.drag_selecting():
		var rect_screen := Rect2(world._box_start_screen, world._box_end_screen - world._box_start_screen).abs()
		var xform_inv: Transform2D = get_viewport().get_canvas_transform().affine_inverse()
		var tl: Vector2 = xform_inv * rect_screen.position
		var br: Vector2 = xform_inv * rect_screen.end
		var wr := Rect2(tl, br - tl).abs()
		var tint := Color.ORANGE_RED if world.cursor_mode == BattleWorld.CursorMode.ATTACK_MOVE else Color("40ff66")
		draw_rect(wr, Color(tint, 0.14))
		draw_rect(wr, tint, false, 1.8)
	if world.camera._right_down and world.commands.front != Vector2.ZERO:
		var start := world.commands.front_origin
		var tip := start + world.commands.front
		draw_line(start, tip, Color.AQUAMARINE, 2)
		for angle in [-0.55, 0.55]: draw_line(tip, tip + tip.direction_to(start).rotated(angle) * 16, Color.AQUAMARINE, 2)

	# 1b. Selected unit active orders, queued waypoints, and range rings
	if not world.selected_entities.is_empty():
		_draw_unit_orders()
		_draw_china_links()
		for slot in preview_slots:
			var color := Color("ff946d") if world.cursor_mode == BattleWorld.CursorMode.ATTACK_MOVE else Color("83ffca")
			draw_circle(slot, 4.5, Color("0b2428c4"))
			draw_circle(slot, 3.3, color, false, 1.4)
		if world.selected_entities.size() == 1:
			var source := world.selected_entities[0]
			if source is Unit and source.team == GameData.Team.PLAYER and source.entity_id == "mcv":
				var base_cell := bmap.world_to_cell(source.position)
				var footprint := Rect2(Vector2(base_cell - Vector2i.ONE) * GameData.TILE_SIZE, Vector2(GameData.BUILDINGS.con_yard.size) * GameData.TILE_SIZE)
				var possible: bool = source.deployment_available() and world.can_deploy_at(base_cell, source)
				draw_rect(footprint, Color("74e49d") if possible else Color("ff725e"), false, 2.0)
			if source is Unit and source.team == GameData.Team.PLAYER and source._aw_valid:
				var reach: float = source.field_range(source._aw_range)
				draw_arc(source.position, reach, 0, TAU, 96, Color("f7d071ac") if reach > source._aw_range else Color("76f6ae88"), 1.3)
				if source._aw_min_range > 0: draw_arc(source.position, source._aw_min_range, 0, TAU, 64, Color("ff89649c"), 1.2)
				if source.order_mode == Unit.OrderMode.GUARD:
					for i in 48: draw_arc(source.target_pos, source.guard_radius(), i * TAU / 48, (i + 0.56) * TAU / 48, 3, Color("72dcffb8"), 1.5)
			if source is Building and source.team == GameData.Team.PLAYER and source.def_data.has("weapon"):
				_weapon_range(source.position, source.def_data.weapon)
			if source.team == GameData.Team.PLAYER and (source.entity_id == "sensor" or source.entity_id == "shroud_generator"):
				draw_arc(source.position, source.sight_range * GameData.TILE_SIZE, 0.0, TAU, 60, Color.SKY_BLUE, 1.5)
			if source.team == GameData.Team.PLAYER and (source.entity_id in EntityBase.Logistics.FACILITIES or (source is Unit and source.is_repair_vehicle())):
				var reach := EntityBase.Logistics.service_range(source)
				draw_arc(source.position, reach, 0.0, TAU, 60, Color(0.38, 0.95, 0.55, 0.65), 1.5)

	# 2. Cursor mode overlays
	var cm := world.cursor_mode
	if cm == BattleWorld.CursorMode.NORMAL:
		return
	var mouse_world: Vector2 = world.get_global_mouse_position()
	if cm == BattleWorld.CursorMode.PLACE_BUILDING:
		var pending_build_id := world.get_ready_building(GameData.Team.PLAYER, world.placement_track)
		var rad_px: float = float(GameData.BUILD_RADIUS_TILES * GameData.TILE_SIZE)
		for b in world.get_team_buildings(GameData.Team.PLAYER):
			if b.entity_id == "outpost": continue
			draw_arc(b.position, rad_px, 0.0, TAU, 36, Color(0.25, 0.78, 1.0, 0.25), 1.5)

		var def: Dictionary = GameData.get_building_def(pending_build_id)
		var sz: Vector2i = def.get("size", Vector2i(2, 2))
		var origin: Vector2i = world._get_placement_origin(mouse_world, pending_build_id)
		if world._wall_start.x >= 0:
			var line := world._wall_line(origin)
			var blocked := false
			for point in line:
				var cell := Vector2i(point[0], point[1])
				var valid := world.can_place_building(GameData.Team.PLAYER, "wall", cell)
				_draw_placement_tile(cell, valid)
				blocked = blocked or not valid
			var label := tr("MAP_BLOCKED") if blocked else tr("MAP_WALL_COST") % [line.size(), (line.size() - 1) * def.cost]
			draw_string(UITheme.FONT, mouse_world + Vector2(-55, -24), label, HORIZONTAL_ALIGNMENT_CENTER, 110, 14, Color.ORANGE_RED if blocked else Color.WHITE)
			return
		var reason := world.production.placement_error(0, pending_build_id, origin)
		var overall_ok := reason.is_empty()
		var center := (Vector2(origin) + Vector2(sz) * 0.5) * GameData.TILE_SIZE
		if def.has("weapon"):
			_weapon_range(center, def.weapon, true)
		elif pending_build_id in ["sensor", "shroud_generator"]:
			draw_arc(center, def.sight * GameData.TILE_SIZE, 0.0, TAU, 64, Color.SKY_BLUE, 1.5)
		if pending_build_id == "prism_tower":
			var link_r := float(def.get("link_range", 280.0))
			var link_r2 := link_r * link_r
			for b in world._team_buildings_ref(GameData.Team.PLAYER):
				if b.is_alive and b.entity_id == "prism_tower" and b.position.distance_squared_to(center) <= link_r2:
					draw_dashed_line(center, b.position, Color(0.55, 0.94, 1.0, 0.85), 2.0, 6.0)
		elif pending_build_id == "refinery":
			var ore := bmap.find_nearest_ore_cell(center, 25)
			if ore.x >= 0:
				draw_dashed_line(center, bmap.cell_to_world(ore), Color(1.0, 0.85, 0.28, 0.8), 2.0, 8.0)
		if not overall_ok:
			draw_string(UITheme.FONT, mouse_world + Vector2(18,-28), reason, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.ORANGE_RED)
		for dy in range(sz.y):
			for dx in range(sz.x):
				_draw_placement_tile(origin + Vector2i(dx, dy), overall_ok)
		if pending_build_id in ["war_factory", "barracks", "dock", "refinery", "service"] and world.fog_of_war.is_world_visible(center):
			_draw_exit(pending_build_id, origin, sz, center)
	elif cm == BattleWorld.CursorMode.SUPERWEAPON:
		var nuke: bool = GameData.BUILDINGS[world.selected_power].superweapon == "nuke"
		var col := Color(1.0, 0.30, 0.15) if nuke else Color(0.35, 0.85, 1.0)
		draw_arc(mouse_world, 210.0 if nuke else 180.0, 0.0, TAU, 40, Color(col.r, col.g, col.b, 0.65), 2.5)
		draw_arc(mouse_world, 24.0, 0.0, TAU, 20, col, 2.0)
		draw_line(mouse_world - Vector2(36, 0), mouse_world + Vector2(36, 0), col, 2.0)
		draw_line(mouse_world - Vector2(0, 36), mouse_world + Vector2(0, 36), col, 2.0)
	elif cm == BattleWorld.CursorMode.AIRDROP:
		var center := bmap.world_to_cell(mouse_world)
		if not world.fog_of_war.is_world_visible(mouse_world):
			draw_arc(mouse_world, 32.0, 0.0, TAU, 24, Color.SKY_BLUE, 2.0)
		else:
			var zone := EntityBase.Logistics.drop_zone(world, center)
			if zone.is_empty(): _draw_placement_tile(center, false)
			for cell in zone: _draw_placement_tile(cell, true)
	elif cm == BattleWorld.CursorMode.SUPPORT:
		var chrono := world.selected_power == "chronosphere"
		var scol := Color(0.35, 0.92, 1.0) if chrono else Color(1.0, 0.26, 0.22)
		if chrono:
			var choosing := world.chrono_origin == Vector2.INF
			var source := mouse_world if choosing else world.chrono_origin
			var squad := world.chrono_area(source)
			if not choosing:
				draw_arc(source, BattleWorld.SUPPORT_RADIUS, 0, TAU, 36, scol, 2)
				draw_dashed_line(source, mouse_world, scol, 1.5, 8.0)
			for u in squad: draw_arc(u.position, u.radius + 4, 0, TAU, 24, scol, 2)
			var label := tr("CHRONO_SOURCE") if choosing else tr("CHRONO_DEST")
			draw_string(UITheme.FONT, mouse_world + Vector2(18, -18), label % squad.size(), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, scol)
		draw_arc(mouse_world, BattleWorld.SUPPORT_RADIUS, 0.0, TAU, 36, Color(scol.r, scol.g, scol.b, 0.72), 2.2)
		draw_circle(mouse_world, 10.0, Color(scol.r, scol.g, scol.b, 0.45))

func _draw_exit(id: String, origin: Vector2i, size: Vector2i, center: Vector2) -> void:
	var extent := Vector2(size) * BattleMap.TS
	var start := center + Vector2.DOWN * extent.y * 0.32
	var radius := float(GameData.UNITS.gi.radius if id == "barracks" else GameData.UNITS.grizzly_tank.radius)
	var outlet := Vector2.INF
	var end := Vector2.INF
	if id == "dock":
		start = center
		outlet = EntityBase.Logistics.launch_position(world, origin, size, "cutter", true)
		if outlet != Vector2.INF and not world.fog_of_war.is_world_visible(outlet): return
		end = outlet
	else:
		if id in ["war_factory", "barracks"]:
			start = center + Building.Visuals.exit_offset(id, extent)
		outlet = world.production.footprint_exit(origin, size, radius, true)
		if outlet != Vector2.INF: end = world.production.exit_lane(center, outlet, radius, true)
	var color := Color("ff6651") if end == Vector2.INF else Color("80edff")
	if outlet == Vector2.INF: outlet = center + Vector2.DOWN * (extent.y * 0.5 + 16.0)
	if end == Vector2.INF: end = outlet + center.direction_to(outlet) * 34.0
	var route := PackedVector2Array([start, outlet])
	if end != outlet: route.append(end)
	draw_polyline(route, Color(color, 0.22), radius * 2.0)
	draw_polyline(route, Color("10252a"), 4.0)
	draw_polyline(route, color, 2.0)
	var forward := route[-2].direction_to(end)
	for angle in [-0.6, 0.6]: draw_line(end, end - forward.rotated(angle) * 11.0, color, 3.0)
	draw_circle(start, 3.5, color)

func _draw_placement_tile(cell: Vector2i, valid: bool) -> void:
	var col := Color(0.20, 0.95, 0.35, 0.42) if valid else Color(0.98, 0.20, 0.20, 0.48)
	var rect := Rect2(Vector2(cell * GameData.TILE_SIZE), Vector2.ONE * GameData.TILE_SIZE)
	draw_rect(rect, col, true)
	draw_rect(rect, col.lightened(0.4), false, 1.5)

func _draw_unit_orders() -> void:
	var bmap := world.battle_map
	for u in world._get_selected_units():
		if u.maneuver.has("area") and u == world.selected_entities[0]: draw_rect(u.maneuver.area, Color.ORANGE_RED, false, 1.6)
		var prev_pt: Vector2 = u.position
		var mode_col := Color(0.32, 0.90, 1.0, 0.72)
		var dest: Variant = null
		match u.order_mode:
			Unit.OrderMode.MOVE:
				dest = u.target_pos
				mode_col = Color(0.28, 0.92, 0.45, 0.72)
			Unit.OrderMode.ATTACK_MOVE:
				dest = u.target_pos
				mode_col = Color(1.0, 0.34, 0.24, 0.78)
			Unit.OrderMode.ATTACK_GROUND:
				dest = u.target_pos
				mode_col = Color(1.0, 0.62, 0.16, 0.85)
			Unit.OrderMode.PATROL:
				dest = u.target_pos
				mode_col = Color(1.0, 0.86, 0.24, 0.76)
				draw_dashed_line(u.patrol_end, u.target_pos, Color(1.0, 0.86, 0.24, 0.45), 1.5, 6.0)
				draw_circle(u.patrol_end, 3.0, Color(1.0, 0.86, 0.24, 0.65))
			Unit.OrderMode.ATTACK_TARGET, Unit.OrderMode.CAPTURE_OR_REPAIR, Unit.OrderMode.BOARD, Unit.OrderMode.CHARGE, Unit.OrderMode.SERVICE, Unit.OrderMode.SEEK_SERVICE:
				if is_instance_valid(u.target_entity) and u.target_entity.is_alive and world.spotted(u.target_entity, 0):
					dest = u.target_entity.position
					mode_col = Color(1.0, 0.22, 0.20, 0.86) if not world.allied(u.target_entity.team, u.team) else Color(0.38, 0.95, 0.55, 0.78)
			Unit.OrderMode.FOLLOW:
				if is_instance_valid(u.leader) and u.leader.is_alive:
					dest = u.leader.position
					mode_col = Color(0.45, 0.88, 1.0, 0.74)
			Unit.OrderMode.HARVEST:
				if u.target_ore_cell != Vector2i(-1, -1):
					dest = bmap.cell_to_world(u.target_ore_cell)
					mode_col = Color(0.95, 0.80, 0.20, 0.68)
			Unit.OrderMode.RETURN_ORE:
				if is_instance_valid(u.target_refinery):
					dest = u.target_refinery.position
					mode_col = Color(0.95, 0.80, 0.20, 0.68)
			Unit.OrderMode.REPAIR_BRIDGE:
				if u.target_bridge_id != -1:
					var br: Dictionary = bmap.get_bridge_by_id(u.target_bridge_id)
					if not br.is_empty():
						dest = br["center"]
						mode_col = Color(0.35, 0.95, 0.55, 0.78)
		if dest is Vector2:
			var dpos := dest as Vector2
			if world.selected_entities.size() <= 24 and u.order_mode in [Unit.OrderMode.MOVE, Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.PATROL, Unit.OrderMode.ATTACK_TARGET]:
				for i in range(u.path_idx, u.path.size()):
					var point := u.path[i]
					if not world.fog_of_war.is_world_visible(point): break
					draw_dashed_line(prev_pt, point, mode_col, 1.5, 6.0)
					prev_pt = point
			if prev_pt != dpos: draw_dashed_line(prev_pt, dpos, mode_col, 1.5, 6.0)
			draw_circle(dpos, 3.5, mode_col)
			if u.order_mode == Unit.OrderMode.ATTACK_GROUND:
				draw_arc(dpos, 10.0, 0.0, TAU, 16, mode_col, 1.5)
			prev_pt = dpos
		var index := 0
		for cmd: Dictionary in u.orders:
			index += 1
			var val = cmd.get("value", null)
			var q_pt: Variant = null
			if val is Vector2:
				q_pt = val
			elif val is Vector2i:
				q_pt = bmap.cell_to_world(val)
			elif cmd.mode == Unit.OrderMode.REPAIR_BRIDGE:
				var bridge := bmap.get_bridge_by_id(val)
				if not bridge.is_empty(): q_pt = bridge.center
			elif is_instance_valid(val) and val is EntityBase and world.spotted(val, 0):
				q_pt = val.position
			if q_pt is Vector2:
				var qp := q_pt as Vector2
				var cmode := int(cmd.get("mode", 0))
				var q_col := Color("71e598ba")
				match cmode:
					Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.ATTACK_TARGET, Unit.OrderMode.ATTACK_GROUND: q_col = Color("ff574ac7")
					Unit.OrderMode.PATROL: q_col = Color("ffdb3dc2")
					Unit.OrderMode.GUARD, Unit.OrderMode.FOLLOW: q_col = Color("73e1ffba")
				draw_dashed_line(prev_pt, qp, q_col, 1.3, 5.0)
				draw_rect(Rect2(qp - Vector2(3, 3), Vector2(6, 6)), q_col)
				if u == world.selected_entities[0]: draw_string(UITheme.FONT, qp + Vector2(5, -5), str(index), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, q_col)
				prev_pt = qp
