extends RefCounted
## Translate input and cursor modes into selections and orders.

const FormationPlanner := preload("res://scripts/world/systems/formation_planner.gd")
const PlayerSelection := preload("res://scripts/world/systems/player_selection.gd")
const PlayerOrders := preload("res://scripts/world/systems/player_orders.gd")

var world: BattleWorld
var selection: PlayerSelection
var orders: PlayerOrders
var _pressed_enemy: EntityBase
var front_origin := Vector2.INF
var front := Vector2.ZERO

func _init(w: BattleWorld) -> void:
	world = w
	selection = PlayerSelection.new(w)
	orders = PlayerOrders.new(w, selection)

func select_power(id: String) -> void:
	if not world.power_ready(GameData.Team.PLAYER, id): return
	set_cursor_mode(BattleWorld.CursorMode.SUPERWEAPON if GameData.BUILDINGS[id].has("superweapon") else BattleWorld.CursorMode.SUPPORT)
	world.selected_power = id
	AudioSynth.play("click")

func set_cursor_mode(mode: int) -> void:
	if mode == BattleWorld.CursorMode.PLACE_BUILDING and world.get_ready_building(GameData.Team.PLAYER, world.placement_track).is_empty(): return
	world._box_selecting = false
	world._wall_start = Vector2i(-1, -1)
	world._last_clicked_entity = null
	world.selected_power = ""
	world.chrono_origin = Vector2.INF
	world.cursor_mode = mode
	world.tactical_overlay.queue_redraw()

func handle_world_input(event: InputEvent) -> void:
	if world.match_ended:
		return

	if world.camera != null and (event is InputEventMouseButton or event is InputEventMouseMotion):
		var cam := world.camera
		var forming := world.cursor_mode == BattleWorld.CursorMode.NORMAL and selection.can_form_line()
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and not event.pressed and cam._right_down:
			var point: Vector2 = world.get_canvas_transform().affine_inverse() * battle_pixel(event.position)
			var deploy := forming and cam._right_dragging
			var reverse: bool = event.ctrl_pressed and world.cursor_mode == BattleWorld.CursorMode.NORMAL and not selection.get_selected_units().is_empty()
			front = Vector2.ZERO
			if deploy or reverse:
				cam.handle_camera_input(event)
				var center := front_origin if deploy else point
				orders.formation_order(selection.get_selected_units(), center, Unit.OrderMode.MOVE, event.shift_pressed, point - center, reverse)
				return
		if world.camera.handle_camera_input(event, forming):
			if Profile.option("right_click_orders", false) and world.cursor_mode == BattleWorld.CursorMode.NORMAL and not world.selected_entities.is_empty() and event is InputEventMouseButton:
				var rb := event as InputEventMouseButton
				var rpos := world.get_canvas_transform().affine_inverse() * rb.position
				handle_click(rpos, rb.shift_pressed, true)
			else:
				cancel_action()
		if forming and cam._right_down:
			var inverse := world.get_canvas_transform().affine_inverse()
			front_origin = inverse * cam._right_origin
			front = inverse * battle_pixel(event.position) - front_origin if cam._right_dragging else Vector2.ZERO
			world.tactical_overlay.queue_redraw()

	if event is InputEventKey and event.pressed and not event.echo:
		handle_hotkey(event as InputEventKey)
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				on_left_press(mb)
			else:
				on_left_release(mb)
	elif event is InputEventMouseMotion and world._box_selecting:
		world._box_end_screen = battle_pixel(event.position)
		world.tactical_overlay.queue_redraw()

func handle_hotkey(ev: InputEventKey) -> void:
	var kc: int = Profile.command(ev.keycode)
	if ev.ctrl_pressed and kc == KEY_V:
		world.formation_locked = not world.formation_locked
		world.status_message.emit(world.tr("ORDER_FORMATION_LOCKED" if world.formation_locked else "ORDER_FORMATION_UNLOCKED"), Color.SKY_BLUE)
		return
	if ev.ctrl_pressed and kc == KEY_G:
		var squad := selection.get_selected_units()
		if squad.is_empty(): return
		var priority := (squad[0].priority + 1) % Unit.PRIORITIES.size()
		for u in squad:
			u.priority = priority
			if u.order_mode in [Unit.OrderMode.MOVE, Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.IDLE, Unit.OrderMode.GUARD, Unit.OrderMode.PATROL]:
				u.target_entity = null
				u._scan_timer = 0
		world.status_message.emit(world.tr("ORDER_PRIORITY") % world.tr(Unit.PRIORITIES[priority]), Color.SKY_BLUE)
		return
	if kc >= KEY_0 and kc <= KEY_9:
		var grp: int = kc - KEY_0
		if ev.ctrl_pressed and ev.shift_pressed:
			for e in world.selected_entities:
				if e is Building and e.team == 0 and e.supports_rally():
					e.reinforce_group = -1 if e.reinforce_group == grp else grp
					world.status_message.emit(world.tr("ORDER_REINFORCE_OFF") if e.reinforce_group < 0 else world.tr("ORDER_REINFORCE_ON") % grp, Color.SKY_BLUE)
			return
		if ev.ctrl_pressed:
			world._last_select_key = -1
			var members := world.selected_entities.filter(func(e): return e.team == GameData.Team.PLAYER)
			if members.is_empty(): return
			world.control_groups[grp] = members
			world.unit_layer.mark_groups_dirty()
			world.status_message.emit(world.tr("ORDER_GROUP") % [grp, members.size()], Color(0.55, 0.85, 1.0))
			AudioSynth.play("click")
		else:
			selection.select_control_group(grp, ev.shift_pressed)
		return
	if ev.ctrl_pressed and kc in [KEY_F1, KEY_F2, KEY_F3]:
		production_template(kc, true)
		return
	command(kc)

func command(kc: int) -> void:
	if kc != KEY_T: world._last_select_key = -1
	match kc:
		KEY_K, KEY_L:
			var mode := BattleWorld.CursorMode.REPAIR if kc == KEY_K else BattleWorld.CursorMode.SELL
			set_cursor_mode(BattleWorld.CursorMode.NORMAL if world.cursor_mode == mode else mode)
			world.hud_dirty.emit()
		KEY_T:
			var now := Time.get_ticks_msec()
			selection.select_same_type(selection.get_selected_units(), world._last_select_key == KEY_T and now - world._last_select_time < 400)
			world._last_select_key = KEY_T
			world._last_select_time = now
			world.hud_dirty.emit()
		KEY_P, KEY_F:
			if selection.get_selected_units().is_empty(): return
			set_cursor_mode(BattleWorld.CursorMode.PATROL if kc == KEY_P else BattleWorld.CursorMode.FOLLOW)
			AudioSynth.play("click", -2.0)
			world.status_message.emit(world.tr("ORDER_PATROL") if kc == KEY_P else world.tr("ORDER_FOLLOW"), Color.SKY_BLUE)
		KEY_V:
			world.formation = (world.formation + 1) % BattleWorld.FORMATIONS.size()
			AudioSynth.play("click", -3.0)
			world.status_message.emit(world.tr("ORDER_FORMATION") + world.tr(BattleWorld.FORMATIONS[world.formation]), Color.SKY_BLUE)
		KEY_A:
			if not selection.get_selected_units().is_empty():
				set_cursor_mode(BattleWorld.CursorMode.ATTACK_MOVE)
				AudioSynth.play("click", -2.0)
				world.status_message.emit(world.tr("ORDER_ATTACK_MOVE"), Color(1.0, 0.45, 0.25))
		KEY_C:
			if not selection.get_selected_units().is_empty():
				set_cursor_mode(BattleWorld.CursorMode.FORCE_FIRE)
				AudioSynth.play("click", -2.0)
				world.status_message.emit(world.tr("ORDER_FORCE_FIRE"), Color(1.0, 0.62, 0.18))
		KEY_X:
			orders.scatter_selected_units()
		KEY_B:
			selection.select_combat_army()
		KEY_M:
			world.camera.toggle_tracking(selection.get_selected_units())
			world.status_message.emit(world.tr("TRACK_OFF" if world.camera.tracking.is_empty() else "CMD_TRACK"), Color.SKY_BLUE)
		KEY_F4, KEY_Y:
			selection.cycle_attention(kc == KEY_F4)
		KEY_I:
			selection.cycle_idle()
		KEY_F1, KEY_F2, KEY_F3:
			production_template(kc, false)
		KEY_N:
			selection.cycle_harvester()
		KEY_U:
			var units := selection.get_selected_units()
			if units.is_empty(): units = world.get_team_units(GameData.Team.PLAYER)
			var injured := units.filter(func(u: Unit): return u.hp < u.max_hp and u.visible)
			if injured.is_empty(): return
			selection.clear_selection()
			for u in injured: selection.add_to_selection(u)
			world.hud_dirty.emit()
		KEY_S, KEY_G, KEY_Z, KEY_J:
			var squad := selection.get_selected_units()
			if squad.is_empty(): return
			if world.cursor_mode in [BattleWorld.CursorMode.ATTACK_MOVE, BattleWorld.CursorMode.PATROL, BattleWorld.CursorMode.FOLLOW, BattleWorld.CursorMode.FORCE_FIRE]:
				set_cursor_mode(BattleWorld.CursorMode.NORMAL)
			for u in squad:
				match kc:
					KEY_S: u.order_stop()
					KEY_G: u.order_guard()
					KEY_Z: u.order_guard(Unit.Stance.AGGRESSIVE)
					KEY_J: u.order_stop(Unit.Stance.SILENT)
			world.status_message.emit(world.tr(Profile.COMMANDS[kc]) + world.tr("ORDER_COUNT") % squad.size(), Color.SKY_BLUE)
			AudioSynth.play("select")
			world.hud_dirty.emit()
		KEY_D:
			var deployed_any: bool = false
			var pre_units := selection.get_selected_units()
			for e in world.selected_entities.duplicate():
				if e is Building and e.team == GameData.Team.PLAYER:
					e.activate()
					deployed_any = true
			for u in pre_units:
				if is_instance_valid(u) and u.is_alive and u.trigger_deploy():
					deployed_any = true
			if deployed_any:
				world.hud_dirty.emit()
		KEY_H:
			selection.cycle_con_yard()
		KEY_SPACE:
			if world.last_alert_pos != Vector2.ZERO:
				selection.focus_camera(world.last_alert_pos)
		KEY_ESCAPE:
			cancel_action()

func cycle_attention(factory: bool) -> void:
	selection.cycle_attention(factory)

func production_template(key: int, store: bool) -> void:
	var label := Profile.key_name(key)
	var slot := "batch_%s_%d" % [world.get_team_faction(0), key - KEY_F1]
	if store:
		var items := []
		for track in GameData.UNIT_TRACKS:
			for entry in world.get_queue(0, track): items.append(entry.id)
		if items.is_empty():
			world.status_message.emit(world.tr("ORDER_BATCH_EMPTY"), Color.ORANGE)
			return
		Profile.put(slot, items)
		world.status_message.emit(world.tr("ORDER_BATCH_SAVED") % [label, items.size()], Color.LIGHT_GREEN)
		return
	var items: Array = Profile.option(slot, [])
	if items.is_empty():
		world.status_message.emit(world.tr("ORDER_BATCH_HINT") % label, Color.SKY_BLUE)
		return
	var queued := 0
	for id in items:
		if world.enqueue_item(0, id): queued += 1
	world.status_message.emit(world.tr("ORDER_BATCH") % [label, queued, items.size()], Color.LIGHT_GREEN if queued == items.size() else Color.ORANGE)

func select_control_group(grp: int, additive := false) -> void:
	selection.select_control_group(grp, additive)

func drag_selecting() -> bool:
	return world._box_selecting and world._box_start_screen.distance_squared_to(world._box_end_screen) >= 36.0

func battlefield_cursor(world_pos: Vector2) -> Control.CursorShape:
	world.tactical_overlay.hover_enemy = null
	var mode := world.cursor_mode
	if mode == BattleWorld.CursorMode.PLACE_BUILDING:
		var id := world.get_ready_building(GameData.Team.PLAYER, world.placement_track)
		return Control.CURSOR_CROSS if world.can_place_building(0, id, get_placement_origin(world_pos, id)) else Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.SELL:
		var site := selection.pick_building_at(world_pos, 0)
		return Control.CURSOR_POINTING_HAND if site != null and site.def_data.tab != "neutral" else Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.REPAIR:
		var site := selection.pick_building_at(world_pos, 0)
		if site != null: return Control.CURSOR_POINTING_HAND if site.hp < site.max_hp or site.is_repairing else Control.CURSOR_FORBIDDEN
		var patient := selection.pick_entity_at(world_pos) as Unit
		return Control.CURSOR_POINTING_HAND if patient != null and patient.team == 0 and EntityBase.Logistics.needs_service(patient) else Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.AIRDROP and world.fog_of_war.is_world_visible(world_pos):
		var zone := EntityBase.Logistics.drop_zone(world, world.battle_map.world_to_cell(world_pos))
		return Control.CURSOR_CROSS if not zone.is_empty() else Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.FOLLOW:
		var leader := selection.pick_entity_at(world_pos)
		if leader == null: return movement_cursor(world_pos, selection.get_selected_units(), Control.CURSOR_DRAG)
		if leader is Building and world.allied(leader.team, 0): return Control.CURSOR_DRAG
		if leader is Unit:
			for unit in selection.get_selected_units():
				if unit.can_follow(leader): return Control.CURSOR_DRAG
		return Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.PATROL:
		return movement_cursor(world_pos, selection.get_selected_units(), Control.CURSOR_MOVE)
	if mode not in [BattleWorld.CursorMode.NORMAL, BattleWorld.CursorMode.ATTACK_MOVE] or drag_selecting():
		return Control.CURSOR_CROSS
	var target := selection.pick_entity_at(world_pos)
	var squad := selection.get_selected_units()
	if not squad.is_empty() and selection.is_enemy(target):
		for unit in squad:
			if unit.can_target(target):
				if target is Building and (unit.can_capture or unit.entity_id == "spy"): return Control.CURSOR_DRAG
				world.tactical_overlay.hover_enemy = target
				return Control.CURSOR_CROSS
		return Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.ATTACK_MOVE:
		return movement_cursor(world_pos, squad, Control.CURSOR_CROSS)
	if target is Unit and target.entity_id == "mcv" and target.team == 0 and target.selected and world.selected_entities.size() == 1:
		var possible: bool = target.deployment_available() and world.can_deploy_at(world.battle_map.world_to_cell(target.position), target)
		return Control.CURSOR_CAN_DROP if possible else Control.CURSOR_FORBIDDEN
	if target == null:
		if squad.is_empty(): return Control.CURSOR_ARROW
		if world.battle_map.find_broken_bridge_at(world_pos) >= 0 and squad.any(func(u): return u.can_capture):
			return Control.CURSOR_POINTING_HAND
		if world.battle_map.ore_amounts.has(world.battle_map.world_to_cell(world_pos)) and world.fog_of_war.is_world_visible(world_pos) and squad.any(func(u): return u.can_harvest):
			return Control.CURSOR_POINTING_HAND
		return movement_cursor(world_pos, squad, Control.CURSOR_MOVE)
	if target is Building:
		for unit in squad:
			if (unit.can_capture or unit.entity_id == "spy") and unit.can_target(target): return Control.CURSOR_DRAG
	return Control.CURSOR_POINTING_HAND

func movement_cursor(pos: Vector2, squad: Array[Unit], shape: Control.CursorShape) -> Control.CursorShape:
	var map := world.battle_map
	var cell := map.world_to_cell(pos)
	if not map.in_bounds(cell): return Control.CURSOR_FORBIDDEN
	if not world.fog_of_war.is_world_visible(pos): return shape
	# Preview the pointed tile without running a naval path search on every mouse motion.
	for unit in squad:
		if unit.uses_water_paths():
			if map.water_passable(cell, unit.amphibious()): return shape
		elif unit.can_travel_to(pos): return shape
	return Control.CURSOR_FORBIDDEN

func issue_map_target(world_pos: Vector2, append: bool) -> bool:
	match world.cursor_mode:
		BattleWorld.CursorMode.AIRDROP:
			var site: Building = world.selected_entities[0] as Building if world.selected_entities.size() == 1 else null
			if site == null or site.team != GameData.Team.PLAYER or not site.drop_ready():
				set_cursor_mode(BattleWorld.CursorMode.NORMAL)
			elif world.launch_airdrop(site, world_pos):
				set_cursor_mode(BattleWorld.CursorMode.NORMAL)
			else:
				world.status_message.emit(world.tr("ORDER_NO_SPACE"), Color.ORANGE)
		BattleWorld.CursorMode.ATTACK_MOVE, BattleWorld.CursorMode.PATROL:
			var mode := Unit.OrderMode.PATROL if world.cursor_mode == BattleWorld.CursorMode.PATROL else Unit.OrderMode.ATTACK_MOVE
			var target := selection.pick_entity_at(world_pos) if mode == Unit.OrderMode.ATTACK_MOVE else null
			if selection.is_enemy(target):
				orders.try_order(world_pos, target, append)
			else:
				orders.formation_order(selection.get_selected_units(), world_pos, mode, append)
			set_cursor_mode(BattleWorld.CursorMode.NORMAL)
		BattleWorld.CursorMode.FORCE_FIRE:
			orders.issue_force_fire_order(world_pos, append)
			set_cursor_mode(BattleWorld.CursorMode.NORMAL)
		BattleWorld.CursorMode.SUPERWEAPON, BattleWorld.CursorMode.SUPPORT:
			var id := world.selected_power
			if id == "chronosphere" and world.chrono_origin == Vector2.INF:
				if world.chrono_area(world_pos).is_empty():
					world.status_message.emit(world.tr("BATTLE_CHRONO_EMPTY"), Color.ORANGE)
				else:
					world.chrono_origin = world_pos
					world.tactical_overlay.queue_redraw()
				return true
			if world.fire_power(GameData.Team.PLAYER, id, world_pos):
				world.status_message.emit(world.tr("ORDER_POWER") % GameData.BUILDINGS[id].name, Color.LIGHT_GREEN)
		_:
			return false
	return true

func edit_waypoint(point: Vector2, remove: bool) -> void:
	var changed := 0
	for unit in selection.get_selected_units():
		var nearest := -1
		var distance := INF
		for i in unit.orders.size():
			var cmd: Dictionary = unit.orders[i]
			if cmd.mode not in [Unit.OrderMode.MOVE, Unit.OrderMode.PATROL, Unit.OrderMode.ATTACK_MOVE]: continue
			var d := point.distance_squared_to(cmd.value)
			if d < distance:
				nearest = i
				distance = d
		if nearest < 0: continue
		if remove: unit.orders.remove_at(nearest)
		elif unit.can_travel_to(point): unit.orders[nearest].value = point
		else: continue
		changed += 1
	world.status_message.emit(world.tr("ORDER_REMOVE_POINT" if remove else "ORDER_MOVE_POINT") % changed, Color.SKY_BLUE)
	world.tactical_overlay.queue_redraw()

func on_left_press(mb: InputEventMouseButton) -> void:
	world._last_select_key = -1
	var world_pos := world.get_canvas_transform().affine_inverse() * mb.position
	if mb.alt_pressed and mb.shift_pressed and world.cursor_mode == BattleWorld.CursorMode.NORMAL:
		edit_waypoint(world_pos, mb.ctrl_pressed)
		return
	if mb.alt_pressed and world.cursor_mode == BattleWorld.CursorMode.NORMAL:
		world.request_support(world_pos)
		return
	if world.cursor_mode != BattleWorld.CursorMode.ATTACK_MOVE and issue_map_target(world_pos, mb.shift_pressed): return
	match world.cursor_mode:
		BattleWorld.CursorMode.PLACE_BUILDING:
			var built_id := world.get_ready_building(GameData.Team.PLAYER, world.placement_track)
			var cell := get_placement_origin(world_pos, built_id)
			if built_id == "wall" and world.can_place_building(GameData.Team.PLAYER, built_id, cell):
				world._wall_start = cell
			elif world.place_building(GameData.Team.PLAYER, built_id, cell) == null:
				AudioSynth.play("alert")
				var hint := world.production.placement_error(0, built_id, cell)
				world.status_message.emit(hint, Color.ORANGE)
			return
		BattleWorld.CursorMode.FOLLOW:
			var post := selection.pick_entity_at(world_pos)
			if post == null or (post is Building and world.allied(post.team, 0)):
				var center := world_pos if post == null else post.position
				var squad := selection.get_selected_units()
				var slots := formation_slots(squad, center)
				for unit: Unit in slots:
					unit.issue(Unit.OrderMode.GUARD, slots[unit], mb.shift_pressed)
				orders.order_feedback(center, squad.size(), slots.size(), squad.size() - slots.size())
			else:
				orders.follow_order(post as Unit, mb.shift_pressed)
			set_cursor_mode(BattleWorld.CursorMode.NORMAL)
			return
		BattleWorld.CursorMode.REPAIR:
			var b := selection.pick_building_at(world_pos, GameData.Team.PLAYER)
			if b != null:
				if b.hp < b.max_hp or b.is_repairing:
					b.is_repairing = not b.is_repairing
					AudioSynth.play("click")
			elif orders.dispatch_unit_repair(world_pos, mb.shift_pressed):
				AudioSynth.play("click")
			return
		BattleWorld.CursorMode.SELL:
			var b := selection.pick_building_at(world_pos, GameData.Team.PLAYER)
			if b != null and b.def_data.tab != "neutral":
				set_cursor_mode(BattleWorld.CursorMode.NORMAL)
				if world.remaining_bases(GameData.Team.PLAYER) == 1:
					world.last_sale_requested.emit(b)
				else:
					world.sell_building(b)
			return

	# Keep the moving target under the initial press until the gesture becomes a drag.
	var target := selection.pick_entity_at(world_pos) if not mb.ctrl_pressed and not selection.get_selected_units().is_empty() else null
	_pressed_enemy = target if selection.is_enemy(target) else null
	world._box_selecting = true
	world._box_start_screen = mb.position
	world._box_end_screen = mb.position
	world.tactical_overlay.queue_redraw()

func battle_pixel(pixel: Vector2) -> Vector2:
	return pixel.clamp(Vector2.ZERO, world.get_viewport_rect().size - Vector2(RTSCamera.SIDEBAR_WIDTH, 0))

func wall_line(end: Vector2i) -> Array:
	var offset := end - world._wall_start
	if absi(offset.x) >= absi(offset.y): offset.y = 0
	else: offset.x = 0
	var line := []
	for i in maxi(absi(offset.x), absi(offset.y)) + 1:
		var cell := world._wall_start + offset.sign() * i
		line.append([cell.x, cell.y])
	return line

func place_wall_segment(t: int, line: Array) -> void:
	var point: Array = line.pop_front()
	var origin: String = world.team_state[t].defense_faction
	if world.place_building(t, "wall", Vector2i(point[0], point[1])) == null:
		world.status_message.emit(world.tr("ORDER_WALL_OCCUPIED"), Color.ORANGE)
		world.hud_dirty.emit()
		return
	if not line.is_empty():
		world.production.continue_wall_line(t, origin, line)

func on_left_release(mb: InputEventMouseButton) -> void:
	if world._wall_start.x >= 0:
		var line := wall_line(world.battle_map.world_to_cell(world.get_canvas_transform().affine_inverse() * mb.position))
		world._wall_start = Vector2i(-1, -1)
		if battle_pixel(mb.position) != mb.position: return
		for point in line:
			if not world.can_place_building(GameData.Team.PLAYER, "wall", Vector2i(point[0], point[1])):
				world.status_message.emit(world.tr("ORDER_WALL_BLOCKED"), Color.ORANGE)
				return
		var repeat_single := line.size() == 1 and mb.shift_pressed
		place_wall_segment(GameData.Team.PLAYER, line)
		if repeat_single: world.enqueue_item(GameData.Team.PLAYER, "wall")
		return
	if not world._box_selecting:
		return
	world._hq_cycle_idx = 0
	world._harv_cycle_idx = 0
	world._box_end_screen = battle_pixel(mb.position)
	var dragged := drag_selecting()
	world._box_selecting = false

	if world.cursor_mode == BattleWorld.CursorMode.ATTACK_MOVE:
		var inverse := world.get_canvas_transform().affine_inverse()
		if dragged:
			var area := Rect2(inverse * world._box_start_screen, Vector2.ZERO).expand(inverse * world._box_end_screen)
			orders.formation_order(selection.get_selected_units(), area.get_center(), Unit.OrderMode.ATTACK_MOVE, mb.shift_pressed, Vector2.ZERO, false, area)
			set_cursor_mode(BattleWorld.CursorMode.NORMAL)
		else: issue_map_target(inverse * world._box_end_screen, mb.shift_pressed)
	elif dragged:
		world._last_clicked_entity = null
		selection.handle_box_select(mb.shift_pressed)
	elif world._box_end_screen == mb.position:
		var world_pos := world.get_canvas_transform().affine_inverse() * mb.position
		if mb.ctrl_pressed:
			world._last_clicked_entity = null
			orders.issue_force_fire_order(world_pos, mb.shift_pressed)
		elif is_instance_valid(_pressed_enemy):
			world._last_clicked_entity = null
			if _pressed_enemy.is_alive and selection.is_enemy(_pressed_enemy) and world.spotted(_pressed_enemy, 0):
				orders.try_order(world_pos, _pressed_enemy, mb.shift_pressed)
		else:
			handle_click(world_pos, mb.shift_pressed)
	_pressed_enemy = null
	world.tactical_overlay.queue_redraw()
	world.hud_dirty.emit()

func handle_click(world_pos: Vector2, shift_held := false, orders_only := false) -> void:
	var clicked: EntityBase = selection.pick_entity_at(world_pos)
	var now: int = Time.get_ticks_msec()

	if not shift_held and not orders_only and world.selected_entities.size() == 1 and clicked != null and clicked == world.selected_entities[0] and clicked.team == GameData.Team.PLAYER:
		if clicked is Building:
			if not clicked.passengers.is_empty():
				clicked.activate()
			elif clicked.supports_rally() or clicked.entity_id == "con_yard":
				for b in world.get_team_buildings(GameData.Team.PLAYER):
					if b.entity_id == clicked.entity_id:
						b.is_primary = b == clicked
						b.queue_redraw()
				world.status_message.emit(world.tr("ORDER_PRIMARY") + clicked.display_name, Color.LIGHT_GREEN)
				AudioSynth.play("click")
			world.hud_dirty.emit()
			return
		if clicked is Unit and clicked.deployment_available() and (clicked.entity_id == "mcv" or clicked.capacity > 0 or clicked != world._last_clicked_entity or now - world._last_click_time >= 380):
			world._last_clicked_entity = null
			if clicked.trigger_deploy(): world.hud_dirty.emit()
			return
	if not world.selected_entities.is_empty() and orders.try_order(world_pos, clicked, shift_held):
		world._last_clicked_entity = null
		return
	if orders_only: return
	if clicked == null:
		world._last_clicked_entity = null
		if not shift_held:
			selection.clear_selection()
		return

	if clicked.team != GameData.Team.PLAYER:
		world._last_clicked_entity = null
		if not shift_held:
			selection.clear_selection()
			selection.add_to_selection(clicked)
		return

	if not shift_held and clicked.is_unit() and clicked == world._last_clicked_entity and (now - world._last_click_time) < 380:
		selection.select_same_type([clicked], false)
		world._last_clicked_entity = null
		return

	world._last_clicked_entity = null if shift_held else clicked
	world._last_click_time = now

	if shift_held:
		if clicked.selected:
			clicked.set_selected(false)
			world.selected_entities.erase(clicked)
		else:
			selection.add_to_selection(clicked)
	else:
		selection.clear_selection()
		selection.add_to_selection(clicked)
	AudioSynth.play("select")

func cancel_action() -> void:
	world._last_clicked_entity = null
	if world.camera._right_down:
		world.camera._right_down = false
		world.camera._right_dragging = false
		front = Vector2.ZERO
		world.tactical_overlay.queue_redraw()
	elif world._box_selecting:
		world._box_selecting = false
		world.tactical_overlay.queue_redraw()
	elif world.cursor_mode != BattleWorld.CursorMode.NORMAL:
		set_cursor_mode(BattleWorld.CursorMode.NORMAL)
	else:
		selection.clear_selection()
	world.hud_dirty.emit()

func try_order(world_pos: Vector2, clicked: EntityBase, append: bool) -> bool:
	return orders.try_order(world_pos, clicked, append)

func formation_slots(squad: Array[Unit], center: Vector2, preview := false, direction := Vector2.ZERO) -> Dictionary:
	return FormationPlanner.formation_slots(world, squad, center, preview, direction)

func formation_order(squad: Array[Unit], center: Vector2, mode: int, append: bool, direction := Vector2.ZERO, reverse := false, area := Rect2()) -> void:
	orders.formation_order(squad, center, mode, append, direction, reverse, area)

func pick_entity_at(world_pos: Vector2) -> EntityBase:
	return selection.pick_entity_at(world_pos)

func get_selected_units() -> Array[Unit]:
	return selection.get_selected_units()

func get_placement_origin(world_pos: Vector2, b_id: String) -> Vector2i:
	var def: Dictionary = GameData.get_building_def(b_id)
	var sz: Vector2i = def.get("size", Vector2i(2, 2))
	var center_cell: Vector2i = world.battle_map.world_to_cell(world_pos)
	var origin := center_cell - Vector2i(sz.x / 2, sz.y / 2)
	if b_id != "dock" or world.can_place_building(0, b_id, origin): return origin

	# A 2×2 dock is centered on a grid corner. Search two cells past either edge.
	var best := origin
	var best_distance := INF
	var best_valid := false
	for y in range(-3, 3):
		for x in range(-3, 3):
			var candidate := center_cell + Vector2i(x, y)
			if not world.battle_map.is_dock_shore(candidate): continue
			var valid := world.can_place_building(0, b_id, candidate)
			var distance := (Vector2(candidate + Vector2i.ONE) * GameData.TILE_SIZE).distance_squared_to(world_pos)
			if (valid and not best_valid) or (valid == best_valid and distance < best_distance):
				best = candidate
				best_valid = valid
				best_distance = distance
	return best
