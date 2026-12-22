extends RefCounted
## Apply player orders to the current selection and report partial execution.

const FormationPlanner := preload("res://scripts/world/systems/formation_planner.gd")
const PlayerSelection := preload("res://scripts/world/systems/player_selection.gd")

var world: BattleWorld
var selection: PlayerSelection

func _init(w: BattleWorld, selected: PlayerSelection) -> void:
	world = w
	selection = selected

func dispatch_unit_repair(world_pos: Vector2, append := false) -> bool:
	var unit := selection.pick_entity_at(world_pos) as Unit
	if unit == null or unit.team != GameData.Team.PLAYER or not EntityBase.Logistics.needs_service(unit): return false
	var helpers: Array[Unit] = []
	for u in world.get_team_units(unit.team):
		if not u.is_repair_vehicle(): continue
		if u.order_mode == Unit.OrderMode.SERVICE and u.target_entity == unit: return true
		if append or u.order_mode not in [Unit.OrderMode.SERVICE, Unit.OrderMode.SEEK_SERVICE]: helpers.append(u)
	var helper := EntityBase.Logistics.nearest_service(unit, helpers) as Unit
	if helper != null:
		helper.issue(Unit.OrderMode.SERVICE, unit, append)
		world.fx.spawn_move_marker(unit.position, false)
		world.status_message.emit(world.tr("ORDER_REPAIR") % [helper.display_name, unit.display_name], Color.LIGHT_GREEN)
		return true
	var facility := EntityBase.Logistics.nearest_service(unit, world.get_team_buildings(unit.team))
	if facility != null:
		unit.issue(Unit.OrderMode.SEEK_SERVICE, facility, append)
		world.fx.spawn_move_marker(facility.position, false)
		world.status_message.emit(world.tr("ORDER_SEND") % [unit.display_name, facility.display_name], Color.LIGHT_GREEN)
		return true
	var missing := world.tr("ORDER_NO_HOSPITAL") if unit.is_infantry else world.tr("ORDER_NO_SERVICE")
	world.status_message.emit(world.tr("ORDER_NO_DOCK") if unit.is_naval() else missing, Color.ORANGE)
	return false

func _ground_impact(point: Vector2) -> Vector2:
	var map := world.battle_map
	var cell := map.world_to_cell(point)
	# The canopy extends above and sideways beyond the occupied tile.
	for dy in [1, 0]:
		for dx in [0, -1, 1]:
			var tree := cell + Vector2i(dx, dy)
			if map.get_tile(tree) != GameData.TileType.TREE: continue
			var center := map.cell_to_world(tree)
			var pixel := Vector2i((point - center).floor()) + SpriteAtlas.REGION / 2 + Vector2i.DOWN * SpriteAtlas.TREE_LIFT
			if not Rect2i(Vector2i.ZERO, SpriteAtlas.REGION).has_point(pixel): continue
			var variant := map.tile_layer.get_cell_atlas_coords(tree).y
			if SpriteAtlas.tree_masks[variant].get_bitv(pixel): return center
	return map.cell_to_world(cell) if map.get_tile(cell) == GameData.TileType.TREE else point

func issue_force_fire_order(world_pos: Vector2, append := false) -> void:
	var sel_units := selection.get_selected_units()
	if sel_units.is_empty():
		return
	var clicked_ent: EntityBase = selection.pick_entity_at(world_pos)
	var fire_pos: Vector2 = clicked_ent.position if clicked_ent != null else _ground_impact(world_pos)
	var issued := 0
	for u in sel_units:
		var weapon: Dictionary = u.def_data.weapon if u._is_wing else u.get_active_weapon()
		if not GameData.can_force_fire(weapon): continue
		u.issue(Unit.OrderMode.ATTACK_GROUND, fire_pos, append)
		issued += 1
	order_feedback(fire_pos, sel_units.size(), issued, 0, 0, true)

func order_feedback(point: Vector2, total: int, issued: int, blocked := 0, full := 0, hostile := false, patrol := false) -> void:
	if issued > 0:
		world.fx.spawn_move_marker(point, hostile, patrol)
		AudioSynth.play("attack" if hostile else "move")
	if issued == total: return
	var summary := world.tr("ORDER_ASSIGNED") % [issued, total]
	if blocked > 0: summary += world.tr("ORDER_UNREACHABLE") % blocked
	if full > 0: summary += world.tr("ORDER_FULL") % full
	if issued + blocked + full < total: summary += world.tr("ORDER_INVALID") % (total - issued - blocked - full)
	world.status_message.emit(summary, Color.ORANGE)

func follow_order(leader: Unit, append: bool) -> void:
	if leader == null or not world.allied(leader.team, GameData.Team.PLAYER):
		world.status_message.emit(world.tr("ORDER_ALLY_REQUIRED"), Color.ORANGE)
		return
	var squad := selection.get_selected_units()
	squad.erase(leader)
	if squad.is_empty():
		world.status_message.emit(world.tr("ORDER_SELECT_FIRST"), Color.ORANGE)
		return
	var sent := 0
	var blocked := 0
	for u in squad:
		if not u.can_follow(leader): continue
		if not u.can_travel_to(leader.position):
			blocked += 1
			continue
		u.issue(Unit.OrderMode.FOLLOW, leader, append)
		sent += 1
	order_feedback(leader.position, squad.size(), sent, blocked)

func try_order(world_pos: Vector2, clicked: EntityBase, append: bool) -> bool:
	var sel_units := selection.get_selected_units()
	if sel_units.is_empty():
		if clicked != null: return false
		var assigned := false
		for e in world.selected_entities:
			if e is Building and e.team == GameData.Team.PLAYER and e.supports_rally():
				(e as Building).rally_point = world_pos
				e.queue_redraw()
				assigned = true
		if assigned:
			world.fx.spawn_move_marker(world_pos, false)
			AudioSynth.play("move")
		return assigned

	if clicked != null:
		var issued := 0
		var blocked := 0
		var full := 0
		var hostile := selection.is_enemy(clicked)
		var serviceable := clicked.is_building() and clicked.entity_id != "outpost" and (
			clicked.team == GameData.Team.NEUTRAL or (world.allied(clicked.team, GameData.Team.PLAYER) and (clicked.hp < clicked.max_hp or not clicked.demolition.is_empty())))
		var service_mode := Unit.OrderMode.SERVICE if clicked is Unit else Unit.OrderMode.SEEK_SERVICE
		var riders: Array[Unit] = []
		if clicked.capacity > 0 and not hostile: riders = EntityBase.Logistics.incoming(clicked, GameData.Team.PLAYER)
		for u in sel_units:
			if hostile or (u.can_capture and serviceable):
				if not u.can_target(clicked): continue
				if (u.can_capture or u.entity_id == "spy") and clicked.is_building() and world.battle_map.approach_point(u.position, clicked.position, clicked.radius + 26.0) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.ATTACK_TARGET, clicked, append)
			elif u.can_charge(clicked):
				if world.battle_map.approach_point(u.position, clicked.position, u.def_data.weapon.range) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.CHARGE, clicked, append)
			elif u.can_harvest and clicked.team == u.team and clicked.entity_id == "refinery":
				var teleport := u.faction == "allied" and u.cargo > 0
				if world.battle_map.approach_point(u.position, clicked.position, clicked.radius + 32.0, teleport) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.RETURN_ORE, clicked, append)
			elif u.can_order_service(service_mode, clicked):
				var point := EntityBase.Logistics.service_point(u, clicked) if clicked is Unit else EntityBase.Logistics.service_point(clicked, u)
				if point == Vector2.INF:
					blocked += 1
					continue
				u.issue(service_mode, clicked, append)
			elif EntityBase.Logistics.compatible(clicked, u):
				if u in riders:
					issued += 1
					continue
				if riders.size() + clicked.passengers.size() >= clicked.capacity:
					full += 1
					continue
				if EntityBase.Logistics.boarding_point(u, clicked) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.BOARD, clicked, append)
				riders.append(u)
			else:
				continue
			issued += 1
		if issued + blocked + full == 0 and not hostile and clicked.team != GameData.Team.NEUTRAL: return false
		order_feedback(clicked.position, sel_units.size(), issued, blocked, full, hostile)
		return true

	var bridge := world.battle_map.find_broken_bridge_at(world_pos)
	var cell := world.battle_map.world_to_cell(world_pos)
	var mining := world.battle_map.ore_amounts.has(cell)
	if bridge >= 0 or mining:
		var sent := 0
		var blocked := 0
		for u in sel_units:
			if bridge >= 0 and u.can_capture:
				var center: Vector2 = world.battle_map.get_bridge_by_id(bridge).center
				if world.battle_map.approach_point(u.position, center, Unit.BRIDGE_REPAIR_RANGE) == Vector2.INF:
					blocked += 1
					continue
				u.issue(Unit.OrderMode.REPAIR_BRIDGE, bridge, append)
			elif mining and u.can_harvest:
				if not u.can_travel_to(world_pos):
					blocked += 1
					continue
				u.issue(Unit.OrderMode.HARVEST, cell, append)
			else: continue
			sent += 1
		if sent + blocked > 0:
			order_feedback(world_pos, sel_units.size(), sent, blocked)
			return true

	formation_order(sel_units, world_pos, Unit.OrderMode.MOVE, append)
	return true

func formation_order(squad: Array[Unit], center: Vector2, mode: int, append: bool, direction := Vector2.ZERO, reverse := false, area := Rect2()) -> void:
	var n := squad.size()
	if n == 0: return
	var destinations := FormationPlanner.formation_slots(world, squad, center, false, direction)
	var crossings := FormationPlanner.crossings(world.battle_map, destinations) if not append else {}
	var locked := world.fleet_locked if FormationPlanner.is_fleet(squad) else world.formation_locked
	if crossings.is_empty() and not append and locked: crossings = FormationPlanner.regroup(world.battle_map, destinations, center)
	var speed := FormationPlanner.common_speed(destinations.keys(), locked)
	for u: Unit in destinations:
		var maneuver := {}
		if reverse and u.has_turret and not u._is_fleet: maneuver.reverse = true
		if direction != Vector2.ZERO: maneuver.heading = direction.angle()
		if area.has_area(): maneuver.area = area
		if crossings.has(u): maneuver.via = crossings[u]
		u.issue(mode, destinations[u], append, speed, maneuver)
	order_feedback(center, n, destinations.size(), n - destinations.size(), 0, mode == Unit.OrderMode.ATTACK_MOVE, mode == Unit.OrderMode.PATROL)

func scatter_selected_units() -> int:
	var sel_units := selection.get_selected_units()
	if sel_units.is_empty():
		return 0
	var movable: Array[Unit] = []
	var centroid := Vector2.ZERO
	for u in sel_units:
		if u._is_wing and u.landed:
			continue
		movable.append(u)
		centroid += u.position
	if movable.is_empty():
		return 0
	centroid /= float(movable.size())
	var world_bounds: Vector2 = world.battle_map.get_world_size()
	for i in range(movable.size()):
		var u: Unit = movable[i]
		var offset: Vector2 = u.position - centroid
		var dir: Vector2 = offset.normalized() if offset.length_squared() > 4.0 else Vector2.from_angle(float(i) * 2.39996 + u._hull_angle)
		var desired: Vector2 = (u.position + dir * 72.0).clamp(Vector2.ONE * 16.0, world_bounds - Vector2.ONE * 16.0)
		var dest: Vector2 = desired
		if u.uses_water_paths():
			if not world.battle_map.water_passable(world.battle_map.world_to_cell(desired), u.amphibious()):
				dest = u.position
		elif not u._is_air_def:
			for step_d: float in [72.0, 48.0]:
				var probe: Vector2 = (u.position + dir * step_d).clamp(Vector2.ONE * 16.0, world_bounds - Vector2.ONE * 16.0)
				var pc := world.battle_map.world_to_cell(probe)
				if world.battle_map.is_walkable_tile(pc):
					dest = world.battle_map.cell_to_world(pc)
					break
			if not world.battle_map.is_walkable_tile(world.battle_map.world_to_cell(dest)):
				var c := world.battle_map.find_nearest_walkable(world.battle_map.world_to_cell(desired), 5)
				dest = world.battle_map.cell_to_world(c)
		u.issue(Unit.OrderMode.MOVE, dest, false)
	world.fx.spawn_move_marker(centroid, false)
	AudioSynth.play("move")
	return movable.size()
