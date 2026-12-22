extends RefCounted
## Stateless status & special-effect helpers: mind control, squid grip, terror drone parasite, and destruction.

static func advance_sonar_and_grip(u: Unit, delta: float) -> void:
	u.sonar_mark = maxf(0.0, u.sonar_mark - delta)
	if u.grip_left > 0.0:
		if grip_active(u):
			var remaining := maxf(0.0, u.grip_left - delta)
			var ticks := ceili(u.grip_left * 4.0) - ceili(remaining * 4.0)
			if ticks > 0 and u.grip_damage > 0: u.take_damage(u.grip_damage * ticks * 0.25, "cannon", u.gripped_by.team, u.gripped_by)
			if not u.is_alive: return
			u.grip_left = remaining
			if remaining == 0.0: u.gripped_by = null
		else:
			break_grip(u)
			return
	u.queue_redraw()

static func advance_chrono_lock(u: Unit, delta: float) -> float:
	if u.iron_curtain_timer > 0.0: u.chrono_lock = 0.0
	var frozen := minf(u.chrono_lock, delta)
	u.chrono_lock -= frozen
	u.queue_redraw()
	return delta - frozen

static func switch_team(u: Unit, owner_team: int) -> void:
	u.world_ref._forget_entity(u)
	u.order_stop()
	u.team = owner_team
	if u.parasite_team >= 0 and u.world_ref.allied(u.team, u.parasite_team): release_parasite(u, false)
	if not u.demolition.is_empty() and u.world_ref.allied(u.team, u.demolition.team): u.disarm()
	u._set_cloaked(false)
	u._cloak_idle_time = 0.0
	u.queue_redraw()

static func take_control(u: Unit, victim: Unit) -> void:
	if not u.can_target(victim) or u.get_active_weapon(victim).get("proj_type") != "control": return
	u.controlled_unit = victim
	victim.controller = u
	victim.original_team = victim.team
	switch_team(victim, u.team)
	u.target_entity = null
	if u.order_mode in [Unit.OrderMode.ATTACK_TARGET, Unit.OrderMode.ATTACK_MOVE, Unit.OrderMode.PATROL]: u._clear_current_order()
	if u.team == GameData.Team.PLAYER or victim.original_team == GameData.Team.PLAYER:
		var result := u.tr("EFFECT_CONTROL") if u.team == GameData.Team.PLAYER else u.tr("EFFECT_LOST")
		u.world_ref.status_message.emit(result + victim.display_name, Color("d3a6ff"))
	u.world_ref.hud_dirty.emit()

static func check_control_link(u: Unit) -> void:
	if u.controlled_unit == null: return
	if u.controlled_unit.iron_curtain_timer > 0.0 or u.position.distance_to(u.controlled_unit.position) > u.sight_range * GameData.TILE_SIZE:
		release_control(u)
	else:
		u.queue_redraw()

static func release_control(u: Unit) -> void:
	var victim := u.controlled_unit
	u.controlled_unit = null
	victim.controller = null
	if victim.is_alive: switch_team(victim, victim.original_team)
	victim.original_team = -1
	u._fire_cd = GameData.UNITS.psion.weapon.cooldown * u.get_cooldown_mult()
	u.queue_redraw()
	u.world_ref.hud_dirty.emit()

static func grip_active(u: Unit) -> bool:
	if not is_instance_valid(u.gripped_by) or not u.gripped_by.is_alive or u.gripped_by.chrono_lock > 0.0 or u.gripped_by.target_entity != u: return false
	if u.iron_curtain_timer > 0.0 or u.gripped_by.sonar_mark > 0.0 or not u.can_be_hit_by(GameData.UNITS.squid.weapon): return false
	return u.position.distance_to(u.gripped_by.position) <= GameData.UNITS.squid.weapon.range + u.radius and u.gripped_by.has_firing_line(u, GameData.UNITS.squid.weapon)

static func break_grip(u: Unit) -> void:
	u.grip_left = 0.0
	u.gripped_by = null
	u.queue_redraw()

static func can_be_infested_by(u: Unit, attacker_team: int) -> bool:
	return u.is_alive and u.iron_curtain_timer <= 0.0 and not u.is_infantry and not u._is_air_def and not u._is_naval and not u._is_drone and u.parasite_team < 0 and u.world_ref != null and not u.world_ref.allied(u.team, attacker_team)

static func infest_with(u: Unit, drone: Unit) -> bool:
	if not drone.is_alive or drone.entity_id != "terror_drone" or drone._fire_cd > 0.0 or drone.chrono_lock > 0.0 or not drone.demolition.is_empty() or not can_be_infested_by(u, drone.team):
		return false
	u.parasite_team = drone.team
	u.parasite_faction = drone.faction
	u.parasite_hp = drone.hp
	u.parasite_rank = drone.vet_rank
	u.parasite_xp = drone.xp
	u._parasite_tick = 0.55
	if u.world_ref != null and u.world_ref.fx != null:
		u.world_ref.fx.spawn_popup(u.global_position, u.tr("EFFECT_PARASITE"), Color(1.0, 0.35, 0.25))
		AudioSynth.play_at(u.world_ref, "tesla", u.global_position, -1.0)
	if u.team == GameData.Team.PLAYER and u.world_ref != null:
		u.world_ref.notify_under_attack(u)
	drone.is_alive = false
	if u.world_ref != null:
		u.world_ref._remove_entity(drone)
	u.queue_redraw()
	return true

static func clear_parasite(u: Unit) -> void:
	u.parasite_team = -1
	u.parasite_faction = ""
	u.parasite_hp = 0.0
	u.parasite_rank = 0
	u.parasite_xp = 0.0
	u._parasite_tick = 0.0
	u.queue_redraw()

static func release_parasite(u: Unit, host_destroyed: bool) -> void:
	var drone: Unit = u.world_ref.spawn_unit(u.parasite_team, "terror_drone", u.global_position, u.parasite_faction)
	drone.vet_rank = u.parasite_rank
	drone.xp = u.parasite_xp
	if u.parasite_rank == 1: drone.max_hp = round(drone.base_max_hp * 1.25)
	elif u.parasite_rank >= 2: drone.max_hp = round(drone.base_max_hp * 1.55)
	drone.hp = u.parasite_hp
	if u.parasite_rank >= 2 and drone.hp < drone.max_hp:
		drone._wake_process()
	clear_parasite(u)
	if host_destroyed: drone.gain_xp(120.0)
	u.world_ref.fx.spawn_popup(u.global_position, u.tr("EFFECT_DETACH"), Color(1.0, 0.35, 0.25))

static func purge_parasite(u: Unit) -> void:
	if u.parasite_team < 0: return
	u.world_ref.record_losses(u.parasite_team, u.team, 1)
	clear_parasite(u)
	u.world_ref.fx.spawn_popup(u.global_position, u.tr("EFFECT_PURGE"), Color(0.35, 0.98, 0.55))
	AudioSynth.play("repair", -2.0)

static func tick_parasite(u: Unit, delta: float) -> bool:
	if u.iron_curtain_timer > 0.0:
		purge_parasite(u)
		return true
	if u.parasite_rank >= 2:
		var maximum := roundf(roundi(GameData.UNITS.terror_drone.hp * GameData.HEALTH_SCALE) * 1.55)
		u.parasite_hp = minf(maximum, u.parasite_hp + EntityBase.elite_healing(maximum, delta))
	u._parasite_tick -= delta
	if u._parasite_tick <= 0.0:
		u._parasite_tick += 0.65
		u.world_ref.fx.spawn_smoke(u.position, true)
		var tick_dmg: float = 42.0 * (1.25 if u.parasite_rank >= 1 else 1.0)
		u.take_damage(tick_dmg, "chrono", u.parasite_team, null)
		if not u.is_alive:
			return false
	return true

static func on_destroyed(u: Unit, attacker_team: int) -> void:
	var explosive: bool = u.entity_id == "terrorist" or u._rider_arms.get("id") == "terrorist"
	EntityBase.Logistics.lose_passengers(u, attacker_team)
	var erased: bool = u.last_attacker is Unit and (u.last_attacker.entity_id == "chrono_legion" or u.last_attacker._rider_arms.get("id") == "chrono_legion")
	if erased:
		if u.parasite_team >= 0:
			u.world_ref.record_losses(u.parasite_team, attacker_team, 1)
			clear_parasite(u)
		return
	if u.entity_id == "demo_truck" or (explosive and attacker_team == u.team):
		var w: Dictionary = GameData.UNITS.terrorist.weapon if explosive else u.def_data.weapon
		u.world_ref.fx.spawn_explosion(u.position, w.splash, true)
		u.world_ref.apply_area_damage(u.position, w.splash, w.damage * u.get_damage_mult(), w.damage_type, u.team, u)
	elif u.world_ref != null and u.world_ref.fx != null:
		if u.visible and u._is_fleet and (u.is_air or u._is_naval):
			u.world_ref.fx.lose_hull(u)
		elif u.visible and not u.is_air and not u._is_naval:
			u.world_ref.fx.leave_wreck(u)
		u.world_ref.fx.spawn_explosion(u.global_position + Vector2.UP * u.air_altitude, u.radius * 1.4, not u.is_infantry, u.is_air)
	if u.parasite_team >= 0:
		release_parasite(u, true)
