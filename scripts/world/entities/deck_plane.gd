extends Node2D

var carrier: Unit
var target: EntityBase
var destination: Vector2
var returning := false
var patrol_time := 0.0
var force_fire := false
var damage: float
var interceptor: Dictionary = {}
var hp := float(GameData.UNITS.carrier.plane_hp)
var heading: int
var altitude: float
var jet: Texture2D
var stealth := false
var rotor: Texture2D
var rotor_angle := 0.0

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	material = SpriteAtlas.detail_material

func hidden_from(observer: int) -> bool:
	return stealth and not returning and not carrier.world_ref.allied(carrier.team, observer) and not carrier.world_ref.has_nearby_detector(position, observer, 105.0)

func update_visibility() -> void:
	visible = carrier.world_ref.allied(carrier.team, 0) or (carrier.world_ref.fog_of_war.is_world_visible(position) and not hidden_from(0))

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
	update_visibility()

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
	if rotor: rotor_angle += delta * 23.0
	update_visibility()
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
	var size := Vector2(1.0, 1.0 / RTSCamera.DEPTH) * SpriteAtlas.DECK_PLANE_WIDTH
	if altitude > 25.0:
		draw_texture_rect_region(jet, Rect2(Vector2(6, 2) - size * 0.5, size), frame, Color(0.01, 0.02, 0.035, 0.36))
	draw_set_transform(Vector2.UP * altitude)
	draw_texture_rect_region(jet, Rect2(-size * 0.5, size), frame)
	if rotor:
		var radius := size.x * 0.4
		draw_set_transform(Vector2.UP * (altitude + size.y * 0.105), rotor_angle)
		draw_texture_rect(rotor, Rect2(-radius, -radius, radius * 2, radius * 2), false)
		draw_set_transform(Vector2.UP * altitude)
	if hp < GameData.UNITS.carrier.plane_hp:
		draw_rect(Rect2(-9,-14,18,2), Color("273338"))
		draw_rect(Rect2(-9,-14,18 * hp / GameData.UNITS.carrier.plane_hp,2), Color("f3b044"))
