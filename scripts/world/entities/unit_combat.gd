extends RefCounted
## Target selection, engagement decisions and weapon fire for one simulation tick.

static func cover_leader(u: Unit, delta: float) -> void:
	if u._fire_cd > 0.0: return
	var weapon := u._aa_weapon if not u._aa_weapon.is_empty() else u._active_weapon
	if u._has_aa_intercept and u._fx.has_interceptables() and u._fx.intercept(u, weapon):
		u._fire_cd += float(weapon.cooldown) * u._vet_cd_mult
		return
	acquire_enemy(u, u._active_weapon)
	if u.target_entity == null: return
	weapon = u.get_active_weapon(u.target_entity)
	var distance := u.position.distance_to(u.target_entity.position)
	if distance > u.field_range(weapon.range) or distance < float(weapon.get("min_range", 0)) or not u.has_firing_line(u.target_entity, weapon):
		u.target_entity = null
		return
	aim_and_fire_pos(u, u.target_entity.position, weapon, delta, u.target_entity)

static func radiate(u: Unit, w: Dictionary) -> void:
	if u._fire_cd <= 0.0:
		u._fire_cd += u._aw_cooldown * u._vet_cd_mult
		var splash: float = float(w.splash)
		var splash2 := splash * splash
		for victim: Unit in u._spatial.nearby_units(u.position, splash):
			if not victim.is_alive or victim.is_air or victim._is_naval or victim._side == u._side: continue
			if u.position.distance_squared_to(victim.position) <= splash2:
				u.world_ref.fire_weapon(u, victim, w, u.position, u._aw_damage * u._vet_dmg_mult)

static func attack_ground(u: Unit, w: Dictionary, delta: float) -> bool:
	if not GameData.can_force_fire(w):
		u.order_mode = Unit.OrderMode.IDLE
		return false
	var dist: float = u.position.distance_to(u.target_pos)
	if dist <= u.field_range(u._aw_range) and dist >= u._aw_min_range:
		aim_and_fire_pos(u, u.target_pos, w, delta)
		return false
	elif dist < u._aw_min_range:
		return UnitMovement.back_away(u, u.target_pos, delta)
	else:
		return u._follow_route(u.target_pos, delta)

static func attack_selected(u: Unit, w: Dictionary, delta: float) -> bool:
	var target := u.target_entity
	var w_range := u._aw_range
	var min_range := u._aw_min_range
	if u._has_alt_weapon:
		w = u.get_active_weapon(target)
		w_range = float(w.range)
		min_range = float(w.get("min_range", 0.0))
	var tpos: Vector2 = target.position
	var dist: float = u.position.distance_to(tpos)
	if u.uses_c4(target):
		if dist <= target.radius + 26.0:
			if u._fire_cd > 0.0: return false
			var c4_dmg: float = u.def_data.c4_damage * u._vet_dmg_mult
			u._fx.spawn_explosion(tpos, 42.0, true)
			u._fx.spawn_popup(tpos, u.tr("UNIT_C4"), Color(1.0, 0.55, 0.15))
			target.take_damage(c4_dmg, "c4", u.team, u)
			u._fire_cd += 0.8
			return false
		return u._follow_route(tpos, delta, true)
	if u._is_terror_drone and try_terror_infest(u, target, dist, w_range):
		return false

	var effective_range: float = u.field_range(w_range) + (target.radius if target.is_building() else 0.0)
	if dist <= effective_range and dist >= min_range and ((not u._aw_needs_water_line and not u._has_alt_weapon) or u.has_firing_line(target, w)):
		aim_and_fire_pos(u, tpos, w, delta, target)
		return false
	elif dist < min_range:
		return UnitMovement.back_away(u, tpos, delta)
	else:
		return u._follow_route(tpos, delta, true)

static func respond_to_attack(u: Unit, attacker: EntityBase) -> void:
	if u.order_mode not in [Unit.OrderMode.IDLE, Unit.OrderMode.GUARD] or not u.orders.is_empty(): return
	if not u._aw_valid or u.stance == Unit.Stance.SILENT or not u.is_alive or u.hp <= 0: return
	if is_instance_valid(u.target_entity) and (u.target_entity is Unit or u.target_entity._has_weapon): return
	u._scan_timer = 0.0
	if u.priority != 0 or u.stance == Unit.Stance.HOLD or u.deployed or u.can_harvest: return
	if not u.can_target(attacker) or attacker.incoming_damage >= attacker.hp: return
	var weapon := u.get_active_weapon(attacker)
	if weapon.is_empty() or not u.has_firing_line(attacker, weapon): return
	var post := u.target_pos if u.order_mode == Unit.OrderMode.GUARD else u.position
	var reach := u.field_range(weapon.range) + (attacker.radius if attacker.is_building() else 0.0)
	if post.distance_squared_to(attacker.position) > (reach + u.guard_leash()) ** 2: return
	u.target_entity = attacker
	u._repath_timer = 0.0

static func acquire_enemy(u: Unit, w: Dictionary) -> void:
	var target := u.target_entity
	if target != null:
		var valid := is_instance_valid(target) and target.is_alive and not target.is_queued_for_deletion() and target._side != u._side
		if valid and u.maneuver.has("area") and not u.maneuver.area.has_point(target.position): valid = false
		if valid and target.incoming_damage >= target.hp: valid = false
		if valid:
			if target is Unit:
				var tu := target as Unit
				if u._has_alt_weapon or u.can_capture or u._is_spy:
					valid = u.can_target(tu)
				elif (tu.cloaked or tu._is_submerged or not tu.disguise.is_empty()) and tu.hidden_from(u.team):
					valid = false
				else:
					if tu.is_air: valid = u._aw_can_air
					elif u._aw_air_only: valid = false
					elif u._aw_inf_only: valid = tu.is_infantry
					elif u._aw_veh_only: valid = not tu.is_infantry and not tu._is_naval and not tu._is_air_def
					elif u._aw_special_proj: valid = tu.can_be_hit_by(w)
					elif tu._is_submerged: valid = u._aw_anti_sub
					elif u._aw_naval_only: valid = tu._is_naval and u._map.get_tile(u._map.world_to_cell(tu.position)) == GameData.TileType.WATER
			else:
				valid = u.can_target(target)
			if valid and u._fog.fog_enabled:
				if u._side == u._player_side:
					valid = u._fog.is_world_visible(target.position)
				else:
					valid = u.world_ref.commanders[u.team].has_contact(target)
		if not valid:
			u.target_entity = null
			u._scan_timer = 0.0
	if u.target_entity == null and u._scan_timer <= 0.0:
		u._scan_timer = u._scan_interval
		var scan_r := u.field_range(maxf(u._aw_range, u._aa_range)) if u.order_mode == Unit.OrderMode.IDLE or u.order_mode == Unit.OrderMode.MOVE or u.order_mode == Unit.OrderMode.FOLLOW else u.guard_radius()
		if u.maneuver.has("area"):
			var area: Rect2 = u.maneuver.area
			scan_r = maxf(scan_r, u.position.distance_to(area.get_center()) + area.size.length() * 0.5)
		u.target_entity = u.world_ref.find_best_target(u.position, scan_r, u.team, u.order_mode == Unit.OrderMode.GUARD, w, u)
		u.focus_armor = ""
		if u.target_entity != null: u._repath_timer = 0.0

static func engage_enemy(u: Unit, w: Dictionary, delta: float) -> bool:
	var target := u.target_entity
	var w_range := u._aw_range
	var min_range := u._aw_min_range
	if u._has_alt_weapon:
		w = u.get_active_weapon(target)
		w_range = float(w.range)
		min_range = float(w.get("min_range", 0.0))
	var tpos: Vector2 = target.position
	var d2: float = u.position.distance_squared_to(tpos)
	if u._is_terror_drone and try_terror_infest(u, target, sqrt(d2), w_range):
		return false
	var eff_r: float = u.field_range(w_range) + (target.radius if target.is_building() else 0.0)
	if u._aw_min_range > 0 and not u._is_naval and u.order_mode in [Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.PATROL, Unit.OrderMode.GUARD] and d2 < (min_range + 36.0) ** 2:
		if u.order_mode != Unit.OrderMode.GUARD or u.position.distance_squared_to(u.target_pos) < 160.0 ** 2:
			if UnitMovement.back_away(u, tpos, delta): return true
	if (min_range > 0.0 and d2 < min_range * min_range) or ((u._aw_needs_water_line or u._has_alt_weapon) and not u.has_firing_line(target, w)):
		u.target_entity = null
	elif d2 <= eff_r * eff_r:
		aim_and_fire_pos(u, tpos, w, delta, target)
		if u.order_mode == Unit.OrderMode.MOVE: return UnitMovement.advance_route(u, delta)
		return false
	else:
		if u.order_mode == Unit.OrderMode.GUARD:
			var leash := u.guard_leash()
			var post_distance := u.position.distance_squared_to(u.target_pos)
			var returning_to_post := u._path_goal == u.target_pos and post_distance > 144.0 and u.path_idx < u.path.size()
			if not u.deployed and not returning_to_post and post_distance < leash * leash and u.target_pos.distance_squared_to(tpos) <= (eff_r + leash) ** 2:
				return u._follow_route(tpos, delta, true)
		elif u.order_mode in [Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.PATROL] and (u.maneuver.has("area") or d2 <= maxf(eff_r + 120.0, u.guard_radius()) ** 2):
			return u._follow_route(tpos, delta, true)
		u.target_entity = null
	return UnitMovement.advance_route(u, delta)

static func try_terror_infest(u: Unit, target: EntityBase, dist: float, w_range: float) -> bool:
	if not u._is_terror_drone or not (target is Unit):
		return false
	var host := target as Unit
	if dist <= w_range + host.radius and host.can_be_infested_by(u.team):
		return host.infest_with(u)
	return false

static func aim_and_fire_pos(u: Unit, aim_pos: Vector2, w: Dictionary, delta: float, target: EntityBase = null) -> void:
	if u._is_cutter and w.proj_type == "depth_charge" and u._fx.has_sortie(u): return
	var use_cached := w == u._active_weapon
	if (use_cached and u._aw_is_air_strike) or (not use_cached and w.proj_type == "air_strike"):
		if u._fx.has_sortie(u): return
	var aim_ang: float = u.position.angle_to_point(aim_pos)
	if u.has_turret:
		u._turret_angle = rotate_toward(u._turret_angle, aim_ang, delta * 8.5 / sqrt(u.drive_weight))
	else:
		u._hull_angle = rotate_toward(u._hull_angle, aim_ang, delta * 8.5)

	# The follow-up uses the same aim, range and order checks, without restarting reload.
	var follow_up: bool = u._burst_delay > 0.0 and u._burst_delay <= delta and w.proj_type in ["shell", "dual_shell"]
	if u._fire_cd <= 0.0 or follow_up:
		var active_ang := u._turret_angle if u.has_turret else u._hull_angle
		var angle_diff: float = absf(angle_difference(active_ang, aim_ang))
		if angle_diff <= 0.35:
			var cd: float = u._aw_cooldown if use_cached else float(w["cooldown"])
			var base_dmg: float = u._aw_damage if use_cached else float(w["damage"])
			if u.has_squad_support(): cd *= 0.75
			if follow_up:
				base_dmg *= 0.35
			else:
				u._fire_cd += cd * u._vet_cd_mult
				if u.vet_rank >= 2 and w.proj_type in ["shell", "dual_shell"] and u.entity_id in ["grizzly_tank", "rhino_tank", "type99", "apocalypse_tank", "tank_destroyer"]:
					u._burst_delay = Unit.BURST_INTERVAL
			var muzzle: Vector2 = u.position + Vector2.from_angle(active_ang) * (u.radius + 2.0)
			if u.visible and u.is_infantry and not u.is_air: u._recoil = 0.16
			if u.visible and not u.is_air and not u._is_fleet and w.proj_type in ["bullet", "shell", "dual_shell"]:
				if u._turret_sprite != null: u._recoil = 0.16
				var tip := muzzle - Vector2(0, u.muzzle_height())
				var axis := Vector2.from_angle(active_ang)
				var flash := 7.0 if u.is_infantry else 12.0
				u._fx.spawn_beam(tip, tip + axis * (flash + 2.0 * u.vet_rank), ProjectileFX.TRACERS[u.vet_rank], flash * 0.42, 0.095)
				if u.is_infantry and u.vet_rank >= 2:
					for side in [-1, 1]:
						u._fx.spawn_beam(tip, tip + axis.rotated(0.58 * side) * 7.0, Color("86eaff"), 1.6)
			var dmg: float = base_dmg * u._vet_dmg_mult
			if (use_cached and u._aw_is_detonate) or (not use_cached and w.proj_type == "detonate"):
				u.last_attacker = null  # A previous hit did not cause this detonation.
				u._destroy(u.team)
				return
			if target != null:
				u.world_ref.fire_weapon(u, target, w, muzzle, dmg)
			else:
				u.world_ref.fire_weapon_at_pos(u, aim_pos, w, muzzle, dmg)
			if u._is_wing: u._begin_return(true)
