class_name TacticalOverlay
extends Node2D
## Renders selection box, active/queued unit order paths, sensor alerts, and placement/targeting reticles.

var world: BattleWorld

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
	if world._box_selecting:
		var rect_screen := Rect2(world._box_start_screen, world._box_end_screen - world._box_start_screen).abs()
		var xform_inv: Transform2D = get_viewport().get_canvas_transform().affine_inverse()
		var tl: Vector2 = xform_inv * rect_screen.position
		var br: Vector2 = xform_inv * rect_screen.end
		var wr := Rect2(tl, br - tl).abs()
		draw_rect(wr, Color(0.20, 0.95, 0.35, 0.14), true)
		draw_rect(wr, Color(0.25, 1.0, 0.40, 0.90), false, 1.8)

	# 1b. Selected unit active orders, queued waypoints, and range rings
	if not world.selected_entities.is_empty():
		_draw_unit_orders()
		if world.selected_entities.size() == 1:
			var source := world.selected_entities[0]
			if source is Unit and source.team == GameData.Team.PLAYER and source.entity_id == "mcv":
				var base_cell := bmap.world_to_cell(source.position)
				var footprint := Rect2(Vector2(base_cell - Vector2i.ONE) * GameData.TILE_SIZE, Vector2(GameData.BUILDINGS.con_yard.size) * GameData.TILE_SIZE)
				var possible: bool = source.deployment_available() and world.can_deploy_at(base_cell, source)
				draw_rect(footprint, Color("74e49d") if possible else Color("ff725e"), false, 2.0)
			if source is Unit and source.team == GameData.Team.PLAYER and source.on_highland():
				var reach: float = source.get_active_weapon().get("range", 0.0)
				if source.field_range(reach) > reach:
					draw_arc(source.position, source.field_range(reach), 0.0, TAU, 80, Color("f7d071bf"), 1.5)
			if source is Building and source.team == GameData.Team.PLAYER and source.def_data.has("weapon"):
				var weapon: Dictionary = source.def_data.weapon
				draw_arc(source.position, weapon.range, 0.0, TAU, 80, Color(0.38, 0.95, 0.55, 0.65), 1.5)
				if weapon.has("min_range"):
					draw_arc(source.position, weapon.min_range, 0.0, TAU, 48, Color.ORANGE_RED, 1.5)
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
		if not overall_ok:
			draw_string(UITheme.FONT, mouse_world + Vector2(18,-28), reason, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.ORANGE_RED)
		for dy in range(sz.y):
			for dx in range(sz.x):
				_draw_placement_tile(origin + Vector2i(dx, dy), overall_ok)
	elif cm == BattleWorld.CursorMode.REPAIR or cm == BattleWorld.CursorMode.SELL:
		var repair := cm == BattleWorld.CursorMode.REPAIR
		var mark := "+" if repair else "$"
		var anchor := mouse_world + Vector2(14, -10)
		draw_string_outline(UITheme.FONT, anchor, mark, HORIZONTAL_ALIGNMENT_LEFT, -1, 23, 4, Color.BLACK)
		draw_string(UITheme.FONT, anchor, mark, HORIZONTAL_ALIGNMENT_LEFT, -1, 23, Color.AQUAMARINE if repair else Color.GOLD)
	elif cm == BattleWorld.CursorMode.ATTACK_MOVE or cm == BattleWorld.CursorMode.PATROL or cm == BattleWorld.CursorMode.FOLLOW or cm == BattleWorld.CursorMode.FORCE_FIRE:
		var reticle_col := Color(1.0, 0.25, 0.20)
		match cm:
			BattleWorld.CursorMode.FORCE_FIRE: reticle_col = Color(1.0, 0.58, 0.14)
			BattleWorld.CursorMode.FOLLOW: reticle_col = Color.SKY_BLUE
			BattleWorld.CursorMode.PATROL: reticle_col = Color.AQUAMARINE
		draw_arc(mouse_world, 16.0, 0.0, TAU, 20, Color(reticle_col.r, reticle_col.g, reticle_col.b, 0.85), 2.0)
		draw_line(mouse_world - Vector2(22, 0), mouse_world + Vector2(22, 0), reticle_col, 1.8)
		draw_line(mouse_world - Vector2(0, 22), mouse_world + Vector2(0, 22), reticle_col, 1.8)
		if cm == BattleWorld.CursorMode.FORCE_FIRE:
			draw_circle(mouse_world, 4.0, Color(1.0, 0.72, 0.18, 0.90))
	elif cm == BattleWorld.CursorMode.SUPERWEAPON:
		var nuke := world.selected_power == "nuclear_silo"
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

func _draw_placement_tile(cell: Vector2i, valid: bool) -> void:
	var col := Color(0.20, 0.95, 0.35, 0.42) if valid else Color(0.98, 0.20, 0.20, 0.48)
	var rect := Rect2(Vector2(cell * GameData.TILE_SIZE), Vector2.ONE * GameData.TILE_SIZE)
	draw_rect(rect, col, true)
	draw_rect(rect, col.lightened(0.4), false, 1.5)

func _draw_unit_orders() -> void:
	var bmap := world.battle_map
	for u in world._get_selected_units():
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
				if is_instance_valid(u.target_entity) and u.target_entity.is_alive:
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
			draw_dashed_line(prev_pt, dpos, mode_col, 1.5, 6.0)
			draw_circle(dpos, 3.5, mode_col)
			if u.order_mode == Unit.OrderMode.ATTACK_GROUND:
				draw_arc(dpos, 10.0, 0.0, TAU, 16, mode_col, 1.5)
			prev_pt = dpos
		for cmd: Dictionary in u.orders:
			var val = cmd.get("value", null)
			var q_pt: Variant = null
			if val is Vector2:
				q_pt = val
			elif val is Vector2i:
				q_pt = bmap.cell_to_world(val)
			elif cmd.mode == Unit.OrderMode.REPAIR_BRIDGE:
				var bridge := bmap.get_bridge_by_id(val)
				if not bridge.is_empty(): q_pt = bridge.center
			elif is_instance_valid(val):
				q_pt = (val as Node2D).position
			if q_pt is Vector2:
				var qp := q_pt as Vector2
				var cmode := int(cmd.get("mode", 0))
				var q_col := Color(1.0, 0.58, 0.18, 0.78) if (cmode == Unit.OrderMode.ATTACK_MOVE or cmode == Unit.OrderMode.ATTACK_TARGET or cmode == Unit.OrderMode.ATTACK_GROUND) else Color(0.45, 0.92, 1.0, 0.72)
				draw_dashed_line(prev_pt, qp, q_col, 1.3, 5.0)
				draw_rect(Rect2(qp - Vector2(3, 3), Vector2(6, 6)), q_col)
				prev_pt = qp
