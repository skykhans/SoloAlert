class_name CombatSystem
extends RefCounted
## Combat resolution, ring-pruned target acquisition, weapon firing, detectors, and area damage.

const AREA_BRIDGE_TYPES := {"siege": true, "cannon": true, "c4": true, "rocket": true}
const FORCE_BRIDGE_TYPES := {"prism": true, "tesla": true}
const DIRECT_MELEE_PROJ := {"bite": true, "grip": true, "echo": true, "radiation": true}
const SILENT_PROJ := {"bite": true, "grip": true, "echo": true, "charge": true}
const ROCKET_SFX_PROJ := {"rocket": true, "v3_missile": true, "salvo": true, "air_strike": true}
const PRISM_SFX_PROJ := {"prism": true, "heat_ray": true, "control": true}

static func spotted(world: BattleWorld, target: EntityBase, observer: int) -> bool:
	if target is Unit and target.hidden_from(observer):
		return false
	if not world.fog_of_war.fog_enabled:
		return true
	if world.allied(observer, 0):
		return world.fog_of_war.is_world_visible(target.position)
	return world.commanders[observer].has_contact(target)

static func find_best_target(world: BattleWorld, from_pos: Vector2, max_range: float, my_team: int, prefer_units: bool, weapon: Dictionary = {}, shooter: Unit = null) -> EntityBase:
	return world.target_search.find(world, from_pos, max_range, my_team, prefer_units, weapon, shooter)

class TargetSearch:
	var best: EntityBase
	var best_score := INF
	var world: BattleWorld
	var from_pos: Vector2
	var max_range: float
	var my_team: int
	var prefer_units: bool
	var weapon: Dictionary
	var shooter: Unit
	var r2: float
	var fx: float
	var fy: float
	var my_side: int
	var unit_weight: float
	var pref_veh: bool
	var min_score_factor: float
	var can_reverse: bool
	var shooter_idle: bool
	var multi_weapon: bool
	var fog_on: bool
	var obs_is_player_ally: bool
	var ai_contact_set: Dictionary
	var fog: FogOfWar
	var w_min: float
	var w_min2: float
	var w_reach: float
	var w_reach2: float
	var w_can_air: bool
	var w_air_only: bool
	var w_inf_only: bool
	var w_veh_only: bool
	var w_naval_only: bool
	var w_anti_sub: bool
	var w_proj: String
	var w_special_proj: bool
	var w_needs_water_line: bool

	func find(world: BattleWorld, from_pos: Vector2, max_range: float, my_team: int, prefer_units: bool, weapon: Dictionary, shooter: Unit) -> EntityBase:
		best = null
		best_score = INF
		self.world = world
		self.from_pos = from_pos
		self.max_range = max_range
		self.my_team = my_team
		self.prefer_units = prefer_units
		self.weapon = weapon
		self.shooter = shooter
		r2 = max_range * max_range
		fx = from_pos.x
		fy = from_pos.y
		my_side = world.team_side(my_team)
		unit_weight = 0.75 if prefer_units else 0.90
		pref_veh = bool(weapon.get("prefer_vehicles", false))
		min_score_factor = unit_weight * (0.25 if pref_veh else 1.0)
		shooter_idle = shooter != null and shooter.order_mode in [Unit.OrderMode.IDLE, Unit.OrderMode.FOLLOW]
		can_reverse = shooter != null and shooter._aw_min_range > 0 and not shooter._is_naval and shooter.order_mode in [Unit.OrderMode.GUARD, Unit.OrderMode.PATROL, Unit.OrderMode.ATTACK_MOVE]
		multi_weapon = shooter != null and shooter._has_alt_weapon
		fog_on = world.fog_of_war.fog_enabled
		obs_is_player_ally = world.allied(my_team, 0)
		ai_contact_set = {} if (not fog_on or obs_is_player_ally) else world.commanders[my_team].get_contact_set()
		if fog_on and not obs_is_player_ally and ai_contact_set.is_empty(): return null
		fog = world.fog_of_war

		# Pre-extract single-weapon flags once outside the spatial loop.
		w_min = float(weapon.get("min_range", 0.0))
		w_min2 = w_min * w_min
		w_reach = float(weapon.get("range", max_range))
		if shooter != null: w_reach = shooter.field_range(w_reach)
		w_reach2 = w_reach * w_reach
		w_can_air = bool(weapon.get("can_hit_air", false))
		w_air_only = bool(weapon.get("air_only", false))
		w_inf_only = bool(weapon.get("infantry_only", false))
		w_veh_only = bool(weapon.get("vehicle_only", false))
		w_naval_only = bool(weapon.get("naval_only", false))
		w_anti_sub = bool(weapon.get("anti_sub", false))
		w_proj = str(weapon.get("proj_type", ""))
		w_special_proj = w_proj == "control" or w_proj == "charge"
		w_needs_water_line = GameData.WATER_LINE_PROJ.has(w_proj)

		_scan_units()
		if not (w_air_only or w_inf_only or w_veh_only):
			_scan_buildings()
		return best

	func _scan_units() -> void:
		# Expanding Chebyshev ring traversal with per-bucket alliance bitmask skipping & chase lower-bound pruning.
		var spatial := world.spatial
		var grid := spatial.grid
		var sm := spatial.side_mask
		var enemy_mask: int = ~(1 << my_side) if (my_side >= 0 and my_side < 30) else -1
		var cx: int = clampi(floori(fx * SpatialIndex.INV_BUCKET), 0, SpatialIndex.GRID_W - 1)
		var cy: int = clampi(floori(fy * SpatialIndex.INV_BUCKET), 0, SpatialIndex.GRID_H - 1)
		var lo_x: int = maxi(0, floori((fx - max_range) * SpatialIndex.INV_BUCKET))
		var lo_y: int = maxi(0, floori((fy - max_range) * SpatialIndex.INV_BUCKET))
		var hi_x: int = mini(SpatialIndex.GRID_W - 1, floori((fx + max_range) * SpatialIndex.INV_BUCKET))
		var hi_y: int = mini(SpatialIndex.GRID_H - 1, floori((fy + max_range) * SpatialIndex.INV_BUCKET))
		var max_ring: int = maxi(maxi(cx - lo_x, hi_x - cx), maxi(cy - lo_y, hi_y - cy))
		var local_x := fx - cx * SpatialIndex.BUCKET_SIZE
		var local_y := fy - cy * SpatialIndex.BUCKET_SIZE
		var edge := minf(minf(local_x, local_y), SpatialIndex.BUCKET_SIZE - maxf(local_x, local_y))

		for ring in range(max_ring + 1):
			if ring > 0 and best != null:
				var ring_min_d: float = float(ring - 1) * SpatialIndex.BUCKET_SIZE + edge
				var ring_lb: float = ring_min_d * ring_min_d * min_score_factor
				if shooter != null and not multi_weapon and ring_min_d > w_reach:
					ring_lb += r2 * 2.0
				if ring_lb >= best_score:
					break
			var ry0: int = maxi(lo_y, cy - ring)
			var ry1: int = mini(hi_y, cy + ring)
			var rx0: int = maxi(lo_x, cx - ring)
			var rx1: int = mini(hi_x, cx + ring)
			for y in range(ry0, ry1 + 1):
				var on_y_edge := (y == cy - ring or y == cy + ring)
				var row := y * SpatialIndex.GRID_W
				if on_y_edge:
					for gi in range(row + rx0, row + rx1 + 1):
						if (sm[gi] & enemy_mask) != 0: _scan_bucket(grid[gi])
				else:
					# A clipped edge belongs to a previous ring.
					if cx - ring >= lo_x and (sm[row + rx0] & enemy_mask) != 0: _scan_bucket(grid[row + rx0])
					if cx + ring <= hi_x and (sm[row + rx1] & enemy_mask) != 0: _scan_bucket(grid[row + rx1])

	func _preferred(target: EntityBase) -> bool:
		match shooter.priority:
			1: return target._is_aa_intercept if target is Building else target._aw_can_air or target._aa_range > 0
			2: return target is Unit and target._aw_valid and (target._aw_min_range > 0 or target._aw_range >= 280) and not target.is_air
			3: return target is Unit and not target.is_infantry and not target._is_fleet and not target.can_harvest
			4: return target is Building
		return false

	func _scan_bucket(units: Array) -> void:
		for u: Unit in units:
			if u._side == my_side or not u.is_alive or u.incoming_damage >= u.hp:
				continue
			var upos: Vector2 = u.position
			var d2 := from_pos.distance_squared_to(upos)
			if d2 > r2:
				continue
			if d2 * min_score_factor >= best_score:
				continue
			if fog_on and not obs_is_player_ally and not ai_contact_set.has(u): continue
			var needs_chase: bool
			if multi_weapon:
				var active := shooter.get_active_weapon(u)
				var active_min: float = active.get("min_range", 0.0)
				if d2 < active_min * active_min and not can_reverse:
					continue
				var reach := shooter.field_range(active.get("range", max_range))
				needs_chase = d2 > reach * reach
				if needs_chase and shooter_idle:
					continue
				if not u.can_be_hit_by(active) or not shooter.has_firing_line(u, active):
					continue
			else:
				if d2 < w_min2 and not can_reverse:
					continue
				needs_chase = shooter != null and d2 > w_reach2
				if needs_chase and shooter_idle:
					continue
				# Fast inline weapon compatibility check
				if u.is_air:
					if not w_can_air: continue
				else:
					if w_air_only: continue
					if w_inf_only and not u.is_infantry: continue
					if w_veh_only and (u.is_infantry or u._is_naval or u._is_air_def): continue
					if w_special_proj:
						if not u.can_be_hit_by(weapon): continue
					elif u._is_submerged:
						if not w_anti_sub: continue
					elif w_naval_only:
						if not u._is_naval or world.battle_map.get_tile(world.battle_map.world_to_cell(upos)) != GameData.TileType.WATER:
							continue
				if w_needs_water_line and shooter != null and not world.battle_map.clear_water_line(shooter.position, upos, u):
					continue
			if shooter != null and shooter.maneuver.has("area") and not shooter.maneuver.area.has_point(upos): continue
			var sc: float = d2 * unit_weight
			if shooter != null and shooter.focus_armor != "" and u.armor_type != shooter.focus_armor: sc += r2
			if u.is_air and (w_can_air or multi_weapon):
				# Positive penalties preserve the distance lower bound used to prune rings.
				var threat := u._aw_damage / maxf(0.2, u._aw_cooldown) if u._aw_valid else 0.0
				sc += r2 * (0.6 / (1.0 + threat / 22.0) + (0.35 if u.returning else 0.0))
			if u.incoming_damage > 0.0: sc += r2 * 0.55 * u.incoming_damage / u.hp
			if not u._aw_valid: sc *= 1.35
			if u.iron_curtain_timer > 0.0: sc += r2 * 3.0
			if pref_veh and u.can_be_infested_by(my_team):
				sc *= 0.25
			if needs_chase:
				sc += r2 * 2.0
			if shooter != null and shooter.priority != 0 and not _preferred(u): sc += r2 * 4.0
			if sc >= best_score:
				continue
			# Visibility & cloak check last (only for units that actually beat best_score!)
			if (u.cloaked or u._is_submerged or not u.disguise.is_empty()) and u.hidden_from(my_team):
				continue
			if fog_on and obs_is_player_ally and not fog.is_world_visible(upos): continue
			best_score = sc
			best = u

	func _scan_buildings() -> void:
		var spatial := world.spatial
		var b_weight: float = 1.25 if prefer_units else 1.0
		var b_pad := minf(max_range, sqrt(best_score / b_weight)) + spatial.max_building_radius
		var bx0: int = maxi(0, floori((from_pos.x - b_pad) * SpatialIndex.INV_BUCKET))
		var by0: int = maxi(0, floori((from_pos.y - b_pad) * SpatialIndex.INV_BUCKET))
		var bx1: int = mini(SpatialIndex.GRID_W - 1, floori((from_pos.x + b_pad) * SpatialIndex.INV_BUCKET))
		var by1: int = mini(SpatialIndex.GRID_H - 1, floori((from_pos.y + b_pad) * SpatialIndex.INV_BUCKET))
		var b_grid := spatial.b_grid
		for by in range(by0, by1 + 1):
			if spatial.building_rows[by] == 0: continue
			var brow := by * SpatialIndex.GRID_W
			for bx in range(bx0, bx1 + 1):
				var barr = b_grid[brow + bx]
				if barr == null:
					continue
				for b: Building in barr:
					if not b.is_alive or b.team == GameData.Team.NEUTRAL or b._side == my_side:
						continue
					if not b.can_be_hit_by(weapon):
						continue
					var bpos: Vector2 = b.position
					var cd2 := from_pos.distance_squared_to(bpos)
					var max_bd: float = max_range + b.radius
					if cd2 > max_bd * max_bd:
						continue
					var center_dist: float = sqrt(cd2)
					var dist: float = maxf(0.0, center_dist - b.radius)
					if w_min > 0.0 and center_dist < w_min and not can_reverse:
						continue
					var needs_chase: bool = shooter != null and dist > w_reach
					if needs_chase and shooter_idle:
						continue
					if shooter != null and shooter.maneuver.has("area") and not shooter.maneuver.area.has_point(bpos): continue
					var sc: float = dist * dist * b_weight
					if shooter != null and shooter.priority != 0 and not _preferred(b): sc += r2 * 4.0
					if b.incoming_damage >= b.hp: continue
					if shooter != null and shooter.focus_armor != "" and b.armor_type != shooter.focus_armor: sc += r2
					if needs_chase:
						sc += r2 * 2.0
					if sc >= best_score:
						continue
					if fog_on:
						if obs_is_player_ally:
							if not fog.is_world_visible(bpos): continue
						elif not ai_contact_set.has(b):
							continue
					if w_needs_water_line and shooter != null and not world.battle_map.clear_water_line(shooter.position, bpos, b):
						continue
					best_score = sc
					best = b

static func specialist_detects(world: BattleWorld, target: Unit, observer: int, sensor: String) -> bool:
	var radius: float = float(GameData.UNITS.wing_loong.sight if sensor == "detect_spy" else GameData.UNITS.dolphin.sight) * GameData.TILE_SIZE
	var my_side: int = world.team_side(observer)
	var tpos: Vector2 = target.position
	var spatial := world.spatial
	var x0: int = maxi(0, floori((tpos.x - radius) * SpatialIndex.INV_BUCKET))
	var y0: int = maxi(0, floori((tpos.y - radius) * SpatialIndex.INV_BUCKET))
	var x1: int = mini(SpatialIndex.GRID_W - 1, floori((tpos.x + radius) * SpatialIndex.INV_BUCKET))
	var y1: int = mini(SpatialIndex.GRID_H - 1, floori((tpos.y + radius) * SpatialIndex.INV_BUCKET))
	var grid := spatial.grid
	var is_sonar := sensor == "sonar"
	for y in range(y0, y1 + 1):
		var row := y * SpatialIndex.GRID_W
		for x in range(x0, x1 + 1):
			var arr = grid[row + x]
			if arr == null: continue
			for detector: Unit in arr:
				if detector._side != my_side or not detector.is_alive or detector.chrono_lock > 0.0: continue
				if not detector.def_data.get(sensor, false): continue
				var det_r := float(detector.sight_range * GameData.TILE_SIZE)
				if detector.position.distance_squared_to(tpos) > det_r * det_r: continue
				if is_sonar and not world.battle_map.clear_water_line(detector.position, tpos, target): continue
				return true
	return false

static func has_nearby_detector(world: BattleWorld, pos: Vector2, observer_team: int, detect_range: float) -> bool:
	var r2: float = detect_range * detect_range
	var my_side: int = world.team_side(observer_team)
	var spatial := world.spatial
	var x0: int = maxi(0, floori((pos.x - detect_range) * SpatialIndex.INV_BUCKET))
	var y0: int = maxi(0, floori((pos.y - detect_range) * SpatialIndex.INV_BUCKET))
	var x1: int = mini(SpatialIndex.GRID_W - 1, floori((pos.x + detect_range) * SpatialIndex.INV_BUCKET))
	var y1: int = mini(SpatialIndex.GRID_H - 1, floori((pos.y + detect_range) * SpatialIndex.INV_BUCKET))
	var grid := spatial.grid
	for y in range(y0, y1 + 1):
		var row := y * SpatialIndex.GRID_W
		for x in range(x0, x1 + 1):
			var arr = grid[row + x]
			if arr == null: continue
			for u: Unit in arr:
				if u._side == my_side and u.is_alive and u.position.distance_squared_to(pos) <= r2:
					return true
	var b_grid := spatial.b_grid
	for y in range(y0, y1 + 1):
		var row := y * SpatialIndex.GRID_W
		for x in range(x0, x1 + 1):
			var barr = b_grid[row + x]
			if barr == null: continue
			for b: Building in barr:
				if b._side == my_side and b.is_alive and b.position.distance_squared_to(pos) <= r2:
					return true
	return false

static func get_nearby_prism_towers(world: BattleWorld, source_tower: Building, link_range: float) -> Array[Building]:
	var res: Array[Building] = []
	if not world.has_building_type(source_tower.team, "prism_tower"):
		return res
	var origin := source_tower.position
	var r2 := link_range * link_range
	for b in world._team_buildings_ref(source_tower.team):
		if b != source_tower and b.is_alive:
			if b.entity_id == "prism_tower" and b._fire_cd <= 0.0 and not b.is_queued_for_deletion() and b.is_powered():
				if b.position.distance_squared_to(origin) <= r2:
					res.append(b)
	res.sort_custom(func(a: Building, b: Building):
		var da := origin.distance_squared_to(a.position)
		var db := origin.distance_squared_to(b.position)
		return da < db if da != db else a.get_index() < b.get_index())
	if res.size() > 3:
		res.resize(3)
	return res

static func play_weapon_audio(world: BattleWorld, proj_type: String, attacker: EntityBase, muzzle_pos: Vector2) -> void:
	if AudioSynth.muted or SILENT_PROJ.has(proj_type):
		return
	var ignore_fog: bool = attacker.team == GameData.Team.PLAYER
	var pitch := 1.0 - 0.11 * attacker.vet_rank
	if proj_type == "bullet":
		AudioSynth.play_at(world, "bullet", muzzle_pos, -6.0, 0.06, ignore_fog, pitch)
	elif ROCKET_SFX_PROJ.has(proj_type):
		AudioSynth.play_at(world, "rocket", muzzle_pos, -3.0, 0.05, ignore_fog, pitch)
	elif PRISM_SFX_PROJ.has(proj_type):
		AudioSynth.play_at(world, "prism", muzzle_pos, -2.0, 0.05, ignore_fog, pitch)
	elif proj_type == "tesla":
		AudioSynth.play_at(world, "tesla", muzzle_pos, -2.0, 0.06, ignore_fog, pitch)
	else:
		AudioSynth.play_at(world, "cannon", muzzle_pos, -3.0, 0.05, ignore_fog, pitch)

static func fire_weapon(world: BattleWorld, attacker: EntityBase, target: EntityBase, weapon: Dictionary, muzzle_pos: Vector2, dmg_override: float = -1.0) -> void:
	if attacker == null or target == null or not target.is_alive or world.allied(attacker.team, target.team) or not target.can_be_hit_by(weapon):
		return
	var dmg: float = dmg_override if dmg_override > 0.0 else float(weapon.get("damage", 20.0))
	var dmg_type: String = str(weapon.get("damage_type", "cannon"))
	var proj_type: String = str(weapon.get("proj_type", "shell"))
	var splash: float = float(weapon.get("splash", 0.0))

	play_weapon_audio(world, proj_type, attacker, muzzle_pos)

	if proj_type == "control":
		(attacker as Unit).take_control(target as Unit)
		return
	if proj_type == "charge":
		target.plant_charge(attacker, dmg)
		return

	if DIRECT_MELEE_PROJ.has(proj_type):
		var tint := Color("ffd6a1")
		if proj_type == "radiation": tint = Color("94e84e")
		elif proj_type == "grip":
			tint = Color("df8af2")
			if target.iron_curtain_timer <= 0.0 and attacker.sonar_mark <= 0.0:
				(target as Unit).grip_left = weapon.cooldown
				(target as Unit).grip_damage = dmg * 0.5 / weapon.cooldown
				dmg *= 0.5
				(target as Unit).gripped_by = attacker
		elif proj_type == "echo":
			tint = Color("68f9fb")
			if target.iron_curtain_timer <= 0.0:
				var contact := target as Unit
				contact.sonar_mark = weapon.reveal_time
				if is_instance_valid(contact.target_entity) and contact.target_entity is Unit:
					var victim := contact.target_entity as Unit
					if victim.gripped_by == contact: victim.break_grip()
		world.fx.spawn_beam(muzzle_pos, target.position, tint, 2.0)
		target.take_damage(dmg, dmg_type, attacker.team, attacker)
		return

	if proj_type == "prism" or proj_type == "heat_ray" or proj_type == "chrono_beam":
		var beam_col := Color(0.55, 0.94, 1.0) if proj_type == "prism" else (Color(0.35, 0.95, 1.0) if proj_type == "chrono_beam" else Color(1.0, 0.55, 0.18))
		var tpos := target.position
		world.fx.spawn_beam(muzzle_pos, tpos, beam_col, 3.0)
		if proj_type == "chrono_beam" and target is Unit and target.iron_curtain_timer <= 0.0:
			if target.chrono_slow_timer > 0.0 and not target.is_parachuting():
				if target.chrono_primed:
					target.erase_from_time(attacker)
					return
				target.chrono_primed = true
				target.chrono_lock = weapon.cooldown
			target.chrono_slow_timer = 2.4
		if splash > 1.0:
			apply_area_damage(world, tpos, splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)))
		else:
			target.take_damage(dmg, dmg_type, attacker.team, attacker)
		var splits: int = int(weapon.get("chain_splits", 0))
		if proj_type == "prism" and attacker.vet_rank >= 2: splits += 2
		if splits > 0:
			var candidates: Array[Unit] = []
			for u in world.nearby_units(tpos, 110.0):
				if u == target or not u.is_alive or world.allied(u.team, attacker.team): continue
				if tpos.distance_squared_to(u.position) > 110.0 * 110.0: continue
				if u.can_be_hit_by(weapon) and spotted(world, u, attacker.team): candidates.append(u)
			candidates.sort_custom(func(a: Unit, b: Unit):
				var da := tpos.distance_squared_to(a.position)
				var db := tpos.distance_squared_to(b.position)
				return da < db if da != db else a.get_index() < b.get_index())
			for u in candidates:
				if splits == 0: break
				if not u.is_alive or world.allied(u.team, attacker.team): continue
				world.fx.spawn_beam(tpos, u.position, Color(0.65, 0.96, 1.0), 1.8)
				u.take_damage(dmg * 0.50, dmg_type, attacker.team, attacker)
				splits -= 1
		return
	elif proj_type == "tesla":
		var tpos := target.position
		world.fx.spawn_tesla_arc(muzzle_pos, tpos, 3.0)
		if splash > 1.0:
			apply_area_damage(world, tpos, splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)))
		else:
			target.take_damage(dmg, dmg_type, attacker.team, attacker)
		return
	_launch_rounds(world, attacker, target, target.position, weapon, muzzle_pos, dmg)

static func fire_weapon_at_pos(world: BattleWorld, attacker: EntityBase, target_pos: Vector2, weapon: Dictionary, muzzle_pos: Vector2, dmg_override: float = -1.0) -> void:
	if attacker == null or not attacker.is_alive or not GameData.can_force_fire(weapon):
		return
	var dmg: float = dmg_override if dmg_override > 0.0 else float(weapon.get("damage", 20.0))
	var dmg_type: String = str(weapon.get("damage_type", "cannon"))
	var proj_type: String = str(weapon.get("proj_type", "shell"))
	var splash: float = float(weapon.get("splash", 0.0))
	var eff_splash: float = maxf(splash, 18.0)

	play_weapon_audio(world, proj_type, attacker, muzzle_pos)

	if proj_type == "prism" or proj_type == "heat_ray" or proj_type == "chrono_beam":
		var beam_col := Color(0.55, 0.94, 1.0) if proj_type == "prism" else (Color(0.35, 0.95, 1.0) if proj_type == "chrono_beam" else Color(1.0, 0.55, 0.18))
		world.fx.spawn_beam(muzzle_pos, target_pos, beam_col, 3.0)
		apply_area_damage(world, target_pos, eff_splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)), true)
		return
	elif proj_type == "tesla":
		world.fx.spawn_tesla_arc(muzzle_pos, target_pos, 3.0)
		apply_area_damage(world, target_pos, eff_splash, dmg, dmg_type, attacker.team, attacker, bool(weapon.get("can_hit_air", false)), true)
		return
	_launch_rounds(world, attacker, null, target_pos, weapon, muzzle_pos, dmg)

static func _launch_rounds(world: BattleWorld, attacker: EntityBase, target: EntityBase, point: Vector2, weapon: Dictionary, muzzle: Vector2, damage: float) -> void:
	var proj_type: String = weapon.proj_type
	if proj_type == "air_strike":
		if not world.fx.has_sortie(attacker):
			var count := GameData.sortie_size(attacker.def_data, attacker.vet_rank)
			var axis := muzzle.direction_to(point)
			for i in count:
				var side := i - (count - 1) * 0.5
				var offset := axis.orthogonal() * side * 24.0 - axis * absf(side) * 12.0
				world.fx.launch_sortie(attacker, muzzle + offset, target, point, damage / count, target == null)
		return
	if proj_type == "depth_charge" and attacker.position.distance_to(point) > weapon.range * 0.6:
		if not world.fx.has_sortie(attacker): world.fx.launch_sortie(attacker, muzzle, target, point, damage, false)
		return
	if proj_type in ["shell", "dual_shell"] and attacker is Unit and not attacker._is_naval and attacker.visible:
		world.fx.cannon_blast(muzzle, muzzle.direction_to(point), attacker.muzzle_height(), proj_type == "dual_shell", attacker.position)
	elif attacker.entity_id == "grand_cannon" and attacker.visible:
		world.fx.cannon_blast(attacker.visual_muzzle(), muzzle.direction_to(point), 0.0, true)
	if attacker.entity_id == "weishi":
		# Resolve the footprint at launch. Each rocket flies and can be intercepted independently.
		var axis := attacker.position.direction_to(point)
		var side := axis.orthogonal()
		for offset: Vector2 in [Vector2.ZERO, side * 52.0, -side * 52.0, axis * 40.0, -axis * 40.0]:
			var tube := attacker.position + side * offset.dot(side) * 0.1
			world.fx.spawn_projectile(tube, target, point + offset, weapon, attacker.team, damage, attacker, target == null)
		return
	var count := 2 if proj_type in ["dual_shell", "salvo"] else 1
	var scale := 0.55 if count == 2 else 1.0
	if attacker.vet_rank >= 2 and proj_type in ["rocket", "v3_missile", "salvo"]:
		count += 1
		scale = 1.35 / count
	if count == 1:
		world.fx.spawn_projectile(muzzle, target, point, weapon, attacker.team, damage, attacker, target == null)
		return
	var perp := muzzle.direction_to(point).orthogonal() * 10.0
	for i in count:
		var offset := perp * (i - (count - 1) * 0.5)
		world.fx.spawn_projectile(muzzle + offset, target, point + offset, weapon, attacker.team, damage * scale, attacker, target == null)

static func apply_area_damage(world: BattleWorld, center: Vector2, splash_rad: float, base_dmg: float, dmg_type: String, attacker_team: int, attacker_ref: EntityBase = null, hit_air: bool = false, force_fire: bool = false, air_only := false) -> void:
	var atk_side := world.team_side(attacker_team)
	var inv_splash := 1.0 / maxf(1.0, splash_rad)
	if hit_air and not world.fx.planes.is_empty():
		for plane in world.fx.planes.duplicate():
			if world.allied(plane.carrier.team, attacker_team): continue
			var distance: float = center.distance_to(plane.position)
			if distance <= splash_rad:
				world.fx.hit_plane(plane, base_dmg * lerpf(1.0, 0.4, distance * inv_splash))

	# Collect impacted units first so death removals never mutate buckets mid-iteration.
	var spatial := world.spatial
	var search_r := splash_rad + spatial.max_unit_radius
	var x0: int = maxi(0, floori((center.x - search_r) * SpatialIndex.INV_BUCKET))
	var y0: int = maxi(0, floori((center.y - search_r) * SpatialIndex.INV_BUCKET))
	var x1: int = mini(SpatialIndex.GRID_W - 1, floori((center.x + search_r) * SpatialIndex.INV_BUCKET))
	var y1: int = mini(SpatialIndex.GRID_H - 1, floori((center.y + search_r) * SpatialIndex.INV_BUCKET))
	var grid := spatial.grid
	var hit_units: Array[Unit] = []
	for y in range(y0, y1 + 1):
		var row := y * SpatialIndex.GRID_W
		for x in range(x0, x1 + 1):
			var arr = grid[row + x]
			if arr == null: continue
			for u: Unit in arr:
				if not u.is_alive or u._side == atk_side or u._is_submerged: continue
				if (u.is_air and not hit_air) or (air_only and not u.is_air): continue
				var reach := splash_rad + u.radius
				if center.distance_squared_to(u.position) <= reach * reach:
					hit_units.append(u)
	for u in hit_units:
		if not is_instance_valid(u) or not u.is_alive: continue
		var d: float = center.distance_to(u.position)
		var falloff: float = lerpf(1.0, 0.40, clampf(d * inv_splash, 0.0, 1.0))
		u.take_damage(base_dmg * falloff, dmg_type, attacker_team, attacker_ref)

	if air_only:
		return

	var hit_buildings: Array[Building] = []
	var b_search := splash_rad + world.spatial.max_building_radius
	var bx0: int = maxi(0, floori((center.x - b_search) * SpatialIndex.INV_BUCKET))
	var by0: int = maxi(0, floori((center.y - b_search) * SpatialIndex.INV_BUCKET))
	var bx1: int = mini(SpatialIndex.GRID_W - 1, floori((center.x + b_search) * SpatialIndex.INV_BUCKET))
	var by1: int = mini(SpatialIndex.GRID_H - 1, floori((center.y + b_search) * SpatialIndex.INV_BUCKET))
	var b_grid := world.spatial.b_grid
	for by in range(by0, by1 + 1):
		var brow := by * SpatialIndex.GRID_W
		for bx in range(bx0, bx1 + 1):
			var barr = b_grid[brow + bx]
			if barr == null: continue
			for b: Building in barr:
				if not b.is_alive: continue
				if b.team == GameData.Team.NEUTRAL or b._side == atk_side:
					# Only a deliberate hit inside the footprint can damage a protected building.
					if force_fire and b.team in [attacker_team, GameData.Team.NEUTRAL] and Rect2i(b.grid_origin, b.grid_size).has_point(world.battle_map.world_to_cell(center)):
						hit_buildings.append(b)
				elif center.distance_to(b.position) - b.radius * 0.65 <= splash_rad:
					hit_buildings.append(b)
	for b in hit_buildings:
		if not is_instance_valid(b) or not b.is_alive: continue
		var d: float = maxf(0.0, center.distance_to(b.position) - b.radius * 0.65)
		var falloff: float = lerpf(1.0, 0.45, clampf(d * inv_splash, 0.0, 1.0))
		var dmg_team: int = b.team if b.team == GameData.Team.NEUTRAL else attacker_team
		b.take_damage(base_dmg * falloff, dmg_type, dmg_team, attacker_ref)

	var bmap := world.battle_map
	if bmap != null:
		var is_heavy_dmg := AREA_BRIDGE_TYPES.has(dmg_type)
		if not bmap.bridges.is_empty() and (is_heavy_dmg or (force_fire and FORCE_BRIDGE_TYPES.has(dmg_type))):
			bmap.damage_bridge_near(center, splash_rad, base_dmg * 0.55 * GameData.COMBAT_DAMAGE_SCALE)
		if force_fire or is_heavy_dmg:
			if bmap.map_id == "metro" and not air_only: bmap.damage_district(center, splash_rad, world.fx)
			var cell := bmap.world_to_cell(center)
			var radius := ceili(splash_rad * BattleMap.INV_TS)
			var splash2 := splash_rad * splash_rad
			for y in range(-radius, radius + 1):
				var cy := cell.y + y
				if cy < 0 or cy >= bmap.side: continue
				var row := cy * bmap.side
				for x in range(-radius, radius + 1):
					var cx := cell.x + x
					if cx < 0 or cx >= bmap.side: continue
					var tile := bmap.grid[row + cx]
					if not force_fire and tile != GameData.TileType.TREE: continue
					var c := Vector2i(cx, cy)
					var pos := bmap.cell_to_world(c)
					if not (force_fire and c == cell) and pos.distance_squared_to(center) > splash2: continue
					if tile == GameData.TileType.TREE: world.fx.fallen_tree(pos, center)
					bmap.clear_vegetation(c, tile)
