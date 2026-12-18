class_name ProjectileFX
extends Node2D
## Handles moving projectiles, carrier sorties, instant beams/lightning, explosions, craters, storms, and floating popups.

const NAVAL_FX := preload("res://art/naval_fx.png")
const TRACERS := [Color("ffce66"), Color("ff863c"), Color("71e6ff")]

var world_ref: Node = null

class DeckPlane extends Node2D:
	var carrier: Unit
	var target: EntityBase
	var destination: Vector2
	var returning := false
	var patrol_time := 0.0
	var force_fire := false
	var damage: float
	var hp := float(GameData.UNITS.carrier.plane_hp)
	var heading: int
	var altitude: float
	var jet: Texture2D

	func update_pose() -> void:
		heading = SpriteAtlas.heading(position.angle_to_point(destination))
		altitude = lerpf(21.0, 46.0, smoothstep(20.0, 94.0, position.distance_to(carrier.position)))
		queue_redraw()

	func air_position() -> Vector2:
		return position + Vector2.UP * altitude

	func sweep(delta: float) -> void:
		if carrier.order_mode != Unit.OrderMode.PATROL or carrier.chrono_lock > 0.0:
			recall()
			return
		patrol_time += delta
		destination = carrier.position + Vector2.from_angle(patrol_time * 1.6) * 148.0
		if floori(patrol_time * 5.0) == floori((patrol_time - delta) * 5.0): return
		var nearest := 112.0 * 112.0
		var contact: Unit
		for u: Unit in carrier.world_ref.nearby_units(position, 112.0):
			if not u._is_submerged or not u.is_alive or u._side == carrier._side: continue
			var d := position.distance_squared_to(u.position)
			if d >= nearest or not carrier.world_ref.battle_map.clear_water_line(position, u.position, u): continue
			nearest = d
			contact = u
		if contact != null:
			contact.sonar_mark = maxf(contact.sonar_mark, 1.6)
			target = contact
			patrol_time = 0.0
			destination = contact.position
			carrier._fire_cd = maxf(carrier._fire_cd, weapon_data().cooldown * carrier.get_cooldown_mult())

	func recall() -> void:
		patrol_time = 0.0
		returning = true
		target = carrier
		destination = carrier.position

	func track() -> void:
		if patrol_time > 0.0: return
		if returning:
			destination = carrier.position
		elif not force_fire:
			if not is_instance_valid(target) or not target.is_alive or target.is_queued_for_deletion() or carrier.world_ref.allied(carrier.team, target.team) or not target.can_be_hit_by(weapon_data()) or (target is Unit and target.hidden_from(carrier.team)):
				recall()
			else:
				destination = target.position

	func weapon_data() -> Dictionary:
		return carrier.def_data.depth_charge if carrier._is_cutter else carrier.def_data.weapon

	func advance(delta: float) -> bool:
		if patrol_time > 0.0: sweep(delta)
		track()
		var weapon := weapon_data()
		update_pose()
		position = position.move_toward(destination, weapon.speed * delta)
		visible = carrier.world_ref.allied(carrier.team, 0) or carrier.world_ref.fog_of_war.is_world_visible(position)
		if patrol_time > 0.0 or position != destination: return false
		if returning: return true
		if carrier._is_cutter:
			carrier.world_ref.fx.spawn_projectile(position, target, position, weapon, carrier.team, damage, carrier)
		else:
			carrier.world_ref.apply_area_damage(position, weapon.splash, damage, weapon.damage_type, carrier.team, carrier, false, force_fire)
			carrier.world_ref.fx.spawn_explosion(position, 32.0, true)
		recall()
		return false

	func _draw() -> void:
		var frame := SpriteAtlas.fleet_frame(heading, jet.get_width() / 8)
		var size := Vector2(32.0, 32.0 / RTSCamera.DEPTH)
		if altitude > 25.0:
			draw_texture_rect_region(jet, Rect2(Vector2(6, 2) - size * 0.5, size), frame, Color(0.01, 0.02, 0.035, 0.36))
		draw_set_transform(Vector2.UP * altitude)
		draw_texture_rect_region(jet, Rect2(-size * 0.5, size), frame)
		if hp < GameData.UNITS.carrier.plane_hp:
			draw_rect(Rect2(-9,-14,18,2), Color("273338"))
			draw_rect(Rect2(-9,-14,18 * hp / GameData.UNITS.carrier.plane_hp,2), Color("f3b044"))

var planes: Array[DeckPlane] = []
var _projectiles: Array[Dictionary] = []
var _beams: Array[Dictionary] = []
var _explosions: Array[Dictionary] = []
var _tracks: Array[Dictionary] = []
var _transfers: Array[Dictionary] = []
var _echoes: Array[Dictionary] = []
var _wrecks: Array[Dictionary] = []
var _falling: Array[Dictionary] = []
var _craters: Array[Dictionary] = []
var _smokes: Array[Dictionary] = []
var _popups: Array[Dictionary] = []
var _move_markers: Array[Dictionary] = []
var _nukes: Array[Dictionary] = []
const FALLOUT_SECONDS := 12
const BLAST_RADIUS := 210.0
var _fallout: Array[Dictionary] = []
var _storms: Array[Dictionary] = []
var _had_visuals: bool = false
var _surface := Node2D.new()
var _crater_tex: Texture2D
var _shock_tex: Texture2D
var _salvo_count: int = 0
var _proj_pool: Array[Dictionary] = []
var _exp_pool: Array[Dictionary] = []
var _smoke_pool: Array[Dictionary] = []
var _beam_pool: Array[Dictionary] = []
static var _empty_pts := PackedVector2Array()
const MAX_POOL := 128

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_build_impact_textures()
	_surface.z_as_relative = false
	_surface.z_index = world_ref.ground_entities.z_index - 1
	_surface.draw.connect(_draw_surface)
	add_child(_surface)

func _build_impact_textures() -> void:
	# Bake the rim, debris and shock front once. Each impact then draws two quads.
	var crater := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	var shock := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	for y in 128:
		for x in 128:
			var p := Vector2(x - 63.5, y - 63.5)
			var r := p.length()
			var edge := absf(r - 58.0)
			var glow := 1.0 - smoothstep(0.0, 5.0, edge)
			shock.set_pixel(x, y, Color(1, 0.88, 0.68, glow * 0.27 + maxf(0, 1.0 - edge / 1.6) * 0.68))
			var angle := p.angle()
			r += 1.4 * sin(angle * 9) + sin(angle * 17)
			var rim := (1.0 - smoothstep(0, 6, absf(r - 32))) * maxf(0, (p.y - p.x * 0.4) / 40)
			var color := Color("201610").lerp(Color("c48855"), rim)
			color.a = 0.85 - 0.52 * smoothstep(36, 41, r) - 0.33 * smoothstep(41, 53, r)
			crater.set_pixel(x, y, color)
	for i in 12:
		var chip := Vector2i(Vector2(64, 64) + Vector2.from_angle(i * 2.4) * (44 + i % 4 * 5))
		crater.fill_rect(Rect2i(chip, Vector2i(3 + i % 3, 3)), Color("35251ad0"))
	crater.generate_mipmaps()
	shock.generate_mipmaps()
	_crater_tex = ImageTexture.create_from_image(crater)
	_shock_tex = ImageTexture.create_from_image(shock)

static func _is_interceptable_type(pt: String) -> bool:
	return pt == "salvo" or pt == "v3_missile"

func has_interceptables() -> bool:
	return _salvo_count > 0 or not planes.is_empty()

func sync_interceptables() -> void:
	var c := 0
	for p in _projectiles:
		if _is_interceptable_type(str(p["type"])):
			c += 1
	_salvo_count = c

func _remove_projectile_at(idx: int) -> void:
	var p := _projectiles[idx]
	if _is_interceptable_type(str(p["type"])):
		_salvo_count = maxi(0, _salvo_count - 1)
	var last := _projectiles.size() - 1
	if idx != last:
		_projectiles[idx] = _projectiles[last]
	_projectiles.pop_back()
	if _proj_pool.size() < MAX_POOL:
		p["target"] = null
		p["attacker"] = null
		p.erase("deck_offset")
		_proj_pool.append(p)

func clear_all() -> void:
	for plane in planes: plane.queue_free()
	planes.clear()
	_projectiles.clear()
	_beams.clear()
	_explosions.clear()
	_tracks.clear()
	_transfers.clear()
	_echoes.clear()
	_wrecks.clear()
	_falling.clear()
	_craters.clear()
	_smokes.clear()
	_popups.clear()
	_move_markers.clear()
	_nukes.clear()
	_fallout.clear()
	_storms.clear()
	_proj_pool.clear()
	_exp_pool.clear()
	_smoke_pool.clear()
	_beam_pool.clear()
	_salvo_count = 0
	_had_visuals = false
	_surface.queue_redraw()
	queue_redraw()

func spawn_projectile(from_pos: Vector2, target: EntityBase, target_pos: Vector2, weapon: Dictionary, attacker_team: int, dmg_override: float = -1.0, attacker_ref: EntityBase = null, force_fire: bool = false) -> void:
	var dmg: float = dmg_override if dmg_override > 0.0 else float(weapon.get("damage", 20.0))
	var proj_type: String = str(weapon.get("proj_type", "shell"))
	var speed: float = float(weapon.get("speed", 420.0))
	var dist: float = maxf(8.0, from_pos.distance_to(target_pos))
	var duration: float = dist / maxf(40.0, speed)
	var shot: Dictionary = _proj_pool.pop_back() if not _proj_pool.is_empty() else {}
	shot["start"] = from_pos
	shot["pos"] = from_pos
	shot["target"] = target
	shot["end"] = target_pos
	shot["t"] = 0.0
	shot["dur"] = duration
	shot["type"] = proj_type
	shot["damage"] = dmg
	shot["damage_type"] = str(weapon.get("damage_type", "cannon"))
	shot["splash"] = float(weapon.get("splash", 0.0))
	shot["can_hit_air"] = bool(weapon.get("can_hit_air", false))
	shot["air_only"] = bool(weapon.get("air_only", false))
	shot["anti_sub"] = bool(weapon.get("anti_sub", false))
	shot["infantry_only"] = bool(weapon.get("infantry_only", false))
	shot["vehicle_only"] = bool(weapon.get("vehicle_only", false))
	shot["naval_only"] = bool(weapon.get("naval_only", false))
	shot["force_fire"] = force_fire
	shot["team"] = attacker_team
	shot["attacker"] = attacker_ref
	shot["rank"] = attacker_ref.vet_rank if attacker_ref != null else 0
	shot["trail_timer"] = 0.0
	shot.erase("deck_offset")
	# Preserve simulation coordinates for range, interception and save files.
	if attacker_ref is Unit and attacker_ref.entity_id == "weishi":
		shot.deck_offset = Vector2.UP * 22.0
		shot.pos += shot.deck_offset
	elif attacker_ref is Unit and (attacker_ref.entity_id == "missile_ship" or attacker_ref.entity_id == "aa_cruiser" or (attacker_ref.entity_id == "cutter" and proj_type == "shell")):
		var muzzle: Vector2 = attacker_ref.deck_muzzle(from_pos)
		shot.deck_offset = muzzle - from_pos
		if attacker_ref.visible:
			_spawn_burst(muzzle, 26.0, 0.32, false)
	elif attacker_ref is Unit and attacker_ref.is_air and proj_type != "bomb":
		shot.deck_offset = Vector2.UP * attacker_ref.air_altitude
	elif attacker_ref is Building and attacker_ref._has_weapon and attacker_ref.entity_id in Building.Visuals.MOUNTS:
		shot.pos = attacker_ref.visual_muzzle()
		shot.deck_offset = shot.pos - from_pos
	_projectiles.append(shot)
	if _is_interceptable_type(proj_type):
		_salvo_count += 1

func launch_sortie(carrier: Unit, start: Vector2, target: EntityBase, goal: Vector2, damage: float, forced: bool) -> DeckPlane:
	var plane := DeckPlane.new()
	plane.carrier = carrier
	plane.target = target
	plane.position = start
	plane.destination = goal
	plane.damage = damage
	plane.force_fire = forced
	plane.jet = SpriteAtlas.get_unit_hull("transport_heli" if carrier._is_cutter else "wing", carrier.faction)
	plane.update_pose()
	plane.visible = world_ref.allied(carrier.team, 0) or world_ref.fog_of_war.is_world_visible(start)
	planes.append(plane)
	add_child(plane)
	return plane

func sortie_phase(carrier: Unit) -> String:
	var phase := ""
	for plane in planes:
		if plane.carrier != carrier: continue
		if plane.patrol_time > 0.0: return "air_patrol"
		if not plane.returning: return "air_strike"
		phase = "air_return"
	return phase

func has_sortie(carrier: Unit) -> bool:
	return planes.any(func(plane): return plane.carrier == carrier)

func recall_sortie(carrier: Unit) -> void:
	for plane in planes:
		if plane.carrier == carrier: plane.recall()

func remove_sortie(carrier: Unit) -> void:
	for plane in planes.duplicate():
		if plane.carrier == carrier: _remove_plane(plane)

func _remove_plane(plane: DeckPlane) -> void:
	plane.hide()
	plane.queue_free()
	planes.erase(plane)

func hit_plane(plane: DeckPlane, damage: float) -> void:
	plane.hp -= damage
	if plane.hp <= 0.0:
		if plane.carrier._is_cutter: plane.carrier._fire_cd = maxf(plane.carrier._fire_cd, 4.0)
		spawn_explosion(plane.air_position(), 12.0, false, true)
		if plane.visible:
			_fall(plane.position, plane.altitude, plane.jet, plane.heading, 32, 96.0)
		_remove_plane(plane)
	else:
		plane.queue_redraw()

func intercept(defender: EntityBase, weapon: Dictionary) -> bool:
	if not weapon.get("air_only", false): return false
	if not _intercept_one(defender, weapon): return false
	if defender.vet_rank >= 2 and has_interceptables(): _intercept_one(defender, weapon)
	return true

func _intercept_one(defender: EntityBase, weapon: Dictionary) -> bool:
	var w_range: float = float(weapon.range)
	var w_range2 := w_range * w_range
	var dpos := defender.position
	var best := -1
	var best_eta := INF
	for i in _projectiles.size():
		var p := _projectiles[i]
		var pt: String = p["type"]
		if (pt != "salvo" and pt != "v3_missile") or world_ref.allied(p.team, defender.team): continue
		var ground_pos: Vector2 = p.start.lerp(p.end, p.t)
		if dpos.distance_squared_to(ground_pos) > w_range2: continue
		var eta: float = maxf(0.02, p.dur) * (1.0 - p.t)
		if eta < best_eta:
			best = i
			best_eta = eta
	var aircraft: DeckPlane
	for plane in planes:
		if world_ref.allied(plane.carrier.team, defender.team) or dpos.distance_squared_to(plane.position) > w_range2: continue
		plane.track()
		var eta: float = plane.position.distance_to(plane.destination) / plane.weapon_data().speed
		var recovery := aircraft != null and aircraft.returning
		if plane.returning and (best >= 0 or (aircraft != null and not recovery)): continue
		if eta >= best_eta and not (recovery and not plane.returning): continue
		aircraft = plane
		best_eta = eta
	if aircraft == null and best < 0: return false
	var launch := dpos
	if defender is Building:
		defender.aim_defense(aircraft.air_position() if aircraft != null else _projectiles[best].pos)
		launch = defender.visual_muzzle()
	elif defender is Unit and defender.entity_id == "aa_cruiser":
		launch = defender.deck_muzzle(dpos)
		_spawn_burst(launch, 22.0, 0.3, false)
	if aircraft != null:
		spawn_beam(launch, aircraft.air_position(), Color("ffd48a"), 2.0)
		hit_plane(aircraft, weapon.damage * defender.get_damage_mult())
		return true
	var hit: Vector2 = _projectiles[best].pos
	_remove_projectile_at(best)
	spawn_beam(launch, hit, Color("ffd48a"), 2.0)
	spawn_explosion(hit, 12.0, false, true)
	return true

func spawn_beam(from_pos: Vector2, to_pos: Vector2, color: Color, width: float = 3.0) -> void:
	var d: Dictionary = _beam_pool.pop_back() if not _beam_pool.is_empty() else {}
	d["from"] = from_pos
	d["to"] = to_pos
	d["color"] = color
	d["width"] = width
	d["life"] = 0.22
	d["max_life"] = 0.22
	d["is_tesla"] = false
	d["pts"] = _empty_pts
	_beams.append(d)

func spawn_tesla_arc(from_pos: Vector2, to_pos: Vector2, width: float = 2.6) -> void:
	var pts := PackedVector2Array()
	pts.resize(8)
	pts[0] = from_pos
	var perp: Vector2 = (to_pos - from_pos).orthogonal().normalized()
	for i in range(1, 7):
		pts[i] = from_pos.lerp(to_pos, float(i) / 7.0) + perp * randf_range(-14.0, 14.0)
	pts[7] = to_pos
	var d: Dictionary = _beam_pool.pop_back() if not _beam_pool.is_empty() else {}
	d["from"] = from_pos
	d["to"] = to_pos
	d["color"] = Color(0.55, 0.92, 1.0)
	d["width"] = width
	d["life"] = 0.24
	d["max_life"] = 0.24
	d["is_tesla"] = true
	d["pts"] = pts
	_beams.append(d)

func _spawn_burst(pos: Vector2, size: float, duration: float, water: bool, shock := false) -> void:
	var d: Dictionary = _exp_pool.pop_back() if not _exp_pool.is_empty() else {}
	d["pos"] = pos
	d["size"] = size
	d["life"] = duration
	d["max_life"] = duration
	d["water"] = water
	d["shock"] = shock
	_explosions.append(d)

func _over_water(pos: Vector2) -> bool:
	var map: BattleMap = world_ref.battle_map
	return map.get_tile(map.world_to_cell(pos)) in [GameData.TileType.WATER, GameData.TileType.POOL]

func cannon_blast(origin: Vector2, direction: Vector2, heavy: bool) -> void:
	if not _visible_rect().has_point(origin) or _tracks.size() >= 318: return
	var muzzle := origin + direction * (30 if heavy else 24)
	_spawn_burst(muzzle + Vector2.UP * 6, 34 if heavy else 24, 0.16, false)
	for side in [-1, 1]:
		var spread: Vector2 = (direction.orthogonal() * side - direction * 0.4) * (32 if heavy else 22)
		_tracks.append({"pos":muzzle, "dust":spread, "life":0.46, "heavy":false})

func leave_tracks(start: Vector2, end: Vector2, heavy := true) -> void:
	if _tracks.size() >= 320: return
	_tracks.append({"pos":start, "end":end, "offset":start.direction_to(end).orthogonal() * 8.0,
		"heavy":heavy, "life":3.0 if heavy else 0.46})

func transfer_ore(start: Vector2, end: Vector2, gem := false) -> void:
	_transfers.append({"pos":start, "end":end, "gem":gem, "life":Unit.UNLOAD_SECONDS})

func phase_shift(u: Unit, departure: Vector2, arrival: Vector2) -> void:
	if u.cloaked: return
	var sprite := u._hull_sprite
	var size := sprite.texture.get_size() / Vector2(sprite.hframes, sprite.vframes)
	for point: Vector2 in [departure, arrival]:
		if not world_ref.fog_of_war.is_world_visible(point): continue
		_echoes.append({"pos":point, "arrival":point == arrival, "texture":sprite.texture,
			"src":Rect2(Vector2(sprite.frame_coords) * size, size), "dest":sprite.get_rect(),
			"scale":sprite.scale * Vector2(-1 if sprite.flip_h else 1, 1), "life":0.42})

func collapse(site: Building) -> void:
	if _wrecks.size() >= 48: return
	var size := site._visual_size
	_wrecks.append({"pos": site.position + Vector2.DOWN * site.get_pixel_half_size().y,
		"texture":site._sprite.texture, "size":size, "life":12.0})

func _draw_ruins(wreck: Dictionary) -> void:
	var age: float = 12.0 - wreck.life
	var size: Vector2 = wreck.size
	var tex: Texture2D = wreck.texture
	var fade := minf(1.0, wreck.life * 0.5)
	# The roof and facade fall in sections, each landing on the original footprint.
	for i in 6:
		var t := clampf((age - absf(i - 2.5) * 0.065) / 0.54, 0.0, 1.0)
		var drop := t * t
		var width := size.x / 6.0
		var offset := Vector2((i - 2.5) * width * (1.0 + 0.12 * drop), -size.y * (i % 3) * 0.055 * drop)
		var height := size.y * (1.0 - drop * (0.86 + (i % 2) * 0.06))
		_surface.draw_set_transform(wreck.pos + offset, drop * (i - 2.5) * 0.18)
		var src := Rect2(tex.get_width() * i / 6.0, 0, tex.get_width() / 6.0, tex.get_height())
		var color := Color.WHITE.lerp(Color("655449"), t)
		color.a = fade
		_surface.draw_texture_rect_region(tex, Rect2(-width * 0.5, -height, width, height), src, color)
	_surface.draw_set_transform(Vector2.ZERO)

func leave_wreck(u: Unit) -> void:
	if _wrecks.size() >= 48: return
	var sprite := u._hull_sprite
	var size := sprite.texture.get_size() / Vector2(sprite.hframes, sprite.vframes)
	var scale := sprite.scale * Vector2(-1 if sprite.flip_h else 1, 1)
	_wrecks.append({"pos":u.position, "texture":sprite.texture, "src":Rect2(Vector2(sprite.frame_coords) * size, size),
		"scale":scale, "dest":sprite.get_rect(), "infantry":u.is_infantry, "life":2.0 if u.is_infantry else 7.0})

func lose_hull(u: Unit) -> void:
	var sprite := u._hull_sprite
	var width: float = SpriteAtlas.FLEET_WIDTH[u.entity_id]
	if u.is_air:
		_fall(u.position, u.air_altitude, sprite.texture, sprite.frame, width, u.move_speed)
	elif _wrecks.size() < 48:
		_wrecks.append({"pos":u.position, "texture":sprite.texture, "width":width,
			"heading":sprite.frame, "lift":u._sprite_lift, "life":2.6})

func _fall(pos: Vector2, height: float, tex: Texture2D, heading: int, width: float, speed: float) -> void:
	var duration := clampf(sqrt(height / 65.0), 0.55, 1.5)
	var drift := Vector2.from_angle(heading * TAU / SpriteAtlas.HEADINGS) * minf(speed * duration * 0.6, 115)
	var limit: Vector2 = Vector2.ONE * (world_ref.battle_map.side * BattleMap.TS - 1)
	_falling.append({"pos":pos, "end":(pos + drift).clamp(Vector2.ZERO, limit), "height":height,
		"texture":tex, "heading":heading, "width":width, "life":duration, "duration":duration})

func _update_falling(delta: float) -> void:
	for i in range(_falling.size() - 1, -1, -1):
		var plane := _falling[i]
		plane.life -= delta
		if plane.life > 0: continue
		_falling.remove_at(i)
		# Only the visual hull survives the kill. Impact never causes a second hit.
		spawn_explosion(plane.end, clampf(plane.width * 0.55, 17, 53), true)

func _draw_fall(plane: Dictionary) -> void:
	var t: float = 1.0 - plane.life / plane.duration
	var pos: Vector2 = plane.pos.lerp(plane.end, t)
	var center := pos + Vector2.UP * float(plane.height) * (1.0 - t * t)
	var size := Vector2(1.0, 1.0 / RTSCamera.DEPTH) * float(plane.width)
	var src := SpriteAtlas.fleet_frame(plane.heading, plane.texture.get_width() / 8)
	var roll := t * t * (1.1 if plane.end.x >= plane.pos.x else -1.1)
	draw_set_transform(pos, roll)
	draw_texture_rect_region(plane.texture, Rect2(-size * 0.5, size), src, Color(0.03,0.02,0.01,0.25 + t * 0.3))
	draw_set_transform(Vector2.ZERO)
	for j in 7:
		var lag := j * 0.055
		var age := t - lag
		if age < 0: break
		var trail: Vector2 = plane.pos.lerp(plane.end, age) + Vector2.UP * lag * 29.0
		trail.y -= plane.height * (1.0 - age * age)
		var puff := Vector2.ONE * (17 + lag * 76)
		draw_texture_rect_region(NAVAL_FX, Rect2(trail - puff * 0.5, puff), Rect2(640,800,160,160), Color(0.29,0.25,0.23,0.93 - lag * 2))
	draw_set_transform(center, roll)
	draw_texture_rect_region(plane.texture, Rect2(-size * 0.5, size), src, Color.WHITE.lerp(Color("885748"), t))
	draw_set_transform(Vector2.ZERO)
	_draw_frame(self, center, plane.width * 0.5, 24 + int(t * 19) % 9, 0.82)

func _draw_sinking(wreck: Dictionary) -> void:
	var t: float = 1.0 - wreck.life / 2.6
	var depth := smoothstep(0.08, 0.95, t)
	var size := Vector2(1.0, 1.0 / RTSCamera.DEPTH) * float(wreck.width)
	var src := SpriteAtlas.fleet_frame(wreck.heading, wreck.texture.get_width() / 8)
	var top: float = (-size.y * 0.5 - wreck.lift) * (1.0 - depth)
	var fraction := minf(1.0, (size.y * 0.22 - top) / size.y) * (1.0 - smoothstep(0.7, 1.0, t))
	var tilt := cos(wreck.heading * TAU / SpriteAtlas.HEADINGS) * depth * 0.42
	_surface.draw_set_transform(wreck.pos, tilt)
	src.size.y *= fraction
	var color := Color.WHITE.lerp(Color("315462"), depth)
	_surface.draw_texture_rect_region(wreck.texture, Rect2(-size.x * 0.5, top, size.x, size.y * fraction), src, Color(color, 1.0 - depth * depth))
	_surface.draw_set_transform(Vector2.ZERO)
	for i in 3:
		var ripple := fposmod(t * 2.0 + i / 3.0, 1.0)
		_surface.draw_arc(wreck.pos, size.x * (0.15 + ripple * 0.6), 0, TAU, 36, Color(0.7,0.95,1,(1.0 - ripple) * (1.0 - t) * 0.85), 2.3)

func spawn_explosion(pos: Vector2, radius: float, leave_crater: bool = false, airborne: bool = false) -> void:
	AudioSynth.play_at(world_ref, "explosion", pos, -4.0 if radius < 28.0 else 0.0)
	if airborne:
		_spawn_burst(pos, radius * 2.6, 0.46, false)
		return
	if _over_water(pos):
		_spawn_burst(pos, clampf(radius * 2.75, 32.0, 106.0), 0.92, true)
		return
	_spawn_burst(pos, radius * 2.6, 0.48, false, radius >= 18)
	if leave_crater:
		_craters.append({
			"pos": pos,
			"radius": clampf(radius * 0.42, 6.0, 38.0),
			"life": 18.0,
		})
		if _craters.size() > 90:
			_craters.pop_front()

func spawn_smoke(pos: Vector2, with_fire := false, building := false) -> void:
	var d: Dictionary = _smoke_pool.pop_back() if not _smoke_pool.is_empty() else {}
	d["pos"] = pos
	d["vel"] = Vector2(randf_range(-8.0, 8.0), randf_range(-24.0, -12.0))
	if building: d["vel"] += Vector2(9, -25)
	d["r"] = randf_range(4.0, 8.0)
	d["frame"] = 2 + posmod(int(pos.x + pos.y), 5)
	d["life"] = 1.6 if building else 0.85
	d["max_life"] = d["life"]
	if building:
		d["tint"] = Color(0.18, 0.16, 0.14, 0.96) if with_fire else Color(0.52, 0.51, 0.49, 0.9)
	else:
		d["tint"] = Color(1.0, 0.45, 0.15, 0.82) if with_fire else Color(0.83, 0.86, 0.89, 0.68)
	_smokes.append(d)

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
	world_ref.log_event(tr("WARNING_NUKE"), target_pos, Color.ORANGE_RED)
	AudioSynth.play("alert", 1.0)
	AudioSynth.play_eva("nuke_launched", true)
	_nukes.append({
		"target": target_pos,
		"timer": 2.2,
		"team": attacker_team,
	})
	spawn_popup(target_pos, tr("WARNING_NUKE"), Color(1.0, 0.25, 0.20))

func spawn_nuke_blast(pos: Vector2, rad: float) -> void:
	var water := _over_water(pos)
	_spawn_burst(pos, rad * 2.6, 1.25, water, true)
	if not water:
		_craters.append({
			"pos": pos,
			"radius": rad * 0.45,
			"life": 45.0,
		})
	AudioSynth.play_at(world_ref, "nuke", pos, 1.5, 0.03, true)
	if world_ref != null and world_ref.camera != null:
		world_ref.camera.add_shake(18.0)

func launch_weather_storm(target_pos: Vector2, attacker_team: int) -> void:
	world_ref.log_event(tr("WARNING_STORM"), target_pos, Color.SKY_BLUE)
	AudioSynth.play("alert", 1.0)
	AudioSynth.play_eva("weather_storm", true)
	_storms.append({
		"center": target_pos,
		"team": attacker_team,
		"duration": 4.0,
		"bolt_timer": 0.15,
	})
	spawn_popup(target_pos, tr("WARNING_STORM"), Color(0.45, 0.85, 1.0))

func _process(delta: float) -> void:
	if not _falling.is_empty(): _update_falling(delta)
	if not planes.is_empty() or not _projectiles.is_empty():
		_update_projectiles(delta)
	if not _fallout.is_empty():
		_update_fallout(delta)
	if not _nukes.is_empty():
		_update_nukes(delta)
	if not _storms.is_empty():
		_update_storms(delta)
	_update_decay_lists(delta)
	var has_active := (
		not _projectiles.is_empty() or not _beams.is_empty() or not _explosions.is_empty()
		or not _smokes.is_empty() or not _popups.is_empty() or not _tracks.is_empty() or not _wrecks.is_empty()
		or not _move_markers.is_empty() or not _nukes.is_empty() or not _storms.is_empty() or not _fallout.is_empty()
		or not _transfers.is_empty() or not _echoes.is_empty() or not _falling.is_empty() or not _craters.is_empty()
	)
	if has_active or _had_visuals:
		_had_visuals = has_active
		_surface.queue_redraw()
		queue_redraw()

func _update_projectiles(delta: float) -> void:
	if not planes.is_empty():
		for plane in planes.duplicate():
			if not plane.is_queued_for_deletion() and plane.advance(delta): _remove_plane(plane)
	for i in range(_projectiles.size() - 1, -1, -1):
		var p: Dictionary = _projectiles[i]
		var pt: String = p["type"]
		var target_ref = p["target"]
		if pt == "torpedo" or pt == "depth_charge":
			if not is_instance_valid(target_ref) or not target_ref.is_alive or target_ref.is_queued_for_deletion() or world_ref.allied(p.team, target_ref.team) or not target_ref.can_be_hit_by(p) or (target_ref is Unit and target_ref.hidden_from(p.team)):
				_remove_projectile_at(i)
				continue
			p.end = target_ref.position
			var speed: float = GameData.UNITS.submarine.weapon.speed if pt == "torpedo" else GameData.UNITS.cutter.depth_charge.speed
			var next: Vector2 = p.pos.move_toward(p.end, speed * delta)
			if not world_ref.battle_map.clear_water_line(p.pos, next, target_ref):
				spawn_explosion(p.pos, 10.0)
				_remove_projectile_at(i)
				continue
			p.start = p.pos
			p.pos = next
			if next == p.end:
				_detonate_projectile(p)
				_remove_projectile_at(i)
			continue
		var is_ballistic := pt == "v3_missile" or pt == "salvo"
		if is_instance_valid(target_ref) and target_ref.is_alive and not is_ballistic:
			p["end"] = target_ref.position
		var next_t: float = float(p["t"]) + delta / maxf(0.02, float(p["dur"]))
		p["t"] = next_t
		var frac: float = clampf(next_t, 0.0, 1.0)
		var base_pos: Vector2 = (p["start"] as Vector2).lerp(p["end"] as Vector2, frac)
		if p.has("deck_offset"):
			base_pos += p.deck_offset * (1.0 - frac)
			if pt == "shell": base_pos.y -= sin(frac * PI) * 9.0
		if is_ballistic:
			p["pos"] = base_pos - Vector2(0.0, sin(frac * PI) * 85.0)
			var tt: float = float(p["trail_timer"]) + delta
			if tt >= 0.04:
				p["trail_timer"] = 0.0
				spawn_smoke(p["pos"], false)
			else:
				p["trail_timer"] = tt
		elif pt == "bomb":
			p["pos"] = base_pos - Vector2(0.0, (1.0 - frac * frac) * 46.0)
		else:
			if is_instance_valid(target_ref) and target_ref is Unit and (target_ref.is_parachuting() or target_ref.is_air):
				base_pos.y -= target_ref.air_altitude * frac
			p["pos"] = base_pos

		if frac >= 1.0:
			_detonate_projectile(p)
			_remove_projectile_at(i)

func _detonate_projectile(p: Dictionary) -> void:
	var hit_pos: Vector2 = p["end"]
	var dmg: float = float(p["damage"])
	var dmg_type: String = str(p["damage_type"])
	var splash: float = float(p["splash"])
	var atk_team: int = int(p["team"])
	var proj_type: String = str(p["type"])
	var rank: int = p.get("rank", 0)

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

	var size_mult := 1.0 + rank * 0.18
	if proj_type == "v3_missile" or proj_type == "bomb" or proj_type == "salvo":
		spawn_explosion(hit_pos, (52.0 if proj_type == "bomb" else 48.0) * size_mult, true)
	elif proj_type == "rocket" or proj_type == "torpedo" or proj_type == "depth_charge" or proj_type == "flak":
		spawn_explosion(p.pos, 20.0 * size_mult, false, p.air_only or (is_instance_valid(p.target) and p.target is Unit and p.target.is_air))
	elif proj_type == "shell" or proj_type == "dual_shell":
		spawn_explosion(p.pos, (22.0 if proj_type == "dual_shell" else 18.0) * size_mult, true)
	else:
		_spawn_burst(hit_pos, 16.0 * size_mult, 0.17, false)

func _update_nukes(delta: float) -> void:
	for i in range(_nukes.size() - 1, -1, -1):
		var n: Dictionary = _nukes[i]
		n["timer"] -= delta
		if float(n["timer"]) <= 0.0:
			var target: Vector2 = n["target"]
			spawn_nuke_blast(target, BLAST_RADIUS)
			if world_ref != null:
				world_ref.apply_area_damage(target, BLAST_RADIUS, 1250.0, "siege", int(n["team"]))
				var zone := {"center": target, "team": n.team, "left": float(FALLOUT_SECONDS)}
				_tick_fallout(zone, -n.timer)
				if zone.left > 0.0: _fallout.append(zone)
			_nukes.remove_at(i)

func _update_fallout(delta: float) -> void:
	for i in range(_fallout.size() - 1, -1, -1):
		_tick_fallout(_fallout[i], delta)
		if _fallout[i].left <= 0.0: _fallout.remove_at(i)

func _tick_fallout(zone: Dictionary, delta: float) -> void:
	var before := ceili(zone.left)
	zone.left = maxf(0.0, zone.left - delta)
	for level in range(before, ceili(zone.left), -1):
		var radius := BLAST_RADIUS * sqrt(float(level) / FALLOUT_SECONDS)
		for u in world_ref.nearby_units(zone.center, radius):
			if not u.is_alive or u.is_air or u._is_air_def or u.is_naval() or world_ref.allied(zone.team, u.team): continue
			if u.position.distance_squared_to(zone.center) <= radius * radius:
				u.take_damage(2.5 * level, "fallout", zone.team)

func _storm_center(s: Dictionary, overshoot := 0.0) -> Vector2:
	var progress: float = 1.0 - (s.duration + overshoot) / 4.0
	return s.center + Vector2(lerpf(-58.0, 58.0, progress), sin(progress * TAU) * 20.0)

func _update_storms(delta: float) -> void:
	for i in range(_storms.size() - 1, -1, -1):
		var s: Dictionary = _storms[i]
		var step := minf(delta, s.duration)
		s.duration -= step
		s.bolt_timer -= step
		while s.bolt_timer <= 0.0:
			var cloud := _storm_center(s, -s.bolt_timer)
			var strike_pos: Vector2
			if s.has("repeat_at"):
				strike_pos = s.repeat_at
				s.erase("repeat_at")
				s.bolt_timer += 0.34
			else:
				var spread := 52.0 if s.duration - s.bolt_timer > 3.2 else 120.0
				strike_pos = cloud + Vector2.from_angle(randf() * TAU) * sqrt(randf()) * spread
				s.repeat_at = strike_pos
				s.bolt_timer += 0.10
			spawn_tesla_arc(cloud + Vector2(randf_range(-40.0, 40.0), -145.0), strike_pos, 4.0)
			spawn_explosion(strike_pos, 36.0, true)
			AudioSynth.play_at(world_ref, "tesla", strike_pos, 0.0, 0.08, true)
			if world_ref != null:
				world_ref.apply_area_damage(strike_pos, 78.0, 290.0, "tesla", int(s["team"]))
		if float(s["duration"]) <= 0.0:
			_storms.remove_at(i)

static func _decay_simple(list: Array[Dictionary], delta: float, pool: Variant = null, clear_pts := false) -> void:
	var i := list.size() - 1
	var has_pool := pool != null
	while i >= 0:
		var item := list[i]
		var left: float = float(item["life"]) - delta
		if left <= 0.0:
			var last := list.size() - 1
			if i != last:
				list[i] = list[last]
			list.pop_back()
			if has_pool and pool.size() < MAX_POOL:
				if clear_pts:
					item["pts"] = _empty_pts
				pool.append(item)
		else:
			item["life"] = left
		i -= 1

func _update_decay_lists(delta: float) -> void:
	if not _beams.is_empty(): _decay_simple(_beams, delta, _beam_pool, true)
	if not _explosions.is_empty(): _decay_simple(_explosions, delta, _exp_pool)
	if not _craters.is_empty(): _decay_simple(_craters, delta)
	if not _tracks.is_empty(): _decay_simple(_tracks, delta)
	if not _transfers.is_empty(): _decay_simple(_transfers, delta)
	if not _echoes.is_empty(): _decay_simple(_echoes, delta)
	if not _wrecks.is_empty(): _decay_simple(_wrecks, delta)
	if not _move_markers.is_empty(): _decay_simple(_move_markers, delta)
	if not _smokes.is_empty():
		var i := _smokes.size() - 1
		while i >= 0:
			var sm := _smokes[i]
			var left: float = float(sm["life"]) - delta
			if left <= 0.0:
				var last := _smokes.size() - 1
				if i != last: _smokes[i] = _smokes[last]
				_smokes.pop_back()
				if _smoke_pool.size() < MAX_POOL:
					_smoke_pool.append(sm)
			else:
				sm["life"] = left
				sm["pos"] = (sm["pos"] as Vector2) + (sm["vel"] as Vector2) * delta
				sm["r"] = float(sm["r"]) + delta * 6.0
			i -= 1
	if not _popups.is_empty():
		var i := _popups.size() - 1
		var rise := Vector2(0.0, -18.0) * delta
		while i >= 0:
			var pop := _popups[i]
			var left: float = float(pop["life"]) - delta
			if left <= 0.0:
				var last := _popups.size() - 1
				if i != last: _popups[i] = _popups[last]
				_popups.pop_back()
			else:
				pop["life"] = left
				pop["pos"] = (pop["pos"] as Vector2) + rise
			i -= 1

# The waterline sits at y=104 in each 160-pixel frame. Compensate for camera foreshortening.
func _draw_frame(layer: Node2D, pos: Vector2, width: float, frame: int, alpha: float) -> void:
	var size := Vector2(width, width / RTSCamera.DEPTH)
	var source := Rect2(Vector2(frame % 8, frame / 8) * 160.0, Vector2(160, 160))
	layer.draw_texture_rect_region(NAVAL_FX, Rect2(pos - size * Vector2(0.5, 0.65), size), source, Color(1, 1, 1, alpha))

func _draw_ordnance(pos: Vector2, angle: float, width: float, bomb: bool) -> void:
	draw_set_transform(pos, angle)
	var source := Rect2(1120 if bomb else 0, 800, 160, 160)
	draw_texture_rect_region(NAVAL_FX, Rect2(-Vector2.ONE * width * 0.5, Vector2.ONE * width), source)
	draw_set_transform(Vector2.ZERO)

func _visible_rect(margin: float = 220.0) -> Rect2:
	if world_ref == null or world_ref.camera == null:
		return Rect2(Vector2(-margin, -margin), Vector2.ONE * BattleMap.LARGE * BattleMap.TS + Vector2(margin * 2.0, margin * 2.0))
	var cam: Camera2D = world_ref.camera
	var half := (get_viewport_rect().size / cam.zoom) * 0.5 + Vector2(margin, margin)
	return Rect2(cam.position + cam.offset - half, half * 2.0)

func _draw_surface() -> void:
	var vis := _visible_rect(220.0)
	for zone in _fallout:
		if not vis.has_point(zone.center): continue
		var strength: float = zone.left / FALLOUT_SECONDS
		var radius := BLAST_RADIUS * sqrt(strength)
		_surface.draw_circle(zone.center, radius, Color(0.57, 0.94, 0.14, 0.24 * strength))
		_surface.draw_arc(zone.center, radius, 0, TAU, 64, Color(0.76, 1, 0.2, 0.75 * sqrt(strength)), 2.0)
		for i in 32:
			var offset := Vector2.from_angle(i * 2.4) * radius * sqrt(i / 32.0)
			var rise := fposmod(zone.left + i * 0.31, 1.0)
			_surface.draw_circle(zone.center + offset + Vector2.UP * 18 * (1 - rise), 2.5, Color(0.8, 1, 0.28, rise * strength))
	for c in _craters:
		if not vis.has_point(c.pos): continue
		var alpha := smoothstep(0.0, 5.0, c.life)
		var size := Vector2.ONE * float(c.radius) * 3.2
		_surface.draw_texture_rect(_crater_tex, Rect2(c.pos - size * 0.5, size), false, Color(Color.WHITE, alpha))
	for mark in _tracks:
		if not vis.has_point(mark.pos): continue
		var age: float = (3.0 if mark.heavy else 0.46) - mark.life
		if age < 0.46:
			var t := age / 0.46
			var size := Vector2.ONE * (13 + 21 * t)
			var center: Vector2 = mark.pos + Vector2(2, -7) * t
			if mark.has("dust"):
				center += mark.dust * (1.0 - (1.0 - t) * (1.0 - t))
				size *= 1.55
			_surface.draw_texture_rect_region(NAVAL_FX, Rect2(center - size * 0.5, size), Rect2(640,800,160,160), Color(0.82,0.69,0.47,0.58 * (1 - t)))
		if not mark.heavy: continue
		var tint := Color(0.10, 0.07, 0.04, mark.life * 0.075)
		_surface.draw_line(mark.pos + mark.offset, mark.end + mark.offset, tint, 4.0)
		_surface.draw_line(mark.pos - mark.offset, mark.end - mark.offset, tint, 4.0)
	for wreck in _wrecks:
		if not vis.has_point(wreck.pos): continue
		if wreck.has("heading"):
			_draw_sinking(wreck)
			continue
		if wreck.has("size"):
			_draw_ruins(wreck)
			continue
		var angle := smoothstep(0.0, 0.22, 2.0 - wreck.life) * 1.5 if wreck.infantry else 0.0
		_surface.draw_set_transform(wreck.pos, angle, wreck.scale)
		_surface.draw_texture_rect_region(wreck.texture, wreck.dest, wreck.src, Color(0.38, 0.30, 0.25, minf(1, wreck.life)))
		_surface.draw_set_transform(Vector2.ZERO)
	for e in _explosions:
		if e.water and vis.has_point(e.pos):
			var frac: float = 1.0 - e.life / e.max_life
			_draw_frame(_surface, e.pos, e.size, int(frac * 24), 1.0 - smoothstep(0.46, 1.0, frac))
	for p in _projectiles:
		if (p.type == "torpedo" or p.type == "depth_charge") and vis.has_point(p.pos):
			_surface.draw_set_transform(p.pos, (p.start as Vector2).angle_to_point(p.end))
			var width := 54.0 if p.type == "torpedo" else 35.0
			_surface.draw_texture_rect_region(NAVAL_FX, Rect2(-Vector2.ONE * width * 0.5, Vector2.ONE * width), Rect2(160, 800, 160, 160))
			_surface.draw_set_transform(Vector2.ZERO)

func _draw() -> void:
	var vis := _visible_rect(220.0)
	for packet in _transfers:
		if not vis.has_point(packet.pos): continue
		var color := Color("dc88ff") if packet.gem else Color("ffc340")
		for i in 7:
			var t: float = (1.0 - packet.life / Unit.UNLOAD_SECONDS) * 1.5 - i * 0.08
			if t < 0 or t > 1: continue
			var spray := Vector2(sin(i * 5.0) * 10, -12 - i * 1.7)
			var p: Vector2 = packet.pos.lerp(packet.end, t) + spray * (4 * t * (1 - t))
			draw_circle(p, 2.4, color.darkened(0.48))
			draw_circle(p - Vector2(0.5,0.7), 1.6, color)
			draw_circle(p - Vector2(1,1), 0.8, Color.WHITE)
	for echo in _echoes:
		if not vis.has_point(echo.pos): continue
		var alpha: float = echo.life / 0.42
		var spread := alpha if echo.arrival else 1.0 - alpha
		draw_arc(echo.pos, 6 + 24 * spread, 0, TAU, 28, Color(0.45,1,1,alpha), 1.6)
		for i in 3:
			draw_set_transform(echo.pos + Vector2.UP * spread * (i + 1) * 7, 0, echo.scale)
			draw_texture_rect_region(echo.texture, echo.dest, echo.src, Color(0.31,1.65,2.2,alpha * 0.55))
		draw_set_transform(Vector2.ZERO)
	for plane in _falling:
		if vis.has_point(plane.pos): _draw_fall(plane)

	for m in _move_markers:
		var mpos: Vector2 = m["pos"]
		if not vis.has_point(mpos): continue
		var t: float = 1.0 - float(m["life"]) / float(m["max_life"])
		var col: Color = Color(1.0, 0.25, 0.20, 1.0 - t) if bool(m["attack"]) else Color(0.25, 1.0, 0.40, 1.0 - t)
		draw_arc(mpos, lerpf(16.0, 3.0, t), 0.0, TAU, 16, col, 2.0)

	for sm in _smokes:
		var spos: Vector2 = sm["pos"]
		if not vis.has_point(spos): continue
		var a: float = clampf(float(sm["life"]) / float(sm["max_life"]), 0.0, 1.0)
		var tint: Color = sm.tint
		tint.a *= a
		var source := Rect2(Vector2(sm.frame, 5) * 160, Vector2(160, 160))
		var size := Vector2(3.5, 3.5 / RTSCamera.DEPTH) * float(sm.r)
		draw_texture_rect_region(NAVAL_FX, Rect2(spos - size * 0.5, size), source, tint)

	for p in _projectiles:
		var pt: String = str(p["type"])
		if pt == "torpedo" or pt == "depth_charge": continue
		var pos: Vector2 = p["pos"]
		if not vis.has_point(pos): continue
		var dir: Vector2 = ((p["end"] as Vector2) - (p["start"] as Vector2)).normalized()
		var rank: int = p.get("rank", 0)
		if rank > 0:
			draw_line(pos - dir * (8 + 5 * rank), pos, TRACERS[rank], 1.5 + rank)
		if pt == "flak":
			draw_line(pos - dir * 8.0, pos, Color("ffc465"), 2.0)
			draw_circle(pos, 2.0, Color("fffad4"))
		elif pt == "v3_missile" or pt == "salvo" or pt == "rocket":
			var tangent: Vector2 = p.end - p.start - p.get("deck_offset", Vector2.ZERO)
			if pt != "rocket":
				tangent.y -= 85.0 * PI * cos(PI * p.t)
			elif is_instance_valid(p.target) and p.target is Unit and (p.target.is_air or p.target.is_parachuting()):
				tangent.y -= p.target.air_altitude
			var width := 25.0 if pt == "rocket" else 42.0
			_draw_ordnance(pos, tangent.angle(), width, false)
		elif pt == "bomb":
			var tangent: Vector2 = p.end - p.start + Vector2.DOWN * 92.0 * p.t
			_draw_ordnance(pos, tangent.angle(), 23.0, true)
		elif pt == "shell" or pt == "dual_shell":
			draw_line(pos - dir * 5.0, pos + dir * 5.0, Color(1.0, 0.88, 0.40), 2.6)
		else:
			draw_line(pos - dir * 4.0, pos + dir * 4.0, Color(1.0, 0.96, 0.65), 1.6)

	for b in _beams:
		var from_p: Vector2 = b["from"]
		var to_p: Vector2 = b["to"]
		if not vis.has_point(from_p) and not vis.has_point(to_p) and not vis.intersects(Rect2(from_p, to_p - from_p).abs()):
			continue
		var a: float = clampf(float(b["life"]) / float(b["max_life"]), 0.0, 1.0)
		var col: Color = b["color"]
		col.a = a
		if bool(b["is_tesla"]):
			var pts: PackedVector2Array = b["pts"]
			if pts.size() >= 2:
				draw_polyline(pts, Color(0.25, 0.65, 1.0, a * 0.65), float(b["width"]) * 2.2)
				draw_polyline(pts, Color(0.85, 0.98, 1.0, a), float(b["width"]))
		else:
			draw_line(from_p, to_p, Color(col.r, col.g, col.b, a * 0.5), float(b["width"]) * 2.2)
			draw_line(from_p, to_p, Color(1.0, 1.0, 1.0, a), float(b["width"]) * 0.8)

	for e in _explosions:
		var epos: Vector2 = e["pos"]
		if not vis.has_point(epos) and float(e["size"]) <= 200.0: continue
		var frac: float = 1.0 - float(e["life"]) / float(e["max_life"])
		if e.shock and frac < 0.8:
			var wave := frac / 0.8
			var radius: float = e.size * (0.15 + 0.66 * (1.0 - pow(1.0 - wave, 2)))
			var size := Vector2.ONE * radius * (128.0 / 58.0)
			draw_texture_rect(_shock_tex, Rect2(epos - size * 0.5, size), false, Color(Color.WHITE, 1.0 - wave))
		if e.water:
			frac *= 1.85
		if frac < 1.0:
			var center: Vector2 = epos + Vector2.UP * 8.0 if e.water else epos
			var width: float = e.size * 0.85 if e.water else e.size
			_draw_frame(self, center, width, 24 + int(frac * 16), 1.0 - smoothstep(0.32, 1.0, frac))

	for n in _nukes:
		var t: Vector2 = n["target"]
		var rem: float = float(n["timer"])
		var pulse: float = 0.55 + 0.45 * sin(Time.get_ticks_msec() * 0.025)
		draw_arc(t, BLAST_RADIUS, 0.0, TAU, 36, Color(1.0, 0.2, 0.15, pulse * 0.8), 2.5)
		draw_arc(t, 28.0, 0.0, TAU, 18, Color(1.0, 0.85, 0.2, pulse), 2.0)
		var drop_y: float = -rem * 320.0
		_draw_ordnance(t + Vector2(0, drop_y - 14), PI * 0.5, 53.0, false)

	for s in _storms:
		var c := _storm_center(s)
		draw_circle(c, 120.0, Color(0.06, 0.09, 0.18, 0.32))
		draw_set_transform(c + Vector2.UP * 145, 0, Vector2(1.0, 0.54))
		for i in 9:
			var puff := Vector2((i - 4) * 26.0, sin(i * 2.5 + s.duration * 2) * 19)
			draw_circle(puff, 48.0 + 8 * cos(i), Color(0.09, 0.13, 0.22, 0.46))
			if s.has("repeat_at"): draw_circle(puff + Vector2.DOWN * 18, 34, Color(0.43, 0.74, 1.0, 0.22))
		draw_set_transform(Vector2.ZERO)

	for pop in _popups:
		var ppos: Vector2 = pop["pos"]
		if not vis.has_point(ppos): continue
		var a: float = clampf(float(pop["life"]) / float(pop["max_life"]), 0.0, 1.0)
		var col: Color = pop["color"]
		col.a = a
		draw_string(UITheme.FONT, ppos + Vector2(-28, 0), str(pop["text"]), HORIZONTAL_ALIGNMENT_CENTER, -1, 13, col)
