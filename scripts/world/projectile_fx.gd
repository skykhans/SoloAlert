class_name ProjectileFX
extends Node2D
## Handles all moving projectiles, instant beams/lightning, explosions, craters, storms, and floating popups.

var world_ref: Node = null

var _projectiles: Array[Dictionary] = []
var _beams: Array[Dictionary] = []
var _explosions: Array[Dictionary] = []
var _craters: Array[Dictionary] = []
var _smokes: Array[Dictionary] = []
var _popups: Array[Dictionary] = []
var _move_markers: Array[Dictionary] = []
var _nukes: Array[Dictionary] = []
var _storms: Array[Dictionary] = []
var _ui_font: Font = ThemeDB.fallback_font

func _ready() -> void:
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "Segoe UI", "Arial"])
	_ui_font = sf

func clear_all() -> void:
	_projectiles.clear()
	_beams.clear()
	_explosions.clear()
	_craters.clear()
	_smokes.clear()
	_popups.clear()
	_move_markers.clear()
	_nukes.clear()
	_storms.clear()
	queue_redraw()

func spawn_projectile(from_pos: Vector2, target: EntityBase, target_pos: Vector2, weapon: Dictionary, attacker_team: int, dmg_override: float = -1.0, attacker_ref: EntityBase = null, force_fire: bool = false) -> void:
	var dmg: float = dmg_override if dmg_override > 0.0 else float(weapon.get("damage", 20.0))
	var proj_type: String = str(weapon.get("proj_type", "shell"))
	var speed: float = float(weapon.get("speed", 420.0))
	var dist: float = maxf(8.0, from_pos.distance_to(target_pos))
	var duration: float = dist / maxf(40.0, speed)
	_projectiles.append({
		"start": from_pos,
		"pos": from_pos,
		"target": target,
		"end": target_pos,
		"t": 0.0,
		"dur": duration,
		"type": proj_type,
		"damage": dmg,
		"damage_type": str(weapon.get("damage_type", "cannon")),
		"splash": float(weapon.get("splash", 0.0)),
		"can_hit_air": bool(weapon.get("can_hit_air", false)),
		"air_only": bool(weapon.get("air_only", false)),
		"anti_sub": bool(weapon.get("anti_sub", false)),
		"infantry_only": bool(weapon.get("infantry_only", false)),
		"vehicle_only": bool(weapon.get("vehicle_only", false)),
		"naval_only": bool(weapon.get("naval_only", false)),
		"force_fire": force_fire,
		"team": attacker_team,
		"attacker": attacker_ref,
		"trail_timer": 0.0,
	})

func sortie_phase(carrier: Unit) -> String:
	for p in _projectiles:
		if p.type in ["air_strike", "air_return"] and p.attacker == carrier: return p.type
	return ""

func has_sortie(carrier: Unit) -> bool:
	return not sortie_phase(carrier).is_empty()

func recall_sortie(carrier: Unit) -> void:
	for p in _projectiles:
		if p.type == "air_strike" and p.attacker == carrier:
			p.type = "air_return"
			p.target = carrier
			p.end = carrier.position
			return

func _sync_sortie_target(p: Dictionary) -> bool:
	var carrier = p.attacker
	if not is_instance_valid(carrier) or not carrier.is_alive or carrier.is_queued_for_deletion() or carrier.team != p.team:
		return false
	if p.type == "air_strike" and not p.force_fire:
		var target = p.target
		if not is_instance_valid(target) or not target.is_alive or target.is_queued_for_deletion() or world_ref.allied(p.team, target.team) or not target.can_be_hit_by(p) or (target is Unit and target.hidden_from(p.team)):
			p.type = "air_return"
		else:
			p.end = target.position
	if p.type == "air_return":
		p.target = carrier
		p.end = carrier.position
	return true

func _fly_sortie(p: Dictionary, delta: float) -> bool:
	if not _sync_sortie_target(p): return true
	var carrier = p.attacker
	p.start = p.pos
	p.pos = p.pos.move_toward(p.end, GameData.UNITS.carrier.weapon.speed * delta)
	if p.pos != p.end: return false
	if p.type == "air_return": return true
	_detonate_projectile(p)
	p.type = "air_return"
	p.start = p.pos
	p.target = carrier
	p.end = carrier.position
	return false

func intercept(defender: EntityBase, weapon: Dictionary) -> bool:
	if not weapon.get("air_only", false): return false
	var best := -1
	var best_eta := INF
	var best_returning := true
	for i in _projectiles.size():
		var p := _projectiles[i]
		if p.type not in ["air_strike", "air_return", "salvo", "v3_missile"] or world_ref.allied(p.team, defender.team): continue
		# Missile altitude is a drawing offset, not horizontal travel.
		var ground_pos: Vector2 = p.pos
		if p.type in ["salvo", "v3_missile"]: ground_pos = p.start.lerp(p.end, p.t)
		if defender.position.distance_to(ground_pos) > weapon.range: continue
		var eta: float
		if p.type in ["air_strike", "air_return"]:
			if not _sync_sortie_target(p): continue
			eta = p.pos.distance_to(p.end) / GameData.UNITS.carrier.weapon.speed
		else:
			eta = maxf(0.02, p.dur) * (1.0 - p.t)
		var returning: bool = p.type == "air_return"
		if returning != best_returning:
			if returning: continue
		elif eta >= best_eta: continue
		best = i
		best_eta = eta
		best_returning = returning
	if best < 0: return false
	var hit: Vector2 = _projectiles[best].pos
	_projectiles.remove_at(best)
	spawn_beam(defender.position, hit, Color("ffd48a"), 2.0)
	spawn_explosion(hit, 12.0)
	return true

func spawn_beam(from_pos: Vector2, to_pos: Vector2, color: Color, width: float = 3.0) -> void:
	_beams.append({
		"from": from_pos,
		"to": to_pos,
		"color": color,
		"width": width,
		"life": 0.22,
		"max_life": 0.22,
		"is_tesla": false,
		"pts": PackedVector2Array(),
	})

func spawn_tesla_arc(from_pos: Vector2, to_pos: Vector2, width: float = 2.6) -> void:
	var pts := PackedVector2Array()
	pts.append(from_pos)
	var segments: int = 7
	var perp: Vector2 = (to_pos - from_pos).orthogonal().normalized()
	for i in range(1, segments):
		var frac: float = float(i) / float(segments)
		var jitter: float = randf_range(-14.0, 14.0)
		pts.append(from_pos.lerp(to_pos, frac) + perp * jitter)
	pts.append(to_pos)
	_beams.append({
		"from": from_pos,
		"to": to_pos,
		"color": Color(0.55, 0.92, 1.0),
		"width": width,
		"life": 0.24,
		"max_life": 0.24,
		"is_tesla": true,
		"pts": pts,
	})

func spawn_explosion(pos: Vector2, radius: float, leave_crater: bool = false) -> void:
	_explosions.append({
		"pos": pos,
		"radius": radius,
		"life": 0.36,
		"max_life": 0.36,
		"color": Color(1.0, 0.65, 0.18),
	})
	if leave_crater:
		_craters.append({
			"pos": pos,
			"radius": clampf(radius * 0.42, 6.0, 38.0),
			"life": 18.0,
		})
		if _craters.size() > 90:
			_craters.pop_front()
	AudioSynth.play("explosion", -4.0 if radius < 28.0 else 0.0)

func spawn_smoke(pos: Vector2, with_fire: bool = false) -> void:
	_smokes.append({
		"pos": pos,
		"vel": Vector2(randf_range(-8.0, 8.0), randf_range(-24.0, -12.0)),
		"r": randf_range(4.0, 8.0),
		"life": 0.85,
		"max_life": 0.85,
		"fire": with_fire,
	})

func spawn_popup(pos: Vector2, text: String, color: Color = Color(1.0, 0.90, 0.30)) -> void:
	_popups.append({
		"pos": pos,
		"text": text,
		"color": color,
		"life": 1.15,
		"max_life": 1.15,
	})

func spawn_move_marker(pos: Vector2, is_attack: bool = false) -> void:
	_move_markers.append({
		"pos": pos,
		"attack": is_attack,
		"life": 0.45,
		"max_life": 0.45,
	})

func launch_nuke(target_pos: Vector2, attacker_team: int) -> void:
	AudioSynth.play("alert", 1.0)
	_nukes.append({
		"target": target_pos,
		"timer": 2.2,
		"team": attacker_team,
	})
	spawn_popup(target_pos, "警告: 核弹来袭!", Color(1.0, 0.25, 0.20))

func spawn_nuke_blast(pos: Vector2, rad: float) -> void:
	_explosions.append({
		"pos": pos,
		"radius": rad,
		"life": 1.25,
		"max_life": 1.25,
		"color": Color(1.0, 0.92, 0.55),
	})
	_craters.append({
		"pos": pos,
		"radius": rad * 0.45,
		"life": 45.0,
	})
	AudioSynth.play("nuke", 2.0)
	if world_ref != null and world_ref.camera != null:
		world_ref.camera.add_shake(18.0)

func launch_weather_storm(target_pos: Vector2, attacker_team: int) -> void:
	AudioSynth.play("alert", 1.0)
	_storms.append({
		"center": target_pos,
		"team": attacker_team,
		"duration": 4.0,
		"bolt_timer": 0.15,
	})
	spawn_popup(target_pos, "警告: 闪电风暴降临!", Color(0.45, 0.85, 1.0))

func _process(delta: float) -> void:
	_update_projectiles(delta)
	_update_nukes(delta)
	_update_storms(delta)
	_update_decay_lists(delta)
	queue_redraw()

func _update_projectiles(delta: float) -> void:
	for i in range(_projectiles.size() - 1, -1, -1):
		var p: Dictionary = _projectiles[i]
		var target_ref = p["target"]
		if p.type in ["air_strike", "air_return"]:
			if _fly_sortie(p, delta): _projectiles.remove_at(i)
			continue
		if p.type in ["torpedo", "depth_charge"]:
			if not is_instance_valid(target_ref) or not target_ref.is_alive or target_ref.is_queued_for_deletion() or world_ref.allied(p.team, target_ref.team) or not target_ref.can_be_hit_by(p) or (target_ref is Unit and target_ref.hidden_from(p.team)):
				_projectiles.remove_at(i)
				continue
			p.end = target_ref.position
			var speed: float = GameData.UNITS.submarine.weapon.speed if p.type == "torpedo" else GameData.UNITS.cutter.depth_charge.speed
			var next: Vector2 = p.pos.move_toward(p.end, speed * delta)
			if not world_ref.battle_map.clear_water_line(p.pos, next, target_ref):
				spawn_explosion(p.pos, 10.0)
				_projectiles.remove_at(i)
				continue
			p.start = p.pos
			p.pos = next
			if next == p.end:
				_detonate_projectile(p)
				_projectiles.remove_at(i)
			continue
		if is_instance_valid(target_ref) and target_ref.is_alive and p.type not in ["v3_missile", "salvo"]:
			p["end"] = target_ref.global_position
		p["t"] += delta / maxf(0.02, float(p["dur"]))
		var frac: float = clampf(float(p["t"]), 0.0, 1.0)
		var base_pos: Vector2 = (p["start"] as Vector2).lerp(p["end"] as Vector2, frac)
		if p.type in ["v3_missile", "salvo"]:
			var arc_height: float = sin(frac * PI) * 85.0
			p["pos"] = base_pos - Vector2(0.0, arc_height)
			p["trail_timer"] += delta
			if float(p["trail_timer"]) >= 0.04:
				p["trail_timer"] = 0.0
				spawn_smoke(p["pos"], false)
		elif str(p["type"]) == "bomb":
			var drop_h: float = (1.0 - frac) * 28.0
			p["pos"] = base_pos - Vector2(0.0, drop_h)
		else:
			p["pos"] = base_pos
			if is_instance_valid(target_ref) and target_ref is Unit and target_ref.is_parachuting():
				p.pos.y -= target_ref.air_altitude * frac

		if frac >= 1.0:
			_detonate_projectile(p)
			_projectiles.remove_at(i)

func _detonate_projectile(p: Dictionary) -> void:
	var hit_pos: Vector2 = p["end"]
	var dmg: float = float(p["damage"])
	var dmg_type: String = str(p["damage_type"])
	var splash: float = float(p["splash"])
	var atk_team: int = int(p["team"])
	var proj_type: String = str(p["type"])

	if world_ref != null:
		var atk_raw = p.get("attacker", null)
		var atk_ref: EntityBase = (atk_raw as EntityBase) if is_instance_valid(atk_raw) else null
		var target = p.target
		var forced: bool = p.get("force_fire", false)
		if splash > 1.0 or forced:
			var radius := splash if splash > 1.0 else 18.0
			world_ref.apply_area_damage(hit_pos, radius, dmg, dmg_type, atk_team, atk_ref, p.can_hit_air, forced, p.get("air_only", false))
		elif is_instance_valid(target) and target.is_alive and not world_ref.allied(atk_team, target.team) and target.can_be_hit_by(p):
			target.take_damage(dmg, dmg_type, atk_team, atk_ref)

	if proj_type in ["v3_missile", "bomb", "salvo", "air_strike"]:
		spawn_explosion(hit_pos, 52.0 if proj_type == "bomb" else 48.0, true)
	elif proj_type in ["rocket", "torpedo", "depth_charge", "flak"]:
		spawn_explosion(p.pos, 20.0, false)
	elif proj_type == "shell" or proj_type == "dual_shell":
		spawn_explosion(p.pos, 18.0, false)
	else:
		_explosions.append({
			"pos": hit_pos,
			"radius": 7.0,
			"life": 0.14,
			"max_life": 0.14,
			"color": Color(1.0, 0.92, 0.50),
		})

func _update_nukes(delta: float) -> void:
	for i in range(_nukes.size() - 1, -1, -1):
		var n: Dictionary = _nukes[i]
		n["timer"] -= delta
		if float(n["timer"]) <= 0.0:
			var target: Vector2 = n["target"]
			spawn_nuke_blast(target, 210.0)
			if world_ref != null:
				world_ref.apply_area_damage(target, 210.0, 1250.0, "siege", int(n["team"]))
			_nukes.remove_at(i)

func _update_storms(delta: float) -> void:
	for i in range(_storms.size() - 1, -1, -1):
		var s: Dictionary = _storms[i]
		s["duration"] -= delta
		s["bolt_timer"] -= delta
		if float(s["bolt_timer"]) <= 0.0:
			s["bolt_timer"] = 0.26
			var angle: float = randf() * TAU
			var dist: float = randf() * 175.0
			var strike_pos: Vector2 = (s["center"] as Vector2) + Vector2.from_angle(angle) * dist
			spawn_tesla_arc(strike_pos + Vector2(randf_range(-40.0, 40.0), -260.0), strike_pos, 4.0)
			spawn_explosion(strike_pos, 32.0, true)
			AudioSynth.play("tesla", 0.0)
			if world_ref != null:
				world_ref.apply_area_damage(strike_pos, 65.0, 230.0, "tesla", int(s["team"]))
		if float(s["duration"]) <= 0.0:
			_storms.remove_at(i)

func _update_decay_lists(delta: float) -> void:
	for i in range(_beams.size() - 1, -1, -1):
		_beams[i]["life"] -= delta
		if float(_beams[i]["life"]) <= 0.0:
			_beams.remove_at(i)
	for i in range(_explosions.size() - 1, -1, -1):
		_explosions[i]["life"] -= delta
		if float(_explosions[i]["life"]) <= 0.0:
			_explosions.remove_at(i)
	for i in range(_craters.size() - 1, -1, -1):
		_craters[i]["life"] -= delta
		if float(_craters[i]["life"]) <= 0.0:
			_craters.remove_at(i)
	for i in range(_smokes.size() - 1, -1, -1):
		var sm: Dictionary = _smokes[i]
		sm["life"] -= delta
		sm["pos"] += (sm["vel"] as Vector2) * delta
		sm["r"] += delta * 6.0
		if float(sm["life"]) <= 0.0:
			_smokes.remove_at(i)
	for i in range(_popups.size() - 1, -1, -1):
		_popups[i]["life"] -= delta
		_popups[i]["pos"] += Vector2(0, -18.0) * delta
		if float(_popups[i]["life"]) <= 0.0:
			_popups.remove_at(i)
	for i in range(_move_markers.size() - 1, -1, -1):
		_move_markers[i]["life"] -= delta
		if float(_move_markers[i]["life"]) <= 0.0:
			_move_markers.remove_at(i)

func _draw() -> void:
	# Ground craters
	for c in _craters:
		var alpha: float = clampf(float(c["life"]) / 18.0, 0.0, 0.55)
		draw_circle(c["pos"], float(c["radius"]), Color(0.08, 0.07, 0.06, alpha))
		draw_arc(c["pos"], float(c["radius"]) * 0.85, 0.0, TAU, 14, Color(0.16, 0.14, 0.12, alpha), 1.5)

	# Move / attack ground rings
	for m in _move_markers:
		var t: float = 1.0 - float(m["life"]) / float(m["max_life"])
		var col: Color = Color(1.0, 0.25, 0.20, 1.0 - t) if bool(m["attack"]) else Color(0.25, 1.0, 0.40, 1.0 - t)
		var r: float = lerpf(16.0, 3.0, t)
		draw_arc(m["pos"], r, 0.0, TAU, 16, col, 2.0)

	# Smoke plumes
	for sm in _smokes:
		var a: float = clampf(float(sm["life"]) / float(sm["max_life"]), 0.0, 1.0)
		var col: Color = Color(0.95, 0.45, 0.15, a * 0.6) if bool(sm["fire"]) else Color(0.22, 0.22, 0.24, a * 0.55)
		draw_circle(sm["pos"], float(sm["r"]), col)

	# Projectiles
	for p in _projectiles:
		var pt: String = str(p["type"])
		var pos: Vector2 = p["pos"]
		var dir: Vector2 = ((p["end"] as Vector2) - (p["start"] as Vector2)).normalized()
		if pt in ["air_strike", "air_return"]:
			if dir == Vector2.ZERO: continue
			var wing := dir.orthogonal() * 8.0
			draw_colored_polygon(PackedVector2Array([pos - dir * 5.0 - wing, pos + dir * 8.0, pos - dir * 5.0 + wing, pos - dir * 2.0]), Color("dae6e8"))
			draw_line(pos - dir * 6.0, pos + dir * 4.0, GameData.COLORS[p.team], 3.0)
		elif pt == "torpedo":
			draw_line(pos - dir * 15.0, pos, Color("83c6d8"), 2.0)
			draw_line(pos - dir * 4.0, pos + dir * 3.0, Color("e7faff"), 3.0)
		elif pt == "depth_charge":
			draw_circle(pos, 4.0, Color("172c3d"))
			draw_arc(pos, 6.0, 0, TAU, 12, Color("8ccce5"))
		elif pt == "flak":
			draw_line(pos - dir * 8.0, pos, Color("ffc465"), 2.0)
			draw_circle(pos, 2.0, Color("fffad4"))
		elif pt in ["v3_missile", "salvo"]:
			draw_line(pos - dir * 10.0, pos + dir * 10.0, Color(0.92, 0.94, 0.96), 4.0)
			draw_circle(pos + dir * 10.0, 3.0, Color(0.95, 0.22, 0.18))
			draw_circle(pos - dir * 11.0, 3.5, Color(1.0, 0.72, 0.22))
		elif pt == "rocket":
			draw_line(pos - dir * 6.0, pos + dir * 4.0, Color(0.95, 0.78, 0.30), 2.5)
			draw_circle(pos - dir * 6.0, 2.5, Color(1.0, 0.45, 0.15))
		elif pt == "bomb":
			draw_circle(pos, 5.0, Color(0.22, 0.24, 0.28))
			draw_circle(pos + Vector2(0, 2), 2.5, Color(0.95, 0.25, 0.18))
		elif pt == "shell" or pt == "dual_shell":
			draw_line(pos - dir * 5.0, pos + dir * 5.0, Color(1.0, 0.88, 0.40), 2.6)
		else:
			draw_line(pos - dir * 4.0, pos + dir * 4.0, Color(1.0, 0.96, 0.65), 1.6)

	# Beams & Tesla arcs
	for b in _beams:
		var a: float = clampf(float(b["life"]) / float(b["max_life"]), 0.0, 1.0)
		var col: Color = b["color"]
		col.a = a
		if bool(b["is_tesla"]):
			var pts: PackedVector2Array = b["pts"]
			if pts.size() >= 2:
				draw_polyline(pts, Color(0.25, 0.65, 1.0, a * 0.65), float(b["width"]) * 2.2)
				draw_polyline(pts, Color(0.85, 0.98, 1.0, a), float(b["width"]))
		else:
			draw_line(b["from"], b["to"], Color(col.r, col.g, col.b, a * 0.5), float(b["width"]) * 2.2)
			draw_line(b["from"], b["to"], Color(1.0, 1.0, 1.0, a), float(b["width"]) * 0.8)

	# Explosions
	for e in _explosions:
		var frac: float = 1.0 - float(e["life"]) / float(e["max_life"])
		var r: float = float(e["radius"]) * lerpf(0.25, 1.0, frac)
		var a: float = 1.0 - frac
		var col: Color = e["color"]
		draw_circle(e["pos"], r * 0.75, Color(col.r, col.g, col.b, a * 0.7))
		draw_arc(e["pos"], r, 0.0, TAU, 20, Color(1.0, 0.92, 0.65, a), 3.0)

	# Incoming Nuke warning & falling missile
	for n in _nukes:
		var t: Vector2 = n["target"]
		var rem: float = float(n["timer"])
		var pulse: float = 0.55 + 0.45 * sin(Time.get_ticks_msec() * 0.025)
		draw_arc(t, 195.0, 0.0, TAU, 36, Color(1.0, 0.2, 0.15, pulse * 0.8), 2.5)
		draw_arc(t, 28.0, 0.0, TAU, 18, Color(1.0, 0.85, 0.2, pulse), 2.0)
		var drop_y: float = -rem * 320.0
		draw_line(t + Vector2(0, drop_y - 26), t + Vector2(0, drop_y), Color(0.95, 0.95, 0.98), 5.0)
		draw_circle(t + Vector2(0, drop_y), 4.5, Color(1.0, 0.35, 0.15))

	# Storm cloud shadow
	for s in _storms:
		var c: Vector2 = s["center"]
		draw_circle(c, 180.0, Color(0.06, 0.09, 0.18, 0.38))
		draw_arc(c, 180.0, 0.0, TAU, 32, Color(0.45, 0.85, 1.0, 0.55), 2.0)

	# Floating popups
	for pop in _popups:
		var a: float = clampf(float(pop["life"]) / float(pop["max_life"]), 0.0, 1.0)
		var col: Color = pop["color"]
		col.a = a
		draw_string(_ui_font, (pop["pos"] as Vector2) + Vector2(-28, 0), str(pop["text"]), HORIZONTAL_ALIGNMENT_CENTER, -1, 13, col)
