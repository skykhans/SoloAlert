extends RefCounted
## Manages tech trees, production rosters, build queues, infiltration, placement, MCV deployment, and power grids.

var world: BattleWorld

func _init(w: BattleWorld) -> void:
	world = w

func has_tech_requirements(t: int, reqs: Array) -> bool:
	var team_b := world._team_buildings_ref(t)
	for req_tag in reqs:
		var tag := str(req_tag)
		var found: bool = false
		for b in team_b:
			if b.is_alive and (b.entity_id == tag or b._provides == tag):
				found = true
				break
		if not found:
			return false
	return true

func roster_allows(t: int, item: Dictionary) -> bool:
	if item.id in GameData.POWER_COOLDOWNS and not world.rule_enabled("superweapons"): return false
	var tab: String = item.tab
	if tab == "neutral" or tab == "none": return false
	if not GameData.country_allows(item, world.team_state[t].country): return false
	if item.get("requires_plan", false): return item.id in world.team_state[t].stolen_plans
	var item_fac := GameData.producer_faction(item, world.team_state[t].country)
	return item_fac == "both" or item_fac == world.get_team_faction(t) or world.find_primary_building(t, GameData.producer_for(item), item_fac) != null

func production_faction(t: int, item: Dictionary) -> String:
	var faction := GameData.producer_faction(item, world.team_state[t].country)
	if faction != "both": return faction
	var track := GameData.production_track(item.id)
	if track in GameData.STRUCTURE_TRACKS and get_ready_building(t, track) == item.id and world.team_state[t].has(GameData.READY_ORIGIN[track]):
		return world.team_state[t][GameData.READY_ORIGIN[track]]
	var queue := get_queue(t, track)
	for entry in queue:
		if entry.id == item.id and entry.has("faction"): return entry.faction
	if track == "vehicle":
		# Keep the queued variant visible when changing the primary producer.
		if queue.is_empty():
			for entry in world.team_state[t].queues.vehicle:
				if entry.id == item.id and entry.has("faction"): return entry.faction
		var factory := selected_factory(t)
		if factory != null: return factory.faction
	var source := world.find_primary_building(t, GameData.producer_for(item))
	return source.faction if source != null else world.get_team_faction(t)

func production_roster(t: int, tab: String) -> Dictionary:
	var catalog: Dictionary = GameData.BUILDINGS if (tab == "main" or tab == "defense") else GameData.UNITS
	var roster := {}
	for item in catalog.values():
		if item.tab == tab and roster_allows(t, item):
			roster[item.id] = production_faction(t, item)
	return roster

func has_production_access(t: int, item: Dictionary, origin: String) -> bool:
	if GameData.producer_faction(item, world.team_state[t].country, origin) not in ["both", origin] or not roster_allows(t, item): return false
	if item.id in world.team_state[t].stolen_plans: return world.has_building_type(t, "barracks")
	if world.find_primary_building(t, GameData.producer_for(item), origin) == null: return false
	return has_tech_requirements(t, item.requires)

func can_infiltrate(t: int, site: Building) -> bool:
	if not site.is_alive or site.is_queued_for_deletion() or site.team == GameData.Team.NEUTRAL or world.allied(t, site.team): return false
	var bid := site.entity_id
	if bid == "tech_center": return GameData.LAB_BLUEPRINTS[world.get_team_faction(t)][site.faction] not in world.team_state[t].stolen_plans
	if GameData.TRAINING_SITES.has(bid): return bid not in world.team_state[t].training_sites
	if bid == "power_plant" or bid == "nuclear_reactor": return world.team_state[site.team].blackout <= 0.0
	if site._provides == "radar": return world.is_radar_online(site.team)
	if GameData.POWER_COOLDOWNS.has(bid):
		return world.team_state[site.team].power_timers[bid] < GameData.POWER_COOLDOWNS[bid]
	return bid == "refinery" and world.get_credits(site.team) > 0

func infiltrate(spy: Unit, site: Building) -> void:
	var t := spy.team
	if not spy.is_alive or spy.entity_id != "spy" or not can_infiltrate(t, site): return
	var report: String
	var bid := site.entity_id
	if bid == "tech_center":
		var specialist: String = GameData.LAB_BLUEPRINTS[world.get_team_faction(t)][site.faction]
		world.team_state[t].stolen_plans.append(specialist)
		report = world.tr("PRODUCTION_BLUEPRINT") % GameData.UNITS[specialist].name
	elif GameData.TRAINING_SITES.has(bid):
		world.team_state[t].training_sites.append(bid)
		report = world.tr("PRODUCTION_TRAINING") % GameData.TRAINING_SITES[bid]
	elif bid == "power_plant" or bid == "nuclear_reactor":
		world.team_state[site.team].blackout = GameData.SABOTAGE_DURATION
		recompute_power(site.team)
		world._update_fog()
		report = world.tr("PRODUCTION_BLACKOUT") % GameData.SABOTAGE_DURATION
	elif site._provides == "radar":
		world.team_state[site.team].radar_jam = GameData.SABOTAGE_DURATION
		if site.team == GameData.Team.PLAYER:
			world.team_state[site.team].radar_was_online = false
			world.fog_of_war.reset_fog()
			world._update_fog()
		else:
			world.commanders[site.team].forget_intel()
		report = world.tr("PRODUCTION_JAM") % GameData.SABOTAGE_DURATION
	elif GameData.POWER_COOLDOWNS.has(bid):
		world.team_state[site.team].power_timers[bid] = GameData.POWER_COOLDOWNS[bid]
		if site.team == GameData.Team.PLAYER and world.selected_power == bid:
			world.set_cursor_mode(BattleWorld.CursorMode.NORMAL)
		report = world.tr("PRODUCTION_RESET") % site.display_name
	else:
		var amount := mini(world.get_credits(site.team), GameData.UNITS.harvester.harvest_capacity)
		world.spend_credits(site.team, amount)
		# This transfers existing cash. Do not apply the AI income multiplier.
		world.team_state[t].credits += amount
		world.team_state[t].stats.credits_earned += amount
		report = world.tr("PRODUCTION_FUNDS") % amount
	if t == GameData.Team.PLAYER: world.status_message.emit(report, Color.LIGHT_GREEN)
	if site.team == GameData.Team.PLAYER:
		world.status_message.emit(world.tr("PRODUCTION_INFILTRATED") % site.display_name, Color.ORANGE)
		world.notify_under_attack(site)
	spy.is_alive = false
	world._remove_entity(spy)
	for agent in world.units:
		if agent.entity_id != "spy": continue
		if agent.order_mode == Unit.OrderMode.CAPTURE_OR_REPAIR and not agent.can_target(agent.target_entity):
			agent._clear_current_order()
		for i in range(agent.orders.size() - 1, -1, -1):
			var cmd: Dictionary = agent.orders[i]
			if cmd.mode == Unit.OrderMode.ATTACK_TARGET and cmd.value is Building and not agent.can_target(cmd.value):
				agent.orders.remove_at(i)
	world.hud_dirty.emit()

func can_queue_item(t: int, item_id: String) -> bool:
	var d: Dictionary = GameData.BUILDINGS.get(item_id, GameData.UNITS.get(item_id, {}))
	if d.is_empty() or not has_production_access(t, d, production_faction(t, d)): return false
	if item_id == "dock": return world.battle_map.has_water()
	return item_id not in GameData.FIGHTERS or free_air_slots(t, item_id) > 0

func air_capacity(t: int, id: String) -> int:
	return GameData.AIR_SLOTS * world.count_building_type(t, GameData.UNITS[id].producer) - world.count_unit_type(t, id)

func free_air_slots(t: int, id: String) -> int:
	return air_capacity(t, id) - get_item_queue_count(t, id)

func occupied_air_slots(base: Building) -> Array[int]:
	var slots: Array[int] = []
	for u in world._team_units_ref(base.team):
		if u._is_wing and u.airfield == base:
			slots.append(u.air_slot)
	return slots

func reserve_air_slot(plane: Unit) -> void:
	plane.airfield = null
	plane.air_slot = -1
	var nearest := INF
	for b in world._team_buildings_ref(plane.team):
		if b.entity_id != plane.def_data.producer: continue
		var distance := b.position.distance_squared_to(plane.position)
		if distance >= nearest: continue
		var occupied := occupied_air_slots(b)
		for slot in GameData.AIR_SLOTS:
			if slot in occupied: continue
			plane.airfield = b
			plane.air_slot = slot
			nearest = distance
			break

func clear_ready_building(t: int, track: String) -> void:
	world.team_state[t]["ready_" + track] = ""
	world.team_state[t].erase(GameData.READY_ORIGIN[track])
	if t == GameData.Team.PLAYER and world.placement_track == track and world.cursor_mode == BattleWorld.CursorMode.PLACE_BUILDING:
		world.set_cursor_mode(BattleWorld.CursorMode.NORMAL)

func manual_factory_control(t: int) -> bool:
	return t == GameData.Team.PLAYER

# The standard line accepts mixed orders from the sidebar. Selecting a factory
# assigns its own line, identified by the building's stable map coordinates.
func selected_factory(t: int) -> Building:
	if not manual_factory_control(t) or world.selected_entities.size() != 1: return null
	var site := world.selected_entities[0]
	if site is Building and site.entity_id == "war_factory" and site.team == t and site.is_alive: return site
	return null

func _factories(t: int) -> Dictionary:
	var factories := {}
	for b in world._team_buildings_ref(t):
		if b.entity_id == "war_factory" and b.is_alive: factories[b.production_line()] = b
	return factories

func _vehicle_line(t: int, factory: Building) -> String:
	var queues: Dictionary = world.team_state[t].queues
	if factory == null:
		if queues.vehicle.is_empty():
			for line in queues:
				if line not in GameData.TRACKS and not queues[line].is_empty(): return line
		return "vehicle"
	var key := factory.production_line()
	if not queues.get(key, []).is_empty(): return key
	if queues.vehicle.is_empty() or queues.vehicle.any(func(entry): return entry.get("factory") == key): return "vehicle"
	return key

func _order_factory(t: int, origin: String) -> Building:
	var selected := selected_factory(t)
	if selected != null and origin in ["both", selected.faction]: return selected
	if not manual_factory_control(t):
		for site in _factories(t).values():
			if origin not in ["both", site.faction]: continue
			if world.team_state[t].queues.get(_vehicle_line(t, site), []).is_empty(): return site
	elif selected == null:
		for entry in get_queue(t, "vehicle"):
			if origin in ["both", entry.faction]: return _factories(t)[entry.factory]
	return world.find_primary_building(t, "war_factory", origin)

func recheck_production(t: int) -> void:
	if t == GameData.Team.NEUTRAL: return
	var slots := {}
	var refund := 0
	var state: Dictionary = world.team_state[t]
	var factories := _factories(t)
	for track in state.queues.keys():
		var q: Array = state.queues[track]
		if track not in GameData.TRACKS and not factories.has(track):
			for entry in q: refund += int(entry.paid)
			state.queues.erase(track)
			continue
		var catalog: Dictionary = GameData.BUILDINGS if track in GameData.STRUCTURE_TRACKS else GameData.UNITS
		var i := 0
		while i < q.size():
			var entry: Dictionary = q[i]
			var item: Dictionary = catalog[entry.id]
			if not entry.has("faction"): entry.faction = production_faction(t, item)
			if track == "vehicle" and not entry.has("factory"):
				var source := world.find_primary_building(t, "war_factory", entry.faction)
				if source != null: entry.factory = source.production_line()
			if entry.id in GameData.FIGHTERS and not slots.has(entry.id):
				slots[entry.id] = air_capacity(t, entry.id)
			if (entry.has("factory") and not factories.has(entry.factory)) or not has_production_access(t, item, entry.faction) or (slots.has(entry.id) and slots[entry.id] <= 0):
				refund += int(entry.paid)
				q.remove_at(i)
				continue
			if slots.has(entry.id): slots[entry.id] -= 1
			i += 1
	state.funding_cursor %= state.queues.size()
	for track in GameData.STRUCTURE_TRACKS:
		var ready := get_ready_building(t, track)
		if ready != "" and world.find_primary_building(t, "con_yard", world.team_state[t][GameData.READY_ORIGIN[track]]) == null:
			refund += int(GameData.BUILDINGS[ready].cost)
			clear_ready_building(t, track)
	if refund > 0: world.refund_credits(t, refund)

func get_queue(t: int, track: String) -> Array:
	if track == "vehicle" and manual_factory_control(t): track = _vehicle_line(t, selected_factory(t))
	return world.team_state[t].queues.get(track, [])

func get_queue_size(t: int, track: String) -> int:
	if track == "vehicle" and not manual_factory_control(t):
		var size := 0
		for line in world.team_state[t].queues:
			if line == track or line not in GameData.TRACKS: size += world.team_state[t].queues[line].size()
		return size
	return get_queue(t, track).size()

func get_ready_building(t: int, track: String) -> String:
	if track not in GameData.STRUCTURE_TRACKS: return ""
	return world.team_state[t]["ready_" + track]

func get_item_queue_count(t: int, item_id: String) -> int:
	var track: String = GameData.production_track(item_id)
	if track == "":
		return 0
	var cnt: int = 0
	var lines := [get_queue(t, track)]
	if track == "vehicle" and not manual_factory_control(t):
		for key in world.team_state[t].queues:
			if key not in GameData.TRACKS: lines.append(world.team_state[t].queues[key])
	for q in lines:
		for entry in q:
			if entry.id == item_id: cnt += 1
	if get_ready_building(t, track) == item_id:
		cnt += 1
	return cnt

func get_active_queue_entry(t: int, track: String) -> Dictionary:
	var q := get_queue(t, track)
	if q.is_empty() or get_ready_building(t, track) != "":
		return {}
	return q[0]

static func _new_order(item: Dictionary, source: String) -> Dictionary:
	return {
		"id": item.id, "faction": source, "cost": int(item.cost),
		"paid": 0, "progress": 0.0, "duration": float(item.build_time), "paused": false,
	}

func continue_wall_line(t: int, origin: String, line: Array) -> void:
	var q := get_queue(t, "defense")
	# The placed segment freed one slot. Keep the rest of the drag ahead of other defenses.
	if q.is_empty() or q[0].id != "wall" or q[0].faction != origin:
		q.push_front(_new_order(GameData.BUILDINGS.wall, origin))
	q[0].wall_line = line
	world.hud_dirty.emit()

func enqueue_item(t: int, item_id: String, batch := false) -> bool:
	var track := GameData.production_track(item_id)
	if track == "": return false
	var line := track
	var factory: Building
	if track == "vehicle":
		factory = _order_factory(t, GameData.producer_faction(GameData.UNITS[item_id], world.team_state[t].country))
		if factory == null: return false
		line = _vehicle_line(t, factory)
		if manual_factory_control(t) and selected_factory(t) == null and world.team_state[t].queues.get(line, []).is_empty():
			line = track
	var q: Array = world.team_state[t].queues.get(line, [])
	if not q.is_empty() and q[0].id == item_id and q[0].paused:
		q[0].paused = false
	else:
		if not can_queue_item(t, item_id): return false
		var capacity := GameData.QUEUE_CAPACITY
		if track in GameData.STRUCTURE_TRACKS:
			if t != GameData.Team.PLAYER: capacity = 1
			if get_ready_building(t, track) != "": capacity -= 1
		var count := mini(5 if batch else 1, capacity - q.size())
		if item_id in GameData.FIGHTERS: count = mini(count, free_air_slots(t, item_id))
		if count <= 0: return false
		var item: Dictionary = GameData.BUILDINGS[item_id] if track in GameData.STRUCTURE_TRACKS else GameData.UNITS[item_id]
		var source := factory.faction if factory != null else production_faction(t, item)
		if line != track: world.team_state[t].queues[line] = q
		for i in count:
			q.append(_new_order(item, source))
			if factory != null: q.back().factory = factory.production_line()
	if t == GameData.Team.PLAYER:
		AudioSynth.play("click")
		world.hud_dirty.emit()
	return true

func toggle_pause_or_cancel(t: int, item_id: String, batch := false) -> void:
	var track := GameData.production_track(item_id)
	if track == "": return
	var ready := get_ready_building(t, track)
	var q := get_queue(t, track)
	var limit := 5 if batch else 1
	var changed := 0
	var refund := 0
	for i in range(q.size() - 1, -1, -1):
		var entry: Dictionary = q[i]
		if entry.id != item_id: continue
		changed += 1
		if i == 0 and ready.is_empty() and not entry.paused:
			entry.paused = true
		else:
			refund += int(entry.paid)
			q.remove_at(i)
		if changed == limit: break
	if changed < limit and ready == item_id:
		clear_ready_building(t, track)
		world.refund_credits(t, refund + int(GameData.BUILDINGS[item_id].cost))
		if t == GameData.Team.PLAYER: AudioSynth.play("sell")
		return
	if changed == 0: return
	if refund > 0: world.refund_credits(t, refund)
	elif t == GameData.Team.PLAYER: world.hud_dirty.emit()
	if t == GameData.Team.PLAYER: AudioSynth.play("click")

func cancel_queue(t: int, track: String) -> void:
	var q := get_queue(t, track)
	var refund := 0
	for entry in q:
		refund += int(entry.paid)
	q.clear()
	if track in GameData.STRUCTURE_TRACKS and get_ready_building(t, track) != "":
		refund += int(GameData.BUILDINGS[get_ready_building(t, track)].cost)
		clear_ready_building(t, track)
	if refund > 0: world.refund_credits(t, refund)
	elif t == GameData.Team.PLAYER: world.hud_dirty.emit()

func production_speed(t: int, count: int) -> float:
	var power_mult := 1.0 if world.has_sufficient_power(t) else 0.45
	return (1.0 + (count - 1) * 0.25) * power_mult

func order_speed(t: int, track: String, entry: Dictionary) -> float:
	var producer := "con_yard" if track in GameData.STRUCTURE_TRACKS else GameData.producer_for(GameData.UNITS[entry.id])
	var origin: String = "both" if entry.id in world.team_state[t].stolen_plans else entry.faction
	return production_speed(t, world.count_building_type(t, producer, origin))

func process_queues(delta: float) -> void:
	for t in world.team_state:
		var state: Dictionary = world.team_state[t]
		var lines := GameData.TRACKS.duplicate()
		var factories := _factories(t)
		for key in factories:
			factories[key].producing = false
			if state.queues.has(key): lines.append(key)
		var progress := {}
		var due := {}
		var total := 0
		# Quote all active heads against the same balance before charging any line.
		for track in lines:
			var q: Array = state.queues[track]
			if q.is_empty() or q[0].paused or get_ready_building(t, track) != "": continue
			var entry: Dictionary = q[0]
			if entry.has("factory"): factories[entry.factory].producing = true
			var speed := order_speed(t, track, entry)
			var next := minf(1.0, entry.progress + delta * speed / maxf(0.5, entry.duration))
			progress[track] = next
			due[track] = maxi(0, floori(next * entry.cost) - int(entry.paid))
			total += due[track]

		var balance := world.get_credits(t)
		var funded := due if total <= balance else _share_funds(state, due, balance, lines)
		if total > balance and t == GameData.Team.PLAYER:
			AudioSynth.play_eva("insufficient_funds")
		for track in progress:
			var entry: Dictionary = state.queues[track][0]
			var amount: int = funded.get(track, 0)
			entry.paid = int(entry.paid) + amount
			if amount == due[track]:
				entry.progress = progress[track]
			elif amount > 0:
				entry.progress = float(entry.paid) / entry.cost
		world.spend_credits(t, mini(total, balance))
		for track in progress:
			var q: Array = state.queues[track]
			if q[0].progress >= 1.0: _finish_order(t, track, q, factories.get(q[0].get("factory")))

static func _share_funds(state: Dictionary, due: Dictionary, budget: int, lines: Array) -> Dictionary:
	var funded := {}
	if budget == 0: return funded

	# Cap each share at the current bill. Rotate indivisible credits across ticks.
	var pending: Array[String] = []
	for i in lines.size():
		var track: String = lines[(state.funding_cursor + i) % lines.size()]
		if due.get(track, 0) > 0:
			pending.append(track)
			funded[track] = 0
	while budget > 0:
		var share := maxi(1, budget / pending.size())
		for track in pending:
			var amount := mini(share, due[track] - funded[track])
			funded[track] += amount
			budget -= amount
			if budget == 0:
				state.funding_cursor = (lines.find(track) + 1) % lines.size()
				return funded
		pending = pending.filter(func(track): return funded[track] < due[track])
	return funded

func _finish_order(t: int, track: String, q: Array, factory: Building) -> void:
	var state: Dictionary = world.team_state[t]
	var entry: Dictionary = q[0]
	var structure := track in GameData.STRUCTURE_TRACKS
	if structure:
		state["ready_" + track] = entry.id
		state[GameData.READY_ORIGIN[track]] = entry.faction
	else:
		var origin: String = "both" if entry.id in state.stolen_plans else entry.faction
		if factory == null: factory = world.find_primary_building(t, GameData.producer_for(GameData.UNITS[entry.id]), origin)
		if not spawn_produced_unit(t, entry.id, factory): return
	q.pop_front()
	if entry.has("wall_line"):
		world.commands.place_wall_segment(t, entry.wall_line)
	elif t == GameData.Team.PLAYER:
		world.production_finished.emit(entry.id)
		AudioSynth.play("ready")
		AudioSynth.play_eva("construction_complete" if structure else "unit_ready")
		if structure:
			world.status_message.emit(world.tr("PRODUCTION_READY") % GameData.faction_item(GameData.BUILDINGS[entry.id], entry.faction, state.country).name, Color(0.35, 0.95, 0.45))
		world.hud_dirty.emit()

func ground_exit(factory: Building, radius: float) -> Vector2:
	return footprint_exit(factory.grid_origin, factory.grid_size, radius)

func footprint_exit(origin: Vector2i, size: Vector2i, radius: float, preview := false) -> Vector2:
	var front := (Vector2(origin) + Vector2(size.x * 0.5, size.y)) * BattleMap.TS + Vector2(0, 20)
	var best := Vector2.INF
	var distance := INF
	for cell in EntityBase.Logistics.footprint_exits(origin, size):
		var point := world.battle_map.cell_to_world(cell)
		var d := point.distance_squared_to(front)
		if d >= distance or (preview and not world.fog_of_war.is_world_visible(point)): continue
		if not EntityBase.Logistics.has_space(world, cell, radius, preview): continue
		distance = d
		best = point
	return best

func exit_lane(center: Vector2, start: Vector2, radius: float, preview := false) -> Vector2:
	var forward := center.direction_to(start)
	var map := world.battle_map
	for angle in [0.0, 0.56, -0.56, 1.12, -1.12]:
		var cell := map.world_to_cell(start + forward.rotated(angle) * 64.0)
		var point := map.cell_to_world(cell)
		if preview and not world.fog_of_war.is_world_visible(point): continue
		if not EntityBase.Logistics.has_space(world, cell, radius, preview): continue
		if map.can_walk_between(map.world_to_cell(start), cell): return point
	return Vector2.INF

func spawn_produced_unit(t: int, u_id: String, fac_b: Building) -> bool:
	var prod_b_id := fac_b.entity_id
	var spawn_world := fac_b.position
	if prod_b_id == "dock":
		spawn_world = EntityBase.Logistics.launch_position(world, fac_b.grid_origin, fac_b.grid_size, u_id)
		if spawn_world == Vector2.INF: return false
	elif not GameData.UNITS[u_id].get("is_air", false):
		spawn_world = ground_exit(fac_b, GameData.UNITS[u_id].radius)
		if spawn_world == Vector2.INF: return false
	var u: Unit = world.spawn_unit(t, u_id, spawn_world, fac_b.faction)
	if prod_b_id in ["war_factory", "barracks"] and not u.is_air:
		u.leave_factory(fac_b)
	if u_id in world.team_state[t].stolen_plans or prod_b_id in world.team_state[t].training_sites:
		u.gain_xp(GameData.VETERAN_XP)
	world.team_state[t].stats.units_built += 1
	if t == 0: world.report.investment += int(GameData.UNITS[u_id].cost)
	if prod_b_id == "barracks": clone_infantry(u)
	if u._is_wing:
		fac_b = u.airfield
		u.position = u.parking_position()
	_reinforce(fac_b, u)
	if u.can_harvest: return true
	if prod_b_id in ["war_factory", "barracks"] and not u.is_air and fac_b.rally_point == fac_b.default_rally_point():
		var point := exit_lane(fac_b.position, spawn_world, u.radius)
		if point != Vector2.INF:
			u.order_move(point)
			return true
	if fac_b.rally_point == fac_b.position: return true
	var rally := fac_b.rally_point
	if prod_b_id == "dock" and not u.can_travel_to(rally): return true
	if prod_b_id == "barracks" or prod_b_id == "war_factory":
		rally += Vector2(world.combat_rng.randf_range(-24.0, 24.0), world.combat_rng.randf_range(-24.0, 24.0))
	u.order_move(rally)
	return true

func _reinforce(site: Building, u: Unit) -> void:
	if u.team == 0 and site.reinforce_group >= 0:
		world.control_groups.get_or_add(site.reinforce_group, []).append(u)

func clone_infantry(original: Unit) -> void:
	if not world.has_building_type(original.team, "cloning_center"):
		return
	var centers: Array[Building] = []
	for center in world._team_buildings_ref(original.team):
		if center.entity_id != "cloning_center" or not center.is_alive or not center.is_powered(): continue
		if center.is_primary: centers.push_front(center)
		else: centers.append(center)
	for center in centers:
		for cell in EntityBase.Logistics.exit_cells(center):
			if not EntityBase.Logistics.has_space(world, cell): continue
			var copy := world.spawn_unit(original.team, original.entity_id, world.battle_map.cell_to_world(cell), original.faction)
			_reinforce(center, copy)
			if original.xp > 0: copy.gain_xp(original.xp)
			world.team_state[original.team].stats.units_built += 1
			if copy.can_travel_to(center.rally_point): copy.order_move(center.rally_point)
			return
	if original.team == GameData.Team.PLAYER and not centers.is_empty():
		world.status_message.emit(world.tr("PRODUCTION_CLONE_BLOCKED"), Color.ORANGE)

func can_place_building(t: int, b_id: String, origin: Vector2i) -> bool:
	return placement_error(t, b_id, origin).is_empty()

func placement_error(t: int, b_id: String, origin: Vector2i) -> String:
	if b_id == "dock" and not world.battle_map.is_dock_shore(origin): return world.tr("ORDER_DOCK_HINT")
	var def: Dictionary = GameData.get_building_def(b_id)
	if def.is_empty():
		return world.tr("ORDER_NO_BUILDING")
	var sz: Vector2i = def["size"]
	for dy in range(sz.y):
		for dx in range(sz.x):
			var c := origin + Vector2i(dx, dy)
			if not world.battle_map.is_buildable_tile(c):
				var tile := world.battle_map.get_tile(c)
				if tile in BattleMap.TERRAIN_HINTS and tile != GameData.TileType.HIGHLAND:
					return BattleMap.TERRAIN_HINTS[tile]
				return world.tr("ORDER_TERRAIN")
			var cell_center: Vector2 = world.battle_map.cell_to_world(c)
			for u in world.nearby_units(cell_center, world.spatial.max_unit_radius + 14.0):
				if u.is_alive and (not u.is_air or u.is_parachuting()) and u.position.distance_squared_to(cell_center) < (u.radius + 14.0) * (u.radius + 14.0):
					return world.tr("ORDER_OCCUPIED")

	var center_world := Vector2(origin.x * GameData.TILE_SIZE + sz.x * 16.0, origin.y * GameData.TILE_SIZE + sz.y * 16.0)
	var max_dist2: float = float(GameData.BUILD_RADIUS_TILES * GameData.TILE_SIZE) ** 2
	var team_b := world._team_buildings_ref(t)
	if team_b.is_empty():
		return ""
	for b in team_b:
		if b.is_alive and b.entity_id != "outpost" and b.position.distance_squared_to(center_world) <= max_dist2:
			return ""
	return world.tr("ORDER_TOO_FAR")

func place_building(t: int, b_id: String, origin: Vector2i, is_free_spawn: bool = false, origin_faction := "") -> Building:
	var track := GameData.production_track(b_id)
	if not is_free_spawn:
		if get_ready_building(t, track) != b_id or not can_place_building(t, b_id, origin): return null
		origin_faction = world.team_state[t][GameData.READY_ORIGIN[track]]
	elif origin_faction.is_empty():
		origin_faction = world.get_team_faction(t)
	var b := Building.new()
	b.setup(b_id, t, origin_faction, origin, world)
	b.died.connect(world._on_entity_died)
	world.ground_entities.add_child(b)
	world.buildings.append(b)
	world._register_building(b)
	world.battle_map.set_building_footprint(origin, b.grid_size, true)

	if not is_free_spawn:
		b.reveal_construction()
		world.team_state[t]["stats"]["buildings_built"] = int(world.team_state[t]["stats"]["buildings_built"]) + 1
		clear_ready_building(t, track)
		if t == GameData.Team.PLAYER:
			world.report.investment += b.cost
			AudioSynth.play("place")

	if BattleWorld.PRIMARY_BUILDINGS.has(b_id) and world.count_building_type(t, b_id) == 1:
		b.is_primary = true

	if bool(b.def_data.get("spawns_harvester", false)):
		var h_cell: Vector2i = world.battle_map.find_nearest_walkable(origin + Vector2i(1, b.grid_size.y), 5)
		world.spawn_unit(t, "harvester", world.battle_map.cell_to_world(h_cell), b.faction)

	recompute_power(t)
	world._update_fog()
	if t == GameData.Team.PLAYER:
		world.hud_dirty.emit()
	return b

func can_deploy_at(center_cell: Vector2i, ignore_unit: Unit = null) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var c := center_cell + Vector2i(dx, dy)
			if not world.battle_map.is_buildable_tile(c): return false
			var cell_center: Vector2 = world.battle_map.cell_to_world(c)
			for u in world.nearby_units(cell_center, world.spatial.max_unit_radius + 14.0):
				if u.is_alive and u != ignore_unit and (not u.is_air or u.is_parachuting()) and u.position.distance_squared_to(cell_center) < (u.radius + 14.0) * (u.radius + 14.0):
					return false
	return true

func deploy_mcv(mcv: Unit) -> bool:
	if mcv == null or not mcv.is_alive or mcv.entity_id != "mcv" or not mcv.deployment_available():
		return false
	var center_cell := world.battle_map.world_to_cell(mcv.position)
	if not can_deploy_at(center_cell, mcv):
		if mcv.team == GameData.Team.PLAYER:
			world.status_message.emit(world.tr("PRODUCTION_MCV_BLOCKED"), Color(1.0, 0.45, 0.25))
		return false
	var origin := center_cell - Vector2i.ONE
	var t: int = mcv.team
	var selected := mcv in world.selected_entities
	world._remove_entity(mcv)
	var yard := place_building(t, mcv.def_data.deploy_building, origin, true, mcv.faction)
	yard.hp = yard.max_hp * mcv.get_hp_ratio()
	yard.add_child(Building.BaseTransition.new(yard, mcv, true))
	if t == GameData.Team.PLAYER:
		if selected: world._add_to_selection(yard)
		AudioSynth.play("place")
	return true

func sale_value(b: Building) -> int:
	return roundi(float(b.cost) * 0.5 * maxf(0.25, b.get_hp_ratio()))

func sell_building(b: Building) -> void:
	if not is_instance_valid(b) or not b.is_alive or b.is_queued_for_deletion() or b.def_data.tab == "neutral": return
	EntityBase.Logistics.unload(b)
	if not b.passengers.is_empty(): return
	var refund := sale_value(b)
	var t: int = b.team
	world.refund_credits(t, refund)
	world.fx.spawn_popup(b.position, "+$" + str(refund), Color(0.98, 0.85, 0.22))
	if t == GameData.Team.PLAYER:
		AudioSynth.play("sell")
	world._remove_entity(b)
	recompute_power(t)
	world._update_fog()
	world.hud_dirty.emit()
	world.check_elimination(t, b.position)

func ensure_primary(t: int, b_id: String, preferred_faction := "") -> void:
	if t == GameData.Team.NEUTRAL or not BattleWorld.PRIMARY_BUILDINGS.has(b_id):
		return
	var fallback: Building = null
	for b in world._team_buildings_ref(t):
		if not b.is_alive or b.entity_id != b_id:
			continue
		if b.is_primary:
			return
		if fallback == null or (preferred_faction != "" and b.faction == preferred_faction and fallback.faction != preferred_faction):
			fallback = b
	if fallback != null:
		fallback.is_primary = true
		fallback.queue_redraw()

func capture_building(b: Building, new_team: int) -> void:
	var old_team: int = b.team
	var new_access := []
	if new_team == GameData.Team.PLAYER:
		for item in GameData.UNITS.values():
			if can_queue_item(new_team, item.id): continue
			if GameData.producer_for(item) == b.entity_id or b._provides in item.requires:
				new_access.append(item.id)
	EntityBase.Logistics.unload(b)
	if new_team == GameData.Team.PLAYER:
		world.log_event(world.tr("LOG_CAPTURE") % b.display_name, b.position, Color.LIGHT_GREEN)
	elif old_team == GameData.Team.PLAYER and new_team != GameData.Team.NEUTRAL:
		world.log_event(world.tr("LOG_TAKEN") % b.display_name, b.position, Color.ORANGE)
	b.capture_by(new_team)
	for u in world.units:
		if b.entity_id == "tesla_coil" and u.entity_id == "tesla_trooper" and u.team == old_team:
			u.cancel_charging(b)
		if u.entity_id != "spy" and (not u.can_capture or world.allied(old_team, u.team) == world.allied(new_team, u.team)): continue
		u.cancel_site_orders(b)
	ensure_primary(old_team, b.entity_id, b.faction)
	ensure_primary(new_team, b.entity_id, b.faction)
	recheck_production(old_team)
	if old_team == GameData.Team.PLAYER:
		world._forget_entity(b)
	recompute_power(old_team)
	recompute_power(new_team)
	world._update_fog()
	if new_team == GameData.Team.PLAYER:
		var names := PackedStringArray()
		for id in new_access:
			if not can_queue_item(new_team, id): continue
			var item: Dictionary = GameData.UNITS[id]
			names.append(GameData.faction_item(item, production_faction(new_team, item), world.team_state[new_team].country).name)
		if not names.is_empty():
			world.status_message.emit(world.tr("PRODUCTION_CAPTURED") % [b.display_name, "、".join(names)], Color(1.0, 0.85, 0.25))
	world.hud_dirty.emit()
	world.check_elimination(old_team, b.position)

func launch_airdrop(site: Building, target: Vector2, capture: Building = null) -> bool:
	if not is_instance_valid(site) or not site.is_alive or site.is_queued_for_deletion() or not site.drop_ready(): return false
	var zone := EntityBase.Logistics.drop_zone(world, world.battle_map.world_to_cell(target))
	if zone.is_empty(): return false
	var infantry: String = GameData.FACTIONS[world.get_team_faction(site.team)].rifleman
	if site.entity_id == "airfield":
		world.team_state[site.team].national_drop = GameData.SUPPORT_COOLDOWN
	else:
		site.drop_left = GameData.SUPPORT_COOLDOWN
	for cell in zone:
		var engineer := capture != null and cell == zone[0]
		var unit := world.spawn_unit(site.team, "engineer" if engineer else infantry, world.battle_map.cell_to_world(cell))
		if engineer: unit.order_attack(capture)
		if site.entity_id == "airfield": unit.gain_xp(GameData.VETERAN_XP)
		unit.begin_descent()
	if site.team == GameData.Team.PLAYER:
		world.fx.spawn_move_marker(target, false)
		AudioSynth.play("move")
		world.status_message.emit(world.tr("PRODUCTION_AIRBORNE") % zone.size(), Color.LIGHT_GREEN)
		world.hud_dirty.emit()
	return true

func tick_sabotage(delta: float) -> void:
	for t in world.team_state:
		var state: Dictionary = world.team_state[t]
		var bo: float = state["blackout"]
		if bo > 0.0:
			var was_offline := not world.has_sufficient_power(t)
			bo = maxf(0.0, bo - delta)
			state["blackout"] = bo
			if bo == 0.0:
				sync_power_status(t, was_offline)
				world._update_fog()
				world.hud_dirty.emit()
		var rj: float = state["radar_jam"]
		if rj > 0.0:
			var was_offline := not world.has_sufficient_power(t)
			rj = maxf(0.0, rj - delta)
			state["radar_jam"] = rj
			if rj == 0.0:
				sync_power_status(t, was_offline)
				world._update_fog()
				world.hud_dirty.emit()

func recompute_power(t: int) -> void:
	if t == GameData.Team.NEUTRAL: return
	var was_offline := not world.has_sufficient_power(t)
	var prod: int = 0
	var cons: int = 0
	var timers := {}
	var old_timers: Dictionary = world.team_state[t].power_timers
	for b in world._team_buildings_ref(t):
		if b.is_alive:
			if GameData.POWER_COOLDOWNS.has(b.entity_id):
				timers[b.entity_id] = old_timers.get(b.entity_id, GameData.POWER_COOLDOWNS[b.entity_id])
			if b.power_delta >= 0:
				prod += b.power_delta
			else:
				cons += -b.power_delta
	if not world.allied(t, 0):
		for id in timers:
			if id not in old_timers:
				world.status_message.emit(world.tr("PRODUCTION_ENEMY") % [t, GameData.BUILDINGS[id].name], Color.ORANGE_RED)
				AudioSynth.play_eva("enemy_superweapon", true)
	world.team_state[t].power_timers = timers
	world.team_state[t]["power_produced"] = prod
	world.team_state[t]["power_consumed"] = cons
	sync_power_status(t, was_offline)

func sync_power_status(t: int, was_offline: bool) -> void:
	var sufficient := world.has_sufficient_power(t)
	if was_offline and sufficient:
		for u in world._team_units_ref(t):
			if u.entity_id == "tesla_trooper": u.cancel_charging()

	if t == GameData.Team.PLAYER:
		if world.selected_power != "" and not world.power_ready(t, world.selected_power):
			world.set_cursor_mode(BattleWorld.CursorMode.NORMAL)
		if not sufficient and not world._low_power_warned:
			world._low_power_warned = true
			AudioSynth.play("low_power")
			AudioSynth.play_eva("low_power", true)
			world.status_message.emit(world.tr("PRODUCTION_LOW_POWER"), Color(1.0, 0.35, 0.25))
		elif sufficient:
			world._low_power_warned = false

		var radar_on: bool = world.is_radar_online(t)
		if radar_on and not bool(world.team_state[t]["radar_was_online"]):
			AudioSynth.play("radar_on")
			AudioSynth.play_eva("radar_online")
			world.status_message.emit(world.tr("PRODUCTION_RADAR"), Color(0.35, 0.90, 1.0))
		world.team_state[t]["radar_was_online"] = radar_on
