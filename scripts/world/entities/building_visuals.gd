extends Node2D
## Moving parts use coordinates in the source artwork, normalized to a height of 100.

const MOUNTS := {
	"guard_post": 0.255, "pillbox": 0.345, "sentry_gun": 0.48, "patriot": 0.49,
	"flak_cannon": 0.49, "grand_cannon": 0.50, "radar": 0.44, "spy_satellite": 0.435,
}
const PLA_LIGHTS := {
	"con_yard": Vector2(69.5, 3.2), "barracks": Vector2(67, 9), "air_base": Vector2(49.5, 4.5),
	"dock": Vector2(68, 5), "tech_center": Vector2(115, 24),
}
const LIGHTS := {
	"con_yard": Vector2(52,25), "barracks": Vector2(77,6), "tech_center": Vector2(77,11),
	"airfield": Vector2(38,4), "air_base": Vector2(38,4), "airstrip": Vector2(25,5), "outpost": Vector2(50,15),
	"nuclear_silo": Vector2(27,10), "df5c": Vector2(31,20), "weather_controller": Vector2(74,11),
	"shroud_generator": Vector2(50,12), "sensor": Vector2(50,18), "cloning_center": Vector2(45,37),
	"chronosphere": Vector2(50,35), "iron_curtain": Vector2(50,6), "ore_purifier": Vector2(73,70),
	"dock": Vector2(18,24), "hospital": Vector2(62,64), "depot": Vector2(69,56),
}
const FACTORY_DOOR := Rect2(91, 52, 46, 29)
const BUILD_SECONDS := 0.6
# Window centres in the Chinese artwork, including the three separate generator bays.
const PLA_WINDOWS := {
	"war_factory": [Vector2(39,66), Vector2(42,65), Vector2(45,65), Vector2(52,64), Vector2(56,63), Vector2(59,63)],
	"refinery": [Vector2(26,58), Vector2(29,57), Vector2(32,57), Vector2(34,56)],
	"tech_center": [Vector2(39,69), Vector2(43,69), Vector2(47,68), Vector2(51,67), Vector2(55,67)],
	"barracks": [Vector2(46,71), Vector2(51,69), Vector2(72,65), Vector2(77,63)],
	"con_yard": [Vector2(71,67), Vector2(74,65), Vector2(78,64), Vector2(82,63), Vector2(86,62)],
	"power_plant": [Vector2(50,68), Vector2(68,63), Vector2(85,58)],
	"air_base": [Vector2(44,65), Vector2(48,64), Vector2(81,57.5), Vector2(84,56.5)],
}
const WINDOWS := {
	"war_factory": Vector2(32, 68), "refinery": Vector2(54, 71), "tech_center": Vector2(56, 61),
	"barracks": Vector2(31, 67), "con_yard": Vector2(42, 65), "power_plant": Vector2(57, 75),
	"hospital": Vector2(42, 62), "airfield": Vector2(36, 43), "joint_command": Vector2(40, 65),
}
const BARRACKS_DOOR := Rect2(49, 70, 12, 15)
const WELD := Color("aefaff")
const BREACHES := [Vector2(39, 56), Vector2(65, 68)]
var damage_stage := 0

var width: float
var site: Building
var clock := 0.0
var door_time := 0.0
var kick := 0.0
var powered := true
var lit := true
var _outage := 0.0
var _coast := 0.0
var _unloading := 0.0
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
		"guard_post": _gun_sheet = SpriteAtlas.get_unit_turret("guard_post", "china")
		"pillbox": _gun_sheet = SpriteAtlas.get_unit_turret("ifv", site.faction, "flak_trooper")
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
	if powered:
		clock += delta
		_outage = 0.0
	else:
		_outage += delta
		_coast += delta * maxf(0, 1 - _outage / 0.82)
	lit = powered or _outage < 0.08 + fposmod(site.position.dot(Vector2(0.071,0.113)), 0.62)
	_unloading = maxf(0, _unloading - delta)
	door_time = maxf(0.0, door_time - delta)
	kick = maxf(0.0, kick - delta)
	_next_frame -= delta
	if _next_frame > 0.0: return
	_next_frame = 0.04 if site._build_flash > 0 or door_time > 0 or kick > 0 or site.is_repairing else 0.066
	if site.visible and site.world_ref.fx._visible_rect().has_point(site.position): queue_redraw()

static func draw_foundation(layer: Node2D, hs: Vector2, soil: Color, slab: float, shadow := 1.0) -> Vector2:
	var foot := Vector2(0, hs.y * 0.38)
	if slab > 0:
		var extent := Vector2(1.86, 1.43) * hs
		var concrete := soil.lerp(Color("979589"), 0.76)
		layer.draw_texture_rect(SpriteAtlas.foundation, Rect2(foot - extent, extent * 2), false, Color(concrete, 0.94 * slab))
	var shade := Vector2(1.28, 0.76) * hs
	layer.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(foot - shade, shade * 2), false, Color(0.04, 0.07, 0.10, 0.62 * shadow))
	return foot

func draw_perimeter(foot: Vector2, hs: Vector2) -> void:
	var id := site.entity_id
	var phase := fposmod(site.position.x * 0.29 + site.position.y * 0.12, TAU)
	for i in (22 if hs.x >= 32 else 8):
		var axis := Vector2.from_angle(phase + i * 2.4)
		var p := foot + hs * axis * Vector2(1.65,1.25) * (0.84 + 0.17 * sin(i * 3.7)) / (absf(axis.x) + absf(axis.y))
		site.draw_line(p, p + Vector2(1.4 + i % 3,0.8), Color("322b218c"), 2)
		site.draw_line(p + Vector2.UP, p + Vector2(1.4 + i % 3,0), Color("cabda580"))
		if i % 5 == 0:
			for blade in 3:
				site.draw_line(p, p + Vector2(blade * 3 - 2, -3 - blade % 2 * 3), Color("5d642dca") if blade else Color("a7a753b5"), 1.3)
	if hs.x < 32 or site._build_flash > 0: return
	var left := foot + hs * Vector2(-1.08,0.4)
	var right := foot + hs * Vector2(1.06,0.41)
	if id in ["war_factory","refinery","service","oil","power_plant","nuclear_reactor"]:
		for i in 3:
			var stain := left + Vector2(i * 5, sin(i * 2.6) * 6)
			site.draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(stain - Vector2(9,6),Vector2(18,12)),false,Color("241e1ac8"))
			var barrel := left + Vector2(i * 5, (i % 2) * 4 - 3)
			site.draw_rect(Rect2(barrel - Vector2(3,7),Vector2(6,9)),Color("302926"))
			site.draw_rect(Rect2(barrel - Vector2(2,6),Vector2(4,7)),Color("95442a") if i != 1 else Color("6a7463"))
			site.draw_line(barrel + Vector2(-2,-4),barrel + Vector2(2,-4),Color("e1b376"))
			site.draw_line(barrel + Vector2(-2,-7),barrel + Vector2(2,-7),Color("aca08a"),2)
	elif id in ["barracks","con_yard","depot","airfield","air_base","outpost"]:
		var prop := "sandbags" if id in ["barracks","outpost"] else "supply"
		site.draw_texture_rect(SpriteAtlas.get_misc(prop), Rect2(left - Vector2(12,16),Vector2(24,25)),false)
	if id in ["radar","tech_center","power_plant","nuclear_reactor","con_yard"]:
		site.draw_polyline([right + Vector2(-13,-6),right,right + Vector2(-8,8),right + Vector2(-17,9),right + Vector2(-20,4)],Color("191a19"),2,true)
		site.draw_line(right, right - Vector2(0,13),Color("3d3529"),2)
		site.draw_rect(Rect2(right - Vector2(5,15),Vector2(10,7)),Color("292724"))
		site.draw_dashed_line(right + Vector2(-4,-12),right + Vector2(4,-12),Color("f5bf51"),4,2)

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
		var t := 1.0 - site._build_flash / BUILD_SECONDS
		var roof := site._sprite.region_rect.position.y * 100 / site._sprite.texture.get_height()
		var frame := 1.0 - smoothstep(0.74, 1, t)
		var y := maxf(8, roof - 15 * frame)
		var middle := width * 0.5
		if t < 0.3:
			var span := (middle - 6) * smoothstep(0.0, 0.18, t)
			draw_colored_polygon([Vector2(middle - span, 82), Vector2(middle, 68), Vector2(middle + span, 82), Vector2(middle, 98)], Color("655e53"))
			draw_dashed_line(Vector2(middle - span, 82), Vector2(middle + span, 82), Color("e0bc68"), 2, 5)
		for x in [12, width - 24]:
			draw_rect(Rect2(x, y, 12, 92 - y), Color("362f26", frame), false, 3)
			for level in range(int(y), 86, 12):
				draw_line(Vector2(x, level), Vector2(x + 12, level + 10), Color("d7a958", frame), 1.5)
				draw_line(Vector2(x + 12, level), Vector2(x, level + 10), Color("a48351", frame), 1.5)
		draw_line(Vector2(9, y), Vector2(width - 9, y), Color("3c3934", frame), 5)
		draw_dashed_line(Vector2(9, y), Vector2(width - 9, y), Color("ffbf42", frame), 3, 5)
		weld(self, Vector2(width * (0.5 + 0.37 * sin(t * 17)), maxf(roof, y)), t * BUILD_SECONDS)
		return
	var china := site.faction == "china"
	if china and id == "spy_satellite":
		if lit: _glow(Vector2(81, 12), WELD, 1.7 + sin(clock * 4))
	elif id == "radar" or id == "spy_satellite":
		_dish()
	elif id in MOUNTS:
		_gun()
	elif id == "war_factory":
		draw_set_transform_matrix(Transform2D(Vector2(1, -0.16), Vector2.DOWN, Vector2.DOWN * FACTORY_DOOR.get_center().x * 0.16))
		_door(FACTORY_DOOR)
		draw_set_transform(Vector2.ZERO)
	elif id == "barracks":
		_door(BARRACKS_DOOR)
		_draw_flag(Vector2(34,56) if china else Vector2(20,37))
	if damage_stage > 0: _draw_damage()
	if site.is_repairing:
		var t: float = site.world_ref.elapsed_time
		var x := width * (0.26 if damage_stage < 2 else 0.66)
		for i in 3:
			var p := Vector2(x,46 + i * 15)
			draw_rect(Rect2(p,Vector2(18,15)),Color("463d31"),false,2)
			draw_line(p,p + Vector2(18,15),Color("ba945b"),1.5)
			draw_line(p + Vector2(18,0),p + Vector2(0,15),Color("ccac6a"),1.5)
		weld(self, Vector2(x + 9 + 8 * sin(3.3 * t), 63 + 17 * sin(5.1 * t)), t)
	if not lit: return
	if site.team != GameData.Team.NEUTRAL and site.world_ref.fx._sky() == site.world_ref.weather.NIGHT and damage_stage < 3 and site.world_ref.fog_of_war.is_world_visible(site.position):
		if china and id in PLA_WINDOWS:
			for pane in PLA_WINDOWS[id]:
				_glow(pane, Color("ffe4a2"), 1.5)
		elif id in WINDOWS:
			var window: Vector2 = WINDOWS[id]
			draw_texture_rect(SpriteAtlas.ground_shadow, Rect2(window - Vector2(21,12), Vector2(42,24)), false, Color("ffc1577c"))
			for i in range(-2, 3):
				draw_rect(Rect2(window + Vector2(i * 5, i * 0.9), Vector2(3.4, 3.8)), Color("ffe4a2"))
		if id in ["guard_post", "sentry_gun", "radar", "outpost", "pillbox"]:
			var aim := Vector2.from_angle(1.57 + sin(clock * 0.76) * 1.36)
			ProjectileFX.FXRenderer.light_cone(self, Vector2(width * 0.5, 42), aim, 165, Color("fff8cc85"))
	if china and id in PLA_LIGHTS:
		_glow(PLA_LIGHTS[id], Color("ff972b"), 1.6 + sin(clock * 4.6))
	elif id in LIGHTS:
		_glow(LIGHTS[id], Color("ff972b") if not id in ["sensor", "chronosphere", "weather_controller", "shroud_generator"] else WELD, 1.6 + sin(clock * 4.6))
	match id:
		"dock":
			if china and site.producing:
				var hook := Vector2(52, 44 + sin(clock * 2.2) * 9)
				draw_line(Vector2(52, 28), hook, Color("302d2a"), 1.5)
				draw_arc(hook, 2, 0.0, PI * 1.5, 8, Color("e69531"), 1.5)
				weld(self, Vector2(56 + 14 * sin(clock), 63), clock)
		"air_base":
			for i in 6:
				var light := Vector2(45 + i * 8, 93 - i * 2.5)
				_glow(light, WELD, 1.1 + 0.7 * sin(clock * 6 - i))
		"joint_command":
			var phase := fposmod(clock * 0.7, 1.0)
			draw_arc(Vector2(47, 23), 10 + phase * 17, -2.55, -0.65, 18, Color(WELD, 1.0 - phase), 1.6, true)
		"missile_battery":
			var armed := site._fire_cd <= 0
			for x in [31, 72]: _glow(Vector2(x, 57), WELD if armed else Color.ORANGE, 2.0)
		"power_plant", "nuclear_reactor":
			var nuclear := id == "nuclear_reactor"
			for i in (3 if china and not nuclear else 2):
				var vent := Vector2(49 + i * 54, 12) if nuclear else Vector2(35 + i * 30, 14 - i * 3)
				if china: vent = Vector2(49 + i * 52, 18) if nuclear else Vector2(32 + i * 17.5, 31 - i * 5)
				if not nuclear:
					for blade in 3:
						var axis := Vector2.from_angle(clock * 5.0 + blade * PI / 3.0) * Vector2(7, 2.7)
						draw_line(vent - axis, vent + axis, Color("9da8b5"), 1.4)
					draw_circle(vent, 1.8, Color("333c46"))
				var count := 5 if nuclear else 3
				for j in count:
					var t := fposmod(clock * (0.46 if nuclear else 0.81) + i * 0.48 + float(j) / count, 1.0)
					var pulse := 0.77 + 0.19 * sin(clock * 2 + i) if nuclear else smoothstep(-0.6,0.5,sin(clock * 2.6 + i * 3))
					var size := Vector2.ONE * (19 + 30 * t) * (1.48 if nuclear else 1.0)
					var center := vent + Vector2((18 + 6 * sin(clock + j)) * t * t, (-53 if nuclear else -31) * t)
					draw_texture_rect_region(ProjectileFX.NAVAL_FX, Rect2(center - size * 0.5, size), Rect2(320 + j * 160, 800, 160, 160), Color(0.88, 0.93, 0.99, 0.68 * pulse * sin(t * PI)))
		"refinery":
			if china:
				_glow(Vector2(104, 62), Color("ff8e19"), 5 + 1.4 * sin(15 * clock))
				for i in 8:
					var p := Vector2(29,75).lerp(Vector2(84,41), fposmod((clock + _coast) * 0.24 + i * 0.125, 1.0))
					draw_line(p, p + Vector2(4,2), Color("a6b0af"), 1.3)
					if _unloading > 0: draw_circle(p, 2, Color("ffd365"))
				return
			_glow(Vector2(104, 50), Color("ff8e19"), 5.0 + 1.4 * sin(15 * clock))
			var hatch := sin(PI * _unloading / Unit.UNLOAD_SECONDS)
			draw_line(Vector2(117,57),Vector2(128,68),Color("312d27"),6)
			draw_rect(Rect2(123,67,14,3 + 8 * hatch),Color("211e1a"))
			draw_dashed_line(Vector2(123,69),Vector2(137,69),Color("ffd56d"),2,3)
			for i in 4:
				var t := fposmod((clock + _coast) * 0.48 + i * 0.25, 1.0)
				var p := Vector2(128, 68).lerp(Vector2(117, 57), t)
				draw_line(p, p + Vector2(3, -2), Color("9e9787"), 1.6)
				if _unloading > 0: draw_circle(p + Vector2(1,-2),2,Color("ffd365"))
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

func _draw_flag(pole: Vector2) -> void:
	var china := site.faction == "china"
	var cloth := Color("ed3224") if china else site.get_team_color()
	if not china: draw_line(pole, pole + Vector2.UP * 34, Color("383531"), 2)
	var time := site.world_ref.elapsed_time
	for i in (6 if china else 9):
		var wave := sin(time * 4 - i * 0.77)
		var p := pole + Vector2(i * 2, -33 + wave * i * 0.23)
		draw_line(p,p + Vector2.DOWN * 10,cloth.darkened(0.19 + 0.18 * wave),2.3)
	if china: draw_circle(pole + Vector2(2, -30), 1.5, Color.GOLD)

func _door(rect: Rect2) -> void:
	var open := smoothstep(0, 0.22, door_time) * (1.0 - smoothstep(0.64, 0.8, door_time))
	var welding := site.entity_id == "war_factory" and site.producing and powered and door_time <= 0
	if welding: open = 0.68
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
	if welding:
		var joint := rect.position + Vector2(11 + 5 * sin(clock * 3),12)
		var tip := rect.position + Vector2(26 + 9 * sin(clock * 3),22 + 3 * cos(clock * 5))
		var arm := PackedVector2Array([rect.position + Vector2(2,24),joint,tip])
		draw_polyline(arm,Color("211e1b"),6)
		draw_polyline(arm,Color("e69c37"),3)
		draw_circle(joint,3,Color("64696d"))
		if sin(clock * 12.0) > -0.45: weld(self, tip, clock)
	if powered: _glow(rect.position - Vector2(0, 2), Color("65ff99") if door_time > 0 else Color("ff9c39"), 1.6)

func _dish() -> void:
	var hub := Vector2(55, 25)
	var yaw := (clock + _coast) * 1.25
	var pitch := 0.75 + 0.24 * sin((clock + _coast) * 0.78)
	var axis := Vector2(cos(yaw), sin(yaw) * 0.65)
	var facing := axis * cos(pitch) + Vector2.UP * sin(pitch)
	var rim := hub + facing * 7
	draw_line(Vector2(52, 49), hub, Color("413e3b"), 10)
	draw_line(Vector2(50, 49), hub, Color("a49f94"), 3)
	var across := Vector2(-sin(yaw), cos(yaw) * 0.65) * 24
	var up := (axis * sin(pitch) + Vector2.DOWN * cos(pitch)) * 24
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
		var tip := hub + facing * 25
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
