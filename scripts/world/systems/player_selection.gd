extends RefCounted
## Picking, control groups and camera focus for the local player.

var world: BattleWorld

func _init(w: BattleWorld) -> void:
	world = w

func focus_camera(world_pos: Vector2) -> void:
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
		focus_camera(target_hq.position)
		clear_selection()
		add_to_selection(target_hq)
		AudioSynth.play("select")
		world.hud_dirty.emit()
		return target_hq
	var troops := world.get_team_units(GameData.Team.PLAYER)
	for unit in troops:
		if unit.entity_id != "mcv": continue
		focus_camera(unit.position)
		clear_selection()
		add_to_selection(unit)
		world.hud_dirty.emit()
		return null
	if not troops.is_empty(): focus_camera(troops[0].position)
	return null

func select_combat_army() -> int:
	var combat: Array[Unit] = []
	var centroid := Vector2.ZERO
	for u in world.get_team_units(GameData.Team.PLAYER):
		if u._aw_valid and not u.can_harvest:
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

func cycle_attention(factory: bool) -> void:
	var choices: Array[EntityBase] = []
	if factory:
		var busy := {}
		for queue in world.team_state[0].queues.values():
			for entry in queue:
				if entry.has("factory"): busy[entry.factory] = true
		for site in world._team_buildings_ref(0):
			if site.is_alive and site.entity_id == "war_factory" and not busy.has(site.production_line()): choices.append(site)
	else:
		for unit in world._team_units_ref(0):
			if unit.is_alive and unit.visible and unit.hp < unit.max_hp: choices.append(unit)
	if choices.is_empty():
		world.status_message.emit(world.tr("NO_ATTENTION"), Color.SKY_BLUE)
		return
	var index := choices.find(world.selected_entities[0]) + 1 if world.selected_entities.size() == 1 else 0
	var next := choices[index % choices.size()]
	clear_selection()
	add_to_selection(next)
	focus_camera(next.position)
	world.hud_dirty.emit()

func cycle_idle() -> void:
	var idle: Array[Unit] = []
	for u in world._team_units_ref(0):
		if not u.is_alive or not u.idle_at_post() or not u.orders.is_empty() or is_instance_valid(u.target_entity): continue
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
	focus_camera(next.position)
	world.hud_dirty.emit()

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

func select_control_group(grp: int, additive := false) -> void:
	if not world.control_groups.has(grp):
		return
	var arr: Array = world.control_groups[grp]
	var alive_list: Array[EntityBase] = []
	for e in arr:
		if is_instance_valid(e) and e.is_alive and e.team == GameData.Team.PLAYER:
			alive_list.append(e)
	if alive_list.size() != arr.size():
		world.unit_layer.mark_groups_dirty()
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
		focus_camera(center / alive_list.size())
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

func handle_box_select(shift_held: bool) -> void:
	var rect_screen := Rect2(world._box_start_screen, world._box_end_screen - world._box_start_screen).abs()
	var xform_inv: Transform2D = world.get_viewport().get_canvas_transform().affine_inverse()
	var tl: Vector2 = xform_inv * rect_screen.position
	var br: Vector2 = xform_inv * rect_screen.end
	var world_rect := Rect2(tl, br - tl).abs()

	var combat_units: Array[EntityBase] = []
	var support_units: Array[EntityBase] = []
	for u in world.get_team_units(GameData.Team.PLAYER):
		if u.visible and world_rect.intersects(u.get_selection_rect()):
			if u._aw_valid and not u.can_harvest:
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
	if world.cursor_mode == BattleWorld.CursorMode.AIRDROP: world.set_cursor_mode(BattleWorld.CursorMode.NORMAL)
	for e in world.selected_entities:
		if is_instance_valid(e):
			e.set_selected(false)
	world.selected_entities.clear()

func add_to_selection(e: EntityBase) -> void:
	if not e.selected:
		world.selected_entities.append(e)
		e.set_selected(true)

func can_form_line() -> bool:
	var count := 0
	for entity in world.selected_entities:
		if entity is Unit and entity.team == GameData.Team.PLAYER and entity.is_alive:
			count += 1
			if count == 2: return true
	return false

func get_selected_units() -> Array[Unit]:
	var res: Array[Unit] = []
	for e in world.selected_entities:
		if is_instance_valid(e) and e.is_alive and e.team == GameData.Team.PLAYER and e.is_unit():
			res.append(e as Unit)
	return res

func is_enemy(target: EntityBase) -> bool:
	return target != null and target.team != GameData.Team.NEUTRAL and not world.allied(0, target.team)
