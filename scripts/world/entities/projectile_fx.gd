class_name ProjectileFX
extends Node2D
## Handles moving projectiles, carrier sorties, instant beams/lightning, explosions, craters, storms, and floating popups.

const NAVAL_FX := preload("res://art/naval_fx.png")
const TRACERS := [Color("ffce66"), Color("ff863c"), Color("71e6ff")]
const FXRenderer := preload("res://scripts/world/entities/fx_renderer.gd")
enum Fragment { STEEL, CONCRETE, WOOD, BRASS, FLARE, GLASS }
const CASING_SECONDS := 0.46

var world_ref: BattleWorld

const DeckPlane := preload("res://scripts/world/entities/deck_plane.gd")

var planes: Array[DeckPlane] = []
var _projectiles: Array[Dictionary] = []
var _beams: Array[Dictionary] = []
var _explosions: Array[Dictionary] = []
var _mushrooms: Array[Dictionary] = []
const CLOUD_SECONDS := 5.2
const WRECK_SECONDS := 24.0
var _waves := PackedVector4Array([Vector4.ZERO,Vector4.ZERO,Vector4.ZERO,Vector4.ZERO])
var _tracks: Array[Dictionary] = []
var _transfers: Array[Dictionary] = []
var _echoes: Array[Dictionary] = []
var _sparks: Array[Dictionary] = []
var _spark_pool: Array[Dictionary] = []
var _entries: Array[Dictionary] = []
var _wrecks: Array[Dictionary] = []
var _airlifts: Array[Dictionary] = []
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
var _heat := Node2D.new()
var _plumes: Array[Dictionary] = []
var _weather := Node2D.new()
var _scars := Node2D.new()
var _crater_tex: Texture2D
var _shock_tex: Texture2D
var _salvo_count: int = 0
var _interceptables: Array[Dictionary] = []
var _proj_pool: Array[Dictionary] = []
var _exp_pool: Array[Dictionary] = []
var _smoke_pool: Array[Dictionary] = []
var _beam_pool: Array[Dictionary] = []
static var _empty_pts := PackedVector2Array()
const MAX_POOL := 128

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_build_impact_textures()
	_weather.z_as_relative = false
	_weather.z_index = 41
	_weather.draw.connect(func(): FXRenderer.draw_weather(_weather, _sky(), world_ref.elapsed_time))
	add_child(_weather)
	_scars.z_as_relative = false
	_scars.z_index = world_ref.ground_entities.z_index - 2
	_scars.draw.connect(_draw_scars)
	add_child(_scars)
	_surface.z_as_relative = false
	_surface.z_index = world_ref.ground_entities.z_index - 1
	_surface.draw.connect(_draw_surface)
	add_child(_surface)
	var distortion := ShaderMaterial.new()
	distortion.shader = preload("res://art/shaders/muzzle_heat.gdshader")
	_heat.material = distortion
	_heat.draw.connect(_draw_heat)
	add_child(_heat)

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
	_interceptables.clear()
	for p in _projectiles:
		if _is_interceptable_type(str(p["type"])):
			p.ground_pos = p.start.lerp(p.end, p.t)
			_interceptables.append(p)
	_salvo_count = _interceptables.size()

func _reserve_damage(p: Dictionary, sign_value: float) -> void:
	var victim: EntityBase = p.target if is_instance_valid(p.target) else null
	if victim == null or p.get("force_fire", false): return
	var estimate: float = p.damage * GameData.get_damage_multiplier(p.damage_type, victim.armor_type)
	victim.incoming_damage = maxf(0.0, victim.incoming_damage + sign_value * estimate)

func _remove_projectile_at(idx: int) -> void:
	var p := _projectiles[idx]
	_reserve_damage(p, -1.0)
	if _is_interceptable_type(str(p["type"])):
		var ii := _interceptables.find(p)
		if ii >= 0:
			var ilast := _interceptables.size() - 1
			if ii != ilast:
				_interceptables[ii] = _interceptables[ilast]
			_interceptables.pop_back()
		_salvo_count = _interceptables.size()
	var last := _projectiles.size() - 1
	if idx != last:
		_projectiles[idx] = _projectiles[last]
	_projectiles.pop_back()
	if _proj_pool.size() < MAX_POOL:
		p["target"] = null
		p["attacker"] = null
		p.erase("deck_offset")
		p.erase("ground_pos")
		p.erase("interceptor")
		_proj_pool.append(p)

func clear_all() -> void:
	for plane in planes.duplicate(): _remove_plane(plane)
	for shot in _projectiles: _reserve_damage(shot, -1.0)
	_projectiles.clear()
	_interceptables.clear()
	_beams.clear()
	_explosions.clear()
	_mushrooms.clear()
	_set_waves(0)
	_tracks.clear()
	_transfers.clear()
	_echoes.clear()
	_wrecks.clear()
	_sparks.clear()
	_plumes.clear()
	_heat.queue_redraw()
	_spark_pool.clear()
	_entries.clear()
	_falling.clear()
	_airlifts.clear()
	_craters.clear()
	_scars.queue_redraw()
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
	elif attacker_ref is Unit and (attacker_ref.entity_id == "missile_ship" or attacker_ref.entity_id == "aa_cruiser" or (attacker_ref.entity_id in ["cutter", "type055"] and proj_type == "shell")):
		var muzzle: Vector2 = attacker_ref.deck_muzzle(from_pos)
		shot.deck_offset = muzzle - from_pos
		if attacker_ref.visible:
			attacker_ref._recoil = 0.24
			naval_blast(muzzle, muzzle.direction_to(target_pos), attacker_ref.entity_id == "type055")
	elif attacker_ref is Unit and attacker_ref.is_air and proj_type != "bomb":
		shot.deck_offset = Vector2.UP * attacker_ref.air_altitude
	elif attacker_ref is Unit and not attacker_ref._is_naval and proj_type in ["shell", "dual_shell", "bullet", "rocket"]:
		shot.deck_offset = Vector2.UP * attacker_ref.muzzle_height()
		shot.pos += shot.deck_offset
	elif attacker_ref is Building and attacker_ref._has_weapon and attacker_ref.entity_id in Building.Visuals.MOUNTS:
		shot.pos = attacker_ref.visual_muzzle()
		shot.deck_offset = shot.pos - from_pos
	_reserve_damage(shot, 1.0)
	_projectiles.append(shot)
	if _is_interceptable_type(proj_type):
		shot.ground_pos = from_pos
		_interceptables.append(shot)
		_salvo_count = _interceptables.size()

func show_airlift(target: Vector2) -> void:
	_airlifts.append({"pos":target, "life":2.2, "texture":SpriteAtlas.get_unit_hull("y20", "china")})

func launch_sortie(carrier: Unit, start: Vector2, target: EntityBase, goal: Vector2, damage: float, forced: bool) -> DeckPlane:
	var plane := DeckPlane.new()
	plane.carrier = carrier
	plane.target = target
	plane.position = start
	plane.destination = goal
	plane.damage = damage
	plane.force_fire = forced
	plane.stealth = carrier.entity_id == "carrier" and carrier.faction == "china"
	if carrier._is_cutter or carrier.entity_id == "hainan":
		plane.jet = SpriteAtlas.get_unit_hull("z18" if carrier.faction == "china" else "transport_heli", carrier.faction)
		plane.rotor = SpriteAtlas.get_misc("rotor")
	else:
		plane.jet = SpriteAtlas.get_unit_hull("j35" if plane.stealth else "wing", carrier.faction)
	plane.update_pose()
	plane.update_visibility()
	carrier._airborne_count += 1
	if carrier._deck != null: carrier._deck.queue_redraw()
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
	return carrier._airborne_count > 0

func recall_sortie(carrier: Unit) -> void:
	for plane in planes:
		if plane.carrier == carrier: plane.recall()

func remove_sortie(carrier: Unit) -> void:
	for plane in planes.duplicate():
		if plane.carrier == carrier: _remove_plane(plane)

func _remove_plane(plane: DeckPlane) -> void:
	if is_instance_valid(plane.carrier):
		plane.carrier._airborne_count -= 1
		if plane.carrier._deck != null: plane.carrier._deck.queue_redraw()
	plane.hide()
	plane.queue_free()
	planes.erase(plane)

func hit_plane(plane: DeckPlane, damage: float) -> void:
	plane.hp -= damage * GameData.COMBAT_DAMAGE_SCALE
	if plane.hp <= 0.0:
		if plane.carrier._is_cutter: plane.carrier._fire_cd = maxf(plane.carrier._fire_cd, 4.0)
		spawn_explosion(plane.air_position(), 12.0, false, true)
		if plane.visible:
			_fall(plane.position, plane.altitude, plane.jet, plane.heading, SpriteAtlas.DECK_PLANE_WIDTH, 96.0)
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
	var best_shot: Dictionary = {}
	var best_eta := INF
	for p in _interceptables:
		if p.has("interceptor"): continue
		if dpos.distance_squared_to(p.ground_pos) > w_range2 or world_ref.allied(p.team, defender.team): continue
		var eta: float = maxf(0.02, p.dur) * (1.0 - p.t)
		if eta < best_eta:
			best_shot = p
			best_eta = eta
	var aircraft: DeckPlane
	for plane in planes:
		if not plane.interceptor.is_empty(): continue
		if dpos.distance_squared_to(plane.position) > w_range2 or plane.carrier._side == defender._side: continue
		plane.track()
		if plane.hidden_from(defender.team): continue
		var eta: float = plane.position.distance_to(plane.destination) / plane.weapon_data().speed
		var recovery := aircraft != null and aircraft.returning
		if plane.returning and (not best_shot.is_empty() or (aircraft != null and not recovery)): continue
		if eta >= best_eta and not (recovery and not plane.returning): continue
		aircraft = plane
		best_eta = eta
	if aircraft == null and best_shot.is_empty(): return false
	var launch := dpos
	var laser := defender.entity_id == "type055"
	if laser:
		var heading := SpriteAtlas.heading(defender._hull_angle)
		var bow := Vector2.from_angle(heading * TAU / SpriteAtlas.HEADINGS)
		launch += (Vector2.UP * 0.24 - bow * 0.07) * defender._visual_width
	elif defender is Building:
		defender.aim_defense(aircraft.air_position() if aircraft != null else best_shot.pos)
		launch = defender.visual_muzzle()
	elif defender is Unit and defender.entity_id == "aa_cruiser":
		launch = defender.deck_muzzle(dpos)
		_spawn_burst(launch, 22.0, 0.3, false)
	elif defender is Unit and weapon.proj_type == "rocket":
		launch.y -= defender.muzzle_height()
	var hit: Vector2 = aircraft.air_position() if aircraft != null else best_shot.pos
	if laser:
		spawn_beam(launch, hit, Color("39eaff"), 3.5, 0.16)
		_spawn_burst(hit, 10.0, 0.12, false)
	elif weapon.proj_type == "rocket":
		# Keep the interceptor with its target so both leave the simulation together.
		var missile := {"pos":launch, "speed":weapon.speed, "damage":weapon.damage * defender.get_damage_mult(), "trail_timer":0.0}
		if aircraft != null: aircraft.interceptor = missile
		else: best_shot.interceptor = missile
		CombatSystem.play_weapon_audio(world_ref, "rocket", defender, launch)
		return true
	else:
		spawn_beam(launch, hit, Color("ffd48a"), 2.0)
	if aircraft != null:
		hit_plane(aircraft, weapon.damage * defender.get_damage_mult())
		return true
	var proj_idx := _projectiles.find(best_shot)
	if proj_idx >= 0:
		_remove_projectile_at(proj_idx)
	spawn_explosion(hit, 12.0, false, true)
	_spawn_shards(hit, launch.angle_to_point(hit))
	return true

func _advance_interceptor(missile: Dictionary, target: Vector2, delta: float, vis: Rect2) -> bool:
	var from: Vector2 = missile.pos
	missile.pos = from.move_toward(target, missile.speed * delta)
	if missile.pos == target:
		spawn_explosion(target, 12.0, false, true)
		_spawn_shards(target, from.angle_to_point(target))
		return true
	_missile_trail(missile, delta, vis, false)
	return false

func spawn_beam(from_pos: Vector2, to_pos: Vector2, color: Color, width: float = 3.0, duration := 0.22) -> void:
	var d: Dictionary = _beam_pool.pop_back() if not _beam_pool.is_empty() else {}
	d["from"] = from_pos
	d["to"] = to_pos
	d["color"] = color
	d["width"] = width
	d["life"] = duration
	d["max_life"] = duration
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

func cannon_blast(muzzle: Vector2, direction: Vector2, height: float, heavy: bool, breech := Vector2.INF) -> void:
	if not _visible_rect().has_point(muzzle): return
	var tip := muzzle + Vector2.UP * height
	if _plumes.size() < 32:
		_plumes.append({"pos":tip, "axis":direction, "life":0.36, "width":50.0 if heavy else 34.0})
	if breech != Vector2.INF:
		_spawn_shards(breech + Vector2.UP * height, direction.angle(), Fragment.BRASS)
	_spawn_burst(tip, 46 if heavy else 19, 0.24 if heavy else 0.14, false, heavy)
	spawn_smoke(tip + direction * 6.0, false, false, 6.0 if heavy else 4.0, 0.56)
	_smokes.back().vel += direction * 28.0
	if _tracks.size() >= 318: return
	for side in [-1, 1]:
		var spread: Vector2 = (direction.orthogonal() * side - direction * 0.4) * (32 if heavy else 22)
		_tracks.append({"pos":muzzle, "dust":spread, "life":0.46, "heavy":false})

static func wave_radius(e: Dictionary) -> float:
	var t: float = (1.0 - e.life / e.max_life) / 0.8
	return e.size * (0.15 + 0.66 * (1.0 - (1.0 - t) ** 2))

func _set_waves(count: int) -> void:
	var map := world_ref.battle_map
	for mat: ShaderMaterial in [map.material, map.tile_layer.material]:
		mat.set_shader_parameter("wave_count", count)
		if count: mat.set_shader_parameter("waves", _waves)

func _draw_heat() -> void:
	var count := 0
	for e in _explosions:
		if not e.shock or e.life <= 0.2 * e.max_life or e.max_life < 0.48: continue
		var radius := wave_radius(e)
		var fade: float = (e.life / e.max_life - 0.2) / 0.8
		var half := Vector2.ONE * radius * (64.0 / 58.0)
		_heat.draw_texture_rect(_shock_tex, Rect2(e.pos - half, half * 2), false, Color(1,0,0,fade))
		if count < _waves.size():
			_waves[count] = Vector4(e.pos.x, e.pos.y, radius, sqrt(fade))
			count += 1
	_set_waves(count)
	for plume in _plumes:
		var t: float = 1.0 - plume.life / 0.36
		var center: Vector2 = plume.pos + plume.axis * (8 + t * 14) + Vector2.UP * t * 12
		var extent := Vector2.ONE * float(plume.width) * (0.35 + 0.45 * t)
		_heat.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(center - extent, extent * 2), false, Color(1, 1, 1, 1 - t))

func brake_dust(pos: Vector2, axis: Vector2) -> void:
	if _tracks.size() >= 318 or _over_water(pos): return
	for side in [-1, 1]:
		var outward := axis.orthogonal() * float(side)
		_tracks.append({"pos":pos + outward * 8, "dust":outward * 19.0 + axis * 12, "life":0.46, "heavy":false})

func leave_tracks(start: Vector2, end: Vector2, heavy := true) -> void:
	if not _visible_rect().has_point(end): return
	var tile := world_ref.battle_map.get_tile(world_ref.battle_map.world_to_cell(end))
	var snow := tile == GameData.TileType.SNOW or world_ref.battle_map.map_id in ["frostfall", "polar_sound"] and tile == GameData.TileType.GRASS
	var mud := tile == GameData.TileType.MARSH or (tile == GameData.TileType.DIRT and _sky() == world_ref.weather.RAIN)
	var duration := 10.0 if snow else (7.0 if heavy and tile == GameData.TileType.GRASS else (3.0 if heavy else 0.46))
	if _tracks.size() >= 512: _tracks.pop_front()
	_tracks.append({"pos":start, "end":end, "offset":start.direction_to(end).orthogonal() * 8.0,
		"heavy":heavy or snow, "snow":snow, "mud":mud, "life":duration, "duration":duration})

func fallen_tree(pos: Vector2, blast: Vector2) -> void:
	_spawn_shards(pos, blast.direction_to(pos).angle(), Fragment.WOOD)
	if _wrecks.size() >= 48: return
	_wrecks.append({"pos":pos, "branch":blast.direction_to(pos).angle(), "life":9.0})
	spawn_smoke(pos, true, true)

func naval_blast(muzzle: Vector2, axis: Vector2, broadside: bool) -> void:
	if not _visible_rect().has_point(muzzle): return
	_spawn_burst(muzzle, 42.0, 0.19, false)
	if broadside:
		for side in [-1.0, 1.0]:
			var gun := muzzle + axis.orthogonal() * float(side) * 5.0
			_spawn_burst(gun, 29.0, 0.16, false)
			spawn_beam(gun, gun + axis * 22, Color("ffb64b"), 3.5, 0.12)
	for i in 4:
		spawn_smoke(muzzle + axis * (i * 4), false, false, 10.0 - i * 0.7, 1.2 - i * 0.12)
		_smokes.back().vel += axis.rotated((i % 2 - 0.5) * 0.48) * (20.0 + 12.0 * i)

func transfer_ore(start: Vector2, end: Vector2, gem := false) -> void:
	_transfers.append({"pos":start, "end":end, "gem":gem, "life":Unit.UNLOAD_SECONDS})

func phase_shift(u: Unit, departure: Vector2, arrival: Vector2) -> void:
	if u.cloaked: return
	var sprite := u._hull_sprite
	var size := sprite.texture.get_size() / Vector2(sprite.hframes, sprite.vframes)
	for point: Vector2 in [departure, arrival]:
		if not world_ref.fog_of_war.is_world_visible(point): continue
		_echoes.append({"pos":point, "arrival":point == arrival, "texture":sprite.texture,
			"src":sprite.region_rect if sprite.region_enabled else Rect2(Vector2(sprite.frame_coords) * size, size), "dest":sprite.get_rect(),
			"scale":Vector2(-1 if sprite.flip_h else 1, 1) * u._hull_scale, "life":0.42})

func armor_hit(unit: Unit, impact: Vector2, incoming: Vector2) -> void:
	var normal := Vector2.from_angle(unit._hull_angle)
	if absf(incoming.dot(normal)) < 0.71: normal = normal.orthogonal()
	_spawn_shards(impact, incoming.bounce(normal).angle())

func _spawn_shards(impact: Vector2, phase: float, kind := Fragment.STEEL) -> void:
	if _sparks.size() >= MAX_POOL or not world_ref.animation_bounds.has_point(impact): return
	var spark: Dictionary = _spark_pool.pop_back() if not _spark_pool.is_empty() else {}
	spark.pos = impact
	spark.kind = kind
	spark.life = 1.15 if kind == Fragment.FLARE else (CASING_SECONDS if kind == Fragment.BRASS else 0.37)
	spark.phase = phase
	_sparks.append(spark)

func finish_work(unit: Unit, point: Vector2, repair: bool) -> void:
	if not unit.visible or unit.hidden_from(0): return
	var dir := posmod(roundi(unit.position.angle_to_point(point) * 8.0 / TAU), 8)
	_entries.append({"pos":unit.position, "end":point, "texture":unit._hull_sprite.texture,
		"row":dir, "repair":repair, "life":0.84, "spy":unit._is_spy})

func collapse(site: Building) -> void:
	_spawn_shards(site.position, site.position.x, Fragment.CONCRETE)
	if _wrecks.size() >= 48: return
	var size := site._visual_size
	if site.power_delta > 0:
		for i in 4:
			spawn_tesla_arc(site.position - Vector2(0, size.y * 0.38), site.position + Vector2.from_angle(1.52 * i) * size * 0.62)
	_wrecks.append({"pos": site.position + Vector2.DOWN * site.get_pixel_half_size().y,
		"texture":site._sprite.texture, "size":size, "fuel":site.entity_id in ["refinery", "oil"], "life":12.0})

func leave_wreck(u: Unit) -> void:
	if _wrecks.size() >= 48: return
	var sprite := u._hull_sprite
	var size := sprite.texture.get_size() / Vector2(sprite.hframes, sprite.vframes)
	var scale := Vector2(-1 if sprite.flip_h else 1, 1) * u._hull_scale
	var wreck := {"pos":u.position, "texture":sprite.texture, "src":sprite.region_rect if sprite.region_enabled else Rect2(Vector2(sprite.frame_coords) * size, size),
		"scale":scale, "dest":sprite.get_rect(), "infantry":u.is_infantry, "life":2.0 if u.is_infantry else WRECK_SECONDS}
	if u._turret_sprite:
		var gun := u._turret_sprite
		wreck.turret = gun.texture
		wreck.frame = SpriteAtlas.fleet_frame(gun.frame, gun.texture.get_width() / 8)
		wreck.offset = Vector2.from_angle(u._turret_angle + 1.9) * u._visual_width * 0.64
		wreck.width = u._visual_width
	_wrecks.append(wreck)

func lose_hull(u: Unit) -> void:
	var sprite := u._hull_sprite
	var width := u._visual_width
	if u.is_air:
		_fall(u.position, u.air_altitude, sprite.texture, sprite.frame, width, u.move_speed)
	elif _wrecks.size() < 48:
		_spawn_burst(u.position, width * 1.33, 1.65, true)
		_wrecks.append({"pos":u.position, "texture":sprite.texture, "width":width,
			"heading":sprite.frame, "lift":u._sprite_lift, "life":12.6})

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

func _impact(pos: Vector2, strength: float, global_event := false) -> void:
	if not global_event and not world_ref.fog_of_war.is_world_visible(pos): return
	var proximity := 1.0 - smoothstep(90.0, 1250.0, world_ref.camera.position.distance_to(pos))
	if proximity <= 0: return
	var field := _visible_rect(0.0)
	field.size.x -= RTSCamera.SIDEBAR_WIDTH / world_ref.camera.zoom.x
	if global_event or field.has_point(pos):
		world_ref.camera.add_shake(strength * proximity)
	AudioSynth.play_at(world_ref, "rumble", pos, linear_to_db(proximity) - 5, 0.04, global_event)

func _scar(pos: Vector2, radius: float) -> void:
	for mark in _craters:
		if pos.distance_squared_to(mark.pos) > maxf(radius, mark.radius) ** 2: continue
		mark.burn = mini(5, mark.burn + 1)
		mark.radius = maxf(maxf(mark.radius, radius), minf(54.0, mark.radius + radius * 0.18))
		_scars.queue_redraw()
		return
	_craters.append({"pos":pos, "radius":radius, "burn":0})
	if _craters.size() > 192: _craters.pop_front()
	_scars.queue_redraw()

func _draw_scars() -> void:
	for mark in _craters:
		var size := Vector2.ONE * float(mark.radius) * 3.2
		if mark.burn > 0:
			var extent: Vector2 = size * (0.48 + mark.burn * 0.095)
			_scars.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(mark.pos - extent, extent * 2), false, Color(0.07,0.05,0.04,mark.burn * 0.11))
		_scars.draw_texture_rect(_crater_tex, Rect2(mark.pos - size * 0.5, size), false, Color.WHITE.lerp(Color("34271c"), mark.burn * 0.18))

func spawn_explosion(pos: Vector2, radius: float, leave_crater: bool = false, airborne: bool = false) -> void:
	AudioSynth.play_at(world_ref, "explosion", pos, -4.0 if radius < 28.0 else 0.0)
	if radius >= 46.0: _impact(pos, minf(6.0, radius * 0.048))
	if airborne:
		_spawn_burst(pos, radius * 2.6, 0.46, false)
		return
	if radius >= 18: world_ref.unit_layer.field.startle(pos, radius)
	if _over_water(pos):
		_spawn_burst(pos, clampf(radius * 2.75, 32.0, 106.0), 0.92, true)
		return
	_spawn_burst(pos, radius * 2.6, 0.48, false, radius >= 18)
	if radius >= 30 and _visible_rect().has_point(pos):
		for i in 6:
			var axis := Vector2.from_angle(i * TAU / 6 + pos.x)
			if _tracks.size() < 318:
				_tracks.append({"pos":pos + axis * 8, "dust":axis * minf(92, radius * 1.4), "life":0.46, "heavy":false})
	if leave_crater:
		_scar(pos, clampf(radius * 0.42, 6.0, 38.0))

func spawn_smoke(pos: Vector2, with_fire := false, building := false, radius := 0.0, lifetime := 0.85) -> void:
	var d: Dictionary = _smoke_pool.pop_back() if not _smoke_pool.is_empty() else {}
	d["pos"] = pos
	d["vel"] = Vector2(randf_range(-8.0, 8.0), randf_range(-24.0, -12.0))
	d["trail"] = false
	if building: d["vel"] += Vector2(9, -25)
	d["r"] = radius if radius > 0.0 else randf_range(4.0, 8.0)
	d["frame"] = 2 + posmod(int(pos.x + pos.y), 5)
	d["life"] = 1.6 if building else lifetime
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

func spawn_move_marker(pos: Vector2, is_attack := false, patrol := false) -> void:
	_move_markers.append({
		"pos": pos,
		"attack": is_attack,
		"patrol": patrol,
		"life": 0.8 if patrol else 0.45,
		"max_life": 0.8 if patrol else 0.45,
	})

func launch_nuke(target_pos: Vector2, attacker_team: int, id := "nuclear_silo") -> void:
	var warning := tr("WARNING_DF5C" if id == "df5c" else "WARNING_NUKE")
	world_ref.log_milestone(warning, target_pos, Color.ORANGE_RED)
	AudioSynth.play("alert", 1.0)
	AudioSynth.play_eva("nuke_launched", true)
	_nukes.append({
		"target": target_pos,
		"timer": 2.2,
		"team": attacker_team,
	})
	spawn_popup(target_pos, warning, Color(1.0, 0.25, 0.20))

func spawn_nuke_blast(pos: Vector2, rad: float) -> void:
	var water := _over_water(pos)
	_mushrooms.append({"pos":pos,"radius":rad,"life":CLOUD_SECONDS})
	world_ref.unit_layer.field.startle(pos, rad)
	_spawn_burst(pos, rad * 2.6, 1.25, water, true)
	if not water:
		_scar(pos, rad * 0.45)
	AudioSynth.play_at(world_ref, "nuke", pos, 1.5, 0.03, true)
	_impact(pos, 18.0, true)

func launch_weather_storm(target_pos: Vector2, attacker_team: int) -> void:
	world_ref.log_milestone(tr("WARNING_STORM"), target_pos, Color.SKY_BLUE)
	AudioSynth.play("alert", 1.0)
	AudioSynth.play_eva("weather_storm", true)
	_storms.append({
		"center": target_pos,
		"team": attacker_team,
		"duration": 4.0,
		"bolt_timer": 0.15,
	})
	spawn_popup(target_pos, tr("WARNING_STORM"), Color(0.45, 0.85, 1.0))

func _sky() -> int:
	return world_ref.weather.kind if world_ref.weather.enabled else Profile.option("weather", 0)

func _process(delta: float) -> void:
	_weather.visible = _sky() != 0
	if _weather.visible: _weather.queue_redraw()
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
		_sky() == world_ref.weather.NIGHT or
		not _projectiles.is_empty() or not _beams.is_empty() or not _explosions.is_empty() or not _mushrooms.is_empty()
		or not _smokes.is_empty() or not _popups.is_empty() or not _tracks.is_empty() or not _wrecks.is_empty()
		or not _move_markers.is_empty() or not _nukes.is_empty() or not _storms.is_empty() or not _fallout.is_empty()
		or not _airlifts.is_empty() or not _entries.is_empty() or not _sparks.is_empty() or not _transfers.is_empty() or not _echoes.is_empty() or not _falling.is_empty()
	)
	if has_active or _had_visuals:
		_had_visuals = has_active
		_surface.queue_redraw()
		queue_redraw()

func _update_projectiles(delta: float) -> void:
	var vis := _visible_rect()
	if not planes.is_empty():
		for plane in planes.duplicate():
			if not plane.interceptor.is_empty() and _advance_interceptor(plane.interceptor, plane.air_position(), delta, vis):
				hit_plane(plane, plane.interceptor.damage)
				plane.interceptor.clear()
			if not plane.is_queued_for_deletion() and plane.advance(delta): _remove_plane(plane)
	for i in range(_projectiles.size() - 1, -1, -1):
		var p: Dictionary = _projectiles[i]
		var pt: String = p["type"]
		var target_ref = p["target"]
		if p.has("interceptor") and _advance_interceptor(p.interceptor, p.pos, minf(delta, p.dur * (1.0 - p.t)), vis):
			_remove_projectile_at(i)
			continue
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
			if pt == "torpedo" and vis.has_point(next) and _tracks.size() < 512:
				_tracks.append({"pos":p.pos, "end":next, "wake":true, "life":0.48})
			p.start = p.pos
			p.pos = next
			if next == p.end:
				_detonate_projectile(p)
				_remove_projectile_at(i)
			continue
		var is_ballistic := _is_interceptable_type(pt)
		if is_instance_valid(target_ref) and target_ref.is_alive and not is_ballistic:
			p["end"] = target_ref.position
		var next_t: float = float(p["t"]) + delta / maxf(0.02, float(p["dur"]))
		p["t"] = next_t
		var frac: float = clampf(next_t, 0.0, 1.0)
		var base_pos: Vector2 = (p["start"] as Vector2).lerp(p["end"] as Vector2, frac)
		if is_ballistic: p.ground_pos = base_pos
		if p.has("deck_offset"):
			base_pos += p.deck_offset * (1.0 - frac)
			if pt == "shell" or pt == "dual_shell": base_pos.y -= sin(frac * PI) * 9.0
		if is_ballistic:
			p["pos"] = base_pos - Vector2(0.0, sin(frac * PI) * 85.0)
		elif pt == "bomb":
			p["pos"] = base_pos - Vector2(0.0, (1.0 - frac * frac) * 46.0)
		else:
			if is_instance_valid(target_ref) and target_ref is Unit and (target_ref.is_parachuting() or target_ref.is_air):
				base_pos.y -= target_ref.air_altitude * frac
			p["pos"] = base_pos
		if is_ballistic or pt == "rocket":
			if pt == "rocket" and is_instance_valid(target_ref) and target_ref is Unit and target_ref._is_wing and target_ref.is_air and target_ref._evasion <= 0 and target_ref.visible and vis.has_point(target_ref.position) and frac >= 0.32 and frac < 0.85:
				target_ref._evasion = 2.5
				var heading := Vector2.from_angle(target_ref._hull_angle)
				target_ref._break_side = 1.0 if heading.cross(p.pos - target_ref.position) < 0 else -1.0
				_spawn_shards(target_ref.position + target_ref._hull_sprite.position, heading.angle(), Fragment.FLARE)
			_missile_trail(p, delta, vis, is_ballistic)

		if frac >= 1.0:
			_detonate_projectile(p)
			_remove_projectile_at(i)

func _missile_trail(missile: Dictionary, delta: float, vis: Rect2, ballistic: bool) -> void:
	var interval := 0.045 if ballistic else 0.06
	missile.trail_timer += delta
	if missile.trail_timer < interval: return
	missile.trail_timer = fmod(missile.trail_timer, interval)
	if not vis.has_point(missile.pos): return
	var plume: Vector2 = missile.pos
	if missile.has("t"): plume.y -= FXRenderer.rocket_lift(missile) * sin(clampf(missile.t, 0.0, 1.0) * PI)
	spawn_smoke(plume, false, false, 4.0 if ballistic else 2.2, 1.18 if ballistic else 0.72)
	var smoke: Dictionary = _smokes.back()
	smoke.trail = true
	smoke.vel *= 0.26

func _suppress_infantry(center: Vector2, team: int, reach: float) -> void:
	for u: Unit in world_ref.nearby_units(center, reach):
		if not u.is_alive or not u.is_infantry or u.is_air or u.deployed or u.entity_id == "guard_dog" or world_ref.allied(team, u.team): continue
		if u.position.distance_squared_to(center) > reach * reach: continue
		u._prone = 1.45
		if not u.idle_at_post() or not u.orders.is_empty() or u.selected: continue
		var here: Vector2i = u._map.world_to_cell(u.position)
		for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN, Vector2i.ONE, -Vector2i.ONE, Vector2i(-1,1), Vector2i(1,-1)]:
			var cell: Vector2i = here + offset
			if not EntityBase.Logistics.has_space(world_ref, cell, u.radius): continue
			var point: Vector2 = u._map.cell_to_world(cell)
			if point.distance_squared_to(center) < u.position.distance_squared_to(center): continue
			if u._map.in_bounds(cell + offset) and not u._map.is_walkable_tile(cell + offset) and u._map.get_tile(cell + offset) != GameData.TileType.WATER:
				u.order_move(point)
				break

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
		if proj_type in ["v3_missile", "bomb", "salvo", "dual_shell", "shell"]:
			_suppress_infantry(hit_pos, atk_team, splash + 38.0)
		if splash > 1.0 or forced:
			var radius := splash if splash > 1.0 else 18.0
			world_ref.apply_area_damage(hit_pos, radius, dmg, dmg_type, atk_team, atk_ref, p.can_hit_air, forced, p.get("air_only", false))
		elif is_instance_valid(target) and target.is_alive and not world_ref.allied(atk_team, target.team) and target.can_be_hit_by(p):
			target.take_damage(dmg, dmg_type, atk_team, atk_ref)

	var size_mult := (1.0 + rank * 0.18) * clampf(0.82 + sqrt(maxf(0, dmg)) * 0.024, 0.9, 1.35)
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
				strike_pos = cloud + Vector2.from_angle(world_ref.combat_rng.randf() * TAU) * sqrt(world_ref.combat_rng.randf()) * spread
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
	if not _plumes.is_empty() or not _explosions.is_empty(): _heat.queue_redraw()
	if not _plumes.is_empty():
		_decay_simple(_plumes, delta)
	if not _mushrooms.is_empty(): _decay_simple(_mushrooms, delta)
	if not _beams.is_empty(): _decay_simple(_beams, delta, _beam_pool, true)
	if not _explosions.is_empty(): _decay_simple(_explosions, delta, _exp_pool)
	if not _tracks.is_empty(): _decay_simple(_tracks, delta)
	if not _transfers.is_empty(): _decay_simple(_transfers, delta)
	if not _echoes.is_empty(): _decay_simple(_echoes, delta)
	if not _wrecks.is_empty(): _decay_simple(_wrecks, delta)
	if not _airlifts.is_empty(): _decay_simple(_airlifts, delta)
	if not _entries.is_empty(): _decay_simple(_entries, delta)
	if not _sparks.is_empty(): _decay_simple(_sparks, delta, _spark_pool)
	if not _move_markers.is_empty(): _decay_simple(_move_markers, delta / Engine.time_scale)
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
				if sm.trail:
					var gust := sin(world_ref.elapsed_time * 2.4 + sm.pos.y * 0.041 + sm.pos.x * 0.025)
					sm.vel = sm.vel.lerp(Vector2(21 + 12 * gust, 5 + 11 * gust), 1 - exp(-delta * 3))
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
func _visible_rect(margin: float = 220.0) -> Rect2:
	if world_ref == null or world_ref.camera == null:
		return Rect2(Vector2(-margin, -margin), Vector2.ONE * BattleMap.LARGE * BattleMap.TS + Vector2(margin * 2.0, margin * 2.0))
	var cam: Camera2D = world_ref.camera
	var half := (get_viewport_rect().size / cam.zoom) * 0.5 + Vector2(margin, margin)
	return Rect2(cam.position + cam.offset - half, half * 2.0)

func _draw_surface() -> void:
	FXRenderer.draw_surface(self)

func _draw() -> void:
	FXRenderer.draw_overlay(self)
