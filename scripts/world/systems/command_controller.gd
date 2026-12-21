extends RefCounted
## Handles player input, unit/building selection, control groups, cursor modes, wall dragging, and tactical orders.

var world: BattleWorld
var _pressed_enemy: EntityBase

func _init(w: BattleWorld) -> void:
	world = w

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
		if world.camera.handle_camera_input(event):
			if Profile.option("right_click_orders", false) and world.cursor_mode == BattleWorld.CursorMode.NORMAL and not world.selected_entities.is_empty() and event is InputEventMouseButton:
				var rb := event as InputEventMouseButton
				var rpos := world.get_canvas_transform().affine_inverse() * rb.position
				handle_click(rpos, rb.shift_pressed, true)
			else:
				cancel_action()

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
	if kc >= KEY_0 and kc <= KEY_9:
		var grp: int = kc - KEY_0
		if ev.ctrl_pressed:
			world._last_select_key = -1
			var members := world.selected_entities.filter(func(e): return e.team == GameData.Team.PLAYER)
			if members.is_empty(): return
			world.control_groups[grp] = members
			world.status_message.emit(world.tr("ORDER_GROUP") % [grp, members.size()], Color(0.55, 0.85, 1.0))
			AudioSynth.play("click")
		else:
			select_control_group(grp, ev.shift_pressed)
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
			select_same_type(get_selected_units(), world._last_select_key == KEY_T and now - world._last_select_time < 400)
			world._last_select_key = KEY_T
			world._last_select_time = now
			world.hud_dirty.emit()
		KEY_P, KEY_F:
			if get_selected_units().is_empty(): return
			set_cursor_mode(BattleWorld.CursorMode.PATROL if kc == KEY_P else BattleWorld.CursorMode.FOLLOW)
			AudioSynth.play("click", -2.0)
			world.status_message.emit(world.tr("ORDER_PATROL") if kc == KEY_P else world.tr("ORDER_FOLLOW"), Color.SKY_BLUE)
		KEY_V:
			world.formation = (world.formation + 1) % BattleWorld.FORMATIONS.size()
			AudioSynth.play("click", -3.0)
			world.status_message.emit(world.tr("ORDER_FORMATION") + world.tr(BattleWorld.FORMATIONS[world.formation]), Color.SKY_BLUE)
		KEY_A:
			if not get_selected_units().is_empty():
				set_cursor_mode(BattleWorld.CursorMode.ATTACK_MOVE)
				AudioSynth.play("click", -2.0)
				world.status_message.emit(world.tr("ORDER_ATTACK_MOVE"), Color(1.0, 0.45, 0.25))
		KEY_C:
			if not get_selected_units().is_empty():
				set_cursor_mode(BattleWorld.CursorMode.FORCE_FIRE)
				AudioSynth.play("click", -2.0)
				world.status_message.emit(world.tr("ORDER_FORCE_FIRE"), Color(1.0, 0.62, 0.18))
		KEY_X:
			scatter_selected_units()
		KEY_B:
			select_combat_army()
		KEY_I:
			cycle_idle()
		KEY_F1, KEY_F2, KEY_F3:
			production_template(kc, false)
		KEY_N:
			cycle_harvester()
		KEY_U:
			var units := get_selected_units()
			if units.is_empty(): units = world.get_team_units(GameData.Team.PLAYER)
			var injured := units.filter(func(u: Unit): return u.hp < u.max_hp and u.visible)
			if injured.is_empty(): return
			clear_selection()
			for u in injured: add_to_selection(u)
			world.hud_dirty.emit()
		KEY_S, KEY_G, KEY_Z, KEY_J:
			var squad := get_selected_units()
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
			var pre_units := get_selected_units()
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
			cycle_con_yard()
		KEY_SPACE:
			if world.last_alert_pos != Vector2.ZERO:
				_focus_camera(world.last_alert_pos)
		KEY_ESCAPE:
			if world.cursor_mode != BattleWorld.CursorMode.NORMAL:
				set_cursor_mode(BattleWorld.CursorMode.NORMAL)
			elif not world.selected_entities.is_empty():
				clear_selection()
				world.hud_dirty.emit()
			else:
				world.pause_requested.emit()

func _focus_camera(world_pos: Vector2) -> void:
	if Profile.option("smooth_camera", false):
		world.camera.glide_to(world_pos)
	else:
		world.camera.jump_to(world_pos)

func cycle_con_yard() -> Building:
	var hqs: Array[Building] = []
	for b in world.get_team_buildings(GameData.Team.PLAYER):
		if b.entity_id == "con_yard":
			hqs.append(b)
	if not hqs.is_empty():
		var target_hq: Building = hqs[world._hq_cycle_idx % hqs.size()]
		world._hq_cycle_idx += 1
		_focus_camera(target_hq.position)
		clear_selection()
		add_to_selection(target_hq)
		AudioSynth.play("select")
		world.hud_dirty.emit()
		return target_hq
	var troops := world.get_team_units(GameData.Team.PLAYER)
	for unit in troops:
		if unit.entity_id != "mcv": continue
		_focus_camera(unit.position)
		clear_selection()
		add_to_selection(unit)
		world.hud_dirty.emit()
		return null
	if not troops.is_empty(): _focus_camera(troops[0].position)
	return null

func select_combat_army() -> int:
	var combat: Array[Unit] = []
	var centroid := Vector2.ZERO
	for u in world.get_team_units(GameData.Team.PLAYER):
		if not u.can_harvest and u.entity_id != "mcv":
			combat.append(u)
			centroid += u.position
	if combat.is_empty():
		return 0
	centroid /= float(combat.size())
	var already_selected: bool = world.selected_entities.size() == combat.size() and combat.all(func(u): return u.selected)
	if already_selected:
		world.camera.jump_to(centroid)
		return combat.size()
	clear_selection()
	for u in combat:
		add_to_selection(u)
	AudioSynth.play("select")
	world.status_message.emit(world.tr("ORDER_ARMY") % combat.size(), Color(0.55, 0.88, 1.0))
	world.hud_dirty.emit()
	return combat.size()

func cycle_idle() -> void:
	var idle: Array[Unit] = []
	for u in world._team_units_ref(0):
		if not u.is_alive or u.order_mode != Unit.OrderMode.IDLE or not u.orders.is_empty() or is_instance_valid(u.target_entity): continue
		if u.can_harvest or u.deployed or u.chrono_lock > 0 or u.controller != null or u.controlled_unit != null: continue
		if u._is_wing:
			if u.ready_for_orders(): idle.append(u)
		elif not u.get_active_weapon().is_empty(): idle.append(u)
	if idle.is_empty():
		world.status_message.emit(world.tr("ORDER_NO_IDLE"), Color.SKY_BLUE)
		return
	var index := idle.find(world.selected_entities[0]) + 1 if world.selected_entities.size() == 1 and world.selected_entities[0] is Unit else 0
	var next := idle[index % idle.size()]
	clear_selection()
	add_to_selection(next)
	_focus_camera(next.position)
	world.hud_dirty.emit()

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

func cycle_harvester() -> Unit:
	var idle_h: Array[Unit] = []
	var waiting_h: Array[Unit] = []
	var busy_h: Array[Unit] = []
	for u in world.get_team_units(GameData.Team.PLAYER):
		if u.can_harvest:
			if u.order_mode == Unit.OrderMode.IDLE:
				idle_h.append(u)
			elif u.waiting_for_ore_route():
				waiting_h.append(u)
			else:
				busy_h.append(u)
	var harvs: Array[Unit] = idle_h + waiting_h + busy_h
	if harvs.is_empty():
		for u in world.get_team_units(GameData.Team.PLAYER):
			if u.entity_id == "mcv":
				clear_selection()
				add_to_selection(u)
				world.camera.jump_to(u.position)
				world.hud_dirty.emit()
				return u
		return null
	var target_h: Unit = harvs[world._harv_cycle_idx % harvs.size()]
	world._harv_cycle_idx += 1
	clear_selection()
	add_to_selection(target_h)
	world.camera.jump_to(target_h.position)
	AudioSynth.play("select")
	world.status_message.emit(world.tr("ORDER_HARVESTER") % [(world._harv_cycle_idx - 1) % harvs.size() + 1, harvs.size(), target_h.harvest_status(), target_h.cargo], Color(0.98, 0.82, 0.25))
	world.hud_dirty.emit()
	return target_h

func dispatch_unit_repair(world_pos: Vector2, append := false) -> bool:
	var unit := pick_entity_at(world_pos) as Unit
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

func select_control_group(grp: int, additive := false) -> void:
	if not world.control_groups.has(grp):
		return
	var arr: Array = world.control_groups[grp]
	var alive_list: Array[EntityBase] = []
	for e in arr:
		if is_instance_valid(e) and e.is_alive and e.team == GameData.Team.PLAYER:
			alive_list.append(e)
	world.control_groups[grp] = alive_list
	if alive_list.is_empty():
		return
	if not additive: clear_selection()
	for e in alive_list:
		add_to_selection(e)
	AudioSynth.play("select")
	var now: int = Time.get_ticks_msec()
	if not additive and world._last_select_key == grp and (now - world._last_select_time) < 400:
		var center := Vector2.ZERO
		for member in alive_list: center += member.position
		_focus_camera(center / alive_list.size())
	world._last_select_key = -1 if additive else grp
	world._last_select_time = now
	world.hud_dirty.emit()

func select_same_type(examples: Array, whole_map: bool) -> void:
	if examples.is_empty(): return
	var types := {}
	for unit in examples:
		types[[unit.entity_id, unit.faction]] = true
	var screen := world.get_viewport_rect()
	screen.size.x -= RTSCamera.SIDEBAR_WIDTH
	var transform_to_screen := world.get_canvas_transform()
	var matches: Array[Unit] = []
	for unit in world.get_team_units(GameData.Team.PLAYER):
		if not types.has([unit.entity_id, unit.faction]) or not unit.visible: continue
		if whole_map or screen.has_point(transform_to_screen * unit.selection_position()):
			matches.append(unit)
	if matches.is_empty(): return
	clear_selection()
	for unit in matches: add_to_selection(unit)
	AudioSynth.play("select")

func drag_selecting() -> bool:
	return world._box_selecting and world._box_start_screen.distance_squared_to(world._box_end_screen) >= 36.0

func battlefield_cursor(world_pos: Vector2) -> Control.CursorShape:
	world.tactical_overlay.hover_enemy = null
	var mode := world.cursor_mode
	if mode == BattleWorld.CursorMode.PLACE_BUILDING:
		var id := world.get_ready_building(GameData.Team.PLAYER, world.placement_track)
		return Control.CURSOR_CROSS if world.can_place_building(0, id, get_placement_origin(world_pos, id)) else Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.SELL:
		var site := pick_building_at(world_pos, 0)
		return Control.CURSOR_POINTING_HAND if site != null and site.def_data.tab != "neutral" else Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.REPAIR:
		var site := pick_building_at(world_pos, 0)
		if site != null: return Control.CURSOR_POINTING_HAND if site.hp < site.max_hp or site.is_repairing else Control.CURSOR_FORBIDDEN
		var patient := pick_entity_at(world_pos) as Unit
		return Control.CURSOR_POINTING_HAND if patient != null and patient.team == 0 and EntityBase.Logistics.needs_service(patient) else Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.AIRDROP and world.fog_of_war.is_world_visible(world_pos):
		var zone := EntityBase.Logistics.drop_zone(world, world.battle_map.world_to_cell(world_pos))
		return Control.CURSOR_CROSS if not zone.is_empty() else Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.FOLLOW:
		var leader := pick_entity_at(world_pos) as Unit
		if leader != null:
			for unit in get_selected_units():
				if unit.can_follow(leader): return Control.CURSOR_DRAG
		return Control.CURSOR_FORBIDDEN
	if mode == BattleWorld.CursorMode.PATROL:
		return movement_cursor(world_pos, get_selected_units(), Control.CURSOR_MOVE)
	if mode not in [BattleWorld.CursorMode.NORMAL, BattleWorld.CursorMode.ATTACK_MOVE] or drag_selecting():
		return Control.CURSOR_CROSS
	var target := pick_entity_at(world_pos)
	var squad := get_selected_units()
	if not squad.is_empty() and _enemy(target):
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

func _enemy(target: EntityBase) -> bool:
	return target != null and target.team != GameData.Team.NEUTRAL and not world.allied(0, target.team)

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
			var target := pick_entity_at(world_pos) if mode == Unit.OrderMode.ATTACK_MOVE else null
			if _enemy(target):
				try_order(world_pos, target, append)
			else:
				formation_order(get_selected_units(), world_pos, mode, append)
			set_cursor_mode(BattleWorld.CursorMode.NORMAL)
		BattleWorld.CursorMode.FORCE_FIRE:
			issue_force_fire_order(world_pos, append)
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
	for unit in get_selected_units():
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
	if issue_map_target(world_pos, mb.shift_pressed): return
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
			follow_order(pick_entity_at(world_pos) as Unit, mb.shift_pressed)
			set_cursor_mode(BattleWorld.CursorMode.NORMAL)
			return
		BattleWorld.CursorMode.REPAIR:
			var b := pick_building_at(world_pos, GameData.Team.PLAYER)
			if b != null:
				if b.hp < b.max_hp or b.is_repairing:
					b.is_repairing = not b.is_repairing
					AudioSynth.play("click")
			elif dispatch_unit_repair(world_pos, mb.shift_pressed):
				AudioSynth.play("click")
			return
		BattleWorld.CursorMode.SELL:
			var b := pick_building_at(world_pos, GameData.Team.PLAYER)
			if b != null:
				world.sell_building(b)
				set_cursor_mode(BattleWorld.CursorMode.NORMAL)
			return

	# Keep the moving target under the initial press until the gesture becomes a drag.
	var target := pick_entity_at(world_pos) if not mb.ctrl_pressed and not get_selected_units().is_empty() else null
	_pressed_enemy = target if _enemy(target) else null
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
	if not line.is_empty() and world.enqueue_item(t, "wall"):
		var entry := world.get_active_queue_entry(t, "defense")
		entry.faction = origin
		entry.wall_line = line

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

	if dragged:
		world._last_clicked_entity = null
		handle_box_select(mb.shift_pressed)
	elif world._box_end_screen == mb.position:
		var world_pos := world.get_canvas_transform().affine_inverse() * mb.position
		if mb.ctrl_pressed:
			world._last_clicked_entity = null
			issue_force_fire_order(world_pos, mb.shift_pressed)
		elif is_instance_valid(_pressed_enemy):
			world._last_clicked_entity = null
			if _pressed_enemy.is_alive and _enemy(_pressed_enemy) and world.spotted(_pressed_enemy, 0):
				try_order(world_pos, _pressed_enemy, mb.shift_pressed)
		else:
			handle_click(world_pos, mb.shift_pressed)
	_pressed_enemy = null
	world.tactical_overlay.queue_redraw()
	world.hud_dirty.emit()

func handle_click(world_pos: Vector2, shift_held := false, orders_only := false) -> void:
	var clicked: EntityBase = pick_entity_at(world_pos)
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
	if not world.selected_entities.is_empty() and try_order(world_pos, clicked, shift_held):
		world._last_clicked_entity = null
		return
	if orders_only: return
	if clicked == null:
		world._last_clicked_entity = null
		if not shift_held:
			clear_selection()
		return

	if clicked.team != GameData.Team.PLAYER:
		world._last_clicked_entity = null
		if not shift_held:
			clear_selection()
			add_to_selection(clicked)
		return

	if not shift_held and clicked.is_unit() and clicked == world._last_clicked_entity and (now - world._last_click_time) < 380:
		select_same_type([clicked], false)
		world._last_clicked_entity = null
		return

	world._last_clicked_entity = null if shift_held else clicked
	world._last_click_time = now

	if shift_held:
		if clicked.selected:
			clicked.set_selected(false)
			world.selected_entities.erase(clicked)
		else:
			add_to_selection(clicked)
	else:
		clear_selection()
		add_to_selection(clicked)
	AudioSynth.play("select")

func handle_box_select(shift_held: bool) -> void:
	var rect_screen := Rect2(world._box_start_screen, world._box_end_screen - world._box_start_screen).abs()
	var xform_inv: Transform2D = world.get_viewport().get_canvas_transform().affine_inverse()
	var tl: Vector2 = xform_inv * rect_screen.position
	var br: Vector2 = xform_inv * rect_screen.end
	var world_rect := Rect2(tl, br - tl).abs()

	var combat_units: Array[EntityBase] = []
	var support_units: Array[EntityBase] = []
	for u in world.get_team_units(GameData.Team.PLAYER):
		if u.visible and world_rect.has_point(u.selection_position()):
			if not u.can_harvest and u.entity_id != "mcv":
				combat_units.append(u)
			else:
				support_units.append(u)

	# Prefer combat units when box-selecting a mixed group so harvesters/MCVs aren't dragged into battle.
	var picked := combat_units if not combat_units.is_empty() else support_units
	if picked.is_empty():
		for b in world.get_team_buildings(GameData.Team.PLAYER):
			if b.visible and world_rect.intersects(b.get_selection_rect()):
				picked.append(b)
	# A slight drag over impassable terrain must not discard the current squad.
	if picked.is_empty(): return
	if not shift_held: clear_selection()
	for entity in picked: add_to_selection(entity)
	AudioSynth.play("select")

func cancel_action() -> void:
	world._last_clicked_entity = null
	if world._box_selecting:
		world._box_selecting = false
		world.tactical_overlay.queue_redraw()
	elif world.cursor_mode != BattleWorld.CursorMode.NORMAL:
		set_cursor_mode(BattleWorld.CursorMode.NORMAL)
	else:
		clear_selection()
	world.hud_dirty.emit()

func issue_force_fire_order(world_pos: Vector2, append := false) -> void:
	var sel_units := get_selected_units()
	if sel_units.is_empty():
		return
	var clicked_ent: EntityBase = pick_entity_at(world_pos)
	var fire_pos: Vector2 = clicked_ent.position if clicked_ent != null else world_pos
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
	var squad := get_selected_units()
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
	var sel_units := get_selected_units()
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
		var hostile := _enemy(clicked)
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

func _formation_space(cell: Vector2i, radius: float, reserved: Dictionary) -> bool:
	var reach := ceili((radius + world.spatial.max_unit_radius) * BattleMap.INV_TS) - 1
	for y in range(-reach, reach + 1):
		for x in range(-reach, reach + 1):
			var other := cell + Vector2i(x, y)
			if reserved.has(other) and Vector2(x, y).length() * GameData.TILE_SIZE < radius + reserved[other]:
				return false
	return true

func _ground_formation_slot(u: Unit, dest: Vector2, reserved: Dictionary) -> Vector2:
	var cell := world.battle_map.world_to_cell(dest)
	var start := world.battle_map.find_nearest_walkable(world.battle_map.world_to_cell(u.position), 4)
	if world.battle_map.is_walkable_tile(cell):
		if not world.battle_map.can_walk_between(start, cell): return Vector2.INF
		if _formation_space(cell, u.radius, reserved): return dest
	for r in range(1, 9):
		var best := Vector2.INF
		var distance := INF
		for y in range(-r, r + 1):
			for x in range(-r, r + 1):
				if maxi(absi(x), absi(y)) != r: continue
				var candidate := cell + Vector2i(x, y)
				if not _formation_space(candidate, u.radius, reserved) or not world.battle_map.can_walk_between(start, candidate): continue
				var point := world.battle_map.cell_to_world(candidate)
				var d := dest.distance_squared_to(point)
				if d < distance:
					best = point
					distance = d
		if best != Vector2.INF: return best
	return Vector2.INF

func formation_slots(squad: Array[Unit], center: Vector2, preview := false) -> Dictionary:
	var n := squad.size()
	if n == 0: return {}
	var map := world.battle_map
	var center_cell := map.world_to_cell(center)
	if not map.in_bounds(center_cell): return {}
	var known := not preview or world.fog_of_war.is_world_visible(center)
	var ground_allowed := BattleMap.SPEED[map.get_tile(center_cell)] > 0.0
	var cols := ceili(sqrt(n))
	if world.formation == 1: cols = n
	if world.formation == 2: cols = 1
	var origin := Vector2.ZERO
	for u in squad: origin += u.position / n
	var destinations := {}
	var reserved := {}
	for i in n:
		var u := squad[i]
		if known and not u._is_air_def:
			if u.uses_water_paths():
				if not map.water_passable(center_cell, u.amphibious()): continue
			elif not ground_allowed or (n > 1 and map.is_walkable_tile(center_cell) and not u.can_travel_to(center)):
				continue
		var off := Vector2(i % cols - (cols - 1) * 0.5, i / cols - ((n - 1) / cols) * 0.5) * 34.0
		if world.formation == 3: off = u.position - origin
		elif world.formation == 4:
			var row := (i + 1) / 2
			var wing := -1 if i % 2 else 1
			off = Vector2(n / 4.0 - row, wing * row).rotated((center - origin).angle()) * 30.0
		var dest := (center + off).clamp(Vector2.ONE * 16, world.battle_map.get_world_size() - Vector2.ONE * 16)
		if preview and not world.fog_of_war.is_world_visible(dest):
			destinations[u] = dest
			continue
		if not u.uses_water_paths() and not u._is_air_def:
			dest = _ground_formation_slot(u, dest, reserved)
			if dest == Vector2.INF: continue
			reserved[world.battle_map.world_to_cell(dest)] = u.radius
		elif preview and u.uses_water_paths():
			# Match the movement cursor. Resolve full ship routes only on command.
			if not world.battle_map.water_passable(world.battle_map.world_to_cell(dest), u.amphibious()): continue
		elif not u.can_travel_to(dest): continue
		destinations[u] = dest
	return destinations

func formation_order(squad: Array[Unit], center: Vector2, mode: int, append: bool) -> void:
	var n := squad.size()
	if n == 0: return
	var destinations := formation_slots(squad, center)
	var speed := INF
	for u: Unit in destinations:
		speed = minf(speed, u.move_speed * u.get_speed_mult())
	for u: Unit in destinations: u.issue(mode, destinations[u], append, speed)
	order_feedback(center, n, destinations.size(), n - destinations.size(), 0, mode == Unit.OrderMode.ATTACK_MOVE, mode == Unit.OrderMode.PATROL)

func pick_entity_at(world_pos: Vector2) -> EntityBase:
	var hit: Unit
	var best := INF
	var padding := 7.0 / world.camera.zoom.x
	for u in world.nearby_units(world_pos, world.spatial.max_unit_radius + padding + Unit.DROP_HEIGHT):
		if not u.is_alive or not u.visible or u.modulate.a == 0.0: continue
		var distance := u.selection_position().distance_squared_to(world_pos)
		if distance > best: continue
		if distance > (u.radius + padding) ** 2 and not u.hits_hull(world_pos): continue
		if not world.allied(0, u.team) and not world.spotted(u, 0): continue
		if distance == best and (u.z_index < hit.z_index or (u.z_index == hit.z_index and u.get_index() < hit.get_index())): continue
		best = distance
		hit = u
	if hit != null: return hit
	for b in world.buildings:
		if b.is_alive and b.visible and b.hit_test(world_pos):
			return b
	return null

func pick_building_at(world_pos: Vector2, filter_team: int) -> Building:
	for b in world._team_buildings_ref(filter_team):
		if b.is_alive and b.hit_test(world_pos):
			return b
	return null

func clear_selection() -> void:
	if world.cursor_mode == BattleWorld.CursorMode.AIRDROP: set_cursor_mode(BattleWorld.CursorMode.NORMAL)
	for e in world.selected_entities:
		if is_instance_valid(e):
			e.set_selected(false)
	world.selected_entities.clear()

func add_to_selection(e: EntityBase) -> void:
	if not e.selected:
		world.selected_entities.append(e)
		e.set_selected(true)

func get_selected_units() -> Array[Unit]:
	var res: Array[Unit] = []
	for e in world.selected_entities:
		if is_instance_valid(e) and e.is_alive and e.team == GameData.Team.PLAYER and e.is_unit():
			res.append(e as Unit)
	return res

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

func scatter_selected_units() -> int:
	var sel_units := get_selected_units()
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
