extends Node2D
## Moving parts use coordinates in the source artwork, normalized to a height of 100.

const MOUNTS := {
	"guard_post": 0.345, "pillbox": 0.345, "sentry_gun": 0.48, "patriot": 0.49,
	"flak_cannon": 0.49, "grand_cannon": 0.50, "radar": 0.44, "spy_satellite": 0.435,
}
const LIGHTS := {
	"con_yard": Vector2(52,25), "barracks": Vector2(77,6), "tech_center": Vector2(77,11),
	"airfield": Vector2(38,4), "air_base": Vector2(38,4), "airstrip": Vector2(25,5), "outpost": Vector2(50,15),
	"nuclear_silo": Vector2(27,10), "weather_controller": Vector2(74,11),
	"shroud_generator": Vector2(50,12), "sensor": Vector2(50,18), "cloning_center": Vector2(45,37),
	"chronosphere": Vector2(50,35), "iron_curtain": Vector2(50,6), "ore_purifier": Vector2(73,70),
	"dock": Vector2(18,24), "hospital": Vector2(62,64), "depot": Vector2(69,56),
}
const FACTORY_DOOR := Rect2(94, 54, 40, 27)
const BARRACKS_DOOR := Rect2(51, 76, 8, 9)
const WELD := Color("aefaff")
const BREACHES := [Vector2(39, 56), Vector2(65, 68)]
var damage_stage := 0

var width: float
var site: Building
var clock := 0.0
var door_time := 0.0
var kick := 0.0
var powered := true
var _next_frame := 0.0
var _gun_sheet: Texture2D
var _gun_scale := 1.0
var _scan_start := 0.0

func _init(building: Building) -> void:
	site = building
	width = 100.0 * Vector2(site.grid_size).aspect()
	scale = site._visual_size / Vector2(width, 100)
	position = Vector2(-site._visual_size.x * 0.5, site.get_pixel_half_size().y - site._visual_size.y)
	clock = fposmod(site.position.x * 0.13 + site.position.y * 0.05, TAU)
	match site.entity_id:
		"pillbox", "guard_post": _gun_sheet = SpriteAtlas.get_unit_turret("ifv", site.faction, "flak_trooper")
		"sentry_gun": _gun_sheet = SpriteAtlas.get_unit_turret("harvester", "soviet")
		"grand_cannon": _gun_sheet = SpriteAtlas.get_unit_turret("ifv", "allied", "sniper")
		"patriot": _gun_sheet = SpriteAtlas.get_unit_turret("ifv", "allied")
		"flak_cannon": _gun_sheet = SpriteAtlas.get_unit_turret("flak_track", "soviet")
	if _gun_sheet:
		material = SpriteAtlas.detail_material
		_gun_scale = 1.85 if site.entity_id in ["patriot", "grand_cannon", "sentry_gun"] else 1.48

func open_door() -> Vector2:
	door_time = 0.8
	queue_redraw()
	return door_exit()

# Atlas cells match the footprint. Compensate only for the camera projection.
static func sprite_size(base: Vector2) -> Vector2:
	return base / Vector2(1.0, RTSCamera.DEPTH)

static func exit_offset(id: String, base: Vector2) -> Vector2:
	var door := FACTORY_DOOR if id == "war_factory" else BARRACKS_DOOR
	return Vector2.DOWN * base.y * 0.5 + sprite_size(base) * Vector2(door.get_center().x / (100.0 * base.aspect()) - 0.5, door.end.y / 100.0 - 1.0)

func door_exit() -> Vector2:
	return exit_offset(site.entity_id, site.get_pixel_half_size() * 2.0)

func fire() -> void:
	kick = 0.18
	_scan_start = clock + site.def_data.weapon.cooldown + 0.5
	queue_redraw()

func advance(delta: float, online: bool) -> void:
	powered = online
	if powered: clock += delta
	door_time = maxf(0.0, door_time - delta)
	kick = maxf(0.0, kick - delta)
	_next_frame -= delta
	if _next_frame > 0.0: return
	_next_frame = 0.04 if site._build_flash > 0 or door_time > 0 or kick > 0 or site.is_repairing else 0.066
	if site.visible and site.world_ref.fx._visible_rect().has_point(site.position): queue_redraw()

func _glow(p: Vector2, color: Color, size: float) -> void:
	draw_circle(p, size * 2.2, Color(color, 0.13))
	draw_circle(p, size, Color(color, 0.6))
	draw_circle(p, size * 0.46, color.lightened(0.65))

static func weld(layer: Node2D, p: Vector2, time: float) -> void:
	layer.draw_circle(p, 4, Color(WELD, 0.32))
	layer.draw_circle(p, 1.6, Color.WHITE)
	for i in 6:
		var t := fposmod(time * 3.7 + i * 0.39, 1.0)
		var ray := Vector2.from_angle(i * 2.4 + floorf(time * 5.0)) * (6 + i)
		var tip := p + ray * t + Vector2.DOWN * 9 * t * t
		layer.draw_line(tip - ray * 0.21, tip, Color(1, 0.78, 0.27, 1.0 - t), 1.1)

func _draw_damage() -> void:
	for i in (2 if damage_stage > 1 else 1):
		var p: Vector2 = BREACHES[i] * Vector2(width / 100.0, 1)
		var dir := 1.0 if i == 0 else -1.0
		var crack := PackedVector2Array([p + Vector2(-7 * dir, -16), p + Vector2(2 * dir, -5),
			p, p + Vector2(7 * dir, 4), p + Vector2(4 * dir, 8), p + Vector2(10 * dir, 17)])
		draw_polyline(crack, Color("dfbd8980"), 3.4, true)
		draw_polyline(crack, Color("221b18"), 2.1, true)
		draw_line(p, p + Vector2(-10 * dir, 6), Color("342720"), 1.4, true)
		if damage_stage < 2: continue
		draw_circle(p, 9, Color("21171366"))
		draw_circle(p, 5, Color("150f0d99"))
		if damage_stage < 3: continue
		# Fractured masonry falls into the dark opening below the breach.
		draw_colored_polygon([p + Vector2(-9, -6), p + Vector2(4, -9), p + Vector2(10, 1), p + Vector2(6, 11), p + Vector2(-8, 7)], Color("241c1b"))
		for j in 4:
			var rubble := p + Vector2(j * 5 - 9, 9 + j % 2 * 4)
			draw_colored_polygon([rubble, rubble + Vector2(3, -4), rubble + Vector2(7, 1), rubble + Vector2(1, 2)], Color("826750") if j % 2 else Color("50423b"))
		var time := float(site.world_ref.elapsed_time) * 12 + i * 3.6 + site.position.x * 0.1
		var size := Vector2(27 + 3 * sin(time), 44 + 7 * sin(time * 0.73))
		var frame := 4 + int(time) % 3
		draw_texture_rect_region(ProjectileFX.NAVAL_FX, Rect2(p - size * Vector2(0.5, 0.72), size),
			Rect2(frame * 160, 480, 160, 160))
		_glow(p - Vector2(0, 4), Color("ff7619"), 5 + sin(time))

func _draw() -> void:
	var id := site.entity_id
	if site._build_flash > 0:
		var t := 1.0 - site._build_flash / 0.6
		var y := 90.0 * (1.0 - t)
		var span := (width * 0.5 - 6) * smoothstep(0, 0.32, t)
		draw_line(Vector2(width * 0.5 - span, 93), Vector2(width * 0.5 + span, 93), Color("574f44"), 5)
		for x in [12, width - 12]:
			draw_line(Vector2(x, 92), Vector2(x, y), Color("e4ac47"), 1.4)
		draw_dashed_line(Vector2(12, y), Vector2(width - 12, y), Color("ffdb82"), 1.6, 5)
		weld(self, Vector2(width * (0.5 + 0.37 * sin(t * 13)), y), t)
		return
	if id == "radar" or id == "spy_satellite":
		_dish()
	elif id in MOUNTS:
		_gun()
	elif id == "war_factory":
		draw_set_transform_matrix(Transform2D(Vector2(1, -0.16), Vector2.DOWN, Vector2.DOWN * FACTORY_DOOR.get_center().x * 0.16))
		_door(FACTORY_DOOR)
		draw_set_transform(Vector2.ZERO)
	elif id == "barracks":
		_door(BARRACKS_DOOR)
	if damage_stage > 0: _draw_damage()
	if site.is_repairing:
		var t: float = site.world_ref.elapsed_time
		weld(self, Vector2(width * (0.5 + 0.30 * sin(3.3 * t)), 58 + 20 * sin(5.1 * t)), t)
	if not powered: return
	if id in LIGHTS:
		_glow(LIGHTS[id], Color("ff972b") if not id in ["sensor", "chronosphere", "weather_controller", "shroud_generator"] else WELD, 1.6 + sin(clock * 4.6))
	match id:
		"power_plant", "nuclear_reactor":
			var nuclear := id == "nuclear_reactor"
			for i in 2:
				var vent := Vector2(49 + i * 54, 12) if nuclear else Vector2(35 + i * 30, 14 - i * 3)
				if not nuclear:
					for blade in 3:
						var axis := Vector2.from_angle(clock * 5.0 + blade * PI / 3.0) * Vector2(7, 2.7)
						draw_line(vent - axis, vent + axis, Color("9da8b5"), 1.4)
					draw_circle(vent, 1.8, Color("333c46"))
				for j in 3:
					var t := fposmod(clock * 0.81 + i * 0.48 + j / 3.0, 1.0)
					var size := Vector2.ONE * (19 + 30 * t) * (1.4 if nuclear else 1.0)
					var center := vent + Vector2(13 * t * t, -31 * t)
					draw_texture_rect_region(ProjectileFX.NAVAL_FX, Rect2(center - size * 0.5, size), Rect2(320 + j * 160, 800, 160, 160), Color(0.88, 0.93, 0.99, 0.64 * sin(t * PI)))
		"refinery":
			_glow(Vector2(104, 50), Color("ff8e19"), 5.0 + 1.4 * sin(15 * clock))
			for i in 4:
				var t := fposmod(clock * 0.48 + i * 0.25, 1.0)
				var p := Vector2(128, 68).lerp(Vector2(117, 57), t)
				draw_line(p, p + Vector2(3, -2), Color("e2ae54"), 1.6)
			for x in [113, 126]: _glow(Vector2(x, 7), Color("ff6536"), 1.5 + 0.7 * sin(clock * 5.0))
		"prism_tower", "tesla_coil":
			var charge := 1.0 - clampf(site._fire_cd / site.def_data.weapon.cooldown, 0, 1)
			var p := Vector2(51, 14) if id == "prism_tower" else Vector2(50, 9)
			_glow(p, WELD, 3 + 5 * charge + sin(clock * 7) + kick * 48)
			draw_arc(p, 15 - charge * 6, clock * 4, clock * 4 + TAU * charge, 20, Color("98eeffbb"), 1.5)
		"service":
			if site.servicing_count > 0:
				var joint := Vector2(77, 33 + sin(clock * 6) * 6)
				var end := Vector2(56 + cos(clock * 5) * 12, 54)
				draw_polyline(PackedVector2Array([Vector2(84, 66), joint, end]), Color("342f28"), 5)
				draw_polyline(PackedVector2Array([Vector2(84, 66), joint, end]), Color("efac39"), 2.5)
				weld(self, end, clock)

func _door(rect: Rect2) -> void:
	var open := smoothstep(0, 0.22, door_time) * (1.0 - smoothstep(0.64, 0.8, door_time))
	# Keep the gantry, guide rails and vehicle in the source artwork visible.
	if open > 0: draw_rect(rect, Color("10172077"))
	var shutter := Rect2(rect.position, rect.size * Vector2(1, 1 - open))
	if shutter.size.y > 0:
		draw_rect(shutter, Color("454c58"))
		for i in range(1, int(shutter.size.y), 3):
			draw_line(rect.position + Vector2(0,i), Vector2(rect.end.x, rect.position.y + i), Color("2c323d"), 1)
			draw_line(rect.position + Vector2(0,i-1), Vector2(rect.end.x, rect.position.y + i-1), Color("747985"), 0.65)
		draw_rect(shutter, Color("252832"), false, 1)
		draw_line(Vector2(rect.position.x, shutter.end.y), shutter.end, Color("e3b655"), 1.4)
		for i in range(1, int(rect.size.x), 4):
			draw_line(Vector2(rect.position.x+i, shutter.end.y+0.6), Vector2(rect.position.x+i+1, shutter.end.y-0.6), Color("161821"), 1.7)
	if site.producing and powered and open <= 0.0:
		var joint := rect.position + Vector2(5.0 + (rect.size.x - 10.0) * (0.5 + 0.5 * sin(clock * 3.0)), -4)
		draw_line(rect.position - Vector2(0, 5), joint, Color("efb24c"), 2.5)
		draw_rect(Rect2(joint - Vector2(3, 3), Vector2(6, 6)), Color("374054"))
		if sin(clock * 12.0) > -0.45: weld(self, joint + Vector2.DOWN * 3, clock)
	if powered: _glow(rect.position - Vector2(0, 2), Color("65ff99") if door_time > 0 else Color("ff9c39"), 1.6)

func _dish() -> void:
	var hub := Vector2(55, 25)
	var yaw := clock * 1.25
	var axis := Vector2(cos(yaw), sin(yaw) * 0.65)
	var rim := hub + axis * 7
	draw_line(Vector2(52, 49), hub, Color("413e3b"), 10)
	draw_line(Vector2(50, 49), hub, Color("a49f94"), 3)
	var across := Vector2(-sin(yaw), cos(yaw) * 0.65) * 24
	var up := (axis * 0.77 + Vector2.DOWN * 0.58) * 24
	var edge := PackedVector2Array()
	for i in 24:
		var a := TAU * i / 24
		edge.append(rim + across * cos(a) + up * sin(a))
	var front := across.cross(up) < 0
	var tint := Color("e0d7c4") if front else Color("797979")
	var center := Color("817d78") if front else Color("c1b9ae")
	for i in 24:
		var a := edge[i]
		var b := edge[(i + 1) % 24]
		if absf((a - hub).cross(b - hub)) > 0.01:
			var shade := tint.darkened(0.16 + 0.14 * cos(i * TAU / 24))
			draw_polygon(PackedVector2Array([hub, a, b]), PackedColorArray([center, shade, shade]))
		draw_line(a + Vector2.DOWN, b + Vector2.DOWN, Color("3f4347"), 2.2)
		draw_line(a, b, Color("e9e1d4"), 1.4)
		draw_line(hub.lerp(a, 0.63), hub.lerp(b, 0.63), Color("665e5366"), 0.8)
		if i % 3 == 0: draw_line(hub, a, Color("665e5399"), 1)
	if front:
		var tip := hub + axis * 21 + Vector2.UP * 12
		draw_line(hub, tip, Color("483f34"), 2.8)
		draw_line(edge[5], tip, Color("716859"), 1)
		if powered: _glow(tip, Color("ffac39"), 1.7)

func _gun() -> void:
	var base := Vector2(50, MOUNTS[site.entity_id] * 100)
	draw_set_transform(base, 0, Vector2(1, 0.44))
	draw_circle(Vector2.ZERO, 24, Color("292b2e"))
	draw_circle(Vector2.ZERO, 21, Color("615d55"))
	draw_arc(Vector2.ZERO, 22, PI, TAU, 22, Color("b3a791"), 2)
	draw_set_transform(Vector2.ZERO)
	var size := Vector2.ONE * 80 * _gun_scale
	var center := base + Vector2.UP * 8 - _gun_axis() * kick * 30
	var frame := SpriteAtlas.fleet_frame(_gun_heading(), _gun_sheet.get_width() / 8)
	draw_texture_rect_region(_gun_sheet, Rect2(center - size * 0.5, size), frame)
	if kick > 0.08: _glow(muzzle(), Color("ffb03c"), kick * 42)

func _gun_heading() -> int:
	var sweep := smoothstep(0, 1, clock - _scan_start) * 0.7 * sin(clock * 1.4)
	return SpriteAtlas.heading(site._turret_angle + sweep)

func _gun_axis() -> Vector2:
	return Vector2.from_angle(_gun_heading() * TAU / SpriteAtlas.HEADINGS) * Vector2(1, RTSCamera.DEPTH)

func muzzle() -> Vector2:
	var reach := 22.0 if site.entity_id == "patriot" else 35.0
	return Vector2(50, MOUNTS[site.entity_id] * 100 - 8 - 6 * _gun_scale) + _gun_axis() * (reach * _gun_scale - kick * 30)
