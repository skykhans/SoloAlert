extends RefCounted
## Stateless unit sprite construction, fleet wake/rotor animation, muzzle projection, and tactical _draw rendering.

const EXIT_DURATION := 0.58
const SHIP_LIFT := 0.145
const SPY_MASK: PackedVector2Array = [
	Vector2(-6, -3), Vector2(0, -2), Vector2(6, -3), Vector2(5, 2),
	Vector2(2, 3), Vector2(0, 1), Vector2(-2, 3), Vector2(-5, 2)
]

static func build_sprites(u: Unit, world: Node) -> void:
	var black_eagle: bool = u.entity_id == "wing" and world.team_state[u.team].country == "韩国"
	u._hull_sprite = u._battle_sprite(SpriteAtlas.get_unit_hull(u.entity_id, u.faction, black_eagle))
	var lift := 0.0
	if u._is_fleet:
		u._visual_width = SpriteAtlas.FLEET_WIDTH[u.entity_id]
		u._hull_sprite.hframes = 8
		u._hull_sprite.vframes = 4
		if u._is_naval:
			if not u._is_submerged: lift = SHIP_LIFT * RTSCamera.DEPTH
			u._wake = Polygon2D.new()
			u._wake.polygon = PackedVector2Array([Vector2(-1.5,-0.56),Vector2(0.5,-0.56),Vector2(0.5,0.56),Vector2(-1.5,0.56)])
			u._wake.scale = Vector2.ONE * u._visual_width
			u._wake.material = SpriteAtlas.wake_material
			var beam := 0.21 if u._is_ferry else (0.183 if u._aw_is_air_strike else 0.136)
			u._wake.color = Color(0, beam, 0.5, 0.28 if u._is_submerged else 1.0)
			u.add_child(u._wake)
		else:
			u._hull_sprite.position.y = -u.air_altitude
			if u._is_wing: u.z_index = 1
	elif u.entity_id in SpriteAtlas.TRUCK_WIDTH and u.faction != "china":
		u._hull_sprite.hframes = SpriteAtlas.TRUCK_FRAMES
		face_sprite(u._hull_sprite, u._hull_angle)
		u._visual_width = SpriteAtlas.TRUCK_WIDTH[u.entity_id]
		lift = 0.18
	elif u.entity_id in SpriteAtlas.GROUND_WIDTH or u.entity_id in SpriteAtlas.TRUCK_WIDTH:
		u._hull_sprite.hframes = 8
		u._hull_sprite.vframes = 4
		var truck := u.entity_id in SpriteAtlas.TRUCK_WIDTH
		u._visual_width = SpriteAtlas.TRUCK_WIDTH[u.entity_id] if truck else SpriteAtlas.GROUND_WIDTH[u.entity_id]
		lift = 0.14 if truck else 0.085
	elif u.is_infantry:
		if u.entity_id in SpriteAtlas.GROUND_CREW or u.entity_id in SpriteAtlas.PLA_CREW:
			u._hull_sprite.hframes = SpriteAtlas.POSES
			u._hull_sprite.vframes = 8
		u._visual_width = SpriteAtlas.DOG_WIDTH if u.entity_id == "guard_dog" else SpriteAtlas.INFANTRY_WIDTH
		lift = 0.30
	var pixels := u._hull_sprite.texture.get_height() / u._hull_sprite.vframes
	var size := Vector2(u._visual_width, u._visual_width / RTSCamera.DEPTH)
	u._sprite_lift = size.y * lift
	u._hull_sprite.offset.y = -pixels * lift
	u._hull_scale = u._visual_width / pixels
	u._hull_sprite.scale = size / pixels
	if not u.is_infantry and not u._is_drone and not u._is_fleet:
		u._hull_sprite.material = SpriteAtlas.drive_materials[SpriteAtlas.DRIVE_FRAMES if u._wheels else 0]
	u.add_child(u._hull_sprite)
	if u.is_batched_aircraft() and u.is_air:
		# Keep the sprite transform and alpha mask for pixel picking.
		u._hull_sprite.self_modulate.a = 0.0
	if u.entity_id == "carrier":
		u._deck = Node2D.new()
		u._deck_count = u.def_data.squad_size
		u._deck.draw.connect(draw_deck.bind(u))
		u.add_child(u._deck)
	if u.entity_id == "transport_heli":
		u._rotor = Node2D.new()
		u._rotor.draw.connect(u._draw_rotor)
		u.add_child(u._rotor)

	if u.has_turret:
		u._turret_sprite = u._battle_sprite(SpriteAtlas.get_unit_turret(u.entity_id, u.faction))
		u._turret_sprite.hframes = 8
		u._turret_sprite.vframes = 4
		var gun_height := u._turret_sprite.texture.get_height() / u._turret_sprite.vframes
		u._turret_sprite.scale = size / gun_height
		if u.entity_id == "cutter":
			u._turret_sprite.scale *= 0.52
		else:
			u._turret_sprite.position.y = -u._sprite_lift - size.y * 0.085
		u._turret_rest = u._turret_sprite.position
		u.add_child(u._turret_sprite)

	if u.can_cloak:
		u._disguise_sprite = Sprite2D.new()
		u._disguise_sprite.texture = SpriteAtlas.get_misc("mirage_tree")
		u._disguise_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		u._disguise_sprite.position.y = -SpriteAtlas.TREE_LIFT
		u._disguise_sprite.visible = false
		u.add_child(u._disguise_sprite)

static func face_sprite(sprite: Sprite2D, angle: float) -> void:
	if sprite.region_enabled: return
	if sprite.hframes == 8:
		sprite.frame = SpriteAtlas.heading(angle)
		return
	if sprite.hframes == SpriteAtlas.POSES:
		sprite.frame_coords = Vector2i(sprite.frame_coords.x, posmod(roundi(angle * 8.0 / TAU), 8))
		return
	sprite.flip_h = cos(angle) < 0
	if sprite.hframes == SpriteAtlas.TRUCK_FRAMES:
		sprite.frame = roundi(acos(-sin(angle)) * (SpriteAtlas.TRUCK_FRAMES - 1) / PI)
		if sprite.frame == 0 or sprite.frame == SpriteAtlas.TRUCK_FRAMES - 1: sprite.flip_h = false

static func draw_deck(u: Unit) -> void:
	var jet := SpriteAtlas.get_unit_hull("j35" if u.faction == "china" else "wing", u.faction)
	var heading := SpriteAtlas.heading(u._hull_angle)
	var bow := Vector2.from_angle(heading * TAU / SpriteAtlas.HEADINGS)
	var frame := SpriteAtlas.fleet_frame(heading, jet.get_width() / 8)
	var span := u._visual_width * 0.11
	var size := Vector2(span, span / RTSCamera.DEPTH)
	for i in u._deck_count:
		var spot := (bow * (i * 0.125 - 0.21) + bow.orthogonal() * 0.03) * u._visual_width
		if u.faction == "china":
			spot = (bow * (0.10 + (i % 2) * 0.15) + bow.orthogonal() * (0.085 * (i / 2) - 0.025)) * u._visual_width
		u._deck.draw_texture_rect_region(jet, Rect2(spot - size * 0.5, size), frame)
		u._deck.draw_circle(spot - bow * span * 0.5, 1.4, Color("73ffbf") if u._deck_ready else Color("ffac44"))

static func draw_rotor(rotor: Node2D) -> void:
	var radius: float = SpriteAtlas.FLEET_WIDTH.transport_heli * 0.36
	rotor.draw_circle(Vector2.ZERO, radius - 1, Color("c5deef25"))
	rotor.draw_texture_rect(SpriteAtlas.get_misc("rotor"), Rect2(-radius, -radius, radius * 2, radius * 2), false)

# The orthographic renders span 12 model units. Use the rendered heading, including the independent gun mount.
static func gun_mount(u: Unit, bow: Vector2) -> Vector2:
	return bow * (SpriteAtlas.FLEET_WIDTH.cutter * 2.36 / 12.0) - Vector2(0, u._sprite_lift * 1.25)

static func deck_muzzle(u: Unit, origin: Vector2) -> Vector2:
	var bow := Vector2.from_angle(SpriteAtlas.heading(u._hull_angle) * TAU / SpriteAtlas.HEADINGS)
	if u._is_cutter:
		var barrel := Vector2.from_angle(SpriteAtlas.heading(u._turret_angle) * TAU / SpriteAtlas.HEADINGS)
		return u.position + gun_mount(u, bow) + (barrel * 5.41 + Vector2.UP * 1.62) * (SpriteAtlas.FLEET_WIDTH.cutter * 0.52 / 12.0)
	if u.entity_id == "type055":
		return u.position + (bow * 0.36 + Vector2.UP * 0.16) * u._visual_width
	if u.entity_id == "missile_ship":
		var side := signf((origin - u.position).dot(bow.orthogonal()))
		return u.position + (bow * 3.12 + bow.orthogonal() * side * 0.73 + Vector2.UP * 3.9) * (SpriteAtlas.FLEET_WIDTH.missile_ship / 12.0)
	return u.position + (bow * 2.54 + Vector2.UP * 2.45) * (u._visual_width / 12.0)

static func tilt_hull(u: Unit, angle: float) -> void:
	if u._tilt == angle: return
	u._tilt = angle
	u._hull_sprite.transform = RTSCamera.sprite_transform(u._hull_sprite.position, angle).scaled_local(Vector2.ONE * u._hull_scale)

static func update_fleet(u: Unit, delta: float, moved: bool) -> void:
	var frame := SpriteAtlas.heading(u._hull_angle)
	var heading := frame * TAU / SpriteAtlas.HEADINGS
	var frame_changed := frame != u._last_hull_frame
	if frame_changed:
		u._last_hull_frame = frame
		if u._hull_sprite.frame != frame:
			u._hull_sprite.frame = frame
			u.queue_redraw()
	var yaw := angle_difference(u._bank_heading, u._hull_angle)
	u._bank_heading = u._hull_angle
	var roll := clampf(yaw / maxf(0.001, delta), -2.0, 2.0) if moved or u.returning else 0.0
	var time: float = u.world_ref.elapsed_time + float(u.get_instance_id() % 17)
	if u._wake != null:
		var wave := sin(time * 1.65)
		var breach := 0.0 if u._is_submerged else 1.0 - smoothstep(0.1, 0.58, u.get_hp_ratio())
		tilt_hull(u, lerpf(u._tilt, wave * 0.012 - roll * 0.032 + breach * 0.105, 1.0 - exp(-delta * 4.5)))
		u._hull_sprite.position = Vector2(0, wave * 0.85)
		if breach > 0.0 and u.visible and u.world_ref.animation_bounds.has_point(u.position):
			u._air_fx_wait -= delta
			if u._air_fx_wait <= 0:
				u._air_fx_wait = lerpf(0.55, 0.16, breach)
				u._fx.spawn_smoke(damage_point(u), breach > 0.6, true, 6.0 + breach * 4.0)
		u._recoil = maxf(0, u._recoil - delta)
		u._hull_sprite.position -= Vector2.from_angle(u._turret_angle) * (u._recoil * 5)
		if u._deck != null:
			u._deck.position = u._hull_sprite.position + Vector2.UP * u._sprite_lift
			var ready: bool = u._fire_cd <= 0.0 and u._deck_count == u.def_data.squad_size
			if frame_changed or ready != u._deck_ready:
				u._deck_ready = ready
				u._deck.queue_redraw()
		if u._is_cutter:
			u._turret_sprite.position = u._hull_sprite.transform * (gun_mount(u, Vector2.from_angle(heading)) * Vector2(1, RTSCamera.DEPTH) / u._hull_scale)
			u._turret_sprite.position -= Vector2.from_angle(u._turret_angle) * (u._recoil * 18)
		if moved or u._wake.color.r > 0.0:
			# Store recent yaw in blue so the foam astern lags behind a turn.
			var flow := u._wake.color
			var turn := angle_difference(u._wake.rotation, u._hull_angle)
			flow.b = 0.5 + clampf((flow.b - 0.5) * exp(-delta * 3.6) + turn * flow.r * 0.55, -0.5, 0.5)
			flow.r = move_toward(flow.r, 1.0 if moved else 0.0, delta * 2.8)
			u._wake.color = flow
		if u._wake.rotation != u._hull_angle:
			u._wake.rotation = u._hull_angle
		if u._is_ferry:
			u._wake.visible = u.world_ref.battle_map.get_tile(u.world_ref.battle_map.world_to_cell(u.position)) == GameData.TileType.WATER
		if u._is_submerged:
			var sub_state := 1 if (u._fire_cd <= 0.0 and u.sonar_mark <= 0.0) else 0
			if sub_state != u._last_sub_alpha:
				if u._last_sub_alpha >= 0 and u.visible and u.world_ref.animation_bounds.has_point(u.position):
					u._fx._spawn_burst(u.position, 52, 0.76, true, true)
				u._last_sub_alpha = sub_state
				u._hull_sprite.self_modulate = Color("c1e3f9da") if sub_state == 1 else Color.WHITE
	else:
		if u._is_wing:
			if moved and u.visible and u.world_ref.animation_bounds.has_point(u.position): u.queue_redraw()
			var distance := u.position.distance_to(u.world_ref.camera.position)
			if distance > 510 or not u.is_air: u._flyby = false
			elif not u._flyby and moved and u.visible and distance < 250 and u.air_altitude > 22:
				u._flyby = true
				AudioSynth.play_at(u.world_ref, "flyby", u.position, -3)
				AudioSynth.play_at(u.world_ref, "boom", u.position, -7)
		var dive := 0.0
		if u._is_wing and u.is_air and not u.returning and is_instance_valid(u.target_entity):
			dive = 1.0 - smoothstep(u._aw_range, u._aw_range + 120.0, u.position.distance_to(u.target_entity.position))
		var critical := u.is_air and u.hp < u.max_hp * 0.28
		if critical: dive = maxf(dive, 0.5 + 0.36 * sin(time * 5.0))
		var dodge := 0.0
		if u._evasion > 0:
			u._evasion = maxf(0.0, u._evasion - delta)
			if u.is_air: dodge = u._break_side * sin(PI * clampf((2.5 - u._evasion) / 0.9, 0, 1))
		var turning := u._is_wing and u.air_altitude > 22 and (absf(roll) > 0.85 or absf(dodge) > 0.4)
		var downwash := u._rotor != null and u.air_altitude <= 22
		u._air_fx_wait = maxf(0.0, u._air_fx_wait - delta)
		if u._air_fx_wait == 0.0 and (critical or turning or downwash) and u.visible and u.is_air and u.world_ref.animation_bounds.has_point(u.position):
			u._air_fx_wait = 0.1 if critical or turning else 0.2
			var axis := Vector2.from_angle(heading)
			var center := u.position + u._hull_sprite.position
			if critical:
				u._fx.spawn_smoke(center - axis * u._visual_width * 0.29, true, true, 8.0)
			if turning:
				for side in [-1.0, 1.0]:
					var tip: Vector2 = center + axis.orthogonal() * side * u._visual_width * 0.32
					u._fx.spawn_beam(tip - axis * u.move_speed * 0.1, tip, Color("ebf8ff"), 1.25, 0.32)
			if downwash: u._fx.brake_dust(u.position, axis)
		var pitch := (dive * 0.12 - (0.10 if u.is_air and u.air_altitude < 22 and not u.returning else 0.0)) * cos(heading)
		tilt_hull(u, lerpf(u._tilt, pitch - roll * 0.095 + dodge * 0.36, 1.0 - exp(-delta * 6.0)))
		var altitude := u.air_altitude * (1.0 - dive * 0.46)
		var offset := Vector2.from_angle(heading).orthogonal() * dodge * 13.0
		offset.y -= altitude + absf(dodge) * 8.0
		if u._hull_sprite.position != offset:
			u._hull_sprite.position = u._hull_sprite.position.move_toward(offset, 66.0 * delta)
			u.queue_redraw()
		if u._rotor != null:
			u._rotor.position = u._hull_sprite.position + (Vector2.from_angle(heading) * 0.028 + Vector2.UP * 0.132) * u._visual_width
			u._rotor.rotation += delta * 23.0

static func damage_point(u: Unit) -> Vector2:
	return u.position + u._hull_sprite.position + Vector2.UP * u._sprite_lift - Vector2.from_angle(u._hull_angle) * u._visual_width * 0.18

static func in_cover(u: Unit) -> bool:
	if u.deployed: return true
	var front := Vector2.from_angle(u._hull_angle)
	for angle in [-0.85, 0.85]:
		var cell := u._map.world_to_cell(u.position + front.rotated(angle) * BattleMap.TS)
		if u._map.in_bounds(cell) and (u._map.building_occ[cell.y * u._map.side + cell.x] != 0 or u._map.get_tile(cell) in [GameData.TileType.TREE, GameData.TileType.CLIFF]):
			return true
	return false

static func advance_exit(u: Unit, delta: float) -> void:
	u._exit_time = maxf(0.0, u._exit_time - delta)
	var t := 1.0 - u._exit_time / EXIT_DURATION
	var offset := (u._exit_origin - u.position) * (1.0 - smoothstep(0.12, 1, t))
	u._hull_sprite.position += offset - u._exit_offset
	if u._turret_sprite: u._turret_sprite.position += offset - u._exit_offset
	u._exit_offset = offset
	u.modulate.a = smoothstep(0.12, 0.38, t)
	u.queue_redraw()

static func update_ground(u: Unit, delta: float, moved: bool) -> void:
	var travel := (u.move_speed if u._exit_time > 0 else u._ground_speed) * delta
	if u.is_infantry:
		if u.swimming():
			u._stride = fposmod(u._stride + delta * 6.0, TAU)
			u._hull_sprite.hframes = 1
			u._hull_sprite.vframes = 1
			u._hull_sprite.rotation = 0.0
			u._hull_sprite.position.y = 6.0 + sin(u._stride)
			u._hull_sprite.region_enabled = true
			var frame := u._hull_sprite.texture.get_size() / Vector2(SpriteAtlas.POSES, 8)
			var row := posmod(roundi(u._hull_angle * 8.0 / TAU), 8)
			u._hull_sprite.region_rect = Rect2(Vector2(0, row * frame.y), frame * Vector2(1, 0.62))
			u.queue_redraw()
			return
		if u._can_swim and u._hull_sprite.region_enabled:
			u._hull_sprite.region_enabled = false
			u._hull_sprite.hframes = SpriteAtlas.POSES
			u._hull_sprite.vframes = 8
			u._last_hull_angle = NAN
			u._hull_sprite.position = Vector2.ZERO
			u.queue_redraw()
		var pose := 0
		var cycle := float(u.get_instance_id() % 37) / 37.0
		var offset := u._exit_offset
		if moved:
			var stride := (19.0 if u._is_spy else 24.0) * (0.91 + 0.18 * cycle)
			u._stride = fposmod(u._stride + travel * TAU / stride, TAU)
			pose = 1 + (int(u._stride * SpriteAtlas.WALK_FRAMES / TAU) + u.get_instance_id()) % SpriteAtlas.WALK_FRAMES
		if u._prone > 0 and not u.deployed:
			pose = SpriteAtlas.RISE if u._prone < 0.16 else SpriteAtlas.PRONE
			if moved and pose == SpriteAtlas.PRONE:
				var axis := Vector2.from_angle(u._hull_angle)
				offset += axis * sin(u._stride * 2) * 1.65 + axis.orthogonal() * sin(u._stride) * 0.85
			elif u._prone > 0.62 and u._stagger != Vector2.ZERO: pose = SpriteAtlas.KNEEL
		elif not moved and u._aw_valid and (is_instance_valid(u.target_entity) or u.order_mode == Unit.OrderMode.ATTACK_GROUND or u._recoil > 0):
			pose = SpriteAtlas.KNEEL if in_cover(u) else SpriteAtlas.AIM
		var glance := 0
		if pose == 0 and not u.deployed and u.world_ref.elapsed_time > 3 and u.idle_at_post():
			var idle := fposmod(u.world_ref.elapsed_time + cycle * 17, 12.0 + 3 * cycle)
			if idle < 1.25:
				glance = 1 if cycle > 0.5 else -1
				offset.x += glance * sin(idle * PI / 1.25) * 0.86
			elif idle > 7.0 and idle < 8.2 and u._aw_valid and u.entity_id != "guard_dog":
				pose = SpriteAtlas.WORK + int(idle * 4) % 2
		if u._stagger != Vector2.ZERO:
			offset += u._stagger
			u._stagger = u._stagger.move_toward(Vector2.ZERO, delta * 19.0)
		if u._recoil > 0 and pose < SpriteAtlas.KNEEL: pose = SpriteAtlas.FIRING_FRAME
		var facing := posmod(roundi(u._hull_angle * 8.0 / TAU) + glance, 8)
		if u._hull_sprite.frame_coords != Vector2i(pose,facing):
			u._hull_sprite.frame_coords = Vector2i(pose,facing)
		var breath := sin(u.world_ref.elapsed_time * 2.8 + float(u.get_instance_id() % 13)) * 0.34 if pose == 0 else 0.0
		u._hull_sprite.position = offset + Vector2(0, breath) - Vector2.from_angle(u._hull_angle) * u._recoil * 10.0
	elif not u._is_drone and not u.cloaked:
		var speed := u._ground_speed / maxf(1, u.move_speed) if moved else 0.0
		var pitch := clampf((u._drive_load - speed) * 0.16, -0.054, 0.054)
		u._drive_load = lerpf(u._drive_load, speed, 1.0 - exp(-delta * 7.0))
		var roughness := 0.72
		match u.terrain_tile():
			GameData.TileType.ROAD, GameData.TileType.BRIDGE, GameData.TileType.ICE: roughness = 0.22
			GameData.TileType.DUNE, GameData.TileType.MARSH, GameData.TileType.HIGHLAND: roughness = 1.42
		var bounce := speed * roughness * (sin(u._stride * 2.0) + 0.54 * sin(u.position.dot(Vector2(0.19,0.23))))
		var lean := 0.0
		if u.can_crush:
			u._bank_heading = lerp_angle(u._bank_heading, u._hull_angle, 1.0 - exp(-delta * 5))
			lean = clampf(angle_difference(u._bank_heading, u._hull_angle), -0.6, 0.6) * speed * 0.08
		var tilt := (pitch + bounce * 0.018) * cos(u._hull_angle) - lean
		var lift := bounce * 0.84 + pitch * sin(u._hull_angle) * 14
		u._hull_sprite.position.y = u._exit_offset.y + lift
		if u._turret_sprite and u._recoil <= 0:
			u._turret_sprite.position = u._turret_rest + u._exit_offset + Vector2(-lean * 17, lift * 0.85)
		var damage := 1 - smoothstep(0.12,0.38,u.get_hp_ratio())
		var tint := Color.WHITE.lerp(Color("836a56"), damage)
		if u._hull_sprite.self_modulate != tint:
			u._hull_sprite.self_modulate = tint
			if u._turret_sprite: u._turret_sprite.self_modulate = tint
		if u.can_harvest and u._scoop_left > 0.0:
			u._scoop_left = maxf(0, u._scoop_left - delta)
			tilt = sin(u._scoop_left * TAU / 0.32) * 0.09 * cos(u._hull_angle)
			u.queue_redraw()
		tilt_hull(u, tilt)
		var yaw := 0.0 if is_nan(u._last_hull_angle) else angle_difference(u._last_hull_angle, u._hull_angle)
		if moved or yaw != 0.0:
			if u.maneuver.has("reverse"): travel = -travel
			if u._wheels:
				u._stride = fposmod(u._stride + travel * 1.8 / 6.8, TAU)
			else:
				# Inner and outer belts travel different distances. Only the near side is visible in the atlas.
				var turn := yaw * u._visual_width * 0.2375
				u._tread_phase = (u._tread_phase + Vector2(travel - turn, travel + turn) * (1.8 / 3.9)).posmod(TAU)
				u._stride = u._tread_phase.x if cos(u._hull_angle) >= 0 else u._tread_phase.y
			var frame := int(u._stride * SpriteAtlas.DRIVE_FRAMES / TAU)
			u._hull_sprite.material = SpriteAtlas.drive_materials[frame + (SpriteAtlas.DRIVE_FRAMES if u._wheels else 0)]
		var distance := u._track_pos.distance_squared_to(u.position)
		if not moved or distance > 900.0 or u._exit_time > 0:
			u._track_pos = u.position
		elif distance > 144.0:
			u._fx.leave_tracks(u._track_pos, u.position, u.can_crush)
			u._track_pos = u.position
	if u._recoil > 0.0:
		u._recoil = maxf(0.0, u._recoil - delta)
		if u._turret_sprite != null:
			var kick := u._visual_width * (0.065 if u.can_crush else 0.05) * smoothstep(0.0, 0.16, u._recoil)
			u._turret_sprite.position = u._turret_rest + u._exit_offset - Vector2.from_angle(u._turret_angle) * kick

static func _draw_fighter(u: Unit) -> void:
	var axis := Vector2.from_angle(u._hull_sprite.frame * TAU / SpriteAtlas.HEADINGS)
	var center := u._hull_sprite.position
	var width := u._visual_width
	var extension := 1.0 - smoothstep(3,21,-center.y)
	if extension > 0:
		for i in 3:
			var leg := center + (axis * (0.22 if i == 0 else -0.12) + axis.orthogonal() * (0.0 if i == 0 else 0.14 if i == 1 else -0.14)) * width
			var wheel := leg + Vector2.DOWN * extension * 11
			u.draw_line(leg,wheel,Color("c6ccd0"),1.8)
			u.draw_line(wheel - axis * 2,wheel + axis * 2,Color("13171d"),3.2)
	if not u.is_air: return
	var pulse := sin(u.world_ref.elapsed_time * 34.0)
	for side: int in [-1,1]:
		var nozzle := center - axis * width * 0.31 + axis.orthogonal() * width * side * 0.052
		var end := nozzle - axis * (11 + pulse * 2.7)
		u.draw_texture_rect(SpriteAtlas.ground_shadow,Rect2(nozzle - Vector2(9,9),Vector2(18,18)),false,Color("ff973597"))
		u.draw_line(nozzle,end,Color("ff76239e"),3.6)
		u.draw_line(nozzle,nozzle.lerp(end,0.67),Color("fff1aa"),1.8)

static func draw_unit(u: Unit) -> void:
	if u.cloaked and u._side != u._player_side and not u._hull_sprite.visible: return
	if u.swimming():
		u.draw_arc(Vector2.ZERO, 9.0 + sin(u._stride), 0.18, PI - 0.18, 16, Color(0.75, 0.96, 1, 0.75), 1.6)
	if u._weld_left > 0.0:
		var time: float = u.world_ref.elapsed_time
		Building.Visuals.weld(u, Vector2(-u.radius, -u._sprite_lift + sin(time * 8) * 4), time)
	if u.chrono_primed:
		u.draw_arc(Vector2.ZERO, u.radius + 8.0, 0, TAU, 32, Color("ff954e"), 2.0)
	if u.chrono_lock > 0.0:
		u.draw_arc(Vector2.ZERO, u.radius + 5.0, 0, TAU * u.chrono_lock / GameData.UNITS.chrono_legion.weapon.cooldown, 32, Color("55ffe4"), 2.5)
	if u.controlled_unit != null and u.controlled_unit.visible:
		u.draw_dashed_line(Vector2.ZERO, u.controlled_unit.position - u.position, Color("d2a0ff"), 1.5, 5.0)
	if u.controller != null:
		u.draw_arc(Vector2.ZERO, u.radius + 3.0, 0.0, TAU, 24, Color("d2a0ff"), 2.0)
		u.draw_rect(Rect2(-5, -u.radius - 13, 10, 4), u.get_team_color())
	if u.is_parachuting():
		var canopy := u._hull_sprite.position - Vector2(0, 44)
		var cloth := SpriteAtlas.get_misc("canopy")
		var size := Vector2(36, 36 / RTSCamera.DEPTH)
		u.draw_texture_rect(cloth, Rect2(Vector2(u.air_altitude * 0.39, 0) - size * 0.5, size), false, Color("08101955"))
		for side in [-1, 1]:
			var harness := u._hull_sprite.position + Vector2(3 * side, -12)
			u.draw_line(canopy + Vector2(15 * side, 3), harness, Color("e9ddbd"), 0.9, true)
			u.draw_line(canopy + Vector2(7 * side, 11), harness, Color("b7aa8d"), 0.8, true)
		u.draw_texture_rect(cloth, Rect2(canopy - size * 0.5, size), false, Color.WHITE.lerp(u.get_team_color(), 0.45))
	elif u._wake != null:
		if not u._is_submerged:
			u._draw_contact(u._hull_sprite, Vector2(0.7, 1.6), Color("082b39a0"))
	elif u._is_fleet:
		var shadow: Vector2 = u.world_ref.unit_layer.field.sun * u.air_altitude + Vector2(2,2)
		u.draw_set_transform_matrix(u._hull_sprite.transform.translated(shadow - u._hull_sprite.position))
		var source := SpriteAtlas.fleet_frame(u._hull_sprite.frame, u._hull_sprite.texture.get_width() / 8)
		u.draw_texture_rect_region(u._hull_sprite.texture, Rect2(-source.size * 0.5, source.size), source, Color(0.01, 0.02, 0.035, 0.38))
		u.draw_set_transform(Vector2.ZERO)
		if u._is_wing: _draw_fighter(u)
	elif u.is_air:
		u.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(-5, -6, 23, 12), false, Color("08101977"))
	elif u._hull_sprite.visible and not u.cloaked and not u.swimming():
		var extent := Vector2(0.48, 0.28) * u._visual_width
		var angle := u._hull_sprite.frame * TAU / SpriteAtlas.HEADINGS if u._hull_sprite.hframes == 8 else 0.0
		if u.is_infantry:
			extent = Vector2(0.30, 0.14) * u._visual_width
			angle = u._hull_angle
			u.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(u._exit_offset - Vector2(5, 2.5), Vector2(10, 5)), false, Color("090e18cf"))
		else:
			u._draw_contact(u._hull_sprite, Vector2(0.5, 1.35), Color("090e18dc"))
		u.draw_set_transform(u._exit_offset + Vector2(1.5, 2.0), angle)
		u.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(-extent, extent * 2.0), false, Color("0a1016ac"))
		u.draw_set_transform(Vector2.ZERO)

	if u._deploy_progress > 0:
		var t := smoothstep(0, 1, u._deploy_progress)
		var anchor := Vector2.ZERO if u.deployed else u._deploy_origin - u.position
		if u.entity_id == "desolator":
			u.draw_circle(anchor, u.def_data.weapon.splash, Color(0.52, 1.0, 0.16, 0.16 * t))
			u.draw_arc(anchor, u.def_data.weapon.splash, 0, TAU, 48, Color(Color("94e84e"), t), 1.5)
		elif u.entity_id == "gi":
			var bags := SpriteAtlas.get_misc("sandbags")
			var size := Vector2(32, 32 / RTSCamera.DEPTH)
			var offset := Vector2(0, 1.0 - t)
			var bounds := Rect2(anchor + size * (offset - Vector2.ONE * 0.5), size * (Vector2.ONE - offset))
			var src := Rect2(bags.get_size() * offset, bags.get_size() * (Vector2.ONE - offset))
			u.draw_texture_rect_region(bags, Rect2(bounds.position + Vector2(2, 2), bounds.size), src, Color(0.03, 0.06, 0.10, 0.53 * t))
			u.draw_texture_rect_region(bags, bounds, src)

	if u.entity_id == "ifv" and not u.passengers.is_empty():
		var rider: Dictionary = u.passengers[0]
		var badge := Rect2(u.radius, -u.radius - 9, 24, 24.0 * SpriteAtlas.CAMEO_H / SpriteAtlas.CAMEO_W / RTSCamera.DEPTH)
		u.draw_rect(badge.grow(1), u.get_team_color())
		u.draw_texture_rect(SpriteAtlas.get_icon(rider.id, rider.faction), badge, false)

	# Harvester cargo bar
	if u.can_harvest and (u.selected or u.cargo > 0):
		var ratio: float = clampf(float(u.cargo) / float(u.harvest_capacity), 0.0, 1.0)
		u.draw_rect(Rect2(-11, u.radius + 4, 22, 3), Color(0.08, 0.08, 0.10, 0.85))
		u.draw_rect(Rect2(-11, u.radius + 4, 22 * ratio, 3), Color(0.98, 0.78, 0.16))

	# Mirage cloaked shimmer badge for friendly team
	if u.cloaked and u.team == GameData.Team.PLAYER:
		u.draw_arc(Vector2.ZERO, u.radius + 3.0, 0.0, TAU, 16, Color(0.45, 0.95, 0.85, 0.55), 1.5)
	if u.sonar_mark > 0.0:
		u.draw_arc(Vector2.ZERO, u.radius + 5.0, 0.0, TAU, 24, Color("68f9fb"), 1.5)
	if u.grip_left > 0.0:
		u.draw_arc(Vector2.ZERO, u.radius + 2.0, 0.0, TAU, 24, Color("df8af2"), 2.0)

	# Terror Drone parasitic hazard marker
	if u.parasite_team >= 0:
		var pulse: float = 0.55 + 0.45 * sin(Time.get_ticks_msec() * 0.018)
		var mark := Vector2(u.radius - 2.0, -u.radius + 2.0)
		u.draw_arc(Vector2.ZERO, u.radius + 3.0, 0.0, TAU, 16, Color(1.0, 0.24, 0.16, pulse), 1.8)
		u.draw_circle(mark, 4.5, Color(0.95, 0.16, 0.12, pulse))
		u.draw_line(mark - Vector2(3, 3), mark + Vector2(3, 3), Color(1.0, 0.92, 0.65), 1.4)
		u.draw_line(mark - Vector2(-3, 3), mark + Vector2(-3, 3), Color(1.0, 0.92, 0.65), 1.4)

	if u.selected:
		var color := u.selection_color()
		var footprint := clampf(u._visual_width * (0.36 if u.is_infantry else 0.52), 8, 44)
		u.draw_set_transform(u._exit_offset, 0, Vector2(1, 0.62))
		for start in [-0.95, PI - 0.95]:
			u.draw_arc(Vector2.ZERO, footprint, start, start + 1.9, 14, Color("071512bb"), 3.0, true)
			u.draw_arc(Vector2.ZERO, footprint, start, start + 1.9, 14, Color(color, 0.88), 1.5, true)
		if u.is_air or u.is_parachuting():
			u.draw_circle(Vector2.ZERO, 3, color)
			u.draw_set_transform(Vector2.ZERO)
			u.draw_dashed_line(u._hull_sprite.position, Vector2.ZERO, Color(color, 0.68), 1.0, 4.0)

	var bounds := u.get_selection_rect()
	if u._showing_disguise and u._side == u._player_side:
		var mask := bounds.position + Vector2(bounds.size.x + 4, 12) - u.position
		u.draw_set_transform(mask, 0, Vector2(1, 1 / RTSCamera.DEPTH))
		u.draw_rect(Rect2(-7, -4, 14, 8), Color("11151c"))
		u.draw_colored_polygon(SPY_MASK, Color("ffda61"))
		for side in [-1, 1]:
			u.draw_line(Vector2(4 * side, -1), Vector2(2 * side, 0), Color("11151c"), 1.5)
	u.draw_set_transform(bounds.get_center() - u.position)
	if u._showing_disguise and u._side != u._player_side:
		u._draw_flag(bounds.size.y * 0.5, GameData.COLORS[u.world_ref.color_index(u.disguise.team)])
		return
	u._draw_selection_and_hp(bounds.size * 0.5, u._visual_width * 0.72 if u._is_fleet else bounds.size.x)
